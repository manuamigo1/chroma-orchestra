#include "chroma/own_scenes.h"

#include "chroma/role_layers.h"

namespace chroma {
namespace {

enum Pitch { C, Db, D, Eb, E, F, Gb, G, Ab, A, Bb, B };

struct ChordText {
    int root, bass;
    double beats;
    std::vector<int> tones;
};

SceneSpec spell(int id, Mode mode, double bpm, const std::vector<int>& key,
                const std::vector<ChordText>& chords) {
    SceneSpec spec{kOwnSceneNames[id], mode, bpm, {}};
    for (const ChordText& chord : chords) {
        if (const auto built = make_chord(chord.root, chord.bass, chord.tones, key)) {
            spec.steps.push_back({*built, chord.beats});
        }
    }
    return spec;
}

} // namespace

std::optional<SceneSpec> own_scene_spec(int id) {
    switch (id) {
        case 0: {
            const auto& steps = HarmonyEngine::kAMinorProgression;
            return SceneSpec{kOwnSceneNames[0], Mode::AMinor, 120.0, {steps.begin(), steps.end()}};
        }
        case 1:
            return spell(id, Mode::CMajor, 96.0, {D, E, Gb, G, A, B, Db},
                         {{D, D, 4, {D, E, Gb, A}},      // Dadd9
                          {A, Db, 4, {A, Db, E}},        // A/C#
                          {B, B, 4, {B, D, Gb, A}},      // Bm7
                          {G, G, 4, {G, A, B, D}},       // Gadd9
                          {D, Gb, 4, {D, Gb, A}},        // D/F#
                          {E, E, 4, {E, G, B, D, Gb}},   // Em9
                          {G, G, 4, {G, B, D, Gb}},      // Gmaj7
                          {A, A, 2, {A, D, E}},          // Asus4
                          {A, A, 2, {A, Db, E}}});       // A
        case 2:
            return spell(id, Mode::AMinor, 60.0, {F, G, Ab, Bb, C, D, Eb},
                         {{F, F, 4, {F, Ab, C, Eb, G}},     // Fm9
                          {Bb, F, 4, {Bb, Eb, F, Ab, C}},   // Bb9sus4/F
                          {Eb, Eb, 4, {Eb, G, Bb, D, F}},   // Ebmaj9
                          {Db, Db, 4, {Db, F, Ab, C, Eb}}}); // Dbmaj9
        case 3:
            return spell(id, Mode::AMinor, 108.0, {E, Gb, G, A, B, C, D},
                         {{E, E, 2, {E, G, B, D, Gb}},  // Em9
                          {E, D, 2, {E, G, B, D}},      // Em7/D
                          {C, C, 2, {C, E, G, B}},      // Cmaj7
                          {G, B, 2, {G, B, D}},         // G/B
                          {A, A, 2, {A, C, E, G, B}},   // Am9
                          {E, G, 2, {E, G, B}},         // Em/G
                          {Gb, Gb, 2, {Gb, A, C, E}},   // F#m7b5
                          {B, B, 2, {B, Eb, Gb, A}}});  // B7
        case 4:
            return spell(id, Mode::CMajor, 80.0, {Ab, Bb, C, D, Eb, F, G},
                         {{Ab, Ab, 4, {Ab, C, Eb, G, Bb}},     // Abmaj9
                          {Bb, Ab, 4, {Bb, C, D, F, Ab}},      // Bb9/Ab
                          {E, Ab, 4, {E, Ab, B, Eb, Gb}},      // Emaj9/G#
                          {Gb, Gb, 4, {Gb, Bb, Db, Eb, Ab}}}); // Gb6(9)
        default: return std::nullopt;
    }
}

std::optional<Scene> own_scene(int id) {
    if (id == 0) {
        Scene scene; // La armonía por defecto ya es la suya
        for (int role = 0; role < kRoleCount; ++role) scene.parts[static_cast<std::size_t>(role)] = role_layer(role);
        return scene;
    }
    const auto spec = own_scene_spec(id);
    std::string error;
    return spec ? arrange_scene(*spec, error) : std::nullopt;
}

} // namespace chroma
