#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <functional>
#include <limits>

#include "chroma/role_layers.h"
#include "chroma/scene.h"
#include "harmony_tools.h"
#include "piece.h"

namespace chroma {
namespace {

using Notes = std::vector<int>; // MIDI, de grave a agudo

constexpr double kGrid = 0.5;             // Los acordes cambian en corcheas
constexpr double kMaxBeats = 64.0;        // 16 compases: el arpa llega entonces a los 128 eventos
constexpr double kLegato = 0.02;          // Beats entre dos notas de la misma línea
constexpr double kReleaseSeconds = 0.045; // Antelación con que se suelta una nota que ya no encaja
constexpr std::size_t kMaxCandidates = 24;

// --- Conducción de voces -----------------------------------------------------------

struct Voicing {
    Notes notes;
    double cost = 0.0; // De la disposición en sí; el movimiento se suma aparte
};

// Coste de pasar de una disposición a otra: moverse poco y, sobre todo, sin saltos.
double motion_cost(const Notes& from, const Notes& to) {
    double cost = 0.0;
    for (std::size_t i = 0; i < from.size(); ++i) {
        const int leap = std::abs(to[i] - from[i]);
        cost += leap + 0.5 * std::max(0, leap - 4);
    }
    for (std::size_t i = 1; i < from.size(); ++i) {
        const int interval = mod12(to[i] - to[i - 1]);
        const bool parallel = from[i] != to[i] && from[i] - from[i - 1] == to[i] - to[i - 1];
        if (parallel && (interval == 0 || interval == 7)) cost += 1.0;
    }
    return cost;
}

// Lo que rodea a una progresión, además de sus propias repeticiones.
struct Neighbours {
    const Notes* before = nullptr; // La disposición de la que viene
    const Notes* after = nullptr;  // Y a la que va
    bool repeats = true;           // Al acabar, puede volver a su principio
};

// Una disposición por acorde con el menor coste total, contando la vuelta al principio y el paso
// desde las vecinas y hacia ellas.
std::vector<Notes> lead_voices(std::vector<std::vector<Voicing>> options, const Neighbours& around = {}) {
    for (auto& candidates : options) {
        if (candidates.empty()) return {};
        std::stable_sort(candidates.begin(), candidates.end(),
                         [](const Voicing& a, const Voicing& b) { return a.cost < b.cost; });
        if (candidates.size() > kMaxCandidates) candidates.resize(kMaxCandidates);
    }
    double best_total = std::numeric_limits<double>::infinity();
    std::vector<Notes> best;
    for (const Voicing& first : options.front()) {
        std::vector<double> cost{first.cost + (around.before ? motion_cost(*around.before, first.notes) : 0.0)};
        std::vector<Voicing> previous{first};
        std::vector<std::vector<std::size_t>> back;
        for (std::size_t step = 1; step < options.size(); ++step) {
            std::vector<double> next;
            back.emplace_back();
            for (const Voicing& candidate : options[step]) {
                double lowest = std::numeric_limits<double>::infinity();
                std::size_t from = 0;
                for (std::size_t i = 0; i < previous.size(); ++i) {
                    const double total = cost[i] + motion_cost(previous[i].notes, candidate.notes);
                    if (total < lowest) {
                        lowest = total;
                        from = i;
                    }
                }
                next.push_back(lowest + candidate.cost);
                back.back().push_back(from);
            }
            cost = std::move(next);
            previous = options[step];
        }
        std::size_t last = 0;
        for (std::size_t i = 0; i < cost.size(); ++i) {
            if (around.repeats) cost[i] += motion_cost(previous[i].notes, first.notes);
            if (around.after) cost[i] += motion_cost(previous[i].notes, *around.after);
            if (cost[i] < cost[last]) last = i;
        }
        if (cost[last] >= best_total) continue;
        best_total = cost[last];
        best.assign(options.size(), {});
        best.front() = first.notes;
        for (std::size_t step = options.size() - 1; step > 0; --step) {
            best[step] = options[step][last].notes;
            last = back[step - 1][last];
        }
    }
    return best;
}

struct Register {
    int low, high, centre;
};

// Todas las formas de repartir `voices` notas distintas del acorde en el registro, sin
// usar la clase de altura `avoid` (-1 = ninguna).
std::vector<Voicing> spread(const Chord& chord, std::size_t voices, Register where, int min_gap, int max_span,
                            int avoid, const std::function<double(const Notes&)>& cost) {
    std::vector<Voicing> found;
    Notes notes;
    const std::function<void(int)> extend = [&](int from) {
        if (notes.size() == voices) {
            double mean = 0.0;
            for (const int note : notes) mean += note;
            mean /= static_cast<double>(voices);
            found.push_back({notes, cost(notes) + 0.15 * std::abs(mean - where.centre)});
            return;
        }
        for (int midi = from; midi <= where.high; ++midi) {
            if (!in_chord(chord, midi) || mod12(midi) == avoid || (!notes.empty() && midi - notes.front() > max_span)) continue;
            if (std::any_of(notes.begin(), notes.end(), [&](int n) { return mod12(n) == mod12(midi); })) continue;
            notes.push_back(midi);
            extend(midi + min_gap);
            notes.pop_back();
        }
    };
    extend(where.low);
    return found;
}

// En un acorde con menos notas que voces, las que sobran van al unísono con su vecina: así
// la conducción no pierde el hilo y el acorde pobre no empobrece a los demás.
std::vector<Voicing> pad_with_unisons(std::vector<Voicing> found, std::size_t voices) {
    while (!found.empty() && found.front().notes.size() < voices) {
        std::vector<Voicing> wider;
        for (const Voicing& voicing : found) {
            for (std::size_t i = 0; i < voicing.notes.size(); ++i) {
                wider.push_back(voicing);
                Notes& notes = wider.back().notes;
                notes.insert(notes.begin() + static_cast<std::ptrdiff_t>(i), voicing.notes[i]);
            }
        }
        found = std::move(wider);
    }
    return found;
}

double missing_cost(const Chord& chord, const Notes& notes, double (*weight)(const Chord&, int), bool bass_counts) {
    double cost = 0.0;
    for (int i = 0; i < chord.tone_count; ++i) {
        const int interval = tone_interval(chord, i);
        const int pc = mod12(chord.root_pc + interval);
        if (std::any_of(notes.begin(), notes.end(), [&](int n) { return mod12(n) == pc; })) continue;
        // Lo que ya toca el cello no falta.
        cost += weight(chord, interval) * (bass_counts && pc == bass_pc(chord) ? 0.1 : 1.0);
    }
    return cost;
}

// --- Escritura de las partes ----------------------------------------------------------

struct Piece { // Tramo de un acorde dentro de un compás
    double beat, length;
    std::size_t step;
    bool chord_ends; // Al acabar empieza otro acorde
};

struct Score {
    std::vector<ProgressionStep> steps;
    std::vector<Piece> pieces;
    double length = 0.0;
    double release = 0.0; // Beats
    Mode mode = Mode::AMinor;

