#include "chroma/engine.h"

#include <algorithm>
#include <cmath>
#include <numbers>
#include <span>
#include <type_traits>
#include <utility>

#include "chroma/denormals.h"
#include "chroma/mirror_voice.h"
#include "instrument_profiles.h"
#include "viola_body_ir.h"

namespace chroma {
namespace {

constexpr double kSmoothingSeconds = 0.020;
constexpr double kPanSmoothingSeconds = 0.050;
// Apertura a fondo: cada lado se va casi del todo, pero nunca a un solo oído.
constexpr float kSpreadReach = 0.85f;
constexpr double kSideTailSeconds = 0.25; // Lo que tardan en apagarse la caja y el filtro de un lado
constexpr double kBowTailSeconds = 1.0;   // En una capa de arco, también los modos graves
// Seis trazos de arco apilados no suenan seis veces más: cada uno cede un poco. Tres, 3 dB; seis, 5 dB.
constexpr float kStackPower = -0.30f;
constexpr double kStackSeconds = 0.120;
// Gotas sueltas. La fuerza va al volumen y al timbre de cada nota; hasta la más floja se oye.
constexpr float kPluckSoftest = 0.12f;
// Las que ya resuenan en la capa hacen que la nueva entre algo más floja: seis a la vez, 5 dB. Ninguna cambia después de pulsada.
constexpr float kPluckStackPower = -0.35f;
constexpr float kPluckDull = 0.18f, kPluckBright = 0.92f; // `expression` de la voz, en los dos extremos
constexpr double kSendSmoothingSeconds = 0.060; // Un matiz entra como agua, no como un interruptor
constexpr double kLevelSmoothingSeconds = 0.040; // Al arrastrar una mancha no se oyen escalones
// Más lento: cambiar la profundidad mueve el retardo, y eso también desafina.
constexpr double kWobbleSmoothingSeconds = 0.150;
constexpr double kLayerFadeInSeconds = 0.025;
constexpr double kLayerFadeOutSeconds = 0.030;
constexpr double kMinJoinSeconds = 0.060; // Restos de nota más cortos no se retoman
constexpr float kReentrySeconds = 0.160f; // Rampa de una nota escrita al salir de un hueco, como en breath.cpp
constexpr double kStrumBeats = 0.12;      // Las notas de un acorde no entran a la vez exacta
constexpr double kGestureGrid = 0.5;      // Beats: un gesto nuevo entra en la corchea siguiente

constexpr double kTremoloHz = 5.2;
constexpr float kTremoloDepth = 0.65f;
// Un retardo que oscila D segundos a f Hz desafina como mucho pi * f * D.
constexpr double kWobbleHz = 4.3;
constexpr double kWobbleSeconds = 0.0019; // ~45 cents
// Cada capa oscila a un ritmo algo distinto para que no latan todas a la vez.
constexpr double kLfoSpread = 0.03;
constexpr double kMinCutoffHz = 350.0;
constexpr double kMaxCutoffHz = 12000.0;
constexpr double kFilterQ = 0.9;
// La IR tiene RMS unidad, pero sus resonancias (+13 dB) caen justo donde la cuerda
// tiene más energía. Se compensa aquí, ya incluido en los coeficientes.
constexpr float kBodyGain = 0.262f;
// Igualan el volumen percibido (ponderación A) con el de la viola; los fija dsp_test.
constexpr float kCelloBodyGain = 0.335f;
// Modos graves del cello, ajustados de oído. Los medidos (kCelloLowModes, 103 y 200 Hz)
// dejaban sin cuerpo el registro del bajo, Do2-Si2. Son más anchos que aquellos para no
// abrir un hueco en 100-130 Hz, donde la IR cuenta con ellos.
constexpr std::array<BodyMode, 2> kCelloVoicedModes{{{68.0f, 1.0f, 15.0f}, {165.0f, 1.2f, 11.0f}}};
constexpr float kHarpBodyGain = 0.0973f;

// Agitación: el trémolo y el wobble que pide el gesto, o cuánto se mueven la expresión y el
// filtro. Un temblor sostenido la deja a medias; sacudir el lápiz la lleva al máximo.
constexpr double kTravelSeconds = 0.5;     // Memoria del movimiento
constexpr double kAgitationSeconds = 0.8;  // Lo que tarda en calmarse
constexpr double kLevelSeconds = 0.10;     // Lo que tarda en caer el nivel que ve la UI
constexpr float kCalmShake = 0.15f, kFullShake = 0.85f;
constexpr float kCalmTravel = 0.25f, kFullTravel = 1.25f;

// Cuánto se separan los dos lados en las primeras reflexiones. En mono no cambia nada.
constexpr float kRoomSide = 1.6f;
// El cuerpo de cada instrumento crece con su envío hasta un tope: más sala no lo ensancha sin fin.
constexpr float kBodyPerSend = 1.2f, kMostBody = 0.26f;
// La cola es solo una parte de la sala: el Agua, que no pasa por las reflexiones, entra con más nivel.
constexpr float kWaterToRoom = 1.40f;

constexpr float kMirrorTouch = 0.6f; // El roce de un reflejo, respecto al de su nota

// Lo que el arco de la pieza quita en su punto más recogido. Nunca añade: en lo más alto, la mezcla
// queda como sin arco y el limitador sigue dormido.
constexpr float kArcQuiet = 0.75f;  // Volumen: -2,5 dB
constexpr float kArcClosed = 0.05f; // Filtro: un cuarto de octava menos
constexpr float kArcFar = 0.80f;    // Reflexiones y roces: algo más lejos
constexpr double kArcSmoothingSeconds = 0.40; // Al cambiar de escena, el arco nuevo entra poco a poco

// Bus maestro. Por debajo de kLimiterThreshold es totalmente lineal. El margen
// hasta kSaturationKnee deja pasar limpios los picos que el limitador aún no ha
// frenado; si ambos coinciden, la saturación los recorta y se oyen como clicks.
constexpr float kMasterGain = 0.85f;      // Headroom: -1.4 dB
constexpr float kLimiterThreshold = 0.50f; // -6 dBFS
constexpr float kSaturationKnee = 0.70f;   // -3.1 dBFS
constexpr float kCeiling = 0.98f;          // -0.2 dBFS: la salida nunca lo supera
constexpr double kLimiterAttackSeconds = 0.001;
constexpr double kLimiterReleaseSeconds = 0.150;
constexpr double kLimiterSmoothingSeconds = 0.001;

float read_unit(const std::atomic<float>& parameter) noexcept {
    const float value = parameter.load(std::memory_order_relaxed);
    if (!(value > 0.0f)) return 0.0f; // También descarta NaN
    return std::min(value, 1.0f);
}

float read_pan(const std::atomic<float>& parameter) noexcept {
    const float value = parameter.load(std::memory_order_relaxed);
    if (!(value >= -1.0f)) return value < -1.0f ? -1.0f : 0.0f; // NaN: al centro
    return std::min(value, 1.0f);
}

float read_level(const std::atomic<float>& parameter) noexcept {
    const float value = parameter.load(std::memory_order_relaxed);
    return std::isnan(value) ? 1.0f : std::clamp(value, 0.0f, kMaxLevel);
}

// Las que duran mientras se sostienen; las demás se apagan solas.
bool sustains(Instrument instrument) noexcept { return instrument != Instrument::Harp && instrument != Instrument::Celesta; }

// Última red de seguridad: recta hasta el codo y tanh hacia el techo, con
// pendiente continua en la unión.
float soft_clip(float x) noexcept {
    const float magnitude = std::abs(x);
    if (magnitude <= kSaturationKnee) return x;
    constexpr float kRoom = kCeiling - kSaturationKnee;
    return std::copysign(
        kSaturationKnee + kRoom * std::tanh((magnitude - kSaturationKnee) / kRoom), x);
}

struct Range {
    int lowest, highest;
};

Range range_of(const LayerConfig& config) noexcept {
    switch (config.instrument) {
        case Instrument::Cello: return {kCello.lowest_midi, kCello.highest_midi};
        case Instrument::Harp: return {HarpVoice::kLowestMidi, HarpVoice::kHighestMidi};
        case Instrument::Clarinet: return {ClarinetVoice::kLowestMidi, ClarinetVoice::kHighestMidi};
        case Instrument::Celesta: return {CelestaVoice::kLowestMidi, CelestaVoice::kHighestMidi};
        case Instrument::Viola: break;
    }
    return {config.preset.lowest_midi, config.preset.highest_midi};
}

int fold_into_range(int midi, const LayerConfig& config) noexcept {
    const Range range = range_of(config);
    while (midi > range.highest) midi -= 12;
    while (midi < range.lowest) midi += 12;
    return midi;
}

// Cada capa que nace improvisa por su cuenta.
std::uint32_t layer_seed(std::uint32_t seed, std::uint32_t birth) noexcept {
    return seed * 0x9e3779b1u + birth * 0x85ebca77u;
}

// Donde el trazo está borrado, el arco no toca la cuerda.
BowPoint played(const BowStroke& stroke, double beat) noexcept {
    BowPoint at = stroke.at(beat);
    if (!stroke.is_open(beat)) at.pressure = 0.0f;
    return at;
}

float ramp(float value, float from, float to) noexcept {
    return std::clamp((value - from) / (to - from), 0.0f, 1.0f);
}

} // namespace

IInstrumentVoice& Engine::Voice::of(Instrument instrument) noexcept {
    switch (instrument) {
        case Instrument::Cello: return cello;
        case Instrument::Harp: return harp;
        case Instrument::Clarinet: return clarinet;
        case Instrument::Celesta: return celesta;
        case Instrument::Viola: break;
    }
    return viola;
}

void Engine::prepare(double sample_rate, double bpm) {
    sample_rate_ = sample_rate;
    clock_.prepare(sample_rate, bpm);
    origin_ = 0.0;
    if (has_next_scene_) {
        next_scene_.bpm = bpm;
        enter_scene(0.0);
    }
    if (has_scene_) skip_opening_silence(); // También la que ya estaba
    room_.prepare(sample_rate);
    stage_.prepare(sample_rate);
    water_.prepare(sample_rate);
    echo_.prepare(sample_rate, kMinBpm);
    echo_.set_beat(clock_.samples_per_beat());
    breeze_.prepare(sample_rate);
    for (auto& voice : voices_) {
        for (int i = 0; i < kInstrumentCount; ++i) voice.of(static_cast<Instrument>(i)).prepare(sample_rate);
        voice.bow.prepare(sample_rate);
        voice.blown.prepare(sample_rate);
        for (auto& side : voice.toward_side) side.prepare(sample_rate, kPanSmoothingSeconds);
        voice.stroke = kNoBow;
        voice.plucked = false;
    }
    hands_ = {};
    // Todas las respuestas miden lo mismo: una capa cambia de caja sin reservar memoria.
    static_assert(kViolaBodyIRLength == kInstrumentIRLength &&
                  kViolaBodyIRSampleRate == kInstrumentIRSampleRate);
    const auto load_body = [&](Instrument instrument, std::span<const float> ir, float gain) {
        auto& adapted = body_irs_[static_cast<std::size_t>(instrument)];
        adapted = resample_ir(ir, kInstrumentIRSampleRate, sample_rate);
        for (float& tap : adapted) tap *= gain;
    };
    load_body(Instrument::Viola, kViolaBodyIR, kBodyGain);
    load_body(Instrument::Cello, kCelloBodyIR, kCelloBodyGain);
    load_body(Instrument::Harp, kHarpBodyIR, kHarpBodyGain);
    const auto samples = [sample_rate](double seconds) {
        return static_cast<std::uint32_t>(std::lround(seconds * sample_rate));
    };
    fade_in_samples_ = samples(kLayerFadeInSeconds);
    fade_out_samples_ = samples(kLayerFadeOutSeconds);
    side_tail_samples_ = samples(kSideTailSeconds);
    bow_tail_samples_ = samples(kBowTailSeconds);
    bow_dwell_ = samples(kBowDwellSeconds) / kControlInterval;
    live_ = kNoBow;
    wobble_range_ = static_cast<float>(kWobbleSeconds * sample_rate);
    const auto decay = [sample_rate](double seconds) { // Por paso de control
        return static_cast<float>(std::exp(-static_cast<double>(kControlInterval) / (seconds * sample_rate)));
    };
    travel_decay_ = decay(kTravelSeconds);
    agitation_decay_ = decay(kAgitationSeconds);
    level_decay_ = static_cast<float>(std::exp(-1.0 / (kLevelSeconds * sample_rate)));
    births_ = 0;
    for (std::size_t i = 0; i < kMaxLayers; ++i) {
        Layer& layer = layers_[i];
        // Con el audio detenido no hay nada que fundir.
        if (layer.has_pending) {
            layer.config = layer.pending;
            layer.config.gesture = limit_gesture(layer.config.gesture, layer.config.instrument);
            adopt_part(layer.config);
        }
        if (layer.state == LayerState::FadingOut) {
            layer.state = layer.has_pending ? LayerState::On : LayerState::Off;
        }
        layer.has_pending = false;
        layer.join = false;
        layer.muted = layer.replaces = false;
        layer.fade_left = 0;
        for (Side& side : layer.sides) {
            side.body.prepare(body_irs_[static_cast<std::size_t>(Instrument::Viola)]);
            side.filter.reset();
            side.wobble_line.prepare(sample_rate, kWobbleSeconds);
            side.left.prepare(sample_rate, kPanSmoothingSeconds);
            side.right.prepare(sample_rate, kPanSmoothingSeconds);
        }
        configure_body(layer);
        layer.next_side = 0;
        layer.crowd = {};
        layer.tail = 0;
        const double spread = 1.0 + kLfoSpread * (static_cast<double>(i % 5) - 2.0);
        layer.tremolo_lfo.prepare(sample_rate, kTremoloHz * spread);
        layer.wobble_lfo.prepare(sample_rate, kWobbleHz * spread);
        layer.cutoff.prepare(sample_rate, kSmoothingSeconds);
        layer.send.prepare(sample_rate, kSmoothingSeconds);
        layer.expression.prepare(sample_rate, kSmoothingSeconds);
        layer.tremolo.prepare(sample_rate, kSmoothingSeconds);
        layer.wobble.prepare(sample_rate, kWobbleSmoothingSeconds);
        for (SendSmoother* send : {&layer.water, &layer.echo, &layer.breeze}) send->prepare(sample_rate, kSendSmoothingSeconds);
        layer.gain.prepare(sample_rate, kLevelSmoothingSeconds);
        layer.stack.prepare(sample_rate, kStackSeconds);
        layer.stack.snap(1.0f);
        read_modulation(i, true);
        layer.level = 0.0f;
        feedback_.layer_level[i].store(0.0f, std::memory_order_relaxed);
        layer.agitation = layer.travel = 0.0f;
        layer.last_expression = layer.expression.value();
        layer.last_cutoff = layer.cutoff.value();
        layer.breath.reset(layer_seed(seed_, ++births_));
        layer.next_event = 0;
        layer.loop = 0;
        schedule(layer);
        if (clock_.position() > 0 && layer.config.pattern.size() > 0) locate(layer);
        rewind_bows(i, true);
    }
    const auto coefficient = [sample_rate](double seconds) {
        return static_cast<float>(1.0 - std::exp(-1.0 / (seconds * sample_rate)));
    };
    arc_.prepare(sample_rate, kArcSmoothingSeconds);
    arc_.snap(arc_now());
    limiter_level_ = 0.0f;
    limiter_attack_ = coefficient(kLimiterAttackSeconds);
    limiter_release_ = coefficient(kLimiterReleaseSeconds);
    limiter_smoothing_ = coefficient(kLimiterSmoothingSeconds);
    limiter_gain_ = 1.0f;
    note_counter_ = 0;
    mirror_counter_ = 0;
    crowd_ = {};
    control_phase_ = 0;
    was_playing_ = ringing_ = false;
    feedback_.beat_position.store(0.0, std::memory_order_relaxed);
    feedback_.scene_beat.store(0.0, std::memory_order_relaxed);
    feedback_.active_voices.store(0, std::memory_order_relaxed);
}

bool Engine::set_layer(std::size_t index, const LayerConfig& config) noexcept {
    if (index >= kMaxLayers || !is_playable(config)) return false;
    if (layers_[index].state == LayerState::Off) {
        start_layer(index, config);
    } else {
        clear_layer(index);
        layers_[index].pending = config;
        layers_[index].has_pending = true;
    }
    return true;
}

// Clarinete y celesta no tienen caja: su timbre ya sale completo de la voz.
void Engine::configure_body(Layer& layer) const noexcept {
    const auto& ir = body_irs_[static_cast<std::size_t>(layer.config.instrument)];
    layer.has_body = !ir.empty();
    if (layer.has_body) {
        for (Side& side : layer.sides) side.body.set_response(ir);
    }
    layer.low_mode_gain = {};
    if (layer.config.instrument != Instrument::Cello) return;
    for (std::size_t i = 0; i < layer.low_modes.size(); ++i) {
        // Campana con el SVF: la entrada más su paso banda.
        const double a = std::pow(10.0, kCelloVoicedModes[i].gain_db / 40.0);
        layer.low_modes[i].set(kCelloVoicedModes[i].hz, kCelloVoicedModes[i].q * a, sample_rate_);
        layer.low_modes[i].reset();
        layer.far_low_modes[i] = layer.low_modes[i];
        layer.low_mode_gain[i] = static_cast<float>(a * a - 1.0);
    }
}

void Engine::start_layer(std::size_t index, const LayerConfig& config) noexcept {
    Layer& layer = layers_[index];
    layer.config = config;
    layer.config.gesture = limit_gesture(config.gesture, config.instrument);
    adopt_part(layer.config);
    layer.state = LayerState::On;
    layer.join = true;
    layer.muted = layer.replaces = layer.wakes = false;
    layer.next_side = 0;
    layer.crowd = {};
    layer.fade_length = fade_in_samples_;
    layer.fade_left = was_playing_ ? fade_in_samples_ : 0;
    read_modulation(index, true);
    update_filter(layer);
    configure_body(layer);
    if (plucks(layer.config)) layer.stack.snap(1.0f); // Aquí no cede nadie: lo que pudo dejar ahí una de arco
    layer.agitation = layer.travel = 0.0f;
    layer.last_expression = layer.expression.value();
    layer.last_cutoff = layer.cutoff.value();
    layer.breath.reset(layer_seed(seed_, ++births_));

    locate(layer);
}

void Engine::set_variation(bool enabled, std::uint32_t seed) noexcept {
    variation_ = enabled;
    seed_ = seed;
    births_ = 0;
    for (Layer& layer : layers_) layer.breath.reset(layer_seed(seed_, ++births_));
}

// Un patrón sin papel no tiene quien lo interprete, y una partitura no lo necesita: se tocan tal cual.
bool Engine::breathes(const Layer& layer) const noexcept {
    return variation_ && has_role(layer) && !is_written(layer) && !layer.config.bowed;
}

Engine::Turn Engine::turn_of(const Layer& layer, std::uint64_t loop) const noexcept {
    const MidiPattern& own = layer.config.pattern;
    if (!follows_sections(layer)) return {own, static_cast<double>(loop) * own.length_beats()};
    const HarmonyEngine::Span span = harmony_.span(loop);
    return {span.section == 0 ? own : scene_.parts_b[static_cast<std::size_t>(layer.config.role)], span.start};
}

LayerBreath::Context Engine::breath_context(const Layer& layer) const noexcept {
    // Un acorde completo a cuatro voces o, si hay más de uno, a tres cada uno: así caben con el
    // resto de la orquesta en las 24.
    const auto full = std::count_if(layers_.begin(), layers_.end(), [](const Layer& other) {
        return other.state == LayerState::On && other.config.gesture.voicing == Voicing::Full;
    });
    const MidiPattern* const part_b = follows_sections(layer) ? &scene_.parts_b[static_cast<std::size_t>(layer.config.role)] : nullptr;
    return {layer.config, harmony_, sample_rate_ / clock_.samples_per_beat(), full > 1 ? 3 : 4, part_b};
}

void Engine::touch_layer(std::size_t index) noexcept {
    if (index >= kMaxLayers) return;
    Layer& layer = layers_[index];
    // Si aún no ha empezado, lo hará ya sonando.
    if (layer.state != LayerState::On || layer.join || !was_playing_ || !breathes(layer)) return;
    layer.breath.touch(breath_context(layer), clock_.beats() - origin_);
    schedule(layer);
}

void Engine::set_gesture(std::size_t index, const LayerGesture& gesture) noexcept {
    if (index >= kMaxLayers) return;
    Layer& layer = layers_[index];
    if (layer.has_pending) { // Es para la que está esperando su sitio
        layer.pending.gesture = gesture; // start_layer() la acota
        return;
    }
    if (layer.state != LayerState::On) return;
    const LayerGesture before = layer.config.gesture;
    const LayerGesture now = limit_gesture(gesture, layer.config.instrument);
    layer.config.gesture = now;
    const bool same_figure = before.cycle_beats == now.cycle_beats && before.tone == now.tone && before.voicing == now.voicing;
    if (same_figure && before.register_shift == now.register_shift && before.time_scale == now.time_scale && before.held == now.held) return;
    // Si aún no ha empezado (o está en pausa), lo hará ya con el gesto.
    if (layer.join || !was_playing_ || !breathes(layer)) return;
    if (before.held != now.held) release_held(index); // Una nota pedal no se mezcla con las que se mueven, ni al revés
    // Las notas que suenan siguen hasta que las sustituyan las nuevas; si es otro acorde u otra
    // figura, se van todas al llegar la primera.
    layer.replaces = !same_figure;
    const double beat = std::max(0.0, clock_.beats() - origin_);
    layer.breath.begin(breath_context(layer), kGestureGrid * std::ceil(beat / kGestureGrid), true);
    schedule(layer);
}

void Engine::set_phase_mask(std::size_t index, std::uint32_t mask) noexcept {
    if (index >= kMaxLayers) return;
    Layer& layer = layers_[index];
    if (mask == 0) {
        clear_layer(index);
    } else if (layer.has_pending) {
        layer.pending.phase_mask = mask;
    } else if (layer.state == LayerState::On) {
        layer.config.phase_mask = mask; // follow_mask() se entera antes de la próxima muestra
    }
}

void Engine::set_layer_muted(std::size_t index, bool muted) noexcept {
    if (index >= kMaxLayers) return;
    Layer& layer = layers_[index];
    if (layer.has_pending) {
        layer.pending.muted = muted;
    } else if (layer.state == LayerState::On && layer.config.muted != muted) {
        layer.config.muted = muted; // follow_mask() se entera antes de la próxima muestra
        layer.wakes = !muted;
    }
}

void Engine::release_held(std::size_t layer_index) noexcept {
    for (auto& voice : voices_) {
        if (voice.layer == layer_index) voice.synth->release();
    }
}

// Abre o cierra la capa según el tramo del ciclo en el que está el reloj. Devuelve la muestra en
// la que puede volver a cambiar.
std::uint64_t Engine::follow_mask(std::size_t layer_index) noexcept {
    constexpr std::uint64_t kBits = 32;
    Layer& layer = layers_[layer_index];
    const std::uint32_t mask = layer.config.phase_mask;
    bool open = true;
    std::uint64_t change = ~std::uint64_t{0};
    if (layer.config.bowed) return change; // Cada trazo lleva la suya, y lo que se frota a mano no espera a ningún tramo
    if (mask != 0xFFFFFFFFu) {
        const LayerGesture& gesture = layer.config.gesture;
        const double now = std::max(0.0, clock_.beats() - origin_);
        double from = 0.0, whole = breathes(layer) ? harmony_.length_beats() : layer.config.pattern.length_beats();
        std::uint64_t section_end = ~std::uint64_t{0};
        if (follows_sections(layer)) { // El ciclo vuelve a empezar con cada sección
            HarmonyEngine::Span span = harmony_.span_at(now);
            while (clock_.sample_at(origin_ + span.end()) <= clock_.position()) span = harmony_.span(span.index + 1);
            from = span.start;
            whole = span.length;
            section_end = clock_.sample_at(origin_ + span.end());
        }
        const double cycle = breathes(layer) && gesture.cycle_beats > 0 ? static_cast<double>(gesture.cycle_beats) : whole;
        const double length = cycle / static_cast<double>(kBits);
        auto bit = static_cast<std::uint64_t>(std::max(0.0, now - from) / length);
        const auto end_of = [&](std::uint64_t at) { return clock_.sample_at(origin_ + from + static_cast<double>(at + 1) * length); };
        while (end_of(bit) <= clock_.position()) ++bit; // La frontera cae en una muestra entera
        open = (mask >> (bit % kBits)) & 1u;
        for (std::uint64_t i = 0; i < kBits && ((mask >> (bit % kBits)) & 1u) == static_cast<std::uint32_t>(open); ++i) ++bit;
        change = std::min(end_of(bit - 1), section_end);
    }
    if (has_scene_ && has_role(layer)) {
        const auto role = static_cast<std::size_t>(layer.config.role);
        if (heeds_cues_[role] && scene_.cues[role].any()) open &= in_cue(layer, change);
    }
    open &= !layer.config.muted;
    const bool wakes = std::exchange(layer.wakes, false);
    if (open != layer.muted) return change;
    layer.muted = !open;
    if (!open && sustains(layer.config.instrument)) release_held(layer_index);
    if (open && breathes(layer)) {
        const double beat = std::max(0.0, clock_.beats() - origin_);
        layer.breath.resume(breath_context(layer), beat);
        if (wakes) layer.breath.touch(breath_context(layer), beat); // Detrás: si algo ha vuelto ya, no añade nada
        schedule(layer);
    } else if (open && is_written(layer) && !layer.join && sustains(layer.config.instrument)) {
        join_pattern(layer_index, kReentrySeconds);
    }
    return change;
}

// ¿Está el reloj en un tramo de los suyos? Adelanta `change` a la muestra en la que eso puede cambiar.
bool Engine::in_cue(const Layer& layer, std::uint64_t& change) const noexcept {
    const std::uint64_t now = clock_.position();
    HarmonyEngine::Span span = harmony_.span_at(std::max(0.0, clock_.beats() - origin_));
    while (clock_.sample_at(origin_ + span.end()) <= now) span = harmony_.span(span.index + 1);
    change = std::min(change, clock_.sample_at(origin_ + span.end()));
    bool inside = false;
    for (const RoleCues::Cue& cue : scene_.cues[static_cast<std::size_t>(layer.config.role)].in(span.section)) {
        const std::uint64_t from = clock_.sample_at(origin_ + span.start + cue.beat), to = clock_.sample_at(origin_ + span.start + cue.beat + cue.beats);
        inside |= from <= now && now < to;
        if (from > now) change = std::min(change, from);
        if (to > now) change = std::min(change, to);
    }
    return inside;
}

// Se mide en la rejilla de control, así que no depende del tamaño de bloque.
void Engine::measure_agitation(Layer& layer) const noexcept {
    const float expression = layer.expression.value(), cutoff = layer.cutoff.value();
    layer.travel = layer.travel * travel_decay_ + std::abs(expression - layer.last_expression) +
                   std::abs(cutoff - layer.last_cutoff);
    layer.last_expression = expression;
    layer.last_cutoff = cutoff;
    const float shake = ramp(std::max(layer.tremolo.value(), layer.wobble.value()), kCalmShake, kFullShake);
    layer.agitation = std::max({layer.agitation * agitation_decay_, shake, ramp(layer.travel, kCalmTravel, kFullTravel)});
}

// La capa toca lo que la escena ha escrito para su papel, con el instrumento que ya tenía.
void Engine::adopt_part(LayerConfig& config) const noexcept {
    if (!has_scene_ || config.role < 0 || config.role >= kRoleCount || config.bowed) return;
    const LayerConfig& part = scene_.parts[static_cast<std::size_t>(config.role)];
    config.pattern = part.pattern;
    config.register_base = part.register_base;
    config.max_polyphony = part.max_polyphony;
}

// Se incorpora en el primer evento que aún no haya pasado.
void Engine::locate(Layer& layer) const noexcept {
    if (layer.config.bowed) return schedule(layer);
    if (breathes(layer)) {
        layer.breath.begin(breath_context(layer), std::max(0.0, clock_.beats() - origin_), false);
        schedule(layer);
        return;
    }
    const double now = std::max(0.0, clock_.beats() - origin_);
    layer.loop = follows_sections(layer) ? harmony_.span_at(now).index : static_cast<std::uint64_t>(now / layer.config.pattern.length_beats());
    layer.next_event = 0;
    schedule(layer);
    while (layer.next_sample < clock_.position()) {
        if (++layer.next_event == turn_of(layer, layer.loop).pattern.size()) {
            layer.next_event = 0;
            ++layer.loop;
        }
        schedule(layer);
    }
}

// Una partitura ya trae sus propios matices.
float Engine::arc_now() const noexcept { return has_scene_ && !has_written_parts(scene_) ? arc_at(harmony_, scene_beat()) : 1.0f; }

std::uint64_t Engine::samples_until(double beat) const noexcept {
    const std::uint64_t at = clock_.sample_at(beat);
    return at > clock_.position() ? at - clock_.position() : 0;
}

// Parado, el reloj avanza hasta la primera nota escrita. El origen no se mueve, así que los compases tampoco.
void Engine::skip_opening_silence() noexcept {
    const double opening = opening_beat(scene_);
    if (opening <= 0.0) return;
    const std::uint64_t ahead = samples_until(origin_ + opening);
    clock_.advance(static_cast<std::uint32_t>(ahead));
    feedback_.beat_position.store(clock_.beats(), std::memory_order_relaxed);
}

double Engine::scene_beat() const noexcept { return std::max(0.0, clock_.beats() - origin_); }

// Primera frontera de compás que aún no ha pasado.
double Engine::bar_from_now() const noexcept {
    double bar = kBeatsPerBar * std::floor(clock_.beats() / kBeatsPerBar);
    while (clock_.sample_at(bar) < clock_.position()) bar += kBeatsPerBar;
    return bar;
}

bool Engine::set_scene(const Scene& scene) noexcept {
    static_assert(std::is_trivially_copyable_v<Scene>); // Copiarla no reserva memoria
    if (!(scene.bpm >= kMinBpm && scene.bpm <= kMaxBpm)) return false;
    if (!is_complete(scene)) return false;
    next_scene_ = scene;
    has_next_scene_ = true;
    // Parado no hay nada que esperar: entra desde el principio del compás actual.
    if (!was_playing_) enter_scene(kBeatsPerBar * std::floor(clock_.beats() / kBeatsPerBar));
    return true;
}

// Las notas de la escena anterior se sueltan con su caída natural mientras atacan las
// nuevas: ni corte ni acorde ajeno sostenido.
void Engine::enter_scene(double bar) noexcept {
    scene_ = next_scene_;
    has_scene_ = true;
    has_next_scene_ = false;
    harmony_ = scene_.harmony;
    origin_ = bar;
    if (was_playing_) {
        clock_.set_bpm_at(sample_rate_, scene_.bpm, bar);
    } else {
        clock_.set_bpm(sample_rate_, scene_.bpm);
        skip_opening_silence();
    }
    feedback_.scene_beat.store(scene_beat(), std::memory_order_relaxed);
    feedback_.scene_tag.store(scene_.tag, std::memory_order_release);
    echo_.set_beat(clock_.samples_per_beat());
    if (!was_playing_) arc_.snap(arc_now());
    for (auto& voice : voices_) {
        if (!is_live(voice)) voice.synth->release();
    }
    for (auto& layer : layers_) {
        if (layer.state != LayerState::On) continue;
        adopt_part(layer.config);
        locate(layer);
    }
    for (std::size_t i = 0; i < kMaxLayers; ++i) rewind_bows(i, true); // Con los acordes nuevos
}

void Engine::clear_layer(std::size_t index) noexcept {
    if (index >= kMaxLayers) return;
    Layer& layer = layers_[index];
    layer.has_pending = false;
    for (std::size_t slot = 0; slot < bows_.size(); ++slot) { // Sus voces se apagan con ella
        if (bows_[slot].layer != index) continue;
        bows_[slot].used = bows_[slot].lifted = false;
        running_[slot] = false;
    }
    for (PluckingHand& hand : hands_) hand.active &= hand.layer != index;
    if (live_layer_ == index) live_ = kNoBow;
    if (layer.state != LayerState::On) return;
    layer.state = LayerState::FadingOut;
    // Si aún estaba entrando, baja desde el nivel que tuviera.
    const float level = 1.0f - static_cast<float>(layer.fade_left) / static_cast<float>(layer.fade_length);
    layer.fade_length = fade_out_samples_;
    layer.fade_left = std::max(
        1u, static_cast<std::uint32_t>(level * static_cast<float>(fade_out_samples_)));
}

// La capa ya está en silencio: se limpia y, si hay una sustituta, empieza.
void Engine::finish_fade(std::size_t index) noexcept {
    Layer& layer = layers_[index];
    if (layer.state != LayerState::FadingOut) return;
    for (auto& voice : voices_) {
        if (voice.layer == index) voice.synth->kill();
    }
    layer.state = LayerState::Off;
    layer.muted = false;
    layer.level = 0.0f;
    for (Side& side : layer.sides) side.clear();
    layer.tail = 0;
    layer.tremolo_lfo.reset();
    layer.wobble_lfo.reset();
    if (layer.has_pending) {
        layer.has_pending = false;
        start_layer(index, layer.pending);
    }
}

bool Engine::set_bpm(double bpm) noexcept {
    if (!(bpm >= kMinBpm && bpm <= kMaxBpm)) return false; // También descarta NaN
    clock_.set_bpm(sample_rate_, bpm);
    echo_.set_beat(clock_.samples_per_beat());
    if (has_next_scene_) next_scene_.bpm = bpm; // Manda el último tempo que se pide
    for (auto& layer : layers_) schedule(layer);
    for (std::size_t i = 0; i < kMaxLayers; ++i) rewind_bows(i, false);
    return true;
}

void Engine::read_modulation(std::size_t layer_index, bool snap) noexcept {
    Layer& layer = layers_[layer_index];
    const LayerModulation& source = modulation_[layer_index];
    const auto apply = [snap](auto& smoother, float value) {
        snap ? smoother.snap(value) : smoother.set_target(value);
    };
    apply(layer.cutoff, read_unit(source.filter_cutoff));
    apply(layer.send, read_unit(source.reverb_send));
    apply(layer.expression, read_unit(source.expression));
    apply(layer.tremolo, read_unit(source.tremolo));
    apply(layer.wobble, read_unit(source.pitch_wobble));
    // El suelo de la música se queda en su sitio: el cello y la nota pedal no se abren.
    const bool grounded = layer.config.instrument == Instrument::Cello || layer.config.gesture.held;
    const float spread = grounded ? 0.0f : read_unit(source.spread);
    layer.open = spread > 0.0f;
    const float pan = read_pan(source.pan), away = kSpreadReach * spread;
    for (std::size_t i = 0; i < layer.sides.size(); ++i) {
        // Potencia constante, normalizada para que el centro tenga ganancia 1.
        const float at = std::clamp(i == 0 ? pan - away : pan + away, -1.0f, 1.0f);
        const float angle = (at + 1.0f) * 0.25f * std::numbers::pi_v<float>;
        apply(layer.sides[i].left, std::numbers::sqrt2_v<float> * std::cos(angle));
        apply(layer.sides[i].right, std::numbers::sqrt2_v<float> * std::sin(angle));
    }
    if (layer.config.bowed) { // Un lado es la izquierda y el otro, la derecha: el sitio lo pone cada trazo (steer)
        for (std::size_t i = 0; i < layer.sides.size(); ++i) {
            layer.sides[i].left.snap(i == 0 ? std::numbers::sqrt2_v<float> : 0.0f);
            layer.sides[i].right.snap(i == 0 ? 0.0f : std::numbers::sqrt2_v<float>);
        }
    }
    apply(layer.water, read_unit(source.send_water));
    apply(layer.echo, read_unit(source.send_echo));
    apply(layer.breeze, read_unit(source.send_breeze));
    apply(layer.gain, read_level(levels_[static_cast<std::size_t>(layer.config.instrument)]));
}

void Engine::schedule(Layer& layer) const noexcept {
    if (layer.config.bowed) {
        layer.next_sample = ~std::uint64_t{0}; // De sus trazos se encarga follow_bows()
        return;
    }
    if (layer.config.pattern.size() == 0) return;
    if (breathes(layer)) {
        layer.next_sample = clock_.sample_at(origin_ + layer.breath.next_beat());
        return;
    }
    const Turn turn = turn_of(layer, layer.loop);
    layer.next_sample = clock_.sample_at(origin_ + turn.start + turn.pattern[layer.next_event].start_beat);
}

void Engine::trigger_due_events(std::size_t layer_index) noexcept {
    Layer& layer = layers_[layer_index];
    if (breathes(layer)) {
        while (layer.next_sample <= clock_.position()) {
            if (const BreathNote* const note = layer.breath.next()) {
                const std::uint64_t end = clock_.sample_at(origin_ + note->end());
                if (!layer.muted) {
                    if (layer.replaces) release_held(layer_index);
                    layer.replaces = false;
                    start_note(layer_index, fold_into_range(note->midi, layer.config), note->velocity,
                               end > layer.next_sample ? end - layer.next_sample : 1, note->ramp);
                    if (layer.config.gesture.mirror_voice) start_mirror(layer_index, *note);
                }
                layer.breath.pop();
            } else {
                layer.breath.advance(breath_context(layer), layer.agitation);
            }
            schedule(layer);
        }
        return;
    }
    while (layer.next_sample <= clock_.position()) {
        const Turn turn = turn_of(layer, layer.loop);
        const PatternEvent& event = turn.pattern[layer.next_event];
        const double start = origin_ + turn.start + event.start_beat;
        const std::uint64_t gate =
            clock_.sample_at(start + event.duration_beat) - layer.next_sample;
        const int midi =
            resolve_note(event.note, harmony_.chord_at(start - origin_), layer.config.register_base);
        if (!layer.muted) start_note(layer_index, fold_into_range(midi, layer.config), event.velocity, gate);

        if (++layer.next_event == turn.pattern.size()) {
            layer.next_event = 0;
            ++layer.loop;
        }
        schedule(layer);
    }
}

// Retoma a mitad de camino las notas que ya deberían estar sonando. Si el patrón está
// en un silencio, prolonga la última (o adelanta la primera, si aún no ha sonado
// ninguna) hasta el siguiente evento: la capa se oye siempre desde el primer momento. Una partitura, no: su silencio es suyo.
void Engine::join_pattern(std::size_t layer_index, float ramp) noexcept {
    Layer& layer = layers_[layer_index];
    if (breathes(layer)) {
        // Desde el principio entra como está escrita; si no, sonando ya.
        layer.breath.begin(breath_context(layer), std::max(0.0, clock_.beats() - origin_), clock_.position() > 0);
        schedule(layer);
        return;
    }
    const std::uint64_t now = clock_.position();
    if (now == 0) return; // Arranque desde el principio: no hay nada que retomar
    const auto shortest = static_cast<std::uint64_t>(kMinJoinSeconds * sample_rate_);
    const auto play = [&](const PatternEvent& event, double start, std::uint64_t gate) {
        const int midi =
            resolve_note(event.note, harmony_.chord_at(start - origin_), layer.config.register_base);
        start_note(layer_index, fold_into_range(midi, layer.config), event.velocity, gate, ramp);
    };

    bool sounding = false;
    const PatternEvent* latest = nullptr;
    double latest_start = 0.0;
    const auto resume = [&](const PatternEvent& event, double start) {
        if (start < origin_) return;
        if (!latest || start >= latest_start) {
            latest = &event;
            latest_start = start;
        }
        const std::uint64_t end = clock_.sample_at(start + event.duration_beat);
        if (end < now + shortest) return;
        play(event, start, end - now);
        sounding = true;
    };
    if (follows_sections(layer)) {
        // La vuelta anterior puede ser otra sección, con otras notas.
        const std::uint64_t current = harmony_.span_at(std::max(0.0, clock_.beats() - origin_)).index;
        for (std::uint64_t loop = current > 0 ? current - 1 : 0; loop <= current; ++loop) {
            const Turn turn = turn_of(layer, loop);
            for (std::size_t i = 0; i < turn.pattern.size(); ++i) {
                const double start = origin_ + turn.start + turn.pattern[i].start_beat;
                if (clock_.sample_at(start) < now) resume(turn.pattern[i], start);
            }
        }
    } else {
        const MidiPattern& pattern = layer.config.pattern;
        const double loop = std::floor((clock_.beats() - origin_) / pattern.length_beats());
        for (std::size_t i = 0; i < pattern.size(); ++i) {
            double start = origin_ + loop * pattern.length_beats() + pattern[i].start_beat;
            if (clock_.sample_at(start) >= now) start -= pattern.length_beats();
            resume(pattern[i], start);
        }
    }
    if (is_written(layer)) return;
    if (!latest) {
        const Turn turn = turn_of(layer, layer.loop);
        latest = &turn.pattern[layer.next_event];
        latest_start = origin_ + turn.start + latest->start_beat;
    }
    if (!sounding && layer.next_sample >= now + shortest) {
        play(*latest, latest_start, layer.next_sample - now);
    }
}

void Engine::start_note(std::size_t layer_index, int midi, float velocity,
                        std::uint64_t gate, float ramp) noexcept {
    Layer& layer = layers_[layer_index];
    const LayerConfig& config = layer.config;
    const int polyphony = config.gesture.voicing == Voicing::Full ? std::max(config.max_polyphony, 4) : config.max_polyphony;
    const Census now = census(layer_index);
    const auto free_slot = std::find_if(voices_.begin(), voices_.end(),
                                        [](const Voice& voice) { return voice.synth->is_idle(); });
    // Sin slot libre solo cabría cortar de golpe: se descarta la nota nueva.
    if (free_slot == voices_.end()) return;
    if (now.sounding >= kMaxVoices && !now.silenced && layer.gain.is_silent()) return; // No calla a otra para no oírse

    if (now.held >= polyphony) now.oldest_in_layer->synth->release();
    if (now.sounding >= kMaxVoices) now.victim->synth->steal();

    // Una nota a cada lado: la melodía se contesta a sí misma y el acorde se abre.
    if (!layer.open) layer.next_side = 0;
    free_slot->side = layer.next_side;
    layer.next_side = 1 - layer.next_side;
    free_slot->midi = midi;
    free_slot->mirror = false;
    free_slot->layer = layer_index;
    free_slot->order = note_counter_++;
    free_slot->stroke = kNoBow;
    free_slot->plucked = false;
    // El slot estaba libre: ninguno de sus instrumentos suena.
    if (config.instrument == Instrument::Viola) free_slot->viola.set_preset(config.preset);
    free_slot->synth = &free_slot->of(config.instrument);
    free_slot->synth->start(midi, velocity, gate,
                           static_cast<std::uint32_t>(note_counter_));
    if (ramp > 0.0f) {
        free_slot->synth->soften(ramp);
    } else {
        free_slot->synth->touch(touch_amount(layer_index, true));
    }
}

Engine::Census Engine::census(std::size_t layer_index) noexcept {
    int held = 0;
    std::size_t sounding = 0;
    Voice* oldest_in_layer = nullptr;
    Voice* quietest_releasing = nullptr;
    Voice* mirror = nullptr;       // El reflejo que menos se oye: cede su sitio antes que nadie
    Voice* silenced = nullptr;     // De un instrumento con el nivel a 0: nadie nota que se vaya
    Voice* oldest = nullptr;       // Una nota pedal no vuelve en muchos compases: solo si no hay otra
    const auto is_pedal = [this](const Voice& voice) {
        const Layer& owner = layers_[voice.layer];
        return (owner.config.bowed && !plucks(owner.config)) || (owner.config.gesture.held && breathes(owner)); // Ni un trazo de arco
    };
    for (auto& voice : voices_) {
        if (voice.synth->is_idle() || voice.synth->is_fading()) continue;
        ++sounding;
        if (!silenced && layers_[voice.layer].gain.is_silent()) silenced = &voice;
        if (voice.mirror) {
            if (!mirror || voice.synth->envelope() < mirror->synth->envelope()) mirror = &voice;
            continue; // Ni ocupa la polifonía de su capa ni compite con las demás
        }
        if (is_live(voice)) { // Bajo el lápiz: esa no se toca
            held += voice.layer == layer_index;
            continue;
        }
        if (!oldest || (is_pedal(voice) != is_pedal(*oldest) ? is_pedal(*oldest) : voice.order < oldest->order)) oldest = &voice;
        if (!voice.synth->is_held()) {
            if (!quietest_releasing ||
                voice.synth->envelope() < quietest_releasing->synth->envelope()) {
                quietest_releasing = &voice;
            }
        } else if (voice.layer == layer_index) {
            ++held;
            if (!oldest_in_layer || voice.order < oldest_in_layer->order) oldest_in_layer = &voice;
        }
    }
    Voice* const victim = silenced ? silenced : mirror ? mirror : quietest_releasing ? quietest_releasing : oldest;
    return {held, sounding, oldest_in_layer, victim, silenced != nullptr};
}

// --- Trazos de arco ---------------------------------------------------------------------

BowPoint Engine::read_hand() const noexcept {
    return {0.0f, read_unit(hand_.height), read_unit(hand_.pressure), read_pan(hand_.pan)};
}

bool Engine::set_bow(std::size_t slot, std::size_t layer, const BowStroke& stroke) noexcept {
    if (slot >= bows_.size() || layer >= kMaxLayers) return false;
    const Layer& home = layers_[layer];
    if (!(home.has_pending ? home.pending.bowed : is_bowed(layer))) return false;
    BowStroke limited = stroke;
    if (!limit_bow(limited, plucks(home.has_pending ? home.pending : home.config))) return false;
    if (slot == live_) lift_bow();
    Bow& bow = bows_[slot];
    if (bow.used) release_bow(slot);
    bows_change_[layer] = 0;
    bow.stroke = limited;
    bow.layer = layer;
    bow.used = true;
    bow.pass = kNoPass;
    bow.next = 0; // follow_bows() decide si está a mitad, o si `lifted` dice que ya ha sonado
    if (!playing_.load(std::memory_order_relaxed)) bow.lifted = false;
    return true;
}

bool Engine::set_bow_mask(std::size_t slot, std::uint32_t mask) noexcept {
    if (slot >= bows_.size() || !bows_[slot].used) return false;
    if (mask == 0) {
        clear_bow(slot);
    } else {
        bows_[slot].stroke.phase_mask = mask; // Lo lee steer_bows() en su próximo paso
    }
    return true;
}

bool Engine::set_bow_muted(std::size_t slot, bool muted) noexcept {
    if (slot >= bows_.size() || !bows_[slot].used) return false;
    Bow& bow = bows_[slot];
    if (bow.stroke.muted == muted) return true;
    bow.stroke.muted = muted;
    if (muted) {
        release_bow(slot);
    } else { // Que follow_bows() vuelva a mirar dónde está
        bow.pass = kNoPass;
        bow.next = 0;
        bows_change_[bow.layer] = 0;
    }
    return true;
}

void Engine::clear_bow(std::size_t slot) noexcept {
    if (slot >= bows_.size()) return;
    if (slot == live_) lift_bow();
    release_bow(slot);
    bows_[slot].used = bows_[slot].lifted = false;
}

bool Engine::lower_bow(std::size_t slot, std::size_t layer, Tone tone, const BowPoint& at) noexcept {
    if (slot >= bows_.size() || layer >= kMaxLayers) return false;
    const Layer& home = layers_[layer];
    if (!(home.has_pending ? home.pending.bowed : is_bowed(layer))) return false;
    lift_bow();
    clear_bow(slot);
    bows_[slot].layer = layer;
    bows_[slot].touched = clock_.beats();
    live_ = slot;
    live_layer_ = layer;
    live_tone_ = tone;
    live_waits_ = true; // Empieza en el siguiente paso de control
    const LayerConfig& config = home.has_pending ? home.pending : home.config;
    if (plucks(config)) {
        live_waits_ = false; // De esta se encarga follow_hands()
        if (hands_[0].active) hands_[1] = hands_[0]; // Aún le queda algo por pulsar
        PluckingHand& mine = hands_[0];
        mine.active = true;
        mine.struck = mine.lifted = false;
        mine.layer = layer;
        mine.tone = tone;
        mine.at = {0.0f, std::clamp(at.height, 0.0f, 1.0f), std::clamp(at.pressure, 0.0f, 1.0f), std::clamp(at.pan, -1.0f, 1.0f)};
        mine.peak = mine.at.pressure;
        mine.beat = scene_beat();
        mine.steps = 0;
        mine.hand.begin(config.instrument, tone, feel_, mine.at, harmony_.chord_at(mine.beat + kPluckAhead));
    }
    return true;
}

void Engine::lift_bow(float peak) noexcept {
    if (live_ == kNoBow) return;
    if (PluckingHand& mine = hands_[0]; mine.active && !mine.lifted && mine.layer == live_layer_) {
        const float pressure = mine.at.pressure; // Al levantarse ya no aprieta: lo que quede del barrido suena como iba
        mine.at = read_hand();
        mine.at.pressure = std::max(pressure, mine.at.pressure);
        mine.peak = std::max(mine.peak, std::clamp(peak, 0.0f, 1.0f));
        mine.lifted = true;
    }
    release_bow(live_);
    bows_[live_].lifted = true;
    live_ = kNoBow;
}

void Engine::release_bow(std::size_t slot) noexcept {
    running_[slot] = false; // Lo ya pulsado sigue resonando
    for (Voice& voice : voices_) {
        if (voice.stroke != slot) continue;
        voice.synth->release();
        voice.stroke = kNoBow;
    }
}

// Los trazos de la capa vuelven a mirar dónde están. Con `replay`, el que esté a mitad vuelve a sonar.
void Engine::rewind_bows(std::size_t layer_index, bool replay) noexcept {
    bows_change_[layer_index] = 0;
    for (Bow& bow : bows_) {
        if (bow.layer != layer_index) continue;
        bow.next = 0;
        if (replay) bow.pass = kNoPass;
    }
}

// Empieza y suelta los trazos grabados de la capa. Devuelve la muestra en la que puede volver a cambiar.
std::uint64_t Engine::follow_bows(std::size_t layer_index) noexcept {
    const std::uint64_t now = clock_.position();
    if (now < bows_change_[layer_index]) return bows_change_[layer_index];
    const bool plucked = plucks(layers_[layer_index].config);
    std::uint64_t change = ~std::uint64_t{0};
    for (std::size_t slot = 0; slot < bows_.size(); ++slot) {
        Bow& bow = bows_[slot];
        if (!bow.used || bow.layer != layer_index) continue;
        if (now < bow.next) {
            change = std::min(change, bow.next);
            continue;
        }
        // Las dos vueltas que rodean al reloj: la última que ha empezado y la siguiente.
        const BowCycle cycle(bow.stroke, harmony_, plucked);
        // Con signo: tras un cambio de tempo, el principio de una vuelta puede caer antes de la muestra 0.
        const auto sample_of = [&](double beat) { return static_cast<std::int64_t>(clock_.sample_at(origin_ + beat)); };
        const auto position = static_cast<std::int64_t>(now);
        std::int64_t coming = std::max<std::int64_t>(cycle.last_at(scene_beat()) - 1, 0); // Una menos, por el redondeo
        while (sample_of(cycle.start(coming)) <= position) ++coming;
        const std::int64_t latest = coming - 1;
        const double latest_start = latest >= 0 ? cycle.start(latest) : 0.0, next_start = cycle.start(coming);
        const std::int64_t next = sample_of(next_start);
        bow.next = static_cast<std::uint64_t>(next);
        if (latest >= 0) {
            const std::int64_t begin = sample_of(latest_start), end = std::min(next, sample_of(latest_start + bow.stroke.length()));
            const auto pass = static_cast<std::uint64_t>(latest);
            if (bow.pass != pass) {
                release_bow(slot); // La vuelta anterior, si aún duraba
                bow.pass = pass;
                bow.start = latest_start;
                const auto shortest = static_cast<std::int64_t>(kMinJoinSeconds * sample_rate_);
                // Solo calla la que se ha tocado a mano. Si el gesto se ha pasado un poco de su ciclo, la siguiente ya va por ahí.
                const bool heard = bow.stroke.muted || (bow.lifted && origin_ + latest_start < bow.touched + cycle.cycle - kBowOverrun);
                if (plucked) {
                    if (!heard) start_run(slot, position - begin);
                } else if (!heard && (position == begin || end > position + shortest)) {
                    start_bow(slot, layer_index, played(bow.stroke, scene_beat() - latest_start), bow.stroke.tone, position == begin ? 0.0f : kReentrySeconds);
                }
            }
            if (position >= end) {
                if (!plucked) release_bow(slot); // Una gota acaba sola
            } else {
                bow.next = static_cast<std::uint64_t>(std::min(next, end));
            }
        }
        // Ajustado al pulso, un toque puede caer un poco después de haberse levantado: esa vuelta también ha sonado ya.
        if (plucked && bow.lifted && sample_of(next_start) > position && std::abs(origin_ + next_start - bow.touched) <= kPluckAhead) {
            bow.pass = static_cast<std::uint64_t>(coming);
        }
        bow.lifted = false;
        change = std::min(change, bow.next);
    }
    bows_change_[layer_index] = change;
    return change;
}

void Engine::start_bow(std::size_t slot, std::size_t layer_index, const BowPoint& at, Tone tone, float ramp) noexcept {
    Layer& layer = layers_[layer_index];
    const Census now = census(layer_index);
    const auto free_slot = std::find_if(voices_.begin(), voices_.end(), [](const Voice& voice) { return voice.synth->is_idle(); });
    if (free_slot == voices_.end()) return;
    if (now.sounding >= kMaxVoices && !now.silenced && layer.gain.is_silent() && slot != live_) return;
    if (now.held >= layer.config.max_polyphony && now.oldest_in_layer) {
        now.oldest_in_layer->synth->release();
        now.oldest_in_layer->stroke = kNoBow;
    }
    if (now.sounding >= kMaxVoices && now.victim) {
        now.victim->synth->steal();
        now.victim->stroke = kNoBow;
    }

    Voice& voice = *free_slot;
    voice.layer = layer_index;
    voice.side = 0;
    voice.mirror = false;
    voice.order = note_counter_++;
    voice.stroke = slot;
    voice.plucked = false;
    if (layer.config.instrument == Instrument::Clarinet) {
        voice.hand = &voice.blown;
    } else {
        voice.bow.set_preset(bow_preset(layer.config.instrument));
        voice.hand = &voice.bow;
    }
    voice.synth = voice.hand;
    voice.midi = voice.asked = bow_note(harmony_.chord_at(scene_beat()), tone, layer.config.instrument, at.height, -1);
    voice.dwell = 0;
    voice.synth->start(voice.midi, 1.0f, ~std::uint64_t{0}, static_cast<std::uint32_t>(note_counter_));
    steer(voice, at, tone, true);
    if (ramp > 0.0f) voice.synth->soften(ramp);
}

void Engine::steer(Voice& voice, const BowPoint& at, Tone tone, bool snap) noexcept {
    const Chord& chord = harmony_.chord_at(scene_beat());
    const Instrument instrument = layers_[voice.layer].config.instrument;
    const int asked = bow_note(chord, tone, instrument, at.height, voice.midi);
    if (asked != voice.asked) {
        voice.asked = asked;
        voice.dwell = bow_dwell_;
    } else if (voice.dwell > 0) {
        --voice.dwell;
    }
    // Un acorde nuevo no espera: la nota que ya no le pertenece se va en el acto.
    if (voice.dwell == 0 || !bow_allows(chord, tone, instrument, voice.midi)) voice.midi = asked;
    voice.hand->follow(at.pressure, voice.midi);
    // Potencia constante; en el centro, 1 a cada lado una vez pasados por los suyos.
    const float angle = (at.pan + 1.0f) * 0.25f * std::numbers::pi_v<float>;
    const std::array<float, 2> share{std::cos(angle), std::sin(angle)};
    for (std::size_t i = 0; i < share.size(); ++i) {
        snap ? voice.toward_side[i].snap(share[i]) : voice.toward_side[i].set_target(share[i]);
    }
}

// En la rejilla de control: el resultado no depende del tamaño de bloque.
void Engine::steer_bows() noexcept {
    if (live_ != kNoBow && live_waits_ && is_bowed(live_layer_)) {
        live_waits_ = false;
        start_bow(live_, live_layer_, read_hand(), live_tone_, 0.0f);
    }
    std::array<int, kMaxLayers> bows{};
    for (const Voice& voice : voices_) bows[voice.layer] += voice.stroke != kNoBow && voice.synth->is_held();
    for (std::size_t i = 0; i < kMaxLayers; ++i) {
        if (layers_[i].config.bowed && bows[i] > 0) layers_[i].stack.set_target(std::pow(static_cast<float>(bows[i]), kStackPower));
    }
    for (Voice& voice : voices_) {
        if (voice.stroke == kNoBow) continue;
        if (!voice.synth->is_held()) {
            voice.stroke = kNoBow;
        } else if (voice.stroke == live_) {
            steer(voice, read_hand(), live_tone_, false);
        } else {
            const Bow& bow = bows_[voice.stroke];
            steer(voice, played(bow.stroke, scene_beat() - bow.start), bow.stroke.tone, false);
        }
    }
}

// --- Gotas sueltas ----------------------------------------------------------------------

PluckRun::Score Engine::run_score(const Bow& bow) const noexcept {
    return {bow.stroke, harmony_, layers_[bow.layer].config.instrument, feel_, bow.start, bow.rate};
}

// `late`, las muestras que hace que ha empezado su vuelta.
void Engine::start_run(std::size_t slot, std::int64_t late) noexcept {
    Bow& bow = bows_[slot];
    bow.rate = sample_rate_ / clock_.samples_per_beat();
    const PluckRun::Score score = run_score(bow);
    if (late <= kControlInterval) { // El redondeo de un toque en pausa puede dejarlo una muestra atrás
        running_[slot] = true;
        if (const auto pluck = runs_[slot].begin(score)) start_pluck(bow.layer, *pluck, bow.stroke.tone, bow.start);
    } else if (scene_beat() - bow.start < bow.stroke.length()) {
        running_[slot] = true;
        runs_[slot].join(score, (scene_beat() - bow.start) / score.rate);
    }
}

// En la rejilla de control: el resultado no depende del tamaño de bloque.
void Engine::follow_runs() noexcept {
    for (std::size_t slot = 0; slot < running_.size(); ++slot) {
        if (!running_[slot]) continue;
        const Bow& bow = bows_[slot];
        const PluckRun::Score score = run_score(bow);
        const double now = (scene_beat() - bow.start) / score.rate;
        std::optional<Pluck> pluck;
        while (runs_[slot].advance(score, now, pluck)) {
            if (pluck) start_pluck(bow.layer, *pluck, bow.stroke.tone, bow.start + pluck->at * score.rate);
        }
        running_[slot] = runs_[slot].is_running();
    }
}

void Engine::follow_hands() noexcept {
    for (std::size_t i = hands_.size(); i-- > 0;) { // Antes la que se fue
        PluckingHand& mine = hands_[i];
        if (!mine.active) continue;
        if (!is_bowed(mine.layer)) { // Su capa aún espera a que se apague la anterior
            mine.active = layers_[mine.layer].has_pending;
            continue;
        }
        const double t = static_cast<double>(mine.steps++) * kControlInterval / sample_rate_;
        if (!mine.lifted) {
            mine.at = read_hand();
            if (!mine.struck) mine.peak = std::max({mine.peak, mine.at.pressure, read_unit(hand_.peak)});
        }
        if (!mine.struck) {
            if (!mine.lifted && t < feel_.wait_s) continue;
            mine.struck = true;
            mine.active = !mine.lifted;
            start_pluck(mine.layer, mine.hand.strike(t, mine.peak), mine.tone, std::min(mine.beat, scene_beat())); // Menos, si acaba de entrar otra escena
            continue;
        }
        const double beat = scene_beat();
        if (const auto pluck = mine.hand.step(t, mine.at, harmony_.chord_at(beat + kPluckAhead))) start_pluck(mine.layer, *pluck, mine.tone, beat);
        if (mine.lifted) mine.active = mine.hand.has_pending();
    }
}

void Engine::start_pluck(std::size_t layer_index, const Pluck& pluck, Tone tone, double beat) noexcept {
    Layer& layer = layers_[layer_index];
    float ringing = 0.0f;
    for (Voice& voice : voices_) {
        if (!voice.plucked || voice.layer != layer_index || !voice.synth->is_held()) continue;
        if (voice.midi == pluck.midi) {
            voice.synth->release(); // La misma cuerda: el dedo la para antes de volver a pulsarla
        } else {
            ringing += voice.synth->envelope() * voice.synth->envelope();
        }
    }
    const float strength = (kPluckSoftest + (1.0f - kPluckSoftest) * pluck.strength) * std::pow(1.0f + ringing, kPluckStackPower);
    const Census now = census(layer_index);
    const auto free_slot = std::find_if(voices_.begin(), voices_.end(), [](const Voice& voice) { return voice.synth->is_idle(); });
    if (free_slot == voices_.end()) return;
    if (now.sounding >= kMaxVoices && !now.silenced && layer.gain.is_silent()) return;
    if (now.held >= layer.config.max_polyphony && now.oldest_in_layer) now.oldest_in_layer->synth->release();
    if (now.sounding >= kMaxVoices && now.victim) now.victim->synth->steal();

    Voice& voice = *free_slot;
    voice.layer = layer_index;
    voice.side = 0;
    voice.mirror = false;
    voice.order = note_counter_++;
    voice.stroke = kNoBow;
    voice.midi = pluck.midi;
    voice.plucked = true;
    voice.shine = kPluckDull + (kPluckBright - kPluckDull) * pluck.strength;
    voice.settled = beat + kPluckAhead;
    voice.tone = tone;
    voice.synth = &voice.of(layer.config.instrument);
    voice.synth->start(voice.midi, strength, ~std::uint64_t{0}, static_cast<std::uint32_t>(note_counter_));
    voice.synth->touch(touch_amount(layer_index, true));
    const float angle = (pluck.pan + 1.0f) * 0.25f * std::numbers::pi_v<float>;
    voice.toward_side[0].snap(std::cos(angle));
    voice.toward_side[1].snap(std::sin(angle));
}

// Un acorde nuevo apaga con la mano lo que no es suyo. Una nota que se adelantó ya es de él.
void Engine::damp_plucks() noexcept {
    const Chord* chord = nullptr;
    for (Voice& voice : voices_) {
        if (!voice.plucked || !voice.synth->is_held()) continue;
        const double beat = scene_beat();
        if (beat < voice.settled) continue;
        if (!chord) chord = &harmony_.chord_at(beat);
        if (!rings_on(*chord, voice.tone, layers_[voice.layer].config.instrument, voice.midi)) voice.synth->release();
    }
}

// El roce de una nota que empieza. Un reflejo no cuenta para las siguientes: no cambia nada de ellas.
float Engine::touch_amount(std::size_t layer_index, bool counts) noexcept {
    const std::uint64_t now = clock_.position();
    OnsetCrowd& own = layers_[layer_index].crowd;
    const float amount = shared_touch(own.before(now, sample_rate_), crowd_.before(now, sample_rate_));
    const float near = kArcFar + (1.0f - kArcFar) * arc_.value();
    if (counts) {
        own.add(now, sample_rate_);
        crowd_.add(now, sample_rate_);
    }
    return near * amount;
}

// El reflejo de una nota que acaba de empezar. Nunca le quita el sitio a otra: si las 24 están
// ocupadas, no suena.
void Engine::start_mirror(std::size_t layer_index, const BreathNote& note) noexcept {
    Layer& layer = layers_[layer_index];
    const LayerConfig& config = layer.config;
    // De un acorde se refleja su nota más grave, y las demás cuentan para no rozarlas.
    std::array<int, 2 * kMaxVoices> near{};
    std::size_t count = 0;
    BreathNote source = note;
    source.midi = fold_into_range(note.midi, config);
    for (std::size_t ahead = 1; count < kMaxVoices; ++ahead) {
        const BreathNote* const other = layer.breath.peek(ahead);
        if (!other || other->start - note.start > kStrumBeats) break;
        const int midi = fold_into_range(other->midi, config);
        near[count++] = midi;
        source.midi = std::min(source.midi, midi);
    }

    std::size_t sounding = 0, side = 0;
    std::uint64_t latest = 0;
    Voice* before = nullptr;
    for (auto& voice : voices_) {
        if (voice.synth->is_idle() || voice.synth->is_fading()) continue;
        ++sounding;
        if (voice.layer != layer_index || !voice.synth->is_held()) continue;
        if (voice.mirror) {
            before = &voice;
            continue;
        }
        near[count++] = voice.midi;
        if (voice.order >= latest) {
            latest = voice.order;
            side = 1 - voice.side; // Enfrente de la nota que refleja
        }
    }
    // El reflejo de un acorde dura lo que la nota que refleja, aunque las otras se muevan.
    if (before && config.instrument == Instrument::Viola) return;
    if (before) before->synth->release();
    const auto mirrored = mirror_note(source, config, harmony_, {near.data(), count});
    const auto slot = std::find_if(voices_.begin(), voices_.end(), [](const Voice& voice) { return voice.synth->is_idle(); });
    if (!mirrored || sounding >= kMaxVoices || slot == voices_.end()) return;

    slot->layer = layer_index;
    slot->side = layer.open ? side : 0;
    slot->midi = fold_into_range(mirrored->midi, config);
    slot->mirror = true;
    slot->stroke = kNoBow;
    slot->plucked = false;
    if (config.instrument == Instrument::Viola) slot->viola.set_preset(config.preset);
    slot->synth = &slot->of(config.instrument);
    const std::uint64_t now = clock_.position(), end = clock_.sample_at(origin_ + mirrored->end());
    slot->synth->start(slot->midi, mirrored->velocity, end > now ? end - now : 1, 0x5bd1e995u + ++mirror_counter_);
    if (mirrored->ramp > 0.0f) {
        slot->synth->soften(mirrored->ramp);
    } else {
        slot->synth->touch(kMirrorTouch * touch_amount(layer_index, false));
    }
    // Una melodía se queda en su lado, con el reflejo enfrente, en vez de saltar en cada nota.
    if (config.instrument != Instrument::Viola) layer.next_side = 0;
}

void Engine::update_filter(Layer& layer) const noexcept {
    const float opening = std::max(0.0f, layer.cutoff.value() - kArcClosed * (1.0f - arc_.value()));
    const double cutoff = kMinCutoffHz * std::pow(kMaxCutoffHz / kMinCutoffHz, opening);
    for (Side& side : layer.sides) side.filter.set(cutoff, kFilterQ, sample_rate_);
}

// Limitador estéreo enlazado: ataque rápido, recuperación lenta y sin latencia.
// La ganancia se suaviza aparte porque su pendiente cambia de golpe al cruzar el
// umbral, y ese quiebro se oye como un click leve.
float Engine::master_gain(float left, float right) noexcept {
    const float level = std::max(std::abs(left), std::abs(right));
    limiter_level_ +=
        (level > limiter_level_ ? limiter_attack_ : limiter_release_) * (level - limiter_level_);
    const float target =
        limiter_level_ > kLimiterThreshold ? kLimiterThreshold / limiter_level_ : 1.0f;
    limiter_gain_ += limiter_smoothing_ * (target - limiter_gain_);
    return limiter_gain_;
}

void Engine::render(float* out, std::uint32_t frames) noexcept {
    std::array<float, kControlInterval> dry_left{};
    std::array<float, kControlInterval> dry_right{};
    std::array<float, kControlInterval> wet{};
    std::array<float, kControlInterval> early_left{}, early_right{}, body{}; // Para la sala (room.h)
    std::array<float, kControlInterval> water{}, echo_left{}, echo_right{}, breeze_left{}, breeze_right{};
    bool any_tinted = false;
    // El arco va aparte de la expresión de cada capa: ni la agita ni cambia lo que decide tocar.
    std::array<float, kControlInterval> arc_gain, arc_near;
    for (std::uint32_t n = 0; n < frames; ++n) {
        const float rest = 1.0f - arc_.next();
        arc_gain[n] = 1.0f - (1.0f - kArcQuiet) * rest;
        arc_near[n] = 1.0f - (1.0f - kArcFar) * rest;
    }

    for (std::size_t i = 0; i < kMaxLayers; ++i) {
        Layer& layer = layers_[i];
        if (layer.state == LayerState::Off) continue;
        std::array<float, kControlInterval> expression;
        for (std::uint32_t n = 0; n < frames; ++n) expression[n] = layer.expression.next() * arc_gain[n];

        std::array<float, kControlInterval> buffer{}, far_buffer{}; // Un lado y el otro
        std::array<float, kControlInterval> stack;
        if (layer.config.bowed) {
            for (std::uint32_t n = 0; n < frames; ++n) stack[n] = layer.stack.next();
        }
        for (auto& voice : voices_) {
            if (voice.layer != i) continue;
            if (layer.config.bowed) {
                if (voice.synth->is_idle()) continue;
                layer.tail = bow_tail_samples_;
                std::array<float, kControlInterval> alone{}, own;
                if (voice.plucked) own.fill(voice.shine);
                voice.synth->render_add(alone.data(), voice.plucked ? own.data() : expression.data(), frames);
                for (std::uint32_t n = 0; n < frames; ++n) {
                    buffer[n] += alone[n] * stack[n] * voice.toward_side[0].next();
                    far_buffer[n] += alone[n] * stack[n] * voice.toward_side[1].next();
                }
                continue;
            }
            if (voice.side == 1 && !voice.synth->is_idle()) layer.tail = side_tail_samples_;
            voice.synth->render_add(voice.side == 0 ? buffer.data() : far_buffer.data(), expression.data(), frames);
        }
        auto& [near_side, far_side] = layer.sides;
        const bool both = layer.tail > 0;
        if (layer.has_body) near_side.body.process(buffer.data(), frames);
        if (layer.has_body && both) far_side.body.process(far_buffer.data(), frames);
        // Los modos graves son del cello, que solo tiene dos lados si se frota a mano.
        for (std::size_t m = 0; m < layer.low_modes.size(); ++m) {
            const float gain = layer.low_mode_gain[m];
            if (gain == 0.0f) continue;
            for (std::uint32_t n = 0; n < frames; ++n) {
                buffer[n] += gain * layer.low_modes[m].bandpass(buffer[n]);
            }
            if (!layer.config.bowed || !both) continue;
            for (std::uint32_t n = 0; n < frames; ++n) far_buffer[n] += gain * layer.far_low_modes[m].bandpass(far_buffer[n]);
        }
        const bool tinted = !(layer.water.is_off() && layer.echo.is_off() && layer.breeze.is_off());
        any_tinted = any_tinted || tinted;
        const Seat seat = seat_of(layer.config.instrument);
        for (std::uint32_t n = 0; n < frames; ++n) {
            layer.cutoff.next();
            const float shake = 1.0f - kTremoloDepth * layer.tremolo.next() * layer.tremolo_lfo.next_unipolar();
            const float delay = ModDelay::kMinDelay + wobble_range_ * layer.wobble.next() * layer.wobble_lfo.next_unipolar();
            float sample = near_side.filter.lowpass(buffer[n]) * expression[n];
            sample *= shake;
            sample = near_side.wobble_line.process(sample, delay);
            float far_sample = 0.0f;
            if (both) far_sample = far_side.wobble_line.process(far_side.filter.lowpass(far_buffer[n]) * expression[n] * shake, delay);
            if (layer.fade_left > 0) {
                const float left =
                    static_cast<float>(--layer.fade_left) / static_cast<float>(layer.fade_length);
                const float level = layer.state == LayerState::FadingOut ? left : 1.0f - left;
                const float smooth = level * level * (3.0f - 2.0f * level); // Sin esquinas en los extremos
                sample *= smooth;
                far_sample *= smooth;
            }
            const float gain = layer.gain.next(); // Antes de repartirla: los envíos bajan con ella
            sample *= gain;
            far_sample *= gain;
            float left = sample * near_side.left.next(), right = sample * near_side.right.next();
            const float far_left = far_side.left.next(), far_right = far_side.right.next();
            if (both) {
                left += far_sample * far_left;
                right += far_sample * far_right;
                sample += far_sample; // La reverb, el Agua y el nivel no saben de lados
                if (layer.config.bowed) sample *= std::numbers::sqrt2_v<float> * 0.5f; // Repartida a potencia constante
            }
            layer.level = std::max(std::abs(sample), layer.level * level_decay_);
            dry_left[n] += left;
            dry_right[n] += right;
            const float send = layer.send.next();
            wet[n] += sample * send * seat.tail;
            early_left[n] += left * send * seat.early * arc_near[n];
            early_right[n] += right * send * seat.early * arc_near[n];
            body[n] += sample * std::min(kBodyPerSend * send, kMostBody) * seat.body;
            if (!tinted) continue;
            water[n] += sample * layer.water.next();
            const float echo = layer.echo.next(), breeze = layer.breeze.next();
            echo_left[n] += left * echo;
            echo_right[n] += right * echo;
            breeze_left[n] += left * breeze;
            breeze_right[n] += right * breeze;
        }
        if (both) {
            layer.tail -= std::min(layer.tail, frames);
            if (layer.tail == 0) { // Ya calla: la próxima vez empieza de cero
                far_side.clear();
                for (Svf& mode : layer.far_low_modes) mode.reset();
            }
        }
    }

    const bool tints = any_tinted || !(water_.asleep() && echo_.asleep() && breeze_.asleep());
    for (std::uint32_t n = 0; n < frames; ++n) {
        float left = dry_left[n];
        float right = dry_right[n];
        if (tints) wet[n] += kWaterToRoom * water_.process(water[n]);
        room_.process_add({early_left[n], early_right[n], wet[n], body[n]}, kRoomSide, left, right);
        if (tints) {
            echo_.process_add(echo_left[n], echo_right[n], left, right);
            breeze_.process_add(breeze_left[n], breeze_right[n], left, right);
        }
        stage_.process(left, right);
        left *= kMasterGain;
        right *= kMasterGain;
        const float gain = master_gain(left, right);
        out[2 * n] = soft_clip(left * gain);
        out[2 * n + 1] = soft_clip(right * gain);
    }
}

void Engine::process(float* interleaved_stereo, std::uint32_t frames) noexcept {
    const ScopedFlushDenormals flush_denormals;

    for (std::size_t i = 0; i < kMaxLayers; ++i) read_modulation(i, false);
    const bool playing = playing_.load(std::memory_order_relaxed) && !ringing_;
    if (was_playing_ && !playing) {
        for (auto& voice : voices_) {
            if (!ringing_ && is_live(voice)) continue; // Lo que se frota a mano suena también en pausa
            if (!ringing_ || sustains(layers_[voice.layer].config.instrument)) voice.synth->release();
        }
    }
    if (playing && !was_playing_) {
        for (auto& layer : layers_) layer.join = true;
    }
    was_playing_ = playing;
    if (!playing && has_next_scene_) enter_scene(kBeatsPerBar * std::floor(clock_.beats() / kBeatsPerBar));

    while (frames > 0) {
        std::uint32_t segment = std::min(frames, kControlInterval - control_phase_);
        if (has_next_scene_) {
            const double bar = bar_from_now();
            const std::uint64_t until_bar = clock_.sample_at(bar) - clock_.position();
            if (until_bar == 0) {
                enter_scene(bar);
            } else {
                segment = static_cast<std::uint32_t>(std::min<std::uint64_t>(segment, until_bar));
            }
        }
        if (control_phase_ == 0) arc_.set_target(arc_now());
        for (std::size_t i = 0; i < kMaxLayers; ++i) {
            Layer& layer = layers_[i];
            if (layer.state == LayerState::Off) continue;
            if (control_phase_ == 0) {
                update_filter(layer);
                measure_agitation(layer);
            }
            // El final de un fundido coincide siempre con el de un segmento.
            if (layer.fade_left > 0) segment = std::min(segment, layer.fade_left);
            if (!playing || layer.state != LayerState::On) continue;
            if (layer.config.bowed) {
                if (layer.join) rewind_bows(i, true);
                layer.join = false;
                segment = static_cast<std::uint32_t>(std::min<std::uint64_t>(segment, follow_bows(i) - clock_.position()));
                continue;
            }
            const std::uint64_t mask_change = follow_mask(i);
            if (layer.join && (!layer.muted || breathes(layer))) join_pattern(i); // En un hueco decide sus notas, aunque no suenen
            layer.join = false;
            trigger_due_events(i);
            segment = static_cast<std::uint32_t>(std::min<std::uint64_t>(segment, mask_change - clock_.position()));
            const std::uint64_t until_next = layer.next_sample - clock_.position();
            segment = static_cast<std::uint32_t>(std::min<std::uint64_t>(segment, until_next));
        }

        if (control_phase_ == 0) {
            steer_bows();
            follow_hands();
            if (playing) follow_runs();
            damp_plucks();
        }

        render(interleaved_stereo, segment);

        if (playing) clock_.advance(segment);
        for (std::size_t i = 0; i < kMaxLayers; ++i) {
            if (layers_[i].fade_left == 0) finish_fade(i);
        }
        control_phase_ = (control_phase_ + segment) % kControlInterval;
        interleaved_stereo += 2 * static_cast<std::size_t>(segment);
        frames -= segment;
    }

    const auto active = std::count_if(voices_.begin(), voices_.end(), [](const Voice& voice) {
        return !voice.synth->is_idle() && !voice.synth->is_fading();
    });
    feedback_.active_voices.store(static_cast<int>(active), std::memory_order_relaxed);
    feedback_.beat_position.store(clock_.beats(), std::memory_order_relaxed);
    feedback_.scene_beat.store(scene_beat(), std::memory_order_relaxed);
    for (std::size_t i = 0; i < kMaxLayers; ++i) {
        feedback_.layer_level[i].store(std::min(layers_[i].level, 1.0f), std::memory_order_relaxed);
    }
}

} // namespace chroma
