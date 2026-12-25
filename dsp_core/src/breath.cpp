#include "chroma/breath.h"

#include <algorithm>
#include <cmath>
#include <limits>
#include <numbers>

#include "chord_colour.h"
#include "chroma/scene.h"
#include "harmony_tools.h"

namespace chroma {
namespace {

constexpr double kLegato = 0.02;          // Beats entre dos notas de la misma línea
constexpr double kReleaseSeconds = 0.045; // Como en el arreglador: suelta antes de cambiar de acorde
constexpr double kShortestSeconds = 0.060; // Por debajo no se llega a oír una nota
constexpr double kEpsilon = 1.0e-6;

// Cello y viola.
constexpr float kBassDynamics = 0.07f;        // +-
constexpr double kBowBreathSeconds = 0.08;    // Lo más que se adelanta el final de una arcada
constexpr float kPadContained = 0.72f;
constexpr float kPadContainedChance = 0.20f, kPadLateChance = 0.25f;

// Arpa: corcheas que suenan, según su sitio en el compás.
constexpr float kHarpDownbeat = 0.95f, kHarpChordStart = 0.90f;
constexpr float kHarpDensity = 0.73f, kHarpDensitySpread = 0.10f;

// Celesta: probabilidad por pulso. Tras un destello baja, para que quede aire.
constexpr float kSparkleDensity = 0.34f, kSparkleSpread = 0.22f;
constexpr float kSparkleAfterStrike = 0.40f;
constexpr float kSparkleEmptyBar = 0.15f; // Compases casi vacíos
constexpr float kSparkleFresh = 0.75f, kSparkleAgitated = 0.45f;
constexpr int kSparkleLow = 76, kSparkleHigh = 93;

// Clarinete.
constexpr int kSongLow = 67, kSongHigh = 84;
constexpr std::size_t kSongPitches = kSongHigh - kSongLow + 1;
constexpr double kAgitatedRest = 3.0; // A fondo, el descanso corre 1 + 3 veces más deprisa
constexpr double kUpbeat = 2.0; // Beats: una frase que nace más cerca del cambio de sección ya es de la nueva

// Lo que cambia la densidad del gesto en sus extremos; en 0.5 no cambia nada.
constexpr float kSpareSoftness = 0.14f;                               // Un trazo liso toca más contenido
constexpr float kBassJoined = 0.90f, kBassSplit = 0.60f;              // Arcadas que se unen o se parten
constexpr float kPadSpareContained = 0.30f, kPadSplit = 0.35f;
constexpr float kHarpSpareWeak = 0.75f, kHarpSpareStrong = 0.35f;     // Lo que callan contratiempos y partes
constexpr float kHarpFill = 0.80f, kHarpSplit = 0.40f;
constexpr float kSparkleSpare = 0.65f, kSparkleExtra = 0.35f, kSparkleRepeat = 0.40f, kSparkleSplit = 0.45f;
constexpr float kSongJoined = 0.60f, kSongSplit = 0.55f;
constexpr double kSpareRest = 0.5, kExtraRest = 0.5;                  // El descanso crece o mengua hasta la mitad
constexpr double kShortestSplitSeconds = 0.100;                       // Más deprisa ya no es un detalle, es ruido

// Nota pedal.
constexpr double kHeldStrikeBeats = 8.0; // Arpa y celesta no sostienen: la repiten
constexpr float kHeldVelocity = 0.58f;
constexpr double kHeldTie = 0.15;        // En la B, lo que puede perder una nota por quedar más cerca de la de la A

// Motivo: la figura es la misma durante un capítulo, para que se reconozca, y luego cambia.
constexpr double kChapterBeats = 32.0;
constexpr double kSongBeats = 16.0;       // Lo que canta el clarinete antes de descansar
constexpr float kMotifSkip = 0.10f;       // Notas de adorno que calla cada vuelta por su cuenta
constexpr float kMotifHarp = 0.80f;
constexpr float kMotifSparkle = 0.62f;    // Vueltas en las que la celesta suena
constexpr float kOffColour = 4.0f;        // Lo que cuesta apoyarse en una nota de otro color

// Acorde de la viola: la misma energía con una voz que con cuatro.
constexpr float kChordVelocity[] = {0.0f, 0.62f, 0.48f, 0.39f, 0.34f};
constexpr float kAirVelocity = 0.43f;     // Sola y aguda, se oye más

constexpr double kReentrySeconds = 0.160; // Rampa al salir de un hueco

// Decisiones independientes dentro de una misma vuelta.
enum Item : std::uint32_t {
    kGain = 0x100, kLate, kLateVoice, kLateBeats, kDensity, kBars, kContour, kLift, kRest, kPitch, kSplit,
    kCells = 0x200, kPerNote = 0x400, kPerVelocity = 0x800, kPerPitch = 0x1000,
    kOrnament = 0x2000, kOrnamentPitch = 0x2400, // Solo con un gesto que no sea neutro
};
constexpr std::uint32_t kBarKey = 0x80000000u; // Decisiones de compás, comunes a sus ventanas
constexpr std::uint32_t kChapterKey = 0x40000000u; // Y las de un capítulo del motivo

constexpr std::uint32_t mix(std::uint32_t x) noexcept { // splitmix32
    x += 0x9e3779b9u;
    x = (x ^ (x >> 16)) * 0x21f0aaadu;
    x = (x ^ (x >> 15)) * 0x735a2d97u;
    return x ^ (x >> 15);
}
constexpr float unit(std::uint32_t seed, std::uint32_t turn, std::uint32_t item) noexcept {
    return static_cast<float>(mix(mix(mix(seed) ^ turn) ^ item) >> 8) * (1.0f / 16777216.0f);
}

// Arriba el cello proyecta más; como en el arreglador.
constexpr float bass_level(int midi) noexcept { return midi >= 48 || (midi >= 42 && midi <= 44) ? 0.80f : 1.0f; }

double bar_of(double beat, double length = kBeatsPerBar) noexcept { return length * std::floor(beat / length + kEpsilon); }

// Cuánto se aparta la densidad de la neutra, en [0, 1], hacia menos y hacia más.
float spare_of(const LayerConfig& part) noexcept { return std::max(0.0f, 1.0f - 2.0f * part.gesture.density); }
float extra_of(const LayerConfig& part) noexcept { return std::max(0.0f, 2.0f * part.gesture.density - 1.0f); }
float softness_of(const LayerConfig& part) noexcept { return 1.0f - kSpareSoftness * spare_of(part); }

// Semitonos que sube el gesto un registro [low, high] sin sacarlo del que conviene al
// instrumento. Para clarinete y celesta, que eligen sus notas dentro de él.
int lift_of(const LayerConfig& part, int low, int high) noexcept {
    if (part.gesture.register_shift == 0) return 0;
    const PitchRange range = gesture_range(part.instrument);
    const int wanted = static_cast<int>(std::lround(part.gesture.register_shift * 12.0 / kMaxRegisterShift));
    return std::clamp(wanted, std::min(0, range.low - low), std::max(0, range.high - high));
}

// Sube (o baja) `steps` notas por la escalera del acorde.
int climb(const Chord& chord, int midi, int steps) noexcept {
    const int direction = steps < 0 ? -1 : 1;
    for (; steps != 0; steps -= direction) {
        do midi += direction;
        while (!in_chord(chord, midi));
    }
    return midi;
}

// Peldaños de la escalera del acorde que se mueve un grupo de notas que va de `low` a `high`:
// los que pide el gesto, o los que quepan. Una octava justa conserva las voces tal cual.
int ladder_steps(const LayerConfig& part, const Chord& chord, int low, int high) noexcept {
    const PitchRange range = gesture_range(part.instrument);
    int steps = static_cast<int>(std::lround(part.gesture.register_shift * chord.tone_count / static_cast<double>(kMaxRegisterShift)));
    // El cello lleva el bajo real: o la octava entera, o nada.
    const int unit = (steps < 0 ? -1 : 1) * (part.instrument == Instrument::Cello ? chord.tone_count : 1);
    while (steps != 0 && (steps < 0 ? climb(chord, low, steps) < range.low : climb(chord, high, steps) > range.high)) steps -= unit;
    return steps;
}

// Recorre las vueltas de lo escrito a partir de la que suena en `beat`: el patrón en bucle o, con
// dos secciones, la parte de cada una. Para cuando `visit(patrón, principio)` devuelve true.
template <typename Visit>
void walk_part(const LayerBreath::Context& context, double beat, Visit&& visit) noexcept {
    if (context.harmony.has_sections()) {
        auto span = context.harmony.span_at(std::max(0.0, beat));
        while (!visit(context.pattern_in(span.section), span.start)) span = context.harmony.span(span.index + 1);
        return;
    }
    const MidiPattern& pattern = context.part.pattern;
    for (double loop = std::max(0.0, std::floor(beat / pattern.length_beats())); !visit(pattern, loop * pattern.length_beats()); ++loop) {}
}

// Primer ataque de lo escrito en `beat` o después (`strict`: solo después).
double next_onset(const LayerBreath::Context& context, double beat, bool strict) noexcept {
    double found = beat;
    walk_part(context, beat, [&](const MidiPattern& pattern, double origin) {
        for (std::size_t i = 0; i < pattern.size(); ++i) {
            found = origin + pattern[i].start_beat;
            if (strict ? found > beat + kEpsilon : found >= beat - kEpsilon) return true;
        }
        return false;
    });
    return found;
}

// Nota del acorde más próxima a `midi`.
int nearest_tone(const Chord& chord, int midi) noexcept {
    for (int distance = 0; distance < 12; ++distance) {
        if (in_chord(chord, midi + distance)) return midi + distance;
        if (in_chord(chord, midi - distance)) return midi - distance;
    }
    return midi;
}

// Lo bien que aguanta una nota quieta bajo los acordes de una sección, por beat: mejor si es del
// acorde, pasa si es de su escala y molesta si roza una nota del acorde por un semitono.
double section_score(const HarmonyEngine& harmony, const HarmonyEngine::Span& section, int pc) noexcept {
    double score = 0.0;
    for (double beat = section.start; beat < section.end() - kEpsilon;) {
        const Chord& chord = harmony.chord_at(beat + kEpsilon);
        const double beats = std::max(0.25, harmony.beats_left(beat + kEpsilon));
        const int interval = mod12(pc - chord.root_pc);
        double fit = -2.0;
        if (has_interval(chord, interval)) {
            fit = 1.0;
        } else if (std::find(chord.scale.begin(), chord.scale.end(), interval) != chord.scale.end()) {
            fit = has_interval(chord, mod12(interval - 1)) ? -0.25 : 0.35;
        }
        score += fit * beats;
        beat += beats;
    }
    return score / section.length;
}

// Lo que vale cada nota como pedal de una sección, o de la progresión si es la única. Se mide
// siempre en la primera vez que suena, para que dé lo mismo en todas las vueltas.
std::array<double, 12> pedal_scores(const HarmonyEngine& harmony, int section) noexcept {
    HarmonyEngine::Span span = harmony.span(0);
    while (span.section != section && span.index + 1 < harmony.order_size()) span = harmony.span(span.index + 1);
    const int home = mod12(harmony.chord_at(span.start + kEpsilon).root_pc); // La casa de la sección
    std::array<double, 12> score{};
    for (int pc = 0; pc < 12; ++pc) score[static_cast<std::size_t>(pc)] = section_score(harmony, span, pc) + (pc == home ? 0.15 : 0.0);
    return score;
}

// La mejor, sin contar `except` (-1 = ninguna).
int best_pedal(const std::array<double, 12>& score, int except = -1) noexcept {
    int best = -1;
    for (int pc = 0; pc < 12; ++pc) {
        if (pc != except && (best < 0 || score[static_cast<std::size_t>(pc)] > score[static_cast<std::size_t>(best)])) best = pc;
    }
    return best;
}

// La de la B: otra nota que la de la A y, entre las que aguantan casi igual de bien, la más próxima.
int pedal_after(const std::array<double, 12>& score, int before, int low) noexcept {
    const auto at = [&](int pc) { return score[static_cast<std::size_t>(pc)]; };
    const auto leap = [&](int pc) { return std::abs(mod12(pc - low) - mod12(before - low)); };
    const int best = best_pedal(score, before);
    int chosen = best;
    for (int pc = 0; pc < 12; ++pc) {
        if (pc == before || at(pc) < at(best) - kHeldTie - kEpsilon) continue;
        if (leap(pc) < leap(chosen) || (leap(pc) == leap(chosen) && at(pc) > at(chosen))) chosen = pc;
    }
    return chosen;
}

bool sustains(Instrument instrument) noexcept { return instrument != Instrument::Harp && instrument != Instrument::Celesta; }

// ¿Entra en `beat` un acorde, o un compás? Ahí el cello lleva siempre el bajo real.
bool on_the_bass(const HarmonyEngine& harmony, double beat) noexcept {
    const double in_bar = std::fmod(beat + kEpsilon, kBeatsPerBar);
    return in_bar < 0.01 || &harmony.chord_at(beat + kEpsilon) != &harmony.chord_at(std::max(0.0, beat - 0.01));
}

// La nota del cello que no es el bajo: del color pedido, por encima de él y fuera del barro.
int above_bass(const Chord& chord, Tone tone, int bass) noexcept {
    const Colour colour = colour_of(chord, tone == Tone::Natural ? Tone::Dark : tone);
    if (colour.higher) return bass + 12 <= gesture_range(Instrument::Cello).high ? bass + 12 : bass;
    int midi = lowest_in(chord, colour, tone == Tone::Light ? std::max(bass + 8, 46) : std::max(bass + 3, 43));
    if (mod12(midi - bass) == 0 && tone != Tone::Natural) midi = lowest_in(chord, colour, midi + 1);
    while (midi > gesture_range(Instrument::Cello).high) midi -= 12; // Sola en su capa: no embarra aunque baje
    return midi;
}

// ¿Le compensa al clarinete callar un poco más y entrar con la sección nueva? Sí, si en lo que
// queda de esta no cabe ni la frase más corta y en la otra hay más sitio. Si lo agitan, no espera.
bool awaits_change(const HarmonyEngine& harmony, double beat, float agitation) noexcept {
    const double change = harmony.next_change(beat + kEpsilon), left = change - beat;
    return agitation < 0.5f && left < 2.0 * kBeatsPerBar - kEpsilon && harmony.next_change(change + kEpsilon) - change > left;
}

// Sube y baja por `size` peldaños sin repetir los extremos: 0 1 2 3 2 1 0...
std::size_t bounce(std::size_t step, std::size_t size) noexcept {
    if (size < 2) return 0;
    const std::size_t at = step % (2 * size - 2);
    return at < size ? at : 2 * size - 2 - at;
}

// A saltos y sin notas repetidas seguidas: 0 2 1 3 2 4...; con tres peldaños, 0 2 1 2.
std::size_t broken(std::size_t step, std::size_t size) noexcept {
    if (size < 3) return bounce(step, size);
    if (size == 3) return step % 2 ? 2 : (step / 2) % 2;
    return (step / 2) % (size - 2) + (step % 2 ? 2 : 0);
}

// Ritmos de un compás de la frase. Los de entrada empiezan en sitios distintos, los de
// cierre acaban en una nota larga.
struct Cell {
    int count;
    double start[4], length[4];
};
constexpr Cell kOpenings[] = {{3, {0.5, 2.0, 2.5}, {1.5, 0.5, 1.5}}, {3, {0.5, 1.5, 2.0}, {1.0, 0.5, 2.0}},
                              {3, {1.0, 2.0, 3.0}, {1.0, 1.0, 1.0}}, {3, {1.5, 2.0, 3.5}, {0.5, 1.5, 0.5}},
                              {3, {0.0, 2.5, 3.0}, {2.5, 0.5, 1.0}}};
constexpr Cell kMiddles[] = {{3, {0.5, 2.0, 3.0}, {1.5, 1.0, 1.0}}, {3, {0.0, 1.5, 2.0}, {1.5, 0.5, 2.0}},
                             {4, {0.0, 1.0, 1.5, 2.0}, {1.0, 0.5, 0.5, 2.0}}, {2, {0.0, 3.0}, {3.0, 1.0}},
                             {4, {0.5, 1.0, 2.0, 3.5}, {0.5, 1.0, 1.5, 0.5}}, {2, {1.0, 3.0}, {2.0, 1.0}}};
constexpr Cell kEndings[] = {{2, {0.0, 1.0}, {1.0, 2.5}}, {2, {0.5, 1.0}, {0.5, 2.75}}, {3, {0.0, 1.5, 2.0}, {1.5, 0.5, 1.75}},
                             {1, {0.0}, {3.5}}, {2, {0.5, 1.5}, {1.0, 2.0}}};

// Contornos: altura buscada al principio, a cada cuarto y al final de la frase.
constexpr double kContours[][5] = {{72, 76, 80, 77, 73},  // Arco
                                   {81, 79, 76, 74, 71},  // Desciende
                                   {70, 72, 75, 78, 81},  // Pregunta: queda arriba
                                   {69, 71, 74, 71, 69},  // Grave y recogida
                                   {79, 74, 71, 75, 79},  // Valle
                                   {76, 80, 82, 79, 76}}; // Aguda

double contour_at(int contour, double progress) noexcept {
    const double at = 4.0 * std::clamp(progress, 0.0, 1.0);
    const int from = std::min(3, static_cast<int>(at));
    return std::lerp(kContours[contour][from], kContours[contour][from + 1], at - from);
}

// La frase crece hasta pasada la mitad y se recoge.
float phrase_arc(double progress) noexcept {
    return 0.90f + 0.16f * static_cast<float>(std::sin(std::numbers::pi * std::pow(std::clamp(progress, 0.0, 1.0), 1.2)));
}

} // namespace

struct LayerBreath::Slot {
    double start = 0.0, length = 0.0;
    bool tied = false; // Sigue a la anterior al cambiar el acorde
    const Chord* chord = nullptr;
};

float LayerBreath::roll(std::uint32_t item) const noexcept { return unit(seed_, turn_, item); }

float LayerBreath::fixed(std::uint32_t item) const noexcept {
    return unit(seed_, kChapterKey | static_cast<std::uint32_t>(window_start_ / kChapterBeats + kEpsilon), item);
}

int LayerBreath::pick(int count, int previous, std::uint32_t item) const noexcept {
    const bool exclude = previous >= 0 && previous < count && count > 1;
    const int choices = exclude ? count - 1 : count;
    const int chosen = std::min(choices - 1, static_cast<int>(roll(item) * static_cast<float>(choices)));
    return exclude && chosen >= previous ? chosen + 1 : chosen;
}

void LayerBreath::reset(std::uint32_t seed) noexcept {
    *this = LayerBreath{};
    seed_ = seed;
}

void LayerBreath::open_window(double end) noexcept {
    ++turn_;
    count_ = next_ = 0;
    window_start_ = window_end_;
    window_end_ = end;
}

bool LayerBreath::push(const BreathNote& note) noexcept {
    if (count_ == kMaxNotes || !(note.duration > 0.0)) return false;
    std::size_t i = count_++;
    for (; i > 0 && notes_[i - 1].start > note.start; --i) notes_[i] = notes_[i - 1];
    notes_[i] = note;
    return true;
}

void LayerBreath::pop() noexcept {
    last_ = notes_[next_++];
    has_last_ = true;
    recent_[recent_count_++ % recent_.size()] = last_;
}

// Añade una nota a las que quedan por tocar, en el sitio de una que ya ha sonado.
void LayerBreath::insert(const BreathNote& note) noexcept {
    if (next_ == 0) {
        push(note);
        return;
    }
    std::size_t i = --next_;
    for (; i + 1 < count_ && notes_[i + 1].start <= note.start; ++i) notes_[i] = notes_[i + 1];
    notes_[i] = note;
}

void LayerBreath::copy_part(const Context& context, double from, double to) noexcept {
    walk_part(context, from, [&](const MidiPattern& pattern, double origin) {
        if (origin >= to) return true;
        for (std::size_t i = 0; i < pattern.size(); ++i) {
            const PatternEvent& event = pattern[i];
            const double start = origin + event.start_beat;
            if (start < from || start >= to) continue;
            push({start, event.duration_beat,
                  resolve_note(event.note, context.harmony.chord_at(start), context.part.register_base), event.velocity});
        }
        return false;
    });
}

void LayerBreath::begin(const Context& context, double beat, bool at_once) noexcept {
    has_last_ = false;
    recent_.fill({0.0, 0.0});
    sung_ = 0.0;
    resting_ = struck_ = false;
    owed_ = true;
    shape_ = 0;
    contour_ = -1;
    fresh_until_ = beat + (spare_of(context.part) > 0.0f ? 0.0 : kBeatsPerBar); // Un esqueleto lo es desde el principio
    const double bar = bar_of(beat);
    const double scale = context.part.gesture.time_scale;
    window_end_ = bar;
    if (context.part.gesture.held) {
        write_held(context, beat);
        retake(context, beat);
        return;
    }
    if (context.part.gesture.cycle_beats > 0.0f) {
        write_motif(context, beat);
        retake(context, beat);
        if (at_once) sound_now(context, beat);
        return;
    }
    switch (context.part.instrument) {
        case Instrument::Clarinet:
            if (scale == 1.0 && context.part.gesture.register_shift == 0 && context.part.gesture.tone == Tone::Natural) {
                write_first_phrase(context, beat);
            } else {
                write_phrase(context, beat);
            }
            break;
        case Instrument::Celesta:
            window_end_ = beat;
            open_window(next_onset(context, beat * scale, at_once) / scale);
            break;
        default: write_bar(context, bar); break;
    }
    retake(context, beat);
    if (at_once) sound_now(context, beat);
}

void LayerBreath::touch(const Context& context, double beat) noexcept {
    if (context.part.gesture.held) return; // Ya suena, y no debe moverse
    switch (context.part.instrument) {
        case Instrument::Clarinet:
            if (resting_ && context.part.gesture.cycle_beats > 0.0f) {
                write_motif(context, beat);
                retake(context, beat);
            } else if (resting_) {
                window_end_ = beat;
                write_phrase(context, beat);
            }
            break;
        case Instrument::Harp:
        case Instrument::Celesta: fresh_until_ = beat + kBeatsPerBar; break;
        default: return; // Cello y viola nunca callan
    }
    sound_now(context, beat);
}

void LayerBreath::advance(const Context& context, float agitation) noexcept {
    if (context.part.gesture.held) {
        write_held(context, window_end_);
        return;
    }
    if (context.part.gesture.cycle_beats > 0.0f) {
        advance_motif(context, agitation);
        return;
    }
    switch (context.part.instrument) {
        case Instrument::Clarinet: {
            if (resting_) {
                rested_ += 1.0 + kAgitatedRest * agitation;
            } else {
                resting_ = true;
                rested_ = 0.0;
                rest_beats_ = kBeatsPerBar * (2 + pick(3, -1, kRest));
                rest_beats_ *= 1.0 + kSpareRest * spare_of(context.part) - kExtraRest * extra_of(context.part);
            }
            if (rested_ >= rest_beats_ - kEpsilon && !awaits_change(context.harmony, window_end_, agitation)) {
                write_phrase(context, window_end_);
            } else {
                open_window(window_end_ + 1.0); // Se vuelve a preguntar en cada beat
            }
            break;
        }
        case Instrument::Celesta: {
            const double scale = context.part.gesture.time_scale;
            open_window(next_onset(context, window_end_ * scale, true) / scale);
            write_sparkle(context, agitation);
            break;
        }
        default: write_bar(context, window_end_); break;
    }
}

void LayerBreath::write_bar(const Context& context, double bar) noexcept {
    const bool harp = context.part.instrument == Instrument::Harp;
    // Los arcos lentos se deciden cada dos compases, para que puedan ligarse entre ellos.
    open_window(bar + (!harp && context.part.gesture.time_scale < 1.0f ? 2.0 : 1.0) * kBeatsPerBar);
    if (context.part.gesture.voicing != Voicing::Natural) {
        write_chords(context, kBeatsPerBar, false);
    } else {
        copy_part(context, bar, window_end_);
        shift_register(context);
        recolour(context);
    }
    if (harp) {
        write_harp(context);
    } else {
        join_repeats(context);
        split_long_notes(context);
        write_sustained(context);
    }
}

void LayerBreath::erase(std::size_t index) noexcept {
    std::move(notes_.begin() + static_cast<std::ptrdiff_t>(index) + 1, notes_.begin() + static_cast<std::ptrdiff_t>(count_),
              notes_.begin() + static_cast<std::ptrdiff_t>(index));
    --count_;
}

// Lleva lo escrito al registro del gesto. En cada acorde, todas las notas que suenan en él se
// mueven los mismos peldaños: ni se cruzan ni se juntan. Una nota que cruza un cambio de
// acorde se parte si a partir de ahí le toca otra altura.
void LayerBreath::shift_register(const Context& context) noexcept {
    if (context.part.gesture.register_shift == 0) return;
    const bool bass = context.part.instrument == Instrument::Cello;
    const auto level = [bass](int midi) { return bass ? bass_level(midi) : 1.0f; };
    const double release = kReleaseSeconds * context.beats_per_second;
    const std::array<BreathNote, kMaxNotes> written = notes_;
    const std::size_t total = count_;
    count_ = 0;
    for (std::size_t i = 0; i < total; ++i) {
        const BreathNote& note = written[i];
        BreathNote piece;
        bool started = false;
        for (double at = note.start; at < note.end() - kEpsilon;) {
            // Los acordes cambian en corcheas: redondear quita el error de coma flotante.
            const double chord_end = std::max(at + kEpsilon, std::round(64.0 * (at + context.harmony.beats_left(at + kEpsilon))) / 64.0);
            const Chord& chord = context.harmony.chord_at(at + kEpsilon);
            int low = nearest_tone(chord, note.midi), high = low;
            for (std::size_t j = 0; j < total; ++j) {
                if (written[j].start >= chord_end - kEpsilon || written[j].end() <= at + kEpsilon) continue;
                low = std::min(low, nearest_tone(chord, written[j].midi));
                high = std::max(high, nearest_tone(chord, written[j].midi));
            }
            const int midi = climb(chord, nearest_tone(chord, note.midi), ladder_steps(context.part, chord, low, high));
            const double until = std::min(note.end(), chord_end);
            if (started && midi == piece.midi) {
                piece.duration = until - piece.start;
            } else {
                if (started) {
                    piece.duration = std::max(0.5 * piece.duration, piece.duration - release);
                    push(piece);
                }
                piece = {at, until - at, midi, std::min(1.0f, note.velocity * level(midi) / level(note.midi))};
                started = true;
            }
            at = until;
        }
        if (started) push(piece);
    }
}

// Arcadas ligadas: una nota que se repite sin silencio en medio sigue sonando. Siempre a la
// mitad de velocidad y, con un trazo liso, casi siempre en el bajo.
void LayerBreath::join_repeats(const Context& context) noexcept {
    const bool slow = context.part.gesture.time_scale < 1.0f;
    const float spare = context.part.instrument == Instrument::Cello ? spare_of(context.part) : 0.0f;
    if (!slow && spare <= 0.0f) return;
    for (std::size_t i = 0; i < count_; ++i) {
        for (std::size_t j = i + 1; j < count_;) {
            const double gap = notes_[j].start - notes_[i].end();
            const bool follows = notes_[j].midi == notes_[i].midi && gap > -0.05 && gap < 0.25;
            if (follows && (slow || roll(kOrnament + static_cast<std::uint32_t>(i)) < kBassJoined * spare)) {
                notes_[i].duration = notes_[j].end() - notes_[i].start;
                erase(j);
            } else {
                ++j;
            }
        }
    }
}

// Con un trazo rizado, algunas notas largas cambian de arco a la mitad.
void LayerBreath::split_long_notes(const Context& context) noexcept {
    const float extra = extra_of(context.part);
    if (extra <= 0.0f) return;
    const bool bass = context.part.instrument == Instrument::Cello;
    const float chance = (bass ? kBassSplit : kPadSplit) * extra;
    const std::size_t total = count_;
    std::array<BreathNote, kMaxNotes> halves;
    std::size_t added = 0;
    for (std::size_t i = 0; i < total; ++i) {
        BreathNote& note = notes_[i];
        if (note.duration < (bass ? 1.9 : 2.9) || roll(kOrnament + static_cast<std::uint32_t>(i)) >= chance) continue;
        BreathNote half = note;
        const double middle = 0.5 * std::round(note.duration);
        half.start += middle;
        half.duration -= middle;
        half.velocity *= 0.86f;
        if (bass && context.part.gesture.tone != Tone::Natural && on_the_bass(context.harmony, note.start) && !on_the_bass(context.harmony, half.start)) {
            half.midi = above_bass(context.harmony.chord_at(half.start + kEpsilon), context.part.gesture.tone, note.midi);
        }
        note.duration = middle - kLegato;
        halves[added++] = half;
    }
    for (std::size_t i = 0; i < added; ++i) push(halves[i]);
}

// --- Color ------------------------------------------------------------------------------

// Lleva lo escrito al color del trazo: cada nota conserva su peldaño, pero en una escalera hecha
// solo con las notas que pide.
void LayerBreath::recolour(const Context& context) noexcept {
    const Tone tone = context.part.gesture.tone;
    if (tone == Tone::Natural) return;
    if (context.part.instrument == Instrument::Cello) {
        recolour_bass(context);
        return;
    }
    const PitchRange range = gesture_range(context.part.instrument);
    for (std::size_t from = 0, to = 0; from < count_; from = to) {
        const double at = notes_[from].start;
        const double chord_end = at + context.harmony.beats_left(at + kEpsilon);
        std::array<int, kMaxNotes> ladder{};
        std::size_t rungs = 0;
        for (to = from; to < count_ && (to == from || notes_[to].start < chord_end - kEpsilon); ++to) ladder[rungs++] = notes_[to].midi;
        const auto end = ladder.begin() + static_cast<std::ptrdiff_t>(rungs);
        std::sort(ladder.begin(), end);
        const auto last = std::unique(ladder.begin(), end);
        const Chord& chord = context.harmony.chord_at(at + kEpsilon);
        const Colour colour = colour_of(chord, tone);
        for (std::size_t i = from; i < to; ++i) {
            const auto rank = static_cast<int>(std::lower_bound(ladder.begin(), last, notes_[i].midi) - ladder.begin());
            int midi = rung(chord, colour, ladder[0] + (colour.higher ? 12 : 0), rank);
            while (midi > range.high) midi -= 12;
            notes_[i].midi = midi;
        }
    }
}

// El bajo real no se toca: el color entra en las demás notas y, si un acorde solo tiene una, en
// su segunda mitad.
void LayerBreath::recolour_bass(const Context& context) noexcept {
    const Tone tone = context.part.gesture.tone;
    const std::array<BreathNote, kMaxNotes> written = notes_;
    const std::size_t total = count_;
    count_ = 0;
    const auto coloured = [&](BreathNote note, int bass) {
        note.midi = above_bass(context.harmony.chord_at(note.start + kEpsilon), tone, bass);
        note.velocity = std::min(1.0f, note.velocity * bass_level(note.midi) / bass_level(bass));
        push(note);
    };
    for (std::size_t i = 0; i < total; ++i) {
        BreathNote note = written[i];
        if (!on_the_bass(context.harmony, note.start)) {
            coloured(note, note.midi);
            continue;
        }
        const double chord_end = note.start + context.harmony.beats_left(note.start + kEpsilon);
        const bool alone = i + 1 == total || written[i + 1].start >= std::min(chord_end, note.start + kBeatsPerBar) - kEpsilon;
        if (alone && note.duration > 1.8) {
            BreathNote half = note;
            const double middle = 0.5 * std::round(std::min(note.duration, kBeatsPerBar));
            half.start += middle;
            half.duration -= middle;
            half.velocity *= 0.80f;
            note.duration = middle - kLegato;
            coloured(half, note.midi);
        }
        push(note);
    }
}

// --- Acordes de la viola ----------------------------------------------------------------

// Llena la ventana de acordes que se atacan cada `step` beats o, con `lilt`, en largo y corto. Al
// cambiar la armonía, las voces comunes siguen ligadas y las demás se mueven.
void LayerBreath::write_chords(const Context& context, double step, bool lilt) noexcept {
    const LayerGesture& gesture = context.part.gesture;
    const double release = kReleaseSeconds * context.beats_per_second;
    const auto velocity = [&](int voices) { return gesture.voicing == Voicing::Air ? kAirVelocity : kChordVelocity[voices]; };
    std::array<BreathNote, ChordStack::kMaxVoices> open{};
    const auto stack_at = [&](double beat) {
        return stack_chord(context.harmony.chord_at(beat + kEpsilon), gesture.tone, gesture.voicing, context.chord_voices);
    };
    const auto has = [](const ChordStack& stack, int midi) {
        return std::find(stack.notes.begin(), stack.notes.begin() + stack.count, midi) != stack.notes.begin() + stack.count;
    };
    int hit = 0;
    for (double from = window_start_; from < window_end_ - kEpsilon; ++hit) {
        const double length = lilt ? (hit % 2 ? 0.25 : 0.75) * step : step;
        const double to = std::min(from + length, window_end_);
        int sounding = 0;
        for (double at = from; at < to - kEpsilon;) {
            // Los acordes cambian en corcheas: redondear quita el error de coma flotante.
            const double until = std::min(to, std::max(at + kEpsilon, std::round(64.0 * (at + context.harmony.beats_left(at + kEpsilon))) / 64.0));
            const ChordStack stack = stack_at(at);
            // La siguiente vuelta puede traer otro acorde: se suelta antes de llegar a él.
            const ChordStack after = stack_at(until);
            std::array<BreathNote, ChordStack::kMaxVoices> held{};
            for (int v = 0; v < stack.count; ++v) {
                const int midi = stack.notes[static_cast<std::size_t>(v)];
                const double late = std::min(0.015 * v, 0.1 * (until - at)); // No entran como un bloque
                BreathNote note{at + late, 0.0, midi, (velocity(stack.count) - 0.02f * static_cast<float>(v)) * (hit % 2 ? 0.86f : 1.0f)};
                for (int o = 0; o < sounding; ++o) {
                    BreathNote& before = open[static_cast<std::size_t>(o)];
                    if (before.midi != midi || before.duration > 0.0) continue;
                    note = before; // Sigue ligada
                    before.duration = 1.0;
                }
                held[static_cast<std::size_t>(v)] = note;
            }
            for (int v = 0; v < stack.count; ++v) {
                BreathNote& note = held[static_cast<std::size_t>(v)];
                const bool stays = has(after, note.midi);
                if (stays && until < to - kEpsilon) continue; // Se cierra más adelante
                BreathNote done = note;
                done.duration = std::max(0.5 * (until - note.start), until - (stays ? kLegato : release) - note.start);
                push(done);
                note.duration = 1.0; // Ya escrita
            }
            open = held;
            sounding = stack.count;
            at = until;
        }
        from = to;
    }
}

// --- Motivo -----------------------------------------------------------------------------

// Una figura de `cycle_beats` que se repite. El ritmo y el dibujo se deciden una vez por
// capítulo; las alturas, en cada vuelta, con el acorde que suene.
void LayerBreath::write_motif(const Context& context, double beat, float agitation) noexcept {
    const double whole = context.part.gesture.cycle_beats;
    double origin = 0.0, limit = std::numeric_limits<double>::infinity();
    if (context.harmony.has_sections()) { // Se cuenta desde el principio de la sección, y no pasa a la siguiente
        const auto section = context.harmony.span_at(beat + kEpsilon);
        origin = section.start;
        limit = section.end();
    }
    window_end_ = origin + bar_of(beat - origin, whole);
    open_window(std::min(window_end_ + whole, limit));
    const double cycle = std::min(whole, window_end_ - window_start_);
    resting_ = false;
    switch (context.part.instrument) {
        case Instrument::Cello: write_bass_motif(context, cycle); break;
        case Instrument::Harp: write_harp_motif(context, cycle); break;
        case Instrument::Clarinet: write_song_motif(context, cycle); break;
        case Instrument::Celesta: write_sparkle_motif(context, cycle, agitation); break;
        case Instrument::Viola:
            write_chords(context, std::min(cycle, kBeatsPerBar), cycle == 2.0 && fixed(kCells) < 0.5f);
            split_long_notes(context);
            write_sustained(context);
            break;
    }
}

// El clarinete también respira entre vueltas; los demás callan nota a nota.
void LayerBreath::advance_motif(const Context& context, float agitation) noexcept {
    if (context.part.instrument != Instrument::Clarinet) {
        write_motif(context, window_end_, agitation);
        return;
    }
    if (!resting_ && sung_ < kSongBeats - kEpsilon) {
        write_motif(context, window_end_);
        return;
    }
    if (resting_) {
        rested_ += 1.0 + kAgitatedRest * agitation;
    } else {
        resting_ = true;
        rested_ = 0.0;
        rest_beats_ = kBeatsPerBar * (1 + pick(2, -1, kRest));
        rest_beats_ *= 1.0 + kSpareRest * spare_of(context.part) - kExtraRest * extra_of(context.part);
    }
    if (rested_ < rest_beats_ - kEpsilon) {
        open_window(window_end_ + 1.0);
        return;
    }
    const double beat = window_end_;
    sung_ = 0.0;
    write_motif(context, beat);
    retake(context, beat);
}

// Una arcada del cello, partida donde cambie el acorde. La primera nota de cada acorde y de cada
// compás es siempre el bajo real; `colour` solo cuenta en las demás.
void LayerBreath::add_bow(const Context& context, double start, double end, bool colour, float velocity) noexcept {
    const PitchRange range = gesture_range(Instrument::Cello);
    const int octave = context.part.gesture.register_shift > 0 ? 12 : 0;
    for (double at = start; at < end - kEpsilon;) {
        const double chord_end = std::round(64.0 * (at + context.harmony.beats_left(at + kEpsilon))) / 64.0;
        const double until = std::min(end, std::max(at + kEpsilon, chord_end));
        const Chord& chord = context.harmony.chord_at(at + kEpsilon);
        const int bass = range.low + mod12(bass_pc(chord) - range.low) + octave;
        const int midi = colour && !on_the_bass(context.harmony, at) ? above_bass(chord, context.part.gesture.tone, bass) : bass;
        const double gap = until >= chord_end - kEpsilon ? kReleaseSeconds * context.beats_per_second : kLegato;
        push({at, std::max(0.5 * (until - at), until - at - gap), midi, velocity * bass_level(midi)});
        at = until;
    }
}

void LayerBreath::write_bass_motif(const Context& context, double cycle) noexcept {
    // Los de un compás, de liso a movido; los cortos, según dure el ciclo.
    constexpr Cell kBars[] = {{2, {0.0, 3.0}, {3.0, 1.0}}, {2, {0.0, 2.5}, {2.5, 1.5}}, {3, {0.0, 1.5, 3.0}, {1.5, 1.5, 1.0}}, {3, {0.0, 2.0, 3.0}, {2.0, 1.0, 1.0}}};
    constexpr Cell kPairs[] = {{1, {0.0}, {2.0}}, {2, {0.0, 1.5}, {1.5, 0.5}}, {2, {0.0, 1.0}, {1.0, 1.0}}};
    constexpr Cell kPulses[] = {{1, {0.0}, {1.0}}, {2, {0.0, 0.5}, {0.5, 0.5}}};
    const bool spare = spare_of(context.part) > 0.5f, tinted = context.part.gesture.tone != Tone::Natural;
    const bool fifths = fixed(kPitch) < 0.6f; // Con las tierras, la quinta se turna con la fundamental
    int previous = -1;
    for (double bar = 0.0; bar < cycle - kEpsilon; bar += kBeatsPerBar) {
        const float choice = fixed(kCells + static_cast<std::uint32_t>(bar));
        const Cell* cell = nullptr;
        if (cycle < 2.0) {
            cell = &kPulses[tinted ? 1 : 0];
        } else if (cycle < kBeatsPerBar) {
            cell = &kPairs[spare && !tinted ? 0 : choice < 0.5f ? 1 : 2];
        } else {
            int index = spare ? 0 : static_cast<int>(choice * static_cast<float>(std::size(kBars)));
            if (index == previous) index = (index + 1) % static_cast<int>(std::size(kBars));
            previous = index;
            cell = &kBars[index];
        }
        for (int i = 0; i < cell->count; ++i) {
            const double at = window_start_ + bar + cell->start[i];
            add_bow(context, at, at + cell->length[i], i > 0 && (tinted || fifths), i == 0 ? 0.85f : 0.68f);
        }
    }
    split_long_notes(context);
    write_sustained(context);
}

void LayerBreath::write_harp_motif(const Context& context, double cycle) noexcept {
    constexpr int kShapes[][8] = {{0, 1, 2, 1, 3, 2, 1, 2}, {0, 2, 1, 2, 3, 2, 1, 2}, {2, 1, 0, 1, 3, 1, 2, 1}, {0, 1, 2, 3, 2, 3, 1, 2}};
    constexpr double kStep = 0.5;
    const float spare = spare_of(context.part), extra = extra_of(context.part);
    const PitchRange range = gesture_range(Instrument::Harp);
    const int lift = static_cast<int>(std::lround(context.part.gesture.register_shift * 12.0 / kMaxRegisterShift));
    const int floor = std::clamp(57 + lift, range.low, range.high - 18);
    const float gain = (0.86f + 0.22f * roll(kGain)) * softness_of(context.part);
    const bool fresh = window_start_ < fresh_until_;
    const bool can_split = extra > 0.0f && 0.25 >= kShortestSplitSeconds * context.beats_per_second;
    const auto pitch = [&](double at, int rank) {
        const Chord& chord = context.harmony.chord_at(at + kEpsilon);
        const Colour colour = colour_of(chord, context.part.gesture.tone);
        int midi = rung(chord, colour, floor + (colour.higher ? 12 : 0), rank);
        while (midi > range.high) midi -= 12;
        return midi;
    };
    const auto steps = static_cast<std::uint32_t>(std::lround(cycle / kStep));
    int shape = 0, previous = -1;
    for (std::uint32_t step = 0; step < steps; ++step) {
        if (step % 8 == 0) {
            shape = static_cast<int>(fixed(kCells + step) * static_cast<float>(std::size(kShapes)));
            if (shape == previous) shape = (shape + 1) % static_cast<int>(std::size(kShapes));
            previous = shape;
        }
        const bool strong = step % 4 == 0;
        float chance = kMotifHarp * (1.0f - spare * (step % 2 ? kHarpSpareWeak : kHarpSpareStrong));
        chance += kHarpFill * extra * (1.0f - chance);
        if (!strong && fixed(kPerNote + step) >= chance) continue;
        if (!strong && !fresh && roll(kPerNote + step) < kMotifSkip) continue;
        const double at = window_start_ + kStep * step;
        const int rank = kShapes[shape][step % 8];
        const float velocity = (strong ? 0.62f : 0.48f) * gain * (1.0f + 0.07f * (2.0f * roll(kPerVelocity + step) - 1.0f));
        push({at, 0.44, pitch(at, rank), velocity});
        if (can_split && fixed(kOrnament + step) < kHarpSplit * extra) push({at + 0.25, 0.22, pitch(at + 0.25, rank + 1), 0.80f * velocity});
    }
    // Cada nota vibra hasta la siguiente, sin pasar del acorde.
    for (std::size_t i = 0; i < count_; ++i) {
        const double chord_end = notes_[i].start + context.harmony.beats_left(notes_[i].start + kEpsilon);
        const double next = i + 1 < count_ ? notes_[i + 1].start : window_end_;
        notes_[i].duration = std::max(0.15, std::min(chord_end, next) - 0.06 - notes_[i].start);
    }
}

// Las mismas células y contornos que en las frases, siempre iguales dentro del capítulo: solo la
// línea se adapta a cada acorde.
void LayerBreath::write_song_motif(const Context& context, double cycle) noexcept {
    constexpr Cell kPairs[] = {{3, {0.0, 1.0, 1.5}, {1.0, 0.5, 0.5}}, {3, {0.0, 0.5, 1.0}, {0.5, 0.5, 1.0}}, {2, {0.0, 1.5}, {1.5, 0.5}}, {3, {0.5, 1.0, 1.5}, {0.5, 0.5, 0.5}}};
    constexpr Cell kPulses[] = {{2, {0.0, 0.5}, {0.5, 0.5}}, {2, {0.0, 0.75}, {0.75, 0.25}}};
    sung_ += cycle;
    const std::uint32_t live = turn_;
    turn_ = kChapterKey | static_cast<std::uint32_t>(window_start_ / kChapterBeats + kEpsilon);
    contour_ = pick(static_cast<int>(std::size(kContours)), -1, kContour);
    Slots slots;
    std::size_t count = 0;
    if (cycle >= kBeatsPerBar) {
        count = write_rhythm(context, window_start_, static_cast<int>(cycle / kBeatsPerBar), 0, slots);
    } else {
        const Cell& cell = cycle < 2.0 ? kPulses[pick(static_cast<int>(std::size(kPulses)), -1, kCells)] : kPairs[pick(static_cast<int>(std::size(kPairs)), -1, kCells)];
        for (int i = 0; i < cell.count; ++i) {
            const double at = window_start_ + cell.start[i], end = at + cell.length[i];
            const double left = kEpsilon + context.harmony.beats_left(at + kEpsilon);
            slots[count++] = {at, std::min(end - at, left), false, &context.harmony.chord_at(at + kEpsilon)};
            if (left < end - at - kEpsilon) slots[count++] = {at + left, end - at - left, true, &context.harmony.chord_at(at + left + kEpsilon)};
        }
    }
    write_melody(context, slots, count, 0);
    turn_ = live;
    for (std::size_t i = 0; i < count_; ++i) notes_[i].velocity *= 0.90f + 0.16f * roll(kPerVelocity + static_cast<std::uint32_t>(i));
}

void LayerBreath::write_sparkle_motif(const Context& context, double cycle, float agitation) noexcept {
    constexpr double kSpots[] = {0.0, 0.75, 1.5, 2.0, 2.75, 3.5};
    const float spare = spare_of(context.part), extra = extra_of(context.part);
    float chance = kMotifSparkle * (1.0f - kSparkleSpare * spare);
    chance += (kSparkleExtra * extra + kSparkleAgitated * agitation) * (1.0f - chance);
    if (window_start_ < fresh_until_) chance = std::max(chance, kSparkleFresh);
    const double release = kReleaseSeconds * context.beats_per_second, shortest = kShortestSeconds * context.beats_per_second;
    std::uint32_t item = 0;
    const std::uint32_t live = turn_;
    for (double bar = 0.0; bar < cycle - kEpsilon; bar += kBeatsPerBar) {
        for (std::size_t s = 0; s < std::size(kSpots); ++s, ++item) {
            const double at = window_start_ + bar + kSpots[s];
            if (at >= window_end_ - kEpsilon) break;
            // El dibujo: la primera siempre, y de las demás, unas pocas que no cambian.
            if (item > 0 && fixed(kPerNote + item) >= 0.40f + 0.45f * extra - 0.20f * spare) continue;
            if (!(owed_ && item == 0) && roll(kPerNote + item) >= chance) continue;
            const double room = std::max(kEpsilon, context.harmony.beats_left(at + kEpsilon)) - release;
            if (room < shortest) continue;
            owed_ = false;
            // La misma altura en cada vuelta sobre el mismo acorde: sin mirar la nota anterior.
            const bool had_last = has_last_;
            has_last_ = false;
            turn_ = kChapterKey | static_cast<std::uint32_t>(window_start_ / kChapterBeats + kEpsilon);
            const int midi = sparkle_pitch(context, context.harmony.chord_at(at + kEpsilon), kPerPitch + item);
            turn_ = live;
            has_last_ = had_last;
            push({at, std::min(0.9, room), midi, (0.46f + 0.18f * roll(kPerVelocity + item)) * softness_of(context.part)});
        }
    }
}

// --- Nota pedal ---------------------------------------------------------------------------

// La nota que mejor aguanta toda la progresión, en la octava grave del instrumento. Las ventanas
// van desde el principio de la escena: todas las capas cambian a la vez.
//   Una sección   dura kHeldCycles vueltas; en las impares toca la segunda mejor, si es casi tan
//                 buena.
//   A y B         dura mientras no cambie la sección (A A es una sola nota), y la B tiene la suya.
void LayerBreath::write_held(const Context& context, double beat) noexcept {
    const HarmonyEngine& harmony = context.harmony;
    const int low = gesture_range(context.part.instrument).low;
    const std::array<double, 12> score = pedal_scores(harmony, 0);
    int pedal = best_pedal(score);
    double gap = kLegato;
    if (std::isfinite(harmony.next_change(0.0))) {
        HarmonyEngine::Span first = harmony.span_at(beat + kEpsilon);
        const int section = first.section;
        const double end = harmony.next_change(beat + kEpsilon);
        while (first.index > 0 && harmony.span(first.index - 1).section == section) first = harmony.span(first.index - 1);
        window_end_ = first.start;
        open_window(end);
        gap = kReleaseSeconds * context.beats_per_second; // La siguiente es otra: suelta antes de que entre
        if (section == 1) pedal = pedal_after(pedal_scores(harmony, 1), pedal, low);
    } else {
        const double whole = kHeldCycles * harmony.length_beats();
        const double turn = std::floor(beat / whole + kEpsilon);
        window_end_ = turn * whole;
        open_window((turn + 1.0) * whole);
        const int second = best_pedal(score, pedal);
        if (std::fmod(turn, 2.0) == 1.0 && score[static_cast<std::size_t>(second)] > 0.5) pedal = second;
    }
    const double length = window_end_ - window_start_;
    const int midi = low + mod12(pedal - low);
    const bool struck = context.part.instrument == Instrument::Harp || context.part.instrument == Instrument::Celesta;
    const double every = struck ? std::max(kHeldStrikeBeats, length / static_cast<double>(kMaxNotes)) : length;
    for (double at = window_start_; at < window_end_ - kEpsilon; at += every) {
        const bool last = at + every > window_end_ - kEpsilon;
        push({at, std::min(every, window_end_ - at) - (last ? gap : kLegato), midi, kHeldVelocity});
    }
}

// --- Cello y viola ----------------------------------------------------------------------

void LayerBreath::write_sustained(const Context& context) noexcept {
    const bool bass = context.part.instrument == Instrument::Cello;
    const float swing = roll(kGain);
    float gain = bass ? 1.0f + kBassDynamics * (2.0f * swing - 1.0f) : 0.92f + 0.14f * swing;
    const bool fresh = window_start_ < fresh_until_;
    const float contained = kPadContainedChance + kPadSpareContained * spare_of(context.part);
    if (!bass && !fresh && roll(kDensity) < contained) gain *= kPadContained;
    gain *= softness_of(context.part);
    for (std::size_t i = 0; i < count_; ++i) {
        BreathNote& note = notes_[i];
        const auto item = static_cast<std::uint32_t>(i);
        note.velocity *= gain * (1.0f + 0.04f * (2.0f * roll(kPerVelocity + item) - 1.0f));
        if (!bass) continue;
        // Toma aire antes del cambio de acorde, nunca dos veces igual.
        const double left = context.harmony.beats_left(note.start);
        if (note.duration > left - 0.25) {
            const double breath = kBowBreathSeconds * context.beats_per_second * roll(kPerNote + item);
            note.duration = std::max(0.5 * note.duration, note.duration - breath);
        }
    }
    if (bass || fresh || count_ < 2 || roll(kLate) >= kPadLateChance) return;
    // Una voz entra tarde mientras otra sostiene el acorde: el centro no se vacía.
    const auto voice = static_cast<std::size_t>(pick(static_cast<int>(count_), -1, kLateVoice));
    BreathNote late = notes_[voice];
    const double delay = (0.25 + 0.35 * roll(kLateBeats)) / context.part.gesture.time_scale;
    if (late.duration < 1.5) return;
    bool covered = false;
    for (std::size_t i = 0; i < count_; ++i) {
        covered = covered || (i != voice && notes_[i].start < late.start + 0.1 && notes_[i].end() > late.start + delay);
    }
    if (!covered) return;
    erase(voice);
    late.start += delay;
    late.duration -= delay;
    push(late);
}

// --- Arpa -------------------------------------------------------------------------------

// Las notas de cada acorde son las escritas; cambian el orden y las que callan. Con el gesto
// lento, el dibujo va en negras y no pasa de la mitad; con el rápido, en semicorcheas y se da
// dos veces.
void LayerBreath::write_harp(const Context& context) noexcept {
    enum Shape { Written, Rising, Falling, Broken, kShapes };
    const bool fresh = window_start_ < fresh_until_;
    const float density = kHarpDensity + kHarpDensitySpread * roll(kDensity);
    const float gain = (0.86f + 0.22f * roll(kGain)) * softness_of(context.part);
    const float spare = spare_of(context.part), extra = extra_of(context.part);
    const double scale = context.part.gesture.time_scale;
    const bool slow = scale < 1.0, quick = scale > 1.0;
    const bool can_split = extra > 0.0f && !quick && 0.25 / scale >= kShortestSplitSeconds * context.beats_per_second;
    const std::array<BreathNote, kMaxNotes> written = notes_;
    const std::size_t total = count_;
    count_ = 0;
    for (std::size_t from = 0; from < total;) {
        const double chord_end = std::min(window_end_, written[from].start + context.harmony.beats_left(written[from].start));
        std::size_t to = from;
        std::array<int, kMaxNotes> ladder{};
        std::size_t rungs = 0;
        for (; to < total && written[to].start < chord_end - kEpsilon; ++to) ladder[rungs++] = written[to].midi;
        if (to == from) break; // Imposible con beats_left() > 0
        std::sort(ladder.begin(), ladder.begin() + static_cast<std::ptrdiff_t>(rungs));
        rungs = static_cast<std::size_t>(std::unique(ladder.begin(), ladder.begin() + static_cast<std::ptrdiff_t>(rungs)) - ladder.begin());
        if (turn_ > 1) shape_ = pick(kShapes, shape_, kCells + static_cast<std::uint32_t>(from));

        BreathNote previous;
        bool has_previous = false;
        const auto ring_until = [&](double end) { // Vibra hasta la siguiente que suena
            previous.duration = std::max(previous.duration, end - 0.06 - previous.start);
            push(previous);
        };
        const auto strike = [&](const BreathNote& note) {
            if (has_previous) ring_until(note.start);
            previous = note;
            has_previous = true;
        };
        const std::size_t size = to - from;
        const std::size_t steps = slow ? (size + 1) / 2 : quick ? 2 * size : size;
        for (std::size_t step = 0; step < steps; ++step) {
            const auto item = static_cast<std::uint32_t>((quick ? 2 * from : from) + step);
            BreathNote note = written[from + (slow ? 2 * step : quick ? step / 2 : step)];
            note.midi = written[from + step % size].midi;
            note.duration /= scale;
            if (quick && step % 2 == 1) {
                note.start += 0.25;
                note.velocity *= 0.86f;
            }
            const bool downbeat = std::fmod(note.start, kBeatsPerBar) == 0.0;
            float chance = downbeat ? kHarpDownbeat : step == 0 ? kHarpChordStart : density;
            if (spare > 0.0f && !downbeat && step > 0) chance *= 1.0f - spare * (step % 2 == 1 ? kHarpSpareWeak : kHarpSpareStrong);
            chance += kHarpFill * extra * (1.0f - chance);
            if (!fresh && roll(kPerNote + item) >= chance) continue;
            switch (shape_) {
                case Rising: note.midi = ladder[bounce(step, rungs)]; break;
                case Falling: note.midi = ladder[rungs - 1 - bounce(step, rungs)]; break;
                case Broken: note.midi = ladder[broken(step, rungs)]; break;
                default: break;
            }
            note.velocity *= gain * (1.0f + 0.07f * (2.0f * roll(kPerVelocity + item) - 1.0f));
            strike(note);
            // Bordadura: la nota vecina del acorde, a mitad de camino de la siguiente.
            BreathNote turn = note;
            turn.start += 0.25 / scale;
            if (!can_split || turn.start > chord_end - 0.1 || roll(kOrnament + item) >= kHarpSplit * extra) continue;
            const Chord& chord = context.harmony.chord_at(note.start);
            const PitchRange range = gesture_range(Instrument::Harp);
            const Colour colour = colour_of(chord, context.part.gesture.tone);
            const int above = lowest_in(chord, colour, note.midi + 1), below = highest_in(chord, colour, note.midi - 1);
            turn.midi = (roll(kOrnamentPitch + item) < 0.6f && above <= range.high) || below < range.low ? above : below;
            turn.duration = 0.22 / scale;
            turn.velocity *= 0.80f;
            strike(turn);
        }
        if (has_previous) ring_until(chord_end);
        from = to;
    }
}

// --- Celesta ----------------------------------------------------------------------------

// Séptimas, novenas y sextas antes que la tríada, mejor en la octava alta. En las tríadas
// las toma de la escala del acorde, salvo la novena menor, que chocaría.
int LayerBreath::sparkle_pitch(const Context& context, const Chord& chord, std::uint32_t item) const noexcept {
    const int lift = lift_of(context.part, kSparkleLow, kSparkleHigh);
    const int low = kSparkleLow + lift, high = kSparkleHigh + lift;
    const bool triad = chord.tone_count == 3 && (has_interval(chord, 3) || has_interval(chord, 4));
    const Tone tone = context.part.gesture.tone;
    const Colour colour = colour_of(chord, tone);
    const auto weight = [&](int midi) {
        const int interval = mod12(midi - chord.root_pc);
        double w = 0.0;
        if (tone != Tone::Natural) {
            w = in_colour(chord, colour, midi) ? 1.0 : 0.0;
        } else if (has_interval(chord, interval)) {
            w = colour_weight(chord, interval);
        } else if (triad && (interval == 2 || interval >= 10) &&
                   std::find(chord.scale.begin(), chord.scale.end(), interval) != chord.scale.end()) {
            w = 3.5;
        }
        if (midi >= 84 + lift) w *= 1.4;
        if (has_last_) w *= midi == last_.midi ? 0.1 : std::exp(-std::abs(midi - last_.midi) / 8.0);
        return w;
    };
    double total = 0.0;
    for (int midi = low; midi <= high; ++midi) total += weight(midi);
    double left = roll(item) * total;
    int chosen = nearest_tone(chord, 84 + lift);
    for (int midi = low; midi <= high; ++midi) {
        const double w = weight(midi);
        if (w <= 0.0) continue;
        chosen = midi;
        if ((left -= w) < 0.0) break;
    }
    return chosen;
}

void LayerBreath::write_sparkle(const Context& context, float agitation) noexcept {
    const double beat = window_start_;
    const auto bar = kBarKey | static_cast<std::uint32_t>(bar_of(beat) / kBeatsPerBar);
    float chance = unit(seed_, bar, kGain) < kSparkleEmptyBar ? 0.04f : kSparkleDensity + kSparkleSpread * unit(seed_, bar, kDensity);
    const float spare = spare_of(context.part), extra = extra_of(context.part);
    if (struck_) chance *= kSparkleAfterStrike + kSparkleRepeat * extra;
    chance = chance * (1.0f - kSparkleSpare * spare) + kSparkleExtra * extra;
    chance += kSparkleAgitated * agitation;
    if (beat < fresh_until_) chance = std::max(chance, kSparkleFresh);
    const double room = context.harmony.beats_left(beat) - kReleaseSeconds * context.beats_per_second;
    const double shortest = kShortestSeconds * context.beats_per_second;
    const bool echo = has_last_ && last_.start > beat - shortest; // Acaba de sonar al tocarla
    struck_ = (owed_ || roll(kPerNote) < chance) && room > shortest && !echo;
    if (!struck_) return;
    owed_ = false;
    const Chord& chord = context.harmony.chord_at(beat);
    const float velocity = (0.46f + 0.18f * roll(kPerVelocity)) * softness_of(context.part);
    const int midi = sparkle_pitch(context, chord, kPitch);
    push({beat, std::min(0.9, room), midi, velocity});
    // Con un trazo rizado, a veces una segunda chispa antes del pulso siguiente.
    const double half = 0.5 * (window_end_ - beat);
    if (extra <= 0.0f || half < kShortestSplitSeconds * context.beats_per_second || room - half < shortest || roll(kOrnament) >= kSparkleSplit * extra) return;
    const int second = sparkle_pitch(context, chord, kOrnamentPitch);
    if (second != midi) push({beat + half, std::min(0.9, room - half), second, 0.8f * velocity});
}

// --- Clarinete --------------------------------------------------------------------------

// La primera frase es el canto escrito, desde donde vaya el patrón.
void LayerBreath::write_first_phrase(const Context& context, double beat) noexcept {
    const double bar = bar_of(beat);
    open_window(bar); // Solo para que cambie la vuelta
    const int bars = 2 + pick(3, -1, kBars) + (beat - bar > 2.0 ? 1 : 0);
    window_end_ = std::min(bar + kBeatsPerBar * bars, context.harmony.next_change(beat + kUpbeat));
    copy_part(context, bar, window_end_);
    for (std::size_t i = 0; i < count_; ++i) {
        notes_[i].velocity *= phrase_arc((notes_[i].start - beat) / (window_end_ - beat));
    }
}

void LayerBreath::write_phrase(const Context& context, double beat) noexcept {
    // `length` es lo que dura un compás de la frase: a la mitad de velocidad, dos de los reales.
    const double scale = context.part.gesture.time_scale, length = kBeatsPerBar / scale;
    const double bar = bar_of(beat, std::min(length, kBeatsPerBar));
    window_end_ = beat;
    open_window(beat);
    int bars = 2 + pick(scale < 1.0 ? 2 : 3, -1, kBars);
    if (scale > 1.0) bars *= 2; // Las frases rápidas llevan más notas, no son más cortas
    if (beat - bar > 0.5 * length) ++bars;
    // Se cierra antes de que entre otra sección, aunque quede más corta.
    const double change = context.harmony.next_change(beat + kUpbeat);
    if (bar + length * bars > change) bars = std::max(1, static_cast<int>((change - bar) / length + kEpsilon));
    window_end_ = std::min(bar + length * bars, change);
    resting_ = false;
    contour_ = pick(static_cast<int>(std::size(kContours)), contour_, kContour);
    Slots slots;
    // Con ritmo, contorno y armonía cambiantes es rarísimo que salga una frase reciente;
    // si ocurre, se escribe otra.
    for (std::uint32_t attempt = 0; attempt < 4; ++attempt) {
        const std::uint32_t salt = attempt << 16;
        count_ = 0;
        write_melody(context, slots, write_rhythm(context, beat, bars, salt, slots), salt);
        std::uint32_t mark = mix(static_cast<std::uint32_t>(count_));
        for (std::size_t i = 0; i < count_; ++i) {
            const double at = 16.0 * (notes_[i].start - bar);
            mark = mix(mark ^ (static_cast<std::uint32_t>(std::lround(at)) << 8) ^ static_cast<std::uint32_t>(notes_[i].midi));
        }
        if (std::find(phrases_.begin(), phrases_.end(), mark) != phrases_.end()) continue;
        phrases_[phrase_count_++ % phrases_.size()] = mark;
        break;
    }
}

std::size_t LayerBreath::write_rhythm(const Context& context, double beat, int bars, std::uint32_t salt,
                                      Slots& slots) noexcept {
    std::size_t count = 0;
    const double shortest = kShortestSeconds * context.beats_per_second;
    // Un hueco por acorde: la línea sigue o se mueve al cambiar la armonía.
    const auto add = [&](double start, double end) {
        end = std::min(end, window_end_); // Solo recorta una frase que no cabe en su sección
        for (double at = start; at < end - kEpsilon && count < slots.size();) {
            double chord_at = at, until = at + context.harmony.beats_left(at);
            if (until - at < shortest) { // A punto de cambiar: anticipa el acorde siguiente
                chord_at = until + kEpsilon;
                until += context.harmony.beats_left(chord_at);
            }
            until = std::min(until, end);
            slots[count++] = {at, until - at, at != start, &context.harmony.chord_at(chord_at)};
            at = until;
        }
    };
    // Los ritmos están escritos en compases de la frase; `unit` los pasa a beats reales.
    const double unit = 1.0 / context.part.gesture.time_scale;
    const float spare = spare_of(context.part), extra = extra_of(context.part);
    const double first_bar = bar_of(beat, std::min(unit, 1.0) * kBeatsPerBar);
    double resume = first_bar; // Donde acaba lo escrito a mano para entrar a mitad de compás
    int first = 0;
    const double inside = (beat - first_bar) / unit;
    if (inside > kEpsilon) {
        // Entra ya, llega a una corchea de la rejilla y completa el compás.
        const double grid = std::ceil(2.0 * inside) / 2.0 + (roll(salt | kSplit) < 0.5f ? 0.5 : 1.0);
        resume = first_bar + grid * unit;
        add(beat, resume);
        const double left = kBeatsPerBar - grid;
        if (left >= 1.5) {
            add(resume, resume + unit);
            add(resume + unit, first_bar + kBeatsPerBar * unit);
        } else if (left > 0.0) {
            add(resume, first_bar + kBeatsPerBar * unit);
        }
        first = 1;
    }
    int previous = -1;
    for (int b = first; b < bars; ++b) {
        const bool opening = b == 0, ending = b == bars - 1;
        const std::uint32_t item = salt | (kCells + static_cast<std::uint32_t>(b));
        const Cell* cell = nullptr;
        if (opening) {
            cell = &kOpenings[pick(static_cast<int>(std::size(kOpenings)), -1, item)];
        } else if (ending) {
            cell = &kEndings[pick(static_cast<int>(std::size(kEndings)), -1, item)];
        } else {
            previous = pick(static_cast<int>(std::size(kMiddles)), previous, item);
            cell = &kMiddles[previous];
        }
        const double bar = first_bar + kBeatsPerBar * unit * b;
        for (int i = 0; i < cell->count; ++i) {
            const std::uint32_t detail = salt | (kOrnament + static_cast<std::uint32_t>(8 * b + i));
            const double from = cell->start[i];
            double to = from + cell->length[i];
            // Un trazo liso liga una nota con la siguiente; uno rizado parte en dos las largas.
            while (spare > 0.0f && i + 1 < cell->count && cell->start[i + 1] == to && roll(detail) < kSongJoined * spare) {
                ++i;
                to += cell->length[i];
            }
            const double start = std::max(bar + from * unit, resume), end = bar + to * unit;
            if (end - start < 0.25) continue;
            // Mitades en corcheas enteras: la segunda, o es de paso (hasta media) o es un apoyo.
            const double middle = start + 0.5 * std::ceil((end - start) / unit) * unit;
            if (extra > 0.0f && !ending && end - start >= unit && end - middle >= kShortestSplitSeconds * context.beats_per_second &&
                roll(detail) < kSongSplit * extra) {
                add(start, middle);
                add(middle, end);
            } else {
                add(start, end);
            }
        }
    }
    return count;
}

// La línea que mejor sigue el contorno cantando con naturalidad, con los mismos criterios que
// el canto del arreglador: notas del acorde en las largas, de paso por grados en las cortas.
void LayerBreath::write_melody(const Context& context, const Slots& slots, std::size_t count, std::uint32_t salt) noexcept {
    if (count == 0) return;
    const Tone tone = context.part.gesture.tone;
    // Las luces cantan algo más arriba, hasta donde llegue el instrumento.
    const int room = std::max(0, gesture_range(context.part.instrument).high - kSongHigh);
    const int shifted = lift_of(context.part, kSongLow, kSongHigh);
    const int lift_by = tone == Tone::Light ? std::min(shifted + 5, room) : shifted, lowest_note = kSongLow + lift_by;
    // Nota larga: la que ya se oye como apoyo y tiene que ser del acorde.
    const double long_note = std::min(1.0, 1.0 / context.part.gesture.time_scale);
    constexpr double kNever = std::numeric_limits<double>::infinity();
    std::array<double, kSongPitches> cost{}, before{};
    std::array<std::array<std::uint8_t, kSongPitches>, kMaxSlots> back{};
    std::array<bool, kSongPitches> passing{}, was_passing{};
    const double from = slots[0].start, span = slots[count - 1].start - from;
    const double lift = 3.0 * roll(salt | kLift) - 1.5;
    for (std::size_t n = 0; n < count; ++n) {
        const Slot& slot = slots[n];
        const Chord& chord = *slot.chord;
        const bool strong = slot.length >= long_note || slot.tied || n + 1 == count || n == 0;
        const double target = lift_by + lift + contour_at(contour_, span > 0.0 ? (slot.start - from) / span : 0.0);
        const Colour colour = colour_of(chord, tone);
        for (std::size_t p = 0; p < kSongPitches; ++p) {
            const int midi = lowest_note + static_cast<int>(p);
            const int interval = mod12(midi - chord.root_pc);
            const bool belongs = has_interval(chord, interval);
            const bool in_scale = std::find(chord.scale.begin(), chord.scale.end(), interval) != chord.scale.end();
            passing[p] = !belongs;
            cost[p] = kNever;
            if (strong ? !belongs : !in_scale) continue;
            double lowest = n == 0 ? 0.0 : kNever;
            for (std::size_t q = 0; n > 0 && q < kSongPitches; ++q) {
                if (before[q] == kNever) continue;
                const int leap = std::abs(static_cast<int>(p) - static_cast<int>(q));
                double move = slot.tied && leap == 0 ? 0.0 : leap_cost(leap);
                if ((was_passing[q] || passing[p]) && (leap == 0 || leap > 2)) move += 6.0;
                if (before[q] + move < lowest) {
                    lowest = before[q] + move;
                    back[n][p] = static_cast<std::uint8_t>(q);
                }
            }
            const auto item = salt | (kPerPitch + static_cast<std::uint32_t>(32 * n + p));
            cost[p] = lowest + 0.35 * std::abs(midi - target) + (mod12(midi) == bass_pc(chord) ? 0.8 : 0.0) +
                      (interval == 7 ? 0.3 : 0.0) + 0.6 * roll(item);
            if (tone != Tone::Natural && strong && !in_colour(chord, colour, midi)) cost[p] += kOffColour;
        }
        before = cost;
        was_passing = passing;
    }
    std::array<int, kMaxSlots> melody{};
    std::size_t at = static_cast<std::size_t>(std::min_element(before.begin(), before.end()) - before.begin());
    if (before[at] == kNever) return;
    for (std::size_t n = count; n-- > 0;) {
        melody[n] = lowest_note + static_cast<int>(at);
        at = back[n][at];
    }

    for (std::size_t n = 0; n < count;) {
        const Slot& first = slots[n];
        const int midi = melody[n];
        double end = first.start + first.length;
        for (++n; n < count && slots[n].tied && melody[n] == midi; ++n) end = slots[n].start + slots[n].length;
        const bool last = n == count;
        const bool changes = last || context.harmony.beats_left(end - 0.01) < 0.02; // Suelta antes del cambio
        const double gap = changes ? kReleaseSeconds * context.beats_per_second : kLegato;
        const float base = ((first.length >= long_note ? 0.66f : 0.56f) + 0.012f * static_cast<float>(std::clamp(midi - lift_by - 74, -4, 7))) *
                           softness_of(context.part);
        push({first.start, end - gap - first.start, midi,
              base * phrase_arc((first.start - from) / (window_end_ - from)) * (last ? 0.92f : 1.0f)});
    }
}

// --- Sonar ya ---------------------------------------------------------------------------

// Lo que ya debería estar sonando se retoma desde `beat`; lo que ha pasado se descarta.
void LayerBreath::retake(const Context& context, double beat) noexcept {
    const double shortest = kShortestSeconds * context.beats_per_second;
    std::size_t kept = 0;
    for (std::size_t i = 0; i < count_; ++i) {
        BreathNote note = notes_[i];
        if (note.start < beat - kEpsilon) {
            if (note.end() < beat + shortest) {
                last_ = {beat - 1.0, 0.0, note.midi, note.velocity}; // Solo la altura, para sound_now(): no ha sonado
                has_last_ = true;
                continue;
            }
            note.duration = note.end() - beat;
            note.start = beat;
        }
        notes_[kept++] = note;
    }
    count_ = kept;
}

void LayerBreath::resume(const Context& context, double beat) noexcept {
    if (!sustains(context.part.instrument)) return; // Lo que se pulsó ya no vuelve
    const double shortest = kShortestSeconds * context.beats_per_second;
    const double release = kReleaseSeconds * context.beats_per_second;
    const auto chord_end = [&](double at) {
        return std::max(at + kEpsilon, std::round(64.0 * (at + context.harmony.beats_left(at + kEpsilon))) / 64.0);
    };
    const auto enter = [&](double end, int midi, float velocity) {
        const double seconds = (end - beat) / context.beats_per_second;
        insert({beat, end - beat, midi, velocity, static_cast<float>(std::min(kReentrySeconds, 0.4 * seconds))});
    };
    for (BreathNote& note : recent_) {
        if (!(note.duration > 0.0) || note.start > beat || note.end() < beat + shortest) continue;
        const BreathNote whole = note;
        note.duration = 0.0; // Desde aquí cuentan las que se escriben ahora
        const Chord& now = context.harmony.chord_at(beat + kEpsilon);
        if (in_chord(now, whole.midi)) {
            double end = std::min(whole.end(), chord_end(beat));
            while (end < whole.end() - kEpsilon && (context.part.gesture.held || in_chord(context.harmony.chord_at(end + kEpsilon), whole.midi))) {
                end = std::min(whole.end(), chord_end(end));
            }
            enter(end, whole.midi, whole.velocity);
            continue;
        }
        // El acorde ha cambiado durante el silencio, o era una nota de paso.
        const int midi = nearest_tone(now, whole.midi);
        double until = std::min(whole.end(), chord_end(beat));
        if (!context.part.gesture.held) {
            enter(std::max(beat + 0.5 * shortest, until - (until < whole.end() ? release : 0.0)), midi, whole.velocity);
            continue;
        }
        // La pedal entra por el acorde de este instante y vuelve a su nota en cuanto esta sea del
        // acorde o la prestada deje de serlo.
        while (until < whole.end() - kEpsilon && !in_chord(context.harmony.chord_at(until + kEpsilon), whole.midi) &&
               in_chord(context.harmony.chord_at(until + kEpsilon), midi)) {
            until = std::min(whole.end(), chord_end(until));
        }
        enter(until - (until < whole.end() - kEpsilon ? kLegato : 0.0), midi, whole.velocity);
        if (until < whole.end() - shortest) insert({until, whole.end() - until, whole.midi, whole.velocity});
    }
}

// Si nada suena ni está a punto de sonar, inserta una nota de la armonía de este instante.
void LayerBreath::sound_now(const Context& context, double beat) noexcept {
    const double shortest = kShortestSeconds * context.beats_per_second;
    const BreathNote* const coming = next();
    if (coming && coming->start <= beat + shortest) return;
    const bool struck = context.part.instrument == Instrument::Harp || context.part.instrument == Instrument::Celesta;
    if (has_last_ && last_.start <= beat && (struck ? last_.start > beat - shortest : last_.end() > beat + shortest)) return;

    const double release = kReleaseSeconds * context.beats_per_second;
    double chord_at = beat, chord_end = beat + context.harmony.beats_left(beat);
    if (chord_end - release < beat + shortest) { // A punto de cambiar: ya con el acorde siguiente
        chord_at = chord_end + kEpsilon;
        chord_end += context.harmony.beats_left(chord_at);
    }
    const Chord& chord = context.harmony.chord_at(chord_at);
    BreathNote note;
    note.start = beat;
    note.velocity = 0.60f;
    if (context.part.instrument == Instrument::Celesta) {
        note.midi = sparkle_pitch(context, chord, kPitch);
        owed_ = false;
        struck_ = true;
    } else if (coming) {
        note.midi = nearest_tone(chord, coming->midi);
        note.velocity = coming->velocity;
    } else {
        const int section = context.harmony.has_sections() ? context.harmony.span_at(chord_at).section : 0;
        const PatternEvent& event = context.pattern_in(section)[0];
        note.midi = nearest_tone(chord, has_last_ ? last_.midi : resolve_note(event.note, chord, context.part.register_base));
        if (!has_last_ && context.part.gesture.register_shift != 0) note.midi = climb(chord, note.midi, ladder_steps(context.part, chord, note.midi, note.midi));
    }
    if (context.part.gesture.tone != Tone::Natural && context.part.instrument != Instrument::Cello && context.part.instrument != Instrument::Celesta) {
        const Colour colour = colour_of(chord, context.part.gesture.tone);
        const int up = lowest_in(chord, colour, note.midi), down = highest_in(chord, colour, note.midi);
        note.midi = (up - note.midi < note.midi - down ? up : down) + (colour.higher ? 12 : 0);
    }
    if (context.part.gesture.register_shift != 0 || context.part.gesture.tone != Tone::Natural) { // La nota más próxima del acorde pudo quedar fuera
        const PitchRange range = gesture_range(context.part.instrument);
        while (note.midi < range.low) note.midi += 12;
        while (note.midi > range.high) note.midi -= 12;
    }
    double end = std::min(chord_end - release, beat + (struck ? 0.9 : 2.0));
    if (coming) end = std::min(end, coming->start - kLegato);
    note.duration = std::max(end - beat, 0.5 * shortest);

    if (count_ == kMaxNotes) return;
    std::move_backward(notes_.begin() + static_cast<std::ptrdiff_t>(next_), notes_.begin() + static_cast<std::ptrdiff_t>(count_),
                       notes_.begin() + static_cast<std::ptrdiff_t>(count_) + 1);
    notes_[next_] = note;
    ++count_;
}

} // namespace chroma
