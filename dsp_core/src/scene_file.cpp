#include <cmath>
#include <sstream>

#include "chroma/scene.h"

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
std::optional<SceneSpec> parse_scene(std::string_view text, std::string& error) {
    constexpr std::size_t kMaxText = 64 * 1024;
    constexpr int kNaturals[] = {0, 2, 4, 5, 7, 9, 11}; // Do mayor y La menor comparten notas
    if (text.size() > kMaxText) {
        error = "archivo demasiado grande";
        return std::nullopt;
    }
    std::istringstream lines{std::string(text)};
    SceneSpec spec;
    std::string line;
    bool header = false, needs_b = false;
    std::vector<ProgressionStep>* steps = &spec.steps;
    for (int number = 1; std::getline(lines, line); ++number) {
        std::istringstream words(line);
        std::string order;
        if (!(words >> order) || order[0] == '#') continue;
        bool ok = false;
        if (!header) {
            int version = 0;
            ok = order == "chroma-scene" && words >> version && version == 1;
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
        } else if (order == "bpm") {
            ok = words >> spec.bpm && std::isfinite(spec.bpm);
        } else if (order == "chord") {
            double beats = 0.0;
            int root = 0, bass = 0, tone = 0;
            std::vector<int> tones;
            if (words >> beats >> root >> bass) {
                while (words >> tone) tones.push_back(tone);
                const auto chord = words.eof() ? make_chord(root, bass, tones, kNaturals) : std::nullopt;
                ok = chord.has_value() && std::isfinite(beats);
                if (ok) steps->push_back({*chord, beats});
            }
        } else if (order == "section") {
            std::string section, rest;
            words >> section;
            ok = (section == "A" || section == "B") && !(words >> rest);
            steps = section == "B" ? &spec.steps_b : &spec.steps;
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

} // namespace chroma