    const Chord& chord(const Piece& piece) const { return steps[piece.step].chord; }
};

// Las secciones de la escena, una o dos, y cuál puede sonar detrás de cuál.
struct Form {
    std::vector<Score> sections;
    bool follows[2][2] = {{true, false}, {false, false}}; // [i][j]: después de i suena j
};

using Lines = std::vector<Notes>; // Una disposición por acorde

// Conduce las voces de cada sección. La A, como si estuviera sola; la B sale del final de la A y
// acaba buscando su principio.
std::vector<Lines> lead_sections(const Form& form, const std::function<std::vector<Voicing>(const Chord&)>& options_of) {
    std::vector<Lines> lines;
    for (const Score& score : form.sections) {
        std::vector<std::vector<Voicing>> options;
        for (const auto& step : score.steps) options.push_back(options_of(step.chord));
        Neighbours around;
        if (!lines.empty()) around = {&lines[0].back(), &lines[0].front(), form.follows[1][1]};
        Lines led = lead_voices(std::move(options), around);
        if (led.empty()) return {};
        lines.push_back(std::move(led));
    }
    return lines;
}

// El instrumento y el registro son los de la A; de la B solo cambian las notas.
void store(Scene& scene, std::size_t role, std::size_t section, const LayerConfig& part) {
    if (section == 0) {
        scene.parts[role] = part;
    } else {
        scene.parts_b[role] = part.pattern;
    }
}

RelativeNote relative(int midi, const Chord& chord, int register_base) {
    const int root = register_base + mod12(chord.root_pc - register_base);
    const int interval = mod12(midi - root);
    const auto step = std::find(chord.scale.begin(), chord.scale.end(), interval) - chord.scale.begin();
    return {NoteRef::ScaleStep, static_cast<int>(step), (midi - root - interval) / 12, 0};
}

LayerConfig empty_part(const Score& score, int role, int polyphony) {
    LayerConfig part = role_layer(role); // Instrumento y registro
    part.pattern = MidiPattern(score.mode, score.length);
    part.max_polyphony = polyphony;
    return part;
}

bool add(LayerConfig& part, double beat, double beats, int midi, const Chord& chord, float velocity) {
    return part.pattern.add({beat, beats, relative(midi, chord, part.register_base), velocity});
}

// Cello: el bajo escrito, con una segunda arcada en los acordes de compás entero.
bool write_bass(const Form& form, Scene& scene) {
    const auto lines = lead_sections(form, [](const Chord& chord) {
        std::vector<Voicing> options;
        for (int midi = 36; midi <= 52; ++midi) {
            if (mod12(midi) == bass_pc(chord)) options.push_back({{midi}, 0.6 * std::max(0, midi - 47)});
        }
        return options;
    });
    bool ok = !lines.empty();
    for (std::size_t s = 0; s < lines.size(); ++s) {
        const Score& score = form.sections[s];
        LayerConfig part = empty_part(score, 0, 1);
        for (const Piece& piece : score.pieces) {
            const int midi = lines[s][piece.step].front();
            const double end = piece.length - (piece.chord_ends ? score.release : kLegato);
            // Medido con todas las notas iguales: el cello da más pico en torno a su resonancia
            // (Sol♭2-La♭2) y proyecta hasta 3 dB más de Do3 hacia arriba.
            const float level = midi >= 48 || (midi >= 42 && midi <= 44) ? 0.80f : 1.0f;
            const bool downbeat = std::fmod(piece.beat, kBeatsPerBar) == 0.0;
            if (piece.length == kBeatsPerBar) {
                ok &= add(part, piece.beat, 2.95, midi, score.chord(piece), 0.85f * level);
                ok &= add(part, piece.beat + 3.0, end - 3.0, midi, score.chord(piece), 0.60f * level);
            } else {
                ok &= add(part, piece.beat, end, midi, score.chord(piece), (downbeat ? 0.85f : 0.74f) * level);
            }
        }
        store(scene, 0, s, part);
    }
    return ok;
}

// Viola: el colchón, sin doblar el bajo. Una voz que no cambia de nota dentro del compás se
// queda ligada; en los acordes con menos notas que voces, las que sobran callan. Cuántas voces son
// lo decide la A: la B sigue con las mismas.
bool write_pad(const Form& form, Scene& scene) {
    const auto above_bass = [](const Chord& chord) { // Notas del acorde que no lleva el cello
        return static_cast<std::size_t>(chord.tone_count - has_interval(chord, mod12(bass_pc(chord) - chord.root_pc)));
    };
    std::size_t rich = 0, most = 1;
    const auto& chords = form.sections.front().steps;
    for (const auto& step : chords) {
        rich += above_bass(step.chord) >= 3;
        most = std::max(most, above_bass(step.chord));
    }
    const std::size_t voices = 2 * rich > chords.size() ? 3 : std::min<std::size_t>(most, 2);
    const auto sections = lead_sections(form, [&](const Chord& chord) {
        const std::size_t own = above_bass(chord);
        const std::size_t used = std::clamp<std::size_t>(own, 1, voices);
        auto found = spread(chord, used, {55, 72, 63}, 2, 14, own > 0 ? bass_pc(chord) : -1, [&](const Notes& notes) {
            double cost = missing_cost(chord, notes, guide_weight, true);
            for (std::size_t i = 1; i < notes.size(); ++i) {
                if (notes[i] - notes[i - 1] == 2) cost += 1.5; // Segundas: solo si aportan
            }
            return cost;
        });
        return pad_with_unisons(std::move(found), voices);
    });
    bool ok = !sections.empty();
    for (std::size_t s = 0; s < sections.size(); ++s) {
        const Score& score = form.sections[s];
        const Lines& lines = sections[s];
        LayerConfig part = empty_part(score, 1, static_cast<int>(voices));
        // Un unísono no suena dos veces.
        const auto silent = [&](std::size_t step, std::size_t voice) {
            return voice > 0 && lines[step][voice] == lines[step][voice - 1];
        };
        // La misma energía con dos voces que con tres. En la B puede que nunca suenen las tres.
        bool three = false;
        for (std::size_t step = 0; voices == 3 && step < lines.size(); ++step) three |= !silent(step, 1) && !silent(step, 2);
        const float level = three ? 0.38f : 0.48f;
        // ¿Sigue la voz en la misma nota al acabar este tramo? Al final de la sección tiene que
        // valer para todo lo que pueda venir detrás.
        const auto stays = [&](const Piece& last, std::size_t voice) {
            const int midi = lines[last.step][voice];
            if (!last.chord_ends) return true;
            if (last.step + 1 < lines.size()) return lines[last.step + 1][voice] == midi;
            for (std::size_t next = 0; next < sections.size(); ++next) {
                if (form.follows[s][next] && sections[next].front()[voice] != midi) return false;
            }
            return true;
        };
        for (std::size_t voice = 0; voice < voices; ++voice) {
            for (std::size_t i = 0; i < score.pieces.size();) {
                const Piece& first = score.pieces[i];
                if (silent(first.step, voice)) {
                    ++i;
                    continue;
                }
                const int midi = lines[first.step][voice];
                double end = first.beat + first.length;
                const Piece* last = &first;
                for (++i; i < score.pieces.size() && std::fmod(end, kBeatsPerBar) != 0.0 &&
                          lines[score.pieces[i].step][voice] == midi && !silent(score.pieces[i].step, voice); ++i) {
                    last = &score.pieces[i];
                    end = last->beat + last->length;
                }
                const double gap = stays(*last, voice) ? kLegato : score.release;
                const double late = 0.015 * static_cast<double>(voice); // No entran como un bloque
                ok &= add(part, first.beat + late, end - gap - first.beat - late, midi, score.chord(first),
                          level - 0.02f * static_cast<float>(voice));
            }
        }
        store(scene, 1, s, part);
    }
    return ok;
}

// Arpa: el acorde completo en corcheas. En un acorde corto caben cuatro notas: las que
// más lo definen.
bool write_arpeggio(const Form& form, Scene& scene) {
    const auto ladder = [](const Chord& chord, int lowest) {
        Notes notes;
        for (int midi = lowest; midi < lowest + 12; ++midi) {
            if (in_chord(chord, midi)) notes.push_back(midi);
        }
        return notes;
    };
    const auto edges = lead_sections(form, [&](const Chord& chord) {
        std::vector<Voicing> options;
        for (int midi = 55; midi <= 66; ++midi) {
            if (!in_chord(chord, midi)) continue;
            options.push_back({{midi, ladder(chord, midi).back()}, 0.3 * std::abs(midi - 59)});
        }
        return options;
    });
    constexpr int kLong[8][8] = {{}, {0, 1, 0, 1, 2, 1, 0, 1}, {0, 1, 2, 1, 3, 2, 1, 2}, {0, 2, 1, 2, 3, 2, 1, 2},
                                 {0, 2, 1, 3, 4, 3, 1, 2}, {0, 2, 1, 3, 4, 3, 2, 1}, {0, 2, 1, 4, 3, 5, 4, 2},
                                 {0, 2, 1, 3, 5, 4, 6, 3}};
    constexpr int kShort[5][4] = {{}, {0, 1, 0, 1}, {0, 1, 2, 1}, {0, 1, 2, 3}, {0, 2, 1, 3}};
    bool ok = !edges.empty();
    for (std::size_t s = 0; s < edges.size(); ++s) {
        const Score& score = form.sections[s];
        LayerConfig part = empty_part(score, 2, 1);
        for (const Piece& piece : score.pieces) {
            const Chord& chord = score.chord(piece);
            Notes notes = ladder(chord, edges[s][piece.step].front());
            const auto count = static_cast<std::size_t>(std::lround(piece.length / kGrid));
            const std::size_t room = std::min<std::size_t>(count, count > 4 ? 7 : 4);
            while (notes.size() > room) { // Quita la que menos se echa de menos
                notes.erase(std::min_element(notes.begin(), notes.end(), [&](int a, int b) {
                    return guide_weight(chord, mod12(a - chord.root_pc)) < guide_weight(chord, mod12(b - chord.root_pc));
                }));
            }
            const std::size_t size = notes.size();
            for (std::size_t i = 0; i < count; ++i) {
                const auto degree = static_cast<std::size_t>(count > 4 ? kLong[size][i] : kShort[size][i]);
                const int midi = notes[degree % size] + 12 * static_cast<int>(degree / size);
                ok &= add(part, piece.beat + kGrid * static_cast<double>(i), 0.44, midi, chord, i % 4 == 0 ? 0.62f : 0.48f);
            }
        }
        store(scene, 2, s, part);
    }
    return ok;
}

// Celesta: tres notas de color, pulsadas en 3+3+2.
bool write_sparkle(const Form& form, Scene& scene) {
    static constexpr std::size_t voices = 3;
    const auto lines = lead_sections(form, [](const Chord& chord) {
        // Do-Mi-Si, por ejemplo, no cabe aquí a tres sin que dos se rocen: entonces, con una nota menos.
        std::vector<Voicing> found;
        for (std::size_t used = std::min(voices, static_cast<std::size_t>(chord.tone_count)); found.empty() && used > 0; --used) {
            found = spread(chord, used, {76, 91, 82}, 2, 12, -1, [&](const Notes& notes) { return missing_cost(chord, notes, colour_weight, false); });
        }
        return pad_with_unisons(std::move(found), voices);
    });
    constexpr double kStarts[] = {0.0, 0.75, 1.5, 2.0, 2.75, 3.5};
    constexpr std::size_t kOrder[] = {0, 2, 1, 0, 2, 1};
    bool ok = !lines.empty();
    for (std::size_t s = 0; s < lines.size(); ++s) {
        const Score& score = form.sections[s];
        LayerConfig part = empty_part(score, 4, 1);
        for (const Piece& piece : score.pieces) {
            for (int i = 0; i < 6; ++i) {
                if (kStarts[i] >= piece.length) break;
                const double beats = std::min(0.38, piece.length - kStarts[i]);
                ok &= add(part, piece.beat + kStarts[i], beats, lines[s][piece.step][kOrder[i]], score.chord(piece),
                          i % 3 == 0 ? 0.64f : 0.48f);
            }
        }
        store(scene, 4, s, part);
    }
    return ok;
}

// Clarinete: un canto que respira al empezar cada compás. El ritmo y el contorno están
// escritos; las notas las elige cada progresión. `first_bar` dice por qué compás del contorno
// empieza; `before` y `after`, la nota de la que viene y a la que va (-1 = ninguna).
bool write_song(const Score& score, int first_bar, int before, int after, LayerConfig& part) {
    struct Beat {
        double start, length;
    };
    constexpr Beat kRhythm[4][3] = {{{0.5, 1.5}, {2.0, 0.5}, {2.5, 1.5}},
                                    {{0.5, 1.5}, {2.0, 1.0}, {3.0, 1.0}},
                                    {{0.5, 1.0}, {1.5, 0.5}, {2.0, 2.0}},
                                    {{0.5, 1.5}, {2.0, 1.0}, {3.0, 1.0}}};
    constexpr double kContour[8] = {73, 75, 79, 74, 75, 77, 81, 73}; // Dos frases, la segunda más alta

    struct Sung {
        double start, length;
        std::size_t step;
        double target;
        bool tied; // Sigue a la anterior al cambiar el acorde
    };
    std::vector<Sung> notes;
    const auto step_at = [&](double beat) {
        for (const Piece& piece : score.pieces) {
            if (beat < piece.beat + piece.length) return &piece;
        }
        return &score.pieces.back();
    };
    for (int bar = 0; bar * kBeatsPerBar < score.length; ++bar) {
        const int at_bar = first_bar + bar;
        for (const Beat& beat : kRhythm[at_bar % 4]) {
            const double start = bar * kBeatsPerBar + beat.start, end = start + beat.length;
            for (double at = start; at < end;) {
                const Piece* piece = step_at(at);
                const double until = std::min(end, piece->beat + piece->length);
                const double next_bar = kContour[(at_bar + 1) % 8], here = kContour[at_bar % 8];
                const double target = here + (next_bar - here) * std::fmod(at, kBeatsPerBar) / kBeatsPerBar;
                notes.push_back({at, until - at, piece->step, target, at != start});
                at = until;
            }
        }
    }

    struct Choice {
        int midi;
        bool passing;
        double cost;
        std::size_t back;
    };
    std::vector<std::vector<Choice>> path;
    for (const Sung& note : notes) {
        const Chord& chord = score.steps[note.step].chord;
        const bool strong = note.length >= 1.0 || note.tied;
        std::vector<Choice> choices;
        for (int midi = 67; midi <= 84; ++midi) {
            const int interval = mod12(midi - chord.root_pc);
            const bool belongs = has_interval(chord, interval);
            const bool in_scale = std::find(chord.scale.begin(), chord.scale.end(), interval) != chord.scale.end();
            if (strong ? !belongs : !in_scale) continue;
            Choice choice{midi, !belongs, 0.0, 0};
            const double own = 0.35 * std::abs(midi - note.target) + (mod12(midi) == bass_pc(chord) ? 0.8 : 0.0) +
                               (interval == 7 ? 0.3 : 0.0);
            double lowest = !path.empty() ? std::numeric_limits<double>::infinity() : before < 0 ? 0.0 : leap_cost(std::abs(midi - before));
            for (std::size_t i = 0; !path.empty() && i < path.back().size(); ++i) {
                const Choice& from = path.back()[i];
                const int leap = std::abs(midi - from.midi);
                double move = leap_cost(leap);
                if (note.tied && leap == 0) move = 0.0;
                if ((from.passing || choice.passing) && (leap == 0 || leap > 2)) move += 6.0; // De paso: por grados
                if (from.cost + move < lowest) {
                    lowest = from.cost + move;
                    choice.back = i;
                }
            }
            choice.cost = lowest + own;
            choices.push_back(choice);
        }
        if (choices.empty()) return false;
        path.push_back(std::move(choices));
    }
    if (after >= 0) {
        for (Choice& last : path.back()) last.cost += leap_cost(std::abs(after - last.midi));
    }
    std::vector<int> melody(notes.size());
    std::size_t at = static_cast<std::size_t>(
        std::min_element(path.back().begin(), path.back().end(), [](const Choice& a, const Choice& b) { return a.cost < b.cost; }) -
        path.back().begin());
    for (std::size_t i = notes.size(); i-- > 0;) {
        melody[i] = path[i][at].midi;
        at = path[i][at].back;
    }

    part = empty_part(score, 3, 1);
    bool ok = true;
    for (std::size_t i = 0; i < notes.size();) {
        const Sung& first = notes[i];
        const int midi = melody[i];
        double end = first.start + first.length;
        for (++i; i < notes.size() && notes[i].tied && melody[i] == midi; ++i) end = notes[i].start + notes[i].length;
        // Al acabar el compás respira, así que ahí siempre suelta antes del cambio.
        const double gap = step_at(end)->beat == end || end == score.length ? score.release : kLegato;
        const float velocity = (first.length >= 1.0 ? 0.66f : 0.56f) + 0.012f * static_cast<float>(std::clamp(midi - 74, -4, 7));
        ok &= add(part, first.start, end - gap - first.start, midi, score.steps[first.step].chord, velocity);
    }
    return ok;
}

// La B sigue el contorno donde lo dejó la A, y responde a su última nota.
bool write_songs(const Form& form, Scene& scene) {
    const Score& a = form.sections.front();
    LayerConfig part;
    if (!write_song(a, 0, -1, -1, part)) return false;
    store(scene, 3, 0, part);
    if (form.sections.size() < 2) return true;
    const auto sung = [&](const PatternEvent& event) {
        const auto piece = std::find_if(a.pieces.begin(), a.pieces.end(), [&](const Piece& p) { return event.start_beat < p.beat + p.length; });
        return resolve_note(event.note, a.chord(*piece), part.register_base);
    };
    const int first = sung(part.pattern[0]), last = sung(part.pattern[part.pattern.size() - 1]);
    if (!write_song(form.sections[1], static_cast<int>(a.length / kBeatsPerBar), last, first, part)) return false;
    store(scene, 3, 1, part);
    return true;
}

} // namespace

std::optional<Chord> make_chord(int root_pc, int bass, std::span<const int> tones, std::span<const int> key) {
    const auto valid = [](int pc) { return pc >= 0 && pc < 12; };
    if (!valid(root_pc) || !valid(bass) || tones.empty() || !std::all_of(tones.begin(), tones.end(), valid) ||
        !std::all_of(key.begin(), key.end(), valid)) {
        return std::nullopt;
    }
    std::array<bool, 12> sounding{}, needed{}, in_key{};
    for (const int pc : tones) sounding[static_cast<std::size_t>(mod12(pc - root_pc))] = true;
    for (const int pc : key) in_key[static_cast<std::size_t>(mod12(pc - root_pc))] = true;
    needed = sounding;
    needed[0] = true; // La escala empieza en la fundamental aunque el acorde no la lleve
    needed[static_cast<std::size_t>(mod12(bass - root_pc))] = true;
    if (std::count(needed.begin(), needed.end(), true) > 7) return std::nullopt;

    constexpr std::array<std::array<int, 7>, 20> kScales{{
        {0, 2, 4, 5, 7, 9, 11}, {0, 2, 3, 5, 7, 9, 10}, {0, 1, 3, 5, 7, 8, 10}, {0, 2, 4, 6, 7, 9, 11}, // Jónico a lidio
        {0, 2, 4, 5, 7, 9, 10}, {0, 2, 3, 5, 7, 8, 10}, {0, 1, 3, 5, 6, 8, 10},                         // Mixolidio a locrio
        {0, 1, 4, 5, 7, 8, 10}, {0, 2, 3, 5, 7, 8, 11}, {0, 2, 3, 5, 7, 9, 11}, // Frigio dominante, menor armónica y melódica
        {0, 2, 4, 6, 7, 9, 10}, {0, 2, 4, 5, 7, 8, 10}, {0, 2, 3, 5, 6, 8, 10}, // Lidio b7, mixolidio b6, locrio 2
        {0, 1, 3, 4, 6, 8, 10}, {0, 2, 4, 5, 7, 8, 11}, {0, 2, 4, 6, 8, 9, 11}, // Alterada, mayor armónica, lidia aumentada
        {0, 2, 4, 5, 8, 9, 11}, {0, 2, 3, 6, 7, 9, 10}, {0, 1, 3, 5, 6, 9, 10}, // Jónico #5, dórico #4, locrio 6
        {0, 1, 3, 4, 6, 8, 9},                                                  // Alterada bb7
    }};
    Chord chord;
    chord.root_pc = root_pc;
    int best = -1;
    for (const auto& scale : kScales) {
        int covered = 0, shared = 0;
        for (const int interval : scale) {
            covered += needed[static_cast<std::size_t>(interval)];
            shared += in_key[static_cast<std::size_t>(interval)];
        }
        if (covered == std::count(needed.begin(), needed.end(), true) && shared > best) {
            best = shared;
            chord.scale = scale;
        }
    }
    if (best < 0) { // Ninguna escala conocida: rellena los huecos más anchos, mejor con la tonalidad
        while (std::count(needed.begin(), needed.end(), true) < 7) {
            int chosen = 0;
            double widest = -1.0;
            for (int candidate = 0; candidate < 12; ++candidate) {
                if (needed[static_cast<std::size_t>(candidate)]) continue;
                int gap = 12;
                for (int other = 0; other < 12; ++other) {
                    if (!needed[static_cast<std::size_t>(other)]) continue;
                    const int distance = mod12(candidate - other);
                    gap = std::min({gap, distance, 12 - distance});
                }
                const double score = gap + (in_key[static_cast<std::size_t>(candidate)] ? 0.5 : 0.0);
                if (score > widest) {
                    widest = score;
                    chosen = candidate;
                }
            }
            needed[static_cast<std::size_t>(chosen)] = true;
        }
        std::size_t step = 0;
        for (int interval = 0; interval < 12; ++interval) {
            if (needed[static_cast<std::size_t>(interval)]) chord.scale[step++] = interval;
        }
    }
    chord.tone_count = 0;
    for (int step = 0; step < 7; ++step) {
        const int interval = chord.scale[static_cast<std::size_t>(step)];
        if (sounding[static_cast<std::size_t>(interval)]) chord.tones[static_cast<std::size_t>(chord.tone_count++)] = step;
        if (interval == mod12(bass - root_pc)) chord.bass = step;
    }
    return chord;
}

namespace {

// Corta una progresión en compases. Devuelve el motivo si no puede ser una sección.
const char* read_section(const std::vector<ProgressionStep>& steps, const SceneSpec& spec, Score& score) {
    if (steps.empty()) return "sin acordes";
    if (steps.size() > HarmonyEngine::kMaxSteps) return "mas de 48 acordes";
    score.steps = steps;
    score.mode = spec.mode;
    score.release = kReleaseSeconds * spec.bpm / 60.0;
    for (std::size_t i = 0; i < steps.size(); ++i) {
        const double beats = steps[i].beats;
        if (!(beats >= kGrid && beats <= kMaxBeats) || std::fmod(beats, kGrid) != 0.0) {
            return "la duracion de los acordes debe ser multiplo de medio beat";
        }
        double left = beats;
        while (left > 0.0) { // Se corta en cada compás
            const double length = std::min(left, kBeatsPerBar - std::fmod(score.length, kBeatsPerBar));
            left -= length;
            score.pieces.push_back({score.length, length, i, left == 0.0});
            score.length += length;
        }
    }
    if (std::fmod(score.length, kBeatsPerBar) != 0.0) return "la progresion no llena compases enteros";
    if (score.length > kMaxBeats) return "mas de 16 compases";
    return nullptr;
}

} // namespace

std::optional<Scene> arrange_scene(const SceneSpec& spec, std::string& error) {
    const auto fail = [&](const std::string& reason) {
        error = reason;
        return std::nullopt;
    };
    if (!(spec.bpm >= 20.0 && spec.bpm <= 300.0)) return fail("tempo fuera de 20-300");

    std::vector<int> order = spec.order;
    if (order.empty()) order = spec.steps_b.empty() ? std::vector<int>{0} : std::vector<int>{0, 0, 1, 1};
    if (order.size() > HarmonyEngine::kMaxOrder) return fail("mas de 8 secciones en el orden");
    if (!std::all_of(order.begin(), order.end(), [](int s) { return s == 0 || s == 1; })) return fail("solo hay secciones A y B");
    // Repetir la A sin la B no es otra forma: es el bucle de siempre.
    const bool has_b = std::find(order.begin(), order.end(), 1) != order.end();

    Form form;
    form.sections.resize(has_b ? 2 : 1);
    if (const char* const reason = read_section(spec.steps, spec, form.sections[0])) return fail(reason);
    Scene scene;
    scene.bpm = spec.bpm;
    if (has_b) {
        if (const char* const reason = read_section(spec.steps_b, spec, form.sections[1])) return fail(std::string("seccion B: ") + reason);
        form.follows[0][0] = false;
        for (std::size_t i = 0; i < order.size(); ++i) form.follows[order[i]][order[(i + 1) % order.size()]] = true;
    }
    if (!(has_b ? scene.harmony.set_sections(spec.steps, spec.steps_b, order, spec.mode) : scene.harmony.set_progression(spec.steps, spec.mode))) {
        return fail("acorde no valido");
    }
    if (!write_bass(form, scene) || !write_pad(form, scene) || !write_arpeggio(form, scene) || !write_songs(form, scene) || !write_sparkle(form, scene)) {
        return fail("los acordes no caben en el registro o en los eventos de un patron");
    }
    if (const std::string reason = write_notes(spec, scene); !reason.empty()) return fail(reason);
    if (const std::string reason = write_cues(spec, scene); !reason.empty()) return fail(reason);
    return scene;
}

} // namespace chroma
