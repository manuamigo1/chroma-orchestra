#pragma once

#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <span>

namespace chroma {

enum class Mode : std::uint8_t { CMajor, AMinor };

// Acorde más la escala que suena sobre él. `scale` son semitonos desde la fundamental,
// y `tones`, los pasos de esa escala que forman el acorde: por defecto los alternos, una
// tríada o cuatríada. make_chord() rellena también los sus y las extensiones.
struct Chord {
    int root_pc = 9;
    int tone_count = 3;
    std::array<int, 7> scale{0, 2, 3, 5, 7, 8, 10};
    std::array<int, 7> tones{0, 2, 4, 6, 1, 3, 5};
    int bass = 0; // Paso de la escala que lleva el bajo; 0 = la fundamental
};

enum class NoteRef : std::uint8_t {
    ChordTone, // degree indexa las notas del acorde: 0 fundamental, 1 tercera...
    ScaleStep, // degree cuenta pasos diatónicos desde la fundamental
};

struct RelativeNote {
    NoteRef ref = NoteRef::ChordTone;
    int degree = 0;
    int octave = 0;
    int alteration = 0;
};

struct ProgressionStep {
    Chord chord;
    double beats = 4.0;
};

// Convierte una nota relativa en MIDI. La fundamental se coloca en la primera
// octava que empieza en `register_base`.
inline int resolve_note(const RelativeNote& note, const Chord& chord, int register_base) noexcept {
    const auto mod = [](int a, int n) { return ((a % n) + n) % n; };
    const int size = note.ref == NoteRef::ChordTone ? chord.tone_count : 7;
    const int index = mod(note.degree, size);
    const int wraps = (note.degree - index) / size;
    const int step =
        note.ref == NoteRef::ChordTone ? chord.tones[static_cast<std::size_t>(index)] : index;
    const int root = register_base + mod(chord.root_pc - register_base, 12);
    return root + chord.scale[static_cast<std::size_t>(step)] + 12 * (wraps + note.octave) +
           note.alteration;
}

// Lo contrario, y exacto: resolve_note() devuelve siempre ese mismo `midi`. Una nota del acorde queda escrita como tal; otra
// de su escala, como paso; y una cromática, como el paso de debajo más los semitonos que falten (`alteration`).
inline RelativeNote relate_note(int midi, const Chord& chord, int register_base) noexcept {
    const auto mod = [](int a, int n) { return ((a % n) + n) % n; };
    const int distance = midi - register_base - mod(chord.root_pc - register_base, 12);
    const int interval = mod(distance, 12), octave = (distance - interval) / 12;
    for (int i = 0; i < chord.tone_count; ++i) {
        if (chord.scale[static_cast<std::size_t>(chord.tones[static_cast<std::size_t>(i)])] == interval) return {NoteRef::ChordTone, i, octave, 0};
    }
    int step = 6;
    while (step > 0 && chord.scale[static_cast<std::size_t>(step)] > interval) --step;
    return {NoteRef::ScaleStep, step, octave, interval - chord.scale[static_cast<std::size_t>(step)]};
}

// Armonía global: una única progresión en bucle que comparten todas las capas. Puede tener dos
// secciones, A y B, que se tocan en el orden que se pida (A A B B, por ejemplo) y vuelta a
// empezar. Todos los beats se cuentan desde el principio de la escena.
class HarmonyEngine {
public:
    static constexpr std::size_t kMaxSteps = 48;   // Por sección
    static constexpr std::size_t kMaxSections = 2; // 0 = A, 1 = B
    static constexpr std::size_t kMaxOrder = 8;

    // Una sección cada vez que suena. `index` las numera desde el principio de la escena.
    struct Span {
        std::uint64_t index = 0;
        int section = 0;
        double start = 0.0, length = 0.0;

        double end() const noexcept { return start + length; }
    };

    HarmonyEngine() noexcept { set_progression(kAMinorProgression, Mode::AMinor); }

    // Una sola sección. Devuelve false, sin modificar nada, si la progresión no es válida.
    bool set_progression(std::span<const ProgressionStep> steps, Mode mode) noexcept {
        if (!valid(steps)) return false;
        store(0, steps);
        order_[0] = 0;
        order_count_ = 1;
        length_beats_ = sections_[0].length;
        mode_ = mode;
        return true;
    }

    // Dos secciones. `order` dice cuál suena cada vez (0 = A, 1 = B). Si algo no vale, igual.
    bool set_sections(std::span<const ProgressionStep> a, std::span<const ProgressionStep> b, std::span<const int> order, Mode mode) noexcept {
        if (!valid(a) || !valid(b) || order.empty() || order.size() > kMaxOrder) return false;
        for (const int section : order) {
            if (section < 0 || section >= static_cast<int>(kMaxSections)) return false;
        }
        store(0, a);
        store(1, b);
        order_count_ = order.size();
        length_beats_ = 0.0;
        for (std::size_t i = 0; i < order_count_; ++i) {
            order_[i] = static_cast<std::uint8_t>(order[i]);
            length_beats_ += sections_[order_[i]].length;
        }
        mode_ = mode;
        return true;
    }

