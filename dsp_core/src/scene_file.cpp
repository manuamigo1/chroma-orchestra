#include <algorithm>
#include <charconv>
#include <cmath>
#include <sstream>

#include "chroma/scene.h"
#include "piece.h"

namespace chroma {

// Texto, una orden por línea; `#` abre un comentario:
//   chroma-scene 1
//   name <texto>
//   mode CMajor|AMinor
//   bpm <número>
//   chord <beats> <fundamental> <bajo> <nota> <nota>...    clases de altura, 0 = Do
// Y, solo si tiene dos secciones:
//   section A|B     los acordes que siguen son suyos; sin esta orden, de la A
//   form A A B B    en qué orden suenan, hasta 8; si falta, este mismo
// Una pieza empieza por `chroma-piece 1`, dice `tempo` en vez de `bpm` y añade (todos los beats son negras):
//   key <nota>...           las 7 clases de altura de la tonalidad, antes que los acordes; si falta, las de Do mayor
//   meter <partes> <figura> tiene que dar compases de cuatro negras: 4 4, 2 2...
//   note <papel> <beat> <beats que dura> <midi> <velocidad>    de la sección en la que esté (piece.h)
//   play <papel> <beat> <beats que dura>    un papel sin notas improvisa solo en sus tramos; si no tiene ninguno, siempre
std::optional<SceneSpec> parse_scene(std::string_view text, std::string& error) {
    constexpr std::size_t kMaxText = 64 * 1024;
    if (text.size() > kMaxText) {
        error = "archivo demasiado grande";
        return std::nullopt;
    }
    std::istringstream lines{std::string(text)};
    SceneSpec spec;
    std::string line;
    bool header = false, piece = false, needs_b = false;
    std::vector<ProgressionStep>* steps = &spec.steps;
    std::vector<PieceNote>* notes = &spec.notes;
    std::vector<PieceCue>* cues = &spec.cues;
    for (int number = 1; std::getline(lines, line); ++number) {
        std::istringstream words(line);
        std::string order;
        if (!(words >> order) || order[0] == '#') continue;
        bool ok = false;
        if (!header) {
            int version = 0;
            piece = order == "chroma-piece";
            ok = (piece || order == "chroma-scene") && words >> version && version == 1;
            header = true;
        } else if (order == "name") {
            std::getline(words >> std::ws, spec.name);
            if (!spec.name.empty() && spec.name.back() == '\r') spec.name.pop_back();
            ok = !spec.name.empty();
        } else if (order == "mode") {
            std::string mode;
            words >> mode;
            ok = mode == "CMajor" || mode == "AMinor";
            spec.mode = mode == "CMajor" ? Mode::CMajor : Mode::AMinor;
        } else if (order == (piece ? "tempo" : "bpm")) {
            ok = words >> spec.bpm && std::isfinite(spec.bpm);
        } else if (order == "chord") {
            double beats = 0.0;
            int root = 0, bass = 0, tone = 0;
            std::vector<int> tones;
            if (words >> beats >> root >> bass) {
                while (words >> tone) tones.push_back(tone);
                const auto chord = words.eof() ? make_chord(root, bass, tones, spec.key) : std::nullopt;
                ok = chord.has_value() && std::isfinite(beats);
                if (ok) steps->push_back({*chord, beats});
            }
        } else if (piece && order == "key") {
            int pitch = 0;
            spec.key.clear();
            while (words >> pitch) spec.key.push_back(pitch);
            std::vector<int> different = spec.key;
            std::sort(different.begin(), different.end());
            different.erase(std::unique(different.begin(), different.end()), different.end());
            ok = words.eof() && spec.key.size() == 7 && different.size() == 7 && different.front() >= 0 && different.back() < 12 &&
                 spec.steps.empty() && spec.steps_b.empty(); // Los acordes ya leídos irían con otra
        } else if (piece && order == "meter") {
            auto& [parts, figure] = spec.meter;
            ok = words >> parts >> figure && parts > 0 && figure > 0 && 4 * parts == static_cast<int>(kBeatsPerBar) * figure;
        } else if (piece && order == "note") {
            PieceNote note;
            std::string part, rest;
            words >> part >> note.beat >> note.beats >> note.midi >> note.velocity;
            const auto at = std::find(kPartNames.begin(), kPartNames.end(), part);
            ok = words && !(words >> rest) && at != kPartNames.end() && std::isfinite(note.beat) && std::isfinite(note.beats) &&
                 note.midi >= 0 && note.midi <= 127 && note.velocity >= 1 && note.velocity <= 127;
            note.role = static_cast<int>(at - kPartNames.begin());
            if (ok) notes->push_back(note);
        } else if (piece && order == "play") {
            PieceCue cue;
            std::string part, rest;
            words >> part >> cue.beat >> cue.beats;
            const auto at = std::find(kPartNames.begin(), kPartNames.end(), part);
            ok = words && !(words >> rest) && at != kPartNames.end() && std::isfinite(cue.beat) && std::isfinite(cue.beats);
            cue.role = static_cast<int>(at - kPartNames.begin());
            if (ok) cues->push_back(cue);
        } else if (order == "section") {
            std::string section, rest;
            words >> section;
            ok = (section == "A" || section == "B") && !(words >> rest);
            steps = section == "B" ? &spec.steps_b : &spec.steps;
            notes = section == "B" ? &spec.notes_b : &spec.notes;
            cues = section == "B" ? &spec.cues_b : &spec.cues;
            needs_b |= section == "B";
        } else if (order == "form") {
            std::string section;
            spec.order.clear();
            ok = true;
            while (words >> section) {
                ok &= section == "A" || section == "B";
                spec.order.push_back(section == "B" ? 1 : 0);
                needs_b |= section == "B";
            }
            ok &= !spec.order.empty() && spec.order.size() <= HarmonyEngine::kMaxOrder;
        }
        if (!ok) {
            error = "linea " + std::to_string(number) + " no valida";
            return std::nullopt;
        }
    }
    if (!header || spec.steps.empty()) {
        error = "no es una escena";
        return std::nullopt;
    }
    if (needs_b && spec.steps_b.empty()) {
        error = "falta la seccion B";
        return std::nullopt;
    }
    return spec;
}

std::string write_scene(const SceneSpec& spec) {
    const bool piece = !(spec.notes.empty() && spec.notes_b.empty() && spec.cues.empty() && spec.cues_b.empty());
    std::string text = piece ? "chroma-piece 1\n" : "chroma-scene 1\n";
    const auto number = [&text](double value) { // El más corto que vuelve a dar el mismo número
        char digits[32];
        text.append(digits, std::to_chars(digits, digits + sizeof digits, value).ptr);
    };
    text += spec.mode == Mode::CMajor ? "mode CMajor\n" : "mode AMinor\n";
    if (piece) {
        text += "key";
        for (const int pitch : spec.key) text += ' ' + std::to_string(pitch);
        text += "\nmeter " + std::to_string(spec.meter[0]) + ' ' + std::to_string(spec.meter[1]) + '\n';
    }
    text += piece ? "tempo " : "bpm ";
    number(spec.bpm);
    text += '\n';
    const auto write_section = [&](const std::vector<ProgressionStep>& steps, const std::vector<PieceCue>& cues, const std::vector<PieceNote>& notes) {
        for (const ProgressionStep& step : steps) {
            const Chord& chord = step.chord;
            const auto pitch = [&chord](int degree) { return ' ' + std::to_string((chord.root_pc + chord.scale[static_cast<std::size_t>(degree)]) % 12); };
            text += "chord ";
            number(step.beats);
            text += ' ' + std::to_string(chord.root_pc) + pitch(chord.bass);
            for (int i = 0; i < chord.tone_count; ++i) text += pitch(chord.tones[static_cast<std::size_t>(i)]);
            text += '\n';
        }
        for (const PieceCue& cue : cues) {
            text += "play ";
            text += kPartNames[static_cast<std::size_t>(cue.role)];
            text += ' ';
            number(cue.beat);
            text += ' ';
            number(cue.beats);
            text += '\n';
        }
        for (const PieceNote& note : notes) {
            text += "note ";
            text += kPartNames[static_cast<std::size_t>(note.role)];
            text += ' ';
            number(note.beat);
            text += ' ';
            number(note.beats);
            text += ' ' + std::to_string(note.midi) + ' ' + std::to_string(note.velocity) + '\n';
        }
    };
    if (spec.steps_b.empty()) {
        write_section(spec.steps, spec.cues, spec.notes);
        return text;
    }
    text += "form";
    if (spec.order.empty()) text += " A A B B";
    for (const int section : spec.order) text += section == 0 ? " A" : " B";
    text += "\nsection A\n";
    write_section(spec.steps, spec.cues, spec.notes);
    text += "section B\n";
    write_section(spec.steps_b, spec.cues_b, spec.notes_b);
    return text;
}

} // namespace chroma
