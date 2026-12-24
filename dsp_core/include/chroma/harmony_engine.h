#pragma once

#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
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

// Armonía global: una única progresión en bucle que comparten todas las capas.
class HarmonyEngine {
public:
    static constexpr std::size_t kMaxSteps = 16;

    HarmonyEngine() noexcept { set_progression(kAMinorProgression, Mode::AMinor); }

    // Devuelve false, sin modificar nada, si la progresión no es válida.
    bool set_progression(std::span<const ProgressionStep> steps, Mode mode) noexcept {
        if (steps.empty() || steps.size() > kMaxSteps) return false;
        double total = 0.0;
        for (const auto& step : steps) {
            if (!(step.beats > 0.0) || step.chord.tone_count < 1 || step.chord.tone_count > 7) {
                return false;
            }
            total += step.beats;
        }
        for (std::size_t i = 0; i < steps.size(); ++i) steps_[i] = steps[i];
        count_ = steps.size();
        length_beats_ = total;
        mode_ = mode;
        return true;
    }

    const Chord& chord_at(double beat) const noexcept {
        double pos = std::fmod(beat, length_beats_);
        for (std::size_t i = 0; i + 1 < count_; ++i) {
            if (pos < steps_[i].beats) return steps_[i].chord;
            pos -= steps_[i].beats;
        }
        return steps_[count_ - 1].chord;
    }

    // Beats que faltan para que acabe el acorde que suena en `beat`; siempre más de 0.
    double beats_left(double beat) const noexcept {
        double pos = std::fmod(beat, length_beats_);
        for (std::size_t i = 0; i + 1 < count_; ++i) {
            if (pos < steps_[i].beats) return steps_[i].beats - pos;
            pos -= steps_[i].beats;
        }
        return steps_[count_ - 1].beats - pos;
    }

    Mode mode() const noexcept { return mode_; }
    double length_beats() const noexcept { return length_beats_; }

    // i - VI - iv - V en La menor. El V es Mi mayor: usa la sensible (Sol#).
    static constexpr std::array<ProgressionStep, 4> kAMinorProgression{{
        {{9, 3, {0, 2, 3, 5, 7, 8, 10}}, 4.0}, // Am, eólico
        {{5, 3, {0, 2, 4, 6, 7, 9, 11}}, 4.0}, // F, lidio
        {{2, 3, {0, 2, 3, 5, 7, 9, 10}}, 4.0}, // Dm, dórico
        {{4, 3, {0, 1, 4, 5, 7, 8, 10}}, 4.0}, // E, frigio dominante
    }};

private:
    std::array<ProgressionStep, kMaxSteps> steps_{};
    std::size_t count_ = 0;
    double length_beats_ = 0.0;
    Mode mode_ = Mode::AMinor;
};

} // namespace chroma