    const Chord& chord_at(double beat) const noexcept {
        double pos = 0.0;
        return step_at(beat, pos).chord;
    }

    // Beats que faltan para que acabe el acorde que suena en `beat`; siempre más de 0.
    double beats_left(double beat) const noexcept {
        double pos = 0.0;
        const ProgressionStep& step = step_at(beat, pos);
        return step.beats - pos;
    }

    Mode mode() const noexcept { return mode_; }
    double length_beats() const noexcept { return length_beats_; } // La pieza entera, con sus repeticiones

    // --- Secciones. Sin ellas, cada vuelta de la progresión cuenta como una sección A.

    bool has_sections() const noexcept { return order_count_ > 1 || order_[0] != 0; }
    std::size_t order_size() const noexcept { return order_count_; }
    double section_length(int section) const noexcept { return sections_[static_cast<std::size_t>(section)].length; }

    Span span(std::uint64_t index) const noexcept {
        const auto place = static_cast<std::size_t>(index % order_count_);
        double start = static_cast<double>(index / order_count_) * length_beats_;
        for (std::size_t i = 0; i < place; ++i) start += sections_[order_[i]].length;
        return {index, order_[place], start, sections_[order_[place]].length};
    }
    // Donde empieza por primera vez; 0 si la escena no la tiene, que es donde empieza la que suena en su lugar.
    double first_start(int section) const noexcept {
        for (std::size_t i = 0; i < order_count_; ++i) {
            if (order_[i] == section) return span(i).start;
        }
        return 0.0;
    }
    Span span_at(double beat) const noexcept {
        Span at = span(static_cast<std::uint64_t>(std::floor(beat / length_beats_)) * order_count_);
        while (beat >= at.end()) at = span(at.index + 1);
        return at;
    }
    // Beat en el que entra una sección distinta de la que suena en `beat`; infinito si no la hay.
    double next_change(double beat) const noexcept {
        const Span now = span_at(beat);
        for (std::uint64_t i = 1; i < order_count_; ++i) {
            const Span next = span(now.index + i);
            if (next.section != now.section) return next.start;
        }
        return std::numeric_limits<double>::infinity();
    }

    // i - VI - iv - V en La menor. El V es Mi mayor: usa la sensible (Sol#).
    static constexpr std::array<ProgressionStep, 4> kAMinorProgression{{
        {{9, 3, {0, 2, 3, 5, 7, 8, 10}}, 4.0}, // Am, eólico
        {{5, 3, {0, 2, 4, 6, 7, 9, 11}}, 4.0}, // F, lidio
        {{2, 3, {0, 2, 3, 5, 7, 9, 10}}, 4.0}, // Dm, dórico
        {{4, 3, {0, 1, 4, 5, 7, 8, 10}}, 4.0}, // E, frigio dominante
    }};

private:
    struct Section {
        std::array<ProgressionStep, kMaxSteps> steps{};
        std::size_t count = 0;
        double length = 0.0;
    };

    static bool valid(std::span<const ProgressionStep> steps) noexcept {
        if (steps.empty() || steps.size() > kMaxSteps) return false;
        for (const auto& step : steps) {
            if (!(step.beats > 0.0) || step.chord.tone_count < 1 || step.chord.tone_count > 7) return false;
        }
        return true;
    }

    void store(std::size_t index, std::span<const ProgressionStep> steps) noexcept {
        Section& section = sections_[index];
        section.length = 0.0;
        for (std::size_t i = 0; i < steps.size(); ++i) {
            section.steps[i] = steps[i];
            section.length += steps[i].beats;
        }
        section.count = steps.size();
    }

    // El acorde de `beat`; `pos` queda en los beats que lleva sonando.
    const ProgressionStep& step_at(double beat, double& pos) const noexcept {
        pos = std::fmod(beat, length_beats_);
        std::size_t place = 0;
        for (; place + 1 < order_count_ && pos >= sections_[order_[place]].length; ++place) pos -= sections_[order_[place]].length;
        const Section& section = sections_[order_[place]];
        std::size_t i = 0;
        for (; i + 1 < section.count && pos >= section.steps[i].beats; ++i) pos -= section.steps[i].beats;
        return section.steps[i];
    }

    std::array<Section, kMaxSections> sections_{};
    std::array<std::uint8_t, kMaxOrder> order_{};
    std::size_t order_count_ = 1;
    double length_beats_ = 0.0;
    Mode mode_ = Mode::AMinor;
};

} // namespace chroma
