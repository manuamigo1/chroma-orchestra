#include "piece.h"

#include <algorithm>

#include "chroma/bowed_string_voice.h"
#include "chroma/celesta_voice.h"
#include "chroma/clarinet_voice.h"
#include "chroma/harp_voice.h"
#include "chroma/role_layers.h"

namespace chroma {
namespace {

// Lo que sabe tocar cada voz. Fuera de ahí el motor movería la nota de octava, y en una partitura eso es otra nota.
PitchRange playable(Instrument instrument) {
    switch (instrument) {
        case Instrument::Cello: return {kCello.lowest_midi, kCello.highest_midi};
        case Instrument::Harp: return {HarpVoice::kLowestMidi, HarpVoice::kHighestMidi};
        case Instrument::Clarinet: return {ClarinetVoice::kLowestMidi, ClarinetVoice::kHighestMidi};
        case Instrument::Celesta: return {CelestaVoice::kLowestMidi, CelestaVoice::kHighestMidi};
        case Instrument::Viola: break;
    }
    return {kViola.lowest_midi, kViola.highest_midi};
}

int most_together(const std::vector<PieceNote>& notes, int role) {
    int most = 0;
    for (const PieceNote& at : notes) {
        if (at.role != role) continue;
        most = std::max(most, static_cast<int>(std::count_if(notes.begin(), notes.end(), [&](const PieceNote& other) {
            return other.role == role && other.beat <= at.beat && other.beat + other.beats > at.beat;
        })));
    }
    return most;
}

} // namespace

std::string write_notes(const SceneSpec& spec, Scene& scene) {
    const std::vector<PieceNote>* const sections[] = {&spec.notes, &spec.notes_b};
    const HarmonyEngine& harmony = scene.harmony;
    for (int role = 0; role < kRoleCount; ++role) {
        const auto index = static_cast<std::size_t>(role);
        const std::string name{kPartNames[index]};
        LayerConfig part = role_layer(role);
        const PitchRange range = playable(part.instrument);
        std::array<MidiPattern, HarmonyEngine::kMaxSections> patterns;
        std::array<bool, HarmonyEngine::kMaxSections> plays{};
        part.max_polyphony = 1;
        for (std::size_t s = 0; s < patterns.size(); ++s) {
            const auto section = static_cast<int>(s);
            const double length = harmony.section_length(section);
            // El beat de la escena en el que empieza la sección por primera vez: el acorde se busca como lo hará el motor.
            double start = 0.0;
            for (std::uint64_t i = 0; i < harmony.order_size(); ++i) {
                if (harmony.span(i).section != section) continue;
                start = harmony.span(i).start;
                break;
            }
            patterns[s] = MidiPattern(spec.mode, length);
            for (const PieceNote& note : *sections[s]) {
                if (note.role != role) continue;
                plays[s] = true;
                const std::string where = name + ", nota " + std::to_string(note.midi) + " en el beat " + std::to_string(note.beat);
                if (note.midi < range.low || note.midi > range.high) return where + ": fuera de su registro";
                const RelativeNote relative = relate_note(note.midi, harmony.chord_at(start + note.beat), part.register_base);
                if (patterns[s].size() == MidiPattern::kMaxEvents) return name + ": mas de 256 notas en una seccion";
                if (!patterns[s].add({note.beat, note.beats, relative, static_cast<float>(note.velocity) / 127.0f})) return where + ": no cabe en su seccion";
            }
            // El clarinete es uno solo: si dos notas se pisan, la nueva suelta a la otra.
            if (part.instrument != Instrument::Clarinet) part.max_polyphony = std::max(part.max_polyphony, most_together(*sections[s], role));
        }
        if (!plays[0] && !plays[1]) continue;
        if (harmony.has_sections() ? plays[0] != plays[1] : plays[1]) return name + ": tiene que tocar en todas las secciones";
        part.pattern = patterns[0];
        scene.parts[index] = part;
        scene.parts_b[index] = patterns[1];
        scene.written[index] = true;
    }
    return {};
}

std::string write_cues(const SceneSpec& spec, Scene& scene) {
    const std::vector<PieceCue>* const sections[] = {&spec.cues, &spec.cues_b};
    for (std::size_t s = 0; s < HarmonyEngine::kMaxSections; ++s) {
        for (const PieceCue& cue : *sections[s]) {
            const auto index = static_cast<std::size_t>(cue.role);
            const std::string name{kPartNames[index]};
            if (scene.written[index]) return name + ": tiene sus notas escritas, no lleva tramos";
            if (!(cue.beat >= 0.0) || !(cue.beats > 0.0) || !(cue.beat + cue.beats <= scene.harmony.section_length(static_cast<int>(s)))) {
                return name + ", tramo en el beat " + std::to_string(cue.beat) + ": no cabe en su seccion";
            }
            RoleCues& own = scene.cues[index];
            if (own.count[s] == RoleCues::kMaxCues) return name + ": demasiados tramos en una seccion";
            own.cues[s][own.count[s]++] = {cue.beat, cue.beats};
        }
    }
    return {};
}

} // namespace chroma
