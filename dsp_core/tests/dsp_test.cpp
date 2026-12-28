// Verificación offline de dsp_core. Uso: dsp_test [salida.wav] [grupo]
// Grupos: basico, render, transiciones, voces, capas, instrumentos, volumen, conjunto,
// lienzo, escenas, escena1 a escena4, densa, cambio, respira, tacto, minuto0, minuto3,
// gesto, compas, borrar, contraste, mezcla7, actividad, pedal, color, acorde, motivo, mascara, huecos,
// herramientas, slice11, agua, eco, brisa, matices, slice12, espejo, reflejo, slice12b, secciones, costuras, suite, slice13, sala, mono, ataque, arco,
// niveles, exportar, partitura, pieza, frotar, arcos, slice19a, viola, slice21a y slice19c. Sin grupo se ejecutan todos. Para escuchar una escena importada, tal como está escrita o un minuto
// con respiración: dsp_test salida.wav escena|minuto archivo.chroma-scene
//
// Los detectores (afinación, clicks, asignaciones) se prueban también con una
// señal defectuosa a propósito: un detector que nunca falla no demuestra nada.

#include <algorithm>
#include <atomic>
#include <bit>
#include <chrono>
#include <cmath>
#include <complex>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <functional>
#include <iterator>
#include <limits>
#include <map>
#include <memory>
#include <new>
#include <numbers>
#include <numeric>
#include <set>
#include <span>
#include <string>
#include <vector>

#if defined(_MSC_VER) && defined(_DEBUG)
#include <crtdbg.h>
#endif

#include "chroma/breath.h"
#include "chroma/demo_layers.h"
#include "chroma/bow_take.h"
#include "chroma/engine.h"
#include "chroma/mirror_voice.h"
#include "chroma/offline_render.h"
#include "chroma/score_recorder.h"
#include "chroma/own_scenes.h"
#include "chroma/role_layers.h"
#include "chroma/room.h"
#include "chroma/send_fx.h"
#include "chroma/stroke_patterns.h"
#include "chroma/wav_file.h"
#include "instrument_profiles.h"
#include "viola_body_ir.h"

// --- Contador de asignaciones ----------------------------------------------
// En Release cuenta new/delete. En Debug con MSVC, un hook del CRT cuenta
// además malloc, realloc y free directos.

namespace {
std::atomic<bool> g_count_memory{false};
std::atomic<int> g_memory_ops{0};

void note_memory_op() noexcept {
    if (g_count_memory.load(std::memory_order_relaxed)) ++g_memory_ops;
}

#if defined(_MSC_VER) && defined(_DEBUG)
int __cdecl crt_hook(int, void*, size_t, int block_type, long, const unsigned char*, int) {
    if (block_type != _CRT_BLOCK) note_memory_op();
    return 1;
}
#endif
} // namespace

void* operator new(std::size_t size) {
    note_memory_op();
    if (void* p = std::malloc(size ? size : 1)) return p;
    throw std::bad_alloc();
}
void operator delete(void* p) noexcept {
    note_memory_op();
    std::free(p);
}
void operator delete(void* p, std::size_t) noexcept {
    note_memory_op();
    std::free(p);
}

namespace {

using namespace chroma;

constexpr double kSampleRate = 48000.0;
constexpr std::uint32_t kGrid = 512; // La automatización solo cambia en esta rejilla
constexpr std::uint32_t kRenderFrames = 8 * 48000;
constexpr std::uint32_t kStopFrame = 722 * kGrid; // ~7.7 s: deja sonar la cola

int g_failures = 0;

void check(bool ok, const char* name, const std::string& detail = {}) {
    std::printf("[%s] %s%s%s\n", ok ? " OK " : "FALLO", name, detail.empty() ? "" : " -- ",
                detail.c_str());
    if (!ok) ++g_failures;
}

template <typename... Args>
std::string text(const char* format, Args... args) {
    char buffer[256];
    std::snprintf(buffer, sizeof buffer, format, args...);
    return buffer;
}

// --- Render ------------------------------------------------------------------

using Automation = std::function<void(Engine&, std::uint32_t frame)>;

std::vector<float> render(Engine& engine, std::uint32_t frames,
                          const std::vector<std::uint32_t>& blocks,
                          const Automation& automation = {}) {
    std::vector<float> out(2 * static_cast<std::size_t>(frames));
    std::size_t block_index = 0;
    for (std::uint32_t frame = 0; frame < frames;) {
        if (automation && frame % kGrid == 0) automation(engine, frame);
        const std::uint32_t to_grid = kGrid - frame % kGrid;
        const std::uint32_t block = blocks[block_index++ % blocks.size()];
        const std::uint32_t n = std::min({block, to_grid, frames - frame});
        g_count_memory = true;
        engine.process(out.data() + 2 * static_cast<std::size_t>(frame), n);
        g_count_memory = false;
        frame += n;
    }
    return out;
}

// Curva de arco: cada nota de la melodía crece y se relaja (0.68 -> 0.92 -> 0.68).
float bow_curve(double beat) {
    constexpr double kNotes[] = {0.0, 1.5, 2.0, 3.0, 3.5, 4.0};
    const double in_bar = std::fmod(beat, 4.0);
    int note = 0;
    while (in_bar >= kNotes[note + 1]) ++note;
    const double progress = (in_bar - kNotes[note]) / (kNotes[note + 1] - kNotes[note]);
    return static_cast<float>(0.68 + 0.24 * std::sin(std::numbers::pi * std::pow(progress, 0.8)));
}

std::unique_ptr<Engine> make_viola_engine(double sample_rate = kSampleRate) {
    auto engine = std::make_unique<Engine>();
    engine->set_variation(false);
    engine->prepare(sample_rate, 120.0);
    engine->set_layer(0, viola_demo_layer());
    engine->set_playing(true);
    return engine;
}

// Filtro abierto y poca reverb hasta el segundo 3; después el filtro hace
// 1 -> 0.15 -> 1 mientras la reverb sube, hasta el segundo 8.
void sweep(Engine& engine, std::uint32_t frame) {
    const float t = static_cast<float>(frame) / static_cast<float>(kSampleRate);
    const float progress = std::max(0.0f, (t - 3.0f) / 5.0f);
    const float closing = 1.0f - std::abs(2.0f * progress - 1.0f);
    engine.modulation(0).filter_cutoff = 1.0f - 0.85f * closing;
    engine.modulation(0).reverb_send = 0.12f + 0.48f * progress;
    engine.modulation(0).expression = bow_curve(2.0 * t);
    if (frame == kStopFrame) engine.set_playing(false);
}

std::vector<float> channel(const std::vector<float>& stereo, std::size_t index) {
    std::vector<float> out(stereo.size() / 2);
    for (std::size_t i = 0; i < out.size(); ++i) out[i] = stereo[2 * i + index];
    return out;
}

float peak(const std::vector<float>& x) {
    float p = 0.0f;
    for (float v : x) p = std::max(p, std::abs(v));
    return p;
}

bool all_finite(const std::vector<float>& x) {
    return std::all_of(x.begin(), x.end(), [](float v) { return std::isfinite(v); });
}

// --- Detector de afinación ----------------------------------------------------

std::complex<double> project(const float* x, std::size_t n, double hz, double sr, double t0) {
    std::complex<double> sum{};
    for (std::size_t i = 0; i < n; ++i) {
        const double w =
            0.5 - 0.5 * std::cos(2.0 * std::numbers::pi * static_cast<double>(i) / static_cast<double>(n));
        const double angle = -2.0 * std::numbers::pi * hz * (t0 + static_cast<double>(i) / sr);
        sum += static_cast<double>(x[i]) * w * std::polar(1.0, angle);
    }
    return sum;
}

// Autocorrelación para localizar el periodo (sin suponer la nota esperada) y
// avance de fase de la fundamental para afinar la medida.
double measure_hz(const std::vector<float>& x, double sr, double hop_s = 0.05) {
    const std::size_t window = static_cast<std::size_t>(0.2 * sr);
    const std::size_t min_lag = static_cast<std::size_t>(sr / 2000.0);
    const std::size_t max_lag = static_cast<std::size_t>(sr / 60.0);
    std::vector<double> r(max_lag + 2);
    for (std::size_t lag = min_lag - 1; lag <= max_lag + 1; ++lag) {
        double xy = 0.0, yy = 0.0;
        for (std::size_t i = 0; i < window; ++i) {
            xy += static_cast<double>(x[i]) * x[i + lag];
            yy += static_cast<double>(x[i + lag]) * x[i + lag];
        }
        r[lag] = xy / std::sqrt(yy + 1e-20);
    }
    const double best = *std::max_element(r.begin() + min_lag, r.end());
    std::size_t lag = min_lag;
    while (lag < max_lag && !(r[lag] > 0.93 * best && r[lag] >= r[lag - 1] && r[lag] >= r[lag + 1])) {
        ++lag;
    }
    const double curve = r[lag - 1] - 2.0 * r[lag] + r[lag + 1];
    const double offset = curve != 0.0 ? 0.5 * (r[lag - 1] - r[lag + 1]) / curve : 0.0;
    const double coarse = sr / (static_cast<double>(lag) + offset);

    const std::size_t hop = static_cast<std::size_t>(hop_s * sr);
    const auto a = project(x.data(), window, coarse, sr, 0.0);
    const auto b = project(x.data() + hop, window, coarse, sr, static_cast<double>(hop) / sr);
    return coarse + std::arg(b * std::conj(a)) / (2.0 * std::numbers::pi * static_cast<double>(hop) / sr);
}

double cents(double hz, double reference) { return 1200.0 * std::log2(hz / reference); }
double midi_hz(double midi) { return 440.0 * std::exp2((midi - 69.0) / 12.0); }

// --- Detector de clicks ---------------------------------------------------------
// Pico de la tercera diferencia (resalta discontinuidades) en ventanas de 10 ms,
// comparado con la mediana de las 10 ventanas anteriores, de las 10 siguientes y
// de las 5 centradas en ella. Un click ocupa una o dos ventanas, así que no altera
// esta última; un cambio musical de brillo dura más y sí la eleva.

struct ClickReport {
    double ratio = 0.0;
    double seconds = 0.0;
};

ClickReport worst_click(const std::vector<float>& x, double sr) {
    const std::size_t window = static_cast<std::size_t>(0.010 * sr);
    std::vector<double> peaks;
    for (std::size_t start = 3; start + window <= x.size(); start += window) {
        double p = 0.0;
        for (std::size_t i = start; i < start + window; ++i) {
            const double d = static_cast<double>(x[i]) - 3.0 * x[i - 1] + 3.0 * x[i - 2] - x[i - 3];
            p = std::max(p, std::abs(d));
        }
        peaks.push_back(p);
    }
    const auto median = [&](std::size_t from, std::size_t to) {
        std::vector<double> v(peaks.begin() + static_cast<std::ptrdiff_t>(from),
                              peaks.begin() + static_cast<std::ptrdiff_t>(to));
        if (v.empty()) return 0.0;
        std::nth_element(v.begin(), v.begin() + static_cast<std::ptrdiff_t>(v.size() / 2), v.end());
        return v[v.size() / 2];
    };
    ClickReport worst;
    for (std::size_t i = 0; i < peaks.size(); ++i) {
        const double before = median(i > 10 ? i - 10 : 0, i);
        const double after = median(i + 1, std::min(i + 11, peaks.size()));
        const double around = median(i > 2 ? i - 2 : 0, std::min(i + 3, peaks.size()));
        const double ratio = peaks[i] / std::max({before, after, around, 1.0e-3});
        if (ratio > worst.ratio) worst = {ratio, static_cast<double>(i * window) / sr};
    }
    return worst;
}

constexpr double kClickThreshold = 3.0;

void check_no_clicks(const std::vector<float>& stereo, const char* name) {
    const ClickReport left = worst_click(channel(stereo, 0), kSampleRate);
    const ClickReport right = worst_click(channel(stereo, 1), kSampleRate);
    const ClickReport worst = left.ratio > right.ratio ? left : right;
    check(worst.ratio < kClickThreshold, name,
          text("peor ratio %.2f en %.2f s (umbral %.1f)", worst.ratio, worst.seconds, kClickThreshold));
}

// --- Tests ------------------------------------------------------------------------

void test_harmony() {
    const HarmonyEngine harmony;
    const int expected_root[] = {9, 5, 2, 4, 9};
    bool roots = true;
    for (int bar = 0; bar < 5; ++bar) {
        roots &= harmony.chord_at(bar * 4.0).root_pc == expected_root[bar];
        roots &= harmony.chord_at(bar * 4.0 + 3.99).root_pc == expected_root[bar];
    }
    check(roots, "Armonia: Am-F-Dm-E en bucle, con cambio exacto en el compas");

    const auto note = [&](double beat, NoteRef ref, int degree, int octave = 0, int alteration = 0) {
        return resolve_note({ref, degree, octave, alteration}, harmony.chord_at(beat), 48);
    };
    using enum NoteRef;
    const bool notes = note(0, ChordTone, 0) == 57 && note(0, ChordTone, 1) == 60 && // La, Do
                       note(4, ChordTone, 1) == 57 &&                                // La (3a de Fa)
                       note(12, ChordTone, 1) == 56 && note(12, ScaleStep, 2) == 56 && // Sol#
                       note(0, ChordTone, 3) == 69 && note(0, ChordTone, -1) == 52 &&  // Octavas
                       note(0, ScaleStep, -1) == 55 && note(0, ChordTone, 2, 1, -1) == 75;
    check(notes, "Armonia: las notas relativas siguen al acorde (Sol# sobre Mi mayor)");
}

void test_svf() {
    Svf filter;
    filter.set(1000.0, 0.9, kSampleRate);
    const auto gain = [&](double hz) {
        filter.reset();
        double p = 0.0;
        for (int i = 0; i < 48000; ++i) {
            const double x = std::sin(2.0 * std::numbers::pi * hz * i / kSampleRate);
            const float y = filter.lowpass(static_cast<float>(x));
            if (i > 24000) p = std::max(p, static_cast<double>(std::abs(y)));
        }
        return p;
    };
    const double low = gain(50.0), corner = gain(1000.0), high = gain(8000.0);
    check(std::abs(low - 1.0) < 0.02 && std::abs(corner - 0.9) < 0.02 && high < 0.02,
          "SVF: paso bajo correcto", text("50 Hz %.3f, corte %.3f (Q 0.9), 8 kHz %.4f", low, corner, high));
}

// Un solo intérprete, sin resina, vibrato, agarre ni deriva: aísla cada elemento.
BowedStringPreset plain_viola() {
    BowedStringPreset preset = kViola;
    preset.section = {{{0.0f, 1.0f}, {0.0f, 0.0f}, {0.0f, 0.0f}}};
    preset.drift_cents = 0.0f;
    preset.rosin_level = 0.0f;
    preset.vibrato_cents = 0.0f;
    preset.grab_cents = 0.0f;
    return preset;
}

std::vector<float> render_frames(BowedStringVoice& voice, std::size_t frames, float expression = 0.8f) {
    std::vector<float> out(frames);
    const std::vector<float> bow(frames, expression);
    voice.render_add(out.data(), bow.data(), static_cast<std::uint32_t>(frames));
    return out;
}

// Un segundo de una nota sostenida, desde el inicio del ataque.
std::vector<float> render_note(const BowedStringPreset& preset, int midi, float expression = 0.8f,
                               std::uint32_t seed = 1, double sr = kSampleRate) {
    BowedStringVoice voice;
    voice.prepare(sr);
    voice.start(preset, midi, 0.8f, static_cast<std::uint64_t>(10 * sr), seed);
    return render_frames(voice, static_cast<std::size_t>(sr), expression);
}

// Zona estable de la nota, 150 ms después del ataque.
std::vector<float> render_voice(int midi, double sr) {
    BowedStringPreset preset = plain_viola();
    preset.rosin_level = kViola.rosin_level;
    preset.grab_cents = kViola.grab_cents;
    const auto out = render_note(preset, midi, 0.8f, 1, sr);
    return {out.begin() + static_cast<std::ptrdiff_t>(0.15 * sr), out.end()};
}

void test_tuning() {
    double worst = 0.0;
    for (double sr : {44100.0, 48000.0, 96000.0}) {
        for (int midi = kViola.lowest_midi; midi <= kViola.highest_midi; midi += 4) {
            const double error = cents(measure_hz(render_voice(midi, sr), sr), midi_hz(midi));
            if (std::abs(error) > std::abs(worst)) worst = error;
        }
    }
    check(std::abs(worst) < 1.0, "Afinacion: Do3-Mi6 a 44.1, 48 y 96 kHz",
          text("peor error %+.3f cents (limite 1)", worst));

    // Control: la misma voz medida contra una referencia desafinada 5 cents.
    const double control = cents(measure_hz(render_voice(60, kSampleRate), kSampleRate), midi_hz(60.05));
    check(std::abs(control + 5.0) < 1.0, "  control: el detector mide un desvio de 5 cents",
          text("%+.3f cents", control));

    // Cadena completa armonía -> reloj -> voz, promediando un ciclo de vibrato.
    LayerConfig layer;
    layer.preset = plain_viola();
    layer.preset.vibrato_cents = kViola.vibrato_cents;
    layer.pattern.add({0.0, 4.0, {}, 0.8f});
    auto engine = std::make_unique<Engine>();
    engine->prepare();
    engine->set_layer(0, layer);
    engine->set_playing(true);
    const auto mono = channel(render(*engine, 60000, {256}), 0);
    const double error = cents(measure_hz({mono.begin() + 30000, mono.end()}, kSampleRate,
                                          1.0 / kViola.vibrato_hz),
                               220.0);
    check(std::abs(error) < 5.0, "Afinacion: fundamental de Am en el motor completo = La3, con vibrato",
          text("%+.2f cents", error));
}

double rms(const std::vector<float>& x, double from_s, double to_s) {
    double sum = 0.0;
    const auto from = static_cast<std::size_t>(from_s * kSampleRate);
    const auto to = static_cast<std::size_t>(to_s * kSampleRate);
    for (std::size_t i = from; i < to; ++i) sum += static_cast<double>(x[i]) * x[i];
    return std::sqrt(sum / static_cast<double>(to - from));
}

double db(double ratio) { return 20.0 * std::log10(ratio); }

// Brillo: nivel de la segunda diferencia respecto a la señal. Pesa los armónicos
// altos, que son los que mueve el paso bajo del arco.
double brightness_db(const std::vector<float>& x, double from_s, double to_s) {
    std::vector<float> d(x.size());
    for (std::size_t i = 2; i < x.size(); ++i) d[i] = x[i] - 2.0f * x[i - 1] + x[i - 2];
    return db(rms(d, from_s, to_s) / rms(x, from_s, to_s));
}

void test_bow() {
    const BowedStringPreset dry = plain_viola();

    // Espectro del arco: cada armónico debe ser más débil que el anterior. Una
    // onda de pulso tendría ceros y mesetas.
    const auto harmonic = [](const std::vector<float>& x, int n) {
        return std::abs(project(x.data() + 12000, 24000, n * midi_hz(57), kSampleRate, 0.0));
    };
    const auto excitation = render_note(dry, 57);
    double smallest_drop = 1.0e9, largest_drop = 0.0;
    for (int n = 1; n < 20; ++n) {
        const double drop = db(harmonic(excitation, n) / harmonic(excitation, n + 1));
        smallest_drop = std::min(smallest_drop, drop);
        largest_drop = std::max(largest_drop, drop);
    }
    const auto light = render_note(dry, 57, 0.0f);
    const double slope = db(harmonic(light, 5) / harmonic(light, 10));
    check(smallest_drop > 0.0 && largest_drop < 8.0, "Arco: armonicos siempre decrecientes, sin ceros de pulso",
          text("caida entre vecinos de %.1f a %.1f dB", smallest_drop, largest_drop));
    check(slope > 9.0, "Arco: sin presion, caida mas dulce que la sierra (6 dB/oct)",
          text("%.1f dB del armonico 5 al 10", slope));

    // Sección: tres afinaciones distintas (8 s dan resolución de sobra a 880 Hz).
    BowedStringPreset section = dry;
    section.section = kViola.section;
    const auto render_long = [](const BowedStringPreset& preset, int midi) {
        BowedStringVoice voice;
        voice.prepare(kSampleRate);
        voice.start(preset, midi, 0.8f, 480000 * 2, 1);
        return render_frames(voice, 9 * 48000);
    };
    const auto chord = render_long(section, 81);
    const auto line = [&](double offset_cents) {
        return std::abs(project(chord.data() + 24000, 8 * 48000, midi_hz(81.0 + offset_cents / 100.0), kSampleRate, 0.0));
    };
    const double centre = line(0.0), flat = line(-5.5) / centre, sharp = line(6.2) / centre;
    const double gap = std::max(line(-2.75), line(3.1)) / centre;
    check(std::abs(flat - 0.45) < 0.03 && std::abs(sharp - 0.45) < 0.03 && gap < 0.05,
          "Seccion: tres violas en 0, -5.5 y +6.2 cents",
          text("niveles %.2f y %.2f respecto al centro; entre ellas %.3f", flat, sharp, gap));

    // Afinación media de la sección completa, con deriva: avance de fase en 8 s.
    section.drift_cents = kViola.drift_cents;
    double worst_mean = 0.0;
    for (const int midi : {48, 57, 69, 81}) {
        const auto x = render_long(section, midi);
        const std::size_t hop = 1200, window = 4800;
        double previous = 0.0, phase = 0.0;
        std::size_t hops = 0;
        for (std::size_t from = 24000; from + window <= x.size(); from += hop, ++hops) {
            const double now = std::arg(project(x.data() + from, window, midi_hz(midi), kSampleRate,
                                                static_cast<double>(from) / kSampleRate));
            if (hops > 0) phase += std::remainder(now - previous, 2.0 * std::numbers::pi);
            previous = now;
        }
        const double seconds = static_cast<double>((hops - 1) * hop) / kSampleRate;
        const double error = cents(midi_hz(midi) + phase / (2.0 * std::numbers::pi * seconds), midi_hz(midi));
        if (std::abs(error) > std::abs(worst_mean)) worst_mean = error;
    }
    check(std::abs(worst_mean) < 1.5, "Seccion: afinacion media con ensemble y deriva",
          text("peor media %+.2f cents (limite 1.5)", worst_mean));

    // Brillo: crece al apretar el arco y es menor al inicio del ataque y en el release.
    const double soft = brightness_db(render_note(dry, 57, 0.1f), 0.3, 0.8);
    const double hard = brightness_db(render_note(dry, 57, 1.0f), 0.3, 0.8);
    BowedStringVoice voice;
    voice.prepare(kSampleRate);
    voice.start(dry, 57, 0.8f, 24000, 1);
    const auto shape = render_frames(voice, 48000);
    const double onset = brightness_db(shape, 0.005, 0.020), held = brightness_db(shape, 0.3, 0.45),
                 tail = brightness_db(shape, 0.60, 0.68);
    check(hard > soft + 3.0, "Arco: expression abre el timbre", text("%.1f -> %.1f dB", soft, hard));
    check(held > onset + 2.0 && held > tail + 2.0, "Arco: ataque y release mas oscuros",
          text("%.1f / %.1f / %.1f dB", onset, held, tail));

    // Resina aislada: la voz es lineal respecto a ella, así que basta restar.
    BowedStringPreset rosin = dry;
    rosin.rosin_level = kViola.rosin_level;
    const auto with = render_note(rosin, 57), without = render_note(dry, 57);
    std::vector<float> friction(with.size());
    for (std::size_t i = 0; i < with.size(); ++i) friction[i] = with[i] - without[i];
    double loudest = 0.0, loudest_at = 0.0;
    for (double t = 0.0; t < 0.5; t += 0.005) {
        const double level = rms(friction, t, t + 0.015);
        if (level > loudest) {
            loudest = level;
            loudest_at = t + 0.0075;
        }
    }
    const double sustained = rms(friction, 0.4, 0.9);
    check(loudest_at > 0.020 && loudest_at < 0.060 && loudest > 2.0 * sustained,
          "Arco: mordida de resina en el ataque",
          text("pico a %.0f ms, %.1f dB sobre el sostenido", 1000 * loudest_at, db(loudest / sustained)));
    std::printf("[INFO] Resina frente a cuerda: %.1f dB en el ataque, %.1f dB en el sostenido\n",
                db(loudest / rms(without, loudest_at - 0.0075, loudest_at + 0.0075)),
                db(sustained / rms(without, 0.4, 0.9)));

    // Agarre: desfase acumulado frente a una gemela sin agarre. Su derivada es el
    // desvío de afinación, sin que influyan los filtros, idénticos en ambas.
    BowedStringPreset grab = dry;
    grab.grab_cents = kViola.grab_cents;
    const int high = 88; // Muchos ciclos dentro del ataque
    const auto grabbed = render_note(grab, high), straight = render_note(dry, high);
    const auto detune = [&](double at_s) {
        constexpr double kHop = 0.003;
        const auto relative_phase = [&](double t) {
            const auto from = static_cast<std::size_t>(t * kSampleRate);
            return std::arg(project(grabbed.data() + from, 384, midi_hz(high), kSampleRate, t) *
                            std::conj(project(straight.data() + from, 384, midi_hz(high), kSampleRate, t)));
        };
        const double hz = std::remainder(relative_phase(at_s + kHop) - relative_phase(at_s), 2.0 * std::numbers::pi) /
                          (2.0 * std::numbers::pi * kHop);
        return cents(midi_hz(high) + hz, midi_hz(high));
    };
    const double early = detune(0.001), settled = detune(0.045);
    check(early < -3.0 && early > -12.0 && std::abs(settled) < 1.0, "Arco: agarre de afinacion que se estabiliza",
          text("%+.1f cents a ~7 ms, %+.2f cents a ~50 ms", early, settled));

    // Descorrelación: la fase relativa entre dos voces con la misma nota debe
    // oscilar. Un desfase inicial constante no cuenta como movimiento.
    BowedStringPreset vibrato = dry;
    vibrato.vibrato_cents = kViola.vibrato_cents;
    const auto phase_drift = [&](const BowedStringPreset& preset, std::uint32_t seed) {
        const auto a = render_note(preset, 69, 0.8f, 1), b = render_note(preset, 69, 0.8f, seed);
        double previous = 0.0, phase = 0.0, low = 0.0, high_phase = 0.0;
        for (int k = 0; k < 50; ++k) {
            const double t = 0.4 + 0.01 * k;
            const auto from = static_cast<std::size_t>(t * kSampleRate);
            const double now = std::arg(project(a.data() + from, 960, 440.0, kSampleRate, t) *
                                        std::conj(project(b.data() + from, 960, 440.0, kSampleRate, t)));
            if (k > 0) phase += std::remainder(now - previous, 2.0 * std::numbers::pi);
            previous = now;
            low = std::min(low, phase);
            high_phase = std::max(high_phase, phase);
        }
        return high_phase - low;
    };
    const double moving = phase_drift(vibrato, 2), fixed = phase_drift(dry, 2);
    check(moving > 0.2 && fixed < 0.01, "Arco: vibrato descorrelacionado entre voces",
          text("la fase relativa oscila %.2f rad (sin vibrato: %.4f)", moving, fixed));
}

void test_body() {
    // Un impulso, entregado en trozos irregulares, debe devolver la IR exacta.
    BodyFilter filter;
    filter.prepare(kViolaBodyIR);
    std::vector<float> response(3 * 4096, 0.0f);
    constexpr std::size_t kImpulse = 5000; // Obliga a recolocar el historial por el camino
    response[kImpulse] = 1.0f;
    const std::uint32_t chunks[] = {16, 1, 7, 16, 3, 12};
    for (std::size_t at = 0, i = 0; at < response.size(); ++i) {
        const auto n = static_cast<std::uint32_t>(std::min<std::size_t>(chunks[i % 6], response.size() - at));
        filter.process(response.data() + at, n);
        at += n;
    }
    bool exact = true;
    for (std::size_t i = 0; i < response.size(); ++i) {
        const bool inside = i >= kImpulse && i < kImpulse + kViolaBodyIRLength;
        exact &= response[i] == (inside ? kViolaBodyIR[i - kImpulse] : 0.0f);
    }
    check(exact, "Caja: el FIR reproduce la IR muestra a muestra, sin latencia");

    double energy = 0.0, early = 0.0;
    for (int i = 0; i < kViolaBodyIRLength; ++i) {
        const double v = kViolaBodyIR[i];
        energy += v * v;
        if (i < 48) early += v * v;
    }
    check(std::abs(energy - 1.0) < 1.0e-5 && early > 0.7, "Caja: RMS unidad y energia concentrada al inicio",
          text("%.6f; %.0f %% en el primer ms", energy, 100.0 * early));

    // A otras frecuencias de muestreo las resonancias deben quedarse en su sitio.
    double worst = 0.0;
    const auto gain_db = [](const std::vector<float>& ir, double hz, double sr) {
        std::complex<double> sum{};
        for (std::size_t i = 0; i < ir.size(); ++i) {
            sum += static_cast<double>(ir[i]) * std::polar(1.0, -2.0 * std::numbers::pi * hz * static_cast<double>(i) / sr);
        }
        return db(std::abs(sum));
    };
    const auto original = resample_ir(kViolaBodyIR, kSampleRate, kSampleRate);
    for (const double sr : {44100.0, 96000.0}) {
        const auto adapted = resample_ir(kViolaBodyIR, kSampleRate, sr);
        for (double hz = 200.0; hz < 8000.0; hz *= 1.05) {
            worst = std::max(worst, std::abs(gain_db(adapted, hz, sr) - gain_db(original, hz, kSampleRate)));
        }
    }
    check(worst < 1.0, "Caja: misma respuesta a 44.1 y 96 kHz", text("diferencia maxima %.2f dB", worst));
}

void test_timing() {
    LayerConfig layer;
    layer.pattern.add({1.0, 1.0, {}, 0.8f});
    auto engine = std::make_unique<Engine>();
    engine->prepare();
    engine->set_layer(0, layer);
    engine->set_playing(true);
    const auto out = channel(render(*engine, 48000, {500}), 0);
    const auto first = std::find_if(out.begin(), out.end(), [](float v) { return v != 0.0f; });
    const auto onset = static_cast<int>(first - out.begin());
    // La primera muestra puede salir a cero si la fase inicial de la sierra es 0.
    check(onset >= 24000 && onset <= 24002, "Reloj: el beat 1 a 120 BPM empieza en la muestra 24000",
          text("primera muestra sonora: %d", onset));
    const double beats = engine->feedback().beat_position.load();
    check(beats == 2.0, "Reloj: canal de vuelta en beats", text("%.6f tras 1 s", beats));
}

// De 120 a 60 BPM en el beat 1: el beat 2 llega 48000 muestras después, no 24000.
void test_tempo_change() {
    LayerConfig layer;
    layer.pattern.add({2.0, 1.0, {}, 0.8f});
    const auto owner = std::make_unique<Engine>();
    Engine& engine = *owner;
    engine.prepare();
    engine.set_layer(0, layer);
    engine.set_playing(true);
    render(engine, 24000, {500});
    g_count_memory = true;
    const bool changed = engine.set_bpm(60.0);
    g_count_memory = false;
    const bool rejected = !engine.set_bpm(0.0) && !engine.set_bpm(std::nan(""));
    const auto out = channel(render(engine, 60000, {500}), 0);
    const auto first = std::find_if(out.begin(), out.end(), [](float v) { return v != 0.0f; });
    const auto onset = static_cast<int>(first - out.begin());
    check(changed && rejected && onset >= 48000 && onset <= 48002,
          "Reloj: cambio de tempo en marcha sin saltar de beat", text("nota en la muestra %d", onset));
    const double beats = engine.feedback().beat_position.load();
    check(std::abs(beats - 2.25) < 1e-9, "Reloj: beats continuos tras el cambio", text("%.6f", beats));
}

void test_block_invariance(const std::vector<float>& reference) {
    const auto differing = [&](const std::vector<std::uint32_t>& blocks) {
        auto engine = make_viola_engine();
        const auto out = render(*engine, kRenderFrames, blocks, sweep);
        std::size_t count = 0;
        for (std::size_t i = 0; i < out.size(); ++i) count += out[i] != reference[i];
        return count;
    };
    const std::size_t by_64 = differing({64});
    const std::size_t irregular = differing({1, 37, 211, 480, 7, 128});
    check(by_64 == 0, "Bloques: 64 y 512 dan un resultado identico bit a bit",
          text("%zu muestras distintas", by_64));
    check(irregular == 0, "Bloques: tamanos irregulares, identico bit a bit",
          text("%zu muestras distintas", irregular));
}

void test_clicks(const std::vector<float>& reference) {
    check_no_clicks(reference, "Clicks: render principal con barrido");

    // Control: un escalón pequeño insertado en la zona más brillante del render.
    std::vector<float> damaged = reference;
    for (std::size_t i = 2 * 192000 + 200; i < damaged.size(); ++i) damaged[i] += 0.03f;
    const ClickReport control = worst_click(channel(damaged, 0), kSampleRate);
    check(control.ratio > kClickThreshold && std::abs(control.seconds - 4.0) < 0.02,
          "  control: el detector encuentra un escalon de 0.03",
          text("ratio %.2f en %.2f s", control.ratio, control.seconds));

    // Saltos bruscos de todos los parámetros y paradas a mitad de nota.
    auto engine = make_viola_engine();
    const auto jumps = render(*engine, 4 * 48000, {512}, [](Engine& e, std::uint32_t frame) {
        const std::uint32_t step = frame / kGrid;
        const float value = (step / 40) % 2 ? 1.0f : 0.0f;
        e.modulation(0).filter_cutoff = value;
        e.modulation(0).reverb_send = value;
        e.modulation(0).expression = 0.4f + 0.6f * value;
        e.modulation(0).tremolo = value;
        e.modulation(0).pitch_wobble = value;
        e.modulation(0).pan = value;
        e.set_playing(step % 100 < 85);
    });
    check_no_clicks(jumps, "Clicks: saltos 0/1 de modulacion y play/stop repetidos");
}

// Prueba fina de clicks: dos señales idénticas hasta que una recibe un evento.
// Sin click, la diferencia entre ambas arranca desde cero; un corte brusco la
// hace saltar en la primera muestra. Se repite en muchos instantes del periodo.
void test_transitions() {
    enum class Action { Release, Steal, HardCut };
    const auto voice_jump = [](Action action) {
        double worst = 0.0;
        for (std::uint32_t at = 24000; at < 24400; at += 7) {
            BowedStringVoice voice;
            voice.prepare(kSampleRate);
            voice.start(kViola, 57, 1.0f, 480000, 1);
            const auto lead = render_frames(voice, at);
            BowedStringVoice twin = voice;
            if (action == Action::Release) voice.release();
            if (action == Action::Steal) voice.steal();
            if (action == Action::HardCut) voice.prepare(kSampleRate);

            const auto a = render_frames(voice, 48000), b = render_frames(twin, 48000);
            const double level = peak(lead);
            worst = std::max(worst, std::abs(static_cast<double>(a[0]) - b[0]) / level);
            // El final también debe llegar a cero sin escalón.
            const auto last = std::find_if(a.rbegin(), a.rend(), [](float v) { return v != 0.0f; });
            if (last != a.rend()) worst = std::max(worst, std::abs(static_cast<double>(*last)) / level);
        }
        return worst;
    };
    const double release = voice_jump(Action::Release), steal = voice_jump(Action::Steal);
    check(release < 0.01 && steal < 0.01, "Transiciones: release y robo de voz sin escalon",
          text("salto maximo %.3f %% y %.3f %% del pico (limite 1 %%)", 100 * release, 100 * steal));
    const double cut = voice_jump(Action::HardCut);
    check(cut > 0.1, "  control: un corte brusco si se detecta", text("%.1f %% del pico", 100 * cut));

    // Lo mismo en el motor: todos los parámetros saltan de 0 a 1, o de 1 a 0.
    double worst = 0.0;
    for (const float from : {0.0f, 1.0f}) {
        for (std::uint32_t at = 24000; at < 24400; at += 19) {
            const auto run = [&](bool jump) {
                auto engine = make_viola_engine();
                const auto set = [&](float value) {
                    engine->modulation(0).filter_cutoff = value;
                    engine->modulation(0).reverb_send = value;
                    engine->modulation(0).expression = 0.2f + 0.8f * value;
                    engine->modulation(0).tremolo = value;
                    engine->modulation(0).pitch_wobble = value;
                    engine->modulation(0).pan = 2.0f * value - 1.0f;
                };
                set(from);
                std::vector<float> out(2 * (at + 1));
                engine->process(out.data(), at);
                if (jump) set(1.0f - from);
                engine->process(out.data() + 2 * at, 1);
                return out;
            };
            const auto steady = run(false), jumped = run(true);
            worst = std::max(worst, std::abs(static_cast<double>(jumped[2 * at]) - steady[2 * at]) /
                                        peak(steady));
        }
    }
    check(worst < 0.01, "Transiciones: saltos 0/1 de modulacion sin escalon",
          text("salto maximo %.3f %% del pico (limite 1 %%)", 100 * worst));
}

void test_bad_modulation() {
    auto engine = make_viola_engine();
    const auto out = render(*engine, 48000, {256}, [](Engine& e, std::uint32_t frame) {
        const float bad[] = {std::numeric_limits<float>::quiet_NaN(),
                             std::numeric_limits<float>::infinity(), -5.0f, 1.0e30f};
        const float value = bad[(frame / kGrid) % 4];
        e.modulation(0).filter_cutoff = value;
        e.modulation(0).reverb_send = value;
        e.modulation(0).expression = value;
        e.modulation(0).tremolo = value;
        e.modulation(0).pitch_wobble = value;
        e.modulation(0).pan = value;
    });
    check(all_finite(out) && peak(out) < 1.0f, "Robustez: modulacion NaN, Inf o fuera de rango",
          text("pico %.3f", peak(out)));
}

// 12 capas x 6 notas = 72 notas pedidas a la vez y renovadas cada medio beat.
void test_voice_limit() {
    // Varios niveles: el limitador debe ser limpio en todos, no solo en un volumen concreto.
    int most = 0;
    float full_peak = 0.0f;
    bool finite = true;
    double load = 0.0;
    ClickReport worst;
    for (const float velocity : {0.3f, 0.45f, 0.6f, 0.8f, 1.0f}) {
        auto engine = std::make_unique<Engine>();
        engine->prepare();
        for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
            LayerConfig layer;
            for (int n = 0; n < 6; ++n) {
                const double start = 0.5 * n + 0.04 * static_cast<double>(l);
                layer.pattern.add({start, 3.0, {NoteRef::ChordTone, n, 0, 0}, velocity});
            }
            engine->set_layer(l, layer);
        }
        engine->set_playing(true);
        const auto begin = std::chrono::steady_clock::now();
        const auto out = render(*engine, kRenderFrames, {256}, [&](Engine& e, std::uint32_t) {
            most = std::max(most, e.feedback().active_voices.load());
        });
        const std::chrono::duration<double> elapsed = std::chrono::steady_clock::now() - begin;
        load = std::max(load, 100.0 * elapsed.count() / 8.0);
        finite &= all_finite(out);
        full_peak = std::max(full_peak, peak(out));
        for (const std::size_t side : {0u, 1u}) {
            const ClickReport report = worst_click(channel(out, side), kSampleRate);
            if (report.ratio > worst.ratio) worst = report;
        }
    }
    check(most == static_cast<int>(Engine::kMaxVoices), "Voces: tope global de 24 con 72 notas pedidas",
          text("maximo %d", most));
    check(finite, "Voces: sin NaN/Inf a plena carga");
    check(worst.ratio < kClickThreshold, "Clicks: robo continuo de voces y limitador, a 5 niveles",
          text("peor ratio %.2f en %.2f s (umbral %.1f)", worst.ratio, worst.seconds, kClickThreshold));
    std::printf("[INFO] Plena carga (12 capas, 24 voces): %.1f %% de un nucleo\n", load);

    // Peor caso: además, todas las modulaciones al máximo desde el principio.
    auto loud = std::make_unique<Engine>();
    for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
        LayerConfig layer;
        for (int n = 0; n < 6; ++n) layer.pattern.add({0.0, 3.9, {NoteRef::ChordTone, n, 0, 0}, 1.0f});
        loud->set_layer(l, layer);
        loud->modulation(l).filter_cutoff = 1.0f;
        loud->modulation(l).reverb_send = 1.0f;
        loud->modulation(l).expression = 1.0f;
    }
    loud->prepare();
    loud->set_playing(true);
    const auto extreme = render(*loud, 4 * 48000, {256});
    const float extreme_peak = peak(extreme);
    check(full_peak < 1.0f && extreme_peak < 1.0f, "Master: plena carga por debajo de 0 dBFS",
          text("%.2f dBFS; con todo al maximo %.2f dBFS", db(full_peak), db(extreme_peak)));
    check_no_clicks(extreme, "Clicks: limitador con ataque simultaneo de todas las capas");

    // Vientos: con max_polyphony = 1 solo queda una nota sostenida.
    LayerConfig mono_layer = viola_demo_layer();
    mono_layer.max_polyphony = 1;
    auto mono = std::make_unique<Engine>();
    mono->prepare();
    mono->set_layer(0, mono_layer);
    mono->set_playing(true);
    int at_most = 0;
    render(*mono, 48000, {512}, [&](Engine& e, std::uint32_t frame) {
        // Fuera de la ventana de solape legato tras cada ataque.
        if (frame > 47 * kGrid && frame < 70 * kGrid) at_most = std::max(at_most, e.feedback().active_voices.load());
    });
    check(at_most == 1, "Voces: capa monofonica", text("maximo %d", at_most));
}

void test_sweep_is_audible(const std::vector<float>& reference) {
    // Primera diferencia frente a señal, en dos segundos con el mismo material.
    const auto brightness = [&](double from_s, double to_s) {
        double hf = 0.0, all = 0.0;
        for (auto i = static_cast<std::size_t>(from_s * kSampleRate); i < static_cast<std::size_t>(to_s * kSampleRate); ++i) {
            const double x = reference[2 * i], d = x - reference[2 * i - 2];
            hf += d * d;
            all += x * x;
        }
        return 10.0 * std::log10(hf / all);
    };
    const double start = brightness(1.0, 2.0), middle = brightness(5.0, 6.0), end = brightness(7.0, 7.6);
    check(start > middle + 2.0 && end > middle + 2.0, "Barrido: el brillo baja y vuelve a subir",
          text("%.1f / %.1f / %.1f dB", start, middle, end));

    double side = 0.0;
    for (std::size_t i = 0; i < reference.size(); i += 2) {
        side = std::max(side, static_cast<double>(std::abs(reference[i] - reference[i + 1])));
    }
    check(side > 0.005, "Reverb: la cola abre el estereo", text("max |L-R| = %.3f", side));
}

bool write_wav(const std::string& path, const std::vector<float>& stereo) {
    std::ofstream file(path, std::ios::binary);
    const auto u32 = [&](std::uint32_t v) {
        for (int i = 0; i < 4; ++i) file.put(static_cast<char>((v >> (8 * i)) & 0xFF));
    };
    const auto u16 = [&](std::uint32_t v) {
        for (int i = 0; i < 2; ++i) file.put(static_cast<char>((v >> (8 * i)) & 0xFF));
    };
    const auto rate = static_cast<std::uint32_t>(kSampleRate);
    const auto bytes = static_cast<std::uint32_t>(stereo.size() * 2);
    file << "RIFF";
    u32(36 + bytes);
    file << "WAVEfmt ";
    u32(16);       // Tamaño del bloque fmt
    u16(1);        // PCM
    u16(2);        // Canales
    u32(rate);
    u32(rate * 4); // Bytes por segundo
    u16(4);        // Bytes por frame
    u16(16);       // Bits por muestra
    file << "data";
    u32(bytes);
    for (float v : stereo) {
        const long s = std::lround(std::clamp(v, -1.0f, 1.0f) * 32767.0f);
        u16(static_cast<std::uint32_t>(s) & 0xFFFFu);
    }
    file.close();
    return !file.fail();
}

// Huella FNV-1a de las muestras en float: cambia con un solo bit distinto.
std::uint64_t fingerprint(const std::vector<float>& stereo) {
    std::uint64_t hash = 0xcbf29ce484222325u;
    for (const float v : stereo) {
        const auto bits = std::bit_cast<std::uint32_t>(v);
        for (int i = 0; i < 4; ++i) hash = (hash ^ ((bits >> (8 * i)) & 0xFFu)) * 0x100000001b3u;
    }
    return hash;
}

// Brasas, la escena por defecto, está aprobada de oído: sus renders no pueden cambiar.
// Huellas del Slice 13b, el último que cambió el sonido; iguales en Release y Debug con
// MSVC 2022. Un gesto neutro (gesture.h) tampoco puede cambiarlas. Si cambian a propósito, hay que subir
// kSoundVersion (version.h): las obras guardadas lo comparan.
void check_unchanged(const char* name, const std::vector<float>& stereo, std::uint64_t expected) {
    const std::uint64_t actual = fingerprint(stereo);
    check(actual == expected, "Identico bit a bit a lo ya aprobado",
          text("%s, huella %016llx", name, static_cast<unsigned long long>(actual)));
}

// --- Capas: paneo, FX, altas y bajas en marcha, patrones -------------------------

// Nota sostenida de timbre estable: aísla los efectos de capa.
LayerConfig sustained_layer() {
    LayerConfig layer;
    layer.preset = plain_viola();
    layer.pattern = MidiPattern(Mode::AMinor, 64.0);
    layer.pattern.add({0.0, 63.0, {}, 0.8f});
    return layer;
}

std::unique_ptr<Engine> make_layer_engine(const LayerConfig& layer) {
    auto engine = std::make_unique<Engine>();
    engine->set_variation(false);
    engine->prepare();
    engine->modulation(0).reverb_send = 0.0f; // Antes de crear la capa: parte ya de aquí
    engine->set_layer(0, layer);
    engine->set_playing(true);
    return engine;
}

void test_pan() {
    const auto levels = [](float pan) {
        auto engine = make_layer_engine(sustained_layer());
        engine->modulation(0).pan = pan;
        const auto out = render(*engine, 48000, {256});
        return std::pair{rms(channel(out, 0), 0.5, 1.0), rms(channel(out, 1), 0.5, 1.0)};
    };
    // La imagen final (stage.h) ensancha un poco y recoge los graves: la potencia no es exacta, pero
    // no puede notarse, y cada trazo tiene que seguir en su sitio.
    const auto [centre_l, centre_r] = levels(0.0f);
    const double reference = std::hypot(centre_l, centre_r);
    double worst = 0.0, uneven = 0.0, before = 0.0;
    bool ordered = true;
    for (const float pan : {0.2f, 0.4f, 0.7f, 1.0f}) {
        const auto [l, r] = levels(pan);
        const auto [ml, mr] = levels(-pan);
        worst = std::max(worst, std::abs(db(std::hypot(l, r) / reference)));
        uneven = std::max({uneven, std::abs(db(l / mr)), std::abs(db(r / ml))});
        ordered = ordered && db(r / l) > before + 0.5;
        before = db(r / l);
    }
    check(std::abs(db(centre_l / centre_r)) < 0.01 && worst < 1.5 && uneven < 0.01, "Paneo: casi la misma potencia en todo el recorrido, y simetrico",
          text("desvio maximo %.2f dB", worst));
    check(ordered && before > 9.0, "Paneo: siempre en orden, y el borde se oye en su lado", text("en el borde, %.1f dB", before));
}

void test_layer_fx() {
    const auto run = [](float tremolo, float wobble) {
        auto engine = make_layer_engine(sustained_layer());
        engine->modulation(0).tremolo = tremolo;
        engine->modulation(0).pitch_wobble = wobble;
        return channel(render(*engine, 3 * 48000, {256}), 0);
    };
    const auto dry = run(0.0f, 0.0f);

    // Trémolo: nivel en ventanas de 10 ms, respecto a la señal seca.
    const auto trembling = run(1.0f, 0.0f);
    double low = 1.0e9, high = 0.0;
    int valleys = 0;
    double before = 0.0, last = 0.0;
    for (double t = 1.0; t < 2.95; t += 0.010) {
        const double level = rms(trembling, t, t + 0.010) / rms(dry, t, t + 0.010);
        low = std::min(low, level);
        high = std::max(high, level);
        if (last < 0.6 && last < before && last <= level) ++valleys;
        before = last;
        last = level;
    }
    check(std::abs(low - 0.35) < 0.03 && std::abs(high - 1.0) < 0.03 && valleys >= 9 && valleys <= 11,
          "Tremolo: oscila entre el 35 y el 100 % a unos 5 Hz",
          text("%.0f-%.0f %%, %d valles en 1.95 s", 100 * low, 100 * high, valleys));

    // Wobble: afinación instantánea por avance de fase de la fundamental (La3).
    const auto swing = [](const std::vector<float>& x) {
        double lowest = 1.0e9, highest = -1.0e9, sum = 0.0;
        int count = 0;
        for (double t = 1.0; t < 2.9; t += 0.010, ++count) {
            const std::size_t hop = 480, window = 1920;
            const auto from = static_cast<std::size_t>(t * kSampleRate);
            const auto a = project(x.data() + from, window, 220.0, kSampleRate, t);
            const auto b = project(x.data() + from + hop, window, 220.0, kSampleRate, t + 0.010);
            const double offset = cents(220.0 + std::arg(b * std::conj(a)) / (2.0 * std::numbers::pi * 0.010), 220.0);
            lowest = std::min(lowest, offset);
            highest = std::max(highest, offset);
            sum += offset;
        }
        return std::array{lowest, highest, sum / count};
    };
    const auto still = swing(dry), bent = swing(run(0.0f, 1.0f));
    check(std::abs(still[0]) < 0.5 && std::abs(still[1]) < 0.5, "Wobble: a cero no altera la afinacion",
          text("%+.2f a %+.2f cents", still[0], still[1]));
    check(bent[0] < -30 && bent[0] > -50 && bent[1] > 30 && bent[1] < 50 && std::abs(bent[2]) < 4.0,
          "Wobble: a fondo oscila unos 45 cents sin desafinar la media",
          text("%+.1f a %+.1f cents, media %+.1f", bent[0], bent[1], bent[2]));
}

// Muestras desde `from` hasta que el nivel (ventanas de 1 ms) supera el umbral.
int onset_after(const std::vector<float>& x, std::size_t from, double threshold) {
    for (std::size_t i = from; i + 48 <= x.size(); i += 48) {
        double sum = 0.0;
        for (std::size_t n = i; n < i + 48; ++n) sum += static_cast<double>(x[n]) * x[n];
        if (std::sqrt(sum / 48) > threshold) return static_cast<int>(i - from);
    }
    return static_cast<int>(x.size());
}

void test_join() {
    // Cada patrón, tocado en 16 momentos distintos del ciclo: debe oírse enseguida.
    int slowest = 0, slowest_pattern = -1;
    for (int id = 0; id < kStrokePatternCount; ++id) {
        for (int k = 0; k < 16; ++k) {
            auto engine = std::make_unique<Engine>();
            engine->prepare();
            engine->set_playing(true);
            // Sin capas el reloj avanza igual; 0.37 evita caer siempre en un ataque.
            const auto at = static_cast<std::uint32_t>((k * 0.37 + 0.11) * 24000);
            render(*engine, at, {512});
            engine->set_layer(0, viola_pattern_layer(id));
            const int onset = onset_after(channel(render(*engine, 24000, {512}), 0), 0, 0.002);
            if (onset > slowest) {
                slowest = onset;
                slowest_pattern = id;
            }
        }
    }
    check(slowest < 0.090 * kSampleRate, "Capas: al tocar suenan enseguida, en cualquier punto del ciclo",
          text("la mas lenta, %.0f ms (patron %d)", 1000.0 * slowest / kSampleRate, slowest_pattern));

    // Entrar tarde no cambia la fase: el siguiente ataque cae donde siempre.
    LayerConfig layer = sustained_layer();
    layer.pattern = MidiPattern(Mode::AMinor, 4.0);
    layer.pattern.add({0.0, 0.5, {}, 0.8f});
    layer.pattern.add({2.0, 1.0, {}, 0.8f});
    auto late = std::make_unique<Engine>();
    late->prepare();
    late->set_playing(true);
    render(*late, 9000, {512});
    late->set_layer(0, layer); // El beat 2 es la muestra 48000
    render(*late, 48000, {1}, {});
    check(late->feedback().beat_position.load() == 57000.0 / 24000.0 && late->feedback().active_voices.load() >= 1,
          "Capas: entrar en marcha no mueve el reloj");
}

// Añade, quita y sustituye capas en plena marcha, con todos los FX en movimiento.
void busy_session(Engine& engine, std::uint32_t frame) {
    const std::uint32_t step = frame / kGrid;
    for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
        const auto phase = static_cast<float>(step) * 0.05f + static_cast<float>(l);
        const auto wave = [&](float rate) { return 0.5f + 0.5f * std::sin(phase * rate); };
        engine.modulation(l).filter_cutoff = wave(1.0f);
        engine.modulation(l).reverb_send = 0.6f * wave(0.7f);
        engine.modulation(l).expression = 0.4f + 0.6f * wave(1.3f);
        engine.modulation(l).tremolo = wave(0.9f);
        engine.modulation(l).pitch_wobble = wave(0.6f);
        engine.modulation(l).pan = 2.0f * wave(0.4f) - 1.0f;
    }
    if (step < 12) engine.set_layer(step, viola_pattern_layer(static_cast<int>(step) % kStrokePatternCount));
    if (step >= 100 && step % 37 == 0) engine.clear_layer(step % 12);
    if (step >= 100 && step % 41 == 0) engine.set_layer(step % 12, viola_pattern_layer(static_cast<int>(step) % 5));
    // Borrar y volver a pintar en el mismo sitio, con el fundido a medias.
    if (step == 300) engine.clear_layer(3);
    if (step == 301) engine.set_layer(3, viola_pattern_layer(4));
    if (step == 500) engine.set_playing(false);
    if (step == 540) engine.set_playing(true);
}

// Sin respiración: comprueba lo escrito, nota a nota. Con ella, make_breathing_engine().
std::unique_ptr<Engine> make_empty_engine() {
    auto engine = std::make_unique<Engine>();
    engine->set_variation(false);
    engine->prepare();
    engine->set_playing(true);
    return engine;
}

void test_live_layers() {
    const auto run = [](const std::vector<std::uint32_t>& blocks) {
        return render(*make_empty_engine(), kRenderFrames, blocks, busy_session);
    };
    const auto reference = run({512});
    const auto differing = [&](const std::vector<float>& other) {
        std::size_t count = 0;
        for (std::size_t i = 0; i < other.size(); ++i) count += other[i] != reference[i];
        return count;
    };
    const std::size_t by_64 = differing(run({64})), irregular = differing(run({1, 37, 211, 480, 7, 128}));
    check(by_64 == 0 && irregular == 0, "Capas: 12 con FX, altas y bajas, identico con bloques de 64, 512 e irregulares",
          text("%zu y %zu muestras distintas", by_64, irregular));
    check(all_finite(reference) && peak(reference) < 1.0f, "Capas: sin NaN/Inf ni clipping",
          text("pico %.2f dBFS", db(peak(reference))));
    check_no_clicks(reference, "Clicks: altas, bajas y sustituciones en marcha");

    // Prueba fina, como en las transiciones: el evento no debe crear ningún escalón.
    // Se quita, se añade o se sustituye una capa junto a otra que suena.
    double worst = 0.0, tail = 0.0;
    for (std::uint32_t at = 24000; at < 24400; at += 29) {
        const auto play = [&](int action) {
            auto engine = make_layer_engine(sustained_layer());
            engine->set_playing(true);
            if (action == 2) engine->modulation(1).pan = 1.0f;
            render(*engine, at, {512});
            if (action == 1) engine->clear_layer(0);
            if (action == 2) engine->set_layer(1, sustained_layer());
            if (action == 3) engine->set_layer(0, viola_pattern_layer(2));
            return channel(render(*engine, 9600, {512}), 1);
        };
        const auto steady = play(0);
        for (const int action : {1, 2, 3}) {
            const auto changed = play(action);
            double previous = 0.0;
            for (std::size_t i = 0; i < 2400; ++i) { // La diferencia tampoco puede saltar después
                const double difference = static_cast<double>(changed[i]) - steady[i];
                if (i < 200) worst = std::max(worst, std::abs(difference - previous) / peak(steady));
                previous = difference;
            }
            if (action == 1) tail = std::max(tail, static_cast<double>(std::abs(changed[1500])));
        }
    }
    check(worst < 0.01, "Transiciones: quitar, anadir o sustituir una capa no crea escalones",
          text("salto maximo %.3f %% del pico (limite 1 %%)", 100 * worst));
    check(tail == 0.0, "Capas: 30 ms despues de quitarla no queda nada", text("%.6f", tail));

    // Borrar mientras aún entra, y borrar una sustituta en espera.
    auto engine = make_empty_engine();
    render(*engine, 9600, {512});
    engine->set_layer(0, sustained_layer());
    render(*engine, 480, {480});
    engine->set_layer(0, viola_pattern_layer(1));
    render(*engine, 240, {240});
    engine->clear_layer(0);
    render(*engine, 4800, {512});
    const auto after = render(*engine, 4800, {512});
    check(engine->feedback().active_voices.load() == 0 && peak(after) < 0.01f,
          "Capas: borrar una capa a medio entrar la calla");
}

void test_patterns() {
    const HarmonyEngine harmony;
    bool fits = true, legal = true;
    std::array<double, kStrokePatternCount> centre{};
    std::string ranges;
    for (int id = 0; id < kStrokePatternCount; ++id) {
        const LayerConfig layer = viola_pattern_layer(id);
        int low = 127, high = 0;
        double weight = 0.0;
        for (std::size_t i = 0; i < layer.pattern.size(); ++i) {
            const PatternEvent& event = layer.pattern[i];
            const Chord& chord = harmony.chord_at(event.start_beat);
            const int midi = resolve_note(event.note, chord, layer.register_base);
            low = std::min(low, midi);
            high = std::max(high, midi);
            centre[static_cast<std::size_t>(id)] += midi * event.duration_beat;
            weight += event.duration_beat;
            const int interval = ((midi - chord.root_pc) % 12 + 12) % 12;
            legal &= std::find(chord.scale.begin(), chord.scale.end(), interval) != chord.scale.end();
        }
        centre[static_cast<std::size_t>(id)] /= weight;
        fits &= layer.pattern.size() > 0 && low >= kViola.lowest_midi && high <= kViola.highest_midi;
        ranges += text(" %d-%d", low, high);
    }
    bool ordered = true;
    for (std::size_t i = 1; i < centre.size(); ++i) ordered &= centre[i] > centre[i - 1] + 3.0;
    check(fits && legal, "Patrones: en la tesitura de la viola y en la escala de cada acorde", "MIDI" + ranges);
    check(ordered, "Patrones: registros escalonados",
          text("centros %.0f, %.0f, %.0f, %.0f, %.0f", centre[0], centre[1], centre[2], centre[3], centre[4]));
    check(viola_pattern_layer(-1).pattern.size() == 0 && viola_pattern_layer(5).pattern.size() == 0,
          "Patrones: un id desconocido se rechaza");

    for (int id = 0; id < kStrokePatternCount; ++id) {
        auto engine = make_empty_engine();
        engine->set_layer(0, viola_pattern_layer(id));
        const auto out = render(*engine, kRenderFrames, {512});
        std::printf("[INFO] Patron %d: %.1f dBFS RMS, pico %.1f dBFS\n", id,
                    db(rms(channel(out, 0), 0.0, 8.0)), db(peak(out)));
    }
}

void test_full_canvas(const std::string& wav_path) {
    // Peor caso real: 12 trazos. Primero variados y luego los 12 con el colchón.
    for (const bool pads : {false, true}) {
        auto engine = make_empty_engine();
        for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
            engine->set_layer(l, viola_pattern_layer(pads ? 1 : static_cast<int>(l) % kStrokePatternCount));
            engine->modulation(l).filter_cutoff = 1.0f;
            engine->modulation(l).reverb_send = 0.6f;
            engine->modulation(l).expression = 1.0f;
            engine->modulation(l).tremolo = 0.5f;
            engine->modulation(l).pitch_wobble = 0.5f;
            engine->modulation(l).pan = static_cast<float>(l) / 5.5f - 1.0f;
        }
        int most = 0;
        const auto begin = std::chrono::steady_clock::now();
        const auto out = render(*engine, kRenderFrames, {256}, [&](Engine& e, std::uint32_t) {
            most = std::max(most, e.feedback().active_voices.load());
        });
        const std::chrono::duration<double> elapsed = std::chrono::steady_clock::now() - begin;
        // Por encima de 0.7 actúa la saturación: debe ser algo excepcional.
        const auto hot = std::count_if(out.begin(), out.end(), [](float v) { return std::abs(v) > 0.7f; });
        const double saturated = 100.0 * static_cast<double>(hot) / static_cast<double>(out.size());
        check(all_finite(out) && peak(out) < 0.98f && saturated < 0.1,
              pads ? "Lienzo lleno: 12 colchones a fondo, techo limpio" : "Lienzo lleno: 12 trazos variados a fondo, techo limpio",
              text("pico %.2f dBFS, saturado el %.3f %%, %d voces, %.1f %% de un nucleo", db(peak(out)), saturated,
                   most, 100.0 * elapsed.count() / 8.0));
        check(most <= static_cast<int>(Engine::kMaxVoices), "  dentro de las 24 voces");
        check_no_clicks(out, "  sin clicks");
    }

    // Para escuchar: los cinco papeles entran uno a uno y al final se agita el gesto.
    auto engine = make_empty_engine();
    const float pans[] = {0.0f, -0.35f, 0.5f, 0.2f, -0.6f};
    const auto out = render(*engine, 28 * 48000, {512}, [&](Engine& e, std::uint32_t frame) {
        const double t = frame / kSampleRate;
        for (int id = 0; id < kStrokePatternCount; ++id) {
            LayerModulation& m = e.modulation(static_cast<std::size_t>(id));
            const float push = t > 20.0 ? static_cast<float>(0.5 - 0.5 * std::cos((t - 20.0) * 1.57)) : 0.0f;
            m.pan = pans[id];
            m.filter_cutoff = 0.35f + 0.5f * push;
            m.reverb_send = 0.15f + 0.4f * push;
            m.expression = 0.55f + 0.4f * push;
            m.tremolo = 0.7f * push;
            m.pitch_wobble = 0.8f * push;
            if (frame == static_cast<std::uint32_t>(id * 187) * kGrid) {
                e.set_layer(static_cast<std::size_t>(id), viola_pattern_layer(id));
            }
        }
        if (t >= 27.0) e.set_playing(false);
    });
    check_unchanged("test_capas", out, 0x5e6de105363baf9au);
    check(write_wav(wav_path, out), "WAV: los cinco patrones, 28 s", wav_path);
}

// --- Instrumentos nuevos: cello, arpa, clarinete y celesta ----------------------------

const char* const kInstrumentNames[] = {"viola", "cello", "arpa", "clarinete", "celesta"};
constexpr int kNewInstruments[] = {1, 2, 3, 4};

// Sin sección, resina, vibrato ni soplo: deja solo la afinación de la síntesis.
std::unique_ptr<IInstrumentVoice> make_voice(Instrument instrument, bool plain = false) {
    BowedStringPreset cello = kCello;
    if (plain) {
        cello.section = plain_viola().section;
        cello.drift_cents = cello.rosin_level = cello.vibrato_cents = cello.grab_cents = 0.0f;
    }
    ClarinetPreset clarinet;
    if (plain) clarinet = {4.6f, 0.0f, 0.0f, 0.0f, 0.0f};
    switch (instrument) {
        case Instrument::Cello: return std::make_unique<BowedStringVoice>(cello);
        case Instrument::Harp: return std::make_unique<HarpVoice>();
        case Instrument::Clarinet: return std::make_unique<ClarinetVoice>(clarinet);
        case Instrument::Celesta: return std::make_unique<CelestaVoice>();
        case Instrument::Viola: break;
    }
    return std::make_unique<BowedStringVoice>(plain ? plain_viola() : kViola);
}

struct NoteRange {
    int low, high;
};
NoteRange note_range(Instrument instrument) {
    switch (instrument) {
        case Instrument::Cello: return {kCello.lowest_midi, kCello.highest_midi};
        case Instrument::Harp: return {HarpVoice::kLowestMidi, HarpVoice::kHighestMidi};
        case Instrument::Clarinet: return {ClarinetVoice::kLowestMidi, ClarinetVoice::kHighestMidi};
        case Instrument::Celesta: return {CelestaVoice::kLowestMidi, CelestaVoice::kHighestMidi};
        case Instrument::Viola: break;
    }
    return {kViola.lowest_midi, kViola.highest_midi};
}

std::vector<float> play_note(IInstrumentVoice& voice, int midi, double seconds, float expression = 0.8f,
                             double sr = kSampleRate, double gate_s = 60.0) {
    voice.prepare(sr);
    voice.start(midi, 0.8f, static_cast<std::uint64_t>(gate_s * sr), 7);
    std::vector<float> out(static_cast<std::size_t>(seconds * sr));
    const std::vector<float> level(out.size(), expression);
    voice.render_add(out.data(), level.data(), static_cast<std::uint32_t>(out.size()));
    return out;
}

// Afinación de un parcial: el más fuerte a menos de un semitono de `expected`, afinado
// por avance de fase con dos separaciones crecientes para no saltarse ciclos.
double partial_error_cents(const std::vector<float>& x, std::size_t from, double expected, double sr) {
    const auto window = static_cast<std::size_t>(0.1 * sr);
    double hz = expected, strongest = 0.0;
    for (int step = -9; step <= 9; ++step) {
        const double candidate = expected * std::exp2(step / 120.0);
        const double level = std::abs(project(x.data() + from, window, candidate, sr, 0.0));
        if (level > strongest) {
            strongest = level;
            hz = candidate;
        }
    }
    for (const double hop_s : {0.005, 0.1}) {
        const auto hop = static_cast<std::size_t>(hop_s * sr);
        const double seconds = static_cast<double>(hop) / sr;
        const auto a = project(x.data() + from, window, hz, sr, 0.0);
        const auto b = project(x.data() + from + hop, window, hz, sr, seconds);
        hz += std::arg(b * std::conj(a)) / (2.0 * std::numbers::pi * seconds);
    }
    return cents(hz, expected);
}

void test_instrument_tuning() {
    for (const int id : kNewInstruments) {
        const auto instrument = static_cast<Instrument>(id);
        const NoteRange range = note_range(instrument);
        double worst = 0.0;
        const auto voice = make_voice(instrument, true);
        for (const double sr : {44100.0, 48000.0, 96000.0}) {
            for (int midi = range.low; midi <= range.high; midi += 5) {
                const auto note = play_note(*voice, midi, 0.32, 0.8f, sr);
                const double error =
                    partial_error_cents(note, static_cast<std::size_t>(0.1 * sr), midi_hz(midi), sr);
                if (std::abs(error) > std::abs(worst)) worst = error;
            }
        }
        check(std::abs(worst) < 0.5, "Afinacion por instrumento, a 44.1, 48 y 96 kHz",
              text("%s, MIDI %d-%d: peor error %+.3f cents (limite 0.5)", kInstrumentNames[id], range.low,
                   range.high, worst));
    }
    const auto harp = make_voice(Instrument::Harp);
    const double control = partial_error_cents(play_note(*harp, 60, 0.32), 4800, midi_hz(60.02), kSampleRate);
    check(std::abs(control + 2.0) < 0.3, "  control: el detector mide un desvio de 2 cents",
          text("%+.3f cents", control));

    // Con vibrato, deriva y agarre, la media de una nota larga sigue en su sitio.
    const auto clarinet = make_voice(Instrument::Clarinet);
    const auto held = play_note(*clarinet, 69, 5.0);
    double sum = 0.0;
    int count = 0;
    for (std::size_t from = 24000; from + 9600 < held.size(); from += 2400, ++count) {
        sum += partial_error_cents(held, from, 440.0, kSampleRate);
    }
    check(std::abs(sum / count) < 1.5, "Afinacion: clarinete con vibrato y deriva, media de 5 s",
          text("%+.2f cents", sum / count));
}

// Nivel de un armónico o parcial, en dB, desde `from_s` y durante 0.1 s.
double partial_db(const std::vector<float>& x, double hz, double from_s, double window_s = 0.1) {
    return db(std::abs(project(x.data() + static_cast<std::size_t>(from_s * kSampleRate),
                               static_cast<std::size_t>(window_s * kSampleRate), hz, kSampleRate, 0.0)));
}

void test_instrument_timbre() {
    // Clarinete: energía de impares frente a pares hasta el armónico 7.
    const auto odd_even = [](int midi) {
        const auto voice = make_voice(Instrument::Clarinet, true);
        const auto x = play_note(*voice, midi, 0.6, 0.6f);
        double odd = 0.0, even = 0.0;
        for (int k = 1; k <= 7; ++k) {
            (k % 2 ? odd : even) += std::pow(10.0, partial_db(x, k * midi_hz(midi), 0.3, 0.2) / 10.0);
        }
        return 10.0 * std::log10(odd / even);
    };
    const double chalumeau = odd_even(55), clarino = odd_even(76);
    check(chalumeau > 18.0 && clarino > 3.0 && clarino < 12.0, "Clarinete: impares dominantes, menos en el clarino",
          text("%+.1f dB en Sol3 (medido +25.7) y %+.1f dB en Mi5 (medido +6.7)", chalumeau, clarino));

    // Arpa: la caída de los armónicos debe ser la medida, alargada en los graves.
    double worst = 1.0;
    for (const int midi : {48, 60, 72}) {
        const auto voice = make_voice(Instrument::Harp);
        const auto x = play_note(*voice, midi, 1.0);
        for (const int k : {1, 3, 5}) {
            const double f0 = midi_hz(midi), hz = k * f0;
            const double scale = HarpVoice::decay_scale(f0);
            const double expected = scale * (kHarpDecayBase + kHarpDecayPerHz * f0) +
                                    0.5 * f0 * std::log1p(scale * kHarpDecayLoss * hz * hz / f0);
            const double measured = (partial_db(x, hz, 0.1) - partial_db(x, hz, 0.5)) / (8.686 * 0.4);
            const double ratio = measured / expected;
            if (std::abs(std::log(ratio)) > std::abs(std::log(worst))) worst = ratio;
        }
    }
    check(worst > 0.9 && worst < 1.1, "Arpa: caida de los armonicos segun lo previsto",
          text("peor razon entre obtenida y prevista: %.2f", worst));

    // Celesta: razones y T60 de los modos fuertes.
    const auto celesta = make_voice(Instrument::Celesta);
    const auto bar = play_note(*celesta, 80, 0.8, 1.0f);
    double detune = 0.0, decay = 1.0;
    for (const int i : {0, 1, 3}) {
        const double hz = midi_hz(80) * kCelestaModes[i].ratio;
        detune = std::max(detune, std::abs(partial_error_cents(bar, 480, hz, kSampleRate)));
        const double t60 = 60.0 * 0.2 / (partial_db(bar, hz, 0.05) - partial_db(bar, hz, 0.25));
        const double ratio = t60 / CelestaVoice::mode_t60(static_cast<std::size_t>(i));
        if (std::abs(std::log(ratio)) > std::abs(std::log(decay))) decay = ratio;
    }
    check(detune < 0.5 && decay > 0.95 && decay < 1.05, "Celesta: modos con las razones medidas y las caidas previstas",
          text("desvio maximo %.3f cents, T60 x%.3f", detune, decay));

    for (const int id : kNewInstruments) {
        const auto instrument = static_cast<Instrument>(id);
        const int midi = instrument == Instrument::Cello ? 43 : instrument == Instrument::Celesta ? 82 : 67;
        const auto voice = make_voice(instrument);
        // En los sostenidos se mide ya pasado el ataque, que tiene su propio ruido.
        const bool sustained = instrument == Instrument::Cello || instrument == Instrument::Clarinet;
        const double from = sustained ? 0.2 : 0.0;
        const double soft = brightness_db(play_note(*voice, midi, 0.6, 0.1f), from, from + 0.4);
        const double hard = brightness_db(play_note(*voice, midi, 0.6, 1.0f), from, from + 0.4);
        check(hard > soft + 2.0, "Expression: abre el timbre",
              text("%s: %.1f -> %.1f dB", kInstrumentNames[id], soft, hard));
    }
}

// Como test_transitions(), para una clase de voz cualquiera.
template <typename Voice>
void check_transitions(const char* name, int midi, bool rings) {
    enum class Action { Release, Steal, HardCut };
    const auto run = [](Voice& voice, std::size_t frames) {
        std::vector<float> out(frames);
        const std::vector<float> level(frames, 0.8f);
        voice.render_add(out.data(), level.data(), static_cast<std::uint32_t>(frames));
        return out;
    };
    double attack = 0.0, ringing = 0.0;
    const auto jump = [&](Action action) {
        double worst = 0.0;
        for (std::size_t at = 9600; at < 10000; at += 23) {
            Voice voice;
            voice.prepare(kSampleRate);
            voice.start(midi, 1.0f, 480000, 1);
            const auto lead = run(voice, at);
            const double level = peak(lead);
            attack = std::max(attack, std::abs(static_cast<double>(lead[0])) / level);
            Voice twin = voice;
            if (action == Action::Release) voice.release();
            if (action == Action::Steal) voice.steal();
            if (action == Action::HardCut) voice.kill();
            const auto a = run(voice, 5 * 48000), b = run(twin, 4800);
            worst = std::max(worst, std::abs(static_cast<double>(a[0]) - b[0]) / level);
            const auto last = std::find_if(a.rbegin(), a.rend(), [](float v) { return v != 0.0f; });
            if (last != a.rend()) worst = std::max(worst, std::abs(static_cast<double>(*last)) / level);
            if (!voice.is_idle()) worst = 1.0; // Debe terminar por sí sola
            if (action == Action::Release) ringing = db(rms(a, 0.04, 0.10) / rms(b, 0.04, 0.10));
        }
        return worst;
    };
    const double release = jump(Action::Release), steal = jump(Action::Steal), cut = jump(Action::HardCut);
    check(release < 0.01 && steal < 0.01 && attack < 0.02 && cut > 0.05,
          "Transiciones: ataque, release y robo sin escalon",
          text("%s: %.2f, %.2f y %.2f %% del pico (control, corte brusco: %.0f %%)", name, 100 * attack,
               100 * release, 100 * steal, 100 * cut));
    if (rings) {
        check(ringing > -6.0, "Release natural: la nota sigue sonando al soltarla",
              text("%s: %.1f dB entre 40 y 100 ms despues", name, ringing));
    }
}

// Ponderación A (IEC 61672) con secciones de primer orden por transformación bilineal.
std::vector<double> a_weighted(const std::vector<float>& x) {
    std::vector<double> y(x.begin(), x.end());
    const auto section = [&](double hz, bool highpass) {
        const double g = std::tan(std::numbers::pi * hz / kSampleRate);
        double state = 0.0;
        for (double& sample : y) {
            const double v = (sample - state) * g / (1.0 + g);
            const double low = v + state;
            state = low + v;
            sample = highpass ? sample - low : low;
        }
    };
    for (const double hz : {20.6, 20.6, 107.7, 737.9}) section(hz, true);
    for (int i = 0; i < 2; ++i) section(12194.0, false);
    for (double& sample : y) sample *= 1.2589; // +2 dB: 0 dB a 1 kHz
    return y;
}

// Nivel A con constante Fast (125 ms): la curva que daría un sonómetro.
std::vector<double> fast_levels(const std::vector<float>& x) {
    std::vector<double> levels;
    double energy = 0.0;
    const double coef = 1.0 - std::exp(-1.0 / (0.125 * kSampleRate));
    std::size_t n = 0;
    for (const double v : a_weighted(x)) {
        energy += coef * (v * v - energy);
        if (++n % 480 == 0) levels.push_back(10.0 * std::log10(energy + 1e-20));
    }
    return levels;
}

double fast_max(const std::vector<float>& x) {
    const auto levels = fast_levels(x);
    return *std::max_element(levels.begin(), levels.end());
}

LayerConfig single_note(Instrument instrument, int midi) {
    LayerConfig layer;
    layer.instrument = instrument;
    layer.pattern = MidiPattern(Mode::AMinor, 64.0);
    layer.register_base = 57; // La fundamental de La menor
    layer.pattern.add({0.0, 1.9, {NoteRef::ChordTone, 0, 0, midi - 57}, 0.7f});
    return layer;
}

void test_loudness() {
    std::vector<float> tone(48000);
    const auto weighting = [&](double hz) {
        for (std::size_t i = 0; i < tone.size(); ++i) {
            tone[i] = static_cast<float>(std::sin(2.0 * std::numbers::pi * hz * static_cast<double>(i) / kSampleRate));
        }
        return fast_max(tone) + 3.01;
    };
    const double at_100 = weighting(100.0), at_1000 = weighting(1000.0), at_4000 = weighting(4000.0);
    check(std::abs(at_1000) < 0.2 && std::abs(at_100 + 19.1) < 0.4 && std::abs(at_4000 - 1.0) < 0.4,
          "  control: ponderacion A", text("100 Hz %.1f, 1 kHz %.1f, 4 kHz %+.1f dB", at_100, at_1000, at_4000));

    // La misma nota escrita (velocidad y expression iguales) en el registro de cada papel.
    const auto level_of = [](Instrument instrument, int low, int high) {
        double sum = 0.0, lowest = 1.0e9, highest = -1.0e9;
        int count = 0;
        for (int midi = low; midi <= high; midi += 2, ++count) {
            auto engine = make_layer_engine(single_note(instrument, midi));
            engine->modulation(0).filter_cutoff = 1.0f;
            const double level = fast_max(channel(render(*engine, 48000, {512}), 0));
            sum += level;
            lowest = std::min(lowest, level);
            highest = std::max(highest, level);
        }
        return std::array{sum / count, lowest, highest};
    };
    const std::array<std::array<int, 2>, kInstrumentCount> registers{
        {{57, 69}, {36, 48}, {57, 77}, {67, 81}, {80, 86}}};
    const double viola = level_of(Instrument::Viola, registers[0][0], registers[0][1])[0];
    std::printf("[INFO] Nivel A de la viola: %.1f dB\n", viola);
    for (const int id : kNewInstruments) {
        const auto& r = registers[static_cast<std::size_t>(id)];
        const auto [mean, low, high] = level_of(static_cast<Instrument>(id), r[0], r[1]);
        // La celesta va 3 dB por debajo: es un brillo sobre la mezcla, no un solista.
        const double wanted = static_cast<Instrument>(id) == Instrument::Celesta ? -3.0 : 0.0;
        check(std::abs(mean - viola - wanted) < 1.0, "Volumen percibido: el previsto respecto a la viola (+-1 dB A)",
              text("%s: %+.1f dB (previsto %+.0f); de %+.1f a %+.1f segun la nota", kInstrumentNames[id], mean - viola, wanted,
                   low - viola, high - viola));
    }
}

// --- Los cinco papeles juntos ---------------------------------------------------------------

constexpr float kEnsemblePans[] = {0.0f, -0.35f, 0.45f, 0.2f, -0.6f};

// Dos vueltas de la progresión: la primera contenida y la segunda, con más expresión.
void ensemble_session(Engine& engine, std::uint32_t frame) {
    const double t = frame / kSampleRate;
    const auto swell = static_cast<float>(0.5 - 0.5 * std::cos(std::numbers::pi * std::clamp((t - 7.0) / 5.0, 0.0, 1.0)));
    for (int role = 0; role < kStrokePatternCount; ++role) {
        LayerModulation& m = engine.modulation(static_cast<std::size_t>(role));
        m.pan = kEnsemblePans[role];
        m.expression = 0.60f + 0.30f * swell;
        m.filter_cutoff = 0.80f + 0.20f * swell;
        m.reverb_send = 0.22f;
        if (frame == 0) engine.set_layer(static_cast<std::size_t>(role), role_layer(role));
    }
    if (t >= 16.0) engine.set_playing(false);
}

// Una ventana con un ataque de arpa o celesta tiene un pico legítimo: se excluye.
ClickReport worst_click_between_onsets(const std::vector<float>& x, const LayerConfig& layer, double playing_s,
                                       double beat_s = 0.5) {
    std::vector<float> quiet = x;
    double worst_ratio = 0.0, at = 0.0;
    std::vector<double> onsets;
    for (double loop = 0.0; beat_s * loop < playing_s; loop += layer.pattern.length_beats()) {
        for (std::size_t i = 0; i < layer.pattern.size(); ++i) onsets.push_back(beat_s * (loop + layer.pattern[i].start_beat));
    }
    std::sort(onsets.begin(), onsets.end());
    onsets.push_back(static_cast<double>(x.size()) / kSampleRate);
    for (std::size_t i = 0; i + 1 < onsets.size(); ++i) {
        const auto from = static_cast<std::size_t>((onsets[i] + 0.030) * kSampleRate);
        const auto to = static_cast<std::size_t>((onsets[i + 1] - 0.002) * kSampleRate);
        if (to <= from + 4800 || to > x.size()) continue;
        const std::vector<float> piece(x.begin() + static_cast<std::ptrdiff_t>(from), x.begin() + static_cast<std::ptrdiff_t>(to));
        const ClickReport report = worst_click(piece, kSampleRate);
        if (report.ratio > worst_ratio) {
            worst_ratio = report.ratio;
            at = onsets[i] + 0.030 + report.seconds;
        }
    }
    return {worst_ratio, at};
}

void test_solo_renders(const std::string& folder) {
    const char* const files[] = {"test_cello.wav", nullptr, "test_harp.wav", "test_clarinet.wav", "test_celesta.wav"};
    for (int role = 0; role < kStrokePatternCount; ++role) {
        if (!files[role]) continue; // La viola ya tiene su WAV
        const LayerConfig layer = role_layer(role);
        const char* const name = kInstrumentNames[static_cast<std::size_t>(layer.instrument)];
        auto engine = make_empty_engine();
        const auto out = render(*engine, 18 * 48000, {512}, [&](Engine& e, std::uint32_t frame) {
            const double t = frame / kSampleRate;
            // Expression en olas de 4 s, cada vez mayores: enseña todo el rango del timbre.
            e.modulation(0).expression = static_cast<float>(0.60 + (t < 8.0 ? 0.15 : 0.35) * std::sin(t * std::numbers::pi / 2.0));
            e.modulation(0).filter_cutoff = 1.0f;
            e.modulation(0).reverb_send = 0.20f;
            if (frame == 0) e.set_layer(0, layer);
            if (t >= 16.0) e.set_playing(false);
        });
        const auto left = channel(out, 0);
        const ClickReport click = worst_click_between_onsets(left, layer, 16.0);
        check(all_finite(out) && peak(out) < 0.98f && peak(out) > 0.02f && click.ratio < kClickThreshold,
              "Solo: sin NaN, clipping ni clicks",
              text("%s: pico %.1f dBFS, peor ratio %.2f en %.2f s", name, db(peak(out)), click.ratio, click.seconds));
        check(write_wav(folder + files[role], out), "WAV: 18 s", folder + files[role]);
    }
    // Control: el mismo detector, con un escalón en mitad de una nota de cello.
    auto engine = make_empty_engine();
    engine->set_layer(0, role_layer(0));
    auto damaged = channel(render(*engine, 3 * 48000, {512}), 0);
    for (std::size_t i = 40000; i < damaged.size(); ++i) damaged[i] += 0.03f;
    const ClickReport control = worst_click_between_onsets(damaged, role_layer(0), 3.0);
    check(control.ratio > kClickThreshold && std::abs(control.seconds - 0.833) < 0.02,
          "  control: el detector encuentra un escalon de 0.03", text("ratio %.1f en %.2f s", control.ratio, control.seconds));
}

void test_ensemble(const std::string& folder) {
    constexpr std::uint32_t kFrames = 19 * 48000;
    const auto run = [](const std::vector<std::uint32_t>& blocks) {
        return render(*make_empty_engine(), kFrames, blocks, ensemble_session);
    };
    int most = 0;
    const auto begin = std::chrono::steady_clock::now();
    const auto reference = render(*make_empty_engine(), kFrames, {512}, [&](Engine& e, std::uint32_t frame) {
        ensemble_session(e, frame);
        most = std::max(most, e.feedback().active_voices.load());
    });
    const std::chrono::duration<double> elapsed = std::chrono::steady_clock::now() - begin;
    const auto differing = [&](const std::vector<float>& other) {
        std::size_t count = 0;
        for (std::size_t i = 0; i < other.size(); ++i) count += other[i] != reference[i];
        return count;
    };
    const std::size_t by_64 = differing(run({64})), irregular = differing(run({1, 37, 211, 480, 7, 128}));
    check(by_64 == 0 && irregular == 0, "Conjunto: identico bit a bit con bloques de 64, 512 e irregulares",
          text("%zu y %zu muestras distintas", by_64, irregular));
    const auto hot = std::count_if(reference.begin(), reference.end(), [](float v) { return std::abs(v) > 0.7f; });
    check(all_finite(reference) && peak(reference) < 0.98f && hot == 0, "Conjunto: sin NaN, clipping ni saturacion",
          text("pico %.1f dBFS, %d voces, %.1f %% de un nucleo", db(peak(reference)), most, 100.0 * elapsed.count() / 19.0));
    check(most <= static_cast<int>(Engine::kMaxVoices), "Conjunto: dentro de las 24 voces");
    check_unchanged("test_ensemble_5", reference, 0x241eb658f4c7cd34u);
    check(write_wav(folder + "test_ensemble_5.wav", reference), "WAV: los cinco instrumentos, 19 s", folder + "test_ensemble_5.wav");

    // Equilibrio de la mezcla: nivel A que cada papel supera el 10 % del tiempo.
    for (int role = 0; role < kStrokePatternCount; ++role) {
        const LayerConfig layer = role_layer(role);
        auto engine = make_layer_engine(layer);
        engine->modulation(0).filter_cutoff = 0.9f;
        int voices = 0;
        auto levels = fast_levels(channel(render(*engine, 8 * 48000, {512}, [&](Engine& e, std::uint32_t) {
            voices = std::max(voices, e.feedback().active_voices.load());
        }), 0));
        std::sort(levels.begin(), levels.end());
        std::printf("[INFO] Papel %d (%s): LA10 %.1f dB, hasta %d voces\n", role, kInstrumentNames[static_cast<std::size_t>(layer.instrument)],
                    levels[levels.size() * 9 / 10], voices);
    }
}

// Altas, bajas y cambios de instrumento sobre el mismo slot, con todo en movimiento.
void test_mixed_layers() {
    const auto session = [](Engine& engine, std::uint32_t frame) {
        busy_session(engine, frame);
        const std::uint32_t step = frame / kGrid;
        if (step < 12) engine.set_layer(step, role_layer(static_cast<int>(step) % kStrokePatternCount));
        if (step >= 60 && step % 23 == 0) engine.set_layer((step / 23) % 12, role_layer(static_cast<int>(step / 23) % 5));
    };
    int most = 0;
    const auto begin = std::chrono::steady_clock::now();
    const auto reference = render(*make_empty_engine(), kRenderFrames, {512}, [&](Engine& e, std::uint32_t frame) {
        session(e, frame);
        most = std::max(most, e.feedback().active_voices.load());
    });
    const std::chrono::duration<double> elapsed = std::chrono::steady_clock::now() - begin;
    const auto other = render(*make_empty_engine(), kRenderFrames, {64}, session);
    check(other == reference, "Mezcla: 12 capas de instrumentos distintos, identico con bloques de 64 y 512");
    check(all_finite(reference) && peak(reference) < 1.0f && most <= static_cast<int>(Engine::kMaxVoices),
          "Mezcla: sin NaN ni clipping y dentro de las 24 voces",
          text("pico %.1f dBFS, %d voces, %.1f %% de un nucleo", db(peak(reference)), most, 100.0 * elapsed.count() / 8.0));

    // Cambiar de instrumento equivale a empezar de cero: no queda nada del anterior.
    const auto after_swap = [](Instrument first) {
        auto engine = make_empty_engine();
        engine->modulation(0).reverb_send = 0.0f;
        LayerConfig before = role_layer(1);
        before.instrument = first;
        engine->set_layer(0, before);
        render(*engine, 24000, {512});
        engine->clear_layer(0);
        return peak(channel(render(*engine, 48000, {512}), 0)) > 0.0f
                   ? peak(render(*engine, 4800, {512}))
                   : 1.0f;
    };
    float residue = 0.0f;
    for (int i = 0; i < kInstrumentCount; ++i) residue = std::max(residue, after_swap(static_cast<Instrument>(i)));
    check(residue == 0.0f, "Mezcla: una capa borrada no deja restos, sea cual sea su instrumento", text("%.6f", residue));
}

// El lienzo lleno: 12 trazos repartidos entre los cinco instrumentos, todos a fondo. Con
// una escena, el reparto es el que más voces pide de los que admite layer_pool.gd.
void test_full_ensemble(const Scene* scene = nullptr) {
    constexpr int kHeaviest[] = {1, 1, 2, 2, 4, 0, 3, 1, 2, 4, 0, 3};
    const auto role_of = [&](std::size_t l) { return scene ? kHeaviest[l] : static_cast<int>(l) % kStrokePatternCount; };
    const double beat_s = scene ? 60.0 / scene->bpm : 0.5;
    // Una vuelta entera, si no pasa de 16 s.
    const auto listen_frames = scene ? static_cast<std::uint32_t>(std::min(16.0, beat_s * scene->harmony.length_beats()) * kSampleRate) : kRenderFrames;
    const auto fill = [&](Engine& engine) {
        if (scene) engine.set_scene(*scene);
        for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
            engine.set_layer(l, role_layer(role_of(l)));
            LayerModulation& m = engine.modulation(l);
            m.filter_cutoff = 1.0f;
            m.reverb_send = 0.75f;
            m.expression = 1.0f;
            m.tremolo = 0.5f;
            m.pitch_wobble = 0.5f;
            m.pan = static_cast<float>(l) / 5.5f - 1.0f;
        }
    };
    auto engine = make_empty_engine();
    fill(*engine);
    int most = 0;
    const auto begin = std::chrono::steady_clock::now();
    const auto out = render(*engine, 2 * kRenderFrames, {256}, [&](Engine& e, std::uint32_t) {
        most = std::max(most, e.feedback().active_voices.load());
    });
    const std::chrono::duration<double> elapsed = std::chrono::steady_clock::now() - begin;
    const auto hot = std::count_if(out.begin(), out.end(), [](float v) { return std::abs(v) > 0.7f; });
    const double saturated = 100.0 * static_cast<double>(hot) / static_cast<double>(out.size());
    check(all_finite(out) && peak(out) < 0.98f && saturated < 0.1,
          "Lienzo lleno: 12 trazos con los cinco instrumentos a fondo, techo limpio",
          text("pico %.2f dBFS, saturado el %.3f %%, %.1f %% de un nucleo", db(peak(out)), saturated,
               100.0 * elapsed.count() / 16.0));
    if (scene) {
        check(most <= static_cast<int>(Engine::kMaxVoices), "  dentro de las 24 voces", text("%d", most));
    } else {
        check(most == static_cast<int>(Engine::kMaxVoices), "  llega al tope de 24 voces sin pasarlo", text("%d", most));
    }

    // Robo de voces: cada capa, oída a través de la mezcla llena, debe conservar el nivel
    // que tiene sola y no dar chasquidos. Una nota perdida o cortada deja un hueco. Las
    // capas 7-11 son las últimas en pedir voz y cubren los cinco instrumentos.
    constexpr std::size_t kWindow = 2400; // 50 ms
    for (std::size_t target = 7; target < Engine::kMaxLayers; ++target) {
        const int role = role_of(target);
        const LayerConfig layer = scene ? scene->parts[static_cast<std::size_t>(role)] : role_layer(role);
        // Las `companions` primeras capas ocupan voz, pero en silencio.
        const auto listen = [&](std::size_t companions) {
            auto e = make_empty_engine();
            if (scene) e->set_scene(*scene);
            for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
                if (l < companions || l == target) e->set_layer(l, role_layer(role_of(l)));
                LayerModulation& m = e->modulation(l);
                m.filter_cutoff = 1.0f;
                m.reverb_send = 0.0f;
                m.expression = l == target ? 0.7f : 0.0f;
            }
            return channel(render(*e, listen_frames, {512}), 0);
        };
        const auto levels = [](const std::vector<float>& x) {
            std::vector<double> result;
            for (std::size_t at = 0; at + kWindow <= x.size(); at += kWindow) {
                double sum = 0.0;
                for (std::size_t i = at; i < at + kWindow; ++i) sum += static_cast<double>(x[i]) * x[i];
                result.push_back(10.0 * std::log10(sum / kWindow + 1e-12));
            }
            return result;
        };
        // Los intérpretes de una sección baten entre sí, distinto en cada toma: cuenta lo
        // más bajo que llega sola en cuatro tomas, todas lejos del tope de voces.
        auto alone = levels(listen(0));
        for (const std::size_t companions : {1u, 2u, 3u}) {
            const auto take = levels(listen(companions));
            for (std::size_t i = 0; i < alone.size(); ++i) alone[i] = std::min(alone[i], take[i]);
        }
        const auto crowded = listen(Engine::kMaxLayers);
        const auto mixed = levels(crowded);
        const double loudest = *std::max_element(alone.begin(), alone.end());
        // En las escenas el canto respira en cada compás, justo cuando atacan las demás capas:
        // la cola de una nota que ya se ha soltado también puede cederse.
        const auto held = [&](std::size_t window) {
            if (!scene || layer.instrument != Instrument::Clarinet) return true;
            const double beat = std::fmod(0.05 * static_cast<double>(window) / beat_s, layer.pattern.length_beats());
            for (std::size_t i = 0; i < layer.pattern.size(); ++i) {
                const PatternEvent& event = layer.pattern[i];
                if (event.start_beat < beat + 0.05 / beat_s && beat < event.start_beat + event.duration_beat) return true;
            }
            return false;
        };
        double worst = 0.0, at = 0.0;
        for (std::size_t i = 0; i < alone.size(); ++i) {
            if (alone[i] < loudest - 20.0) continue; // Una cola ya débil sí puede cederse
            if (!held(i)) continue;
            if (alone[i] - mixed[i] > worst) {
                worst = alone[i] - mixed[i];
                at = 0.05 * static_cast<double>(i);
            }
        }
        const char* const name = kInstrumentNames[static_cast<std::size_t>(layer.instrument)];
        check(worst < 6.0, "Robo de voces: ninguna nota se pierde en el lienzo lleno",
              text("%s: cae %.1f dB como mucho, en %.2f s (limite 6)", name, worst, at));
        // En arpa y celesta el propio ataque es un pico legítimo; se miran los robos que
        // provocan las demás capas entre sus notas.
        const bool plucked = layer.instrument == Instrument::Harp || layer.instrument == Instrument::Celesta;
        const ClickReport click = plucked ? worst_click_between_onsets(crowded, layer, listen_frames / kSampleRate, beat_s) : worst_click(crowded, kSampleRate);
        check(click.ratio < kClickThreshold, "  y sin clicks", text("%s: peor ratio %.2f en %.2f s", name, click.ratio, click.seconds));
    }
}

// --- Escenas ----------------------------------------------------------------------------------

constexpr int kNaturals[] = {0, 2, 4, 5, 7, 9, 11};

int pitch_of(const LayerConfig& part, const HarmonyEngine& harmony, const PatternEvent& event) {
    return resolve_note(event.note, harmony.chord_at(event.start_beat), part.register_base);
}

bool chord_has(const Chord& chord, int midi) {
    for (int i = 0; i < chord.tone_count; ++i) {
        const int step = chord.tones[static_cast<std::size_t>(i)];
        if ((midi - chord.root_pc - chord.scale[static_cast<std::size_t>(step)]) % 12 == 0) return true;
    }
    return false;
}

void test_make_chord() {
    // Con la tonalidad de La menor salen, sin escribirlas, las escalas de Brasas.
    bool same = true;
    const std::vector<int> spelled[] = {{9, 0, 4}, {5, 9, 0}, {2, 5, 9}, {4, 8, 11}};
    for (std::size_t i = 0; i < 4; ++i) {
        const Chord& expected = HarmonyEngine::kAMinorProgression[i].chord;
        const auto chord = make_chord(expected.root_pc, expected.root_pc, spelled[i], kNaturals);
        same &= chord && chord->scale == expected.scale && chord->tone_count == 3 && chord->bass == 0;
    }
    check(same, "Acordes: Am, F, Dm y E reciben las mismas escalas que Brasas");

    // Cada nota pedida está, el bajo es el escrito y no se añade ninguna.
    const std::vector<std::vector<int>> shapes = {{0, 5, 7}, {0, 2, 7}, {0, 4, 7, 2}, {0, 3, 7, 10, 2}, {0, 4, 7, 10, 1},
                                                  {0, 4, 7, 11, 2, 6}, {0, 3, 6, 9}, {0, 4, 8, 10, 3}, {0, 5, 10, 2, 9}, {0, 1, 2}, {0, 7}};
    bool exact = true;
    for (int root = 0; root < 12; ++root) {
        for (const auto& shape : shapes) {
            for (const int bass : shape) {
                std::vector<int> tones;
                for (const int interval : shape) tones.push_back((root + interval) % 12);
                const auto chord = make_chord(root, (root + bass) % 12, tones, kNaturals);
                exact &= chord && chord->tone_count == static_cast<int>(shape.size()) && chord->scale[static_cast<std::size_t>(chord->bass)] == bass &&
                         std::adjacent_find(chord->scale.begin(), chord->scale.end(), std::greater_equal<>()) == chord->scale.end();
                for (const int tone : tones) exact &= chord && chord_has(*chord, tone + 60);
            }
        }
    }
    check(exact, "Acordes: sus, novenas, alterados y bajos invertidos, en las 12 fundamentales");
    const std::vector<int> eight = {0, 1, 2, 3, 4, 5, 6, 7}, outside = {0, 12};
    check(!make_chord(0, 0, eight, kNaturals) && !make_chord(0, 0, {}, kNaturals) && !make_chord(0, 0, outside, kNaturals),
          "Acordes: rechaza mas de 7 notas, ninguna o una fuera de rango");
}

// Reglas del reparto, comprobadas nota a nota sobre lo que ha escrito el arreglador.
// `second`: es una sección B, que puede no llenar las voces que la A le da a la viola.
void check_parts(const char* name, const Scene& scene, bool second = false) {
    const HarmonyEngine& harmony = scene.harmony;
    const double length = harmony.length_beats();
    constexpr double kTick = 1.0 / 64.0;
    int foreign = 0, wrong_bass = 0, doubled = 0, out_of_range = 0, incomplete = 0, most_pad = 0, leaps = 0;
    double motion = 0.0;
    int moves = 0;
    for (std::size_t role = 0; role < scene.parts.size(); ++role) {
        const LayerConfig& part = scene.parts[role];
        const NoteRange range = note_range(part.instrument);
        for (std::size_t i = 0; i < part.pattern.size(); ++i) {
            const PatternEvent& event = part.pattern[i];
            const int midi = pitch_of(part, harmony, event);
            out_of_range += midi < range.low || midi > range.high || event.start_beat + event.duration_beat > length;
            const Chord& first = harmony.chord_at(event.start_beat);
            const bool passing = role == 3 && event.duration_beat <= 0.5; // Corchea de paso, dentro de la escala
            for (double beat = event.start_beat; beat < event.start_beat + event.duration_beat; beat += kTick) {
                const Chord& now = harmony.chord_at(beat);
                if (!chord_has(now, midi) && !(passing && &now == &first)) {
                    ++foreign;
                    break;
                }
            }
            if (role == 0) wrong_bass += (midi - first.root_pc - first.scale[static_cast<std::size_t>(first.bass)]) % 12 != 0;
        }
    }
    // Viola: lo que suena en cada momento, y cuánto se mueve de un acorde al siguiente.
    const auto sounding = [&](std::size_t role, double beat) {
        std::multiset<int> notes;
        const LayerConfig& part = scene.parts[role];
        for (std::size_t i = 0; i < part.pattern.size(); ++i) {
            const PatternEvent& event = part.pattern[i];
            if (event.start_beat <= beat && beat < event.start_beat + event.duration_beat) notes.insert(pitch_of(part, harmony, event));
        }
        return notes;
    };
    std::vector<int> before;
    const Chord* previous = nullptr;
    std::string voicings;
    for (double beat = 0.0; beat < length; beat += 0.5) {
        const Chord& chord = harmony.chord_at(beat);
        const auto pad = sounding(1, beat + 0.1);
        most_pad = std::max(most_pad, static_cast<int>(pad.size()));
        if (&chord == previous) continue;
        previous = &chord;
        const std::vector<int> now(pad.begin(), pad.end());
        voicings += "  ";
        for (const int n : now) voicings += text("%d ", n);
        if (now.size() == before.size()) {
            for (std::size_t i = 0; i < now.size(); ++i) {
                motion += std::abs(now[i] - before[i]);
                leaps += std::abs(now[i] - before[i]) > 5;
                ++moves;
            }
        }
        before = now;
        // Arpa y celesta, juntas, dicen el acorde completo; en uno corto, el arpa toca cuatro notas.
        double beats = 0.0;
        while (beat + beats < length && &harmony.chord_at(beat + beats) == &chord) beats += 0.5;
        std::set<int> heard;
        for (std::size_t i = 0; i < scene.parts[2].pattern.size(); ++i) {
            const PatternEvent& event = scene.parts[2].pattern[i];
            if (event.start_beat >= beat && event.start_beat < beat + beats) heard.insert(pitch_of(scene.parts[2], harmony, event) % 12);
        }
        const int room = beats >= 4.0 ? 7 : static_cast<int>(std::min(4.0, 2.0 * beats));
        const bool split = std::floor(beat / 4.0) != std::floor((beat + beats - 0.5) / 4.0); // Lo parte la barra
        if (!split || beats >= 4.0) incomplete += static_cast<int>(heard.size()) < std::min(chord.tone_count, room);
        const int bass = (chord.root_pc + chord.scale[static_cast<std::size_t>(chord.bass)]) % 12;
        for (const int n : now) doubled += chord.tone_count > 1 && n % 12 == bass;
    }
    check(foreign == 0, "Arreglo: ninguna nota se mantiene sobre un acorde ajeno", text("%s: %d", name, foreign));
    check(wrong_bass == 0 && out_of_range == 0 && incomplete == 0, "  bajo real, registros y acorde completo en el arpa",
          text("%d, %d y %d fallos", wrong_bass, out_of_range, incomplete));
    check(most_pad >= 1 && most_pad <= 3 && (second ? most_pad <= scene.parts[1].max_polyphony : most_pad == scene.parts[1].max_polyphony) && doubled == 0 && leaps == 0 && (moves == 0 || motion / moves <= 3.0),
          "  viola: 3 voces como mucho, sin doblar el bajo y con poco movimiento",
          text("%d voces, %.2f semitonos por cambio, %d saltos de mas de 5:%s", most_pad, moves ? motion / moves : 0.0, leaps, voicings.c_str()));
    const auto line = [&](std::size_t role) {
        std::string notes;
        for (std::size_t i = 0; i < scene.parts[role].pattern.size() && notes.size() < 200; ++i) {
            const int midi = pitch_of(scene.parts[role], harmony, scene.parts[role].pattern[i]);
            notes += text("%d%s", midi, chord_has(harmony.chord_at(scene.parts[role].pattern[i].start_beat), midi) ? " " : "' ");
        }
        return notes;
    };
    std::printf("[INFO] %s: bajo %s\n[INFO] %s: canto %s\n", name, line(0).c_str(), name, line(3).c_str());
}

// Progresión inventada: el mismo acorde cada `jump` semitonos, con el bajo en cada inversión.
SceneSpec invented_scene(std::size_t count, double beats, const std::vector<int>& shape, int jump) {
    SceneSpec spec{"prueba", Mode::CMajor, 120.0, {}};
    for (std::size_t i = 0; i < count; ++i) {
        const int root = static_cast<int>(i) * jump % 12;
        std::vector<int> tones;
        for (const int interval : shape) tones.push_back((root + interval) % 12);
        spec.steps.push_back({*make_chord(root, tones[i % tones.size()], tones, kNaturals), beats});
    }
    return spec;
}
// Lo más denso que se espera importar: 16 acordes de 6 notas, uno cada 2 beats.
SceneSpec dense_scene() { return invented_scene(16, 2.0, {0, 4, 7, 10, 2, 9}, 5); }

void test_arranger() {
    std::set<double> tempos;
    std::set<int> roots;
    for (int id = 0; id < kOwnSceneCount; ++id) {
        const auto spec = own_scene_spec(id);
        const auto scene = own_scene(id);
        check(spec && scene && scene->harmony.length_beats() == (id == 1 ? 32.0 : 16.0), "Escenas propias: se construyen", kOwnSceneNames[id]);
        if (!spec || !scene) continue;
        tempos.insert(scene->bpm);
        roots.insert(spec->steps.front().chord.root_pc);
        if (id > 0) check_parts(kOwnSceneNames[id], *scene);
    }
    check(tempos.size() == 5 && roots.size() == 5, "Escenas propias: cinco tempos y cinco tonicas distintas");

    // Progresiones hostiles, inventadas: acordes de 2 beats y 6 notas, díadas, saltos de tritono
    // y el máximo que cabe.
    const auto build = invented_scene;
    std::string error;
    const auto dense = arrange_scene(dense_scene(), error);
    const auto thin = arrange_scene(build(4, 4.0, {0, 7}, 6), error);
    const auto longest = arrange_scene(build(16, 4.0, {0, 3, 7, 10, 2, 5, 9}, 7), error);
    const auto slow = arrange_scene(build(2, 8.0, {0, 4, 7}, 7), error);
    const auto uneven = arrange_scene(build(8, 1.5, {0, 3, 7}, 5), error);
    check(dense && thin && longest && slow && uneven, "Arreglo: acepta progresiones extremas", error);
    if (dense) check_parts("16 acordes de 6 notas", *dense);
    if (thin) check_parts("diadas a tritono", *thin);
    if (longest) check_parts("16 compases de 7 notas", *longest);
    if (slow) check_parts("acordes de 8 beats", *slow);
    if (uneven) check_parts("acordes de beat y medio", *uneven);
    // Un acorde de dos notas en medio no deja a la viola con una voz en toda la escena.
    SceneSpec mixed = build(4, 4.0, {0, 4, 7}, 5);
    const std::vector<int> pair = {5, 9};
    mixed.steps[2].chord = *make_chord(5, 9, pair, kNaturals);
    const auto poor = arrange_scene(mixed, error);
    if (poor) check_parts("triadas con una diada", *poor);
    check(poor && poor->parts[1].max_polyphony == 2, "Arreglo: un acorde pobre no empobrece a los demas");
    const auto rejects = [&](SceneSpec spec) {
        error.clear();
        return !arrange_scene(spec, error) && !error.empty();
    };
    SceneSpec bad_tempo = build(4, 4.0, {0, 4, 7}, 5);
    bad_tempo.bpm = std::nan("");
    check(rejects(build(17, 2.0, {0, 4, 7}, 5)) && rejects(build(3, 1.0, {0, 4, 7}, 5)) && rejects(build(4, 0.3, {0, 4, 7}, 5)) &&
              rejects(build(16, 8.0, {0, 4, 7}, 5)) && rejects(build(0, 4.0, {0}, 1)) && rejects(bad_tempo),
          "Arreglo: rechaza con un motivo lo que no cabe");
}

void test_scene_file() {
    std::string error;
    const auto spec = parse_scene("chroma-scene 1\r\n# prueba\r\nname Uno dos\r\nmode CMajor\r\nbpm 72.5\r\n"
                                  "chord 2 0 4 0 4 7 11\r\nchord 2 7 7 7 0 2\r\n", error);
    check(spec && spec->name == "Uno dos" && spec->mode == Mode::CMajor && spec->bpm == 72.5 && spec->steps.size() == 2 &&
              spec->steps[0].beats == 2.0 && spec->steps[0].chord.tone_count == 4 && spec->steps[0].chord.bass == 2 && arrange_scene(*spec, error),
          "Archivo de escena: se lee y se puede tocar", error);
    bool rejected = true;
    for (const char* text : {"", "otra cosa", "chroma-scene 2\nchord 4 0 0 0", "chroma-scene 1\nbpm 90", "chroma-scene 1\nchord 4 0 0",
                             "chroma-scene 1\nchord 4 0 0 0 cuatro", "chroma-scene 1\nchord 4 99 0 0", "chroma-scene 1\nbpm mucho\nchord 4 0 0 0",
                             "chroma-scene 1\nchord 4 0 0 0 1 2 3 4 5 6 7", "chroma-scene 1\nsorpresa 3\nchord 4 0 0 0"}) {
        rejected &= !parse_scene(text, error);
    }
    check(rejected, "Archivo de escena: rechaza lo que no entiende");
}

// Los cinco instrumentos con el gesto de test_ensemble_5: contenidos y, luego, con más expresión.
void scene_session(Engine& engine, std::uint32_t frame, double playing_s) {
    const double t = frame / kSampleRate;
    const auto swell = static_cast<float>(0.5 - 0.5 * std::cos(std::numbers::pi * std::clamp((t - 0.4 * playing_s) / 5.0, 0.0, 1.0)));
    for (int role = 0; role < kRoleCount; ++role) {
        LayerModulation& m = engine.modulation(static_cast<std::size_t>(role));
        m.pan = kEnsemblePans[role];
        m.expression = 0.60f + 0.30f * swell;
        m.filter_cutoff = 0.80f + 0.20f * swell;
        m.reverb_send = 0.22f;
        if (frame == 0) engine.set_layer(static_cast<std::size_t>(role), role_layer(role));
    }
    if (t >= playing_s) engine.set_playing(false);
}

void render_scene(const char* name, const Scene& scene, const std::string& wav_path) {
    const double loop_s = scene.harmony.length_beats() * 60.0 / scene.bpm;
    const double playing_s = loop_s * std::ceil(15.0 / loop_s);
    const auto frames = static_cast<std::uint32_t>((playing_s + 3.0) * kSampleRate);
    int most = 0;
    const auto run = [&](const std::vector<std::uint32_t>& blocks) {
        auto engine = make_empty_engine();
        engine->set_scene(scene);
        return render(*engine, frames, blocks, [&](Engine& e, std::uint32_t frame) {
            scene_session(e, frame, playing_s);
            most = std::max(most, e.feedback().active_voices.load());
        });
    };
    const auto out = run({512});
    const auto hot = std::count_if(out.begin(), out.end(), [](float v) { return std::abs(v) > 0.7f; });
    check(all_finite(out) && peak(out) < 0.98f && peak(out) > 0.05f && hot * 100'000 < static_cast<std::ptrdiff_t>(out.size()) && most <= static_cast<int>(Engine::kMaxVoices),
          "Escena: sin NaN ni clipping, menos del 0.001 % saturado y dentro de las 24 voces",
          text("%s: pico %.1f dBFS, RMS %.1f dBFS, %d muestras saturadas, %d voces", name, db(peak(out)), db(rms(channel(out, 0), 0.0, playing_s)), static_cast<int>(hot), most));
    check(run({1, 37, 211, 480, 7, 128}) == out, "  identica bit a bit con bloques irregulares");
    check(write_wav(wav_path, out), "  WAV", wav_path);
}

void test_scene_changes(const std::string& folder) {
    const Scene embers = *own_scene(0), tide = *own_scene(3), mist = *own_scene(2);

    // Elegir Brasas a mano equivale a no elegir nada.
    auto engine = make_empty_engine();
    engine->set_scene(embers);
    check_unchanged("Brasas elegida como escena", render(*engine, 19 * 48000, {512}, ensemble_session), 0x241eb658f4c7cd34u);

    // De Marea (108) a Bruma (60): se pide a mitad del sexto compás y entra en el séptimo.
    constexpr double kAsk = 23.0 * 60.0 / 108.0, kChange = 24.0 * 60.0 / 108.0, kPlaying = kChange + 16.0;
    constexpr std::uint32_t kFrames = static_cast<std::uint32_t>((kPlaying + 4.0) * 48000.0);
    double worst_beat = 0.0;
    const auto session = [&](Engine& e, std::uint32_t frame, bool ask) {
        scene_session(e, frame, kPlaying);
        if (ask && frame == static_cast<std::uint32_t>(kAsk * kSampleRate / kGrid) * kGrid) {
            g_count_memory = true;
            e.set_scene(mist);
            g_count_memory = false;
        }
    };
    const auto start = [&] {
        auto e = make_empty_engine();
        e->set_scene(tide);
        return e;
    };
    const auto out = render(*start(), kFrames, {512}, [&](Engine& e, std::uint32_t frame) {
        const double t = frame / kSampleRate;
        if (t < kPlaying) {
            const double expected = t < kChange ? t * 1.8 : 24.0 + (t - kChange);
            worst_beat = std::max(worst_beat, std::abs(e.feedback().beat_position.load() - expected));
        }
        session(e, frame, true);
    });
    check(worst_beat < 1e-4, "Cambio de escena: el tempo cambia en la frontera del compas, sin saltos del reloj",
          text("desvio maximo %.6f beats", worst_beat));
    check(render(*start(), kFrames, {1, 37, 211, 480, 7, 128}, [&](Engine& e, std::uint32_t f) { session(e, f, true); }) == out,
          "  identico bit a bit con bloques irregulares");
    check(all_finite(out) && peak(out) < 0.98f, "  sin NaN ni clipping", text("pico %.1f dBFS", db(peak(out))));
    check(write_wav(folder + "test_scene_transition.wav", out), "WAV: de Marea a Bruma", folder + "test_scene_transition.wav");
    const auto kept = render(*start(), static_cast<std::uint32_t>(kChange * kSampleRate) - 64, {512}, [&](Engine& e, std::uint32_t f) { session(e, f, false); });
    check(std::equal(kept.begin(), kept.end(), out.begin()), "  hasta la frontera, nada cambia");

    // Instrumento a instrumento: ni clicks al soltar, ni notas del acorde anterior pasados 0.3 s.
    // Para oír solo los restos, otra toma cambia a una escena que tarda tres compases en empezar.
    Scene hush = mist;
    for (LayerConfig& part : hush.parts) {
        part.pattern = MidiPattern(Mode::AMinor, 16.0);
        part.pattern.add({12.0, 1.0, {}, 0.5f});
    }
    const auto change_frame = static_cast<std::size_t>(kChange * kSampleRate + 0.5);
    for (std::size_t role = 0; role < kRoleCount; ++role) {
        const auto play = [&](const Scene& target) {
            auto e = start();
            e->modulation(0).reverb_send = 0.0f;
            e->modulation(0).filter_cutoff = 1.0f;
            e->set_layer(0, role_layer(static_cast<int>(role)));
            return channel(render(*e, static_cast<std::uint32_t>((kChange + 2.0) * kSampleRate), {512}, [&](Engine& at, std::uint32_t frame) {
                if (frame == static_cast<std::uint32_t>(kAsk * kSampleRate / kGrid) * kGrid) at.set_scene(target);
            }), 0);
        };
        const auto x = play(mist), tail = play(hush);
        const char* const name = kInstrumentNames[static_cast<std::size_t>(role_layer(static_cast<int>(role)).instrument)];
        // El ataque de arpa y celesta es un pico legítimo: en ellas se mira después de él.
        const bool plucked = role == 2 || role == 4;
        const std::vector<float> around(x.begin() + static_cast<std::ptrdiff_t>(change_frame + (plucked ? 1440 : 0) - (plucked ? 0 : 24000)),
                                        x.begin() + static_cast<std::ptrdiff_t>(change_frame + (plucked ? 24000 : 48000)));
        const ClickReport click = worst_click(around, kSampleRate);
        const double residue = db(rms(tail, kChange + 0.30, kChange + 0.40)) - db(rms(tail, kChange - 1.1, kChange - 0.1));
        check(click.ratio < kClickThreshold && residue < -30.0, "  sin clicks ni restos del acorde anterior",
              text("%s: ratio %.2f; a los 0.3 s quedan %.0f dB", name, click.ratio, residue));
    }

    // En pausa entra en el acto; una segunda petición sustituye a la que esperaba.
    engine = start();
    engine->set_layer(0, role_layer(1));
    render(*engine, 24000, {512});
    engine->set_playing(false);
    render(*engine, 480, {480});
    const double paused = engine->feedback().beat_position.load();
    engine->set_scene(mist);
    engine->set_playing(true);
    render(*engine, 48000, {512});
    check(std::abs(engine->feedback().beat_position.load() - paused - 1.0) < 1e-6 && engine->feedback().active_voices.load() > 0,
          "Cambio de escena: en pausa entra en el acto y al reanudar suena");
    engine = start();
    render(*engine, 24000, {512});
    engine->set_scene(mist);
    engine->set_scene(embers);
    engine->set_bpm(90.0);
    render(*engine, 480000, {512});
    const double before = engine->feedback().beat_position.load();
    render(*engine, 48000, {512});
    check(std::abs(engine->feedback().beat_position.load() - before - 1.5) < 1e-6 && engine->harmony().chord_at(0.0).root_pc == 9,
          "Cambio de escena: manda la ultima peticion, tambien de tempo");

    // Un trazo pintado después suena igual que si ya estuviera, y una capa sin papel no cambia de patrón.
    const auto order = [&](bool scene_first) {
        auto e = make_empty_engine();
        if (scene_first) e->set_scene(mist);
        for (std::size_t l = 0; l < 5; ++l) e->set_layer(l, role_layer(static_cast<int>(l)));
        if (!scene_first) e->set_scene(mist);
        return render(*e, 96000, {512});
    };
    check(order(true) == order(false), "Cambio de escena: las capas nuevas adoptan la escena activa");
    Scene invalid = mist;
    invalid.parts[2].pattern = MidiPattern();
    check(!engine->set_scene(invalid), "Cambio de escena: rechaza una escena incompleta");
}

// --- Respiración ------------------------------------------------------------------------------

constexpr std::uint32_t kBreathSeed = 20261224; // Fija: los renders son reproducibles
constexpr std::uint32_t kSeeds = 40;            // Las reglas se comprueban con muchas semillas

std::unique_ptr<Engine> make_breathing_engine(const Scene& scene, std::uint32_t seed = kBreathSeed) {
    auto engine = std::make_unique<Engine>();
    engine->set_variation(true, seed);
    engine->prepare();
    engine->set_scene(scene);
    engine->set_playing(true);
    return engine;
}

// Lo que decide LayerBreath, sin audio.
struct Performance {
    std::vector<BreathNote> notes;
    std::vector<std::array<double, 2>> rests; // Clarinete: principio y fin de cada descanso completo
};
Performance perform(const Scene& scene, int role, std::uint32_t seed, double beats, double born = 0.0, float agitation = 0.0f) {
    const LayerBreath::Context context{scene.parts[static_cast<std::size_t>(role)], scene.harmony, scene.bpm / 60.0, 4, &scene.parts_b[static_cast<std::size_t>(role)]};
    const auto breath = std::make_unique<LayerBreath>();
    Performance out;
    breath->reset(seed);
    breath->begin(context, born, born > 0.0);
    double rest_from = -1.0;
    while (breath->next_beat() < born + beats) {
        if (const BreathNote* const note = breath->next()) {
            out.notes.push_back(*note);
            breath->pop();
            continue;
        }
        const double now = breath->next_beat();
        breath->advance(context, agitation);
        if (breath->resting() && rest_from < 0.0) rest_from = now;
        if (!breath->resting() && rest_from >= 0.0) {
            out.rests.push_back({rest_from, now});
            rest_from = -1.0;
        }
    }
    return out;
}

bool scale_has(const Chord& chord, int midi) {
    const int interval = ((midi - chord.root_pc) % 12 + 12) % 12;
    return std::find(chord.scale.begin(), chord.scale.end(), interval) != chord.scale.end();
}

// Mayor hueco sin ninguna nota, en beats.
double widest_gap(const std::vector<BreathNote>& notes) {
    double covered = 0.0, widest = 0.0;
    for (const BreathNote& note : notes) {
        widest = std::max(widest, note.start - covered);
        covered = std::max(covered, note.end());
    }
    return widest;
}

void test_breath_rules(const char* name, const Scene& scene, bool written_by_hand) {
    const double beats_60s = scene.bpm;
    const HarmonyEngine& harmony = scene.harmony;
    int foreign = 0, overlapping = 0, out_of_range = 0, repeated = 0, bad_cycle = 0, same_shape = 0, bars_compared = 0;
    int fewest_phrases = 1000, colour = 0, sparkles = 0;
    // Con dos secciones, el clarinete puede cerrar antes una frase o esperar a la siguiente.
    const double least_phrase = harmony.has_sections() ? 4.0 : 8.0, most_silence = harmony.has_sections() ? 24.0 : 16.0;
    double bass_gap = 0.0, pad_gap = 0.0, harp_low = 1.0, harp_high = 0.0, harp_mean = 0.0, celesta_low = 1.0, celesta_high = 0.0,
           celesta_mean = 0.0, sung_mean = 0.0;
    for (std::uint32_t seed = 1; seed <= kSeeds; ++seed) {
        for (int role = 0; role < kRoleCount; ++role) {
            const LayerConfig& part = scene.parts[static_cast<std::size_t>(role)];
            const NoteRange range = note_range(part.instrument);
            const Performance played = perform(scene, role, seed, beats_60s);
            const double first_rest = played.rests.empty() ? 0.0 : played.rests.front()[0];
            for (std::size_t i = 0; i < played.notes.size(); ++i) {
                const BreathNote& note = played.notes[i];
                out_of_range += note.midi < range.low || note.midi > range.high || !(note.duration > 0.0) || !(note.velocity > 0.05f && note.velocity <= 1.0f);
                if (i > 0) overlapping += note.start < played.notes[i - 1].start;
                if (written_by_hand && role != 2 && role != 4 && (role != 3 || note.start < first_rest)) continue; // Lo escrito a mano ya está aprobado
                const Chord& first = harmony.chord_at(note.start);
                const bool passing = role == 3 && note.duration <= 0.5;
                const bool tension = role == 4 && first.tone_count == 3; // 7.ª o 9.ª de la escala sobre una tríada
                for (double beat = note.start; beat < note.end(); beat += 1.0 / 64.0) {
                    const Chord& now = harmony.chord_at(beat);
                    if (!chord_has(now, note.midi) && !((passing || tension) && &now == &first && scale_has(first, note.midi))) {
                        ++foreign;
                        break;
                    }
                }
            }
            if (role == 0) bass_gap = std::max(bass_gap, widest_gap(played.notes));
            if (role == 1) pad_gap = std::max(pad_gap, widest_gap(played.notes));
            if (role == 2 || role == 4) {
                double written = 0.0;
                for (double loop = 0.0; loop < beats_60s; loop += part.pattern.length_beats()) {
                    for (std::size_t i = 0; i < part.pattern.size(); ++i) written += loop + part.pattern[i].start_beat < beats_60s;
                }
                const double density = static_cast<double>(played.notes.size()) / written;
                auto& low = role == 2 ? harp_low : celesta_low;
                auto& high = role == 2 ? harp_high : celesta_high;
                low = std::min(low, density);
                high = std::max(high, density);
                (role == 2 ? harp_mean : celesta_mean) += density / kSeeds;
            }
            if (role == 2) { // Dibujo de cada compás frente al de una vuelta antes
                const double length = part.pattern.length_beats();
                const auto bar = [&](double from) {
                    std::vector<std::array<double, 2>> notes;
                    for (const BreathNote& note : played.notes) {
                        if (note.start >= from && note.start < from + 4.0) notes.push_back({note.start - from, static_cast<double>(note.midi)});
                    }
                    return notes;
                };
                for (double from = length; from + 4.0 <= beats_60s; from += 4.0, ++bars_compared) same_shape += bar(from) == bar(from - length);
            }
            if (role == 4) {
                for (const BreathNote& note : played.notes) {
                    const int interval = ((note.midi - harmony.chord_at(note.start).root_pc) % 12 + 12) % 12;
                    colour += interval != 0 && interval != 7;
                    ++sparkles;
                }
            }
            if (role == 3) {
                // Cada ciclo, como lista de (beat dentro de la frase, nota).
                std::set<std::vector<std::array<double, 2>>> cycles;
                double from = 0.0, sung = 0.0;
                std::size_t phrases = 0;
                for (const auto& rest : played.rests) {
                    std::vector<std::array<double, 2>> cycle;
                    for (const BreathNote& note : played.notes) {
                        if (note.start >= from && note.start < rest[0]) cycle.push_back({note.start - from, static_cast<double>(note.midi)});
                    }
                    const double phrase = rest[0] - from, silence = rest[1] - rest[0];
                    bad_cycle += cycle.empty() || phrase < least_phrase || phrase > 16.0 || silence < 8.0 || silence > most_silence;
                    repeated += !cycles.insert(cycle).second;
                    sung += phrase;
                    ++phrases;
                    from = rest[1];
                }
                fewest_phrases = std::min(fewest_phrases, static_cast<int>(phrases));
                sung_mean += from > 0.0 ? sung / from / kSeeds : 0.0;
            }
        }
    }
    const double seconds = 60.0 / scene.bpm;
    check(foreign == 0 && overlapping == 0 && out_of_range == 0, "Respiracion: siempre dentro de la armonia y del registro",
          text("%s, %u semillas: %d, %d y %d fallos", name, kSeeds, foreign, overlapping, out_of_range));
    check(bass_gap * seconds < 0.30 && pad_gap * seconds < 0.30, "  cello y viola no dejan huecos",
          text("como mucho %.0f y %.0f ms", 1000 * bass_gap * seconds, 1000 * pad_gap * seconds));
    check(harp_mean > 0.75 && harp_mean < 0.85 && harp_low > 0.68 && harp_high < 0.92, "  arpa: suena entre el 75 y el 85 % de las corcheas",
          text("media %.0f %%, de %.0f a %.0f segun la semilla", 100 * harp_mean, 100 * harp_low, 100 * harp_high));
    check(same_shape * 20 < bars_compared, "  arpa: casi nunca repite un compas de la vuelta anterior", text("%d de %d", same_shape, bars_compared));
    check(celesta_mean > 0.25 && celesta_mean < 0.45 && celesta_low > 0.15 && celesta_high < 0.50, "  celesta: dispara entre el 25 y el 45 % de los pulsos",
          text("media %.0f %%, de %.0f a %.0f segun la semilla", 100 * celesta_mean, 100 * celesta_low, 100 * celesta_high));
    check(colour * 10 > sparkles * 8, "  celesta: sobre todo notas de color", text("%.0f %% sin fundamental ni quinta", 100.0 * colour / sparkles));
    check(bad_cycle == 0 && repeated == 0 && fewest_phrases >= 1, "  clarinete: frases y silencios de 2 a 4 compases, sin repetir ninguna en 60 s",
          text("%d ciclos fuera de medida, %d repetidos; canta el %.0f %% del tiempo; al menos %d ciclos", bad_cycle, repeated, 100 * sung_mean, fewest_phrases));
}

void test_breath() {
    for (int id = 0; id < kOwnSceneCount; ++id) test_breath_rules(kOwnSceneNames[id], *own_scene(id), id == 0);
    std::string error;
    test_breath_rules("densa", *arrange_scene(dense_scene(), error), false);

    const Scene embers = *own_scene(0), tide = *own_scene(3);
    const auto same = [](const Performance& a, const Performance& b) {
        return std::equal(a.notes.begin(), a.notes.end(), b.notes.begin(), b.notes.end(), [](const BreathNote& x, const BreathNote& y) {
            return x.start == y.start && x.duration == y.duration && x.midi == y.midi && x.velocity == y.velocity;
        });
    };
    bool repeatable = true, different = true;
    for (int role = 0; role < kRoleCount; ++role) {
        repeatable &= same(perform(tide, role, 5, 200.0), perform(tide, role, 5, 200.0));
        different &= !same(perform(tide, role, 5, 200.0), perform(tide, role, 6, 200.0));
    }
    check(repeatable && different, "Semilla: la misma da lo mismo y otra da otra cosa, en los cinco papeles");

    // Nacer en cualquier punto, incluso a punto de cambiar el acorde: suena ya y en armonía.
    int late = 0, clashing = 0;
    for (const Scene& scene : {embers, tide}) {
        for (int role = 0; role < kRoleCount; ++role) {
            for (int k = 1; k <= 400; ++k) {
                const double born = k * 0.0837;
                const auto notes = perform(scene, role, static_cast<std::uint32_t>(k), 8.0, born).notes;
                late += notes.empty() || (notes.front().start - born) * 60.0 / scene.bpm > 0.061;
                if (role < 2 || notes.empty()) continue;
                const BreathNote& first = notes.front();
                const double middle = first.start + 0.5 * first.duration;
                clashing += !scale_has(scene.harmony.chord_at(middle), first.midi);
            }
        }
    }
    check(late == 0 && clashing == 0, "Tacto: una capa nueva decide sonar en menos de 60 ms, en 4000 puntos", text("%d tarde, %d fuera del acorde", late, clashing));

    // Un gesto a fondo acorta el descanso, pero no lo borra.
    double calm = 0.0, shaken = 0.0, shortest = 1.0e9;
    int calm_count = 0, shaken_count = 0;
    for (std::uint32_t seed = 1; seed <= kSeeds; ++seed) {
        for (const auto& rest : perform(embers, 3, seed, 240.0).rests) calm += rest[1] - rest[0], ++calm_count;
        for (const auto& rest : perform(embers, 3, seed, 240.0, 0.0, 1.0f).rests) {
            shaken += rest[1] - rest[0], ++shaken_count;
            shortest = std::min(shortest, rest[1] - rest[0]);
        }
    }
    calm /= calm_count;
    shaken /= shaken_count;
    const auto sparks = [&](float agitation) { return perform(embers, 4, 3, 480.0, 0.0, agitation).notes.size(); };
    check(shaken < 0.4 * calm && shortest >= 2.0 && sparks(1.0f) > sparks(0.0f) * 3 / 2, "Gesto: agitar acorta la espera del clarinete y de la celesta",
          text("descanso medio de %.1f a %.1f beats (minimo %.0f); celesta de %zu a %zu notas", calm, shaken, shortest, sparks(0.0f), sparks(1.0f)));
}

// Tramos sin sonido de más de `least_s`, en segundos.
std::vector<std::array<double, 2>> silences(const std::vector<float>& x, double least_s, double threshold = 1.0e-3) {
    std::vector<std::array<double, 2>> found;
    double from = 0.0;
    constexpr double kStep = 0.05;
    const double total = static_cast<double>(x.size()) / kSampleRate;
    for (double t = 0.0; t + kStep <= total; t += kStep) {
        if (rms(x, t, t + kStep) < threshold) continue;
        if (t - from > least_s) found.push_back({from, t});
        from = t + kStep;
    }
    if (total - from > least_s) found.push_back({from, total});
    return found;
}

// Lo mismo, ya con sonido.
void test_breath_audio() {
    const Scene embers = *own_scene(0), tide = *own_scene(3);
    const auto dry = [](Engine& engine) {
        for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
            engine.modulation(l).reverb_send = 0.0f;
            engine.modulation(l).filter_cutoff = 1.0f;
        }
    };
    for (const Scene& scene : {embers, tide}) {
        int slowest = 0, slowest_role = -1;
        for (int role = 0; role < kRoleCount; ++role) {
            for (int k = 0; k < 24; ++k) {
                auto engine = make_breathing_engine(scene, static_cast<std::uint32_t>(k));
                dry(*engine);
                render(*engine, static_cast<std::uint32_t>((k * 0.37 + 0.11) * 24000), {512});
                engine->set_layer(0, role_layer(role));
                const int onset = onset_after(channel(render(*engine, 24000, {512}), 0), 0, 0.002);
                if (onset > slowest) {
                    slowest = onset;
                    slowest_role = role;
                }
            }
        }
        check(slowest < 0.100 * kSampleRate, "Tacto: con respiracion, las capas nuevas suenan enseguida",
              text("la mas lenta, %.0f ms (%s), a %.0f BPM", 1000.0 * slowest / kSampleRate, kInstrumentNames[static_cast<std::size_t>(role_layer(slowest_role).instrument)], scene.bpm));
    }

    // Un minuto de clarinete solo: canta y calla de verdad.
    const auto sing = [&](const Automation& automation) {
        auto engine = make_breathing_engine(embers);
        dry(*engine);
        engine->set_layer(0, role_layer(3));
        return channel(render(*engine, 60 * 48000, {512}, automation), 0);
    };
    const auto calm = sing({});
    const auto rests = silences(calm, 2.5);
    double silent = 0.0;
    for (const auto& rest : rests) silent += rest[1] - rest[0];
    check(rests.size() >= 3 && silent > 15.0 && silent < 42.0, "Clarinete: en 60 s alterna fases activas y silencios reales",
          text("%zu silencios de mas de 2.5 s, %.0f s en total", rests.size(), silent));
    if (rests.empty()) return;

    // Tocar o agitar la capa un segundo después de empezar a callar.
    const auto grid = [](double seconds) { return static_cast<std::uint32_t>(seconds * kSampleRate / kGrid) * kGrid; };
    const std::uint32_t at = grid(rests.front()[0] + 1.0);
    const auto touched = sing([&](Engine& e, std::uint32_t frame) {
        if (frame == at) e.touch_layer(0);
    });
    const int answer = onset_after(touched, at, 0.002);
    check(answer < 0.100 * kSampleRate, "Tacto: sumar un trazo despierta al clarinete que descansaba", text("en %.0f ms", 1000.0 * answer / kSampleRate));
    const auto shaken = sing([&](Engine& e, std::uint32_t frame) {
        const bool shaking = frame >= at && frame < at + grid(2.0);
        e.modulation(0).tremolo = shaking ? 0.8f : 0.0f;
        e.modulation(0).pitch_wobble = shaking ? 0.9f : 0.0f;
    });
    const double waited = onset_after(calm, at, 0.002) / kSampleRate, hurried = onset_after(shaken, at, 0.002) / kSampleRate;
    check(hurried < 0.6 * waited && hurried > 0.8, "Gesto: agitar la capa adelanta su entrada, sin precipitarla", text("de %.1f a %.1f s", waited, hurried));
    // Un temblor que no para no le quita los silencios.
    const auto swirled = silences(sing([](Engine& e, std::uint32_t frame) {
        const auto push = static_cast<float>(0.625 - 0.375 * std::cos(frame / kSampleRate * std::numbers::pi)); // Ciclo de 4 beats
        e.modulation(0).filter_cutoff = 0.65f + 0.28f * push;
        e.modulation(0).tremolo = 0.6f * push;
        e.modulation(0).pitch_wobble = 0.4f * push;
    }), 1.0);
    double swirled_s = 0.0;
    for (const auto& rest : swirled) swirled_s += rest[1] - rest[0];
    check(swirled.size() >= 3 && swirled_s > 8.0 && swirled_s < silent, "Gesto: con un temblor sostenido descansa menos, pero descansa",
          text("%zu silencios de mas de 1 s, %.0f s en total", swirled.size(), swirled_s));

    // El lienzo lleno, con altas, bajas, toques y cambios de escena.
    const Scene mist = *own_scene(2);
    int most = 0;
    const auto session = [&](Engine& engine, std::uint32_t frame) {
        busy_session(engine, frame);
        const std::uint32_t step = frame / kGrid;
        if (step < 12) engine.set_layer(step, role_layer(static_cast<int>(step) % kRoleCount));
        if (step >= 60 && step % 23 == 0) engine.set_layer((step / 23) % 12, role_layer(static_cast<int>(step / 23) % 5));
        g_count_memory = true;
        if (step % 17 == 0) engine.touch_layer((step / 17) % 14);
        if (step == 350) engine.set_scene(mist);
        if (step == 620) engine.set_scene(embers);
        g_count_memory = false;
        most = std::max(most, engine.feedback().active_voices.load());
    };
    const auto run = [&](const std::vector<std::uint32_t>& blocks) { return render(*make_breathing_engine(tide), 12 * 48000, blocks, session); };
    const auto reference = run({512});
    check(run({64}) == reference && run({1, 37, 211, 480, 7, 128}) == reference, "Respiracion: identica bit a bit con bloques de 64, 512 e irregulares");
    check_unchanged("lienzo lleno con respiracion", reference, 0x9ac6c430e7ab8905u);
    check(all_finite(reference) && peak(reference) < 0.98f && most <= static_cast<int>(Engine::kMaxVoices), "Respiracion: sin NaN ni clipping y dentro de las 24 voces",
          text("pico %.1f dBFS, %d voces", db(peak(reference)), most));

    // Las notas que se retoman, se acortan o entran tarde no chasquean.
    for (const int role : {0, 1, 3}) {
        auto engine = make_breathing_engine(tide);
        dry(*engine);
        engine->set_layer(0, role_layer(role));
        const auto x = channel(render(*engine, 30 * 48000, {512}, [](Engine& e, std::uint32_t frame) {
            if (frame % (150 * kGrid) == 0) e.touch_layer(0);
        }), 0);
        const ClickReport click = worst_click(x, kSampleRate);
        check(click.ratio < kClickThreshold, "  sin clicks", text("%s: peor ratio %.2f en %.2f s", kInstrumentNames[static_cast<std::size_t>(role_layer(role).instrument)], click.ratio, click.seconds));
    }

    // Desactivada, todo vuelve a ser lo escrito.
    auto engine = make_breathing_engine(embers);
    engine->set_variation(false);
    check_unchanged("test_ensemble_5 tras desactivar la respiracion", render(*engine, 19 * 48000, {512}, ensemble_session), 0x241eb658f4c7cd34u);
}

// Un minuto de los cinco instrumentos, para auditar de oído.
void render_minute(const char* name, const Scene& scene, std::uint32_t seed, const std::string& wav_path, std::uint64_t approved = 0, bool with_map = false) {
    constexpr double kPlaying = 57.0;
    int most = 0;
    auto engine = make_breathing_engine(scene, seed);
    const auto out = render(*engine, 60 * 48000, {512}, [&](Engine& e, std::uint32_t frame) {
        scene_session(e, frame, kPlaying);
        most = std::max(most, e.feedback().active_voices.load());
    });
    const auto hot = std::count_if(out.begin(), out.end(), [](float v) { return std::abs(v) > 0.7f; });
    check(all_finite(out) && peak(out) < 0.98f && peak(out) > 0.05f && hot * 100'000 < static_cast<std::ptrdiff_t>(out.size()) && most <= static_cast<int>(Engine::kMaxVoices),
          "Un minuto: sin NaN ni clipping, menos del 0.001 % saturado y dentro de las 24 voces",
          text("%s: pico %.1f dBFS, RMS %.1f dBFS, %d voces", name, db(peak(out)), db(rms(channel(out, 0), 0.0, kPlaying)), most));
    if (approved != 0) check_unchanged(name, out, approved);
    check(write_wav(wav_path, out), "  WAV", wav_path);
    if (!with_map) return;
    // Mapa de cada papel, a solas: un carácter por compás.
    const double bar_s = 240.0 / scene.bpm;
    for (std::size_t role = 0; role < kRoleCount; ++role) {
        auto solo = make_breathing_engine(scene, seed);
        std::string map;
        const auto x = channel(render(*solo, static_cast<std::uint32_t>(kPlaying * kSampleRate), {512}, [&](Engine& e, std::uint32_t frame) {
            scene_session(e, frame, kPlaying);
            for (std::size_t l = 0; l < kRoleCount; ++l) {
                e.modulation(l).reverb_send = 0.0f;
                if (l != role) e.modulation(l).expression = 0.0f;
            }
        }), 0);
        for (double t = 0.0; t + bar_s <= kPlaying; t += bar_s) {
            const double level = rms(x, t, t + bar_s);
            map += level < 3.0e-4 ? '.' : level < 0.5 * rms(x, 0.0, kPlaying) ? '-' : '#';
        }
        std::printf("[INFO] %-9s |%s|\n", kInstrumentNames[static_cast<std::size_t>(role_layer(static_cast<int>(role)).instrument)], map.c_str());
    }
}

// --- Gesto: registro, velocidad y densidad ------------------------------------------------------

Scene with_gesture(const Scene& scene, const LayerGesture& gesture) {
    Scene shaped = scene;
    for (LayerConfig& part : shaped.parts) part.gesture = limit_gesture(gesture, part.instrument);
    return shaped;
}

LayerConfig gesture_layer(int role, const LayerGesture& gesture) {
    LayerConfig layer = role_layer(role);
    layer.gesture = gesture;
    return layer;
}

double mean_midi(const std::vector<BreathNote>& notes) {
    double sum = 0.0;
    for (const BreathNote& note : notes) sum += note.midi;
    return notes.empty() ? 0.0 : sum / static_cast<double>(notes.size());
}

void test_gesture_limits() {
    using enum Instrument;
    bool bowed = true, free = true, sane = true;
    for (const float asked : {0.5f, 1.0f, 2.0f}) {
        for (const Instrument i : {Cello, Viola}) bowed &= limit_gesture({0, asked, 0.5f}, i).time_scale == std::min(asked, 1.0f);
        for (const Instrument i : {Harp, Clarinet, Celesta}) free &= limit_gesture({0, asked, 0.5f}, i).time_scale == asked;
    }
    const float nan = std::nanf("");
    for (int i = 0; i < kInstrumentCount; ++i) {
        const auto instrument = static_cast<Instrument>(i);
        sane &= limit_gesture({}, instrument) == LayerGesture{} && limit_gesture({0, nan, nan}, instrument) == LayerGesture{};
        const LayerGesture wild = limit_gesture({900, 40.0f, 7.0f}, instrument), low = limit_gesture({-900, 0.01f, -7.0f}, instrument);
        sane &= wild.register_shift == 7 && wild.density == 1.0f && low.register_shift == -7 && low.time_scale == 0.5f && low.density == 0.0f;
    }
    check(bowed && free, "Gesto: cello y viola solo van a 0.5x y 1x; arpa, clarinete y celesta, tambien a 2x");
    check(sane, "Gesto: lo neutro no cambia y lo absurdo se acota");
    check(limit_gesture({3, 1.0f, 0.5f}, Cello).register_shift == 0 && limit_gesture({5, 1.0f, 0.5f}, Cello).register_shift == 7,
          "Gesto: el cello solo se mueve por octavas");
}

// Cualquier combinación de gesto, en una escena: armonía, registro y bajo real.
void test_gesture_harmony(const char* name, const Scene& scene, bool written_by_hand) {
    constexpr int kShifts[] = {-7, -5, -2, 0, 2, 5, 7};
    const HarmonyEngine& harmony = scene.harmony;
    int foreign = 0, out_of_range = 0, wrong_bass = 0, unordered = 0, notes = 0, late = 0;
    std::array<std::array<double, std::size(kShifts)>, kRoleCount> pitch{};
    for (std::size_t s = 0; s < std::size(kShifts); ++s) {
        for (const float scale : {0.5f, 1.0f, 2.0f}) {
            for (const float density : {0.0f, 0.5f, 1.0f}) {
                const Scene shaped = with_gesture(scene, {kShifts[s], scale, density});
                for (int role = 0; role < kRoleCount; ++role) {
                    const LayerConfig& part = shaped.parts[static_cast<std::size_t>(role)];
                    const bool by_hand = written_by_hand && role == 3 && kShifts[s] == 0 && scale == 1.0f;
                    const PitchRange range = gesture_range(part.instrument);
                    for (std::uint32_t seed = 1; seed <= 4; ++seed) {
                        const double born = seed == 1 ? 0.0 : 3.37 * seed; // También a mitad de compás
                        const Performance played = perform(shaped, role, seed, 128.0, born);
                        pitch[static_cast<std::size_t>(role)][s] += mean_midi(played.notes) / 36.0;
                        late += born > 0.0 && (played.notes.empty() || (played.notes.front().start - born) * 60.0 / scene.bpm > 0.061);
                        for (std::size_t i = 0; i < played.notes.size(); ++i, ++notes) {
                            const BreathNote& note = played.notes[i];
                            out_of_range += note.midi < range.low || note.midi > range.high || !(note.duration > 0.0) || !(note.velocity > 0.05f && note.velocity <= 1.0f);
                            if (i > 0) unordered += note.start < played.notes[i - 1].start;
                            if (by_hand) continue;
                            // La primera nota de una capa nacida justo antes del cambio es ya del acorde siguiente.
                            const double from = i == 0 && born > 0.0 ? note.start + 0.5 * note.duration : note.start;
                            const Chord& first = harmony.chord_at(from);
                            const bool passing = role == 3 && note.duration <= 0.5;
                            const bool tension = role == 4 && first.tone_count == 3;
                            for (double beat = from; beat < note.end(); beat += 1.0 / 32.0) {
                                const Chord& now = harmony.chord_at(beat);
                                if (!chord_has(now, note.midi) && !((passing || tension) && &now == &first && scale_has(first, note.midi))) {
                                    ++foreign;
                                    break;
                                }
                            }
                            if (role == 0 && i > 0) wrong_bass += (note.midi - first.root_pc - first.scale[static_cast<std::size_t>(first.bass)]) % 12 != 0;
                        }
                    }
                }
            }
        }
    }
    check(foreign == 0 && wrong_bass == 0 && unordered == 0, "Gesto: en cualquier registro y velocidad, dentro de la armonia y con el bajo real",
          text("%s, %d notas: %d ajenas, %d bajos falsos, %d desordenadas", name, notes, foreign, wrong_bass, unordered));
    check(out_of_range == 0, "  cada instrumento, dentro de su registro sano", text("%d fuera", out_of_range));
    check(late == 0, "  y suena en menos de 60 ms", text("%d tarde", late));
    bool rises = true;
    std::string means;
    for (std::size_t role = 0; role < kRoleCount; ++role) {
        const auto& p = pitch[role];
        for (std::size_t s = 1; s < p.size(); ++s) rises &= p[s] >= p[s - 1] - 0.4; // El azar mueve algo la media
        rises &= p.back() > p[3] + 1.5 && (role == 0 ? p.front() <= p[3] : p.front() < p[3] - 1.5); // El cello puede estar ya en su octava más grave
        means += text("  %.0f/%.0f/%.0f", p.front(), p[3], p.back());
    }
    check(rises, "  subir en el lienzo sube el registro; bajar lo baja", "medias abajo/centro/arriba:" + means);
}

void test_gesture_time_and_density() {
    const auto count = [](const Scene& scene, int role, const LayerGesture& gesture) {
        const Scene shaped = with_gesture(scene, gesture);
        double notes = 0.0;
        for (std::uint32_t seed = 1; seed <= 20; ++seed) notes += static_cast<double>(perform(shaped, role, seed, 256.0).notes.size()) / 20.0;
        return notes;
    };
    for (const int id : {0, 1, 3}) {
        const Scene scene = *own_scene(id);
        std::string detail = kOwnSceneNames[id];
        bool quick = true, slow = true, same = true, fewer = true;
        for (int role = 0; role < kRoleCount; ++role) {
            const double normal = count(scene, role, {}), half = count(scene, role, {0, 0.5f, 0.5f}), twice = count(scene, role, {0, 2.0f, 0.5f});
            detail += text("  %.2f/%.2f", half / normal, twice / normal);
            if (role < 2) {
                same &= twice == normal;
                fewer &= half <= normal; // Lo que une depende de cuántas notas comparten los acordes
            } else {
                slow &= half / normal > 0.40 && half / normal < (role == 3 ? 0.75 : 0.62);
                quick &= twice / normal > (role == 3 ? 1.4 : 1.7) && twice / normal < 2.3;
            }
        }
        check(slow && quick, "Velocidad: a 0.5x suena la mitad de notas y a 2x, el doble", detail);
        check(same && fewer, "  cello y viola nunca van a 2x, y a 0.5x ligan");
    }
    // La figura entera, no solo la cantidad: los ataques caen en su rejilla.
    const Scene embers = *own_scene(0);
    const auto off_grid = [&](int role, float scale, double grid) {
        int off = 0;
        for (const BreathNote& note : perform(with_gesture(embers, {0, scale, 0.5f}), role, 3, 128.0).notes) off += std::abs(std::remainder(note.start, grid)) > 1e-6;
        return off;
    };
    check(off_grid(2, 0.5f, 1.0) == 0 && off_grid(2, 1.0f, 0.5) == 0 && off_grid(2, 2.0f, 0.25) == 0 && off_grid(2, 2.0f, 0.5) > 50,
          "Velocidad: el arpa va en negras, corcheas o semicorcheas");
    double longest = 0.0, gap = 0.0;
    for (std::uint32_t seed = 1; seed <= 20; ++seed) {
        for (const float density : {0.0f, 0.5f, 1.0f}) {
            for (const int role : {0, 1}) {
                for (const int id : {0, 1, 2, 3, 4}) {
                    const Scene scene = with_gesture(*own_scene(id), {0, 0.5f, density});
                    const auto notes = perform(scene, role, seed, 64.0).notes;
                    gap = std::max(gap, widest_gap(notes) * 60.0 / scene.bpm);
                    for (const BreathNote& note : notes) longest = std::max(longest, note.duration);
                }
            }
        }
    }
    check(gap < 0.35 && longest > 7.0, "Velocidad: a 0.5x, cello y viola ligan compases sin dejar huecos", text("arco mas largo, %.1f beats; mayor hueco, %.0f ms", longest, 1000 * gap));

    std::string detail;
    bool grows = true;
    for (int role = 0; role < kRoleCount; ++role) {
        double before = 0.0;
        for (const float density : {0.0f, 0.25f, 0.5f, 0.75f, 1.0f}) {
            const double now = count(embers, role, {0, 1.0f, density});
            grows &= role == 1 && density <= 0.5f ? now >= before : now > before; // La viola lisa toca lo mismo, más contenida
            before = now;
            detail += text(" %.0f", now);
        }
        detail += role < kRoleCount - 1 ? " |" : "";
    }
    check(grows, "Densidad: de liso a rizado, cada instrumento toca mas notas", detail);

    double shortest = 1.0e9, calm = 0.0, busy = 0.0;
    for (std::uint32_t seed = 1; seed <= kSeeds; ++seed) {
        for (const float scale : {0.5f, 1.0f, 2.0f}) {
            for (const auto& rest : perform(with_gesture(embers, {0, scale, 1.0f}), 3, seed, 240.0).rests) {
                shortest = std::min(shortest, rest[1] - rest[0]);
                busy += rest[1] - rest[0];
            }
            for (const auto& rest : perform(with_gesture(embers, {0, scale, 0.0f}), 3, seed, 240.0).rests) calm += rest[1] - rest[0];
        }
    }
    check(shortest >= 4.0 && busy < calm, "Densidad: aun a tope, el clarinete respira un compas entre frases", text("descanso minimo, %.0f beats", shortest));
}

// El gesto en el motor: entra a tiempo, sin clicks, sin pasar de 24 voces y se va limpio.
void test_gesture_audio() {
    const Scene embers = *own_scene(0), tide = *own_scene(3), mist = *own_scene(2);
    const auto dry = [](Engine& engine) {
        for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
            engine.modulation(l).reverb_send = 0.0f;
            engine.modulation(l).filter_cutoff = 1.0f;
        }
    };

    // Un gesto neutro enviado en marcha no cambia ni un bit; sin variación, ninguno lo hace.
    const auto send_at_two = [](const LayerGesture& gesture) {
        return [gesture](Engine& e, std::uint32_t frame) {
            ensemble_session(e, frame);
            if (frame != 188 * kGrid) return;
            for (std::size_t l = 0; l < kRoleCount; ++l) e.set_gesture(l, gesture);
        };
    };
    const auto plain = render(*make_breathing_engine(tide), 6 * 48000, {512}, ensemble_session);
    check(render(*make_breathing_engine(tide), 6 * 48000, {512}, send_at_two({})) == plain, "Gesto: el neutro, enviado en marcha, es identico bit a bit");
    check(render(*make_breathing_engine(tide), 6 * 48000, {512}, send_at_two({7, 0.5f, 0.9f})) != plain, "  control: otro cualquiera si cambia el sonido");
    check(render(*make_empty_engine(), 6 * 48000, {512}, send_at_two({7, 0.5f, 0.9f})) == render(*make_empty_engine(), 6 * 48000, {512}, ensemble_session),
          "  y sin variacion se toca siempre lo escrito");

    // El lienzo lleno y a tope: 12 capas rápidas y densas, con gestos, bajas y escenas en marcha.
    int most = 0;
    const auto session = [&](Engine& engine, std::uint32_t frame) {
        const std::uint32_t step = frame / kGrid;
        const auto shape = [](std::uint32_t k) { return LayerGesture{static_cast<int>(k * 5 % 15) - 7, k % 3 == 0 ? 0.5f : 2.0f, k % 4 == 3 ? 0.1f : 1.0f}; };
        for (std::size_t l = 0; l < Engine::kMaxLayers && frame == 0; ++l) {
            LayerModulation& m = engine.modulation(l);
            m.filter_cutoff = 1.0f;
            m.expression = 0.9f;
            m.reverb_send = 0.3f;
            engine.set_layer(l, gesture_layer(static_cast<int>(l) % kRoleCount, {static_cast<int>(l) - 5, 2.0f, 1.0f}));
        }
        g_count_memory = true;
        if (step > 150 && step % 29 == 0) engine.set_gesture(step / 29 % 13, shape(step / 29));
        if (step > 150 && step % 97 == 0) engine.clear_layer(step / 97 % 12);
        if (step > 150 && step % 97 == 40) engine.set_layer(step / 97 % 12, role_layer(static_cast<int>(step / 97) % kRoleCount));
        if (step > 150 && step % 97 == 41) engine.set_gesture(step / 97 % 12, shape(step));
        if (step == 500) engine.set_scene(mist);
        if (step == 800) engine.set_scene(embers);
        g_count_memory = false;
        most = std::max(most, engine.feedback().active_voices.load());
    };
    const auto run = [&](const std::vector<std::uint32_t>& blocks) { return render(*make_breathing_engine(tide), 11 * 48000, blocks, session); };
    const auto full = run({512});
    check(run({1, 37, 211, 480, 7, 128}) == full, "Gesto: identico bit a bit con bloques irregulares");
    check(all_finite(full) && peak(full) < 0.98f && most <= static_cast<int>(Engine::kMaxVoices) && most > 15, "Gesto: 12 capas a 2x y densidad maxima, sin pasar de 24 voces",
          text("pico %.1f dBFS, %d voces", db(peak(full)), most));

    // Cambiar de gesto en cualquier momento no chasquea ni deja la capa muda.
    for (const int role : {0, 1, 3}) {
        auto engine = make_breathing_engine(embers);
        dry(*engine);
        engine->set_layer(0, role_layer(role));
        const auto x = channel(render(*engine, 24 * 48000, {512}, [](Engine& e, std::uint32_t frame) {
            const std::uint32_t k = frame / (131 * kGrid);
            if (k > 0 && frame % (131 * kGrid) == 0) e.set_gesture(0, {k % 2 ? 7 : -7, k % 3 == 1 ? 0.5f : k % 3 == 2 ? 2.0f : 1.0f, k % 4 < 2 ? 1.0f : 0.0f});
        }), 0);
        const ClickReport click = worst_click(x, kSampleRate);
        const char* const name = kInstrumentNames[static_cast<std::size_t>(role_layer(role).instrument)];
        check(click.ratio < kClickThreshold, "Gesto: cambiar de registro y velocidad no chasquea", text("%s: peor ratio %.2f en %.2f s", name, click.ratio, click.seconds));
        if (role < 2) check(silences(x, 0.35).empty(), "  ni deja huecos");
    }

    // Borrar: la capa calla en su fundido, no queda ninguna voz y el sitio se reutiliza.
    int orphans = 0, dead = 0;
    float residue = 0.0f;
    double worst = 0.0;
    for (int role = 0; role < kRoleCount; ++role) {
        for (int k = 0; k < 6; ++k) {
            auto engine = make_breathing_engine(embers, static_cast<std::uint32_t>(k + 1));
            dry(*engine);
            engine->set_layer(0, gesture_layer(role, {k - 3, k % 2 ? 2.0f : 0.5f, 1.0f}));
            auto x = render(*engine, static_cast<std::uint32_t>(48000 + 3571 * k), {512});
            engine->clear_layer(0);
            const auto fade = render(*engine, 1536, {512}); // 32 ms: el fundido dura 30
            const auto after = render(*engine, 24000, {512});
            residue = std::max(residue, peak(after));
            orphans += engine->feedback().active_voices.load();
            x.insert(x.end(), fade.begin(), fade.end());
            x.insert(x.end(), after.begin(), after.end());
            // Solo el final: antes puede haber ataques de arpa o celesta.
            const std::vector<float> tail(x.end() - 2 * (24000 + 1536), x.end());
            worst = std::max(worst, worst_click(channel(tail, 0), kSampleRate).ratio);
            engine->set_layer(0, role_layer((role + 1) % kRoleCount));
            dead += peak(render(*engine, 24000, {512})) < 0.002f;
        }
    }
    check(residue == 0.0f && orphans == 0, "Borrar: tras el fundido, silencio exacto y ninguna voz huerfana", text("%.6f, %d voces", residue, orphans));
    check(worst < kClickThreshold && dead == 0, "  sin clicks, y el sitio vuelve a sonar", text("peor ratio %.2f", worst));

    // Arriba o abajo del lienzo, un instrumento no debe tapar a los demás ni desaparecer.
    std::string levels_text;
    double furthest = 0.0;
    for (int role = 0; role < kRoleCount; ++role) {
        const auto level = [&](int shift) {
            auto engine = make_breathing_engine(embers);
            dry(*engine);
            engine->modulation(0).filter_cutoff = 0.75f;
            engine->modulation(0).expression = 0.55f;
            engine->set_layer(0, gesture_layer(role, {shift, 1.0f, 0.5f}));
            auto levels = fast_levels(channel(render(*engine, 16 * 48000, {512}), 0));
            std::sort(levels.begin(), levels.end());
            return levels[levels.size() * 9 / 10];
        };
        const double centre = level(0), low = level(-7) - centre, high = level(7) - centre;
        furthest = std::max({furthest, std::abs(low), std::abs(high)});
        levels_text += text("  %+.1f/%+.1f", low, high);
    }
    check(furthest < 5.0, "Registro: el volumen percibido no se dispara (dB A abajo/arriba respecto al centro)", levels_text);

    // Dirigido a una capa que espera su sitio: nace ya con él.
    const auto replace = [&](bool in_config) {
        auto engine = make_breathing_engine(embers);
        engine->set_layer(0, role_layer(0));
        render(*engine, 48000, {512});
        const LayerGesture high{7, 2.0f, 0.8f};
        engine->set_layer(0, in_config ? gesture_layer(4, high) : role_layer(4));
        if (!in_config) engine->set_gesture(0, high);
        return render(*engine, 96000, {512});
    };
    check(replace(true) == replace(false), "Gesto: llega tambien a la capa que espera a que otra se apague");
}

// Capa de un render de gestos: cuándo entra y sale, y con qué forma.
struct Gestured {
    int role;
    LayerGesture gesture;
    double from, to;
    float pan;
};

// Suena como el lienzo en reposo (role_sound.gd y musical_stroke.gd), sin tocar los campos.
std::vector<float> play_gestures(const char* name, const Scene& scene, const std::vector<Gestured>& layers, double seconds, float expression = 0.55f) {
    constexpr float kRestCutoff[] = {0.55f, 0.45f, 0.75f, 0.65f, 0.82f};
    constexpr float kReverbGain[] = {1.0f, 1.0f, 1.3f, 1.0f, 1.3f};
    int most = 0;
    const auto grid = [](double t) { return static_cast<std::uint32_t>(t * kSampleRate / kGrid) * kGrid; };
    auto engine = make_breathing_engine(scene);
    const auto out = render(*engine, static_cast<std::uint32_t>(seconds * kSampleRate), {512}, [&](Engine& e, std::uint32_t frame) {
        for (std::size_t l = 0; l < layers.size(); ++l) {
            const Gestured& layer = layers[l];
            if (frame == grid(layer.from)) {
                LayerModulation& m = e.modulation(l);
                m.filter_cutoff = kRestCutoff[layer.role];
                m.reverb_send = 0.15f * kReverbGain[layer.role] + 0.05f;
                m.expression = expression;
                m.pan = layer.pan;
                e.set_layer(l, gesture_layer(layer.role, layer.gesture));
            }
            if (frame == grid(layer.to)) e.clear_layer(l);
        }
        if (frame == grid(seconds - 3.0)) e.set_playing(false);
        most = std::max(most, e.feedback().active_voices.load());
    });
    // Por debajo del umbral del limitador: no ha llegado a actuar.
    check(all_finite(out) && peak(out) < 0.5f && peak(out) > 0.05f && most <= static_cast<int>(Engine::kMaxVoices), "Render de gestos: sin NaN, sin despertar al limitador y dentro de las 24 voces",
          text("%s: pico %.1f dBFS (umbral -6.0), RMS %.1f dBFS, %d voces", name, db(peak(out)), db(rms(channel(out, 0), 0.0, seconds - 3.0)), most));
    return out;
}
void render_gestures(const char* name, const Scene& scene, const std::vector<Gestured>& layers, double seconds, const std::string& wav_path) {
    check(write_wav(wav_path, play_gestures(name, scene, layers, seconds)), "  WAV", wav_path);
}

// --- Nota pedal: trazos largos y bajos -----------------------------------------------------------

// Lo que decide LayerBreath: una nota, grave, quieta cuatro vueltas y compatible con los acordes.
void test_held_rules(const char* name, const Scene& scene) {
    LayerGesture held{-7, 0.5f, 0.1f};
    held.held = true;
    const Scene shaped = with_gesture(scene, held);
    const double turn = LayerBreath::kHeldCycles * scene.harmony.length_beats();
    int moved = 0, high = 0, outside = 0, late = 0, notes_per_turn = 0;
    double rubbing = 0.0, gap = 0.0;
    std::string pitches;
    for (int role = 0; role < kRoleCount; ++role) {
        const LayerConfig& part = shaped.parts[static_cast<std::size_t>(role)];
        const int low = gesture_range(part.instrument).low;
        for (const double born : {0.0, 5.3, turn - 0.7, turn + 21.9}) {
            const auto notes = perform(shaped, role, 7, 2.5 * turn, born).notes;
            late += notes.empty() || notes.front().start > born + 1e-6;
            gap = std::max(gap, widest_gap(notes) - born);
            for (std::size_t i = 0; i < notes.size(); ++i) {
                const BreathNote& note = notes[i];
                high += note.midi < low || note.midi >= low + 12;
                moved += i > 0 && note.midi != notes[i - 1].midi && std::floor(note.start / turn + 1e-6) == std::floor(notes[i - 1].start / turn + 1e-6);
                if (role < 2 && born == 0.0) notes_per_turn = std::max(notes_per_turn, static_cast<int>(std::count_if(notes.begin(), notes.end(), [&](const BreathNote& n) { return n.start < turn - 1e-6; })));
            }
            if (born > 0.0 || notes.empty()) continue;
            pitches += text(" %d", notes.front().midi);
            int samples = 0, out = 0;
            for (double beat = 0.0; beat < scene.harmony.length_beats(); beat += 0.25, ++samples) out += !scale_has(scene.harmony.chord_at(beat), notes.front().midi);
            outside += out;
            rubbing = std::max(rubbing, static_cast<double>(out) / samples);
        }
    }
    check(moved == 0 && notes_per_turn == 1, "Pedal: una sola nota, quieta cuatro vueltas de la progresion", text("%s, %.0f beats; notas%s", name, turn, pitches.c_str()));
    check(high == 0 && late == 0 && gap < 0.05, "  en la octava grave del instrumento, sonando ya y sin huecos", text("%d fuera, %d tarde, hueco %.3f beats", high, late, gap));
    check(outside == 0, "  y siempre dentro de la escala de cada acorde", text("%.0f %% del tiempo fuera", 100.0 * rubbing));
}

void test_held_audio(const std::string& folder) {
    const Scene embers = *own_scene(0), tide = *own_scene(3);
    LayerGesture held{-7, 0.5f, 0.1f};
    held.held = true;
    const auto dry = [](Engine& engine) {
        for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
            engine.modulation(l).reverb_send = 0.0f;
            engine.modulation(l).filter_cutoff = 1.0f;
            engine.modulation(l).expression = 0.55f;
        }
    };
    // Sostenida de verdad: tan presente a los 30 s como al principio.
    for (const int role : {0, 1, 3}) {
        auto engine = make_breathing_engine(embers);
        dry(*engine);
        engine->set_layer(0, gesture_layer(role, held));
        const auto x = channel(render(*engine, 31 * 48000, {512}), 0);
        const double early = db(rms(x, 1.0, 4.0)), late = db(rms(x, 27.0, 30.0));
        const char* const name = kInstrumentNames[static_cast<std::size_t>(role_layer(role).instrument)];
        check(std::abs(early - late) < 2.0 && early > -45.0 && silences(x, 0.1).empty(), "Pedal: se sostiene 30 s sin apagarse", text("%s: %.1f y %.1f dBFS", name, early, late));
    }
    // Entrar y salir de ella en marcha: sin clicks, y al salir no se queda colgada.
    for (int role = 0; role < kRoleCount; ++role) {
        auto engine = make_breathing_engine(embers);
        dry(*engine);
        engine->set_layer(0, role_layer(role));
        int most = 0;
        const auto x = channel(render(*engine, 12 * 48000, {512}, [&](Engine& e, std::uint32_t frame) {
            const std::uint32_t k = frame / (131 * kGrid);
            if (k > 0 && frame % (131 * kGrid) == 0) e.set_gesture(0, k % 2 ? held : LayerGesture{});
            if (role < 2) most = std::max(most, e.feedback().active_voices.load());
        }), 0);
        const ClickReport click = worst_click(x, kSampleRate);
        const char* const name = kInstrumentNames[static_cast<std::size_t>(role_layer(role).instrument)];
        if (role != 2 && role != 4) check(click.ratio < kClickThreshold, "Pedal: entrar y salir no chasquea", text("%s: peor ratio %.2f en %.2f s", name, click.ratio, click.seconds));
        if (role < 2) check(most <= 6, "  ni deja voces colgadas", text("%s: %d a la vez", name, most));
    }
    // Con el lienzo lleno y robo de voces continuo, el pedal no se pierde.
    const auto session = [&](Engine& e, std::uint32_t frame) {
        if (frame != 0) return;
        dry(e);
        for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
            e.modulation(l).expression = 1.0f;
            e.set_layer(l, l == 0 ? gesture_layer(0, held) : gesture_layer(1 + static_cast<int>(l) % 4, {static_cast<int>(l) - 6, 2.0f, 1.0f}));
        }
    };
    float quietest = 1.0f;
    int most = 0;
    const auto run = [&](const std::vector<std::uint32_t>& blocks) {
        return render(*make_breathing_engine(tide), 20 * 48000, blocks, [&](Engine& e, std::uint32_t frame) {
            session(e, frame);
            if (frame > 48000) quietest = std::min(quietest, e.feedback().layer_level[0].load());
            most = std::max(most, e.feedback().active_voices.load());
        });
    };
    const auto full = run({512});
    check(quietest > 0.01f && most > 20 && most <= static_cast<int>(Engine::kMaxVoices), "Pedal: con 12 capas y robo de voces sigue sonando", text("nivel minimo %.3f, %d voces", quietest, most));
    check(all_finite(full) && run({1, 37, 211, 480, 7, 128}) == full, "  identico bit a bit con bloques irregulares");
    // Para escuchar: la orquesta crece sobre dos notas pedal.
    render_gestures("pedal", *own_scene(1), {{0, held, 0.0, 60.0, 0.0f}, {1, held, 8.0, 60.0, -0.25f}, {2, {-3, 0.5f, 0.2f}, 18.0, 60.0, -0.45f},
                                             {3, {0, 1.0f, 0.5f}, 28.0, 60.0, 0.2f}, {4, {4, 1.0f, 0.5f}, 38.0, 60.0, 0.6f}}, 63.0,
                    folder + "test_held_build_60s.wav");
}

// --- Herramientas y color: acordes, motivos y máscara de fase -------------------------------------

constexpr std::uint32_t kWhole = 0xFFFFFFFFu, kFirstHalfGone = 0xFFFF0000u;
constexpr Tone kTones[] = {Tone::Natural, Tone::Dark, Tone::Middle, Tone::Light};

int interval_of(const Chord& chord, int midi) { return ((midi - chord.root_pc) % 12 + 12) % 12; }
bool has(const Chord& chord, int interval) { return chord_has(chord, chord.root_pc + interval + 60); }

// Lo que pide cada color, escrito aparte del motor.
bool is_dark(const Chord& chord, int midi) {
    const int i = interval_of(chord, midi);
    const int fifth = has(chord, 7) ? 7 : has(chord, 6) ? 6 : 8;
    return i == 0 || i == fifth;
}
bool is_third(const Chord& chord, int midi) {
    const int i = interval_of(chord, midi);
    return i == (has(chord, 4) ? 4 : has(chord, 3) ? 3 : has(chord, 5) ? 5 : 2);
}
bool is_tension(const Chord& chord, int midi) { return !is_dark(chord, midi) && !is_third(chord, midi); }
bool has_tension(const Chord& chord) {
    for (int midi = 60; midi < 72; ++midi) {
        if (chord_has(chord, midi) && is_tension(chord, midi)) return true;
    }
    return false;
}

LayerGesture shaped(Tone tone, Voicing voicing = Voicing::Natural, float cycle = 0.0f, float density = 0.5f, int shift = 0) {
    LayerGesture gesture{shift, 1.0f, density};
    gesture.tone = tone;
    gesture.voicing = voicing;
    gesture.cycle_beats = cycle;
    return gesture;
}

std::vector<Scene> test_scenes() {
    std::vector<Scene> scenes;
    for (int id = 0; id < kOwnSceneCount; ++id) scenes.push_back(*own_scene(id));
    std::string error;
    scenes.push_back(*arrange_scene(dense_scene(), error));
    return scenes;
}

// Color y motivo, en todas las escenas: siempre dentro del acorde vigente.
void test_colour_rules() {
    using enum Instrument;
    bool home = true;
    for (const Instrument i : {Cello, Viola, Harp, Clarinet, Celesta}) home &= limit_gesture(shaped(home_tone(i)), i) == LayerGesture{};
    LayerGesture pedal = shaped(Tone::Light, Voicing::Air, 2.0f);
    pedal.held = true;
    const LayerGesture kept = limit_gesture(pedal, Viola);
    check(home && kept.held && kept.tone == Tone::Natural && kept.voicing == Voicing::Natural && kept.cycle_beats == 0.0f,
          "Color: el propio de cada instrumento es el neutro, y la nota pedal no tiene color ni motivo");
    check(limit_gesture(shaped(Tone::Middle, Voicing::Natural, std::nanf("")), Harp) == LayerGesture{} &&
              limit_gesture(shaped(Tone::Middle, Voicing::Natural, 900.0f), Harp).cycle_beats == 8.0f &&
              limit_gesture(shaped(Tone::Middle, Voicing::Air), Harp).voicing == Voicing::Natural,
          "  y lo absurdo se acota");

    int foreign = 0, wrong_bass = 0, out_of_range = 0, notes = 0, late = 0, unordered = 0;
    std::array<std::array<double, 4>, kRoleCount> asked{}, total{}; // [papel][color]: notas de apoyo en su zona
    std::array<std::array<double, 4>, kRoleCount> pitch{};
    for (const Scene& scene : test_scenes()) {
        const HarmonyEngine& harmony = scene.harmony;
        for (std::size_t t = 0; t < std::size(kTones); ++t) {
            for (const float cycle : {0.0f, 1.0f, 2.0f, 4.0f, 8.0f}) {
                for (const int shift : {-7, 0, 7}) {
                    for (const float density : {0.1f, 0.5f, 1.0f}) {
                        const LayerGesture gesture = shaped(kTones[t], Voicing::Natural, cycle, density, shift);
                        const Scene tinted = with_gesture(scene, gesture);
                        for (int role = 0; role < kRoleCount; ++role) {
                            const LayerConfig& part = tinted.parts[static_cast<std::size_t>(role)];
                            if (part.gesture.tone == Tone::Natural && cycle == 0.0f) continue; // Ya lo mira el grupo gesto
                            const PitchRange range = gesture_range(part.instrument);
                            for (std::uint32_t seed = 1; seed <= 3; ++seed) {
                                const double born = seed == 1 ? 0.0 : 3.37 * seed;
                                const auto played = perform(tinted, role, seed, 72.0, born).notes;
                                late += born > 0.0 && (played.empty() || (played.front().start - born) * 60.0 / scene.bpm > 0.061);
                                for (std::size_t i = 0; i < played.size(); ++i, ++notes) {
                                    const BreathNote& note = played[i];
                                    out_of_range += note.midi < range.low || note.midi > range.high || !(note.duration > 0.0) || !(note.velocity > 0.05f && note.velocity <= 1.0f);
                                    if (i > 0) unordered += note.start < played[i - 1].start;
                                    const double from = i == 0 && born > 0.0 ? note.start + 0.5 * note.duration : note.start + 1e-6;
                                    const Chord& chord = harmony.chord_at(from);
                                    const bool passing = role == 3 && note.duration <= 0.5;
                                    const bool triad_colour = role == 4 && chord.tone_count == 3 && part.gesture.tone == Tone::Natural;
                                    for (double beat = from; beat < note.end(); beat += 1.0 / 32.0) {
                                        const Chord& now = harmony.chord_at(beat);
                                        if (chord_has(now, note.midi) || ((passing || triad_colour) && &now == &chord && scale_has(chord, note.midi))) continue;
                                        ++foreign;
                                        break;
                                    }
                                    const double before = std::max(0.0, note.start - 0.02);
                                    const bool enters = std::fmod(note.start + 1e-6, 4.0) < 0.01 || &harmony.chord_at(before) != &chord;
                                    if (role == 0 && enters && i > 0) wrong_bass += (note.midi - chord.root_pc - chord.scale[static_cast<std::size_t>(chord.bass)]) % 12 != 0;
                                    if ((role == 0 && (enters || i == 0)) || passing || (kTones[t] == Tone::Light && !has_tension(chord))) continue;
                                    const bool fits = kTones[t] == Tone::Dark ? is_dark(chord, note.midi) : kTones[t] == Tone::Light ? is_tension(chord, note.midi) : !is_tension(chord, note.midi);
                                    const bool real_bass = role == 0 && (note.midi - chord.root_pc - chord.scale[static_cast<std::size_t>(chord.bass)]) % 12 == 0;
                                    asked[static_cast<std::size_t>(role)][t] += fits || real_bass; // El cello siempre puede volver a él
                                    total[static_cast<std::size_t>(role)][t] += 1.0;
                                    pitch[static_cast<std::size_t>(role)][t] += note.midi;
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    check(foreign == 0 && wrong_bass == 0 && unordered == 0, "Color y motivo: siempre dentro del acorde vigente y con el bajo real en cada cambio",
          text("%d notas: %d ajenas, %d bajos falsos, %d desordenadas", notes, foreign, wrong_bass, unordered));
    check(out_of_range == 0 && late == 0, "  en su registro y sonando en menos de 60 ms", text("%d fuera, %d tarde", out_of_range, late));
    // Arpa y celesta solo tocan notas de su color; el clarinete se apoya sobre todo en ellas.
    std::string detail;
    bool obeys = true, brighter = true;
    for (const int role : {0, 2, 3, 4}) {
        const auto r = static_cast<std::size_t>(role);
        for (const std::size_t t : {1u, 2u, 3u}) {
            if (kTones[t] == home_tone(role_layer(role).instrument)) continue;
            const double share = asked[r][t] / total[r][t];
            obeys &= share > (role == 3 ? 0.90 : 0.999);
            detail += text("  %s %.0f %%", t == 1 ? "tierra" : t == 2 ? "cuerpo" : "luz", 100.0 * share);
        }
        detail += role < 4 ? " |" : "";
        if (role != 4) brighter &= pitch[r][3] / total[r][3] > pitch[r][1] / total[r][1];
    }
    check(obeys, "Color: tierras, fundamental y quinta; cuerpo, la triada; luces, tensiones", "cello, arpa, clarinete, celesta:" + detail);
    check(brighter, "  y las luces suenan mas agudas que las tierras");
}

// La altura de la acuarela: cuántas notas del acorde suenan.
void test_voicing_rules() {
    int wrong_count = 0, wrong_note = 0, foreign = 0, clusters = 0;
    double air = 0.0, root = 0.0, gap = 0.0;
    int samples = 0, tension_missing = 0, voices_seen[5] = {};
    for (const Scene& scene : test_scenes()) {
        for (const Tone tone : kTones) {
            for (const Voicing voicing : {Voicing::Air, Voicing::Full, Voicing::Root}) {
                for (const float cycle : {0.0f, 1.0f, 2.0f, 8.0f}) {
                    const auto played = perform(with_gesture(scene, shaped(tone, voicing, cycle, 0.4f)), 1, 5, 48.0).notes;
                    gap = std::max(gap, widest_gap(played) * 60.0 / scene.bpm);
                    for (double beat = 0.7; beat < 48.0; beat += 1.0) { // Lejos de los ataques, también de los tardíos
                        const Chord& chord = scene.harmony.chord_at(beat);
                        std::vector<int> now;
                        for (const BreathNote& note : played) {
                            if (note.start <= beat && note.end() > beat) now.push_back(note.midi);
                        }
                        std::sort(now.begin(), now.end());
                        const int count = static_cast<int>(now.size());
                        if (count > 4) ++wrong_count;
                        voices_seen[std::min(count, 4)] += voicing == Voicing::Full;
                        for (const int midi : now) foreign += !chord_has(chord, midi);
                        if (now.empty()) continue;
                        if (voicing == Voicing::Full) {
                            wrong_count += count < 2; // Una voz puede entrar tarde
                            for (std::size_t i = 1; i < now.size(); ++i) clusters += now[i] - now[i - 1] < 2 && !(scene.harmony.chord_at(beat).tone_count > 4);
                            if (tone == Tone::Light && has_tension(chord)) tension_missing += std::none_of(now.begin(), now.end(), [&](int midi) { return is_tension(chord, midi); });
                            continue;
                        }
                        wrong_count += count != 1;
                        if (voicing == Voicing::Root) wrong_note += interval_of(chord, now[0]) != 0;
                        (voicing == Voicing::Air ? air : root) += now[0];
                        samples += voicing == Voicing::Air;
                    }
                }
            }
        }
    }
    air /= samples;
    root /= samples;
    check(wrong_count == 0 && voices_seen[4] > 5 * voices_seen[2], "Acuarela: arriba y abajo una sola voz; en el centro, el acorde completo",
          text("%d mal contadas; a 2, 3 y 4 voces: %d, %d y %d", wrong_count, voices_seen[2], voices_seen[3], voices_seen[4]));
    check(wrong_note == 0 && air > root + 18.0, "  abajo, la fundamental; arriba, la mas aguda", text("medias %.0f y %.0f", root, air));
    check(foreign == 0 && clusters == 0 && tension_missing < 3, "  todas del acorde, sin apelmazarse, y las luces con su tension", text("%d ajenas, %d pegadas, %d sin tension", foreign, clusters, tension_missing));
    check(gap < 0.35, "  sin huecos", text("%.0f ms", 1000.0 * gap));

    // Aire, centro y raíz, a un volumen percibido parecido al del colchón de siempre.
    const Scene dawn = *own_scene(1);
    const auto level = [&](const LayerGesture& gesture) {
        auto engine = make_breathing_engine(dawn);
        engine->modulation(0).reverb_send = 0.0f;
        engine->modulation(0).filter_cutoff = 0.45f;
        engine->modulation(0).expression = 0.55f;
        engine->set_layer(0, gesture_layer(1, gesture));
        auto levels = fast_levels(channel(render(*engine, 20 * 48000, {512}), 0));
        std::sort(levels.begin(), levels.end());
        return levels[levels.size() * 9 / 10];
    };
    const double before = level({});
    std::string detail;
    double furthest = 0.0;
    for (const Voicing voicing : {Voicing::Air, Voicing::Full, Voicing::Root}) {
        for (const Tone tone : {Tone::Dark, Tone::Middle, Tone::Light}) {
            const double now = level(shaped(tone, voicing)) - before;
            furthest = std::max(furthest, std::abs(now));
            detail += text(" %+.1f", now);
        }
        detail += voicing == Voicing::Root ? "" : " |";
    }
    check(furthest < 4.0, "  a un volumen parecido (dB A, tierra/cuerpo/luz: aire | centro | raiz)", detail);
}

// Un motivo corto se reconoce: la misma figura vuelta tras vuelta, con las notas de cada acorde.
void test_motif_rules() {
    const Scene embers = *own_scene(0);
    std::string detail;
    bool grid = true, repeats = true, adapts = true, varies = true;
    for (int role = 0; role < kRoleCount; ++role) {
        for (const float cycle : {1.0f, 2.0f, 4.0f, 8.0f}) {
            std::set<std::vector<long>> figures;
            double pitches = 0.0;
            for (std::uint32_t seed = 1; seed <= 12; ++seed) {
                const Voicing voicing = role == 1 ? Voicing::Root : Voicing::Natural; // Una voz: su ritmo se lee solo
                const auto played = perform(with_gesture(embers, shaped(home_tone(role_layer(role).instrument), voicing, cycle)), role, seed, 32.0).notes;
                // Sitios del ciclo en los que ataca alguna vez, y lo que se repite cada uno.
                std::set<long> spots;
                std::vector<std::vector<long>> turns(static_cast<std::size_t>(32.0f / cycle));
                for (const BreathNote& note : played) {
                    const long spot = std::lround(16.0 * std::fmod(note.start + 1e-9, cycle));
                    grid &= std::abs(note.start * 4.0 - std::round(note.start * 4.0)) < 0.2 || role == 1;
                    if (note.start >= 32.0) continue;
                    spots.insert(spot);
                    turns[static_cast<std::size_t>(note.start / cycle)].push_back(spot);
                }
                // Cada vuelta que suena toca casi toda la figura (la viola puede retrasar una entrada).
                double played_spots = 0.0;
                int sounding = 0;
                for (const auto& turn : turns) {
                    if (turn.empty()) continue;
                    ++sounding;
                    played_spots += static_cast<double>(turn.size());
                }
                const bool clear = role == 1 || played_spots / sounding > (role == 4 ? 0.40 : 0.80) * static_cast<double>(spots.size());
                repeats &= clear;
                figures.insert(std::vector<long>(spots.begin(), spots.end()));
                std::set<int> heard;
                for (const BreathNote& note : played) heard.insert(note.midi % 12);
                pitches += static_cast<double>(heard.size()) / 12.0;
            }
            adapts &= pitches >= 3.0; // Cuatro acordes: al menos tres notas distintas, de media
            if (role >= 2 && cycle >= 2.0f) varies &= figures.size() > 1;
            detail += text(" %zu", figures.size());
        }
        detail += role < 4 ? " |" : "";
    }
    check(grid && repeats, "Motivo: la figura vuelve en cada ciclo, en su sitio");
    check(adapts, "  y sus notas cambian con el acorde");
    check(varies, "  dos trazos no llevan la misma (figuras distintas de 12, por ciclo)", detail);

    // El corto es más insistente que la frase: el clarinete, aun así, respira.
    double rest = 1.0e9, sung = 0.0;
    for (std::uint32_t seed = 1; seed <= 20; ++seed) {
        for (const float cycle : {1.0f, 2.0f, 4.0f, 8.0f}) {
            const auto take = perform(with_gesture(embers, shaped(Tone::Middle, Voicing::Natural, cycle)), 3, seed, 128.0);
            for (const auto& r : take.rests) rest = std::min(rest, r[1] - r[0]);
            sung += take.rests.empty();
        }
    }
    check(sung == 0.0 && rest >= 2.0, "  y el clarinete descansa entre vueltas", text("minimo %.0f beats", rest));
}

// Máscara: calla justo el tramo borrado, vuelve en rampa con el acorde vigente y no toca el reloj.
void test_mask_rules() {
    int foreign = 0, hard = 0, entries = 0, missing = 0, moved = 0, crossing = 0, struck = 0;
    for (const Scene& scene : test_scenes()) {
        LayerGesture pedal;
        pedal.held = true;
        for (const LayerGesture& gesture : {LayerGesture{}, pedal, shaped(Tone::Light, Voicing::Full), shaped(Tone::Dark, Voicing::Full, 4.0f), shaped(Tone::Middle, Voicing::Air, 8.0f)}) {
            const Scene shape = with_gesture(scene, gesture);
            for (int role = 0; role < kRoleCount; ++role) {
                const LayerConfig& part = shape.parts[static_cast<std::size_t>(role)];
                const LayerBreath::Context context{part, shape.harmony, shape.bpm / 60.0};
                for (double at = 1.13; at < 40.0; at += 1.71) {
                    const auto breath = std::make_unique<LayerBreath>();
                    breath->reset(9);
                    breath->begin(context, 0.0, false);
                    std::vector<BreathNote> gone;
                    while (breath->next_beat() < at) {
                        if (const BreathNote* const note = breath->next()) {
                            if (note->end() > at + 0.3) gone.push_back(*note);
                            breath->pop();
                        } else {
                            breath->advance(context, 0.0f);
                        }
                    }
                    const auto pending = breath->next() ? breath->next()->start : -1.0;
                    breath->resume(context, at);
                    if (role == 2 || role == 4) { // Lo que se pulsó ya no vuelve
                        struck += (breath->next() ? breath->next()->start : -1.0) != pending;
                        continue;
                    }
                    const Chord& now = scene.harmony.chord_at(at + 1e-6);
                    std::size_t back = 0;
                    double previous = at;
                    while (const BreathNote* const note = breath->next()) {
                        moved += note->start < previous - 1e-9;
                        previous = note->start;
                        if (note->start == at) {
                            ++back;
                            ++entries;
                            foreign += !chord_has(now, note->midi);
                            hard += !(note->ramp > 0.0f);
                            for (double beat = at; !gesture.held && beat < note->end(); beat += 1.0 / 32.0) crossing += !chord_has(scene.harmony.chord_at(beat), note->midi);
                        }
                        breath->pop();
                    }
                    missing += back < gone.size();
                }
            }
        }
    }
    check(entries > 500 && foreign == 0 && crossing == 0, "Mascara: al salir de un hueco, lo sostenido entra con el acorde de ese instante",
          text("%d entradas, %d ajenas, %d cruzan a un acorde que no es suyo", entries, foreign, crossing));
    check(hard == 0 && missing == 0 && moved == 0 && struck == 0, "  en rampa, sin perder ninguna; lo pulsado no se repite", text("%d duras, %d perdidas, %d desordenadas, %d repetidas", hard, missing, moved, struck));
}

void test_mask_audio() {
    const Scene embers = *own_scene(0), tide = *own_scene(3), dawn = *own_scene(1);
    const auto dry = [](Engine& engine) {
        for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
            engine.modulation(l).reverb_send = 0.0f;
            engine.modulation(l).filter_cutoff = 1.0f;
            engine.modulation(l).expression = 0.55f;
        }
    };
    const auto solo = [&](const Scene& scene, int role, const LayerGesture& gesture, double seconds, const Automation& automation, const std::vector<std::uint32_t>& blocks = {512}) {
        auto engine = make_breathing_engine(scene);
        dry(*engine);
        engine->set_layer(0, gesture_layer(role, gesture));
        return render(*engine, static_cast<std::uint32_t>(seconds * kSampleRate), blocks, automation);
    };
    const auto erase = [](std::uint32_t mask) {
        return [mask](Engine& e, std::uint32_t frame) { if (frame == 0) e.set_phase_mask(0, mask); };
    };
    const auto name = [](int role) { return kInstrumentNames[static_cast<std::size_t>(role_layer(role).instrument)]; };

    const auto full = render(*make_breathing_engine(tide), 6 * 48000, {512}, ensemble_session);
    check(render(*make_breathing_engine(tide), 6 * 48000, {512}, [](Engine& e, std::uint32_t frame) {
              ensemble_session(e, frame);
              for (std::size_t l = 0; l < kRoleCount; ++l) e.set_phase_mask(l, kWhole);
          }) == full, "Mascara: entera es identica bit a bit a no tenerla");

    // La primera mitad del ciclo, borrada: silencio ahí y música en la otra.
    LayerGesture pedal;
    pedal.held = true;
    for (int role = 0; role < kRoleCount; ++role) {
        for (const LayerGesture& gesture : {LayerGesture{}, pedal, shaped(home_tone(role_layer(role).instrument), Voicing::Full, 8.0f, 0.8f)}) {
            const double half = (gesture.cycle_beats > 0.0f ? 8.0 : 16.0) * 0.25; // Segundos, a 120
            const auto x = channel(solo(embers, role, gesture, 6.0 * half, erase(kFirstHalfGone)), 0);
            double gap = 0.0, music = 0.0;
            for (int turn = 0; turn < 3; ++turn) {
                const double from = 2.0 * half * turn;
                const bool rings = role == 2 || role == 4;
                gap = std::max(gap, rms(x, from + (rings ? 0.75 * half : 0.7), from + half - 0.02)); // Tras la cola
                music = std::max(music, rms(x, from + half, from + 2.0 * half));
            }
            const double least = role == 2 || role == 4 ? 14.0 : 45.0; // Las pulsadas aún vibran
            check(music > 1.0e-3 && db(gap / music) < -least, "Mascara: calla justo el tramo borrado", text("%s%s: %.1f dB por debajo", name(role), gesture.held ? ", pedal" : gesture.cycle_beats > 0.0f ? ", motivo" : "", -db(std::max(gap, 1e-9) / music)));
        }
    }

    // Trozos de todos los tamaños: ni un click al entrar ni al salir, y rampa de verdad.
    constexpr std::uint32_t kPieces[] = {0xFFFF0000u, 0xFFF00FFFu, 0xF0F0F0F0u, 0xE7FFE7FFu, 0x55555555u};
    for (const int role : {0, 1, 3}) {
        double worst = 0.0, at = 0.0;
        for (const std::uint32_t mask : kPieces) {
            for (const LayerGesture& gesture : {LayerGesture{}, pedal, shaped(Tone::Light, Voicing::Full, 4.0f)}) {
                const ClickReport click = worst_click(channel(solo(dawn, role, gesture, 10.0, erase(mask)), 0), kSampleRate);
                if (click.ratio > worst) worst = click.ratio, at = click.seconds;
            }
        }
        check(worst < kClickThreshold, "Mascara: entrar y salir de los huecos no chasquea", text("%s: peor ratio %.2f en %.2f s", name(role), worst, at));
    }
    {
        // Pedal en Brasas: hueco del segundo 2 al 5, con cambio de acorde en el 4 (Dm).
        std::string detail;
        bool soft = true, tuned = true;
        for (const int role : {0, 1, 3}) {
            const auto x = channel(solo(embers, role, pedal, 7.9, erase(~(0xFFFu << 8))), 0);
            const double early = rms(x, 5.0, 5.02), settled = rms(x, 5.4, 5.8);
            soft &= early < 0.25 * settled && settled > 1.0e-3;
            const std::vector<float> tail(x.begin() + static_cast<std::ptrdiff_t>(5.3 * kSampleRate), x.end());
            const int midi = static_cast<int>(std::lround(69.0 + 12.0 * std::log2(measure_hz(tail, kSampleRate) / 440.0)));
            tuned &= chord_has(embers.harmony.chord_at(10.5), midi);
            detail += text(" %s: %.0f dB y midi %d;", name(role), db(early / settled), midi);
        }
        check(soft && tuned, "  la nota pedal vuelve en rampa y con una nota del acorde nuevo", detail);
    }

    // Borrar y deshacer: el reloj no se entera y la capa sigue por donde iría.
    for (const int role : {0, 2}) {
        const auto run = [&](bool erased) {
            auto engine = make_breathing_engine(embers);
            dry(*engine);
            engine->set_layer(0, role_layer(role));
            auto out = channel(render(*engine, 16 * 48000, {512}, [&](Engine& e, std::uint32_t frame) {
                if (!erased) return;
                if (frame == 188 * kGrid) e.set_phase_mask(0, 0xFF0000FFu);
                if (frame == 750 * kGrid) e.set_phase_mask(0, kWhole);
            }), 0);
            return std::pair(out, engine->feedback().beat_position.load());
        };
        const auto [whole, beat] = run(false);
        const auto [restored, same_beat] = run(true);
        double apart = 0.0;
        for (double t = 10.0; t < 15.8; t += 0.25) {
            const double a = rms(whole, t, t + 0.25), b = rms(restored, t, t + 0.25);
            if (std::max(a, b) > 2.0e-3) apart = std::max(apart, std::abs(db(a / std::max(b, 1e-6))));
        }
        check(beat == same_beat && restored != whole && apart < 4.0, "Mascara: deshacer la devuelve a donde iria, sin mover el reloj", text("%s: hasta %.1f dB de diferencia por cuarto de segundo", name(role), apart));
    }

    // Con 0, la capa se va como al borrarla, y su sitio vuelve a servir.
    auto engine = make_breathing_engine(embers);
    dry(*engine);
    engine->set_layer(0, role_layer(1));
    render(*engine, 48000, {512});
    engine->set_phase_mask(0, 0);
    render(*engine, 1536, {512});
    const float residue = peak(render(*engine, 24000, {512}));
    const int orphans = engine->feedback().active_voices.load();
    engine->set_layer(0, role_layer(0));
    check(residue == 0.0f && orphans == 0 && peak(render(*engine, 24000, {512})) > 0.002f, "Mascara: a cero libera la capa limpiamente");
}

// Todo a la vez: 12 capas con acordes completos, motivos, colores, huecos y escenas en marcha.
void test_tools_ensemble() {
    const Scene tide = *own_scene(3), stars = *own_scene(4), dawn = *own_scene(1);
    constexpr int kRoles[] = {1, 1, 1, 0, 0, 2, 2, 2, 3, 3, 4, 4};
    int most = 0;
    const auto shape = [](std::uint32_t k) {
        constexpr float kCycles[] = {0.0f, 1.0f, 2.0f, 4.0f, 8.0f};
        LayerGesture gesture = shaped(kTones[k % 4], k % 5 == 4 ? Voicing::Air : Voicing::Full, kCycles[k * 3 % 5], k % 3 == 0 ? 0.2f : 1.0f, static_cast<int>(k * 5 % 15) - 7);
        gesture.held = k % 11 == 10;
        return gesture;
    };
    const auto session = [&](Engine& engine, std::uint32_t frame) {
        const std::uint32_t step = frame / kGrid;
        for (std::size_t l = 0; l < Engine::kMaxLayers && frame == 0; ++l) {
            engine.modulation(l).filter_cutoff = 1.0f;
            engine.modulation(l).expression = 0.9f;
            engine.modulation(l).reverb_send = 0.3f;
            engine.set_layer(l, gesture_layer(kRoles[l], shape(static_cast<std::uint32_t>(l))));
        }
        g_count_memory = true;
        if (step > 60 && step % 23 == 0) engine.set_gesture(step / 23 % 12, shape(step / 23));
        if (step > 60 && step % 17 == 0) engine.set_phase_mask(step / 17 % 12, 0x9E3779B9u * step | 1u);
        if (step > 60 && step % 31 == 0) engine.set_phase_mask(step / 31 % 12, kWhole);
        if (step % 211 == 200) engine.set_phase_mask(step / 211 % 12, 0);
        if (step % 211 == 205) engine.set_layer(step / 211 % 12, gesture_layer(kRoles[step / 211 % 12], shape(step)));
        if (step == 400) engine.set_scene(stars);
        if (step == 800) engine.set_scene(dawn);
        if (step == 950) engine.set_playing(false);
        if (step == 980) engine.set_playing(true);
        g_count_memory = false;
        most = std::max(most, engine.feedback().active_voices.load());
    };
    const auto run = [&](const std::vector<std::uint32_t>& blocks) { return render(*make_breathing_engine(tide), 12 * 48000, blocks, session); };
    const auto full = run({512});
    check(run({1, 37, 211, 480, 7, 128}) == full && run({64}) == full, "Herramientas: identico bit a bit con bloques de 64, 512 e irregulares");
    check(all_finite(full) && peak(full) < 0.98f && most > 15 && most <= static_cast<int>(Engine::kMaxVoices), "Herramientas: 12 capas con todo en marcha, sin pasar de 24 voces", text("pico %.1f dBFS, %d voces", db(peak(full)), most));

    // Tres acordes completos con el lienzo lleno: ninguna capa se queda sin voz. Se compara cada
    // capa sostenida en la mezcla llena con ella misma a solas.
    for (const std::size_t target : {2u, 3u, 9u}) {
        const auto listen = [&](bool crowded) {
            auto engine = make_breathing_engine(stars);
            for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
                engine->modulation(l).reverb_send = 0.0f;
                engine->modulation(l).filter_cutoff = 1.0f;
                engine->modulation(l).expression = l == target ? 0.7f : 0.0f;
            }
            // En el mismo orden, para que cada una nazca con su semilla.
            for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
                LayerGesture gesture = shaped(Tone::Natural, Voicing::Full, l % 2 ? 2.0f : 0.0f, 0.8f);
                if (l == target) gesture.cycle_beats = 0.0f;
                engine->set_layer(l, gesture_layer(kRoles[l], gesture));
                if (!crowded && l != target && kRoles[l] != 1) engine->set_phase_mask(l, 0);
            }
            return channel(render(*engine, 20 * 48000, {512}), 0);
        };
        const auto alone = listen(false), mixed = listen(true);
        double loudest = 0.0, worst = 0.0;
        for (double t = 0.5; t < 19.7; t += 0.25) loudest = std::max(loudest, rms(alone, t, t + 0.25));
        for (double t = 0.5; t < 19.7; t += 0.25) {
            const double a = rms(alone, t, t + 0.25);
            if (a > 0.15 * loudest) worst = std::max(worst, db(a / std::max(rms(mixed, t, t + 0.25), 1e-6)));
        }
        const ClickReport click = worst_click(mixed, kSampleRate);
        check(worst < 6.0 && click.ratio < kClickThreshold, "  con tres acordes completos, ninguna capa pierde sus notas",
              text("%s: cae %.1f dB como mucho; peor ratio de click %.2f", kInstrumentNames[static_cast<std::size_t>(role_layer(kRoles[target]).instrument)], worst, click.ratio));
    }

    // Cambiar de acorde, de color o de motivo en marcha: sin clicks ni voces de más.
    for (const int role : {0, 1, 3}) {
        auto engine = make_breathing_engine(dawn);
        engine->modulation(0).reverb_send = 0.0f;
        engine->modulation(0).filter_cutoff = 1.0f;
        engine->set_layer(0, role_layer(role));
        const auto x = channel(render(*engine, 16 * 48000, {512}, [&](Engine& e, std::uint32_t frame) {
            if (frame > 0 && frame % (83 * kGrid) == 0) e.set_gesture(0, shape(frame / (83 * kGrid)));
        }), 0);
        const ClickReport click = worst_click(x, kSampleRate);
        check(click.ratio < kClickThreshold && (role == 3 || silences(x, 0.40).empty()), "Herramientas: cambiar de figura en marcha no chasquea ni deja huecos",
              text("%s: peor ratio %.2f en %.2f s", kInstrumentNames[static_cast<std::size_t>(role_layer(role).instrument)], click.ratio, click.seconds));
    }
}

// Para escuchar: acuarela arriba, en el centro y abajo; un motivo corto frente a una frase, y un
// acompañamiento con la primera mitad borrada sobre un bajo entero.
void render_tools(const std::string& wav_path) {
    const Scene dawn = *own_scene(1);
    const double bar = 240.0 / dawn.bpm;
    struct Entry {
        double from, to; // Compases
        int role;
        LayerGesture gesture;
        std::uint32_t mask;
        float pan;
    };
    const Entry entries[] = {{0, 3, 1, shaped(Tone::Light, Voicing::Air), kWhole, 0.0f}, {3, 6, 1, shaped(Tone::Middle, Voicing::Full), kWhole, 0.0f}, {6, 8, 1, shaped(Tone::Dark, Voicing::Root), kWhole, 0.0f},
                             {8, 11, 3, shaped(Tone::Middle, Voicing::Natural, 2.0f), kWhole, 0.15f}, {11, 14, 3, shaped(Tone::Middle), kWhole, 0.15f},
                             {14, 18, 0, {}, kWhole, 0.0f}, {14, 18, 1, shaped(Tone::Middle, Voicing::Full, 8.0f), kFirstHalfGone, -0.25f}, {14, 18, 2, shaped(Tone::Middle, Voicing::Natural, 8.0f, 0.7f), kFirstHalfGone, 0.35f}};
    constexpr float kCutoff[] = {0.55f, 0.45f, 0.75f, 0.65f, 0.82f};
    const auto grid = [&](double bars) { return static_cast<std::uint32_t>(bars * bar * kSampleRate / kGrid) * kGrid; };
    auto engine = make_breathing_engine(dawn);
    int most = 0;
    const auto out = render(*engine, grid(18) + 2 * 48000, {512}, [&](Engine& e, std::uint32_t frame) {
        for (std::size_t l = 0; l < std::size(entries); ++l) {
            const Entry& entry = entries[l];
            if (frame == grid(entry.from)) {
                LayerModulation& m = e.modulation(l);
                m.filter_cutoff = kCutoff[entry.role];
                m.reverb_send = entry.role == 2 ? 0.245f : 0.20f;
                m.expression = 0.55f;
                m.pan = entry.pan;
                LayerConfig layer = gesture_layer(entry.role, entry.gesture);
                layer.phase_mask = entry.mask;
                e.set_layer(l, layer);
            }
            if (frame == grid(entry.to)) e.clear_layer(l);
        }
        most = std::max(most, e.feedback().active_voices.load());
    });
    check(all_finite(out) && peak(out) < 0.5f && peak(out) > 0.05f && most <= static_cast<int>(Engine::kMaxVoices), "Render de herramientas: limpio, sin despertar al limitador",
          text("%.0f s, pico %.1f dBFS, %d voces", static_cast<double>(out.size()) / 2.0 / kSampleRate, db(peak(out)), most));
    check_no_clicks(out, "  sin clicks");
    check(write_wav(wav_path, out), "  WAV", wav_path);
}

// --- Matices: Agua, Eco y Brisa (send_fx.h) -----------------------------------------------

std::vector<float> sine(double hz, double seconds, float amplitude = 0.2f) {
    std::vector<float> x(static_cast<std::size_t>(seconds * kSampleRate));
    for (std::size_t i = 0; i < x.size(); ++i) x[i] = amplitude * static_cast<float>(std::sin(2.0 * std::numbers::pi * hz * static_cast<double>(i) / kSampleRate));
    return x;
}

// Ruido blanco con un generador propio: el mismo en cualquier compilador.
std::vector<float> noise(double seconds, float amplitude) {
    std::vector<float> x(static_cast<std::size_t>(seconds * kSampleRate));
    std::uint32_t state = 0x1234567u;
    for (float& v : x) {
        state = state * 1664525u + 1013904223u;
        v = amplitude * (static_cast<float>(state >> 8) / 8388608.0f - 1.0f);
    }
    return x;
}

std::vector<float> through_water(const std::vector<float>& in, double tail_s = 0.0) {
    WaterBus water;
    water.prepare(kSampleRate);
    std::vector<float> out(in.size() + static_cast<std::size_t>(tail_s * kSampleRate));
    for (std::size_t i = 0; i < out.size(); ++i) out[i] = water.process(i < in.size() ? in[i] : 0.0f);
    return out;
}

double tone_db(const std::vector<float>& x, double hz, double from_s, double window_s) {
    const auto from = static_cast<std::size_t>(from_s * kSampleRate), n = static_cast<std::size_t>(window_s * kSampleRate);
    return db(std::abs(project(x.data() + from, n, hz, kSampleRate, 0.0)) * 4.0 / static_cast<double>(n) + 1e-12);
}

// El agua por dentro: qué deja pasar, cuánto crece y que siempre se apaga.
void test_water_bus() {
    // La octava aguda existe, pero como un hilo por debajo de la nota.
    const auto calm = through_water(sine(440.0, 6.0));
    // Se mide en una banda, no en un punto: la octava llega troceada por sus ventanas.
    const auto band = [&](const std::vector<float>& x, double hz) {
        double power = 0.0;
        for (double offset = -30.0; offset <= 30.0; offset += 2.0) power += std::pow(10.0, tone_db(x, hz + offset, 3.0, 1.0) / 10.0);
        return 10.0 * std::log10(power);
    };
    const double octave = band(calm, 880.0) - band(calm, 440.0);
    check(octave > -30.0 && octave < -8.0, "Agua: la octava aguda es un hilo bajo la nota", text("%.1f dB respecto a ella", octave));
    const double second = band(calm, 1760.0) - band(calm, 440.0);
    check(second < octave - 8.0, "  y no se apila en octavas cada vez mas altas", text("dos octavas arriba, %.1f dB", second));

    // Respuesta por bandas, con la entrada baja para que el techo no intervenga.
    const auto passes = [&](double hz) { return db(rms(through_water(sine(hz, 4.0, 0.004f)), 2.0, 4.0) / (0.004 / std::numbers::sqrt2)); };
    const double low = passes(60.0), centre = passes(700.0), high = passes(9000.0);
    check(low < centre - 14.0 && high < centre - 6.0, "Agua: ni graves que enturbien ni brillo estridente",
          text("60 Hz %.1f dB, 700 Hz %.1f dB, 9 kHz %.1f dB", low, centre, high));

    // El timbre metálico son picos estrechos: con ruido, ningún tercio de octava sobresale de sus vecinos.
    const auto hiss = through_water(noise(12.0, 0.05f));
    double worst_peak = 0.0;
    std::vector<double> levels;
    for (double hz = 350.0; hz < 3500.0; hz *= 1.03) {
        double power = 0.0;
        int count = 0;
        for (double t = 2.0; t < 11.5; t += 0.2, ++count) power += std::pow(10.0, tone_db(hiss, hz, t, 0.2) / 10.0);
        levels.push_back(10.0 * std::log10(power / count));
    }
    for (std::size_t i = 4; i + 4 < levels.size(); ++i) {
        double around = 0.0;
        for (std::size_t j = i - 4; j <= i + 4; ++j) around += levels[j] / 9.0;
        worst_peak = std::max(worst_peak, levels[i] - around);
    }
    check(worst_peak < 6.0, "Agua: sin resonancias metalicas", text("el pico mas agudo sobresale %.1f dB", worst_peak));

    // Techo: de una capa a doce, la entrada sube 21 dB y el agua mucho menos; ni con un minuto de
    // ruido a tope se acumula.
    const double one = rms(through_water(noise(4.0, 0.06f)), 2.0, 4.0), twelve = rms(through_water(noise(4.0, 0.72f)), 2.0, 4.0);
    check(db(twelve / one) < 12.0, "Agua: el techo frena la suma de capas", text("con +21.6 dB de entrada sube %.1f dB", db(twelve / one)));
    const auto flood = through_water(noise(60.0, 1.0f), 12.0);
    const double early = rms(flood, 4.0, 10.0), late = rms(flood, 50.0, 60.0);
    check(all_finite(flood) && std::abs(db(late / early)) < 1.0 && peak(flood) < 1.5f, "Agua: un minuto a tope y no crece", text("de %.4f a %.4f, pico %.2f", early, late, peak(flood)));
    check(db(rms(flood, 63.0, 63.5) / late) < -30.0 && rms(flood, 70.0, 72.0) == 0.0, "  y al callar se apaga hasta el cero exacto",
          text("a los 3 s, %.1f dB", db(rms(flood, 63.0, 63.5) / late)));
}

// Un canal del eco, sin el sonido directo.
std::vector<float> through_echo(const std::vector<float>& in, double tail_s, double bpm, double change_s = -1.0, double new_bpm = 0.0, bool right = false) {
    EchoBus echo;
    echo.prepare(kSampleRate, Engine::kMinBpm);
    echo.set_beat(kSampleRate * 60.0 / bpm);
    std::vector<float> out(in.size() + static_cast<std::size_t>(tail_s * kSampleRate));
    for (std::size_t i = 0; i < out.size(); ++i) {
        if (change_s >= 0.0 && i == static_cast<std::size_t>(change_s * kSampleRate)) echo.set_beat(kSampleRate * 60.0 / new_bpm);
        float l = 0.0f, r = 0.0f;
        const float x = i < in.size() ? in[i] : 0.0f;
        echo.process_add(x, x, l, r);
        out[i] = right ? r : l;
    }
    return out;
}

void test_echo_bus() {
    // Un golpe corto: las repeticiones caen cada tres cuartos de tiempo, cada vez más bajas y oscuras.
    std::vector<float> knock = noise(0.02, 0.3f);
    for (std::size_t i = 0; i < knock.size(); ++i) knock[i] *= static_cast<float>(std::sin(std::numbers::pi * static_cast<double>(i) / static_cast<double>(knock.size())));
    const double step = 0.75 * 60.0 / 100.0;
    const auto left = through_echo(knock, 6.0, 100.0), right = through_echo(knock, 6.0, 100.0, -1.0, 0.0, true);
    std::array<double, 3> heard{}, bright{};
    for (std::size_t k = 0; k < 3; ++k) {
        const double at = static_cast<double>(k + 1) * step;
        heard[k] = rms(left, at, at + 0.03);
        bright[k] = brightness_db(left, at, at + 0.03);
    }
    check(rms(left, 0.0, step - 0.002) == 0.0 && rms(left, step + 0.06, 2.0 * step - 0.002) < 0.01 * heard[0], "Eco: repite cada 3/4 de tiempo y nada mas entre medias");
    check(heard[1] < 0.6 * heard[0] && heard[2] < 0.6 * heard[1] && bright[1] < bright[0] && bright[2] < bright[1], "Eco: cada repeticion, mas tenue y mas oscura",
          text("%.1f y %.1f dB; brillo %.1f, %.1f, %.1f", db(heard[1] / heard[0]), db(heard[2] / heard[0]), bright[0], bright[1], bright[2]));
    const double first = db(rms(left, step, step + 0.03) / rms(right, step, step + 0.03)), next = db(rms(left, 2 * step, 2 * step + 0.03) / rms(right, 2 * step, 2 * step + 0.03));
    check(first > 2.0 && next < first - 1.0, "Eco: rebota de lado a lado", text("L/R %.1f dB y despues %.1f dB", first, next));

    // Cambio de tempo con un tono sostenido: ni click ni cambio de afinación, tampoco durante el fundido.
    // Fundir dos lecturas del mismo tono solo gira un poco su fase (unos cents); una cinta que
    // acelerase para llegar al retardo nuevo lo desafinaría de verdad: es el control.
    const auto tone = sine(330.0, 8.0);
    // Parte de la energía que se sale de los 330 Hz, en ventanas de 50 ms: la afinación de cada
    // instante, también en mitad del fundido.
    const auto off_pitch = [](const std::vector<float>& x) {
        constexpr std::size_t kWindow = 2400;
        double worst = 0.0;
        for (std::size_t start = 187200; start < 230400; start += 480) {
            double energy = 0.0;
            for (std::size_t i = 0; i < kWindow; ++i) {
                const double w = 0.5 - 0.5 * std::cos(2.0 * std::numbers::pi * static_cast<double>(i) / kWindow);
                energy += w * std::pow(static_cast<double>(x[start + i]), 2.0);
            }
            const double tone_energy = std::norm(project(x.data() + start, kWindow, 330.0, kSampleRate, 0.0)) * 2.0 / (0.5 * kWindow);
            worst = std::max(worst, 1.0 - tone_energy / energy);
        }
        return 100.0 * worst;
    };
    std::vector<float> tape(tone.size());
    for (std::size_t i = 0; i < tape.size(); ++i) {
        const double t = static_cast<double>(i) / kSampleRate;
        tape[i] = static_cast<float>(0.2 * std::sin(2.0 * std::numbers::pi * 330.0 * (t - 0.75 + 0.355 * std::clamp((t - 4.0) / 0.18, 0.0, 1.0))));
    }
    check(off_pitch(tape) > 50.0, "Eco: control, una cinta que acelera si se detecta", text("%.0f %% de la energia fuera de tono", off_pitch(tape)));
    for (const auto [from, to] : {std::array{108.0, 60.0}, std::array{60.0, 114.0}, std::array{60.0, 61.0}}) {
        const auto changed = through_echo(tone, 0.0, from, 4.0, to);
        const ClickReport click = worst_click(std::vector<float>(changed.begin() + 3 * 48000, changed.end()), kSampleRate);
        const double worst = off_pitch(changed);
        // Un pitch-shift de cinta movería todo el espectro: fuera del tono no debe aparecer nada.
        double stray = -200.0;
        for (const double hz : {330.0 * from / to, 330.0 * to / from, 250.0, 440.0}) {
            if (std::abs(hz - 330.0) > 20.0) stray = std::max(stray, tone_db(changed, hz, 3.95, 0.3) - tone_db(changed, 330.0, 3.5, 0.3));
        }
        check(click.ratio < kClickThreshold && worst < 3.0 && stray < -30.0, "Eco: el tempo cambia sin click ni desafinar",
              text("%.0f a %.0f: click %.2f; %.2f %% de la energia se mueve; en otros tonos, %.0f dB", from, to, click.ratio, worst, stray));
        const double settled = rms(changed, 7.0, 8.0) / rms(changed, 3.0, 4.0);
        check(std::abs(db(settled)) < 4.0, "  y conserva el nivel", text("%.1f dB", db(settled)));
    }

    // Dos cambios seguidos, el segundo a mitad del fundido: acaba en el último.
    EchoBus echo;
    echo.prepare(kSampleRate, Engine::kMinBpm);
    echo.set_beat(24000.0);
    std::vector<float> out(6 * 48000);
    const auto pulse = noise(0.01, 0.3f);
    for (std::size_t i = 0; i < out.size(); ++i) {
        if (i == 48000) echo.set_beat(48000.0);
        if (i == 50000) echo.set_beat(30000.0);
        float l = 0.0f, r = 0.0f;
        const float x = i < 40000 ? 0.05f * tone[i] : (i >= 3 * 48000 && i - 3 * 48000 < pulse.size() ? pulse[i - 3 * 48000] : 0.0f);
        echo.process_add(x, x, l, r);
        out[i] = l;
    }
    const auto loudest = std::max_element(out.begin() + 3 * 48000, out.begin() + 4 * 48000, [](float a, float b) { return std::abs(a) < std::abs(b); }) - out.begin() - 3 * 48000;
    check(std::abs(static_cast<double>(loudest) - 22500.0) < 700.0, "Eco: dos cambios seguidos acaban en el ultimo", text("repite a las %d muestras de 22500", static_cast<int>(loudest)));
}

void test_breeze_bus() {
    const auto through = [](const std::vector<float>& in, std::vector<float>& right) {
        BreezeBus breeze;
        breeze.prepare(kSampleRate);
        std::vector<float> left(in.size());
        right.assign(in.size(), 0.0f);
        for (std::size_t i = 0; i < in.size(); ++i) breeze.process_add(in[i], in[i], left[i], right[i]);
        return left;
    };
    std::vector<float> right;
    const auto left = through(sine(523.25, 8.0), right);
    double side = 0.0, mid = 0.0;
    for (std::size_t i = 48000; i < left.size(); ++i) {
        side += std::pow(left[i] - right[i], 2.0);
        mid += std::pow(left[i] + right[i], 2.0);
    }
    check(side > 0.1 * mid, "Brisa: abre el estereo", text("lados %.1f dB respecto al centro", 10.0 * std::log10(side / mid)));
    // Se mueve, pero sin desafinar: el centro de la nota sigue en su sitio.
    double low = 0.0, high = 0.0, sum = 0.0;
    int count = 0;
    std::vector<float> mix(left.size());
    const auto dry = sine(523.25, 8.0);
    for (std::size_t i = 0; i < mix.size(); ++i) mix[i] = dry[i] + left[i];
    for (double t = 1.0; t < 7.5; t += 0.1, ++count) {
        const std::vector<float> slice(mix.begin() + static_cast<std::ptrdiff_t>(t * kSampleRate), mix.end());
        const double c = cents(measure_hz(slice, kSampleRate), 523.25);
        low = std::min(low, c);
        high = std::max(high, c);
        sum += c;
    }
    check(high - low > 3.0 && high - low < 45.0 && std::abs(sum / count) < 4.0, "Brisa: tiembla sin desafinar", text("de %.1f a %.1f cents, media %.1f", low, high, sum / count));
    std::vector<float> unused;
    const double deep = db(rms(through(sine(65.4, 4.0), unused), 1.0, 4.0) / rms(through(sine(523.25, 4.0), unused), 1.0, 4.0));
    check(deep < -12.0, "Brisa: los graves no se mueven", text("Do grave, %.1f dB", deep));
}

enum class Tint { Water, Echo, Breeze };
constexpr std::array<const char*, 3> kTintNames{"Agua", "Eco", "Brisa"};

std::atomic<float>& send_of(Engine& engine, std::size_t layer, Tint tint) {
    LayerModulation& m = engine.modulation(layer);
    return tint == Tint::Water ? m.send_water : tint == Tint::Echo ? m.send_echo : m.send_breeze;
}

void fx_layer(Engine& engine, std::size_t index, int role, float pan) {
    constexpr float kCutoff[] = {0.55f, 0.45f, 0.75f, 0.65f, 0.82f};
    LayerModulation& m = engine.modulation(index);
    m.filter_cutoff = kCutoff[role];
    m.reverb_send = 0.15f;
    m.expression = 0.55f;
    m.pan = pan;
    engine.set_layer(index, role_layer(role));
}

void test_tints_in_engine() {
    const Scene dawn = *own_scene(1);
    const auto play = [&](int role, const Automation& automation, const std::vector<std::uint32_t>& blocks = {512}, std::uint32_t frames = 14 * 48000) {
        auto engine = make_breathing_engine(dawn);
        fx_layer(*engine, 0, role, 0.0f);
        return render(*engine, frames, blocks, automation);
    };
    const auto difference = [](const std::vector<float>& a, const std::vector<float>& b) {
        std::vector<float> d(a.size());
        for (std::size_t i = 0; i < d.size(); ++i) d[i] = a[i] - b[i];
        return d;
    };
    for (int role = 0; role < kRoleCount; ++role) {
        const auto plain = play(role, {});
        for (const Tint tint : {Tint::Water, Tint::Echo, Tint::Breeze}) {
            // Entra a los 2 s y sale a los 7.
            const auto tinted = play(role, [&](Engine& e, std::uint32_t frame) {
                if (frame == 188 * kGrid) send_of(e, 0, tint) = 1.0f;
                if (frame == 656 * kGrid) send_of(e, 0, tint) = 0.0f;
            });
            const auto added = channel(difference(tinted, plain), 0);
            const double level = db(rms(added, 3.0, 7.0) / (rms(channel(plain, 0), 3.0, 7.0) + 1e-9));
            const bool untouched = std::equal(plain.begin(), plain.begin() + 188 * kGrid * 2, tinted.begin());
            const double after = rms(added, 13.0, 14.0);
            // El clarinete puede estar descansando: su nivel se mira en la escena, no aquí.
            check(untouched && after < 1.0e-5 && (role == 3 || (level > -22.0 && level < 0.0)), "Matiz: se oye al pintarlo y no deja rastro al quitarlo",
                  text("%s en %s: %.1f dB; 6 s despues, %.1e", kTintNames[static_cast<std::size_t>(tint)], kInstrumentNames[static_cast<std::size_t>(role_layer(role).instrument)], level, after));
            // Lo que se añade, a solas: ahí un click no puede esconderse.
            const ClickReport click = worst_click(added, kSampleRate);
            const ClickReport whole = worst_click(channel(tinted, 0), kSampleRate);
            const ClickReport bare = worst_click(channel(plain, 0), kSampleRate);
            check(whole.ratio < std::max(kClickThreshold, 1.1 * bare.ratio) && click.ratio < 4.5, "  entra y sale sin click", text("peor ratio %.2f (a solas, %.2f en %.2f s)", whole.ratio, click.ratio, click.seconds));
        }
    }

    // Los tres a la vez, con la escena cambiando de tempo: no depende del tamaño de bloque.
    const Scene mist = *own_scene(2);
    const auto session = [&](Engine& e, std::uint32_t frame) {
        const std::uint32_t tick = frame / kGrid;
        if (tick == 0) for (std::size_t l = 1; l < 5; ++l) fx_layer(e, l, static_cast<int>(l), 0.2f * static_cast<float>(l) - 0.5f);
        if (tick % 40 == 0) {
            for (std::size_t l = 0; l < 5; ++l) {
                for (const Tint tint : {Tint::Water, Tint::Echo, Tint::Breeze}) send_of(e, l, tint) = (tick / 40 + l + static_cast<std::size_t>(tint)) % 3 == 0 ? 0.9f : 0.0f;
            }
        }
        if (tick == 300) e.set_scene(mist);
        if (tick == 700) e.clear_layer(2);
    };
    const auto reference = play(0, session);
    std::size_t differing = 0;
    for (const auto& blocks : {std::vector<std::uint32_t>{64}, std::vector<std::uint32_t>{1, 37, 211, 480, 7, 128}}) {
        const auto other = play(0, session, blocks);
        for (std::size_t i = 0; i < other.size(); ++i) differing += other[i] != reference[i];
    }
    check(differing == 0, "Matices: identico con bloques de 64, 512 e irregulares", text("%zu muestras distintas", differing));
    check_no_clicks(reference, "  sin clicks al mezclarlos y cambiar de tempo");

    // En pausa la cola se apaga, y un slot reutilizado no hereda nada si su envío es 0.
    const auto broken = play(1, [](Engine& e, std::uint32_t frame) {
        const float bad[] = {std::numeric_limits<float>::quiet_NaN(), std::numeric_limits<float>::infinity(), -5.0f, 1.0e30f};
        for (const Tint tint : {Tint::Water, Tint::Echo, Tint::Breeze}) send_of(e, 0, tint) = bad[(frame / kGrid) % 4];
        if (frame == 300 * kGrid) e.set_playing(false);
    });
    check(all_finite(broken) && peak(broken) < 1.0f && rms(channel(broken, 0), 12.0, 14.0) < 1.0e-6, "Matices: envios imposibles y pausa", text("pico %.3f", peak(broken)));

    // Lienzo lleno con todo pintado: el techo del agua y el limitador, sin apuros.
    const auto full = [&](std::initializer_list<Tint> tints, double& ms, int& most) {
        auto engine = make_breathing_engine(dawn);
        for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
            fx_layer(*engine, l, static_cast<int>(l) % kRoleCount, static_cast<float>(l) / 5.5f - 1.0f);
            for (const Tint tint : tints) send_of(*engine, l, tint) = 1.0f;
        }
        const auto start = std::chrono::steady_clock::now();
        auto out = render(*engine, 30 * 48000, {512}, [&](Engine& e, std::uint32_t) { most = std::max(most, e.feedback().active_voices.load()); });
        ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count() / 30.0;
        return out;
    };
    double plain_ms = 0.0, water_ms = 0.0, all_ms = 0.0;
    int most = 0;
    const auto bare = full({}, plain_ms, most), flooded = full({Tint::Water}, water_ms, most), all = full({Tint::Water, Tint::Echo, Tint::Breeze}, all_ms, most);
    const auto wet = channel(difference(flooded, bare), 0);
    check(std::abs(db(rms(wet, 20.0, 30.0) / rms(wet, 4.0, 14.0))) < 5.0 && db(rms(channel(flooded, 0), 4.0, 30.0) / rms(channel(bare, 0), 4.0, 30.0)) < 3.0,
          "Agua en doce capas: no se acumula ni tapa la musica", text("del principio al final %.1f dB; la mezcla sube %.1f dB", db(rms(wet, 20.0, 30.0) / rms(wet, 4.0, 14.0)), db(rms(channel(flooded, 0), 4.0, 30.0) / rms(channel(bare, 0), 4.0, 30.0))));
    check(all_finite(all) && peak(all) < 0.98f && most <= static_cast<int>(Engine::kMaxVoices), "Los tres en doce capas: sin saturar",
          text("pico %.1f dBFS (sin matices %.1f), %d voces; %.1f, %.1f y %.1f ms de CPU por segundo", db(peak(all)), db(peak(bare)), most, plain_ms, water_ms, all_ms));
}

// Para escuchar: cada matiz entra y sale sobre lo mismo que se acaba de oír seco; el Eco, además,
// cruza un cambio de tempo. Al final, seis capas con Agua a la vez.
void render_tints(const std::string& wav_path) {
    const Scene dawn = *own_scene(1), mist = *own_scene(2); // 96 y 60 BPM
    auto engine = make_breathing_engine(dawn);
    const auto at = [](double seconds) { return static_cast<std::uint32_t>(seconds * kSampleRate / kGrid) * kGrid; };
    // Arpa y viola: ataques para el Eco, algo sostenido para el Agua y la Brisa.
    const auto out = render(*engine, at(74.0), {512}, [&](Engine& e, std::uint32_t frame) {
        const auto tint = [&](Tint which, double from, double to, float amount) {
            if (frame == at(from)) for (std::size_t l = 0; l < 2; ++l) send_of(e, l, which) = amount;
            if (frame == at(to)) for (std::size_t l = 0; l < 2; ++l) send_of(e, l, which) = 0.0f;
        };
        if (frame == 0) {
            fx_layer(e, 0, 2, -0.25f);
            fx_layer(e, 1, 1, 0.25f);
        }
        tint(Tint::Water, 5.0, 14.0, 0.9f);
        tint(Tint::Echo, 19.0, 37.0, 0.9f);
        if (frame == at(27.0)) e.set_scene(mist);
        tint(Tint::Breeze, 41.0, 50.0, 0.9f);
        if (frame == at(50.5)) for (std::size_t l = 0; l < 2; ++l) e.modulation(l).expression = 0.40f;
        if (frame == at(53.0)) for (std::size_t l = 2; l < 6; ++l) fx_layer(e, l, static_cast<int>(l == 2 ? 0 : l == 3 ? 3 : l == 4 ? 4 : 2), 0.35f * static_cast<float>(l) - 1.2f), e.modulation(l).expression = 0.40f;
        if (frame == at(56.0)) for (std::size_t l = 0; l < 6; ++l) send_of(e, l, Tint::Water) = 1.0f;
        if (frame == at(68.0)) for (std::size_t l = 0; l < 6; ++l) send_of(e, l, Tint::Water) = 0.0f;
        if (frame == at(70.0)) e.set_playing(false);
    });
    check(all_finite(out) && peak(out) < 0.5f && peak(out) > 0.05f, "Render de matices: limpio, sin despertar al limitador", text("%.0f s, pico %.1f dBFS", static_cast<double>(out.size()) / 2.0 / kSampleRate, db(peak(out))));
    check_no_clicks(out, "  sin clicks");
    check(write_wav(wav_path, out), "  WAV", wav_path);
}

// --- Espejo: apertura -----------------------------------------------------------------------------

void test_spread() {
    // Seis notas sueltas, con silencio entre ellas: cada una a un lado, empezando por la izquierda.
    LayerConfig steps = sustained_layer();
    steps.pattern = MidiPattern(Mode::AMinor, 8.0);
    for (int i = 0; i < 6; ++i) steps.pattern.add({static_cast<double>(i), 0.4, {}, 0.8f});
    const auto lean = [&](float pan, float spread) { // dB de izquierda sobre derecha, nota a nota
        auto engine = make_layer_engine(steps);
        engine->modulation(0).pan = pan;
        engine->modulation(0).spread = spread;
        render(*engine, 8 * 24000, {512}); // La primera vuelta coloca los lados
        const auto out = render(*engine, 6 * 24000, {512});
        std::array<double, 6> by{};
        for (std::size_t i = 0; i < by.size(); ++i) {
            const double from = 0.5 * static_cast<double>(i) + 0.05;
            by[i] = db(rms(channel(out, 0), from, from + 0.15) / rms(channel(out, 1), from, from + 0.15));
        }
        return by;
    };
    const auto wide = lean(0.0f, 1.0f), half = lean(0.0f, 0.4f), shut = lean(0.0f, 0.0f), aside = lean(0.5f, 0.4f);
    bool turns = true, milder = true, still = true, around = true;
    for (std::size_t i = 0; i < wide.size(); ++i) {
        const double sign = i % 2 == 0 ? 1.0 : -1.0;
        turns = turns && sign * wide[i] > 10.0 && std::abs(wide[i] + wide[(i + 1) % 6]) < 1.0;
        milder = milder && sign * half[i] > 3.0 && sign * half[i] < sign * wide[i] - 3.0;
        still = still && std::abs(shut[i]) < 0.01;
        around = around && aside[i] < shut[i] && sign * (aside[i] - aside[(i + 1) % 6]) > 6.0;
    }
    check(turns && still, "Apertura: una nota a cada lado, por igual; cerrada, todas en su sitio", text("%+.1f, %+.1f, %+.1f, %+.1f, %+.1f y %+.1f dB", wide[0], wide[1], wide[2], wide[3], wide[4], wide[5]));
    check(milder && around, "  a medias se abre menos, y siempre alrededor del paneo", text("a 0.4: %+.1f y %+.1f dB; con paneo 0.5: %+.1f y %+.1f dB", half[0], half[1], aside[0], aside[1]));

    // Un acorde se reparte: La y Mi a la vez, cada una por su canal.
    LayerConfig chord = sustained_layer();
    chord.pattern = MidiPattern(Mode::AMinor, 64.0);
    chord.pattern.add({0.0, 63.0, {}, 0.8f});
    chord.pattern.add({0.0, 63.0, {NoteRef::ChordTone, 2}, 0.8f});
    auto pair = make_layer_engine(chord);
    pair->modulation(0).spread = 1.0f;
    const auto both = render(*pair, 2 * 48000, {512});
    const auto tone = [&](std::size_t side, double hz) { return std::abs(project(channel(both, side).data() + 48000, 24000, hz, kSampleRate, 0.0)); };
    const double low = db(tone(0, midi_hz(57)) / tone(1, midi_hz(57))), high = db(tone(1, midi_hz(64)) / tone(0, midi_hz(64)));
    check(low > 9.0 && high > 12.0, // Los graves tiran al centro
          "Apertura: las voces de un acorde se reparten entre los dos lados", text("La3 %.1f dB a la izquierda, Mi4 %.1f dB a la derecha", low, high));

    // Cada papel, con respiración: mismo volumen abierto que cerrado, y el suelo no se mueve.
    const Scene embers = *own_scene(0), dawn = *own_scene(1), mist = *own_scene(2);
    const auto solo = [&](int role, const LayerGesture& gesture, float spread, std::uint32_t seconds) {
        auto engine = make_breathing_engine(embers);
        LayerConfig layer = role_layer(role);
        layer.gesture = gesture;
        engine->modulation(0).reverb_send = 0.0f;
        engine->modulation(0).expression = 0.55f;
        engine->modulation(0).spread = spread;
        engine->set_layer(0, layer);
        return render(*engine, seconds * 48000, {512});
    };
    const auto power = [](const std::vector<float>& x) {
        double sum = 0.0;
        for (const float v : x) sum += static_cast<double>(v) * v;
        return std::sqrt(sum);
    };
    LayerGesture pedal;
    pedal.held = true;
    check(solo(0, {}, 1.0f, 12) == solo(0, {}, 0.0f, 12) && solo(1, pedal, 1.0f, 12) == solo(1, pedal, 0.0f, 12),
          "Apertura: cello y nota pedal, identicos bit a bit a no tenerla");
    for (int role = 1; role < kRoleCount; ++role) {
        const auto closed = solo(role, {}, 0.0f, 30), open = solo(role, {}, 1.0f, 30);
        const double change = db(power(open) / power(closed));
        const auto left = channel(open, 0), right = channel(open, 1);
        const double balance = db(power(left) / power(right));
        check(std::abs(change) < 0.8 && std::abs(balance) < 4.0 && channel(closed, 0) == channel(closed, 1), "Apertura: ni mas fuerte ni mas floja, y repartida",
              text("%s: %+.2f dB; izquierda sobre derecha, %+.1f dB", kInstrumentNames[static_cast<std::size_t>(role_layer(role).instrument)], change, balance));
        const ClickReport click = worst_click(left, kSampleRate), other = worst_click(right, kSampleRate), bare = worst_click(channel(closed, 0), kSampleRate);
        check(std::max(click.ratio, other.ratio) < std::max(kClickThreshold, 1.15 * bare.ratio), "  sin clicks", text("peor ratio %.2f (cerrada, %.2f)", std::max(click.ratio, other.ratio), bare.ratio));
    }

    // Abrir y cerrar en marcha, con altas, bajas, otro instrumento en la misma ranura, todos los FX y otra escena.
    const auto session = [&](Engine& e, std::uint32_t frame) {
        const std::uint32_t tick = frame / kGrid;
        ensemble_session(e, frame);
        for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
            e.modulation(l).spread = (tick / 90 + l) % 3 == 0 ? 0.0f : 0.5f + 0.5f * std::sin(static_cast<float>(tick) * 0.03f + static_cast<float>(l));
            e.modulation(l).send_echo = l % 4 == 1 ? 0.5f : 0.0f;
        }
        if (tick == 260) e.clear_layer(2);
        if (tick == 330) e.set_layer(2, role_layer(3));
        if (tick == 420) e.set_layer(1, role_layer(4));
        if (tick == 500) e.set_scene(mist);
        if (tick == 800) e.set_playing(false);
        if (tick == 840) e.set_playing(true);
    };
    const auto run = [&](const std::vector<std::uint32_t>& blocks) { return render(*make_breathing_engine(dawn), 12 * 48000, blocks, session); };
    const auto reference = run({512});
    check(run({64}) == reference && run({1, 37, 211, 480, 7, 128}) == reference, "Apertura: identica con bloques de 64, 512 e irregulares");
    check_no_clicks(reference, "  sin clicks al abrir, cerrar y cambiar de capa");
    check(all_finite(reference) && peak(reference) < 1.0f, "  sin NaN ni clipping", text("pico %.3f", peak(reference)));

    // Al cerrarse vuelve al centro, igual que tras mover el paneo: el suavizado se queda siempre a unas
    // cienmilésimas de su destino.
    const auto apart_after = [&](std::atomic<float> LayerModulation::*parameter) {
        auto engine = make_layer_engine(steps);
        const auto out = render(*engine, 8 * 48000, {512}, [&](Engine& e, std::uint32_t frame) { e.modulation(0).*parameter = frame < 200 * kGrid ? 1.0f : 0.0f; });
        double apart = 0.0;
        for (std::size_t i = 2 * 5 * 48000; i < out.size(); i += 2) apart = std::max(apart, static_cast<double>(std::abs(out[i] - out[i + 1])));
        return apart / peak(out);
    };
    const double after_spread = apart_after(&LayerModulation::spread), after_pan = apart_after(&LayerModulation::pan);
    check(after_spread < 2.0 * after_pan && db(after_spread) < -70.0, "Apertura: al cerrarla, todo vuelve al centro", text("%.0f dB; tras mover el paneo, %.0f dB", db(after_spread), db(after_pan)));

    auto broken = make_layer_engine(steps);
    const auto odd = render(*broken, 4 * 48000, {512}, [](Engine& e, std::uint32_t frame) {
        const float bad[] = {std::numeric_limits<float>::quiet_NaN(), std::numeric_limits<float>::infinity(), -5.0f, 1.0e30f};
        e.modulation(0).spread = bad[(frame / kGrid / 20) % 4];
    });
    check(all_finite(odd) && peak(odd) < 1.0f && peak(odd) > 0.01f, "Apertura: aguanta valores imposibles");

    // Lienzo lleno, las doce abiertas: ni una voz más, ni satura. Y lo que cuesta.
    const auto full = [&](float spread, double& ms, int& most) {
        auto engine = make_breathing_engine(dawn);
        for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
            engine->modulation(l).spread = spread;
            fx_layer(*engine, l, static_cast<int>(l) % kRoleCount, 0.0f);
        }
        const auto start = std::chrono::steady_clock::now();
        auto out = render(*engine, 20 * 48000, {512}, [&](Engine& e, std::uint32_t) { most = std::max(most, e.feedback().active_voices.load()); });
        ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count() / 20.0;
        return out;
    };
    double closed_ms = 0.0, open_ms = 0.0;
    int closed_most = 0, open_most = 0;
    const auto shut_all = full(0.0f, closed_ms, closed_most), open_all = full(1.0f, open_ms, open_most);
    check(open_most == closed_most && peak(open_all) < 0.98f && std::abs(db(power(open_all) / power(shut_all))) < 1.0, "Apertura en doce capas: las mismas voces y el mismo volumen",
          text("%d voces, %+.2f dB, pico %.1f dBFS (cerradas %.1f); %.1f ms de CPU por segundo (cerradas %.1f)", open_most, db(power(open_all) / power(shut_all)), db(peak(open_all)), db(peak(shut_all)), open_ms, closed_ms));
}

// --- Espejo: la voz que refleja a su capa ----------------------------------------------------------

void test_mirror_rules() {
    // Todas las notas que tocan los cuatro papeles, con varias formas de trazo, en todas las escenas.
    std::array<int, kRoleCount> notes{}, missing{}, opposed{}, moves{};
    int foreign = 0, crossing = 0, close = 0, outside = 0, late = 0;
    for (const Scene& scene : test_scenes()) {
        for (const LayerGesture& gesture : {LayerGesture{}, LayerGesture{6, 1.0f, 0.9f}, LayerGesture{-6, 1.0f, 0.9f}, shaped(Tone::Dark, Voicing::Natural, 4.0f, 0.8f), shaped(Tone::Light, Voicing::Natural, 2.0f, 0.8f)}) {
            const Scene own = [&] {
                Scene copy = scene;
                for (LayerConfig& part : copy.parts) part.gesture = limit_gesture(gesture, part.instrument);
                return copy;
            }();
            for (int role = 1; role < kRoleCount; ++role) {
                const auto r = static_cast<std::size_t>(role);
                const LayerConfig& part = own.parts[r];
                const PitchRange range = gesture_range(part.instrument);
                const BreathNote* before = nullptr;
                int before_mirror = 0;
                const auto played = perform(own, role, 7, 64.0);
                for (const BreathNote& note : played.notes) {
                    const int sounding[] = {note.midi};
                    const auto mirrored = mirror_note(note, part, own.harmony, sounding);
                    ++notes[r];
                    if (!mirrored) {
                        ++missing[r];
                        before = nullptr;
                        continue;
                    }
                    const Chord& chord = own.harmony.chord_at(note.start + 1.0e-6);
                    const auto belongs = [](const Chord& c, int midi) {
                        for (int i = 0; i < c.tone_count; ++i) {
                            if ((c.root_pc + c.scale[static_cast<std::size_t>(c.tones[static_cast<std::size_t>(i)])]) % 12 == midi % 12) return true;
                        }
                        return false;
                    };
                    foreign += !belongs(chord, mirrored->midi);
                    close += std::abs(mirrored->midi - note.midi) < 3;
                    outside += mirrored->midi < range.low || mirrored->midi > range.high;
                    late += mirrored->start != note.start || mirrored->end() > note.end() + 1.0e-9 || mirrored->duration <= 0.0;
                    for (double beat = note.start + 0.01; beat < mirrored->end() - 0.01; beat += 0.05) crossing += !belongs(own.harmony.chord_at(beat), mirrored->midi);
                    if (before && std::abs(note.midi - before->midi) >= 3) {
                        ++moves[r];
                        opposed[r] += (note.midi - before->midi) * (mirrored->midi - before_mirror) <= 0;
                    }
                    before = &note;
                    before_mirror = mirrored->midi;
                }
            }
        }
    }
    check(foreign == 0 && crossing == 0, "Voz espejo: siempre dentro del acorde, y no cruza a uno que no es suyo", text("%d ajenas, %d instantes fuera", foreign, crossing));
    check(close == 0 && outside == 0 && late == 0, "  sin rozar a la nota que refleja, en su registro y a la vez que ella", text("%d, %d y %d", close, outside, late));
    for (std::size_t r = 1; r < kRoleCount; ++r) {
        const double present = 100.0 - 100.0 * missing[r] / notes[r], contrary = 100.0 * opposed[r] / std::max(moves[r], 1);
        check(present > 90.0 && contrary > 90.0, "Voz espejo: si la melodia sube, ella baja",
              text("%s: %.0f %% de %d notas con reflejo; %.0f %% de %d saltos, al contrario", kInstrumentNames[static_cast<std::size_t>(role_layer(static_cast<int>(r)).instrument)], present, notes[r], contrary, moves[r]));
    }
}

void test_mirror_audio() {
    const Scene embers = *own_scene(0), dawn = *own_scene(1), mist = *own_scene(2);
    LayerGesture mirrored;
    mirrored.mirror_voice = true;
    LayerGesture pedal;
    pedal.held = true;
    LayerGesture mirrored_pedal = pedal;
    mirrored_pedal.mirror_voice = true;
    const auto solo = [&](int role, const LayerGesture& gesture, float spread = 0.0f) {
        auto engine = make_breathing_engine(embers);
        engine->modulation(0).reverb_send = 0.0f;
        engine->modulation(0).expression = 0.55f;
        engine->modulation(0).spread = spread;
        engine->set_layer(0, gesture_layer(role, gesture));
        return render(*engine, 24 * 48000, {512});
    };
    check(solo(0, mirrored) == solo(0, {}) && solo(1, mirrored_pedal) == solo(1, pedal), "Voz espejo: ni el cello ni una nota pedal la llevan");
    for (int role = 1; role < kRoleCount; ++role) {
        const auto plain = solo(role, {}), with = solo(role, mirrored), wide = solo(role, mirrored, 1.0f);
        std::vector<float> added(plain.size());
        for (std::size_t i = 0; i < added.size(); ++i) added[i] = with[i] - plain[i];
        const double level = db(rms(channel(added, 0), 0.0, 24.0) / rms(channel(plain, 0), 0.0, 24.0));
        const double balance = db(rms(channel(wide, 0), 0.0, 24.0) / rms(channel(wide, 1), 0.0, 24.0));
        check(level > -12.0 && level < 0.0 && std::abs(balance) < 9.0, "Voz espejo: se oye, por debajo de su melodia",
              text("%s: %.1f dB; abierta, izquierda sobre derecha %+.1f dB", kInstrumentNames[static_cast<std::size_t>(role_layer(role).instrument)], level, balance));
        const ClickReport click = worst_click(channel(with, 0), kSampleRate), bare = worst_click(channel(plain, 0), kSampleRate);
        check(click.ratio < std::max(kClickThreshold, 1.15 * bare.ratio), "  sin clicks", text("peor ratio %.2f (sin ella, %.2f)", click.ratio, bare.ratio));
    }

    // Nunca le quita el sitio a nadie. Una capa sin espejo, con otras once hasta llenar las 24 voces: su
    // nivel, que es solo suyo, debe ser el mismo en todo momento tengan espejo o no.
    double worst = 0.0; // Las voces se suman en otro orden: queda el redondeo
    int most = 0, crowded = 0;
    for (int watched = 0; watched < kRoleCount; ++watched) {
        const auto run = [&](bool mirror) {
            auto engine = make_breathing_engine(embers);
            for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
                engine->modulation(l).expression = 0.18f;
                LayerGesture gesture;
                gesture.density = 1.0f;
                gesture.mirror_voice = mirror && l > 0;
                engine->set_layer(l, gesture_layer(l == 0 ? watched : static_cast<int>(l) % kRoleCount, gesture));
            }
            std::vector<float> levels;
            render(*engine, 24 * 48000, {128}, [&](Engine& e, std::uint32_t) {
                levels.push_back(e.feedback().layer_level[0].load());
                if (!mirror) return;
                most = std::max(most, e.feedback().active_voices.load());
                crowded += e.feedback().active_voices.load() == static_cast<int>(Engine::kMaxVoices);
            });
            return levels;
        };
        const auto alone = run(false), among = run(true);
        for (std::size_t i = 0; i < alone.size(); ++i) worst = std::max(worst, static_cast<double>(std::abs(alone[i] - among[i]) / peak(alone)));
        check(peak(alone) > 0.005f, "  control: la capa vigilada suena", kInstrumentNames[static_cast<std::size_t>(role_layer(watched).instrument)]);
    }
    check(db(worst) < -90.0 && most <= static_cast<int>(Engine::kMaxVoices) && crowded > 50, "Voz espejo: con las 24 voces llenas no quita ni una nota",
          text("su nivel cambia %.0f dB; %d voces como mucho, llenas en %d bloques", db(worst), most, crowded));

    // Entra y sale en marcha, con altas, bajas, máscara, pausa y otra escena.
    const auto session = [&](Engine& e, std::uint32_t frame) {
        const std::uint32_t tick = frame / kGrid;
        ensemble_session(e, frame);
        for (std::size_t l = 0; l < kRoleCount; ++l) {
            e.modulation(l).spread = 0.8f;
            LayerGesture gesture = shaped(l % 2 ? Tone::Light : Tone::Natural, Voicing::Natural, 0.0f, 0.8f);
            gesture.mirror_voice = (tick / 130 + l) % 3 != 0;
            if (tick % 130 == 65) e.set_gesture(l, gesture);
        }
        if (tick == 300) e.set_phase_mask(3, 0xF0F0F0F0u);
        if (tick == 420) e.clear_layer(2);
        if (tick == 500) e.set_scene(mist);
        if (tick == 700) e.set_layer(2, gesture_layer(3, mirrored));
        if (tick == 800) e.set_playing(false);
        if (tick == 840) e.set_playing(true);
    };
    const auto run = [&](const std::vector<std::uint32_t>& blocks) { return render(*make_breathing_engine(dawn), 12 * 48000, blocks, session); };
    const auto reference = run({512});
    check(run({64}) == reference && run({1, 37, 211, 480, 7, 128}) == reference, "Voz espejo: identica con bloques de 64, 512 e irregulares");
    check_no_clicks(reference, "  sin clicks al ponerla, quitarla y cambiar de escena");
    check(all_finite(reference) && peak(reference) < 1.0f, "  sin NaN ni clipping", text("pico %.3f", peak(reference)));
}

// Para escuchar, mejor con auriculares: cada instrumento abierto, como a 2x, y a mitad con su voz espejo, como a
// 4x. Al final, los cinco; y por último, como a 6x: abiertos y con un Eco mínimo, sin voz espejo.
void render_mirror(const std::string& wav_path) {
    constexpr double kEach = 14.0, kAll = 24.0, kMandala = 14.0;
    constexpr float kOpen = 0.8f, kEcho = 0.25f; // Lo que manda el lienzo (mirror.gd)
    const auto at = [](double seconds) { return static_cast<std::uint32_t>(seconds * kSampleRate / kGrid) * kGrid; };
    LayerGesture mirrored;
    mirrored.mirror_voice = true;
    auto engine = make_breathing_engine(*own_scene(1)); // Alba
    const auto out = render(*engine, at(4.0 * kEach + kAll + kMandala + 4.0), {512}, [&](Engine& e, std::uint32_t frame) {
        constexpr int kOrder[] = {2, 1, 3, 4}; // Arpa, viola, clarinete y celesta
        for (std::size_t i = 0; i < 4; ++i) {
            const double from = kEach * static_cast<double>(i);
            if (frame == at(from)) e.modulation(i).spread = kOpen, fx_layer(e, i, kOrder[i], 0.0f);
            if (frame == at(from + 0.5 * kEach)) e.set_gesture(i, mirrored);
            if (frame == at(from + 0.5 * kEach)) e.touch_layer(i); // Que el clarinete no esté descansando
            if (frame == at(from + kEach - 0.3)) e.clear_layer(i);
        }
        const double all = 4.0 * kEach;
        if (frame == at(all)) for (std::size_t l = 0; l < kRoleCount; ++l) e.modulation(5 + l).spread = kOpen, fx_layer(e, 5 + l, static_cast<int>(l), 0.0f);
        if (frame == at(all + 0.5 * kAll)) for (std::size_t l = 0; l < kRoleCount; ++l) e.set_gesture(5 + l, mirrored);
        if (frame == at(all + kAll)) for (std::size_t l = 0; l < kRoleCount; ++l) e.modulation(5 + l).send_echo = kEcho, e.set_gesture(5 + l, {});
        if (frame == at(all + kAll + kMandala)) e.set_playing(false);
    });
    check(all_finite(out) && peak(out) < 0.7f && peak(out) > 0.05f, "Render del espejo: limpio", text("%.0f s, pico %.1f dBFS", static_cast<double>(out.size()) / 2.0 / kSampleRate, db(peak(out))));
    check_no_clicks(out, "  sin clicks");
    check(write_wav(wav_path, out), "  WAV", wav_path);
}

} // namespace

// --- Secciones A y B -------------------------------------------------------------------------------

struct Order {
    const char* name;
    std::vector<int> sections;
};
const Order kOrders[] = {{"A A B A", {0, 0, 1, 0}}, {"A A B B", {0, 0, 1, 1}}, {"A B A", {0, 1, 0}}, {"A B", {0, 1}}};

// Material propio: A da vueltas en torno a La menor; B se abre por quintas y vuelve por el Mi7.
SceneSpec suite_spec(const std::vector<int>& order) {
    struct ChordText {
        double beats;
        int root, bass;
        std::vector<int> tones;
    };
    const auto spell = [](const std::vector<ChordText>& chords) {
        std::vector<ProgressionStep> steps;
        for (const ChordText& c : chords) steps.push_back({*make_chord(c.root, c.bass, c.tones, kNaturals), c.beats});
        return steps;
    };
    SceneSpec spec{"suite", Mode::AMinor, 96.0, spell({{4, 9, 9, {9, 0, 4, 11}}, {4, 5, 5, {5, 9, 0, 4}}, {4, 0, 4, {0, 4, 7, 2}}, {2, 7, 7, {7, 0, 2}}, {2, 7, 7, {7, 11, 2}}})};
    spec.steps_b = spell({{4, 2, 2, {2, 5, 9, 0, 4}}, {4, 7, 7, {7, 11, 2, 5, 9}}, {4, 0, 0, {0, 4, 7, 11, 2}}, {2, 5, 5, {5, 9, 0, 4}}, {2, 4, 4, {4, 8, 11, 2}}});
    spec.order = order;
    return spec;
}

SceneSpec joined(const SceneSpec& a, const SceneSpec& b, const std::vector<int>& order) {
    SceneSpec spec = a;
    spec.steps_b = b.steps;
    spec.order = order;
    return spec;
}

// Una de las dos secciones como escena suelta.
Scene section_of(const SceneSpec& spec, const Scene& suite, int section) {
    Scene alone = suite;
    alone.harmony.set_progression(section == 0 ? spec.steps : spec.steps_b, spec.mode);
    for (std::size_t role = 0; section == 1 && role < alone.parts.size(); ++role) alone.parts[role].pattern = suite.parts_b[role];
    return alone;
}

// Las parejas con las que se prueba todo: afines, de tonalidades lejanas, densas y de distinta longitud.
struct Suite {
    std::string name;
    SceneSpec spec;
    Scene scene;
};
std::vector<Suite> test_suites() {
    std::vector<Suite> suites;
    const auto add = [&](const std::string& name, const SceneSpec& spec) {
        std::string error;
        const auto scene = arrange_scene(spec, error);
        check(scene && is_complete(*scene) && scene->harmony.has_sections(), "Suites: se construyen", name + error);
        if (scene) suites.push_back({name, spec, *scene});
    };
    for (const Order& order : kOrders) add(text("suite %s", order.name), suite_spec(order.sections));
    add("Marea y Bruma, A A B A", joined(*own_scene_spec(3), *own_scene_spec(2), kOrders[0].sections));
    add("Bruma y Alba, A B", joined(*own_scene_spec(2), *own_scene_spec(1), kOrders[3].sections)); // 16 y 32 beats
    add("densa y Constelacion, A A B B", joined(dense_scene(), *own_scene_spec(4), kOrders[1].sections));
    SceneSpec odd = joined(invented_scene(3, 4.0, {0, 4, 7}, 5), invented_scene(1, 4.0, {0, 3, 7, 10}, 5), {0, 1, 1, 0, 1}); // 12 y 4 beats
    add("tres compases y uno, A B B A B", odd);
    return suites;
}

void test_section_harmony() {
    int wrong = 0;
    double drift = 0.0;
    for (const Suite& suite : test_suites()) {
        const HarmonyEngine& harmony = suite.scene.harmony;
        // La pieza desplegada acorde a acorde, dos vueltas.
        double beat = 0.0, longest = 0.0;
        std::uint64_t index = 0;
        for (int pass = 0; pass < 2; ++pass) {
            for (const int section : suite.spec.order) {
                const double start = beat;
                for (const ProgressionStep& step : section == 0 ? suite.spec.steps : suite.spec.steps_b) {
                    for (double in = 0.0; in < step.beats; in += 0.25) {
                        const Chord& now = harmony.chord_at(beat + in);
                        wrong += now.root_pc != step.chord.root_pc || now.scale != step.chord.scale || now.tone_count != step.chord.tone_count;
                        drift = std::max(drift, std::abs(harmony.beats_left(beat + in) - (step.beats - in)));
                        const auto span = harmony.span_at(beat + in);
                        wrong += span.index != index || span.section != section || span.start != start;
                    }
                    beat += step.beats;
                }
                const auto span = harmony.span(index++);
                wrong += span.start != start || span.end() != beat;
                longest = std::max(longest, beat);
            }
        }
        wrong += harmony.length_beats() * 2.0 != longest;
        // El próximo cambio: la primera sección distinta de la que suena.
        for (double at = 0.1; at < harmony.length_beats(); at += 1.7) {
            const double change = harmony.next_change(at);
            wrong += !(change > at) || harmony.span_at(change).section == harmony.span_at(at).section || harmony.span_at(change).start != change ||
                     harmony.span_at(change - 0.1).section != harmony.span_at(at).section;
        }
    }
    check(wrong == 0 && drift < 1e-9, "Secciones: el acorde, lo que le queda y la seccion de cada beat, en cualquier orden", text("%d fallos", wrong));

    const auto spec = suite_spec({0, 1});
    HarmonyEngine harmony;
    const std::vector<int> bad = {0, 2}, endless(9, 0), fine = {0, 1};
    check(!harmony.has_sections() && std::isinf(harmony.next_change(5.0)) && !harmony.set_sections(spec.steps, spec.steps_b, bad, spec.mode) &&
              !harmony.set_sections(spec.steps, spec.steps_b, endless, spec.mode) && !harmony.set_sections(spec.steps, {}, fine, spec.mode) &&
              harmony.chord_at(0.0).root_pc == 9 && harmony.length_beats() == 16.0,
          "Secciones: rechaza un orden imposible sin tocar lo que habia");
}

void test_section_arranger() {
    const auto same_events = [](const MidiPattern& x, const MidiPattern& y, bool durations) {
        if (x.size() != y.size() || x.length_beats() != y.length_beats()) return false;
        for (std::size_t i = 0; i < x.size(); ++i) {
            const RelativeNote &m = x[i].note, &n = y[i].note;
            const bool last = x[i].start_beat + x[i].duration_beat > x.length_beats() - 0.2; // Puede soltar antes, si la B no sigue en su nota
            if (x[i].start_beat != y[i].start_beat || m.ref != n.ref || m.degree != n.degree || m.octave != n.octave || x[i].velocity != y[i].velocity ||
                ((durations || !last) && x[i].duration_beat != y[i].duration_beat)) {
                return false;
            }
        }
        return true;
    };
    bool untouched = true;
    int leaps = 0, bass_leaps = 0, seams = 0;
    double linked = 0.0, loose = 0.0, inside = 0.0;
    int inside_count = 0;
    std::string error;
    for (const Suite& suite : test_suites()) {
        SceneSpec only_a = suite.spec, only_b = suite.spec;
        only_a.steps_b.clear();
        only_a.order.clear();
        only_b.steps = suite.spec.steps_b;
        only_b.steps_b.clear();
        only_b.order.clear();
        const Scene alone_a = *arrange_scene(only_a, error), alone_b = *arrange_scene(only_b, error);
        for (std::size_t role = 0; role < kRoleCount; ++role) {
            untouched &= same_events(suite.scene.parts[role].pattern, alone_a.parts[role].pattern, role != 1) && suite.scene.parts[role].max_polyphony == alone_a.parts[role].max_polyphony;
        }
        check_parts((suite.name + ", B").c_str(), section_of(suite.spec, suite.scene, 1), true);

        // Costuras: lo que se mueven bajo y colchón al entrar y al salir de la B.
        const Scene b = section_of(suite.spec, suite.scene, 1);
        const auto voices = [](const Scene& scene, std::size_t role, double beat) {
            std::vector<int> notes;
            const LayerConfig& part = scene.parts[role];
            for (std::size_t i = 0; i < part.pattern.size(); ++i) {
                const PatternEvent& e = part.pattern[i];
                if (e.start_beat <= beat && beat < e.start_beat + e.duration_beat) notes.push_back(pitch_of(part, scene.harmony, e));
            }
            std::sort(notes.begin(), notes.end());
            return notes;
        };
        const auto motion = [&](const std::vector<int>& from, const std::vector<int>& to, int* wide) {
            if (from.size() != to.size()) return 0.0; // Una voz al unísono: no hay con qué comparar
            double sum = 0.0;
            for (std::size_t i = 0; i < from.size(); ++i) {
                sum += std::abs(to[i] - from[i]);
                if (wide) *wide += std::abs(to[i] - from[i]) > 5;
            }
            return from.empty() ? 0.0 : sum / static_cast<double>(from.size());
        };
        const double end_a = alone_a.harmony.length_beats() - 0.25, end_b = b.harmony.length_beats() - 0.25;
        for (const std::size_t role : {0u, 1u}) {
            int* const wide = role == 1 ? &leaps : nullptr;
            linked += motion(voices(alone_a, role, end_a), voices(b, role, 0.1), wide) + motion(voices(b, role, end_b), voices(alone_a, role, 0.1), wide);
            if (alone_a.parts[1].max_polyphony == alone_b.parts[1].max_polyphony) {
                loose += motion(voices(alone_a, role, end_a), voices(alone_b, role, 0.1), nullptr) + motion(voices(alone_b, role, end_b), voices(alone_a, role, 0.1), nullptr);
            } else {
                loose += motion(voices(alone_a, role, end_a), voices(b, role, 0.1), nullptr) + motion(voices(b, role, end_b), voices(alone_a, role, 0.1), nullptr);
            }
            seams += 2;
            for (double beat = 4.0; beat < b.harmony.length_beats(); beat += 4.0, ++inside_count) inside += motion(voices(b, role, beat - 0.25), voices(b, role, beat + 0.1), nullptr);
        }
        for (const auto& [from, to] : {std::pair{voices(alone_a, 0, end_a), voices(b, 0, 0.1)}, std::pair{voices(b, 0, end_b), voices(alone_a, 0, 0.1)}}) bass_leaps += motion(from, to, nullptr) > 7.0;
    }
    check(untouched, "Arreglo: con una B, la A conserva cada nota, ataque y matiz");
    check(leaps == 0 && bass_leaps == 0, "Arreglo: ni la viola ni el bajo saltan al entrar o salir de la B", text("viola, %d saltos de mas de 5; cello, %d de mas de 7", leaps, bass_leaps));
    check(linked <= loose && linked / seams < 1.5 * inside / inside_count + 0.5, "  y la costura se mueve como cualquier otro cambio de acorde",
          text("%.2f semitonos por voz; sin enlazar, %.2f; dentro de la B, %.2f", linked / seams, loose / seams, inside / inside_count));

    // La B se escribe igual en cualquier orden, salvo si se repite; y sin B no hay secciones.
    SceneSpec plain = suite_spec({0, 0, 0});
    const Scene repeated = *arrange_scene(plain, error);
    plain.steps_b.clear();
    plain.order.clear();
    const Scene single = *arrange_scene(plain, error);
    bool same = !repeated.harmony.has_sections() && repeated.harmony.length_beats() == single.harmony.length_beats();
    for (std::size_t role = 0; role < kRoleCount; ++role) same &= same_events(repeated.parts[role].pattern, single.parts[role].pattern, true);
    check(same, "Arreglo: un orden sin B es la escena de siempre");
    SceneSpec implied = suite_spec({});
    check(arrange_scene(implied, error)->harmony.length_beats() == 64.0 && arrange_scene(implied, error)->harmony.span(2).section == 1 &&
              arrange_scene(implied, error)->harmony.span(3).section == 1, "Arreglo: con B y sin orden, A A B B");
    const auto rejects = [&](SceneSpec spec) {
        error.clear();
        return !arrange_scene(spec, error) && !error.empty();
    };
    SceneSpec missing = suite_spec({0, 1}), broken = suite_spec({0, 1});
    missing.steps_b.clear();
    broken.steps_b.front().beats = 3.0;
    check(rejects(missing) && rejects(broken) && rejects(suite_spec({0, 2})) && rejects(suite_spec(std::vector<int>(9, 1))), "Arreglo: rechaza con un motivo una B que falta o no encaja", error);
}

void test_section_file() {
    std::string error;
    const std::string head = "chroma-scene 1\nname Dos\nmode AMinor\nbpm 90\n", a = "chord 4 9 9 9 0 4\nchord 4 5 5 5 9 0\n", b = "chord 4 2 2 2 5 9\nchord 4 4 4 4 8 11\n";
    const auto old = parse_scene(head + a, error);
    const auto suite = parse_scene(head + "form A A B B\r\nsection A\r\n" + a + "section B\n" + b, error);
    const auto implicit = parse_scene(head + a + "section B\n" + b, error);
    check(old && old->steps.size() == 2 && old->steps_b.empty() && old->order.empty() && !arrange_scene(*old, error)->harmony.has_sections(), "Archivo de escena: los de antes se leen igual");
    check(suite && suite->steps.size() == 2 && suite->steps_b.size() == 2 && suite->steps_b[1].chord.root_pc == 4 && suite->order == std::vector<int>({0, 0, 1, 1}) &&
              arrange_scene(*suite, error)->harmony.length_beats() == 32.0,
          "Archivo de escena: lee dos secciones y su orden", error);
    check(implicit && implicit->order.empty() && arrange_scene(*implicit, error)->harmony.span(2).section == 1 && arrange_scene(*implicit, error)->harmony.span(3).section == 1,
          "  sin orden escrito, A A B B");
    bool rejected = true;
    for (const std::string& body : {a + "section C\n" + b, a + "section B\n", a + "form A B\n", a + "section B\n" + b + "form\n", a + "section B\n" + b + "form A X\n",
                                    a + "section B\n" + b + "form A A A A A A A A B\n", a + "section B b\n" + b, "section B\n" + b}) {
        rejected &= !parse_scene(head + body, error);
    }
    check(rejected, "  y rechaza una seccion que falta, sobra o no existe");
}

bool same_steps(const std::vector<ProgressionStep>& a, const std::vector<ProgressionStep>& b) {
    return std::equal(a.begin(), a.end(), b.begin(), b.end(), [](const ProgressionStep& x, const ProgressionStep& y) {
        return x.beats == y.beats && x.chord.root_pc == y.chord.root_pc && x.chord.tone_count == y.chord.tone_count && x.chord.scale == y.chord.scale &&
               x.chord.tones == y.chord.tones && x.chord.bass == y.chord.bass;
    });
}

// Lo que se guarda dentro de una obra: al leerlo tiene que salir la misma música, nota a nota.
void test_scene_writing() {
    std::string error;
    const std::string head = "chroma-scene 1\nname Jazz - Minor Prog 08\nmode AMinor\nbpm 92.3\n";
    const std::string a = "chord 1.5 9 7 9 0 4 7 11\nchord 2.5 2 2 2 7 9\nchord 4 4 8 4 8 11 2 5\nchord 4 5 0 9 0 4\n"; // Con novena, sus, b9 e inversiones
    const std::string b = "chord 4 0 4 0 4 7 11\nchord 4 7 7 7 0 2 5\nchord 4 1 1 1 5 8 11\n";
    bool same = true, anonymous = true;
    for (const std::string& body : {a, a + "section B\n" + b, "form A B A A B\n" + a + "section B\n" + b}) {
        const auto spec = parse_scene(head + body, error);
        const std::string written = spec ? write_scene(*spec) : "";
        const auto again = parse_scene(written, error);
        same &= spec && again && again->mode == spec->mode && again->bpm == spec->bpm && same_steps(again->steps, spec->steps) && same_steps(again->steps_b, spec->steps_b) &&
                write_scene(*again) == written;
        const auto order = [](const SceneSpec& scene) { return scene.steps_b.empty() || !scene.order.empty() ? scene.order : std::vector<int>{0, 0, 1, 1}; };
        same &= order(*spec) == order(*again);
        anonymous &= written.find("name") == std::string::npos && written.find("Jazz") == std::string::npos;
    }
    check(same, "Archivo de escena: escrita y vuelta a leer es la misma musica", error);
    check(anonymous, "  y no dice de donde salio");
}

// La respiración a través de las costuras, sin audio.
void test_section_breath() {
    int foreign = 0, crossing = 0, phrases = 0, unaligned = 0, motif_foreign = 0, motif_crossing = 0, late = 0, silent_b = 0;
    double bass_gap = 0.0, pad_gap = 0.0, longest_rest = 0.0;
    int pedal_wrong = 0, pedal_same = 0, pedal_gaps = 0, pedal_outside = 0, pedal_late = 0;
    std::string pedals;
    for (const Suite& suite : test_suites()) {
        const HarmonyEngine& harmony = suite.scene.harmony;
        const double beats = 2.0 * harmony.length_beats();
        // `early`: beats que puede adelantarse al acorde siguiente una capa que nace justo antes de él.
        const auto count_foreign = [&](const std::vector<BreathNote>& notes, int role, double early = 0.0) {
            int out = 0;
            for (const BreathNote& note : notes) {
                const double from = note.start + (&note == &notes.front() ? early : 0.0) + 1e-6;
                const Chord& first = harmony.chord_at(from);
                const bool loose = (role == 3 && note.duration <= 0.5) || (role == 4 && first.tone_count == 3); // De paso, o tensión sobre una tríada
                for (double beat = from; beat < note.end(); beat += 1.0 / 64.0) {
                    const Chord& now = harmony.chord_at(beat);
                    if (chord_has(now, note.midi) || (loose && &now == &first && scale_has(first, note.midi))) continue;
                    ++out;
                    break;
                }
            }
            return out;
        };
        const auto crosses = [&](const BreathNote& note) { return harmony.next_change(note.start + 1e-6) < note.end() - 1e-6; };
        for (std::uint32_t seed = 1; seed <= 24; ++seed) {
            for (int role = 0; role < kRoleCount; ++role) {
                const Performance played = perform(suite.scene, role, seed, beats);
                foreign += count_foreign(played.notes, role);
                if (role == 0) bass_gap = std::max(bass_gap, widest_gap(played.notes) * 60.0 / suite.scene.bpm);
                if (role == 1) pad_gap = std::max(pad_gap, widest_gap(played.notes) * 60.0 / suite.scene.bpm);
                if (role != 3) continue;
                // Cada frase, entera en su sección.
                double from = 0.0;
                for (const auto& rest : played.rests) {
                    ++phrases;
                    crossing += harmony.next_change(from + 1e-6) < rest[0] - 1e-6;
                    longest_rest = std::max(longest_rest, rest[1] - rest[0]);
                    from = rest[1];
                }
                bool sings_b = false;
                for (const BreathNote& note : perform(suite.scene, role, seed, 6.0 * harmony.length_beats()).notes) sings_b |= harmony.span_at(note.start + 1e-6).section == 1;
                silent_b += !sings_b;
            }
        }
        // Motivos: empiezan de cero con cada sección y no la pasan.
        for (const float cycle : {1.0f, 2.0f, 4.0f, 8.0f}) {
            for (int role = 0; role < kRoleCount; ++role) {
                const Scene shape = with_gesture(suite.scene, shaped(home_tone(role_layer(role).instrument), Voicing::Natural, cycle));
                const auto notes = perform(shape, role, 3, beats).notes;
                motif_foreign += count_foreign(notes, role);
                for (const BreathNote& note : notes) motif_crossing += crosses(note);
                if (role > 2) continue; // Clarinete y celesta pueden callar al empezar
                for (auto span = harmony.span(0); span.start < beats; span = harmony.span(span.index + 1)) {
                    unaligned += std::none_of(notes.begin(), notes.end(), [&](const BreathNote& n) { return std::abs(n.start - span.start) < 0.7; });
                }
            }
        }
        // Nacer en cualquier punto, también justo antes de una costura.
        for (int role = 0; role < kRoleCount; ++role) {
            for (auto span = harmony.span(1); span.index < 6; span = harmony.span(span.index + 1)) {
                for (const double before : {7.3, 3.1, 1.2, 0.4, 0.03, 0.001, -0.01}) {
                    const double born = span.start - before;
                    const auto notes = perform(suite.scene, role, 5, 8.0, born).notes;
                    late += notes.empty() || (notes.front().start - born) * 60.0 / suite.scene.bpm > 0.061;
                    foreign += count_foreign(notes, role, before < 0.0 || before > 0.11 * suite.scene.bpm / 60.0 ? 0.0 : before);
                }
            }
        }
        // Nota pedal: una mientras no cambie la sección, y siempre la misma en cada una.
        LayerGesture held{-7, 0.5f, 0.1f};
        held.held = true;
        const Scene grounded = with_gesture(suite.scene, held);
        for (int role = 0; role < kRoleCount; ++role) {
            const bool struck = role == 2 || role == 4;
            const auto pedal = perform(grounded, role, 7, 2.0 * beats).notes; // Entera, aunque la última A siga en la vuelta siguiente
            int own[2] = {-1, -1};
            int out[2] = {}, total[2] = {};
            std::size_t at = 0;
            for (double from = 0.0; from < beats;) { // Tramo a tramo
                const int section = harmony.span_at(from).section;
                const double to = harmony.next_change(from);
                if (own[section] < 0) own[section] = pedal[at].midi;
                pedal_wrong += at >= pedal.size() || pedal[at].start != from;
                std::size_t count = 0;
                double until = from;
                for (; at < pedal.size() && pedal[at].start < to; ++at, ++count) {
                    pedal_wrong += pedal[at].midi != own[section] || pedal[at].end() > to;
                    pedal_gaps += pedal[at].start - until > 0.021;
                    until = pedal[at].end();
                }
                pedal_gaps += to - until > 0.046 * suite.scene.bpm / 60.0; // Suelta antes de que entre la otra
                pedal_wrong += !struck && count != 1;
                from = to;
            }
            pedal_same += own[0] == own[1];
            for (double beat = 0.0; beat < harmony.length_beats(); beat += 0.25) {
                const int section = harmony.span_at(beat).section;
                ++total[section];
                out[section] += !scale_has(harmony.chord_at(beat), own[section]);
            }
            if (suite.name.starts_with("suite")) pedal_outside += out[0] + out[1];
            if (role == 0) pedals += text("\n         %s: %d en la A y %d en la B; fuera de la escala, %.0f %% y %.0f %%", suite.name.c_str(), own[0], own[1], 100.0 * out[0] / total[0], 100.0 * out[1] / total[1]);
            // Un trazo que nace a mitad entra con la nota que ya lleva esa sección.
            for (double born = 1.3; born < beats; born += 5.7) {
                const auto joined_in = perform(grounded, role, 3, 8.0, born).notes;
                pedal_late += joined_in.empty() || joined_in.front().midi != own[harmony.span_at(joined_in.front().start).section] || (!struck && joined_in.front().start > born + 0.1);
            }
        }
    }
    check(foreign == 0, "Secciones: ninguna nota choca al cambiar de seccion", text("%d ajenas, 24 semillas, cinco papeles", foreign));
    check(crossing == 0 && silent_b == 0, "  el clarinete cierra su frase antes de la otra seccion, y canta en las dos",
          text("%d de %d frases cruzan; %d tomas sin cantar en la B; descanso mas largo, %.0f beats", crossing, phrases, silent_b, longest_rest));
    check(bass_gap < 0.30 && pad_gap < 0.30, "  cello y viola no dejan huecos", text("como mucho %.0f y %.0f ms", 1000.0 * bass_gap, 1000.0 * pad_gap));
    check(motif_foreign == 0 && motif_crossing == 0 && unaligned == 0, "  los motivos vuelven a empezar con cada seccion", text("%d ajenas, %d cruzan, %d entradas perdidas", motif_foreign, motif_crossing, unaligned));
    check(late == 0, "  una capa que nace junto a la costura suena ya", text("%d tarde", late));
    check(pedal_wrong == 0 && pedal_same == 0, "Pedal: una nota quieta en la A y otra en la B, las mismas en cada vuelta", text("%d fallos, %d sin cambiar", pedal_wrong, pedal_same) + pedals);
    check(pedal_gaps == 0 && pedal_outside == 0 && pedal_late == 0, "  sin huecos, dentro de la escala, y quien llega tarde entra en la suya",
          text("%d huecos, %d fuera de la escala, %d mal", pedal_gaps, pedal_outside, pedal_late));

    // Si varias notas aguantan la B igual de bien, la más próxima a la de la A; si una es mucho mejor, esa.
    const auto pedals_of = [](const std::vector<ProgressionStep>& a, const std::vector<ProgressionStep>& b) {
        std::string error;
        SceneSpec spec{"pedal", Mode::CMajor, 96.0, a, b, {0, 1}};
        LayerGesture held;
        held.held = true;
        const auto notes = perform(with_gesture(*arrange_scene(spec, error), held), 0, 7, spec.steps.size() * 4.0 + 1.0).notes;
        return std::pair{notes.front().midi, notes.back().midi};
    };
    const auto step = [](int root, std::vector<int> tones) { return ProgressionStep{*make_chord(root, root, tones, kNaturals), 4.0}; };
    const auto near = pedals_of({step(5, {5, 9, 0})}, {step(9, {9, 0, 4}), step(4, {4, 7, 11})});   // Fa; el Mi aguanta los dos
    const auto tied = pedals_of({step(5, {5, 9, 0})}, {step(0, {0, 4, 7})});                        // Fa; Do, Mi y Sol valen casi lo mismo
    const auto clear = pedals_of({step(9, {9, 0, 4})}, {step(7, {7, 11, 2}), step(0, {0, 4, 7})});  // La; el Sol está en los dos
    check(near == std::pair{41, 40} && tied == std::pair{41, 40} && clear == std::pair{45, 43}, "  y entre las casi iguales, la que menos se mueve",
          text("%d a %d, %d a %d, %d a %d", near.first, near.second, tied.first, tied.second, clear.first, clear.second));
}

void test_section_audio() {
    std::string error;
    const auto dry = [](Engine& engine) {
        for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
            engine.modulation(l).reverb_send = 0.0f;
            engine.modulation(l).filter_cutoff = 1.0f;
            engine.modulation(l).expression = 0.55f;
        }
    };
    // Corta, para oír varias costuras: A de 2 compases y B de 1.
    SceneSpec brief = suite_spec({0, 1, 0, 1, 1});
    brief.steps.resize(2);
    brief.steps_b.resize(1);
    const Scene small = *arrange_scene(brief, error);
    const double beat_s = 60.0 / small.bpm;

    // Los cinco papeles, con y sin respiración: limpio e independiente del tamaño de bloque.
    for (const bool breathing : {true, false}) {
        const auto run = [&](const std::vector<std::uint32_t>& blocks) {
            auto engine = std::make_unique<Engine>();
            engine->set_variation(breathing, kBreathSeed);
            engine->prepare();
            engine->set_scene(small);
            engine->set_playing(true);
            return render(*engine, 24 * 48000, blocks, [](Engine& e, std::uint32_t frame) {
                ensemble_session(e, frame);
                if (frame == 700 * kGrid) e.set_layer(5, role_layer(1)); // Nace a mitad de una sección
                if (frame == 700 * kGrid) e.set_phase_mask(2, 0xFFFF00FFu);
                if (frame == 900 * kGrid) e.set_playing(false);
                if (frame == 940 * kGrid) e.set_playing(true);
                e.modulation(5).expression = 0.5f;
            });
        };
        const auto out = run({512});
        check(all_finite(out) && peak(out) < 0.98f && peak(out) > 0.05f, breathing ? "Secciones en el motor: sin NaN ni clipping" : "  tambien sin respiracion", text("pico %.3f", peak(out)));
        check(run({64}) == out && run({1, 37, 211, 480, 7, 128}) == out, "  identico bit a bit con bloques de 64, 512 e irregulares");
    }

    // Lo que suena en cada sección es lo suyo: solo cello, sin respiración, frente a lo escrito.
    int wrong = 0, seen = 0;
    {
        auto engine = make_empty_engine();
        engine->set_scene(small);
        dry(*engine);
        engine->set_layer(0, role_layer(0));
        const auto x = channel(render(*engine, static_cast<std::uint32_t>(2.0 * small.harmony.length_beats() * beat_s * kSampleRate), {512}), 0);
        for (double bar = 0.0; bar < 2.0 * small.harmony.length_beats(); bar += 4.0, ++seen) {
            const Chord& chord = small.harmony.chord_at(bar);
            const double at = (bar + 0.8) * beat_s;
            double best = -1.0;
            int heard = 0;
            for (int midi = 36; midi <= 52; ++midi) { // Fundamental y primeros armónicos
                double energy = 0.0;
                for (int k = 1; k <= 3; ++k) energy += std::abs(project(x.data() + static_cast<std::ptrdiff_t>(at * kSampleRate), 38400, k * midi_hz(midi), kSampleRate, 0.0));
                if (energy > best) best = energy, heard = midi;
            }
            wrong += (heard - chord.root_pc - chord.scale[static_cast<std::size_t>(chord.bass)]) % 12 != 0;
        }
    }
    check(wrong == 0 && seen >= 14, "Secciones en el motor: se oye el bajo de cada seccion, en su orden", text("%d de %d compases mal", wrong, seen));

    // La goma cuenta por sección: con la primera mitad borrada, calla la primera mitad de cada una.
    {
        auto engine = make_breathing_engine(small);
        dry(*engine);
        engine->set_layer(0, role_layer(1));
        const auto x = channel(render(*engine, static_cast<std::uint32_t>(2.0 * small.harmony.length_beats() * beat_s * kSampleRate), {512},
                                      [](Engine& e, std::uint32_t frame) { if (frame == 0) e.set_phase_mask(0, kFirstHalfGone); }), 0);
        double loudest_gap = -200.0, quietest = 0.0;
        for (auto span = small.harmony.span(0); span.start < 2.0 * small.harmony.length_beats(); span = small.harmony.span(span.index + 1)) {
            const double middle = span.start + 0.5 * span.length;
            loudest_gap = std::max(loudest_gap, db(rms(x, middle * beat_s - 0.35, middle * beat_s - 0.02)));
            quietest = std::min(quietest, db(rms(x, middle * beat_s + 0.3, span.end() * beat_s - 0.1)));
        }
        check(loudest_gap < quietest - 25.0 && quietest > -45.0, "Goma: el tramo borrado calla en su sitio de cada seccion, dure lo que dure", text("callado %.0f dB, sonando %.0f dB", loudest_gap, quietest));
    }

    // Instrumento a instrumento, las costuras no chasquean.
    for (int role = 0; role < kRoleCount; ++role) {
        if (role == 2 || role == 4) continue; // Su ataque es un pico legítimo
        auto engine = make_breathing_engine(small);
        dry(*engine);
        engine->set_layer(0, role_layer(role));
        const ClickReport click = worst_click(channel(render(*engine, 20 * 48000, {512}), 0), kSampleRate);
        check(click.ratio < kClickThreshold, "Secciones: sin clicks en las costuras", text("%s: peor ratio %.2f en %.2f s", kInstrumentNames[static_cast<std::size_t>(role_layer(role).instrument)], click.ratio, click.seconds));
    }

    // De una suite a una escena sin secciones: como si la suite nunca hubiera estado, y al revés.
    const Scene tide = *own_scene(3);
    const auto after = [&](const Scene& first, const Scene& second) {
        auto engine = make_empty_engine();
        engine->set_scene(first);
        for (std::size_t l = 0; l < kRoleCount; ++l) engine->set_layer(l, role_layer(static_cast<int>(l)));
        engine->set_playing(false);
        render(*engine, 4800, {480});
        engine->set_scene(second);
        engine->set_playing(true);
        return render(*engine, 8 * 48000, {512});
    };
    check(after(small, tide) == after(tide, tide) && after(tide, small) == after(small, small), "Cambio de escena: entrar y salir de una suite no deja rastro");
    Scene invalid = small;
    invalid.parts_b[3] = MidiPattern();
    Scene uneven = small;
    uneven.parts_b[0] = small.parts[0].pattern;
    auto engine = make_empty_engine();
    check(!engine->set_scene(invalid) && !engine->set_scene(uneven) && engine->set_scene(small), "Cambio de escena: rechaza una B vacia o que no mide lo que su seccion");
}

// La interfaz sabe qué sección suena por los beats que lleva la escena, contados desde que entró.
void test_section_feedback() {
    std::string error;
    SceneSpec brief = suite_spec({0, 0, 1, 1});
    brief.steps.resize(2); // A de 8 beats y B de 4
    brief.steps_b.resize(1);
    Scene small = *arrange_scene(brief, error);
    small.tag = 7;
    auto engine = make_empty_engine(); // Brasas, a 120: 24000 muestras por beat
    const EngineFeedback& feedback = engine->feedback();
    std::vector<float> out(2 * 512);
    const auto pass = [&](double seconds) {
        for (int i = 0; i < static_cast<int>(seconds * kSampleRate / 480.0); ++i) engine->process(out.data(), 480);
    };
    engine->set_playing(true);
    pass(1.0);
    engine->set_scene(small);
    pass(0.5);
    check(feedback.scene_tag == 0 && std::abs(feedback.scene_beat - 3.0) < 1e-6, "Beat de la escena: en cola, sigue el de la que suena", text("%.3f", feedback.scene_beat.load()));

    // Dos vueltas de la pieza, que entra en el beat 4: siempre desde ahí, y con la sección que toca.
    int wrong = 0, seen[2] = {0, 0};
    double drift = 0.0;
    pass(0.5);
    while (feedback.beat_position < 4.0 + 48.0 - 0.1) {
        engine->process(out.data(), 480);
        const double beat = feedback.beat_position - 4.0;
        drift = std::max(drift, std::abs(feedback.scene_beat - beat));
        const double place = std::fmod(beat, 24.0);
        const int section = small.harmony.span_at(feedback.scene_beat).section;
        if (std::abs(place - 16.0) > 0.01 && place > 0.01 && place < 23.99) wrong += section != (place > 16.0 ? 1 : 0);
        ++seen[section];
    }
    check(feedback.scene_tag == 7 && drift < 1e-6 && wrong == 0 && seen[0] > 1000 && seen[1] > 500, "  desde que entra, cuenta desde su compas y da la seccion que suena",
          text("deriva %.1e, %d mal, %d bloques en A y %d en B", drift, wrong, seen[0], seen[1]));

    engine->set_playing(false);
    pass(0.1);
    const double held = feedback.scene_beat;
    pass(0.5);
    check(feedback.scene_beat == held && small.harmony.span_at(held).section == 1, "  en pausa se queda donde estaba");
    small.tag = 8;
    engine->set_scene(small); // Parado entra en el acto, desde el principio del compás
    check(feedback.scene_tag == 8 && feedback.scene_beat < 4.0 && small.harmony.span_at(feedback.scene_beat).section == 0, "  y una escena nueva empieza por la A, sin esperar al siguiente bloque");
}

// Para escuchar: la misma música en A A B A y en A A B B, dos vueltas de cada una.
void render_suite(const std::string& wav_path) {
    constexpr double kPiece = 40.0; // Segundos: 16 compases a 96
    const std::vector<Gestured> orchestra = {{0, {}, 0.0, 1e6, 0.0f}, {1, {}, 0.0, 1e6, -0.25f}, {2, {}, 0.0, 1e6, 0.40f}, {3, {}, 0.0, 1e6, 0.15f}, {4, {}, 0.0, 1e6, -0.55f}};
    std::string error;
    std::vector<float> both;
    for (std::size_t i = 0; i < 2; ++i) {
        const Scene scene = *arrange_scene(suite_spec(kOrders[i].sections), error);
        const auto take = play_gestures(kOrders[i].name, scene, orchestra, 2.0 * kPiece + 4.0, 0.50f);
        check_no_clicks(take, "  sin clicks");
        both.insert(both.end(), take.begin(), take.end());
    }
    check(write_wav(wav_path, both), "  WAV", wav_path);
}

// Para escuchar: la orquesta sobre una nota pedal que cambia al entrar la B y vuelve con la A. Y,
// sola, para comprobar que lo que se oye es lo que decide LayerBreath.
void render_suite_pedal(const std::string& wav_path) {
    std::string error;
    const Scene scene = *arrange_scene(suite_spec({}), error); // A A B B
    const double beat_s = 60.0 / scene.bpm, piece = scene.harmony.length_beats();
    LayerGesture held{-7, 0.5f, 0.1f};
    held.held = true;

    // Se busca, en cada compás, la nota de la octava grave con más energía en sus primeros armónicos.
    auto engine = make_breathing_engine(scene);
    engine->modulation(0).reverb_send = 0.0f;
    engine->modulation(0).filter_cutoff = 1.0f;
    engine->modulation(0).expression = 0.55f;
    engine->set_layer(0, gesture_layer(0, held));
    const auto solo = channel(render(*engine, static_cast<std::uint32_t>((piece + 16.0) * beat_s * kSampleRate), {512}), 0);
    const auto written = perform(with_gesture(scene, held), 0, 1, piece + 16.0).notes;
    int wrong = 0, bars = 0;
    std::string heard_notes;
    for (double bar = 0.0; bar < piece + 16.0; bar += 4.0, ++bars) {
        const auto from = solo.begin() + static_cast<std::ptrdiff_t>((bar + 0.8) * beat_s * kSampleRate);
        double best = -1.0;
        int heard = 0;
        for (int midi = 36; midi < 48; ++midi) {
            double energy = 0.0;
            for (int k = 1; k <= 3; ++k) energy += std::abs(project(&*from, 72000, k * midi_hz(midi), kSampleRate, 0.0));
            if (energy > best) best = energy, heard = midi;
        }
        const auto now = std::find_if(written.begin(), written.end(), [&](const BreathNote& n) { return n.start <= bar && bar < n.end(); });
        wrong += now == written.end() || now->midi != heard;
        heard_notes += text(" %d", heard);
    }
    const ClickReport click = worst_click(solo, kSampleRate);
    check(wrong == 0 && bars == 20 && written.size() == 3 && written[0].midi != written[1].midi && written[0].midi == written[2].midi, "Pedal en el motor: cambia al entrar la B y vuelve con la A",
          text("un compas cada una:%s", heard_notes.c_str()));
    check(click.ratio < kClickThreshold, "  sin clicks al cambiar", text("peor ratio %.2f en %.2f s", click.ratio, click.seconds));

    const std::vector<Gestured> orchestra = {{0, held, 0.0, 1e6, 0.0f}, {1, {}, 0.0, 1e6, -0.25f}, {2, {}, 0.0, 1e6, 0.40f}, {3, {}, 0.0, 1e6, 0.15f}, {4, {}, 0.0, 1e6, -0.55f}};
    const auto take = play_gestures("pedal en A A B B", scene, orchestra, 2.0 * piece * beat_s + 4.0, 0.50f);
    check(write_wav(wav_path, take), "  WAV", wav_path);
}

// --- Sala, anchura, roces y arco (Slice 13b) ---------------------------------------------------------

// Lo que responde la sala a un impulso, por el centro.
std::vector<float> room_response(double sr, double seconds, Room::Input in = {1.0f, 1.0f, 1.0f, 0.0f}) {
    auto room = std::make_unique<Room>();
    room->prepare(sr);
    std::vector<float> out(2 * static_cast<std::size_t>(seconds * sr));
    for (std::size_t i = 0; i < out.size(); i += 2) room->process_add(i == 0 ? in : Room::Input{}, 1.0f, out[i], out[i + 1]);
    return out;
}

std::vector<float> band(std::vector<float> x, double hz, double q, double sr) {
    for (int pass = 0; pass < 2; ++pass) {
        Svf filter;
        filter.set(hz, q, sr);
        for (float& v : x) v = filter.bandpass(v);
    }
    return x;
}

// Segundos en caer 60 dB, de los -5 a los -35 de la energía que queda.
double decay_seconds(const std::vector<float>& response, double hz, double sr) {
    const auto x = band(response, hz, 1.4, sr);
    std::vector<double> left(x.size() + 1, 0.0);
    for (std::size_t i = x.size(); i-- > 0;) left[i] = left[i + 1] + static_cast<double>(x[i]) * x[i];
    const auto reach = [&](double level) {
        std::size_t i = 0;
        while (i < x.size() && left[i] > left[0] * std::pow(10.0, level / 10.0)) ++i;
        return static_cast<double>(i);
    };
    return 2.0 * (reach(-35.0) - reach(-5.0)) / sr;
}

void test_room() {
    const auto ir = room_response(kSampleRate, 3.0);
    const auto left = channel(ir, 0), right = channel(ir, 1);
    std::size_t first = 0;
    while (std::abs(left[first]) < 1.0e-6f) ++first;
    check(all_finite(ir) && first > 0.008 * kSampleRate && first < 0.014 * kSampleRate, "Sala: la primera reflexion llega pronto, pero separada de la nota", text("%.1f ms", 1000.0 * static_cast<double>(first) / kSampleRate));

    bool even = true;
    std::string times;
    for (const double hz : {250.0, 500.0, 1000.0, 2000.0, 6000.0}) {
        const double t = decay_seconds(left, hz, kSampleRate);
        even = even && (hz > 5000.0 ? t > 0.45 && t < 0.85 : t > 0.95 && t < 1.55);
        times += text(" %.0f Hz %.2f s", hz, t);
        for (const double sr : {44100.0, 96000.0}) even = even && std::abs(decay_seconds(channel(room_response(sr, 3.0), 0), hz, sr) / t - 1.0) < 0.15;
    }
    check(even, "Sala: cola pareja, los agudos se van antes, igual a 44.1, 48 y 96 kHz", times);

    // Densidad de ecos (Abel y Huang): cuántas muestras superan la desviación típica; 1 es ruido puro.
    const auto density = [&](double from_s) {
        const std::size_t from = static_cast<std::size_t>(from_s * kSampleRate), window = 1920;
        const double level = rms(left, from_s, from_s + static_cast<double>(window) / kSampleRate);
        std::size_t over = 0;
        for (std::size_t i = 0; i < window; ++i) over += std::abs(left[from + i]) > level;
        return static_cast<double>(over) / static_cast<double>(window) / 0.3173;
    };
    check(density(0.1) > 0.75 && density(0.2) > 0.85, "Sala: la cola es continua, sin granos", text("densidad %.2f a 0.1 s y %.2f a 0.2 s", density(0.1), density(0.2)));

    // Metal: lo que sube y baja el espectro de la cola. Un ruido puro da unos 5.6 dB; una cola de peines, 18.
    const auto roughness = [&](const std::vector<float>& x, double hz) {
        const double t60 = decay_seconds(left, hz, kSampleRate);
        std::vector<float> tail(24000);
        for (std::size_t i = 0; i < tail.size(); ++i) {
            const double t = static_cast<double>(i) / kSampleRate;
            tail[i] = static_cast<float>(x[4800 + i] * std::exp(6.9 * t / t60));
        }
        double sum = 0.0, squares = 0.0;
        constexpr int kPoints = 240;
        for (int i = 0; i < kPoints; ++i) {
            const double level = db(std::abs(project(tail.data(), tail.size(), hz * (0.7 + 0.7 * i / kPoints), kSampleRate, 0.0)));
            sum += level;
            squares += level * level;
        }
        return std::sqrt(squares / kPoints - sum * sum / kPoints / kPoints);
    };
    const double low = roughness(left, 500.0), middle = roughness(left, 1000.0), high = roughness(right, 2000.0);
    check(std::max({low, middle, high}) < 8.5, "Sala: sin tono metalico", text("%.1f, %.1f y %.1f dB en 500, 1000 y 2000 Hz (ruido, unos 5.6)", low, middle, high));

    const auto response = [&](double from, double to) {
        double sum = 0.0;
        for (int i = 0; i < 40; ++i) sum += std::norm(project(left.data(), left.size(), from + (to - from) * i / 40.0, kSampleRate, 0.0));
        return 0.5 * db(sum / 40.0);
    };
    const double bass = response(40.0, 80.0) - response(400.0, 1600.0);
    check(bass < -12.0, "Sala: los graves apenas entran", text("40-80 Hz, %.1f dB respecto a los medios", bass));

    // Una nota larguísima no puede desafinar: directo más sala, con el envío del lienzo y al doble.
    double worst = 0.0, sway = 0.0;
    for (const double hz : {65.406, 130.81, 220.0, 440.0, 880.0}) {
        for (const float send : {0.2f, 0.4f}) {
            auto room = std::make_unique<Room>();
            room->prepare(kSampleRate);
            std::vector<float> x(16 * 48000);
            for (std::size_t i = 0; i < x.size(); ++i) {
                const auto v = static_cast<float>(0.5 * std::sin(2.0 * std::numbers::pi * hz * static_cast<double>(i) / kSampleRate));
                float l = v, r = v;
                room->process_add({send * v, send * v, send * v, 0.0f}, 1.6f, l, r);
                x[i] = l;
            }
            double low_level = 1.0e9, high_level = 0.0;
            std::complex<double> before = 0.0;
            for (double t = 3.0; t < 15.8; t += 0.05) {
                const auto now = project(x.data() + static_cast<std::size_t>(t * kSampleRate), 4800, hz, kSampleRate, t);
                if (t > 3.0) worst = std::max(worst, std::abs(cents(hz + std::arg(now * std::conj(before)) / (2.0 * std::numbers::pi * 0.05), hz)));
                before = now;
                low_level = std::min(low_level, std::abs(now));
                high_level = std::max(high_level, std::abs(now));
            }
            sway = std::max(sway, db(high_level / low_level));
        }
    }
    check(worst < 1.0 && sway < 1.5, "Sala: una nota sostenida ni desafina ni ondula", text("como mucho %.2f cents y %.2f dB", worst, sway));

    // El cuerpo solo existe en la diferencia.
    const auto body = room_response(kSampleRate, 0.2, {0.0f, 0.0f, 0.0f, 1.0f});
    double shared = 0.0, apart = 0.0;
    for (std::size_t i = 0; i < body.size(); i += 2) shared = std::max(shared, static_cast<double>(std::abs(body[i] + body[i + 1]))), apart = std::max(apart, static_cast<double>(std::abs(body[i] - body[i + 1])));
    check(shared == 0.0 && apart > 0.05, "Cuerpo: al sumar a mono desaparece");
}

struct Image {
    double side_db = 0.0, worst_window = 1.0, bass = 0.0, lost = 0.0, worst_band = 0.0;
    int worst_hz = 0;
    std::vector<double> mid_bands; // Potencia de la suma a mono, por tercios de octava
};

double correlation(const std::vector<float>& stereo, std::size_t from, std::size_t to) {
    double lr = 0.0, ll = 1.0e-20, rr = 1.0e-20;
    for (std::size_t i = 2 * from; i < 2 * to; i += 2) {
        lr += static_cast<double>(stereo[i]) * stereo[i + 1];
        ll += static_cast<double>(stereo[i]) * stereo[i];
        rr += static_cast<double>(stereo[i + 1]) * stereo[i + 1];
    }
    return lr / std::sqrt(ll * rr);
}

Image image_of(const std::vector<float>& stereo) {
    const auto left = channel(stereo, 0), right = channel(stereo, 1);
    std::vector<float> mid(left.size()), side(left.size());
    for (std::size_t i = 0; i < mid.size(); ++i) mid[i] = 0.5f * (left[i] + right[i]), side[i] = 0.5f * (left[i] - right[i]);
    const auto power = [](const std::vector<float>& x) {
        double sum = 1.0e-20;
        for (const float v : x) sum += static_cast<double>(v) * v;
        return sum;
    };
    Image image;
    const double both = 0.5 * (power(left) + power(right));
    image.side_db = 0.5 * db(power(side) / power(mid));
    image.lost = 0.5 * db(power(mid) / both);
    constexpr std::size_t kWindow = 19200; // 400 ms
    for (std::size_t from = 0; from + kWindow <= left.size(); from += kWindow / 2) {
        double loud = 0.0;
        for (std::size_t i = from; i < from + kWindow; ++i) loud += 0.5 * (static_cast<double>(left[i]) * left[i] + static_cast<double>(right[i]) * right[i]);
        if (loud / kWindow > 0.01 * both / static_cast<double>(left.size())) image.worst_window = std::min(image.worst_window, correlation(stereo, from, from + kWindow));
    }
    std::vector<float> deep(stereo.size());
    for (std::size_t c = 0; c < 2; ++c) {
        Svf first, second;
        first.set(StereoStage::kCentreHz * 0.7, 0.707, kSampleRate);
        second.set(StereoStage::kCentreHz * 0.7, 0.707, kSampleRate);
        for (std::size_t i = 0; i < left.size(); ++i) deep[2 * i + c] = second.lowpass(first.lowpass(stereo[2 * i + c]));
    }
    image.bass = correlation(deep, 0, left.size());
    for (double hz = 62.5; hz < 9000.0; hz *= std::exp2(1.0 / 3.0)) {
        const double m = power(band(mid, hz, 4.3, kSampleRate)), b = 0.5 * (power(band(left, hz, 4.3, kSampleRate)) + power(band(right, hz, 4.3, kSampleRate)));
        image.mid_bands.push_back(m);
        const double lost = 0.5 * db(m / b);
        if (b > 1.0e-5 * both && lost < image.worst_band) image.worst_band = lost, image.worst_hz = static_cast<int>(hz);
    }
    return image;
}

void test_mono() {
    // El paso final, a solas: lo que se oye en mono no lo toca nadie, y lo extremo sigue en su lado.
    StereoStage stage;
    stage.prepare(kSampleRate);
    double moved = 0.0, near_power = 0.0, far_power = 0.0;
    std::uint32_t rng = 7;
    for (int i = 0; i < 96000; ++i) {
        float left = white_noise(rng), right = i < 48000 ? white_noise(rng) : 0.0f;
        const float sum = left + right;
        stage.process(left, right);
        moved = std::max(moved, static_cast<double>(std::abs(left + right - sum)));
        if (i > 60000) near_power += left * left, far_power += right * right;
    }
    check(moved < 1.0e-6 && 0.5 * db(near_power / far_power) > 12.0, "Imagen: la suma a mono no cambia y un trazo en el borde sigue en su lado", text("mueve %.0e; el otro lado, %.1f dB por debajo", moved, 0.5 * db(near_power / far_power)));

    const Scene dawn = *own_scene(1);
    const auto play = [&](bool room, bool flooded) {
        auto engine = make_breathing_engine(dawn);
        const std::size_t count = flooded ? Engine::kMaxLayers : 8;
        constexpr float kPans[] = {0.0f, -0.35f, 0.45f, 0.2f, -0.6f, 0.55f, -0.7f, 0.75f};
        for (std::size_t l = 0; l < count; ++l) {
            fx_layer(*engine, l, static_cast<int>(l) % kRoleCount, flooded ? static_cast<float>(l) / 5.5f - 1.0f : kPans[l]);
            engine->modulation(l).reverb_send = !room ? 0.0f : flooded ? 0.6f : 0.20f;
            if (!flooded) continue;
            engine->modulation(l).expression = 0.30f; // Sin limitador: aquí se mira la imagen
            for (const Tint tint : {Tint::Water, Tint::Echo, Tint::Breeze}) send_of(*engine, l, tint) = 1.0f;
        }
        return render(*engine, 24 * 48000, {512});
    };
    // Seca, solo queda el paneo: lo que añade la sala se mide contra ella.
    const auto dry = image_of(play(false, false)), now = image_of(play(true, false)), flooded = image_of(play(true, true));
    check(now.side_db > -9.5 && now.side_db < -5.0 && now.side_db > dry.side_db + 0.5, "Orquesta: ancha, y la sala la abre", text("lado sobre centro, %.1f dB (seca, %.1f)", now.side_db, dry.side_db));
    check(now.worst_window > 0.2 && flooded.worst_window > 0.05, "Orquesta: en fase en todo momento", text("peor correlacion en 400 ms, %.2f; doce capas con todo a tope, %.2f", now.worst_window, flooded.worst_window));
    check(now.bass > 0.94 && flooded.bass > 0.6, "Orquesta: los graves, al centro", text("correlacion %.3f; a tope, %.2f", now.bass, flooded.bass));
    check(now.lost > -1.2 && now.worst_band > -2.5 && flooded.lost > -2.0 && flooded.worst_band > -3.0, "Mono: al sumar no se vacia ni una banda",
          text("%.2f dB; peor tercio, %.2f dB en %d Hz; a tope, %.2f y %.2f dB", now.lost, now.worst_band, now.worst_hz, flooded.lost, flooded.worst_band));
    double apart = 0.0, total = 0.0, total_dry = 0.0;
    for (std::size_t i = 0; i < now.mid_bands.size(); ++i) total += now.mid_bands[i], total_dry += dry.mid_bands[i];
    for (std::size_t i = 0; i < now.mid_bands.size(); ++i) {
        if (dry.mid_bands[i] > 1.0e-5 * total_dry) apart = std::max(apart, std::abs(0.5 * db(now.mid_bands[i] / dry.mid_bands[i])));
    }
    check(std::abs(0.5 * db(total / total_dry)) < 0.7 && apart < 1.5, "Mono: la sala no cambia ni el nivel ni el color", text("%+.2f dB; el tercio que mas cambia, %.2f dB", 0.5 * db(total / total_dry), apart));
}

void test_onsets() {
    constexpr int kNote[] = {60, 43, 64, 72, 82};
    constexpr double kLength[] = {kViolaGrain.length_s, kCelloGrain.length_s, kHarpGrain.length_s, kClarinetGrain.length_s, kCelestaGrain.length_s};
    for (int id = 0; id < kInstrumentCount; ++id) {
        const auto instrument = static_cast<Instrument>(id);
        const auto play = [&](float touch, float expression, float velocity = 0.8f, std::uint32_t stolen_at = 0, std::uint32_t seed = 3) {
            auto voice = make_voice(instrument);
            voice->prepare(kSampleRate);
            voice->start(kNote[id], velocity, 24000, seed);
            if (touch > 0.0f) voice->touch(touch);
            std::vector<float> out(48000, 0.0f);
            const std::vector<float> pressure(64, expression);
            for (std::uint32_t i = 0; i < out.size(); i += 32) {
                if (stolen_at > 0 && i == stolen_at) voice->steal();
                voice->render_add(out.data() + i, pressure.data(), 32);
            }
            return std::pair{out, voice->is_idle()};
        };
        const auto grain_of = [&](float expression, float velocity) {
            auto with = play(1.0f, expression, velocity).first;
            const auto without = play(0.0f, expression, velocity).first;
            const double note = rms(without, 0.02, 0.25);
            const auto end = static_cast<std::size_t>(kLength[id] * kSampleRate) + 1;
            const bool same = std::equal(with.begin() + static_cast<std::ptrdiff_t>(end), with.end(), without.begin() + static_cast<std::ptrdiff_t>(end));
            for (std::size_t i = 0; i < with.size(); ++i) with[i] -= without[i];
            double loudest = 0.0;
            for (double t = 0.0; t < kLength[id]; t += 0.002) loudest = std::max(loudest, rms(with, t, t + 0.008));
            Svf top;
            top.set(5000.0, 0.7, kSampleRate);
            auto hiss = with;
            for (float& v : hiss) v = top.highpass(v);
            return std::tuple{db(loudest / note), same, db(rms(hiss, 0.0, 0.1) / rms(with, 0.0, 0.1))};
        };
        const auto [strong, same, hiss] = grain_of(0.9f, 0.9f);
        const auto [soft, same_soft, hiss_soft] = grain_of(0.3f, 0.4f);
        check(same && same_soft, "Roce: pasado el ataque, la nota es identica bit a bit a la de antes", kInstrumentNames[id]);
        check(strong < -5.0 && strong > -26.0 && strong > soft + 3.0 && std::max(hiss, hiss_soft) < -14.0, "  contenido, mayor cuanto mas se aprieta, y sin siseo",
              text("%s: %.1f dB bajo la nota fuerte y %.1f bajo la floja; por encima de 5 kHz, %.0f dB", kInstrumentNames[id], strong, soft, hiss));
        double worst = 0.0;
        bool idle = true;
        for (std::uint32_t seed = 1; seed <= 8; ++seed) {
            for (const std::uint32_t at : {32u, 160u, 480u, 1600u}) {
                const auto [cut, ended] = play(1.0f, 0.9f, 0.9f, at, seed);
                idle = idle && ended && std::all_of(cut.begin() + at + 320, cut.end(), [](float v) { return v == 0.0f; });
                float jump = 0.0f; // El último paso antes de callar
                for (std::size_t i = at + 1; i < at + 320; ++i) if (cut[i] == 0.0f && cut[i - 1] != 0.0f) jump = std::max(jump, std::abs(cut[i - 1]));
                worst = std::max(worst, static_cast<double>(jump / peak(play(1.0f, 0.9f, 0.9f, 0, seed).first)));
            }
        }
        check(idle && worst < 0.02, "  robada al nacer, se apaga en 5 ms y sin cortarse", text("%s: ultimo escalon %.4f", kInstrumentNames[id], worst));
    }

    // Semicorcheas de arpa a 120: los granos se reparten. Se tocan a mano, con el mismo reparto que el
    // motor, para poder restar la nota y quedarse solo con el roce.
    std::vector<float> notes(8 * 48000, 0.0f), grains(notes.size(), 0.0f);
    OnsetCrowd crowd;
    const std::vector<float> pressure(64, 0.9f);
    float first = 0.0f, last = 0.0f;
    for (std::uint32_t n = 0; n < 60; ++n) {
        const std::uint32_t at = 6000 * n;
        const float amount = shared_touch(crowd.before(at, kSampleRate), crowd.before(at, kSampleRate));
        crowd.add(at, kSampleRate);
        if (n == 0) first = amount;
        last = amount;
        std::array<std::vector<float>, 2> take;
        for (std::size_t touched = 0; touched < 2; ++touched) {
            auto voice = make_voice(Instrument::Harp);
            voice->prepare(kSampleRate);
            voice->start(57 + static_cast<int>(n % 5) * 5, 0.8f, 6000, n + 1);
            if (touched == 1) voice->touch(amount);
            take[touched].assign(12000, 0.0f);
            for (std::size_t i = 0; i + 64 <= take[touched].size(); i += 64) voice->render_add(take[touched].data() + i, pressure.data(), 64);
        }
        for (std::size_t i = 0; i < 12000 && at + i < notes.size(); ++i) notes[at + i] += take[0][i], grains[at + i] += take[1][i] - take[0][i];
    }
    const auto above = [](std::vector<float> x) {
        Svf top;
        top.set(5000.0, 0.7, kSampleRate);
        for (float& v : x) v = top.highpass(v);
        return rms(x, 1.0, 7.0);
    };
    auto both = notes;
    for (std::size_t i = 0; i < both.size(); ++i) both[i] += grains[i];
    const double level = db(rms(grains, 1.0, 7.0) / rms(notes, 1.0, 7.0)), hiss = db(above(both) / above(notes));
    check(level < -20.0 && hiss < 1.0 && first == 1.0f && last < 0.65f, "Roce: en semicorcheas no se junta en un soplo",
          text("%.1f dB bajo las notas, sin pasar por la caja; por encima de 5 kHz sube %.2f dB; cada uno, al %.0f %% del primero", level, hiss, 100.0 * last));

    // Lo que entra en rampa, tras un tramo borrado, no ataca: ni nota ni roce. El roce del cello, él solo,
    // ya se oiría en los primeros 15 ms.
    const auto beginning = [&](std::uint32_t mask) {
        auto engine = make_breathing_engine(*own_scene(0));
        engine->modulation(0).reverb_send = 0.0f;
        engine->modulation(0).expression = 0.9f;
        LayerConfig layer = role_layer(0);
        layer.gesture.held = true;
        layer.phase_mask = mask;
        engine->set_layer(0, layer);
        const auto out = channel(render(*engine, 14 * 48000, {512}), 0);
        std::size_t from = 0;
        while (from + 1 < out.size() && std::abs(out[from]) < 1.0e-6f) ++from;
        const double start = static_cast<double>(from) / kSampleRate;
        return std::pair{start, db(rms(out, start, start + 0.015) / rms(out, start + 0.4, start + 0.9))};
    };
    const auto [attack_at, attack] = beginning(kWhole);
    const auto [ramp_at, ramp] = beginning(kFirstHalfGone);
    check(attack_at < 0.05 && ramp_at > 3.0 && ramp < -26.0 && attack > ramp + 6.0, "Roce: no suena al volver de un tramo borrado", text("primeros 15 ms: %.1f dB atacando y %.1f dB en rampa", attack, ramp));
}

void test_arc() {
    std::string error;
    const Scene suite = *arrange_scene(suite_spec({}), error), loop = *own_scene(1); // A A B B y sin secciones
    bool flat = true;
    for (double beat = 0.0; beat < 200.0; beat += 0.37) flat = flat && arc_at(loop.harmony, beat) == 1.0f;
    check(flat, "Arco: sin secciones no hay");
    const double length = suite.harmony.length_beats(), section = suite.harmony.section_length(0);
    const auto at = [&](double beat) { return arc_at(suite.harmony, beat); };
    check(at(0.0) == 0.0f && at(section + 8.0) == 0.5f && at(2.0 * section + 8.0) == 0.8f && at(3.0 * section + 8.5) == 1.0f && at(length - 0.01) < 0.01f && at(length) == 0.0f,
          "Arco: A recogida, crece hasta la segunda B y se recoge al final", text("%.2f %.2f %.2f %.2f", at(4.0), at(section + 8.0), at(2.0 * section + 8.0), at(3.0 * section + 8.5)));
    double steepest = 0.0;
    bool inside = true, repeats = true;
    for (const Suite& each : test_suites()) {
        const HarmonyEngine& harmony = each.scene.harmony;
        double shortest = 1.0e9;
        for (std::uint64_t i = 0; i < harmony.order_size(); ++i) shortest = std::min(shortest, harmony.span(i).length);
        for (double beat = 0.0; beat < 2.0 * harmony.length_beats(); beat += 1.0 / 64.0) {
            const float now = arc_at(harmony, beat), next = arc_at(harmony, beat + 1.0 / 64.0);
            inside = inside && now >= 0.0f && now <= 1.0f;
            repeats = repeats && std::abs(now - arc_at(harmony, beat + harmony.length_beats())) < 1.0e-5f;
            steepest = std::max(steepest, std::abs(next - now) * 64.0 * std::min(12.0, shortest));
        }
    }
    check(inside && repeats && steepest < 3.6, "Arco: continuo en cualquier orden, tambien al volver a empezar", text("como mucho %.2f veces su recorrido por giro", steepest));

    // Una nota que no se mueve, dentro de la pieza y en la misma A como bucle: su cociente es el arco.
    LayerConfig steady = sustained_layer();
    steady.pattern = MidiPattern(Mode::AMinor, 128.0);
    steady.pattern.add({0.0, 127.0, {}, 0.8f});
    const double quarter = 60.0 / suite.bpm * section;
    const auto ruler = [&](const Scene& scene) {
        auto engine = make_layer_engine(steady);
        engine->set_scene(scene);
        return channel(render(*engine, static_cast<std::uint32_t>(4.6 * quarter * kSampleRate), {512}), 0);
    };
    const auto inside_piece = ruler(suite), as_loop = ruler(section_of(suite_spec({}), suite, 0));
    std::vector<double> heard; // dB cada cuarto de segundo
    for (double t = 0.5; t < 4.55 * quarter; t += 0.25) heard.push_back(db(rms(inside_piece, t, t + 0.25) / rms(as_loop, t, t + 0.25)));
    const auto at_section = [&](double sections) { return heard[static_cast<std::size_t>((sections * quarter - 0.5) / 0.25)]; };
    double jump = 0.0, loudest = -100.0;
    for (std::size_t i = 0; i < heard.size(); ++i) {
        loudest = std::max(loudest, heard[i]);
        if (i > 0) jump = std::max(jump, std::abs(heard[i] - heard[i - 1]));
    }
    const double a1 = at_section(0.3), a2 = at_section(1.5), b1 = at_section(2.5), b2 = at_section(3.55), again = at_section(4.3);
    check(a1 < -2.0 && a1 > -3.5 && a2 > a1 + 0.8 && b1 > a2 + 0.4 && b2 > b1 + 0.2 && std::abs(b2) < 0.2 && std::abs(again - a1) < 0.3,
          "Arco en el motor: crece de seccion en seccion y vuelve al principio", text("A1 %+.1f, A2 %+.1f, B1 %+.1f, B2 %+.1f, y otra vez A1 %+.1f dB", a1, a2, b1, b2, again));
    check(loudest < 0.1 && jump < 0.5, "Arco: nunca anade nivel y nunca da un salto", text("como mucho %+.2f dB; en un cuarto de segundo, %.2f dB", loudest, jump));

    const auto play = [&](const Scene& scene, const std::vector<std::uint32_t>& blocks, double seconds, const Automation& extra = {}) {
        auto engine = make_breathing_engine(scene);
        return render(*engine, static_cast<std::uint32_t>(seconds * kSampleRate), blocks, [&](Engine& e, std::uint32_t frame) {
            if (frame == 0) for (std::size_t l = 0; l < kRoleCount; ++l) fx_layer(e, l, static_cast<int>(l), kEnsemblePans[l]);
            if (extra) extra(e, frame);
        });
    };
    const auto whole = play(suite, {512}, 4.6 * quarter);
    check(peak(whole) < 0.5f, "Arco: con la orquesta, el limitador sigue dormido", text("pico %.1f dBFS", db(peak(whole))));
    check_no_clicks(whole, "  sin clicks en los cambios de seccion");

    // Entrar y salir de una pieza, con pausas: ni saltos ni dependencia del bloque.
    const auto travel = [&](Engine& e, std::uint32_t frame) {
        const std::uint32_t tick = frame / kGrid;
        if (tick == 250) e.set_scene(suite);
        if (tick == 800) e.set_scene(loop);
        if (tick == 1000) e.set_playing(false);
        if (tick == 1040) e.set_playing(true);
        if (tick == 1100) e.set_scene(suite);
    };
    const auto reference = play(loop, {512}, 15.0, travel);
    check(play(loop, {64}, 15.0, travel) == reference && play(loop, {1, 37, 211, 480, 7, 128}, 15.0, travel) == reference, "Arco, sala, imagen y roces: identicos con bloques de 64, 512 e irregulares");
    check_no_clicks(reference, "  sin clicks al entrar y salir de la pieza");
}

// --- Nivel de cada capa, para la imagen ------------------------------------------------------

void test_layer_levels() {
    const Scene embers = *own_scene(0);
    const auto level = [](const Engine& engine, std::size_t layer) { return engine.feedback().layer_level[layer].load(); };

    // Cada papel, solo: lo que se publica acompaña a lo que se oye.
    for (int role = 0; role < kRoleCount; ++role) {
        auto engine = make_breathing_engine(embers);
        engine->modulation(3).reverb_send = 0.0f;
        engine->modulation(3).expression = 0.55f; // La de un trazo en reposo
        engine->set_layer(3, role_layer(role));
        std::vector<float> levels;
        bool others_silent = true;
        const auto out = channel(render(*engine, 40 * 48000, {kGrid}, [&](Engine& e, std::uint32_t frame) {
            if (frame > 0) levels.push_back(level(e, 3));
            for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) others_silent = others_silent && (l == 3 || level(e, l) == 0.0f);
        }), 0);
        int silent_blocks = 0, wrong = 0;
        for (std::size_t i = 12000 / kGrid; i < levels.size(); ++i) {
            // El último cuarto de segundo de la salida, frente al nivel que se ve.
            const auto end = out.begin() + static_cast<std::ptrdiff_t>((i + 1) * kGrid);
            float heard = 0.0f;
            for (auto it = end - 12000; it != end; ++it) heard = std::max(heard, std::abs(*it));
            if (heard < 1.0e-4f) {
                ++silent_blocks;
                wrong += levels[i] > 0.02f;
            }
        }
        std::vector<float> sorted = levels;
        std::sort(sorted.begin(), sorted.end());
        const auto quantile = [&](double q) { return sorted[static_cast<std::size_t>(q * static_cast<double>(sorted.size() - 1))]; };
        check(others_silent && sorted.back() > 0.02f && sorted.back() < 1.0f && wrong == 0, "Actividad: sigue a su capa y a ninguna otra",
              text("%s: mediana %.3f, p90 %.3f, maximo %.3f, %d bloques en silencio", kInstrumentNames[static_cast<std::size_t>(role_layer(role).instrument)],
                   quantile(0.5), quantile(0.9), sorted.back(), silent_blocks));
        if (role == 3) check(silent_blocks > 100 && quantile(0.05) < 1.0e-3f, "Actividad: el descanso del clarinete se ve como silencio");

        engine->set_playing(false);
        render(*engine, 3 * 48000, {512});
        check(level(*engine, 3) < 1.0e-3f, "  y en pausa cae a cero");
        engine->set_playing(true);
        render(*engine, 24000, {512});
        engine->clear_layer(3);
        render(*engine, 4800, {512});
        check(level(*engine, 3) == 0.0f, "  igual que al borrar la capa");
    }

    // Se mide por muestra: no depende del tamaño de bloque.
    const auto levels_with = [&](const std::vector<std::uint32_t>& blocks) {
        auto engine = make_breathing_engine(embers);
        render(*engine, 4 * 48000, blocks, ensemble_session);
        std::array<float, Engine::kMaxLayers> out{};
        for (std::size_t l = 0; l < out.size(); ++l) out[l] = level(*engine, l);
        return out;
    };
    const auto reference = levels_with({512});
    check(reference[0] > 0.0f && levels_with({64}) == reference && levels_with({1, 37, 211, 480, 7, 128}) == reference,
          "Actividad: identica con bloques de 64, 512 e irregulares");
}

// --- Niveles por instrumento y exportación (Slice 14a) -------------------------------------

// Una orquesta con todo lo que puede llevar un lienzo: gestos, goma, matices, espejo y niveles.
Score canvas_score(const Scene& scene, double beats) {
    Score score;
    score.seed = kBreathSeed;
    score.beats = beats;
    score.scenes.push_back(scene);
    score.events.push_back({0.0, ScoreEvent::SetScene{0}});
    score.events.push_back({0.0, ScoreEvent::SetLevel{Instrument::Viola, 0.6f}});
    score.events.push_back({0.0, ScoreEvent::SetLevel{Instrument::Celesta, kMaxLevel}});
    for (int role = 0; role < kRoleCount; ++role) {
        LayerConfig config = role_layer(role);
        if (role == 1) config.gesture.voicing = Voicing::Full;
        if (role == 2) config.phase_mask = 0xFFFF00FFu;
        if (role == 3) config.gesture.mirror_voice = true;
        LayerModulation modulation;
        modulation.expression = 0.6f;
        modulation.pan = 0.3f * static_cast<float>(role) - 0.6f;
        modulation.spread = role == 3 ? 0.6f : 0.0f;
        modulation.send_water = role == 1 ? 1.0f : 0.0f;
        modulation.send_echo = role == 4 ? 1.0f : 0.0f;
        modulation.send_breeze = role == 2 ? 0.7f : 0.0f;
        score.layers.push_back(config);
        const auto layer = static_cast<std::size_t>(role);
        score.events.push_back({0.0, ScoreEvent::AddLayer{layer, layer, ModulationValues(modulation)}});
    }
    return score;
}

std::vector<float> play_score(const Score& score, const std::vector<std::uint32_t>& blocks) {
    OfflineRenderer renderer(score);
    std::vector<float> out, block;
    for (std::size_t i = 0;; ++i) {
        const std::uint32_t frames = blocks[i % blocks.size()];
        block.resize(2 * static_cast<std::size_t>(frames));
        const std::uint32_t got = renderer.render(block.data(), frames);
        out.insert(out.end(), block.begin(), block.begin() + 2 * static_cast<std::ptrdiff_t>(got));
        if (got < frames) return out;
    }
}

double loudest_db(const std::vector<float>& stereo, double from_s, double to_s) {
    float p = 1.0e-10f;
    const auto at = [&](double s) { return std::min(stereo.size(), 2 * static_cast<std::size_t>(s * kSampleRate)); };
    for (std::size_t i = at(from_s); i < at(to_s); ++i) p = std::max(p, std::abs(stereo[i]));
    return 20.0 * std::log10(p);
}

void test_instrument_levels() {
    const Scene embers = *own_scene(0);
    const auto one = [&](int role, float sends) {
        auto engine = make_breathing_engine(embers);
        LayerModulation& m = engine->modulation(2);
        m.expression = 0.35f; // Lejos del limitador: lo que queda es lineal
        m.send_water = m.send_echo = m.send_breeze = sends;
        engine->set_layer(2, role_layer(role));
        return engine;
    };
    LevelSmoother smoother;
    smoother.prepare(kSampleRate, 0.040);
    smoother.snap(0.3f);
    smoother.set_target(1.0f);
    for (int i = 0; i < 48000; ++i) smoother.next();
    const bool back = smoother.next() == 1.0f;
    smoother.set_target(0.0f);
    for (int i = 0; i < 48000; ++i) smoother.next();
    check(back && smoother.is_silent(), "Niveles: llegan a 1 y a 0 exactos, no se quedan a las puertas");

    for (int role = 0; role < kRoleCount; ++role) {
        const Instrument instrument = role_layer(role).instrument;
        const char* const name = kInstrumentNames[static_cast<std::size_t>(instrument)];
        const auto natural = render(*one(role, 0.0f), 6 * 48000, {512});
        auto same = one(role, 0.0f);
        for (int i = 0; i < kInstrumentCount; ++i) same->instrument_level(static_cast<Instrument>(i)) = i == static_cast<int>(instrument) ? 1.0f : 0.0f;
        check(render(*same, 6 * 48000, {512}) == natural, "Niveles: a 1, identico bit a bit; los demas no lo tocan", name);

        auto half = one(role, 0.0f);
        half->instrument_level(instrument) = 0.5f;
        same = one(role, 0.0f); // Entra ya con su nivel, sin rampa desde 1
        half->set_layer(2, role_layer(role));
        const auto halved = render(*half, 6 * 48000, {512});
        const double drop = loudest_db(halved, 1.0, 6.0) - loudest_db(natural, 1.0, 6.0);
        check(std::abs(drop + 6.02) < 0.7, "Niveles: a la mitad, 6 dB menos", text("%s: %.2f dB", name, drop));

        // Callado desde el principio no llega nada a ningún bus.
        auto silent = std::make_unique<Engine>();
        silent->set_variation(true, kBreathSeed);
        silent->instrument_level(instrument) = 0.0f;
        silent->prepare();
        silent->set_scene(embers);
        silent->modulation(2).send_water = silent->modulation(2).send_echo = silent->modulation(2).send_breeze = 1.0f;
        silent->modulation(2).reverb_send = 1.0f;
        silent->set_layer(2, role_layer(role));
        silent->set_playing(true);
        check(peak(render(*silent, 6 * 48000, {512})) == 0.0f, "Niveles: a 0, silencio exacto tambien en la sala y los matices", name);

        // Callado en marcha, a los 4 s: lo que ya estaba en los buses se apaga y no entra nada más.
        auto hushed = one(role, 1.0f);
        bool shown = true;
        const auto out = render(*hushed, 16 * 48000, {512}, [&](Engine& e, std::uint32_t frame) {
            if (frame == 375 * kGrid) e.instrument_level(instrument) = 0.0f;
            if (frame > 600 * kGrid) shown = shown && e.feedback().layer_level[2].load() < 1.0e-3f;
        });
        check(shown && loudest_db(out, 14.0, 16.0) < -85.0, "Niveles: callado en marcha, sin cola fantasma",
              text("%s: %.0f dBFS antes, %.0f diez segundos despues", name, loudest_db(out, 2.0, 4.0), loudest_db(out, 14.0, 16.0)));
    }

    const auto wild = [](Engine& engine, std::uint32_t frame) {
        for (int i = 0; i < kInstrumentCount; ++i) {
            if (frame % (47 * kGrid) == static_cast<std::uint32_t>(i) * 9 * kGrid) {
                engine.instrument_level(static_cast<Instrument>(i)) = (frame / (47 * kGrid)) % 2 == 0 ? 0.0f : kMaxLevel;
            }
        }
    };
    const auto orchestra = [&] {
        auto engine = make_breathing_engine(embers);
        for (int role = 0; role < kRoleCount; ++role) {
            engine->modulation(static_cast<std::size_t>(role)).expression = 0.5f;
            engine->set_layer(static_cast<std::size_t>(role), role_layer(role));
        }
        return engine;
    };
    const auto jumpy = render(*orchestra(), 12 * 48000, {512}, wild);
    check(all_finite(jumpy) && peak(jumpy) < 0.98f, "Niveles: a saltos entre 0 y el tope, sin saturar", text("pico %.3f", peak(jumpy)));
    check_no_clicks(jumpy, "  y sin clicks");
    check(render(*orchestra(), 12 * 48000, {64, 17, 480}, wild) == jumpy, "  y no depende del tamano de bloque");

    auto top = one(3, 0.0f), over = one(3, 0.0f), odd = one(3, 0.0f);
    top->instrument_level(Instrument::Clarinet) = kMaxLevel;
    over->instrument_level(Instrument::Clarinet) = 40.0f;
    odd->instrument_level(Instrument::Clarinet) = std::numeric_limits<float>::quiet_NaN();
    check(render(*over, 96000, {512}) == render(*top, 96000, {512}) && render(*odd, 96000, {512}) == render(*one(3, 0.0f), 96000, {512}),
          "Niveles: por encima del tope se acota y un NaN es el neutro");

    // Seis acuarelas calladas piden 18 voces: lo que se oye no puede notarlo.
    const auto crowded = [&](bool with_violas) {
        auto engine = make_breathing_engine(embers);
        engine->instrument_level(Instrument::Viola) = 0.0f;
        constexpr int kHeard[] = {0, 2, 3, 2, 4, 2};
        for (std::size_t i = 0; i < 12; ++i) {
            if (i >= 6 && !with_violas) break;
            LayerConfig config = role_layer(i < 6 ? kHeard[i] : 1);
            if (i >= 6) config.gesture.voicing = Voicing::Full;
            engine->modulation(i).expression = 0.4f;
            engine->set_layer(i, config);
        }
        return render(*engine, 16 * 48000, {512});
    };
    const auto with = crowded(true), without = crowded(false);
    double a = 0.0, b = 0.0;
    for (const float v : with) a += static_cast<double>(v) * v;
    for (const float v : without) b += static_cast<double>(v) * v;
    check(std::abs(10.0 * std::log10(a / b)) < 0.3, "Niveles: lo callado cede sus voces a lo que se oye", text("%.2f dB de diferencia", 10.0 * std::log10(a / b)));
}

void test_offline_render(const std::string& folder) {
    std::string error;
    const Scene suite = *arrange_scene(suite_spec({}), error), embers = *own_scene(0);
    check(piece_beats(suite) == 64.0 && std::fmod(piece_beats(embers), embers.harmony.length_beats()) == 0.0 && piece_beats(embers) >= 64.0,
          "Exportar: la pieza entera, y los bucles hasta 16 compases", text("%.0f y %.0f beats", piece_beats(suite), piece_beats(embers)));

    const Score score = canvas_score(suite, piece_beats(suite));
    const auto out = play_score(score, {4096});
    const double seconds = 64.0 * 60.0 / suite.bpm;
    const auto expected = static_cast<std::size_t>(std::llround(seconds * kSampleRate) + std::llround(OfflineRenderer::kTailSeconds * kSampleRate));
    check(out.size() == 2 * expected, "Exportar: dura la pieza mas 4 s de cola", text("%.2f s", static_cast<double>(out.size()) / 2.0 / kSampleRate));
    check(all_finite(out) && peak(out) < 0.98f && peak(out) > 0.1f, "Exportar: sin NaN ni clipping", text("pico %.3f", peak(out)));
    check_no_clicks(out, "Exportar: sin clicks, tampoco al entrar ni al cerrar");
    check(out[0] == 0.0f && out[1] == 0.0f && out[out.size() - 2] == 0.0f && out.back() == 0.0f, "Exportar: empieza y acaba en cero exacto");
    const double rest = loudest_db(out, seconds + 3.80, seconds + 3.85);
    check(loudest_db(out, seconds + 0.1, seconds + 0.6) > -45.0 && rest < -45.0 && loudest_db(out, seconds + 3.99, seconds + 4.0) < rest - 30.0,
          "Exportar: la cola resuena y se apaga sola antes del fundido",
          text("%.0f dBFS al soltar, %.0f a los 2 s, %.0f antes del fundido", loudest_db(out, seconds + 0.1, seconds + 0.6), loudest_db(out, seconds + 1.9, seconds + 2.1), rest));

    // Es el mismo motor que suena en vivo: a mano, y sin la rampa del principio, da lo mismo.
    auto live = std::make_unique<Engine>();
    live->set_variation(true, score.seed);
    live->prepare();
    live->set_scene(suite);
    live->instrument_level(Instrument::Viola) = 0.6f;
    live->instrument_level(Instrument::Celesta) = kMaxLevel;
    for (const ScoreEvent& event : score.events) {
        if (const auto* add = std::get_if<ScoreEvent::AddLayer>(&event.action)) {
            add->modulation.write_to(live->modulation(add->layer));
            live->set_layer(add->layer, score.layers[add->config]);
        }
    }
    live->set_playing(true);
    const auto heard = render(*live, 20 * 48000, {512});
    check(std::equal(heard.begin() + 2 * 240, heard.end(), out.begin() + 2 * 240), "Exportar: identico al motor en vivo desde el principio de la pieza");

    // Una línea de tiempo, como las que mandará el Slice 14b: la escena entra a mitad y cambia el tempo.
    Score story = canvas_score(suite, 26.0);
    std::erase_if(story.events, [](const ScoreEvent& e) { return std::holds_alternative<ScoreEvent::AddLayer>(e.action); });
    story.scenes.push_back(*own_scene(3));
    story.layers[2].phase_mask = 0xFFFFFFFFu; // Entra a mitad de un compás: que no caiga en un hueco
    LayerModulation bright;
    bright.filter_cutoff = 0.9f;
    LayerGesture high;
    high.register_shift = 5;
    story.events.push_back({21.7, ScoreEvent::RemoveLayer{2}}); // Desordenados a propósito
    story.events.push_back({4.3, ScoreEvent::AddLayer{2, 2, ModulationValues(bright)}});
    story.events.push_back({6.1, ScoreEvent::AddLayer{3, 3, ModulationValues()}});
    story.events.push_back({9.2, ScoreEvent::SetScene{1}});
    story.events.push_back({12.01, ScoreEvent::SetGesture{2, high}});
    story.events.push_back({14.5, ScoreEvent::SetLevel{Instrument::Harp, 0.4f}});
    story.events.push_back({16.0, ScoreEvent::Modulate{3, ModulationValues(bright)}});
    story.events.push_back({17.3, ScoreEvent::SetMask{3, 0x0F0F0F0Fu}});
    story.events.push_back({18.0, ScoreEvent::TouchLayer{3}});
    const auto told = play_score(story, {4096});
    const double first = 4.3 * 60.0 / suite.bpm;
    const double lasts = 12.0 * 60.0 / suite.bpm + 14.0 * 60.0 / own_scene(3)->bpm + OfflineRenderer::kTailSeconds;
    check(loudest_db(told, 0.0, first - 0.001) < -190.0 && loudest_db(told, first, first + 0.3) > -50.0 &&
              std::abs(static_cast<double>(told.size()) / 2.0 / kSampleRate - lasts) < 0.001,
          "Partitura: cada orden entra en su beat, tambien tras cambiar el tempo", text("%.2f s", static_cast<double>(told.size()) / 2.0 / kSampleRate));
    check(play_score(story, {64, 333, 1}) == told, "Partitura: determinista y sin depender del tamano de bloque");
    check_no_clicks(told, "Partitura: sin clicks");

    // El archivo, leído byte a byte.
    const std::string path = folder + "test_slice14a_export.wav";
    WavFile wav;
    const auto frames = static_cast<std::uint32_t>(out.size() / 2);
    const bool saved = wav.open(path, 48000) && wav.write(out.data(), 1000) && wav.write(out.data() + 2000, frames - 1000) && wav.close();
    std::ifstream file(path, std::ios::binary);
    const std::vector<char> bytes((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
    const auto read = [&](std::size_t at, int count) {
        std::uint32_t value = 0;
        for (int i = 0; i < count; ++i) value |= static_cast<std::uint32_t>(static_cast<unsigned char>(bytes[at + static_cast<std::size_t>(i)])) << (8 * i);
        return value;
    };
    bool header = saved && bytes.size() == 44 + 3 * out.size();
    header = header && std::string(bytes.data(), 4) == "RIFF" && read(4, 4) == bytes.size() - 8 && std::string(bytes.data() + 8, 8) == "WAVEfmt " && read(16, 4) == 16 &&
             read(20, 2) == 1 && read(22, 2) == 2 && read(24, 4) == 48000 && read(28, 4) == 288000 && read(32, 2) == 6 && read(34, 2) == 24 &&
             std::string(bytes.data() + 36, 4) == "data" && read(40, 4) == bytes.size() - 44;
    check(header, "WAV: estereo, 48 kHz, PCM de 24 bits, con sus tamanos", path);
    double worst = header ? 0.0 : 1.0;
    for (std::size_t i = 0; header && i < out.size(); ++i) {
        const auto value = static_cast<std::int32_t>(read(44 + 3 * i, 3) << 8) >> 8;
        worst = std::max(worst, std::abs(value / 8388607.0 - static_cast<double>(out[i])));
    }
    check(worst < 1.0e-7, "WAV: cada muestra es la del motor", text("error maximo %.1e", worst));
    const float bad[] = {std::numeric_limits<float>::quiet_NaN(), 3.0f};
    const std::string spare = folder + "test_wav_bad.wav";
    WavFile broken;
    broken.open(spare, 48000);
    broken.write(bad, 1);
    broken.close();
    std::ifstream again(spare, std::ios::binary);
    std::vector<char> tail((std::istreambuf_iterator<char>(again)), std::istreambuf_iterator<char>());
    again.close();
    std::remove(spare.c_str());
    check(tail.size() == 50 && tail[44] == 0 && tail[46] == 0 && tail[49] == 0x7F && !WavFile().open(folder + "no_existe/x.wav", 48000),
          "WAV: un NaN es silencio, lo que sobra se acota y sin carpeta falla");
}

// La repetición (Slice 14b) escribe la partitura a pasos de 1/30 s. Su cuenta del tiempo tiene que ser la del motor.
void test_score_recorder() {
    std::string error;
    Scene suite = *arrange_scene(suite_spec({}), error), tide = *own_scene(3);
    suite.tag = 11, tide.tag = 12;
    constexpr double kStep = 1.0 / 30.0;
    constexpr double kBeats = 88.0;
    ScoreRecorder recorder(7);
    check(!recorder.modulation(0) && !recorder.remove_layer(0) && !recorder.touch_layer(3) && !recorder.set_mask(2, 1u) && !recorder.set_gesture(0, {}),
          "Partitura: una capa que no existe no admite nada");
    recorder.set_scene(tide); // Se cambia de idea antes de empezar
    recorder.set_scene(suite);
    int step = 0;
    for (; recorder.beat() < kBeats; ++step) {
        if (step == 0) recorder.add_layer(1, role_layer(1), -0.3f);
        if (step == 31) recorder.add_layer(2, role_layer(2), 0.4f);
        if (step == 90) recorder.set_level(Instrument::Harp, 0.7f);
        if (step == 100) recorder.set_scene(tide); // Lejos de su compás
        if (step == 700) recorder.set_scene(suite);
        if (step == 900) recorder.set_mask(2, 0u);
        if (LayerModulation* const viola = recorder.modulation(1)) viola->expression = 0.5f + 0.3f * std::sin(0.02f * static_cast<float>(step / 10));
        recorder.advance(kStep);
    }
    recorder.finish(kBeats);
    const Score& score = recorder.score();
    const auto count = [&](auto kind) {
        return std::count_if(score.events.begin(), score.events.end(), [&](const ScoreEvent& e) { return std::holds_alternative<decltype(kind)>(e.action); });
    };
    const auto changes = count(ScoreEvent::Modulate{0, ModulationValues{}});
    check(changes > step / 12 && changes <= step / 10 + 1 && count(ScoreEvent::RemoveLayer{}) == 1 && !recorder.modulation(2) && score.scenes.size() == 2,
          "Partitura: solo anota lo que cambia", text("%d modulaciones en %d pasos", static_cast<int>(changes), step));
    check(!recorder.add_layer(1, role_layer(1), 0.0f) && recorder.modulation(1), "Partitura: una capa ocupada no se pisa");

    OfflineRenderer renderer(score);
    std::vector<float> block(2 * 1600);
    double drift = 0.0;
    int wrong = 0;
    std::uint64_t played = 0;
    for (int i = 1;; ++i) {
        const std::uint32_t got = renderer.render(block.data(), 1600);
        played += got;
        if (got < 1600) break;
        const double seconds = i * kStep;
        if (recorder.beat_at(seconds) >= kBeats) continue; // En la cola el reloj se para
        const EngineFeedback& engine = renderer.feedback();
        drift = std::max(drift, std::abs(engine.beat_position.load() - recorder.beat_at(seconds)));
        const double place = std::fmod(recorder.beat_at(seconds) + 0.01, kBeatsPerBar);
        if (place < 0.02) continue; // Justo en la frontera, una muestra decide
        const Scene& scene = engine.scene_tag == 11 ? suite : tide;
        wrong += engine.scene_tag != recorder.scene_tag_at(seconds) || scene.harmony.span_at(engine.scene_beat).section != recorder.section_at(seconds);
    }
    check(drift < 1.0e-4 && wrong == 0, "Partitura: beat, escena y seccion van con el motor, tambien con dos cambios de tempo", text("%.1e beats, %d distintos", drift, wrong));
    check(std::abs(static_cast<double>(played) / kSampleRate - recorder.duration()) < 1.0e-3, "Partitura: sabe lo que dura, con la cola", text("%.3f s", recorder.duration()));
    double back = 0.0;
    for (double s = 0.0; s < recorder.duration(); s += 0.37) back = std::max(back, std::abs(recorder.seconds_at(recorder.beat_at(s)) - s));
    check(back < 1.0e-9 && recorder.section_at(recorder.duration()) == recorder.section_at(recorder.seconds_at(kBeats) - 0.01),
          "Partitura: de segundos a beats y vuelta; la cola se queda en la ultima seccion");
}

// --- Piezas escritas (Slice 17a) ---------------------------------------------------

std::string read_piece(const char* name) {
    std::ifstream file(std::string(CHROMA_PIECES_DIR "/") + name, std::ios::binary);
    return {std::istreambuf_iterator<char>(file), {}};
}

// Toda nota, del acorde o no, vuelve a ser la misma al resolverla.
void test_relate_note() {
    int wrong = 0, chromatic = 0, chordal = 0;
    for (int root = 0; root < 12; ++root) {
        for (const std::vector<int>& shape : std::vector<std::vector<int>>{{0, 4, 7}, {0, 3, 7, 10}, {0, 3, 6, 9}, {0, 4, 7, 10, 1}, {0, 5, 10}, {0, 4, 8}, {0, 7}}) {
            std::vector<int> tones;
            for (const int interval : shape) tones.push_back((root + interval) % 12);
            const Chord chord = *make_chord(root, root, tones, kNaturals);
            for (const int base : {36, 48, 60, 41}) {
                for (int midi = 0; midi < 128; ++midi) {
                    const RelativeNote note = relate_note(midi, chord, base);
                    wrong += resolve_note(note, chord, base) != midi;
                    chromatic += note.alteration != 0;
                    chordal += (note.ref == NoteRef::ChordTone) != chord_has(chord, midi) || (note.ref == NoteRef::ChordTone && note.alteration != 0);
                }
            }
        }
    }
    check(wrong == 0 && chromatic > 1000 && chordal == 0, "Pieza: cualquier nota se escribe respecto a su acorde y vuelve exacta, al semitono", text("%d distintas, %d cromaticas", wrong, chromatic));
}

void test_piece_file(const SceneSpec& spec, const Scene& scene) {
    std::string error;
    check(spec.bpm == 48.0 && spec.meter == std::array<int, 2>{2, 2} && scene.harmony.length_beats() == 104.0 && scene.harmony.section_length(0) == 52.0 &&
              spec.steps.size() > 16 && scene.harmony.has_sections(),
          "Pieza: tempo, compas y dos secciones de 13 compases", text("%.0f negras por minuto, %d y %d acordes", spec.bpm, static_cast<int>(spec.steps.size()), static_cast<int>(spec.steps_b.size())));
    check(scene.written == std::array<bool, kRoleCount>{true, true, false, true, false}, "  cello, viola y clarinete, escritos; arpa y celesta, no");

    // Lo que hay en los patrones, resuelto como lo hace el motor, contra lo que dice el archivo.
    int notes = 0, wrong = 0, foreign = 0;
    std::size_t most = 0;
    for (int section = 0; section < 2; ++section) {
        for (const int role : {0, 1, 3}) {
            const auto index = static_cast<std::size_t>(role);
            const LayerConfig& part = scene.parts[index];
            const MidiPattern& pattern = section == 0 ? part.pattern : scene.parts_b[index];
            std::vector<PieceNote> played, asked;
            for (std::size_t i = 0; i < pattern.size(); ++i) {
                const Chord& chord = scene.harmony.chord_at(52.0 * section + pattern[i].start_beat);
                const int midi = resolve_note(pattern[i].note, chord, part.register_base);
                foreign += !chord_has(chord, midi);
                played.push_back({role, pattern[i].start_beat, pattern[i].duration_beat, midi, static_cast<int>(std::lround(pattern[i].velocity * 127.0f))});
            }
            for (const PieceNote& note : section == 0 ? spec.notes : spec.notes_b) {
                if (note.role == role) asked.push_back(note);
            }
            const auto before = [](const PieceNote& a, const PieceNote& b) { return a.beat != b.beat ? a.beat < b.beat : a.midi < b.midi; };
            std::sort(played.begin(), played.end(), before);
            std::sort(asked.begin(), asked.end(), before);
            wrong += played != asked;
            notes += static_cast<int>(asked.size());
            most = std::max(most, asked.size());
        }
    }
    check(wrong == 0 && notes == 213 && foreign == 50, "Pieza: el preludio entero, nota a nota, con sus duraciones y sus notas ajenas al acorde", text("%d notas, %d ajenas, %d partes distintas", notes, foreign, wrong));
    check(most > 16 && scene.parts[1].max_polyphony == 3 && scene.parts[0].max_polyphony == 3 && scene.parts[3].max_polyphony == 1,
          "  la viola, a dos y tres voces; el cello, en divisi donde baja", text("%d notas la que mas", static_cast<int>(most)));

    const std::string written = write_scene(spec);
    const auto again = parse_scene(written, error);
    check(again && again->notes == spec.notes && again->notes_b == spec.notes_b && again->cues == spec.cues && again->cues_b == spec.cues_b && spec.cues.size() == 1 && spec.cues_b.size() == 3 && again->key == spec.key && again->meter == spec.meter && again->bpm == spec.bpm && again->order == spec.order &&
              same_steps(again->steps, spec.steps) && same_steps(again->steps_b, spec.steps_b) && write_scene(*again) == written && written.find("Preludio") == std::string::npos,
          "Pieza: escrita y vuelta a leer es la misma, sin su nombre", error);

    const std::string head = "chroma-piece 1\nname Obra\nmode AMinor\nkey 9 11 0 2 4 5 7\ntempo 72.5\nmeter 4 4\n", chord = "chord 4 9 9 9 0 4\n";
    const auto small = parse_scene(head + chord + "note celesta 1.5 0.25 82 100\n", error);
    const auto small_scene = small ? arrange_scene(*small, error) : std::nullopt;
    check(small_scene && small->bpm == 72.5 && small_scene->written[4] && !small_scene->written[0] && resolve_note(small_scene->parts[4].pattern[0].note, small_scene->harmony.chord_at(1.5), small_scene->parts[4].register_base) == 82,
          "Pieza: un solo papel escrito, en un bucle y con una nota cromatica", error);
    int accepted = 0;
    for (const std::string& body : {head + chord + "note organ 0 1 60 80\n", head + chord + "note viola 0 1 60\n", head + chord + "play harp 0\n", head + chord + "play organ 0 1\n", head + chord + "play harp 0 1 2\n", "chroma-scene 1\n" + chord + "play harp 0 1\n", head + chord + "note viola 0 1 60 0\n", head + chord + "note viola 0 1 60 80 1\n",
                                    head + "bpm 80\n" + chord, head + "meter 3 4\n" + chord, head + "key 0 2 4\n" + chord, head + "key 0 0 2 4 5 7 9\n" + chord, head + chord + "key 0 2 4 5 7 9 11\n",
                                    std::string("chroma-piece 2\ntempo 80\n") + chord, "chroma-scene 1\nbpm 80\n" + chord + "note viola 0 1 60 80\n"}) {
        accepted += parse_scene(body, error).has_value();
    }
    check(accepted == 0, "Pieza: rechaza lo que no entiende", text("%d aceptadas", accepted));
    int played = 0;
    std::string crowd;
    for (int i = 0; i < 256; ++i) crowd += "note viola " + std::to_string(i / 128.0) + " 0.01 60 80\n";
    const auto full = parse_scene(head + chord + crowd, error);
    const auto full_scene = full ? arrange_scene(*full, error) : std::nullopt;
    check(full_scene && full_scene->parts[1].pattern.size() == 256, "Pieza: caben 256 notas en un papel");
    crowd.clear();
    for (int i = 0; i < 257; ++i) crowd += "note viola " + std::to_string(i / 128.0) + " 0.01 60 80\n";
    for (const std::string& notes_of : {std::string("note viola 0 1 47 80\n"), std::string("note clarinet 0 1 92 80\n"), std::string("note viola 4 1 60 80\n"), std::string("note viola 0 0 60 80\n"), std::string("note viola 0 1 60 80\nplay viola 0 1\n"), std::string("play viola 3 2\n"), std::string("play viola -1 2\n"), std::string("play viola 0 0\n"), crowd}) {
        const auto bad = parse_scene(head + chord + notes_of, error);
        played += !bad || arrange_scene(*bad, error).has_value() || error.find("viola") == std::string::npos && error.find("clarinet") == std::string::npos;
    }
    const auto half = parse_scene(head + "form A B\nsection A\n" + chord + "note viola 0 1 60 80\nsection B\n" + chord, error);
    played += !half || arrange_scene(*half, error).has_value();
    check(played == 0, "  y no mueve de octava lo que no cabe en su instrumento, ni deja media pieza sin tocar", error);
}

// Una capa sola de la pieza. El motor empieza en su primera nota: delante va el silencio que se salta, y así los beats se
// cuentan siempre desde el principio de la escena.
std::vector<float> play_part(const Scene& scene, int role, double from_beat, double beats, std::uint32_t seed = kBreathSeed, const LayerGesture& gesture = {}, std::uint32_t mask = 0xFFFFFFFFu,
                             const std::vector<std::uint32_t>& blocks = {512}) {
    auto engine = make_breathing_engine(scene, seed);
    const auto at = [&](double beat) { return static_cast<std::uint32_t>(std::llround(beat * 60.0 / scene.bpm * kSampleRate / kGrid)) * kGrid; };
    const std::uint32_t skipped = at(opening_beat(scene));
    const auto add = [&](Engine& e) {
        LayerConfig config = role_layer(role);
        config.gesture = gesture;
        config.phase_mask = mask;
        e.modulation(0).reverb_send = 0.0f;
        e.set_layer(0, config);
    };
    if (from_beat == 0.0) add(*engine);
    auto out = render(*engine, at(from_beat + beats) - skipped, blocks, [&](Engine& e, std::uint32_t frame) {
        if (from_beat > 0.0 && frame + skipped == at(from_beat)) add(e);
    });
    out.insert(out.begin(), 2 * static_cast<std::size_t>(skipped), 0.0f);
    return out;
}

void test_piece_audio(const SceneSpec& spec, const Scene& scene) {
    const double beat_s = 60.0 / scene.bpm;
    const auto slice = [&](const std::vector<float>& mono, double beat, double seconds) {
        const auto from = static_cast<std::ptrdiff_t>(beat * beat_s * kSampleRate);
        return std::vector<float>(mono.begin() + from, mono.begin() + std::min(from + static_cast<std::ptrdiff_t>(seconds * kSampleRate), static_cast<std::ptrdiff_t>(mono.size())));
    };

    // La melodía entera, medida en el audio: lo que suena es lo que hay escrito.
    const auto song = channel(play_part(scene, 3, 0.0, 104.0), 0);
    int measured = 0, off = 0;
    double worst = 0.0;
    for (int section = 0; section < 2; ++section) {
        for (const PieceNote& note : section == 0 ? spec.notes : spec.notes_b) {
            if (note.role != 3 || note.beats < 0.5) continue;
            const double away = std::abs(cents(measure_hz(slice(song, 52.0 * section + note.beat + 0.2, 0.33), kSampleRate), midi_hz(note.midi)));
            worst = std::max(worst, away);
            off += away > 30.0;
            ++measured;
        }
    }
    check(measured > 60 && off == 0, "Pieza: el clarinete canta la melodia de Chopin, nota a nota", text("%d notas medidas, %d distintas, la peor a %.0f cents", measured, off, worst));

    // Los acordes: cada nota escrita se oye más que los semitonos vecinos que no están.
    int chords = 0, weak = 0;
    for (const int role : {0, 1}) {
        const auto hand = channel(play_part(scene, role, 0.0, 104.0), 0);
        for (int section = 0; section < 2; ++section) {
            const auto& notes = section == 0 ? spec.notes : spec.notes_b;
            for (const PieceNote& note : notes) {
                if (note.role != role || std::fmod(note.beat, 1.0) != 0.0) continue;
                const auto heard = slice(hand, 52.0 * section + note.beat + 0.15, 0.45);
                const auto energy = [&](int midi) { return std::abs(project(heard.data(), heard.size(), midi_hz(midi), kSampleRate, 0.0)); };
                for (const int near : {note.midi - 1, note.midi + 1}) {
                    const bool present = std::any_of(notes.begin(), notes.end(), [&](const PieceNote& other) { return other.role == role && std::abs(other.beat - note.beat) < 0.6 && other.midi == near; });
                    weak += !present && energy(note.midi) < 2.0 * energy(near);
                }
                ++chords;
            }
        }
    }
    check(chords > 100 && weak == 0, "Pieza: la mano izquierda suena en la viola y el cello, con todas sus voces", text("%d notas, %d dudosas", chords, weak));

    // El arreglo aprobado: la cuerda acompaña y el clarinete manda, también en el clímax (beats 64 a 74).
    const auto melody = a_weighted(song);
    auto strings = a_weighted(channel(play_part(scene, 0, 0.0, 104.0), 0));
    const auto violas = a_weighted(channel(play_part(scene, 1, 0.0, 104.0), 0));
    for (std::size_t i = 0; i < strings.size(); ++i) strings[i] += violas[i];
    const auto below = [&](double from, double to) {
        const auto power = [&](const std::vector<double>& x) {
            double sum = 0.0;
            for (auto i = static_cast<std::size_t>(from * beat_s * kSampleRate); i < static_cast<std::size_t>(to * beat_s * kSampleRate); ++i) sum += x[i] * x[i];
            return sum;
        };
        return 10.0 * std::log10(power(strings) / power(melody));
    };
    const double calm = below(4.0, 48.0), growing = below(52.0, 64.0), climax = below(64.0, 74.0), after = below(76.0, 90.0);
    check(std::max({calm, growing, climax}) < -3.0 && after < -2.0 && std::min({calm, growing, climax, after}) > -12.0, "Pieza: la cuerda, por debajo del clarinete tambien en el climax",
          text("%.1f, %.1f, %.1f y %.1f dB(A)", calm, growing, climax, after));

    // Escrita quiere decir escrita: ni la semilla ni la forma del trazo la cambian.
    const auto plain = play_part(scene, 3, 0.0, 24.0);
    const LayerGesture lively{5, 2.0f, 1.0f, false, 2.0f, Tone::Light, Voicing::Natural, true};
    check(play_part(scene, 3, 0.0, 24.0, kBreathSeed + 9, lively) == plain, "Pieza: ni la semilla ni el gesto cambian una parte escrita");
    check(play_part(scene, 3, 0.0, 24.0, kBreathSeed, {}, 0xFFFFFFFFu, {64}) == plain && play_part(scene, 3, 0.0, 24.0, kBreathSeed, {}, 0xFFFFFFFFu, {1, 37, 211, 480, 7, 128}) == plain,
          "  identica bit a bit con bloques de 64, 512 e irregulares");

    // Entrar tarde: retoma la nota que suena, y respeta un silencio.
    const auto level = [&](const std::vector<float>& stereo, double from, double to) { return loudest_db(stereo, from * beat_s, to * beat_s); };
    const auto early = play_part(scene, 3, 106.2, 2.8), late = play_part(scene, 3, 5.0, 2.0); // El silencio, en la segunda vuelta
    check(level(early, 106.2, 106.99) < -90.0 && level(early, 107.1, 107.7) > -40.0, "Pieza: una capa que nace en el silencio de la anacrusa espera a su nota",
          text("%.0f y %.0f dBFS", level(early, 106.2, 106.99), level(early, 107.1, 107.7)));
    check(level(late, 5.2, 6.8) > -40.0 && std::abs(cents(measure_hz(slice(channel(late, 0), 5.6, 0.33), kSampleRate), midi_hz(71))) < 30.0, "  y a mitad de una nota larga, la retoma");

    // La goma: el tramo 12 de los 32 va del beat 19,5 al 21,125, en mitad de un La.
    const auto holed = play_part(scene, 3, 0.0, 26.0, kBreathSeed, {}, ~(1u << 12));
    check(level(holed, 20.4, 21.1) < -60.0 && level(holed, 21.6, 22.8) > -40.0 && std::abs(cents(measure_hz(slice(channel(holed, 0), 21.8, 0.33), kSampleRate), midi_hz(69))) < 30.0,
          "Pieza: un tramo borrado calla y, al salir, vuelve la nota que tocaba", text("%.0f y %.0f dBFS", level(holed, 20.4, 21.1), level(holed, 21.6, 22.8)));
    check_no_clicks(holed, "  sin clicks");

    // Arpa y celesta improvisan sobre los acordes de Chopin.
    int outside = 0, improvised = 0;
    for (const int role : {2, 4}) {
        for (const BreathNote& note : perform(scene, role, 3, 104.0).notes) {
            outside += !scale_has(scene.harmony.chord_at(note.start), note.midi);
            ++improvised;
        }
    }
    check(improvised > 60 && outside == 0, "Pieza: arpa y celesta, sin parte, improvisan en su armonia", text("%d notas, %d fuera", improvised, outside));
}

// Tramos (`play`): arpa y celesta solo suenan en los suyos, y apagarlos deja la pieza como si no los tuviera.
void test_piece_cues(const Scene& scene) {
    const double beat_s = 60.0 / scene.bpm;
    const auto level = [&](const std::vector<float>& stereo, double from, double to) { return loudest_db(stereo, from * beat_s, to * beat_s); };
    struct Cue { double from, to; };
    const std::vector<std::vector<Cue>> cues{{{28, 39}, {65, 91}}, {{66, 71.5}, {76, 81}}}; // Beats de la escena
    for (int i = 0; i < 2; ++i) {
        const int role = i == 0 ? 2 : 4;
        const auto out = play_part(scene, role, 0.0, 208.0);
        double loudest = -200.0, softest = 0.0;
        for (int turn = 0; turn < 2; ++turn) {
            double quiet_from = turn == 0 ? 0.0 : 104.0; // Lo último ya se ha apagado
            for (const Cue& cue : cues[static_cast<std::size_t>(i)]) {
                const double from = 104.0 * turn + cue.from, to = 104.0 * turn + cue.to;
                // Lo pulsado muere solo: no se mide mientras resuena.
                if (from > quiet_from) loudest = std::max(loudest, level(out, quiet_from, from));
                softest = std::min(softest, level(out, from, to));
                quiet_from = to + 6.0;
            }
            loudest = std::max(loudest, level(out, quiet_from, 104.0 * (turn + 1)));
        }
        check(loudest < -60.0 && softest > -45.0, i == 0 ? "Tramos: el arpa solo suena en los suyos, tambien en la segunda vuelta" : "Tramos: la celesta, tambien, y calla en toda la A",
              text("fuera %.0f, dentro %.0f dBFS", loudest, softest));
        check_no_clicks(out, "  sin clicks");
        const auto start = play_part(scene, role, 60.0, 34.0, kBreathSeed, {}, 0xFFFFFFFFu, {512});
        check(play_part(scene, role, 60.0, 34.0, kBreathSeed, {}, 0xFFFFFFFFu, {1, 37, 211, 480, 7, 128}) == start, "  y no dependen del bloque");
    }

    // Con la goma: suena donde lo permiten los dos.
    const auto both = play_part(scene, 2, 0.0, 46.0, kBreathSeed, {}, 0x000FFFFFu); // Hasta el beat 32,5 de la A
    check(level(both, 0.0, 28.0) < -90.0 && level(both, 28.0, 32.0) > -45.0 && level(both, 38.5, 46.0) < -60.0, "Tramos: se suman a lo que borra la goma",
          text("%.0f, %.0f y %.0f dBFS", level(both, 0.0, 28.0), level(both, 28.0, 32.0), level(both, 38.5, 46.0)));

    Scene free = scene;
    free.cues = {};
    const auto run = [&](const Scene& played, int off_at) { // Beat en el que se apagan; -1, nunca
        auto engine = make_breathing_engine(played);
        engine->modulation(0).reverb_send = 0.0f;
        engine->set_layer(0, role_layer(2));
        if (off_at == 0) engine->set_cues(2, false);
        const auto frame_of = [&](double beat) { return static_cast<std::uint32_t>(beat * beat_s * kSampleRate / kGrid) * kGrid; };
        return render(*engine, frame_of(30.0), {512}, [&](Engine& e, std::uint32_t frame) {
            if (off_at > 0 && frame == frame_of(off_at)) e.set_cues(2, false);
        });
    };
    const auto always = run(free, -1);
    check(run(scene, 0) == always && level(always, 0.0, 4.0) > -45.0, "Tramos: apagados con set_cues(), identico bit a bit a la pieza sin ellos");
    const auto released = run(scene, 9);
    check(level(released, 0.0, 9.0) < -90.0 && level(released, 9.0, 13.0) > -45.0, "  y a mitad, la capa vuelve en el acto", text("%.0f y %.0f dBFS", level(released, 0.0, 9.0), level(released, 9.0, 13.0)));

    // Como en el lienzo: el arpa y la celesta de la obra, calladas, y alguien pinta con una de las dos en el beat 9.
    enum class Hand { Joins, Opens };
    const auto painted = [&](int role, int heard, Hand hand) {
        auto engine = make_breathing_engine(scene);
        for (std::size_t i = 0; i < 2; ++i) engine->modulation(i).reverb_send = 0.0f;
        engine->modulation(3).reverb_send = 0.0f;
        if (hand == Hand::Joins || heard != role) engine->set_layer(0, role_layer(heard));
        const auto frame_of = [&](double beat) { return static_cast<std::uint32_t>(beat * beat_s * kSampleRate / kGrid) * kGrid; };
        return render(*engine, frame_of(16.0), {512}, [&](Engine& e, std::uint32_t frame) {
            if (frame != frame_of(9.0)) return;
            e.set_cues(role, false);
            if (hand == Hand::Joins) e.touch_layer(0);
            else if (heard == role) e.set_layer(3, role_layer(role));
        });
    };
    for (const int role : {2, 4}) {
        for (const Hand hand : {Hand::Joins, Hand::Opens}) {
            const auto out = painted(role, role, hand);
            check(level(out, 0.0, 8.95) < -90.0 && level(out, 9.0, 9.5) > -50.0, // Entra en la rejilla, un instante antes del 9
                  (std::string(role == 2 ? "Tramos: el arpa" : "Tramos: la celesta") + (hand == Hand::Joins ? ", pintada sobre su capa callada," : ", pintada en una capa nueva,") + " suena al momento").c_str(),
                  text("%.0f y %.0f dBFS", level(out, 0.0, 8.95), level(out, 9.0, 9.5)));
            check_no_clicks(out, "  sin clicks");
        }
        check(level(painted(role, 6 - role, Hand::Opens), 0.0, 16.0) < -90.0, "  y no despierta a la otra");
    }

    // En la partitura de una repetición: se suelta en el beat 10 y vuelve a sus tramos en el 18.
    ScoreRecorder recorder(kBreathSeed);
    recorder.set_scene(scene);
    recorder.add_layer(0, role_layer(2), 0.0f);
    recorder.modulation(0)->reverb_send = 0.0f;
    recorder.advance(recorder.seconds_at(10.0));
    recorder.set_cues(2, false);
    recorder.advance(recorder.seconds_at(18.0) - recorder.seconds());
    recorder.set_cues(2, true);
    recorder.advance(1.0);
    recorder.finish(28.0);
    const double start = opening_beat(scene); // Aquí el primer instante es el de la primera nota
    const auto replayed = play_score(recorder.score(), {4096});
    check(level(replayed, 0.0, 10.0 - start - 0.1) < -90.0 && level(replayed, 10.0 - start, 14.0 - start) > -45.0 && level(replayed, 24.0 - start, 28.0 - start) < -60.0,
          "Tramos: en una partitura se sueltan y vuelven en su beat",
          text("%.0f, %.0f y %.0f dBFS", level(replayed, 0.0, 10.0 - start - 0.1), level(replayed, 10.0 - start, 14.0 - start), level(replayed, 24.0 - start, 28.0 - start)));
    check(play_score(recorder.score(), {1, 37, 211, 480, 7, 128}) == replayed, "  y no depende del bloque");
}

// El reloj, al entrar parada, empieza en la primera nota escrita. Los compases no se mueven.
void test_piece_opening(const Scene& scene) {
    const auto beat = [](const Engine& engine) { return engine.feedback().beat_position.load(); };
    std::vector<float> block(2 * 480);
    auto engine = std::make_unique<Engine>();
    engine->prepare();
    engine->set_scene(scene);
    check(opening_beat(scene) == 3.0 && beat(*engine) == 3.0 && engine->feedback().scene_beat.load() == 3.0, "Comienzo: el reloj espera en la primera nota escrita, el beat 3", text("%.3f", beat(*engine)));
    engine->set_scene(scene);
    engine->prepare(44100.0, scene.bpm);
    engine->process(block.data(), 480);
    check(std::abs(beat(*engine) - 3.0) < 1.0e-4, "  tambien si el dispositivo se vuelve a abrir, y sin avanzar mas", text("%.3f", beat(*engine)));
    engine->set_scene(*own_scene(3));
    check(opening_beat(*own_scene(3)) == 0.0 && std::abs(beat(*engine) - 3.0) < 1.0e-4, "  y una escena sin partitura no lo mueve");

    engine = std::make_unique<Engine>();
    engine->prepare();
    engine->set_scene(*own_scene(0));
    engine->set_playing(true);
    for (int i = 0; i < 110; ++i) engine->process(block.data(), 480);
    engine->set_scene(scene);
    for (int i = 0; i < 100; ++i) engine->process(block.data(), 480); // Entra en el beat 4, a los 2 s
    check(std::abs(beat(*engine) - (4.0 + 0.1 * 48.0 / 60.0)) < 0.01, "  en marcha entra en su compas, con su silencio", text("%.2f", beat(*engine)));
    engine->set_playing(false);
    engine->process(block.data(), 480);
    engine->set_scene(scene);
    check(std::abs(beat(*engine) - 7.0) < 1.0e-6, "  y parada a mitad de un compas, en la nota que venga", text("%.2f", beat(*engine)));

    // La partitura de la repetición lleva la misma cuenta.
    ScoreRecorder recorder(3);
    Scene tide = *own_scene(3);
    tide.tag = 12;
    recorder.set_scene(tide);
    recorder.set_scene(scene);
    recorder.add_layer(3, role_layer(3), 0.0f);
    recorder.advance(1.0);
    recorder.finish(104.0);
    check(recorder.beat_at(0.0) == 3.0 && std::abs(recorder.duration() - (101.0 * 1.25 + 4.0)) < 1.0e-9 && recorder.section_at(48.9 * 1.25) == 0 && recorder.section_at(49.1 * 1.25) == 1,
          "Comienzo: la partitura empieza en el mismo beat", text("%.2f s", recorder.duration()));
    const auto out = play_score(recorder.score(), {4096});
    check(std::abs(static_cast<double>(out.size()) / 2.0 / kSampleRate - recorder.duration()) < 1.0e-3 && loudest_db(out, 0.0, 0.3) > -40.0, "  y suena desde el primer instante", text("%.0f dBFS", loudest_db(out, 0.0, 0.3)));
}

// El preludio entero, como sonaría con un trazo de cada instrumento en reposo (role_sound.gd).
void render_piece(const Scene& scene, const std::string& wav_path) {
    Score score;
    score.beats = piece_beats(scene);
    score.scenes.push_back(scene);
    score.events.push_back({0.0, ScoreEvent::SetScene{0}});
    struct Stroke { int role; float cutoff, pan; };
    for (const Stroke& stroke : {Stroke{0, 0.55f, 0.0f}, Stroke{1, 0.45f, -0.25f}, Stroke{3, 0.65f, 0.2f}}) {
        ModulationValues modulation;
        LayerModulation values;
        values.filter_cutoff = stroke.cutoff;
        values.reverb_send = 0.15f;
        values.expression = 0.55f;
        values.pan = stroke.pan;
        modulation = ModulationValues(values);
        score.layers.push_back(role_layer(stroke.role));
        score.events.push_back({0.0, ScoreEvent::AddLayer{static_cast<std::size_t>(stroke.role), score.layers.size() - 1, modulation}});
    }
    const auto out = play_score(score, {4096});
    const double seconds = (score.beats - opening_beat(scene)) * 60.0 / scene.bpm;
    check(score.beats == 104.0 && all_finite(out) && peak(out) > 0.1f && peak(out) < 0.98f, "Pieza: el preludio entero, sin NaN ni clipping", text("%.0f s mas la cola, pico %.3f", seconds, peak(out)));
    check_no_clicks(out, "  sin clicks");
    check(std::abs(static_cast<double>(out.size()) / 2.0 / kSampleRate - seconds - 4.0) < 1.0e-3 && loudest_db(out, 0.0, 0.3) > -40.0 && out.back() == 0.0f,
          "  empieza en su primera nota, sin esperar, y acaba en cero", text("%.0f dBFS", loudest_db(out, 0.0, 0.3)));
    check(play_score(score, {1, 37, 211, 480, 7, 128}) == out, "  identico bit a bit con bloques irregulares");
    check(write_wav(wav_path, out), "WAV: el preludio", wav_path);
}

void test_piece(const std::string& folder) {
    test_relate_note();
    std::string error;
    const auto spec = parse_scene(read_piece("chopin_op28_4.chroma-piece"), error);
    const auto scene = spec ? arrange_scene(*spec, error) : std::nullopt;
    check(scene.has_value(), "Pieza: el preludio se lee y se puede tocar", error);
    if (!scene) return;
    test_piece_file(*spec, *scene);
    test_piece_audio(*spec, *scene);
    test_piece_cues(*scene);
    test_piece_opening(*scene);
    render_piece(*scene, folder + "test_slice17_chopin.wav");
}

// --- Trazos de arco (Slice 19a) ---------------------------------------------------------------

float height_of(int midi) { // La altura que pide justo esa nota al cello
    const PitchRange range = gesture_range(Instrument::Cello);
    return static_cast<float>(midi - range.low) / static_cast<float>(range.high - range.low);
}

// Una nota sostenida con presión constante, salvo los `rise` beats en los que se apoya el arco.
BowStroke steady_bow(double start, double beats, float height, float pressure, float rise = 0.04f, float pan = 0.0f, Tone tone = Tone::Natural) {
    BowStroke stroke;
    stroke.start_beat = start;
    stroke.tone = tone;
    stroke.add({0.0f, height, 0.0f, pan});
    stroke.add({rise, height, pressure, pan});
    stroke.add({static_cast<float>(beats), height, pressure, pan});
    return stroke;
}

// Un solo acorde sobre La, a 60 BPM: un beat es un segundo.
std::unique_ptr<Engine> make_bow_engine(double beats = 64.0) {
    auto engine = std::make_unique<Engine>();
    engine->set_variation(false);
    engine->prepare(kSampleRate, 60.0);
    const ProgressionStep steps[] = {{HarmonyEngine::kAMinorProgression[0].chord, beats}};
    engine->harmony().set_progression(steps, Mode::AMinor);
    engine->modulation(0).reverb_send = 0.0f;
    engine->modulation(0).filter_cutoff = 1.0f;
    engine->set_layer(0, bow_layer(0));
    engine->set_playing(true);
    return engine;
}

// Para oír cada trazo una sola vez, en su beat: se pone justo antes y se quita al acabar. Se llama en cada paso de la rejilla.
void play_once(Engine& engine, const std::vector<BowStroke>& strokes, std::size_t first_slot = 0) {
    const double now = engine.feedback().scene_beat;
    for (std::size_t i = 0; i < strokes.size(); ++i) {
        const double since = now - strokes[i].start_beat, over = strokes[i].length() + 0.2;
        const double step = kGrid / kSampleRate * 4.0; // Más de lo que avanza el reloj en un paso, hasta 240 BPM
        if (since >= -2.0 * step && since < -step) engine.set_bow(first_slot + i, 0, strokes[i]);
        if (now == 0.0 && since > -2.0 * step) engine.set_bow(first_slot + i, 0, strokes[i]);
        if (since >= over && since < over + 2.0 * step) engine.clear_bow(first_slot + i);
    }
}

std::vector<float> play_bow(const BowStroke& stroke, double seconds) {
    auto engine = make_bow_engine();
    engine->set_bow(0, 0, stroke);
    return channel(render(*engine, static_cast<std::uint32_t>(seconds * kSampleRate), {512}), 0);
}

double band_db(const std::vector<float>& x, double hz, double q, double from_s, double to_s) { return db(rms(band(x, hz, q, kSampleRate), from_s, to_s)); }

void test_bow_notes() {
    int outside = 0, wrong_colour = 0, backwards = 0, flat_ninths = 0, enriched = 0, chords = 0;
    for (const Instrument instrument : {Instrument::Cello, Instrument::Viola, Instrument::Clarinet})
    for (const Scene& scene : test_scenes()) {
        const PitchRange range = gesture_range(instrument);
        for (double beat = 0.0; beat < scene.harmony.length_beats(); beat += 1.0) {
            const Chord& chord = scene.harmony.chord_at(beat);
            ++chords;
            for (const Tone tone : kTones) {
                int last = 0;
                std::set<int> heard;
                for (int i = 0; i <= 200; ++i) {
                    const int midi = bow_note(chord, tone, instrument, static_cast<float>(i) / 200.0f, -1);
                    outside += midi < range.low || midi > range.high;
                    backwards += midi < last;
                    last = midi;
                    heard.insert(interval_of(chord, midi));
                    if (tone != Tone::Light) wrong_colour += !chord_has(chord, midi);
                    if ((tone == Tone::Dark || (tone == Tone::Natural && home_tone(instrument) == Tone::Dark)) && has(chord, 7)) wrong_colour += !is_dark(chord, midi);
                    if (tone == Tone::Light) {
                        wrong_colour += !scale_has(chord, midi);
                        flat_ninths += interval_of(chord, midi) == 1 && !chord_has(chord, midi);
                    }
                }
                if (tone == Tone::Light) enriched += heard.size() > 3;
            }
        }
    }
    check(outside + wrong_colour + backwards + flat_ninths == 0, "Notas del arco: la altura sube siempre y el color decide cuales, en todos los acordes",
          text("%d acordes; fuera %d, de otro color %d, al reves %d, novenas menores %d", chords, outside, wrong_colour, backwards, flat_ninths));
    check(enriched > chords * 9 / 10, "  las luces tienen siempre mas notas que la triada", text("en %d de %d", enriched, chords));

    // Una mano que tiembla justo en la frontera entre dos notas.
    const HarmonyEngine harmony;
    const Chord& a_minor = harmony.chord_at(0.0);
    const float edge = 0.5f * (height_of(57) + height_of(60)), step = height_of(37) - height_of(36);
    int held = 57, free = 57, changes = 0, loose = 0;
    for (int i = 0; i < 400; ++i) {
        const float height = edge + 0.45f * step * std::sin(0.7f * static_cast<float>(i));
        const int next = bow_note(a_minor, Tone::Middle, Instrument::Cello, height, held), bare = bow_note(a_minor, Tone::Middle, Instrument::Cello, height, -1);
        changes += next != held;
        loose += bare != free;
        held = next;
        free = bare;
    }
    check(changes == 0 && loose > 50, "Notas del arco: el temblor de la mano no cambia de nota", text("%d cambios; sin margen, %d", changes, loose));
    check(bow_note(a_minor, Tone::Middle, Instrument::Cello, edge + 0.8f * step, 57) == 60, "  y al ir a por la otra, llega");
    check(bow_note(harmony.chord_at(4.0), Tone::Middle, Instrument::Cello, height_of(57) + 0.5f * step, 57) == 57 &&
              bow_note(harmony.chord_at(12.0), Tone::Middle, Instrument::Cello, height_of(57), 57) == 56,
          "Notas del arco: con otro acorde se queda si puede y, si no, va a la mas cercana", "La sobre Fa se queda; sobre Mi mayor, Sol#");

    // Un trazo larguísimo, a 200 puntos por segundo, cabe con su forma.
    const auto shape = [](double beat) {
        return BowPoint{static_cast<float>(beat), 0.5f + 0.3f * static_cast<float>(std::sin(0.9 * beat)), 0.5f + 0.4f * static_cast<float>(std::sin(1.7 * beat + 1.0)), static_cast<float>(std::sin(0.3 * beat))};
    };
    BowStroke lengthy;
    for (int i = 0; i <= 4000; ++i) lengthy.add(shape(i / 200.0));
    double off_pressure = 0.0, off_pitch = 0.0;
    for (double beat = 0.0; beat <= 20.0; beat += 0.01) {
        const BowPoint a = lengthy.at(beat), b = shape(beat);
        off_pressure = std::max(off_pressure, std::abs(static_cast<double>(a.pressure - b.pressure)));
        off_pitch = std::max(off_pitch, 28.0 * std::abs(static_cast<double>(a.height - b.height))); // El cello abarca 28 semitonos
    }
    check(lengthy.count == BowStroke::kMaxPoints && std::abs(lengthy.length() - 20.0) < 1.0e-4 && off_pressure < 0.03 && off_pitch < 0.35, "Gesto: 20 s de trazo caben sin perder la forma",
          text("la presion se aparta un %.1f %% y la altura, %.2f semitonos", 100.0 * off_pressure, off_pitch));

    const float nan = std::numeric_limits<float>::quiet_NaN();
    BowStroke broken = steady_bow(0.0, 2.0, 0.5f, 0.5f), empty, erased = broken, late = broken;
    broken.points[1] = {0.04f, nan, 7.0f, -9.0f};
    erased.phase_mask = 0;
    late.start_beat = std::numeric_limits<double>::infinity();
    check(limit_bow(broken) && broken.points[1].height == 0.5f && broken.points[1].pressure == 1.0f && broken.points[1].pan == -1.0f && !limit_bow(empty) && !limit_bow(erased) && !limit_bow(late),
          "Gesto: valores imposibles acotados, y uno vacio no entra");
}

void test_bow_voice() {
    // La misma nota a cada presión, sostenida sin mover la mano.
    constexpr float kPressures[] = {0.02f, 0.10f, 0.25f, 0.45f, 0.70f, 1.0f};
    for (const int midi : {45, 57, 64}) { // La2, La3 y Mi4
        std::vector<double> loud, bright;
        double drift = 0.0, detuned = 0.0;
        bool finite = true;
        for (const float pressure : kPressures) {
            const auto out = play_bow(steady_bow(0.0, 7.0, height_of(midi), pressure), 7.0);
            finite = finite && all_finite(out);
            const std::vector<float> body(out.begin() + 72000, out.begin() + 168000);
            loud.push_back(fast_max(body));
            // El octavo armónico respecto a la fundamental: con un pedal de volumen, siempre lo mismo. Con el arco casi en el
            // aire (las dos primeras presiones) lo tapa el soplo, así que se compara desde la tercera.
            bright.push_back(band_db(out, 8.0 * midi_hz(midi), 8.0, 1.5, 3.5) - band_db(out, midi_hz(midi), 3.0, 1.5, 3.5));
            drift = std::max(drift, std::abs(db(rms(out, 5.0, 6.9) / rms(out, 1.0, 2.9))));
            detuned = std::max(detuned, std::abs(cents(measure_hz(body, kSampleRate, 0.2), midi_hz(midi))));
        }
        const bool grows = std::is_sorted(loud.begin(), loud.end()), opens = std::is_sorted(bright.begin() + 2, bright.end());
        const double range = loud.back() - loud.front(), opened = bright.back() - bright[2];
        check(finite && grows && range > 22.0 && range < 40.0, "Presion: del hilo al fuerte, siempre a mas", text("nota %d: %.0f dB(A) de recorrido", midi, range));
        check(opens && opened > 9.0, "  y no es un pedal de volumen: el octavo armonico crece mucho mas que la fundamental", text("%+.1f dB de mas", opened));
        check(drift < 1.5 && detuned < 9.0, "  una nota quieta no se apaga ni se va de tono", text("%.1f dB y %.1f cents", drift, detuned));
    }
    // El fuerte está al final del recorrido: a media presión queda mucho por subir, y en el último cuarto, todavía algo.
    for (const int midi : {45, 57}) {
        const auto level = [midi](float pressure) {
            const auto out = play_bow(steady_bow(0.0, 3.5, height_of(midi), pressure), 3.5);
            return fast_max(std::vector<float>(out.begin() + 72000, out.begin() + 168000));
        };
        const double full = level(1.0f), quarter = level(0.25f) - full, half = level(0.5f) - full, most = level(0.75f) - full;
        check(half < -9.0 && most < -3.2 && quarter > -23.0, "Presion: el fuerte se guarda para el final", text("nota %d: a un cuarto, %.1f dB(A); a la mitad, %.1f; a tres cuartos, %.1f", midi, quarter, half, most));
    }
    // Ese detector, sobre el cello de siempre, solo ve volumen al mover el volumen.
    {
        const auto level = [](float expression) {
            LayerConfig config = single_note(Instrument::Cello, 57);
            auto engine = make_layer_engine(config);
            engine->modulation(0).expression = 0.8f;
            auto out = channel(render(*engine, 96000, {512}), 0);
            for (float& v : out) v *= expression;
            return band_db(out, 8.0 * midi_hz(57), 8.0, 0.5, 0.9) - band_db(out, midi_hz(57), 3.0, 0.5, 0.9);
        };
        check(std::abs(level(1.0f) - level(0.1f)) < 0.05, "  control: con solo volumen, 0 dB de mas");
    }

    // De una nota a la siguiente, con la misma mano: el nivel no salta por culpa de la caja.
    {
        std::vector<double> levels;
        double apart = 0.0;
        for (int midi = 36; midi <= 64; ++midi) {
            auto engine = make_bow_engine();
            const ProgressionStep own[] = {{Chord{midi % 12}, 64.0}}; // Que todas sean una nota del color
            engine->harmony().set_progression(own, Mode::AMinor);
            engine->set_bow(0, 0, steady_bow(0.0, 2.0, height_of(midi), 0.6f));
            levels.push_back(fast_max(channel(render(*engine, 90000, {512}), 0)));
            if (midi > 36) apart = std::max(apart, std::abs(levels.back() - levels[levels.size() - 2]));
        }
        const auto [low, high] = std::minmax_element(levels.begin(), levels.end());
        check(*high - *low < 6.0 && apart < 3.0, "Nivel: parejo en todo el registro", text("%.1f dB(A) entre extremos y %.1f entre vecinas", *high - *low, apart));
    }

    // El arranque: lo que tarda en hablar y lo que muerde.
    const auto speaks_at = [](const std::vector<float>& x) {
        const double full = rms(x, 1.0, 2.5);
        for (double t = 0.0; t < 1.0; t += 0.002) if (rms(x, t, t + 0.02) > 0.7 * full) return 1000.0 * (t + 0.01);
        return 1000.0;
    };
    // En la banda de la resina, el ataque frente al sostenido.
    const auto bite = [](const std::vector<float>& x) { return band_db(x, 2300.0, 1.5, 0.01, 0.06) - band_db(x, 2300.0, 1.5, 1.0, 2.5); };
    const auto soft = play_bow(steady_bow(0.0, 3.0, height_of(50), 0.15f, 0.15f), 3.0), gentle = play_bow(steady_bow(0.0, 3.0, height_of(50), 0.9f, 0.60f), 3.0),
               hard = play_bow(steady_bow(0.0, 3.0, height_of(50), 0.9f, 0.02f), 3.0);
    check(speaks_at(hard) < 70.0 && speaks_at(soft) > 110.0, "Arranque: apretando habla enseguida; flojo, le cuesta", text("%.0f ms y %.0f ms", speaks_at(hard), speaks_at(soft)));
    check(bite(hard) > 2.0 && bite(gentle) < -6.0, "  de golpe muerde; llegando a la misma presion poco a poco, no", text("%+.1f y %+.1f dB sobre el sostenido", bite(hard), bite(gentle)));

    // Apretar a mitad de nota también acentúa, sin volver a atacar.
    BowStroke swell = steady_bow(0.0, 1.5, height_of(50), 0.35f);
    swell.add({1.53f, height_of(50), 0.95f, 0.0f});
    swell.add({4.0f, height_of(50), 0.95f, 0.0f});
    const auto pushed = play_bow(swell, 4.0);
    const double accent = band_db(pushed, 2300.0, 1.5, 1.52, 1.58) - band_db(pushed, 2300.0, 1.5, 2.5, 3.8);
    check(accent > 1.5, "  y un apreton a mitad de nota la acentua", text("%+.1f dB en la resina", accent));

    // Ligado: de La2 a Mi3 en un solo arco.
    BowStroke slur = steady_bow(0.0, 1.5, height_of(45), 0.6f);
    slur.add({1.505f, height_of(52), 0.6f, 0.0f});
    slur.add({3.0f, height_of(52), 0.6f, 0.0f});
    const auto legato = play_bow(slur, 3.0);
    const auto pitch_db = [&](int midi, double from, double to) { return band_db(legato, midi_hz(midi), 12.0, from, to); };
    double lowest = 0.0;
    for (double t = 1.45; t < 1.75; t += 0.005) lowest = std::min(lowest, db(rms(legato, t, t + 0.03) / rms(legato, 1.0, 1.4)));
    check(lowest > -9.0 && lowest < -1.0, "Ligado: la cuerda cede al cambiar de nota, pero no se corta", text("%.1f dB en el peor instante", lowest));
    check(pitch_db(45, 1.3, 1.45) > pitch_db(52, 1.3, 1.45) + 8.0 && pitch_db(52, 1.65, 1.8) > pitch_db(45, 1.65, 1.8) + 8.0 && pitch_db(48, 1.5, 1.62) < pitch_db(52, 1.65, 1.8) - 8.0,
          "  y llega sin pasearse por las de en medio", text("Do3, de paso, %.0f dB por debajo", pitch_db(52, 1.65, 1.8) - pitch_db(48, 1.5, 1.62)));

    // Levantar el arco sin soltar, y volver a apoyarlo.
    BowStroke lifted = steady_bow(0.0, 1.0, height_of(50), 0.6f);
    for (const auto& [beat, pressure] : {std::pair{1.03f, 0.0f}, {2.0f, 0.0f}, {2.03f, 0.6f}, {3.0f, 0.6f}}) lifted.add({beat, height_of(50), pressure, 0.0f});
    const auto gap = play_bow(lifted, 4.0);
    check(db(rms(gap, 1.5, 1.95) / rms(gap, 0.4, 0.9)) < -45.0 && std::abs(db(rms(gap, 2.4, 2.9) / rms(gap, 0.4, 0.9))) < 1.5 && rms(gap, 3.8, 4.0) < 1.0e-5,
          "Presion 0: el arco no toca la cuerda, y al volver suena igual", text("%.0f dB", db(rms(gap, 1.5, 1.95) / rms(gap, 0.4, 0.9))));
    for (const auto& [name, x] : {std::pair{"  sin clicks: ataque fuerte", &hard}, {"  acento", &pushed}, {"  ligado", &legato}, {"  levantar y volver", &gap}}) {
        const ClickReport click = worst_click(*x, kSampleRate);
        check(click.ratio < 4.0, name, text("%.2f en %.2f s (umbral 4: un ataque de arco es ruidoso)", click.ratio, click.seconds));
    }
}

// Cuándo suena la capa, en segundos: tramos con nivel.
std::vector<std::array<double, 2>> heard_spans(const std::vector<float>& x, double threshold = 2.0e-3) {
    std::vector<std::array<double, 2>> spans;
    double from = 0.0;
    for (const auto& [start, end] : silences(x, 0.1, threshold)) {
        if (start - from > 0.02) spans.push_back({from, start});
        from = end;
    }
    const double whole = static_cast<double>(x.size()) / kSampleRate;
    if (whole - from > 0.02) spans.push_back({from, whole});
    return spans;
}

std::string spans_text(const std::vector<std::array<double, 2>>& spans) {
    std::string out;
    for (const auto& [from, to] : spans) out += text("%.2f-%.2f ", from, to);
    return out;
}

void test_bow_passes() {
    // Vuelve en su beat: un bucle de 4 beats (4 s).
    {
        auto engine = make_bow_engine(4.0);
        engine->set_bow(5, 0, steady_bow(1.0, 1.5, 0.5f, 0.6f));
        const auto spans = heard_spans(channel(render(*engine, 12 * 48000, {512}), 0));
        bool right = spans.size() == 3;
        for (std::size_t i = 0; right && i < 3; ++i) right = std::abs(spans[i][0] - (4.0 * static_cast<double>(i) + 1.0)) < 0.06 && std::abs(spans[i][1] - spans[i][0] - 1.6) < 0.3;
        check(right, "Vueltas: el trazo vuelve en su beat, con su duracion", spans_text(spans));
    }
    // El ciclo: el menor en el que cabe, con un poco de margen, y en el punto del compás en el que se tocó.
    {
        constexpr double kCases[][3] = {{5.0, 1.5, 4.0}, {5.0, 4.0, 4.0}, {5.0, 4.24, 4.0}, {5.0, 4.3, 8.0}, {5.0, 8.2, 8.0}, {21.0, 10.0, 16.0}, {21.0, 16.3, 32.0}, {40.0, 33.0, 64.0}};
        bool right = true;
        HarmonyEngine harmony;
        const ProgressionStep steps[] = {{HarmonyEngine::kAMinorProgression[0].chord, 64.0}};
        harmony.set_progression(steps, Mode::AMinor);
        for (const auto& [start, beats, cycle] : kCases) {
            const BowCycle own(steady_bow(start, beats, 0.5f, 0.6f), harmony, false);
            right &= own.cycle == cycle && own.phase == std::fmod(start, cycle) && own.last_at(start) >= 0 && own.start(own.last_at(start + 0.001)) == start;
        }
        const auto plucked = [&](double beats) { return BowCycle(steady_bow(0.0, beats, 0.5f, 0.6f), harmony, true).cycle; };
        check(right && plucked(0.1) == 16.0 && plucked(15.9) == 16.0 && plucked(16.0) == 32.0 && plucked(16.2) == 32.0, "Bucle: 1, 2, 4 u 8 compases, el menor en el que cabe; en las gotas, 4 como poco y sin margen");
    }
    // Vueltas numeradas sin huecos, y la rejilla empieza con cada vuelta de la pieza. Con 26 compases, 4 no caben justos.
    {
        bool right = true;
        std::string worst;
        for (const double whole : {4.0, 6.0, 16.0, 64.0, 104.0}) {
            HarmonyEngine harmony;
            const ProgressionStep steps[] = {{HarmonyEngine::kAMinorProgression[0].chord, whole}};
            harmony.set_progression(steps, Mode::AMinor);
            for (const double beats : {1.0, 6.0, 12.0, 20.0}) {
                for (double start = 0.3; start < 2.5 * whole; start += 1.7) {
                    const BowCycle own(steady_bow(start, beats, 0.5f, 0.6f), harmony, false);
                    bool found = false, fine = std::abs(std::remainder(own.block, whole)) < 1.0e-9 && own.block >= own.cycle && own.start(0) < own.cycle;
                    for (std::int64_t i = 0; i < 80; ++i) {
                        const double at = own.start(i), next = own.start(i + 1);
                        found |= std::abs(at - start) < 1.0e-6;
                        fine &= next > at && next - at < 2.0 * own.cycle && own.last_at(at + 1.0e-6) == i && own.last_at(next - 1.0e-6) == i;
                        const bool wraps = std::floor(next / own.block) > std::floor(at / own.block);
                        fine &= wraps || std::abs(next - at - own.cycle) < 1.0e-9;
                    }
                    if ((!fine || !found) && worst.empty()) worst = text("pieza de %.0f, gesto de %.0f en %.1f", whole, beats, start);
                    right &= fine && found;
                }
            }
        }
        check(right, "Bucle: suena donde se toco, y la rejilla empieza con cada vuelta de la pieza", worst);
    }
    // A A B B: en las dos, siempre en el mismo punto del compás.
    std::string error;
    const Scene suite = *arrange_scene(suite_spec({}), error);
    const double section = suite.harmony.section_length(0), beat = 60.0 / suite.bpm;
    const auto with_section = [&](int which, double beats) {
        auto engine = std::make_unique<Engine>();
        engine->prepare();
        engine->set_scene(suite);
        engine->modulation(0).reverb_send = 0.0f;
        engine->set_layer(0, bow_layer(0));
        BowStroke stroke = steady_bow(6.0, beats, 0.5f, 0.6f);
        stroke.section = which;
        engine->set_bow(0, 0, stroke);
        engine->set_playing(true);
        return heard_spans(channel(render(*engine, static_cast<std::uint32_t>(4.0 * section * beat * kSampleRate), {512}), 0));
    };
    const auto every = [&](const std::vector<std::array<double, 2>>& spans, double first, double cycle) {
        bool right = spans.size() == static_cast<std::size_t>(4.0 * section / cycle);
        for (std::size_t i = 0; right && i < spans.size(); ++i) right = std::abs(spans[i][0] - (first + cycle * static_cast<double>(i)) * beat) < 0.08;
        return right;
    };
    const auto in_a = with_section(0, 1.5), in_b = with_section(1, 1.5), longer = with_section(1, 5.0);
    check(every(in_a, 2.0, 4.0) && every(in_b, 2.0, 4.0) && every(longer, 6.0, 8.0), "Vueltas: en la A y en la B, cada compas o cada dos, lo pintado en cualquiera de ellas", spans_text(longer));

    // Más largo que la pieza: vuelve cada tantas vueltas como haga falta y nunca se pisa a sí mismo.
    {
        auto engine = make_bow_engine(4.0);
        engine->set_bow(0, 0, steady_bow(1.0, 9.0, 0.5f, 0.6f));
        const auto spans = heard_spans(channel(render(*engine, 32 * 48000, {512}), 0));
        check(spans.size() == 2 && std::abs(spans[0][0] - 1.0) < 0.06 && std::abs(spans[0][1] - 10.1) < 0.4 && std::abs(spans[1][0] - 17.0) < 0.06, "Vueltas: uno mas largo que la pieza suena entero, cada varias", spans_text(spans));
    }
    // Si se pasa un poco de su ciclo, la cola se suelta al volver a empezar.
    {
        auto engine = make_bow_engine();
        engine->set_bow(0, 0, steady_bow(1.0, 4.2, 0.5f, 0.6f));
        int most = 0;
        render(*engine, 12 * 48000, {512}, [&](Engine& e, std::uint32_t frame) { if (std::fmod(frame / kSampleRate + 3.0, 4.0) > 1.5) most = std::max(most, e.feedback().active_voices.load()); });
        check(most == 1, "Vueltas: el que se pasa un poco de su ciclo sigue siendo una voz", text("%d", most));
    }

    // Lo tocado en vivo: calla al levantar, el gesto grabado no repite esa vuelta y sí la siguiente.
    {
        const auto pressure_at = [](double t) { return static_cast<float>(0.75 * std::sin(std::numbers::pi * std::clamp((t - 1.0) / 2.0, 0.0, 1.0))); };
        auto engine = make_bow_engine(8.0);
        BowStroke taken;
        const auto out = channel(render(*engine, 8 * 48000, {512}, [&](Engine& e, std::uint32_t frame) {
            const double t = frame / kSampleRate;
            const auto down = static_cast<std::uint32_t>(94 * kGrid), up = static_cast<std::uint32_t>(281 * kGrid);
            e.bow_hand().height = 0.5f;
            e.bow_hand().pressure = pressure_at(t);
            if (frame == down) e.lower_bow(3, 0, Tone::Natural);
            if (frame == down) taken.start_beat = t;
            if (frame >= down && frame <= up) taken.add({static_cast<float>(t - taken.start_beat), 0.5f, pressure_at(t), 0.0f});
            if (frame == up) e.lift_bow();
            if (frame == up + kGrid) e.set_bow(3, 0, taken); // Llega un poco tarde, como desde la interfaz
        }), 0);
        const auto spans = heard_spans(out);
        double apart = 0.0;
        for (double t = 1.3; t < 2.8; t += 0.1) apart = std::max(apart, std::abs(db(rms(out, t, t + 0.1) / rms(out, t + 4.0, t + 4.1))));
        check(spans.size() == 2 && std::abs(spans[1][0] - spans[0][0] - 4.0) < 0.06 && std::abs(spans[1][1] - spans[0][1] - 4.0) < 0.15, "En vivo: calla al levantar el lapiz y vuelve en la vuelta siguiente", spans_text(spans));
        check(apart < 2.0, "  con la misma presion con la que se toco", text("%.1f dB de diferencia como mucho", apart));
    }

    // Tocado algo más largo que su ciclo: al levantar, la vuelta siguiente ya va por ahí y entra en rampa. Si no llega, calla.
    for (const double beats : {4.2, 3.8}) {
        auto engine = make_bow_engine();
        const double down = 94.0 * kGrid / kSampleRate;
        const auto lift = static_cast<std::uint32_t>((down + beats) * kSampleRate / kGrid) * kGrid;
        const auto both = render(*engine, 8 * 48000, {512}, [&](Engine& e, std::uint32_t frame) {
            e.bow_hand().height = 0.5f;
            e.bow_hand().pressure = 0.6f;
            if (frame == 94 * kGrid) e.lower_bow(0, 0, Tone::Natural);
            if (frame == lift) e.lift_bow();
            if (frame == lift + kGrid) e.set_bow(0, 0, steady_bow(down, beats, 0.5f, 0.6f));
        });
        const auto out = channel(both, 0);
        const double after = db(rms(out, down + 4.4, down + 5.0) / rms(out, down + 2.0, down + 3.0)), gap = db(rms(out, down + 3.95, down + 4.0) / rms(out, down + 2.0, down + 3.0));
        check(std::abs(after) < 3.0 && (beats > 4.0 || gap < -6.0), beats > 4.0 ? "En vivo: pasarse un poco del ciclo no se come la vuelta siguiente" : "  y sin pasarse, calla hasta ella", text("%+.1f dB; antes de empezar, %+.1f", after, gap));
        check_no_clicks(both, "  sin clicks");
    }

    // La goma: el tramo borrado calla y lo demás sigue en su sitio.
    {
        auto engine = make_bow_engine();
        BowStroke stroke = steady_bow(0.0, 4.0, 0.5f, 0.6f);
        stroke.phase_mask = 0xFF0000FFu; // Falta la mitad de en medio
        engine->set_bow(0, 0, stroke);
        const auto spans = heard_spans(channel(render(*engine, 4 * 48000, {512}), 0));
        check(spans.size() == 2 && std::abs(spans[0][1] - 1.0) < 0.4 && std::abs(spans[1][0] - 3.0) < 0.08 && std::abs(spans[1][1] - 4.0) < 0.4, "Goma: calla solo el tramo borrado", spans_text(spans));
    }
}

void test_bow_layer() {
    // Un acorde nota a nota: tres trazos, una capa, cada uno en su sitio.
    {
        auto engine = make_bow_engine();
        engine->modulation(0).expression = 0.55f; // La de un trazo en reposo
        engine->set_bow(0, 0, steady_bow(0.0, 6.0, height_of(45), 0.6f, 0.04f, -0.8f));
        engine->set_bow(1, 0, steady_bow(1.0, 5.0, height_of(52), 0.6f, 0.04f, 0.0f));
        engine->set_bow(2, 0, steady_bow(2.0, 4.0, height_of(60), 0.6f, 0.04f, 0.8f, Tone::Middle));
        std::vector<int> voices;
        const auto out = render(*engine, 6 * 48000, {512}, [&](Engine& e, std::uint32_t frame) { if (frame > 0) voices.push_back(e.feedback().active_voices); });
        const auto at = [&](double s) { return voices[static_cast<std::size_t>(s * kSampleRate / kGrid)]; };
        const auto left = channel(out, 0), right = channel(out, 1);
        const auto side = [&](int midi) { return band_db(right, midi_hz(midi), 12.0, 3.0, 5.5) - band_db(left, midi_hz(midi), 12.0, 3.0, 5.5); };
        check(at(0.5) == 1 && at(1.5) == 2 && at(3.0) == 3, "Acorde: tres trazos apilados en una sola capa", text("%d, %d y %d voces", at(0.5), at(1.5), at(3.0)));
        check(side(45) < -3.0 && std::abs(side(52)) < 2.0 && side(60) > 5.0, "  cada uno suena donde se dibujo", text("La2 %+.1f, Mi3 %+.1f, Do4 %+.1f dB hacia la derecha", side(45), side(52), side(60)));
        check(all_finite(out) && peak(out) < 0.5f, "  sin despertar al limitador", text("pico %.1f dBFS", db(peak(out))));
        check_no_clicks(out, "  sin clicks al sumarse cada voz");
    }
    // El séptimo suelta al más antiguo, y quitar trazos o la capa calla lo suyo.
    {
        auto engine = make_bow_engine();
        for (std::size_t i = 0; i < 9; ++i) engine->set_bow(i, 0, steady_bow(0.2 * static_cast<double>(i), 8.0, static_cast<float>(i) / 8.0f, 0.5f));
        render(*engine, 3 * 48000, {512});
        const int full = engine->feedback().active_voices;
        for (std::size_t i = 0; i < 8; ++i) engine->clear_bow(i);
        render(*engine, 48000, {512});
        const int one = engine->feedback().active_voices;
        engine->clear_layer(0);
        const auto rest = render(*engine, 2 * 48000, {512});
        check(full == bows_at_once(Instrument::Cello) && one == 1 && engine->feedback().active_voices == 0 && rms(channel(rest, 0), 1.0, 2.0) < 1.0e-6, "Capa: seis trazos a la vez como mucho, y al quitarla no queda nada",
              text("%d, %d y %d voces", full, one, engine->feedback().active_voices.load()));
        const bool refused = !engine->set_bow(0, 0, steady_bow(0.0, 1.0, 0.5f, 0.5f)) && !engine->lower_bow(0, 0, Tone::Natural) && !engine->set_layer(1, bow_layer(2));
        engine->set_layer(0, role_layer(0));
        check(refused && !engine->set_bow(0, 0, steady_bow(0.0, 1.0, 0.5f, 0.5f)), "  y solo entran en una capa de arco, de un instrumento que sepa frotar");
    }

    // Una sesión de verdad: orquesta completa, arco en vivo y grabado, pausas, tempo, escena y goma.
    const Scene embers = *own_scene(0), tide = *own_scene(3);
    const auto session = [&](const std::vector<std::uint32_t>& blocks, int* most = nullptr) {
        auto engine = make_breathing_engine(embers);
        return render(*engine, 24 * 48000, blocks, [&](Engine& e, std::uint32_t frame) {
            const std::uint32_t tick = frame / kGrid;
            const float t = static_cast<float>(frame) / static_cast<float>(kSampleRate);
            if (frame == 0) {
                for (std::size_t l = 0; l < kRoleCount; ++l) fx_layer(e, l, static_cast<int>(l), kEnsemblePans[l]);
                e.modulation(6).expression = 0.6f;
                e.set_layer(6, bow_layer(0));
                for (std::size_t i = 0; i < 4; ++i) e.set_bow(i, 6, steady_bow(1.0 + static_cast<double>(i), 5.0, 0.2f + 0.2f * static_cast<float>(i), 0.5f, 0.1f, 0.4f * static_cast<float>(i) - 0.6f, kTones[i]));
            }
            if (most && frame > 0) *most = std::max(*most, e.feedback().active_voices.load());
            e.bow_hand().height = 0.5f + 0.4f * std::sin(1.3f * t);
            e.bow_hand().pressure = 0.45f + 0.35f * std::sin(2.9f * t);
            e.bow_hand().pan = std::sin(0.8f * t);
            if (tick == 300) e.lower_bow(10, 6, Tone::Light);
            if (tick == 500) e.set_playing(false); // Bajo el lápiz sigue sonando
            if (tick == 560) e.set_playing(true);
            if (tick == 700) e.lift_bow();
            if (tick == 800) e.set_bpm(90.0);
            if (tick == 900) e.set_scene(tide);
            if (tick == 1100) e.lower_bow(11, 6, Tone::Middle);
            if (tick == 1300) e.set_scene(embers);
            if (tick == 1500) e.lift_bow();
            if (tick == 1600) e.clear_bow(2);
            if (tick == 1800) e.clear_layer(6);
        });
    };
    int most = 0;
    const auto reference = session({512}, &most);
    check(all_finite(reference) && peak(reference) < 0.98f && most <= static_cast<int>(Engine::kMaxVoices), "Conjunto: con toda la orquesta, sin NaN ni clipping y dentro de las 24", text("pico %.1f dBFS, %d voces", db(peak(reference)), most));
    check_unchanged("sesion con el arco del cello", reference, 0xa9405e2697fe1faeu);
    check_no_clicks(reference, "  sin clicks en pausas, tempo, escenas ni altas y bajas");
    check(session({64}) == reference && session({1, 37, 211, 480, 7, 128}) == reference, "  identico bit a bit con bloques de 64, 512 e irregulares");

    // Con las 24 ocupadas, la que está bajo el lápiz no se roba.
    {
        auto engine = make_bow_engine();
        LayerConfig busy;
        busy.max_polyphony = 6;
        busy.pattern = MidiPattern(Mode::AMinor, 1.0);
        for (int i = 0; i < 6; ++i) busy.pattern.add({0.15 * i, 0.95, {NoteRef::ChordTone, i}, 0.5f});
        for (std::size_t l = 1; l < 7; ++l) {
            engine->modulation(l).expression = 0.0f; // Se cuentan, pero solo se oye el arco
            engine->set_layer(l, busy);
        }
        engine->bow_hand().height = 0.5f;
        engine->bow_hand().pressure = 0.6f;
        const auto out = channel(render(*engine, 8 * 48000, {512}, [](Engine& e, std::uint32_t frame) { if (frame == 0) e.lower_bow(0, 0, Tone::Natural); }), 0);
        double quietest = 0.0;
        for (double t = 0.5; t < 7.8; t += 0.1) quietest = std::min(quietest, db(rms(out, t, t + 0.1) / rms(out, 0.5, 7.9)));
        check(engine->feedback().active_voices == static_cast<int>(Engine::kMaxVoices) && quietest > -3.0, "Robo: con las 24 ocupadas, la nota bajo el lapiz no se corta", text("%.1f dB en su peor decima", quietest));
    }

    // Lo que cuesta, con el arco a tope.
    {
        auto engine = make_bow_engine();
        for (std::size_t i = 0; i < 6; ++i) engine->set_bow(i, 0, steady_bow(0.0, 20.0, static_cast<float>(i) / 6.0f, 0.6f));
        std::vector<float> block(1024);
        const auto start = std::chrono::steady_clock::now();
        for (int i = 0; i < 20 * 48000 / 512; ++i) engine->process(block.data(), 512);
        std::printf("[INFO] Una capa con 6 trazos de arco: %.1f ms de CPU por segundo\n", std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count() / 20.0);
    }
}

// --- El lápiz, la cinta y la partitura (Slice 19b) ---------------------------------------------

using Pencil = std::function<BowTake::Sample(double)>; // Dónde está a cada segundo desde que se apoya

// El gesto medido, con un lápiz que avisa `rate` veces por segundo.
BowTake take_of(const Pencil& pencil, double seconds, double rate, double bpm = 60.0) {
    BowTake take;
    take.begin(bpm, 100.0, pencil(0.0)); // El reloj del lápiz no empieza en cero
    for (int i = 1; i / rate < seconds; ++i) take.add(100.0 + i / rate, pencil(i / rate));
    take.add(100.0 + seconds, pencil(seconds));
    take.finish();
    return take;
}

// Lo mismo, frotado a mano: la muestra más reciente del lápiz, como llega de la interfaz.
std::vector<float> rub(const Pencil& pencil, double seconds, double rate, double lasts) {
    auto engine = make_bow_engine();
    std::vector<float> out(2 * static_cast<std::size_t>(lasts * kSampleRate));
    const auto up = static_cast<std::uint32_t>(seconds * kSampleRate);
    for (std::uint32_t frame = 0; 2 * frame < out.size(); frame += 48) {
        if (frame <= up) {
            const BowTake::Sample at = pencil(std::floor(frame / kSampleRate * rate) / rate);
            engine->bow_hand().height = at.height;
            engine->bow_hand().pressure = at.pressure;
            engine->bow_hand().pan = at.pan;
        }
        if (frame == 0) engine->lower_bow(0, 0, Tone::Natural);
        if (frame == up) engine->lift_bow();
        engine->process(out.data() + 2 * static_cast<std::size_t>(frame), 48);
    }
    return channel(out, 0);
}

void test_bow_take() {
    const Pencil wander = [](double t) {
        return BowTake::Sample{0.5f + 0.3f * static_cast<float>(std::sin(1.3 * t)), 0.5f + 0.4f * static_cast<float>(std::sin(2.1 * t + 1.0)), static_cast<float>(std::cos(0.7 * t)), static_cast<float>(40.0 * t)};
    };
    const BowTake at60 = take_of(wander, 2.51, 60.0, 90.0), at144 = take_of(wander, 2.51, 144.0, 90.0), at240 = take_of(wander, 2.51, 240.0, 90.0);
    const auto apart = [](const BowTake& a, const BowTake& b) { // Infinito si no son los mismos instantes
        float most = a.stroke().count == b.stroke().count ? 0.0f : 1.0e9f;
        for (std::size_t i = 0; i < std::min(a.stroke().count, b.stroke().count); ++i) {
            const BowPoint &p = a.stroke().points[i], &q = b.stroke().points[i];
            if (p.beat != q.beat) return 1.0e9f;
            most = std::max({most, std::abs(p.height - q.height), std::abs(p.pressure - q.pressure), std::abs(p.pan - q.pan), 0.025f * std::abs(a.place(i) - b.place(i))});
        }
        return most;
    };
    check(at60.stroke().count == 77 && std::abs(at60.stroke().points[1].beat - 0.05f) < 1.0e-6f && std::abs(at60.stroke().length() - 2.51 * 1.5) < 1.0e-5,
          "Toma: un punto cada 1/30 s, mas el de apoyar y el de levantar", text("%u puntos en 2.51 s", at60.stroke().count));
    check(apart(at60, at240) < 1.0e-3f && apart(at144, at240) < 1.0e-3f, "  los mismos a 60, 144 y 240 Hz", text("%.1e y %.1e", apart(at60, at240), apart(at144, at240)));

    BowTake still; // Quieto: el lápiz solo avisa al apoyar y al levantar
    still.begin(60.0, 5.0, {0.4f, 0.6f, 0.2f, 7.0f});
    still.add(6.0, {0.4f, 0.6f, 0.2f, 7.0f});
    still.add(5.5, {0.9f, 0.9f, 0.9f, 9.0f}); // Un reloj que retrocede no cuenta
    still.finish();
    still.finish();
    still.add(7.0, {});
    check(still.stroke().count == 31 && still.stroke().length() == 1.0 && still.stroke().at(0.5).pressure == 0.6f, "  tambien con el lapiz quieto");

    const BowTake lengthy = take_of(wander, 20.0, 200.0);
    double strayed = 0.0;
    for (std::size_t i = 0; i < lengthy.stroke().count; ++i) strayed = std::max(strayed, std::abs(lengthy.place(i) - 40.0 * lengthy.stroke().points[i].beat));
    check(lengthy.stroke().count == BowStroke::kMaxPoints && lengthy.stroke().length() == 20.0 && strayed < 1.0e-3 && take_of(wander, 4.2, 200.0).stroke().count == 127,
          "  4.2 s caben sin perder ninguno; en 20 s, cada punto conserva su sitio en la pincelada", text("%.1e", strayed));

    // Apretar en `rise` segundos, a partir de `from`. El mordiente no puede perderse entre dos puntos.
    const auto press = [](double rise, double from, float before) {
        return [=](double t) { return BowTake::Sample{height_of(50), before + (0.85f - before) * static_cast<float>(std::sin(0.5 * std::numbers::pi * std::clamp((t - from) / rise, 0.0, 1.0))), 0.0f, 0.0f}; };
    };
    const auto compare = [&](double rise, double from, float before, double& softer, double& later) {
        const auto live = rub(press(rise, from, before), 1.0, 200.0, 1.2);
        const auto taped = play_bow(take_of(press(rise, from, before), 1.0, 200.0).stroke(), 1.2);
        const auto bite = [&](const std::vector<float>& x) { double most = 0.0; const auto high = band(x, 2200.0, 1.0, kSampleRate); for (double t = from; t < from + 0.15; t += 0.005) most = std::max(most, rms(high, t, t + 0.02)); return db(most); };
        const auto half = [&](const std::vector<float>& x) { const double full = rms(x, 0.6, 0.9); double t = from; while (rms(x, t, t + 0.01) < 0.6 * full) t += 0.001; return 1000.0 * t; };
        softer = std::max(softer, bite(live) - bite(taped));
        later = std::max(later, std::abs(half(taped) - half(live)));
    };
    double softer = 0.0, later = 0.0, accent = 0.0, accent_later = 0.0;
    for (const double rise : {0.010, 0.020, 0.040, 0.080}) compare(rise, 0.0, 0.0f, softer, later);
    for (const double phase : {0.0, 0.008, 0.017, 0.025}) compare(0.020, 0.2 + phase, 0.2f, accent, accent_later);
    check(softer < 1.0 && later < 15.0, "Ataque: grabado a 30 puntos por segundo muerde como en vivo", text("%.1f dB menos y %.0f ms, como mucho", softer, later));
    check(accent < 2.5 && accent_later < 20.0, "  y un acento a mitad de nota se ablanda poco, caiga donde caiga", text("%.1f dB menos y %.0f ms, como mucho", accent, accent_later));
}

void test_bow_editing() {
    // La goma, en marcha: calla lo borrado sin volver a empezar la nota, y lo devuelve.
    {
        auto engine = make_bow_engine();
        const auto untouched = [&] { auto e = make_bow_engine(); e->set_bow(0, 0, steady_bow(0.0, 4.0, 0.5f, 0.6f)); return channel(render(*e, 4 * 48000, {512}), 0); }();
        const bool early = engine->set_bow_mask(0, 1u);
        engine->set_bow(0, 0, steady_bow(0.0, 4.0, 0.5f, 0.6f));
        bool sent = true;
        const auto both = render(*engine, 4 * 48000, {512}, [&](Engine& e, std::uint32_t frame) {
            if (frame == 47 * kGrid) sent &= e.set_bow_mask(0, 0x000FFFFFu); // En 0,5 s: falta del 2,5 en adelante
            if (frame == 140 * kGrid) sent &= e.set_bow_mask(0, 0xF00FFFFFu);  // En 1,5 s: vuelve en el 3,5
        });
        const auto out = channel(both, 0);
        const auto spans = heard_spans(out);
        double same = 0.0;
        for (std::size_t i = 0; i < static_cast<std::size_t>(2.4 * kSampleRate); ++i) same = std::max(same, static_cast<double>(std::abs(out[i] - untouched[i])));
        check(!early && sent && same == 0.0 && spans.size() == 2 && std::abs(spans[0][1] - 2.5) < 0.4 && std::abs(spans[1][0] - 3.5) < 0.08, "Goma: cambiar la mascara no toca la nota que suena; solo calla lo borrado", spans_text(spans));
        check_no_clicks(both, "  sin clicks");
        const bool cleared = engine->set_bow_mask(0, 0u);
        check(cleared && !engine->set_bow_mask(0, 1u) && !engine->set_bow_mask(kMaxBowStrokes, 1u), "  y borrado entero deja libre su sitio");
    }
    // Pintado en pausa: tres notas en el mismo beat, a las que Play da la entrada con su ataque.
    for (const double pause : {1.0, 1.23456}) { // A 60 BPM, en segundos y en beats
        auto engine = make_bow_engine(8.0);
        std::vector<float> block(2 * 480);
        const auto run = [&](double seconds) {
            std::vector<float> all(2 * static_cast<std::size_t>(std::lround(seconds * kSampleRate)));
            engine->process(all.data(), static_cast<std::uint32_t>(all.size() / 2));
            return channel(all, 0);
        };
        run(pause);
        engine->set_playing(false);
        run(0.1);
        const double at = engine->feedback().scene_beat;
        for (std::size_t i = 0; i < 3; ++i) {
            engine->bow_hand().height = height_of(45) + 0.25f * static_cast<float>(i);
            engine->bow_hand().pressure = 0.7f;
            engine->lower_bow(i, 0, Tone::Natural);
            run(0.5);
            engine->lift_bow();
            engine->set_bow(i, 0, steady_bow(at, 1.0, height_of(45) + 0.25f * static_cast<float>(i), 0.7f, 0.03f));
        }
        const double held = rms(run(2.0), 1.5, 2.0);
        engine->set_playing(true);
        const auto out = run(3.0);
        auto fresh = make_bow_engine(8.0);
        for (std::size_t i = 0; i < 3; ++i) fresh->set_bow(i, 0, steady_bow(0.0, 1.0, height_of(45) + 0.25f * static_cast<float>(i), 0.7f, 0.03f));
        const auto model = channel(render(*fresh, 48000, {512}), 0);
        const auto spans = heard_spans(out);
        const double attack = db(rms(out, 0.02, 0.10) / rms(model, 0.02, 0.10));
        check(engine->feedback().scene_beat > at + 2.9 && held < 1.0e-4 && spans.size() == 1 && spans[0][0] < 0.06 && std::abs(spans[0][1] - 1.1) < 0.4 && std::abs(attack) < 1.5,
              "Pausa: lo pintado en el mismo beat suena entero al dar a Play", spans_text(spans) + text("ataque a %+.1f dB", attack));
    }
}

void test_bow_score(const std::string& folder) {
    // La foto: los trazos, cada uno en su beat, junto a toda la orquesta.
    Score photo = canvas_score(*own_scene(0), 32.0);
    LayerModulation rest;
    rest.expression = 0.6f;
    photo.layers.push_back(bow_layer(0));
    photo.events.push_back({0.0, ScoreEvent::AddLayer{7, photo.layers.size() - 1, ModulationValues(rest)}});
    for (std::size_t i = 0; i < 4; ++i) {
        photo.bows.push_back(steady_bow(2.0 * static_cast<double>(i), 5.0, 0.2f + 0.2f * static_cast<float>(i), 0.5f, 0.1f, 0.3f * static_cast<float>(i) - 0.4f, kTones[i]));
        photo.events.push_back({0.0, ScoreEvent::SetBow{i, 7, i}});
    }
    const auto picture = play_score(photo, {512});
    check(all_finite(picture) && peak(picture) < 0.98f && picture == play_score(photo, {1, 37, 211, 480, 7, 128}), "Foto: con arcos, identica bit a bit con bloques irregulares", text("pico %.1f dBFS", db(peak(picture))));

    // La cinta: se frota a mano y vuelve en su beat. Los pasos de quien repite no se notan.
    const Pencil swell = [](double t) { return BowTake::Sample{height_of(45) + 0.12f * static_cast<float>(t), 0.75f * static_cast<float>(std::sin(std::numbers::pi * std::min(1.0, t / 1.4))), 0.0f, 0.0f}; };
    const Scene scene = *own_scene(1); // 96 BPM, 16 beats
    BowStroke gesture = take_of(swell, 1.4, 200.0, scene.bpm).stroke();
    const double length = gesture.length(), turn = scene.harmony.length_beats();
    ScoreRecorder recorder(3);
    recorder.set_scene(scene);
    const bool refused = !recorder.lower_bow(0, 0) && !recorder.set_bow(0, 0, gesture) && recorder.add_layer(1, role_layer(0), 0.0f) && !recorder.set_bow(0, 1, gesture) && recorder.remove_layer(1) &&
                         !recorder.set_bow_mask(0, 1u) && !recorder.clear_bow(0) && !recorder.add_layer(0, bow_layer(2), 0.0f);
    check(refused, "Partitura: solo admite arcos en su capa, y de un instrumento que sepa frotar");
    recorder.add_layer(0, bow_layer(0), 0.0f);
    recorder.modulation(0)->reverb_send = 0.0f;
    const double beats = 4.0 * turn, step = 1.0 / 30.0;
    double down = -1.0;
    bool lifted = false, masked = false, abandoned = false, ordered = true;
    while (recorder.beat() < beats) {
        if (down < 0.0 && recorder.beat() >= 1.0) {
            down = recorder.beat();
            ordered &= recorder.lower_bow(5, 0);
        }
        if (!lifted && down >= 0.0 && recorder.beat() >= down + length) {
            gesture.start_beat = 6.0; // En directo se pintó en otro compás: la cinta ha quitado un rato
            ordered &= recorder.set_bow(5, 0, gesture);
            lifted = true;
        }
        if (!abandoned && recorder.beat() >= turn - 3.0) { // Un roce que se descarta: no queda nada
            ordered &= recorder.lower_bow(6, 0);
            abandoned = true;
        }
        if (!masked && recorder.beat() >= 2.5 * turn) {
            ordered &= recorder.set_bow_mask(5, 0x0000FFFFu);
            masked = true;
        }
        recorder.advance(step);
    }
    recorder.finish(beats);
    const auto tape = play_score(recorder.score(), {512});
    check(ordered && tape == play_score(recorder.score(), {64}) && tape == play_score(recorder.score(), {1, 37, 211, 480, 7, 128}), "Partitura: identica bit a bit con bloques de 64, 512 e irregulares");
    const double beat = 60.0 / scene.bpm;
    const auto spans = heard_spans(channel(tape, 0));
    std::vector<double> expected{down};
    for (double at = 6.0; at < beats; at += 4.0) expected.push_back(at); // Cada compás
    bool placed = spans.size() == expected.size();
    for (std::size_t i = 0; placed && i < spans.size(); ++i) placed = std::abs(spans[i][0] - expected[i] * beat) < 0.1;
    check(placed && spans.back()[1] - spans.back()[0] < 0.75 * (spans[1][1] - spans[1][0]), "Partitura: suena al pintarse, vuelve en su beat y la goma lo recorta", spans_text(spans));

    // A mano o en su sitio, la misma presión: el pulso es el del gesto y no el de 30 pasos por segundo.
    Score twice; // En el mismo beat las dos veces: los mismos acordes
    twice.beats = 6.0 * turn;
    twice.scenes.push_back(scene);
    twice.layers = {bow_layer(0)};
    twice.bows = {gesture};
    twice.bows[0].start_beat = 1.0;
    LayerModulation dry;
    dry.reverb_send = 0.0f;
    twice.events = {{0.0, ScoreEvent::SetScene{0}}, {0.0, ScoreEvent::AddLayer{0, 0, ModulationValues(dry)}}, {1.0, ScoreEvent::DrawBow{0, 0, 0}}};
    const auto left = channel(play_score(twice, {512}), 0);
    // Dos vueltas seguidas tampoco son iguales: cada nota nace con otra fase entre sus cuerdas.
    const auto differ = [&](int a, int b) {
        double most = 0.0;
        for (double t = 0.1; t < 1.3; t += 0.1) most = std::max(most, std::abs(db(rms(left, (a * turn + 1.0) * beat + t, (a * turn + 1.0) * beat + t + 0.1) / rms(left, (b * turn + 1.0) * beat + t, (b * turn + 1.0) * beat + t + 0.1))));
        return most;
    };
    double apart = 0.0, usual = 0.0;
    for (int a = 1; a < 6; ++a) {
        apart = std::max(apart, differ(0, a));
        for (int b = a + 1; b < 6; ++b) usual = std::max(usual, differ(a, b));
    }
    check(apart < usual + 1.0, "  con el mismo dibujo de presion las dos veces", text("%.1f dB de diferencia como mucho; entre dos vueltas, %.1f", apart, usual));

    // El mapa: qué sección suena y cuánto lleva.
    std::string error;
    ScoreRecorder map;
    const Scene suite = *arrange_scene(suite_spec({}), error);
    map.set_scene(suite);
    for (int i = 0; i < 1800; ++i) map.advance(step);
    const double section = suite.harmony.section_length(0);
    const auto place = [&](double at) { return map.scene_beat_at(map.seconds_at(at)); };
    check(std::abs(place(3.25) - 3.25) < 1.0e-6 && std::abs(place(section + 2.0) - section - 2.0) < 1.0e-6 && map.section_at(map.seconds_at(2.0 * section + 1.5)) == 1 && ScoreRecorder().scene_beat_at(1.0) == 0.0,
          "Partitura: sabe cuanto lleva la escena que suena, y en que seccion");

    // Todo lo que puede cruzarse con un arco a medias: otro, su goma, su capa y el final.
    Score crossed;
    crossed.beats = 16.0;
    crossed.scenes.push_back(scene);
    crossed.layers = {bow_layer(0)};
    crossed.bows = {steady_bow(0.0, 6.0, 0.4f, 0.6f), steady_bow(0.0, 3.0, 0.7f, 0.6f)};
    crossed.events = {{0.0, ScoreEvent::SetScene{0}}, {0.0, ScoreEvent::AddLayer{0, 0, ModulationValues(rest)}}, {1.0, ScoreEvent::DrawBow{0, 0, 0}}, {2.0, ScoreEvent::DrawBow{1, 0, 1}},
                      {3.0, ScoreEvent::SetBowMask{1, 0xFFu}}, {4.0, ScoreEvent::DrawBow{2, 0, 0}}, {5.0, ScoreEvent::ClearBow{2}}, {6.0, ScoreEvent::DrawBow{3, 0, 0}}, {7.0, ScoreEvent::RemoveLayer{0}},
                      {9.0, ScoreEvent::AddLayer{0, 0, ModulationValues(rest)}}, {14.0, ScoreEvent::DrawBow{0, 0, 0}}};
    const auto mixed = play_score(crossed, {512});
    check(all_finite(mixed) && mixed == play_score(crossed, {1, 37, 211, 480}) && loudest_db(mixed, 7.5 * beat, 9.0 * beat) < loudest_db(mixed, 6.2 * beat, 7.0 * beat) - 20.0 && mixed.back() == 0.0f &&
              loudest_db(mixed, 16.0 * beat + 2.0, 16.0 * beat + 4.0) < -60.0,
          "Partitura: otro arco, la goma, la capa o el final cortan bien el que estaba a medias");
    check_no_clicks(mixed, "  sin clicks");
    check(write_wav(folder + "test_slice19b_cinta.wav", tape), "WAV: un arco frotado a mano que vuelve en su beat", folder + "test_slice19b_cinta.wav");
}

// Para escuchar: 1) un matiz largo, 2) una frase ligada, 3) ataques flojos y fuertes, 4) un acorde que se apila vuelta a vuelta.
void render_bows(const std::string& wav_path) {
    std::vector<float> out;
    std::string marks;
    const auto chapter = [&](const char* name, double bpm, std::span<const ProgressionStep> steps, double seconds, const std::vector<BowStroke>& strokes) {
        marks += text("%s %.0f s; ", name, static_cast<double>(out.size()) / 2.0 / kSampleRate);
        auto engine = std::make_unique<Engine>();
        engine->set_variation(false);
        engine->prepare(kSampleRate, bpm);
        engine->harmony().set_progression(steps, Mode::AMinor);
        engine->modulation(0).reverb_send = 0.32f;
        engine->modulation(0).filter_cutoff = 0.85f;
        engine->modulation(0).expression = 0.7f;
        engine->set_layer(0, bow_layer(0));
        engine->set_playing(true);
        // Los que llevan retraso entran cuando ya ha pasado su beat: suenan a partir de la vuelta siguiente, como al ir pintando.
        const auto lap = static_cast<std::uint32_t>(engine->harmony().length_beats() * 60.0 / bpm * kSampleRate);
        const auto part = render(*engine, static_cast<std::uint32_t>(seconds * kSampleRate), {512}, [&](Engine& e, std::uint32_t frame) {
            for (std::size_t i = 0; i < strokes.size(); ++i) {
                const std::uint32_t at = static_cast<std::uint32_t>(i) * lap;
                if (steps.size() > 1 && frame == (at + kGrid - 1) / kGrid * kGrid) e.set_bow(i, 0, strokes[i]);
            }
            if (steps.size() == 1) play_once(e, strokes);
            if (steps.size() > 1 && frame == (4 * lap - 4800) / kGrid * kGrid) e.set_playing(false); // Cuatro vueltas y se acaba
        });
        out.insert(out.end(), part.begin(), part.end());
    };
    // La mano nunca está quieta del todo.
    const auto hand = [](double beat, float amount) { return amount * static_cast<float>(std::sin(7.1 * beat) + 0.6 * std::sin(17.3 * beat + 1.0)); };
    const ProgressionStep still[] = {{HarmonyEngine::kAMinorProgression[0].chord, 64.0}};

    BowStroke swell;
    for (double t = 0.0; t <= 11.0; t += 0.02) {
        const double shape = std::sin(std::numbers::pi * t / 11.0);
        swell.add({static_cast<float>(t), height_of(45) + hand(t, 0.004f), 0.02f + 0.93f * static_cast<float>(shape * shape) + hand(t, 0.006f), 0.0f});
    }
    chapter("matiz largo", 60.0, still, 13.0, {swell});

    // La2 Do3 Mi3 Re... en luces: la triada con su septima y su novena.
    BowStroke phrase;
    phrase.tone = Tone::Light;
    constexpr std::array<std::array<double, 2>, 10> kNotes{{{45, 1.2}, {48, 0.6}, {52, 1.6}, {55, 0.5}, {57, 1.9}, {55, 0.5}, {52, 0.5}, {47, 1.2}, {48, 0.6}, {45, 2.6}}};
    double at = 0.0;
    float from = height_of(45);
    double whole = 0.0;
    for (const auto& note : kNotes) whole += note[1];
    for (const auto& [midi, beats] : kNotes) {
        for (double t = 0.0; t < beats; t += 0.02) {
            const float slide = static_cast<float>(std::min(1.0, t / 0.07)), to = height_of(static_cast<int>(midi));
            const double u = (at + t) / whole;
            const double shape = std::min({1.0, (at + t) / 0.35, (whole - at - t) / 1.6}) * (0.38 + 0.45 * std::sin(std::numbers::pi * std::pow(u, 0.85)) + 0.07 * std::sin(std::numbers::pi * t / beats));
            phrase.add({static_cast<float>(at + t), from + slide * (to - from) + hand(at + t, 0.004f), std::max(0.0f, static_cast<float>(shape)), 0.3f * static_cast<float>(2.0 * u - 1.0)});
        }
        from = height_of(static_cast<int>(midi));
        at += beats;
    }
    chapter("frase ligada", 60.0, still, whole + 1.8, {phrase});

    // La misma nota: tres veces rozando y tres apretando de golpe; al final, una que nace floja y se acentua.
    std::vector<BowStroke> attacks;
    for (int i = 0; i < 3; ++i) attacks.push_back(steady_bow(1.6 * i, 1.2, height_of(45), 0.16f + 0.05f * static_cast<float>(i), 0.22f));
    for (int i = 0; i < 3; ++i) attacks.push_back(steady_bow(5.2 + 1.2 * i, 0.8, height_of(45), 0.75f + 0.12f * static_cast<float>(i), 0.02f));
    BowStroke accented = steady_bow(9.2, 1.2, height_of(45), 0.22f, 0.15f);
    accented.add({1.23f, height_of(45), 0.95f, 0.0f});
    accented.add({1.6f, height_of(45), 0.7f, 0.0f});
    accented.add({2.8f, height_of(45), 0.05f, 0.0f});
    attacks.push_back(accented);
    chapter("ataques", 60.0, still, 13.5, attacks);

    // Un trazo mas en cada vuelta de 8 beats, sobre La menor y Fa: el mismo gesto se acomoda a los dos acordes.
    const ProgressionStep two[] = {{HarmonyEngine::kAMinorProgression[0].chord, 4.0}, {HarmonyEngine::kAMinorProgression[1].chord, 4.0}};
    const auto breathing = [&](double start, double beats, int midi, Tone tone, float strength, float pan) {
        BowStroke stroke;
        stroke.start_beat = start;
        stroke.tone = tone;
        for (double t = 0.0; t <= beats; t += 0.03) {
            const double shape = std::min({1.0, t / 0.5, (beats - t) / 1.0});
            stroke.add({static_cast<float>(t), height_of(midi) + hand(t, 0.004f), strength * static_cast<float>(shape * (0.75 + 0.25 * std::sin(std::numbers::pi * t / beats))), pan});
        }
        return stroke;
    };
    chapter("acorde", 72.0, two, 4.0 * 8.0 * 60.0 / 72.0 + 2.5,
            {breathing(0.0, 7.4, 45, Tone::Dark, 0.62f, -0.45f), breathing(0.25, 7.2, 52, Tone::Middle, 0.58f, 0.10f), breathing(0.5, 6.9, 60, Tone::Light, 0.55f, 0.55f)});

    check(all_finite(out) && peak(out) < 0.7f, "Render: sin NaN ni saturacion", text("pico %.1f dBFS; ", db(peak(out))) + marks);
    check_unchanged("test_slice19a_arco", out, 0xdaef75dc86dad50du); // El arco del cello, aprobado de oido
    check(write_wav(wav_path, out), "WAV: trazos de arco", wav_path);
}

// --- La viola frotada (Slice 21a) -----------------------------------------------------------------

float height_on(Instrument instrument, double midi) { // La altura que pide esa nota
    const PitchRange range = gesture_range(instrument);
    return static_cast<float>((midi - range.low) / (range.high - range.low));
}

float viola_height(double midi) { return height_on(Instrument::Viola, midi); }

// Una capa de arco sola, sobre un acorde con esa fundamental: así `midi` es siempre una nota del color. A 60 BPM.
std::vector<float> play_bow_on(int role, int midi, float pressure, double seconds, float rise = 0.04f) {
    auto engine = make_bow_engine();
    const ProgressionStep own[] = {{Chord{midi % 12}, 64.0}};
    engine->harmony().set_progression(own, Mode::AMinor);
    engine->modulation(1).reverb_send = 0.0f;
    engine->modulation(1).filter_cutoff = 0.85f; // Como en el lienzo (role_sound.gd)
    engine->modulation(1).expression = 0.7f;
    engine->set_layer(1, bow_layer(role));
    engine->set_bow(0, 1, steady_bow(0.0, seconds, height_on(role_layer(role).instrument, midi), pressure, rise));
    return channel(render(*engine, static_cast<std::uint32_t>(seconds * kSampleRate), {512}), 0);
}

void test_viola_voice() {
    // El mismo examen que pasó el cello, en tres sitios de su registro.
    for (const int midi : {52, 64, 77}) {
        std::vector<double> loud;
        double drift = 0.0, detuned = 0.0;
        bool finite = true;
        for (const float pressure : {0.02f, 0.10f, 0.25f, 0.45f, 0.70f, 1.0f}) {
            const auto out = play_bow_on(1, midi, pressure, 5.0);
            finite = finite && all_finite(out);
            const std::vector<float> body(out.begin() + 72000, out.begin() + 168000);
            loud.push_back(fast_max(body));
            drift = std::max(drift, std::abs(db(rms(out, 3.4, 4.9) / rms(out, 1.4, 2.9))));
            detuned = std::max(detuned, std::abs(cents(measure_hz(body, kSampleRate, 0.2), midi_hz(midi))));
        }
        const double range = loud.back() - loud.front();
        check(finite && std::is_sorted(loud.begin(), loud.end()) && range > 22.0 && range < 42.0, "Viola: del hilo al fuerte, siempre a mas", text("nota %d: %.0f dB(A) de recorrido", midi, range));
        check(drift < 1.5 && detuned < 9.0, "  una nota quieta no se apaga ni se va de tono", text("%.1f dB y %.1f cents", drift, detuned));
    }
    // Pareja en todo el registro, y tan fuerte como el cello con la misma mano.
    {
        const auto levels_of = [](int role) {
            const PitchRange range = gesture_range(role_layer(role).instrument);
            std::vector<double> levels;
            for (int midi = range.low; midi <= range.high; ++midi) levels.push_back(fast_max(play_bow_on(role, midi, 0.6f, 1.8)));
            return levels;
        };
        const auto mean = [](const std::vector<double>& x) { return std::accumulate(x.begin(), x.end(), 0.0) / static_cast<double>(x.size()); };
        const auto viola = levels_of(1), cello = levels_of(0);
        double apart = 0.0;
        for (std::size_t i = 1; i < viola.size(); ++i) apart = std::max(apart, std::abs(viola[i] - viola[i - 1]));
        const auto [low, high] = std::minmax_element(viola.begin(), viola.end());
        check(*high - *low < 5.0 && apart < 2.5, "Viola: pareja en todo el registro", text("%.1f dB(A) entre extremos y %.1f entre vecinas", *high - *low, apart));
        check(std::abs(mean(viola) - mean(cello)) < 1.5, "  al nivel del cello con la misma mano", text("%+.1f dB(A)", mean(viola) - mean(cello)));
    }
    // El timbre, en las notas que comparten: más medios que el cello, que es lo que la hace viola, pero sin el brillo de un
    // violín. Se promedia, porque en alguna nota un armónico del cello cae justo en una resonancia de su caja.
    {
        double nasal = 0.0, least = 100.0, shine = -100.0;
        int count = 0;
        for (int midi = 50; midi <= 64; midi += 2, ++count) {
            const auto viola = play_bow_on(1, midi, 0.8f, 2.0), cello = play_bow_on(0, midi, 0.8f, 2.0);
            const auto part = [](const std::vector<float>& x, double hz) { return band_db(x, hz, 0.9, 0.8, 1.9) - db(rms(x, 0.8, 1.9)); };
            const double more = part(viola, 1600.0) - part(cello, 1600.0);
            nasal += more;
            least = std::min(least, more);
            shine = std::max(shine, part(viola, 5500.0) - part(viola, 1600.0));
        }
        nasal /= count;
        check(nasal > 3.5 && least > 0.0 && shine < -9.0, "Viola: mas medios que el cello y sin brillo de violin",
              text("%+.1f dB de media en los medios, %+.1f en la que menos; a 5,5 kHz, %.0f dB bajo ellos como poco", nasal, least, shine));
    }
    // Hablar, morder, ligar.
    {
        const auto speaks_at = [](const std::vector<float>& x) {
            const double full = rms(x, 1.0, 2.5);
            for (double t = 0.0; t < 1.0; t += 0.002) if (rms(x, t, t + 0.02) > 0.7 * full) return 1000.0 * (t + 0.01);
            return 1000.0;
        };
        const auto bite = [](const std::vector<float>& x) { return band_db(x, 2300.0, 1.5, 0.01, 0.06) - band_db(x, 2300.0, 1.5, 1.0, 2.5); };
        const auto soft = play_bow_on(1, 62, 0.15f, 3.0, 0.15f), gentle = play_bow_on(1, 62, 0.9f, 3.0, 0.60f), hard = play_bow_on(1, 62, 0.9f, 3.0, 0.02f);
        check(speaks_at(hard) < 70.0 && speaks_at(soft) > 90.0, "Viola: apretando habla enseguida; floja, le cuesta", text("%.0f ms y %.0f ms", speaks_at(hard), speaks_at(soft)));
        check(bite(hard) > bite(gentle) + 6.0, "  de golpe muerde; poco a poco, no", text("%+.1f y %+.1f dB sobre el sostenido", bite(hard), bite(gentle)));
        const ClickReport click = worst_click(hard, kSampleRate);
        check(click.ratio < 4.0, "  sin clicks: ataque fuerte", text("%.2f", click.ratio));

        auto engine = make_bow_engine();
        engine->set_layer(1, bow_layer(1));
        engine->modulation(1).reverb_send = 0.0f;
        BowStroke slur = steady_bow(0.0, 1.5, viola_height(57), 0.6f);
        slur.add({1.505f, viola_height(64), 0.6f, 0.0f});
        slur.add({3.0f, viola_height(64), 0.6f, 0.0f});
        engine->set_bow(0, 1, slur);
        const auto legato = channel(render(*engine, 3 * 48000, {512}), 0);
        double lowest = 0.0;
        for (double t = 1.45; t < 1.75; t += 0.005) lowest = std::min(lowest, db(rms(legato, t, t + 0.03) / rms(legato, 1.0, 1.4)));
        const auto pitch_db = [&](int midi, double from, double to) { return band_db(legato, midi_hz(midi), 12.0, from, to); };
        check(lowest > -9.0 && pitch_db(57, 1.3, 1.45) > pitch_db(64, 1.3, 1.45) + 8.0 && pitch_db(64, 1.65, 1.8) > pitch_db(57, 1.65, 1.8) + 8.0, "  y liga de una nota a otra sin cortarse",
              text("%.1f dB en el peor instante", lowest));
    }
}

void test_viola_layer() {
    // Cada instrumento, con su límite y a la vez: 4 violas y 6 cellos, y ni una menos por estar juntos.
    {
        auto engine = make_bow_engine();
        engine->set_layer(1, bow_layer(1));
        const auto held = [&](std::size_t violas, std::size_t cellos) {
            for (std::size_t i = 0; i < 20; ++i) engine->clear_bow(i);
            render(*engine, 48000, {512});
            const double now = engine->feedback().scene_beat;
            for (std::size_t i = 0; i < violas; ++i) engine->set_bow(i, 1, steady_bow(now + 0.1 + 0.1 * static_cast<double>(i), 6.0, static_cast<float>(i) / 8.0f, 0.5f));
            for (std::size_t i = 0; i < cellos; ++i) engine->set_bow(10 + i, 0, steady_bow(now + 0.1 + 0.1 * static_cast<double>(i), 6.0, static_cast<float>(i) / 8.0f, 0.5f));
            render(*engine, 2 * 48000, {512});
            return engine->feedback().active_voices.load();
        };
        const int alone = held(8, 0), low = held(0, 9), both = held(8, 9);
        check(alone == 4 && low == 6 && both == 10 && bows_at_once(Instrument::Viola) == 4 && bows_at_once(Instrument::Cello) == 6, "Limites: cuatro violas y seis cellos, cada uno el suyo",
              text("%d, %d y %d voces", alone, low, both));
    }
    // El quinto trazo suelta al más antiguo; los otros tres siguen.
    {
        auto engine = make_bow_engine();
        engine->set_layer(1, bow_layer(1));
        engine->modulation(1).reverb_send = 0.0f;
        constexpr int kNotes[] = {57, 60, 64, 69, 76};
        for (std::size_t i = 0; i < 5; ++i) engine->set_bow(i, 1, steady_bow(0.3 * static_cast<double>(i), 6.0, viola_height(kNotes[i]), 0.6f));
        const auto out = channel(render(*engine, 5 * 48000, {512}), 0);
        const auto lost = [&](int midi) { return band_db(out, midi_hz(midi), 14.0, 3.0, 4.8) - band_db(out, midi_hz(midi), 14.0, 0.95, 1.15); };
        check(lost(57) < -10.0 && lost(60) > -8.0 && lost(64) > -8.0, "  el quinto suelta al mas antiguo, y solo a ese", text("La %.0f dB, Do %.0f, Mi %.0f", lost(57), lost(60), lost(64)));
    }

    // Una sesión con la orquesta entera, los dos arcos, el lápiz, goma, apagar, pausa, tempo y escena.
    const Scene embers = *own_scene(0), tide = *own_scene(3);
    const auto session = [&](const std::vector<std::uint32_t>& blocks, int* most = nullptr) {
        auto engine = make_breathing_engine(embers);
        return render(*engine, 18 * 48000, blocks, [&](Engine& e, std::uint32_t frame) {
            const std::uint32_t tick = frame / kGrid;
            const float t = static_cast<float>(frame) / static_cast<float>(kSampleRate);
            if (frame == 0) {
                for (std::size_t l = 0; l < kRoleCount; ++l) fx_layer(e, l, static_cast<int>(l), kEnsemblePans[l]);
                for (std::size_t l = 0; l < 2; ++l) {
                    e.modulation(6 + l).expression = 0.7f;
                    e.set_layer(6 + l, bow_layer(static_cast<int>(l)));
                    for (std::size_t i = 0; i < 5; ++i) e.set_bow(10 * l + i, 6 + l, steady_bow(1.0 + 0.5 * static_cast<double>(i), 5.0, 0.15f + 0.17f * static_cast<float>(i), 0.6f, 0.1f, 0.4f * static_cast<float>(i) - 0.8f, kTones[i % 4]));
                }
            }
            if (most && frame > 0) *most = std::max(*most, e.feedback().active_voices.load());
            e.bow_hand().height = 0.5f + 0.4f * std::sin(1.3f * t);
            e.bow_hand().pressure = 0.45f + 0.35f * std::sin(2.9f * t);
            e.bow_hand().pan = std::sin(0.8f * t);
            if (tick == 300) e.lower_bow(20, 7, Tone::Light);
            if (tick == 420) e.set_playing(false); // Bajo el lápiz sigue sonando
            if (tick == 470) e.set_playing(true);
            if (tick == 600) e.lift_bow();
            if (tick == 650) e.set_bow_muted(11, true);
            if (tick == 700) e.set_bpm(90.0);
            if (tick == 800) e.set_bow_mask(12, 0x0000FF00u);
            if (tick == 900) e.set_scene(tide);
            if (tick == 1000) e.set_bow_muted(11, false);
            if (tick == 1300) e.set_layer(7, bow_layer(0)); // Una voz de viola pasa a ser de cello
            if (tick == 1330) e.set_bow(30, 7, steady_bow(0.0, 3.9, 0.4f, 0.6f));
            if (tick == 1600) e.clear_layer(7);
        });
    };
    int most = 0;
    const auto reference = session({512}, &most);
    check(all_finite(reference) && peak(reference) < 0.98f && most <= static_cast<int>(Engine::kMaxVoices), "Conjunto: orquesta y los dos arcos, sin NaN ni clipping y dentro de las 24", text("pico %.1f dBFS, %d voces", db(peak(reference)), most));
    check_no_clicks(reference, "  sin clicks al apagar, borrar, cambiar de escena ni de instrumento");
    check(session({64}) == reference && session({1, 37, 211, 480, 7, 128}) == reference, "  identico bit a bit con bloques de 64, 512 e irregulares");

    // Al volver una capa de cello donde hubo una de viola, no queda nada de la viola.
    {
        const auto cello_after = [](bool viola_first) {
            auto engine = make_bow_engine();
            engine->clear_layer(0);
            render(*engine, 24000, {512});
            if (viola_first) {
                engine->set_layer(0, bow_layer(1));
                engine->set_bow(0, 0, steady_bow(0.5, 1.0, 0.5f, 0.6f));
            }
            render(*engine, 96000, {512});
            engine->clear_layer(0);
            render(*engine, 96000, {512});
            engine->set_layer(0, bow_layer(0));
            engine->set_bow(0, 0, steady_bow(5.0, 2.0, height_of(57), 0.6f));
            const auto out = channel(render(*engine, 3 * 48000, {512}), 0);
            return std::pair{band_db(out, 1300.0, 1.4, 1.0, 2.0) - db(rms(out, 1.0, 2.0)), db(rms(out, 1.0, 2.0))};
        };
        const auto [fresh, fresh_level] = cello_after(false);
        const auto [after, after_level] = cello_after(true);
        check(std::abs(fresh - after) < 1.0 && std::abs(fresh_level - after_level) < 1.0, "  y un cello despues de una viola suena a cello", text("%.1f y %.1f dB en los medios", fresh, after));
    }

    // La foto del lienzo: lo mismo con cualquier bloque.
    {
        Score photo = canvas_score(embers, 16.0);
        LayerModulation rest;
        rest.expression = 0.7f;
        photo.layers.push_back(bow_layer(1));
        photo.events.push_back({0.0, ScoreEvent::AddLayer{7, photo.layers.size() - 1, ModulationValues(rest)}});
        for (std::size_t i = 0; i < 4; ++i) {
            photo.bows.push_back(steady_bow(2.0 * static_cast<double>(i), 5.0, 0.2f + 0.2f * static_cast<float>(i), 0.5f, 0.1f, 0.3f * static_cast<float>(i) - 0.4f, kTones[i]));
            photo.events.push_back({0.0, ScoreEvent::SetBow{i, 7, i}});
        }
        const auto picture = play_score(photo, {512});
        check(all_finite(picture) && peak(picture) < 0.98f && picture == play_score(photo, {1, 37, 211, 480, 7, 128}), "Foto: con violas, identica bit a bit con bloques irregulares");
        ScoreRecorder recorder(3);
        recorder.set_scene(embers);
        check(recorder.add_layer(0, bow_layer(1), 0.0f) && recorder.lower_bow(0, 0) && recorder.set_bow(0, 0, steady_bow(0.0, 2.0, 0.5f, 0.5f)) && recorder.set_bow_muted(0, true) && recorder.clear_bow(0),
              "Partitura: admite violas frotadas");
    }
}

// Lo que tocaría una mano, para los renders que se escuchan: un trazo, y en qué capa de las del capítulo.
struct Line {
    std::size_t layer;
    BowStroke stroke;
};

// Un capítulo del render, con una capa de lo que se toca a mano por papel. Cada trazo suena una sola vez, en su beat.
std::vector<float> play_lines(double bpm, std::span<const ProgressionStep> steps, double seconds, const std::vector<int>& roles, const std::vector<Line>& lines) {
    auto engine = std::make_unique<Engine>();
    engine->set_variation(false);
    engine->prepare(kSampleRate, bpm);
    engine->harmony().set_progression(steps, Mode::AMinor);
    for (std::size_t l = 0; l < roles.size(); ++l) { // Como en el lienzo (role_sound.gd)
        engine->modulation(l).reverb_send = 0.32f;
        engine->modulation(l).filter_cutoff = 0.85f;
        engine->modulation(l).expression = 0.7f;
        engine->set_layer(l, bow_layer(roles[l]));
    }
    engine->set_playing(true);
    return render(*engine, static_cast<std::uint32_t>(seconds * kSampleRate), {512}, [&](Engine& e, std::uint32_t frame) {
        const double step = kGrid / kSampleRate * bpm / 60.0, now = frame * bpm / 60.0 / kSampleRate;
        for (std::size_t i = 0; i < lines.size(); ++i) {
            const double start = lines[i].stroke.start_beat, over = start + lines[i].stroke.length() + 0.3;
            if (now <= start && start < now + 2.0 * step && (frame == 0 || now + step <= start)) e.set_bow(i, lines[i].layer, lines[i].stroke);
            if (now >= over && now < over + step) e.clear_bow(i);
        }
    });
}

// La mano nunca está quieta del todo.
float unsteady(double beat, float amount) { return amount * static_cast<float>(std::sin(7.1 * beat) + 0.6 * std::sin(17.3 * beat + 1.0)); }

// Una nota que crece y se recoge.
BowStroke swelling(double start, double beats, float height, Tone tone, float strength, float pan, double rise = 0.5, double fall = 1.0) {
    BowStroke stroke;
    stroke.start_beat = start;
    stroke.tone = tone;
    for (double t = 0.0; t <= beats; t += 0.03) {
        const double shape = std::clamp(std::min(t / rise, (beats - t) / fall), 0.0, 1.0);
        stroke.add({static_cast<float>(t), height + unsteady(start + t, 0.003f), strength * static_cast<float>(shape * (0.78 + 0.22 * std::sin(std::numbers::pi * t / beats))), pan});
    }
    return stroke;
}

// Una melodía de un solo trazo: {nota, beats}.
BowStroke phrase_of(double start, Instrument instrument, const std::vector<std::array<double, 2>>& notes, Tone tone, float strength, float pan) {
    BowStroke stroke;
    stroke.start_beat = start;
    stroke.tone = tone;
    double whole = 0.0, at = 0.0;
    for (const auto& note : notes) whole += note[1];
    float from = height_on(instrument, notes[0][0]);
    for (const auto& [midi, beats] : notes) {
        const float to = height_on(instrument, midi);
        for (double t = 0.0; t < beats; t += 0.02) {
            const double u = (at + t) / whole;
            const double shape = std::clamp(std::min((at + t) / 0.35, (whole - at - t) / 1.4), 0.0, 1.0) * (0.55 + 0.38 * std::sin(std::numbers::pi * std::pow(u, 0.85)) + 0.07 * std::sin(std::numbers::pi * t / beats));
            stroke.add({static_cast<float>(at + t), from + static_cast<float>(std::min(1.0, t / 0.07)) * (to - from) + unsteady(at + t, 0.003f), strength * static_cast<float>(shape), pan});
        }
        from = to;
        at += beats;
    }
    return stroke;
}

// Para escuchar: 1) notas sueltas, 2) un crescendo, 3) una frase, 4) un acorde de 4, 5) la misma nota en cello y en viola y, al
// final, los dos juntos.
void render_viola_bows(const std::string& wav_path) {
    std::vector<float> out;
    std::string marks;
    const auto chapter = [&](const char* name, double bpm, std::span<const ProgressionStep> steps, double seconds, const std::vector<Line>& lines) {
        marks += text("%s %.0f s; ", name, static_cast<double>(out.size()) / 2.0 / kSampleRate);
        const auto part = play_lines(bpm, steps, seconds, {1, 0}, lines); // 0 la viola, 1 el cello
        out.insert(out.end(), part.begin(), part.end());
    };
    const ProgressionStep still[] = {{HarmonyEngine::kAMinorProgression[0].chord, 64.0}};

    std::vector<Line> loose;
    double at = 0.0;
    for (const int midi : {52, 57, 64, 69, 76, 81}) { // Floja y fuerte
        loose.push_back({0, swelling(at, 1.2, viola_height(midi), Tone::Middle, 0.32f, 0.0f, 0.18, 0.3)});
        loose.push_back({0, swelling(at + 1.4, 1.2, viola_height(midi), Tone::Middle, 0.85f, 0.0f, 0.03, 0.3)});
        at += 2.9;
    }
    chapter("notas sueltas", 60.0, still, at + 1.2, loose);

    BowStroke swell;
    for (double t = 0.0; t <= 10.0; t += 0.02) {
        const double shape = std::sin(std::numbers::pi * std::pow(t / 10.0, 1.4));
        swell.add({static_cast<float>(t), viola_height(60) + unsteady(t, 0.003f), 0.02f + 0.95f * static_cast<float>(shape * shape), 0.0f});
    }
    chapter("crescendo", 60.0, still, 12.0, {{0, swell}});

    chapter("frase", 66.0, still, 14.5, {{0, phrase_of(0.0, Instrument::Viola, {{57, 1.5}, {60, 0.5}, {64, 1.5}, {67, 0.5}, {69, 2.0}, {71, 0.5}, {72, 1.5}, {69, 0.5}, {64, 1.0}, {59, 1.0}, {60, 0.5}, {57, 2.5}}, Tone::Light, 1.0f, 0.0f)}});

    chapter("acorde de 4", 60.0, still, 12.5,
            {{0, swelling(0.0, 10.5, viola_height(52), Tone::Middle, 0.66f, -0.5f)}, {0, swelling(1.2, 9.3, viola_height(60), Tone::Middle, 0.64f, -0.15f)},
             {0, swelling(2.4, 8.1, viola_height(64), Tone::Middle, 0.62f, 0.2f)}, {0, swelling(3.6, 6.9, viola_height(69), Tone::Middle, 0.62f, 0.55f)}});

    chapter("cello y viola, las mismas notas", 60.0, still, 11.0,
            {{1, swelling(0.0, 2.2, height_of(57), Tone::Middle, 0.7f, 0.0f, 0.2, 0.4)}, {0, swelling(2.6, 2.2, viola_height(57), Tone::Middle, 0.7f, 0.0f, 0.2, 0.4)},
             {1, swelling(5.2, 2.2, height_of(64), Tone::Middle, 0.7f, 0.0f, 0.2, 0.4)}, {0, swelling(7.8, 2.2, viola_height(64), Tone::Middle, 0.7f, 0.0f, 0.2, 0.4)}});

    // Dos vueltas de La menor, Fa, Re menor y Mi: el cello lleva el bajo; dos violas sostienen y otra canta.
    std::vector<Line> together;
    for (int lap = 0; lap < 2; ++lap) {
        const double from = 16.0 * lap;
        const float more = lap == 0 ? 0.85f : 1.0f;
        for (int bar = 0; bar < 4; ++bar) {
            const double start = from + 4.0 * bar;
            constexpr int kRoots[] = {45, 41, 38, 40};
            together.push_back({1, swelling(start, 3.8, height_of(kRoots[bar]), Tone::Dark, 0.62f * more, -0.25f, 0.25, 0.5)});
            together.push_back({0, swelling(start + 0.02, 3.8, viola_height(60), Tone::Middle, 0.42f * more, 0.45f, 0.4, 0.6)});
            if (lap == 1) together.push_back({0, swelling(start + 0.04, 3.8, viola_height(55), Tone::Middle, 0.42f * more, -0.55f, 0.4, 0.6)});
        }
    }
    together.push_back({0, phrase_of(16.5, Instrument::Viola, {{69, 2.0}, {72, 1.0}, {76, 2.5}, {74, 1.0}, {72, 1.0}, {69, 2.0}, {71, 1.0}, {68, 1.0}, {69, 3.5}}, Tone::Middle, 0.95f, 0.1f)});
    chapter("viola y cello", 76.0, HarmonyEngine::kAMinorProgression, 32.0 * 60.0 / 76.0 + 2.2, together);

    check(all_finite(out) && peak(out) < 0.7f, "Render: sin NaN ni saturacion", text("pico %.1f dBFS; ", db(peak(out))) + marks);
    check(write_wav(wav_path, out), "WAV: la viola frotada", wav_path);
}

// --- El clarinete soplado (Slice 21c) --------------------------------------------------------------

float reed_height(double midi) { return height_on(Instrument::Clarinet, midi); }

// Lo que suena entre los armónicos, respecto a la fundamental: el aire.
double air_db(const std::vector<float>& x, int midi, double from_s, double window_s = 0.5) {
    const double hz = midi_hz(midi);
    double energy = 0.0;
    int count = 0;
    for (double f = 1.5 * hz; f < 5000.0; f += hz) {
        for (const double off : {-0.12, 0.0, 0.12}) {
            energy += std::pow(10.0, partial_db(x, f + off * hz, from_s, window_s) / 10.0);
            ++count;
        }
    }
    return 10.0 * std::log10(energy / count) - partial_db(x, hz, from_s, window_s);
}

// Los armónicos 2 a 8, juntos, respecto a la fundamental.
double overtones_db(const std::vector<float>& x, int midi, double from_s) {
    double energy = 0.0;
    for (int h = 2; h <= 8; ++h) energy += std::pow(10.0, band_db(x, h * midi_hz(midi), 5.0 * h, from_s, from_s + 1.5) / 10.0);
    return 10.0 * std::log10(energy) - band_db(x, midi_hz(midi), 5.0, from_s, from_s + 1.5);
}

void test_blown_voice() {
    for (const int midi : {55, 67, 76, 88}) {
        std::vector<double> loud, pitch;
        double drift = 0.0, detuned = 0.0;
        bool finite = true;
        std::vector<float> thread, full;
        for (const float pressure : {0.02f, 0.10f, 0.25f, 0.45f, 0.70f, 1.0f}) {
            const auto out = play_bow_on(3, midi, pressure, 5.0);
            finite = finite && all_finite(out);
            const std::vector<float> body(out.begin() + 72000, out.begin() + 168000);
            loud.push_back(fast_max(body));
            pitch.push_back(cents(measure_hz(body, kSampleRate, 0.2), midi_hz(midi)));
            drift = std::max(drift, std::abs(db(rms(out, 3.4, 4.9) / rms(out, 1.4, 2.9))));
            detuned = std::max(detuned, std::abs(pitch.back()));
            if (pressure == 0.10f) thread = out;
            if (pressure == 1.0f) full = out;
        }
        const double range = loud.back() - loud.front(), sag = pitch.back() - pitch.front();
        check(finite && std::is_sorted(loud.begin(), loud.end()) && range > 22.0 && range < 42.0, "Soplo: del hilo al fuerte, siempre a mas", text("nota %d: %.0f dB(A) de recorrido", midi, range));
        check(drift < 1.5 && detuned < 6.0, "  una nota quieta no se apaga ni se va de tono", text("%.1f dB y %.1f cents", drift, detuned));
        check(sag < -1.0 && sag > -5.0, "  a fondo el tono baja apenas unos cents", text("%+.1f cents", sag));
        const double pure = overtones_db(thread, midi, 1.5), rich = overtones_db(full, midi, 1.5);
        check(pure < -13.0 && rich > pure + 6.0 && rich > -13.0, "  flojo es un hilo casi puro; fuerte se abre la cana", text("armonicos a %.0f y %.0f dB de la fundamental", pure, rich));
        const double breath = air_db(thread, midi, 1.5), covered = air_db(full, midi, 1.5);
        check(breath > covered + 5.0, "  y el aire se oye en el hilo, no en el fuerte", text("%.0f y %.0f dB", breath, covered));
    }
    // Nace de la nada, y de principio a fin manda la nota: el aire nunca se queda solo, tampoco al irse.
    for (const int midi : {55, 69, 86}) {
        double worst = 100.0, first = 0.0;
        for (const float pressure : {0.05f, 0.15f, 0.35f}) {
            auto engine = make_bow_engine();
            const ProgressionStep own[] = {{Chord{midi % 12}, 64.0}};
            engine->harmony().set_progression(own, Mode::AMinor);
            engine->modulation(1).reverb_send = 0.0f;
            engine->modulation(1).filter_cutoff = 0.85f;
            engine->set_layer(1, bow_layer(3));
            BowStroke stroke = steady_bow(0.0, 1.6, reed_height(midi), pressure, 0.4f);
            stroke.add({2.0f, reed_height(midi), 0.0f, 0.0f});
            engine->set_bow(0, 1, stroke);
            const auto out = channel(render(*engine, 5 * 24000, {512}), 0);
            const double steady = rms(out, 1.0, 1.5);
            for (double t = 0.0; t < 2.3; t += 0.02) {
                if (rms(out, t, t + 0.04) < 3.0e-3 * steady) continue; // -50 dB: ya no hay nada que oír
                worst = std::min(worst, band_db(out, midi_hz(midi), 1.5, t, t + 0.04) - band_db(out, std::max(2600.0, 2.5 * midi_hz(midi)), 0.8, t, t + 0.04));
            }
            first = std::max(first, rms(out, 0.0, 0.03) / steady);
        }
        check(worst > 9.0 && db(first) < -20.0, "Soplo flojo: nace de la nada y nunca queda solo ruido", text("nota %d: la nota, %.0f dB sobre el aire en el peor instante; empieza a %.0f dB", midi, worst, db(first)));
    }
    {
        const auto levels_of = [](int role) {
            const PitchRange range = gesture_range(role_layer(role).instrument);
            std::vector<double> levels;
            for (int midi = range.low; midi <= range.high; ++midi) levels.push_back(fast_max(play_bow_on(role, midi, 0.6f, 1.8)));
            return levels;
        };
        const auto mean = [](const std::vector<double>& x) { return std::accumulate(x.begin(), x.end(), 0.0) / static_cast<double>(x.size()); };
        const auto reed = levels_of(3), viola = levels_of(1);
        double apart = 0.0;
        for (std::size_t i = 1; i < reed.size(); ++i) apart = std::max(apart, std::abs(reed[i] - reed[i - 1]));
        const auto [low, high] = std::minmax_element(reed.begin(), reed.end());
        check(*high - *low < 5.0 && apart < 1.5, "Soplo: parejo en todo el registro", text("%.1f dB(A) entre extremos y %.1f entre vecinas", *high - *low, apart));
        check(std::abs(mean(reed) - mean(viola)) < 1.5, "  al nivel de la viola con la misma mano", text("%+.1f dB(A)", mean(reed) - mean(viola)));
    }
    // La lengua, el acento, y nada si se aprieta despacio.
    const auto speaks_at = [](const std::vector<float>& x) {
        const double full = rms(x, 1.0, 2.5);
        for (double t = 0.0; t < 1.0; t += 0.002) if (rms(x, t, t + 0.02) > 0.7 * full) return 1000.0 * (t + 0.01);
        return 1000.0;
    };
    const auto noise_in = [](const std::vector<float>& x, double from, double to) { return band_db(x, 3000.0, 1.0, from, to) - db(rms(x, from, to)); };
    const auto soft = play_bow_on(3, 62, 0.15f, 3.0, 0.15f), gentle = play_bow_on(3, 62, 0.9f, 3.0, 0.60f), hard = play_bow_on(3, 62, 0.9f, 3.0, 0.02f);
    check(speaks_at(hard) < 60.0 && speaks_at(soft) > 90.0, "Soplo: apretando habla enseguida; flojo, le cuesta", text("%.0f ms y %.0f ms", speaks_at(hard), speaks_at(soft)));
    const double tongued = noise_in(hard, 0.005, 0.035) - noise_in(hard, 1.0, 2.5), untongued = noise_in(gentle, 0.005, 0.035) - noise_in(gentle, 1.0, 2.5);
    check(tongued > 6.0 && untongued < 0.0, "  de golpe, la lengua; poco a poco, ninguna", text("%+.1f y %+.1f dB sobre el sostenido", tongued, untongued));
    const auto middle = [](float rise) { // De flojo a fuerte a mitad de nota
        auto engine = make_bow_engine();
        engine->modulation(1).reverb_send = 0.0f;
        engine->set_layer(1, bow_layer(3));
        BowStroke stroke = steady_bow(0.0, 1.5, reed_height(64), 0.35f);
        stroke.add({1.5f + rise, reed_height(64), 0.9f, 0.0f});
        stroke.add({4.0f, reed_height(64), 0.9f, 0.0f});
        engine->set_bow(0, 1, stroke);
        return channel(render(*engine, 4 * 48000, {512}), 0);
    };
    const auto pushed = middle(0.03f), swelled = middle(0.8f);
    const auto accent = [&](const std::vector<float>& x) { return air_db(x, 64, 1.51, 0.06) - air_db(x, 64, 1.2, 0.06); };
    const double gust = accent(pushed), none = accent(swelled);
    check(gust > none + 2.0 && noise_in(pushed, 1.505, 1.535) < noise_in(hard, 0.005, 0.035) - 3.0, "  a mitad de nota, un acento de aire, mas suave que la lengua", text("%+.1f dB de aire; subiendo despacio, %+.1f", gust, none));

    // Ligado: de La3 a Mi4, y un salto de más de una octava.
    for (const auto& [from, to] : {std::pair{57, 64}, {60, 76}}) {
        auto engine = make_bow_engine();
        engine->modulation(1).reverb_send = 0.0f;
        engine->set_layer(1, bow_layer(3));
        BowStroke slur = steady_bow(0.0, 1.5, reed_height(from), 0.6f);
        slur.add({1.505f, reed_height(to), 0.6f, 0.0f});
        slur.add({3.0f, reed_height(to), 0.6f, 0.0f});
        engine->set_bow(0, 1, slur);
        const auto legato = channel(render(*engine, 3 * 48000, {512}), 0);
        // Un agudo llega con menos nivel para oírse igual: se compara con la más floja de las dos notas.
        const double steady = std::min(rms(legato, 1.0, 1.4), rms(legato, 2.0, 2.8));
        double lowest = 0.0;
        for (double t = 1.45; t < 1.75; t += 0.005) lowest = std::min(lowest, db(rms(legato, t, t + 0.03) / steady));
        // Cuánto dura el paso de una a otra: los periodos que no son ni de la primera ni de la segunda.
        const auto smooth = band(legato, midi_hz(0.5 * (from + to)), 0.7, kSampleRate);
        double crossing = 0.0, last = 0.0;
        for (std::size_t i = 72000 - 4800; i < 72000 + 9600; ++i) {
            if (!(smooth[i - 1] < 0.0f && smooth[i] >= 0.0f)) continue;
            const double now = static_cast<double>(i) - smooth[i] / (smooth[i] - smooth[i - 1]);
            if (last > 0.0) {
                const double midi = 69.0 + 12.0 * std::log2(kSampleRate / (now - last) / 440.0);
                if (midi > from + 0.7 && midi < to - 0.7) crossing += 1000.0 * (now - last) / kSampleRate;
            }
            last = now;
        }
        check(lowest > -4.0 && crossing < 14.0, "Ligado: cambia de nota de golpe, sin glissando y sin cortar el aire", text("de %d a %d: %.1f dB en el peor instante y %.0f ms de paso", from, to, lowest, crossing));
        const ClickReport click = worst_click(legato, kSampleRate);
        check(click.ratio < 4.0, "  sin clicks", text("%.2f en %.2f s", click.ratio, click.seconds));
    }
    // Casi sin vibrato: el tono, cada décima, en una nota larga.
    {
        const auto held = play_bow_on(3, 74, 0.6f, 6.0);
        double low = 100.0, high = -100.0;
        for (double t = 1.0; t < 5.6; t += 0.05) {
            const double off = partial_error_cents(held, static_cast<std::size_t>(t * kSampleRate), midi_hz(74), kSampleRate);
            low = std::min(low, off);
            high = std::max(high, off);
        }
        check(high - low < 7.0, "Soplo: casi sin vibrato", text("%.1f cents de extremo a extremo", high - low));
    }
    // Staccato: toques de una décima, cada uno con su lengua y su silencio.
    {
        auto engine = make_bow_engine();
        engine->modulation(1).reverb_send = 0.0f;
        engine->set_layer(1, bow_layer(3));
        for (std::size_t i = 0; i < 5; ++i) engine->set_bow(i, 1, steady_bow(0.25 * static_cast<double>(i), 0.10, reed_height(69), 0.75f, 0.012f));
        const auto out = channel(render(*engine, 2 * 48000, {512}), 0);
        double weakest = 100.0, gap = -100.0;
        for (int i = 0; i < 5; ++i) {
            weakest = std::min(weakest, db(rms(out, 0.25 * i + 0.04, 0.25 * i + 0.10)));
            gap = std::max(gap, db(rms(out, 0.25 * i + 0.22, 0.25 * i + 0.248)));
        }
        const auto sustained = play_bow_on(3, 69, 0.75f, 2.0);
        check(weakest - gap > 20.0 && weakest > db(rms(sustained, 1.0, 1.8)) - 4.0, "Staccato: cada toque habla entero y deja silencio detras", text("%.0f dB entre la nota y el hueco", weakest - gap));
        check(worst_click(out, kSampleRate).ratio < 4.0, "  sin clicks", text("%.2f", worst_click(out, kSampleRate).ratio));
    }
    // Quedarse sin aire a mitad del trazo, y volver.
    {
        auto engine = make_bow_engine();
        engine->modulation(1).reverb_send = 0.0f;
        engine->set_layer(1, bow_layer(3));
        BowStroke lifted = steady_bow(0.0, 1.0, reed_height(69), 0.6f);
        for (const auto& [beat, pressure] : {std::pair{1.03f, 0.0f}, {2.0f, 0.0f}, {2.03f, 0.6f}, {3.0f, 0.6f}}) lifted.add({beat, reed_height(69), pressure, 0.0f});
        engine->set_bow(0, 1, lifted);
        const auto gap = channel(render(*engine, 4 * 48000, {512}), 0);
        check(db(rms(gap, 1.5, 1.95) / rms(gap, 0.4, 0.9)) < -45.0 && std::abs(db(rms(gap, 2.4, 2.9) / rms(gap, 0.4, 0.9))) < 1.5 && rms(gap, 3.7, 3.95) < 1.0e-5,
              "Presion 0: sin aire no hay nota, y al volver suena igual", text("%.0f dB", db(rms(gap, 1.5, 1.95) / rms(gap, 0.4, 0.9))));
    }
    for (const auto& [name, x] : {std::pair{"Sin clicks: golpe de lengua", &hard}, {"  acento de aire", &pushed}, {"  subiendo despacio", &gentle}}) {
        const ClickReport click = worst_click(*x, kSampleRate);
        check(click.ratio < 4.0, name, text("%.2f en %.2f s", click.ratio, click.seconds));
    }
}

void test_blown_layer() {
    // 6 cellos, 4 violas y 2 clarinetes: la mitad de las 24, y ninguno le quita sitio a otro.
    {
        auto engine = make_bow_engine();
        engine->set_layer(1, bow_layer(1));
        engine->set_layer(3, bow_layer(3));
        const auto held = [&](std::array<std::size_t, 3> counts) {
            for (std::size_t i = 0; i < 30; ++i) engine->clear_bow(i);
            render(*engine, 48000, {512});
            const double now = engine->feedback().scene_beat;
            constexpr std::size_t kLayers[] = {0, 1, 3};
            for (std::size_t l = 0; l < 3; ++l) {
                for (std::size_t i = 0; i < counts[l]; ++i) engine->set_bow(10 * l + i, kLayers[l], steady_bow(now + 0.1 + 0.1 * static_cast<double>(i), 6.0, static_cast<float>(i) / 9.0f, 0.5f));
            }
            render(*engine, 2 * 48000, {512});
            return engine->feedback().active_voices.load();
        };
        const int alone = held({0, 0, 5}), strings = held({9, 8, 0}), all = held({9, 8, 5});
        check(alone == 2 && strings == 10 && all == 12 && bows_at_once(Instrument::Clarinet) == 2 && bows_at_once(Instrument::Viola) == 4 && bows_at_once(Instrument::Cello) == 6,
              "Limites: dos clarinetes, cuatro violas y seis cellos, cada uno el suyo", text("%d, %d y %d voces", alone, strings, all));
    }
    {
        auto engine = make_bow_engine();
        engine->set_layer(1, bow_layer(3));
        engine->modulation(1).reverb_send = 0.0f;
        constexpr int kNotes[] = {60, 69, 76};
        for (std::size_t i = 0; i < 3; ++i) engine->set_bow(i, 1, steady_bow(0.5 * static_cast<double>(i), 5.0, reed_height(kNotes[i]), 0.6f));
        const auto out = channel(render(*engine, 4 * 48000, {512}), 0);
        const auto lost = [&](int midi) { return band_db(out, midi_hz(midi), 14.0, 2.0, 3.8) - band_db(out, midi_hz(midi), 14.0, 0.75, 0.98); };
        check(lost(60) < -15.0 && lost(69) > -3.0, "  el tercero suelta al mas antiguo, y solo a ese", text("Do %.0f dB, La %.0f", lost(60), lost(69)));
    }

    // La orquesta entera, los tres instrumentos a mano, el lápiz, goma, apagar, pausa, tempo, escena y cambio de instrumento.
    const Scene embers = *own_scene(0), tide = *own_scene(3);
    const auto session = [&](const std::vector<std::uint32_t>& blocks, int* most = nullptr) {
        auto engine = make_breathing_engine(embers);
        return render(*engine, 18 * 48000, blocks, [&](Engine& e, std::uint32_t frame) {
            const std::uint32_t tick = frame / kGrid;
            const float t = static_cast<float>(frame) / static_cast<float>(kSampleRate);
            if (frame == 0) {
                for (std::size_t l = 0; l < kRoleCount; ++l) fx_layer(e, l, static_cast<int>(l), kEnsemblePans[l]);
                constexpr int kHands[] = {0, 1, 3};
                for (std::size_t l = 0; l < 3; ++l) {
                    e.modulation(6 + l).expression = 0.7f;
                    e.set_layer(6 + l, bow_layer(kHands[l]));
                    for (std::size_t i = 0; i < 3; ++i) e.set_bow(10 * l + i, 6 + l, steady_bow(1.0 + 1.5 * static_cast<double>(i), 2.8, 0.15f + 0.3f * static_cast<float>(i), 0.6f, 0.1f, 0.6f * static_cast<float>(i) - 0.6f, kTones[(i + l) % 4]));
                }
            }
            if (most && frame > 0) *most = std::max(*most, e.feedback().active_voices.load());
            e.bow_hand().height = 0.5f + 0.4f * std::sin(1.3f * t);
            e.bow_hand().pressure = 0.45f + 0.35f * std::sin(2.9f * t);
            e.bow_hand().pan = std::sin(0.8f * t);
            if (tick == 300) e.lower_bow(40, 8, Tone::Light);
            if (tick == 420) e.set_playing(false); // Bajo el lápiz sigue sonando
            if (tick == 470) e.set_playing(true);
            if (tick == 600) e.lift_bow();
            if (tick == 650) e.set_bow_muted(21, true);
            if (tick == 700) e.set_bpm(90.0);
            if (tick == 800) e.set_bow_mask(22, 0x0000FF00u);
            if (tick == 900) e.set_scene(tide);
            if (tick == 1000) e.set_bow_muted(21, false);
            if (tick == 1300) e.set_layer(8, bow_layer(0)); // Una capa soplada pasa a ser frotada
            if (tick == 1330) e.set_bow(30, 8, steady_bow(0.0, 3.9, 0.4f, 0.6f));
            if (tick == 1500) e.set_layer(7, bow_layer(3)); // Y al revés
            if (tick == 1530) e.set_bow(31, 7, steady_bow(0.0, 3.9, 0.6f, 0.6f));
            if (tick == 1650) e.clear_layer(8);
        });
    };
    int most = 0;
    const auto reference = session({512}, &most);
    check(all_finite(reference) && peak(reference) < 0.98f && most <= static_cast<int>(Engine::kMaxVoices), "Conjunto: orquesta, arcos y soplo, sin NaN ni clipping y dentro de las 24", text("pico %.1f dBFS, %d voces", db(peak(reference)), most));
    check_no_clicks(reference, "  sin clicks al apagar, borrar, cambiar de escena ni de instrumento");
    check(session({64}) == reference && session({1, 37, 211, 480, 7, 128}) == reference, "  identico bit a bit con bloques de 64, 512 e irregulares");

    {
        Score photo = canvas_score(embers, 16.0);
        LayerModulation rest;
        rest.expression = 0.7f;
        photo.layers.push_back(bow_layer(3));
        photo.events.push_back({0.0, ScoreEvent::AddLayer{7, photo.layers.size() - 1, ModulationValues(rest)}});
        for (std::size_t i = 0; i < 4; ++i) {
            photo.bows.push_back(steady_bow(2.0 * static_cast<double>(i), 3.0, 0.2f + 0.2f * static_cast<float>(i), 0.5f, 0.1f, 0.3f * static_cast<float>(i) - 0.4f, kTones[i]));
            photo.events.push_back({0.0, ScoreEvent::SetBow{i, 7, i}});
        }
        const auto picture = play_score(photo, {512});
        check(all_finite(picture) && peak(picture) < 0.98f && picture == play_score(photo, {1, 37, 211, 480, 7, 128}), "Foto: con clarinetes soplados, identica bit a bit con bloques irregulares");
        ScoreRecorder recorder(3);
        recorder.set_scene(embers);
        check(recorder.add_layer(0, bow_layer(3), 0.0f) && recorder.lower_bow(0, 0) && recorder.set_bow(0, 0, steady_bow(0.0, 2.0, 0.5f, 0.5f)) && recorder.set_bow_muted(0, true) && recorder.clear_bow(0),
              "Partitura: admite clarinetes soplados");
    }
    {
        auto engine = make_bow_engine();
        engine->set_layer(0, bow_layer(3));
        render(*engine, 9600, {512});
        for (std::size_t i = 0; i < 2; ++i) engine->set_bow(i, 0, steady_bow(0.0, 20.0, 0.3f + 0.4f * static_cast<float>(i), 0.6f));
        std::vector<float> block(1024);
        const auto start = std::chrono::steady_clock::now();
        for (int i = 0; i < 20 * 48000 / 512; ++i) engine->process(block.data(), 512);
        std::printf("[INFO] Una capa con 2 clarinetes soplados: %.1f ms de CPU por segundo\n", std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count() / 20.0);
    }
}

// Para escuchar: 1) notas sueltas, cada una floja y fuerte, 2) un crescendo, 3) una frase ligada, 4) staccato, 5) divisi a 2 y
// 6) con el cello y la viola.
void render_blown(const std::string& wav_path) {
    std::vector<float> out;
    std::string marks;
    const auto chapter = [&](const char* name, double bpm, std::span<const ProgressionStep> steps, double seconds, const std::vector<Line>& lines) {
        marks += text("%s %.0f s; ", name, static_cast<double>(out.size()) / 2.0 / kSampleRate);
        const auto part = play_lines(bpm, steps, seconds, {3, 0, 1}, lines); // 0 el clarinete, 1 el cello, 2 la viola
        out.insert(out.end(), part.begin(), part.end());
    };
    const ProgressionStep still[] = {{HarmonyEngine::kAMinorProgression[0].chord, 64.0}};
    constexpr Instrument kReed = Instrument::Clarinet;

    std::vector<Line> loose;
    double at = 0.0;
    for (const int midi : {57, 64, 69, 76, 81, 88}) {
        loose.push_back({0, swelling(at, 1.3, reed_height(midi), Tone::Middle, 0.28f, 0.0f, 0.35, 0.45)});
        loose.push_back({0, swelling(at + 1.6, 1.2, reed_height(midi), Tone::Middle, 0.88f, 0.0f, 0.03, 0.25)});
        at += 3.2;
    }
    chapter("notas sueltas", 60.0, still, at + 1.0, loose);

    BowStroke swell;
    for (double t = 0.0; t <= 10.0; t += 0.02) {
        const double shape = std::sin(std::numbers::pi * std::pow(t / 10.0, 1.4));
        swell.add({static_cast<float>(t), reed_height(64) + unsteady(t, 0.003f), 0.02f + 0.95f * static_cast<float>(shape * shape), 0.0f});
    }
    chapter("crescendo", 60.0, still, 12.0, {{0, swell}});

    chapter("frase ligada", 66.0, still, 14.5, {{0, phrase_of(0.0, kReed, {{64, 1.5}, {67, 0.5}, {69, 1.5}, {72, 0.5}, {76, 2.0}, {79, 0.5}, {81, 1.5}, {76, 0.5}, {72, 1.0}, {71, 1.0}, {67, 0.5}, {69, 2.5}}, Tone::Light, 1.0f, 0.0f)}});

    // Toques de menos de dos décimas, cada uno un trazo; los acentos, en los tiempos.
    std::vector<Line> short_ones;
    constexpr int kSteps[] = {57, 64, 69, 72, 76, 72, 69, 64, 60, 69, 72, 76, 81, 76, 72, 69};
    for (std::size_t i = 0; i < std::size(kSteps); ++i) {
        short_ones.push_back({0, steady_bow(0.5 * static_cast<double>(i), 0.20, reed_height(kSteps[i]), i % 4 == 0 ? 0.88f : 0.62f, 0.02f)});
    }
    short_ones.push_back({0, swelling(8.0, 1.6, reed_height(69), Tone::Middle, 0.8f, 0.0f, 0.03, 0.8)});
    chapter("staccato", 100.0, still, 7.5, short_ones);

    chapter("divisi a 2", 66.0, still, 13.0,
            {{0, phrase_of(0.0, kReed, {{69, 2.0}, {72, 1.0}, {76, 3.0}, {72, 2.0}, {76, 1.0}, {69, 3.0}}, Tone::Middle, 0.85f, -0.35f)},
             {0, phrase_of(1.0, kReed, {{64, 2.0}, {60, 1.0}, {64, 3.0}, {57, 2.0}, {60, 1.0}, {57, 2.0}}, Tone::Middle, 0.75f, 0.35f)}});

    // Dos vueltas de La menor, Fa, Re menor y Mi: el cello lleva el bajo, dos violas sostienen y canta el clarinete; en la segunda, dos.
    std::vector<Line> together;
    for (int lap = 0; lap < 2; ++lap) {
        const float more = lap == 0 ? 0.85f : 1.0f;
        for (int bar = 0; bar < 4; ++bar) {
            const double start = 16.0 * lap + 4.0 * bar;
            constexpr int kRoots[] = {45, 41, 38, 40};
            together.push_back({1, swelling(start, 3.8, height_of(kRoots[bar]), Tone::Dark, 0.60f * more, -0.25f, 0.25, 0.5)});
            together.push_back({2, swelling(start + 0.02, 3.8, viola_height(60), Tone::Middle, 0.42f * more, 0.45f, 0.4, 0.6)});
            together.push_back({2, swelling(start + 0.04, 3.8, viola_height(55), Tone::Middle, 0.40f * more, -0.55f, 0.4, 0.6)});
        }
    }
    together.push_back({0, phrase_of(0.5, kReed, {{69, 2.0}, {72, 1.5}, {77, 2.0}, {72, 2.0}, {74, 1.5}, {77, 2.0}, {76, 1.0}, {71, 2.5}}, Tone::Middle, 0.80f, 0.1f)});
    together.push_back({0, phrase_of(16.5, kReed, {{76, 2.0}, {81, 1.5}, {84, 2.0}, {81, 2.0}, {77, 1.5}, {81, 2.0}, {80, 1.5}, {76, 2.5}}, Tone::Middle, 0.92f, 0.15f)});
    together.push_back({0, phrase_of(18.0, kReed, {{64, 2.0}, {65, 4.0}, {69, 3.5}, {68, 4.0}}, Tone::Middle, 0.60f, -0.2f)});
    chapter("con cello y viola", 76.0, HarmonyEngine::kAMinorProgression, 32.0 * 60.0 / 76.0 + 2.2, together);

    check(all_finite(out) && peak(out) < 0.7f, "Render: sin NaN ni saturacion", text("pico %.1f dBFS; ", db(peak(out))) + marks);
    check_no_clicks(out, "  sin clicks");
    check(write_wav(wav_path, out), "WAV: el clarinete soplado", wav_path);
}

// --- Gotas sueltas: pulsar (Slice 20a) ----------------------------------------------------------

constexpr Instrument kPlucked[] = {Instrument::Harp, Instrument::Celesta};

// Un toque de `beats`, quieto.
BowStroke tap(double start, float height, float pressure, Tone tone = Tone::Middle, double beats = 0.05, float pan = 0.0f) {
    BowStroke stroke;
    stroke.start_beat = start;
    stroke.tone = tone;
    stroke.add({0.0f, height, pressure, pan});
    if (beats > 0.0) stroke.add({static_cast<float>(beats), height, pressure, pan});
    return stroke;
}

// Un arrastre en línea recta.
BowStroke sweep_of(double start, double beats, float from, float to, float pressure, Tone tone = Tone::Middle, float pan_from = 0.0f, float pan_to = 0.0f) {
    BowStroke stroke = tap(start, from, pressure, tone, 0.0, pan_from);
    stroke.add({static_cast<float>(beats), to, pressure, pan_to});
    return stroke;
}

std::string notes_text(const std::vector<Pluck>& notes) {
    std::string out;
    for (const Pluck& note : notes) {
        if (out.size() < 160) out += text("%d@%.3f ", note.midi, note.at);
    }
    return out;
}

// Todas las cuerdas de un acorde entre dos alturas, tocándolas una a una.
std::vector<int> strings_of(const Chord& chord, Tone tone, Instrument instrument) {
    std::vector<int> strings;
    const PitchRange range = gesture_range(instrument);
    for (int midi = range.low; midi <= range.high; ++midi) {
        if (bow_allows(chord, tone, instrument, midi)) strings.push_back(midi);
    }
    return strings;
}

// Un solo acorde, La menor, para siempre; a 60 BPM un beat es un segundo.
HarmonyEngine one_chord() {
    HarmonyEngine harmony;
    const ProgressionStep steps[] = {{HarmonyEngine::kAMinorProgression[0].chord, 64.0}};
    harmony.set_progression(steps, Mode::AMinor);
    return harmony;
}

void test_pluck_strings() {
    // Cada toque da la nota de su altura, la misma que daría el arco, en todos los acordes.
    int chords = 0, wrong = 0;
    for (const Scene& scene : test_scenes()) {
        for (double beat = 0.0; beat < scene.harmony.length_beats(); beat += 1.0) {
            ++chords;
            for (const Instrument instrument : kPlucked) {
                for (const Tone tone : kTones) {
                    for (int i = 0; i <= 40; ++i) {
                        const float height = static_cast<float>(i) / 40.0f;
                        const auto notes = list_plucks(tap(0.0, height, 0.5f, tone), instrument, scene.harmony, beat, 60.0);
                        wrong += notes.size() != 1 || notes[0].midi != bow_note(scene.harmony.chord_at(beat + kPluckAhead), tone, instrument, height, -1) || notes[0].at != 0.0;
                    }
                }
            }
        }
    }
    check(wrong == 0, "Toque: una sola nota, la de su altura y su color, en todos los acordes", text("%d acordes, %d mal", chords, wrong));

    // Un arrastre toca todas las cuerdas que cruza, una vez y en orden.
    const HarmonyEngine harmony = one_chord();
    const Chord& chord = harmony.chord_at(0.0);
    int missing = 0, close = 0, away = 0, total = 0;
    for (const Instrument instrument : kPlucked) {
        for (const Tone tone : kTones) {
            for (const bool up : {true, false}) {
                std::vector<int> all = strings_of(chord, tone, instrument), heard;
                if (!up) std::reverse(all.begin(), all.end());
                const auto notes = list_plucks(sweep_of(0.0, 2.5, up ? 0.0f : 1.0f, up ? 1.0f : 0.0f, 0.5f, tone), instrument, harmony, 0.0, 60.0);
                for (std::size_t i = 0; i < notes.size(); ++i) {
                    heard.push_back(notes[i].midi);
                    close += i > 0 && notes[i].at - notes[i - 1].at < 0.012 - 1.0e-9;
                    away += notes[i].at - notes[i].crossed > 0.012;
                }
                // La última del todo solo suena si el lápiz se pasa de la mitad: en el borde llega justo.
                missing += heard != all;
                total += static_cast<int>(heard.size());
            }
        }
    }
    check(missing == 0 && close == 0 && away == 0, "Arrastre: suena cada cuerda que cruza, en orden y en su momento", text("%d notas; %d barridos incompletos, %d apretadas, %d tarde", total, missing, close, away));

    // Un salto de lado a lado en 30 ms: abanico, sin amontonarse ni quedarse corto.
    for (const Instrument instrument : kPlucked) {
        const std::vector<int> all = strings_of(chord, Tone::Light, instrument);
        BowStroke jump = tap(0.0, 0.0f, 0.5f, Tone::Light, 0.1);
        jump.add({0.13f, 1.0f, 0.8f, 0.0f});
        jump.add({0.60f, 1.0f, 0.8f, 0.0f});
        BowStroke flick = jump; // Y levantando el lápiz al llegar
        flick.count = 3;
        const auto notes = list_plucks(jump, instrument, harmony, 0.0, 60.0), last = list_plucks(flick, instrument, harmony, 0.0, 60.0);
        bool climbs = notes.size() > 4 && notes.back().midi == all.back();
        double least = 1.0, latest = 0.0;
        for (std::size_t i = 1; i < notes.size(); ++i) {
            climbs &= notes[i].midi > notes[i - 1].midi;
            least = std::min(least, notes[i].at - notes[i - 1].at);
            latest = std::max(latest, notes[i].at - notes[i].crossed);
        }
        check(climbs && least >= 0.012 - 1.0e-9 && latest < 0.115 && notes.size() < all.size(), instrument == Instrument::Harp ? "Abanico: un salto suena cuerda a cuerda y llega a tiempo (arpa)" : "  y en la celesta",
              text("%zu de %zu cuerdas, a %.0f ms como poco y %.0f ms tarde como mucho", notes.size(), all.size(), 1000.0 * least, 1000.0 * latest));
        check(last.size() == notes.size() && last.back().midi == notes.back().midi, "  igual si el lapiz se levanta al llegar", text("%zu y %zu", last.size(), notes.size()));
    }

    // Anti-rebote. Una mano que tiembla en la frontera, a varias velocidades, y otra que va y viene de verdad.
    int extra = 0;
    for (const Instrument instrument : kPlucked) {
        for (const Tone tone : kTones) {
            const auto strings = strings_of(chord, tone, instrument);
            for (std::size_t i = 0; i + 1 < strings.size(); ++i) {
                const double edge = 0.5 * (strings[i] + strings[i + 1]), shake = 0.45 * std::min(1.0, 0.5 * (strings[i + 1] - strings[i]));
                for (const double hz : {3.0, 8.0, 12.0}) {
                    BowStroke stroke;
                    stroke.tone = tone;
                    for (int n = 0; n <= 100; ++n) stroke.add({n / 40.0f, height_on(instrument, edge + shake * std::sin(2.0 * std::numbers::pi * hz * n / 40.0 + 0.3)), 0.5f, 0.0f});
                    extra += static_cast<int>(list_plucks(stroke, instrument, harmony, 0.0, 60.0).size()) - 1;
                }
            }
        }
    }
    check(extra == 0, "Anti-rebote: el temblor en la frontera entre dos cuerdas no pulsa nada", text("%d de mas", extra));
    BowStroke trill;
    trill.tone = Tone::Middle;
    for (int n = 0; n <= 120; ++n) trill.add({n / 60.0f, height_on(Instrument::Harp, n % 2 ? 75.5 : 72.5), 0.5f, 0.0f}); // Cruza 60 veces por segundo
    std::map<int, double> struck;
    double soonest = 1.0;
    const auto trilled = list_plucks(trill, Instrument::Harp, harmony, 0.0, 60.0);
    for (const Pluck& note : trilled) {
        if (struck.contains(note.midi)) soonest = std::min(soonest, note.at - struck[note.midi]);
        struck[note.midi] = note.at;
    }
    check(trilled.size() > 2 && soonest >= 0.060 - 1.0e-9, "  y en un vaiven, la misma cuerda espera 60 ms", text("%.0f ms", 1000.0 * soonest));

    // Un toque corto que resbala al otro lado, en vivo y grabado.
    const float left = height_on(Instrument::Harp, 71.0), right = height_on(Instrument::Harp, 74.0);
    PluckHand hand;
    hand.begin(Instrument::Harp, Tone::Middle, {}, {0.0f, left, 0.1f, 0.0f}, chord);
    int crossings = 0;
    for (int i = 1; i < 19; ++i) crossings += hand.step(i / 1000.0, {0.0f, right, 0.4f, 0.0f}, chord).has_value();
    const Pluck struck_note = hand.strike(0.019, 0.4f);
    const BowStroke slip = sweep_of(0.0, 0.019, left, right, 0.4f);
    const auto slipped = list_plucks(slip, Instrument::Harp, harmony, 0.0, 60.0);
    check(crossings == 0 && struck_note.midi == 72 && slipped.size() == 1 && slipped[0].midi == 72, "  un toque corto junto a una frontera da una sola nota, la de donde se apoyo", notes_text(slipped));

    // En horizontal, nada más; tampoco al cambiar el acorde.
    const HarmonyEngine moving;
    BowStroke level = tap(0.0, 0.5f, 0.6f, Tone::Middle, 15.0);
    const auto flat = list_plucks(level, Instrument::Harp, moving, 0.0, 120.0);
    check(flat.size() == 1, "En horizontal: una nota, aunque pasen cuatro acordes por debajo", notes_text(flat));
    // Y un barrido que cruza un cambio de acorde sigue con las cuerdas nuevas.
    const auto across = list_plucks(sweep_of(2.0, 4.0, 0.2f, 0.8f, 0.6f), Instrument::Harp, moving, 2.0, 120.0);
    int foreign = 0;
    for (const Pluck& note : across) foreign += !chord_has(moving.chord_at(2.0 + 2.0 * note.at + kPluckAhead), note.midi);
    double widest = 0.0;
    for (std::size_t i = 1; i < across.size(); ++i) widest = std::max(widest, across[i].at - across[i - 1].at);
    check(across.size() == 8 && foreign == 0 && widest < 0.5, "Barrido entre dos acordes: cada nota, del que suena, y sin dejar un hueco en el cambio", notes_text(across));

    // La fuerza: del toque, lo más que se apriete; de un cruce, la de ese instante.
    const PluckFeel feel;
    BowStroke swell = sweep_of(0.0, 2.0, 0.2f, 0.8f, 0.1f);
    swell.points[1].pressure = 0.9f;
    const auto louder = list_plucks(swell, Instrument::Harp, harmony, 0.0, 60.0);
    double off = 0.0;
    for (const Pluck& note : louder) off = std::max<double>(off, std::abs(note.strength - feel.strength(0.1f + 0.4f * static_cast<float>(note.crossed))));
    check(louder.size() > 5 && off < 0.01 && feel.strength(0.0f) == 0.0f && feel.strength(1.0f) == 1.0f, "Fuerza: cada cruce, la presion de ese instante", text("%zu notas, se apartan %.3f", louder.size(), off));
    BowTake take;
    take.begin(60.0, 4.0, {0.5f, 0.02f, 0.0f, 0.0f}, feel.wait_s);
    take.add(4.008, {0.5f, 0.55f, 0.0f, 0.0f});
    take.add(4.016, {0.5f, 0.35f, 0.0f, 0.0f});
    take.add(4.200, {0.5f, 0.95f, 0.0f, 0.0f});
    take.finish();
    BowTake brief;
    brief.begin(60.0, 4.0, {0.5f, 0.3f, 0.0f, 0.0f}, feel.wait_s);
    brief.finish();
    check(std::abs(take.stroke().points[0].pressure - 0.55f) < 1.0e-6f && brief.stroke().count == 1 && brief.stroke().points[0].pressure == 0.3f, "Toma: el primer punto lleva la fuerza del toque, y un toque sin duracion vale",
          text("%.2f", take.stroke().points[0].pressure));

    // La goma calla las notas de su tramo y las demás no se mueven.
    BowStroke cut = sweep_of(0.0, 2.0, 0.0f, 1.0f, 0.5f);
    const auto whole = list_plucks(cut, Instrument::Harp, harmony, 0.0, 60.0);
    cut.phase_mask = 0xFF0000FFu;
    const auto kept = list_plucks(cut, Instrument::Harp, harmony, 0.0, 60.0);
    std::vector<int> expected, found;
    for (const Pluck& note : whole) {
        if (note.crossed < 0.5 || note.crossed >= 1.5) expected.push_back(note.midi);
    }
    for (const Pluck& note : kept) found.push_back(note.midi);
    check(found == expected && kept.size() < whole.size(), "Goma: calla solo las notas de su tramo", text("%zu de %zu", kept.size(), whole.size()));

    const float nan = std::numeric_limits<float>::quiet_NaN();
    BowStroke point = tap(0.0, 0.5f, 0.5f, Tone::Middle, 0.0), empty;
    check(!limit_bow(point) && limit_bow(point, true) && !limit_bow(empty, true) && limit_feel({nan, nan, nan, nan, nan, nan}).gap_s == feel.gap_s && limit_feel({-1.0, 0.0, 9.0, 9.0, 0.0f, 7.0f}).gap_s > 0.0,
          "Valores imposibles: acotados; un punto solo vale si se pulsa");
}

void test_pluck_ahead() {
    // Junto a un cambio de acorde, la nota ya es del nuevo; y ajustar el toque al pulso no la cambia nunca.
    const HarmonyEngine moving; // La menor, Fa, Re menor y Mi, cada 4 beats
    const auto first = [&](double beat) { return list_plucks(tap(beat, height_on(Instrument::Harp, 72), 0.5f), Instrument::Harp, moving, beat, 120.0)[0].midi; };
    check(first(7.8) == 72 && first(7.9) == 74 && first(8.0) == 74 && first(15.95) == 72, "Adelantarse: a menos de media semicorchea, la nota ya es del acorde nuevo", text("%d, %d, %d y, al dar la vuelta, %d", first(7.8), first(7.9), first(8.0), first(15.95)));
    int changed = 0, tried = 0;
    double moved = 0.0, left = 0.0;
    for (const Scene& scene : test_scenes()) {
        for (double beat = 0.013; beat < scene.harmony.length_beats(); beat += 0.037) {
            const double settled = settle_pluck(beat);
            moved = std::max(moved, std::abs(settled - beat));
            left = std::max(left, std::abs(settled - 0.25 * std::round(4.0 * beat) / 1.0));
            for (const Instrument instrument : kPlucked) {
                ++tried;
                changed += list_plucks(tap(beat, 0.55f, 0.5f), instrument, scene.harmony, beat, scene.bpm)[0].midi != list_plucks(tap(settled, 0.55f, 0.5f), instrument, scene.harmony, settled, scene.bpm)[0].midi;
            }
        }
    }
    check(changed == 0, "Pulso: el toque ajustado da la misma nota que en directo", text("%d de %d cambian", changed, tried));
    check(moved <= 0.75 * 0.125 + 1.0e-9 && left <= 0.25 * 0.125 + 1.0e-9 && std::abs(settle_pluck(2.1) - 2.025) < 1.0e-9 && settle_pluck(2.1, 0.0f) == 2.1 && settle_pluck(2.1, 1.0f) == 2.0,
          "Pulso: se corrigen tres cuartas partes del desvio", text("como mucho, %.3f beats; quedan %.3f", moved, left));
}

// Una capa de gotas sueltas sobre La menor, a 60 BPM y sin sala.
std::unique_ptr<Engine> make_pluck_engine(int role = 2, double beats = 64.0) {
    auto engine = std::make_unique<Engine>();
    engine->set_variation(false);
    engine->prepare(kSampleRate, 60.0);
    const ProgressionStep steps[] = {{HarmonyEngine::kAMinorProgression[0].chord, beats}};
    engine->harmony().set_progression(steps, Mode::AMinor);
    engine->modulation(0).reverb_send = 0.0f;
    engine->modulation(0).filter_cutoff = 1.0f;
    engine->set_layer(0, pluck_layer(role));
    engine->set_playing(true);
    return engine;
}

std::vector<float> play_plucks(const std::vector<BowStroke>& strokes, double seconds, int role = 2) {
    auto engine = make_pluck_engine(role);
    for (std::size_t i = 0; i < strokes.size(); ++i) engine->set_bow(i, 0, strokes[i]);
    return channel(render(*engine, static_cast<std::uint32_t>(seconds * kSampleRate), {512}), 0);
}

// Cuándo empieza a oírse algo tras un rato callado, en segundos.
std::vector<double> attacks_in(const std::vector<float>& x, double threshold = 1.0e-3) {
    std::vector<double> found;
    constexpr std::size_t kHop = 48;
    double before = 0.0;
    for (std::size_t i = 0; i + kHop <= x.size(); i += kHop) {
        float level = 0.0f;
        for (std::size_t n = i; n < i + kHop; ++n) level = std::max(level, std::abs(x[n]));
        if (level > threshold && level > 4.0 * before && (found.empty() || static_cast<double>(i) / kSampleRate - found.back() > 0.05)) found.push_back(static_cast<double>(i) / kSampleRate);
        before = std::max<double>(level, 0.97 * before); // La nota anterior, apagándose
    }
    return found;
}

std::string times_text(const std::vector<double>& times) {
    std::string out;
    for (const double t : times) out += text("%.3f ", t);
    return out;
}

// Lo que hace un lápiz en vivo, en bloques de 1 ms: se apoya en `down` y se levanta en `up`.
struct Touch {
    double down, up;
    std::function<BowPoint(double)> at; // Desde que se apoya
};

std::vector<float> play_touches(Engine& engine, const std::vector<Touch>& touches, double seconds, const std::function<void(Engine&, int ms)>& also = {}) {
    std::vector<float> out(2 * static_cast<std::size_t>(seconds * kSampleRate));
    for (int ms = 0; ms < static_cast<int>(seconds * 1000.0); ++ms) {
        for (std::size_t i = 0; i < touches.size(); ++i) {
            const int down = static_cast<int>(std::lround(1000.0 * touches[i].down)), up = static_cast<int>(std::lround(1000.0 * touches[i].up));
            if (ms < down || ms > up) continue;
            const BowPoint at = touches[i].at((ms - down) / 1000.0);
            engine.bow_hand().height = at.height;
            engine.bow_hand().pressure = at.pressure;
            engine.bow_hand().pan = at.pan;
            if (ms == down) engine.lower_bow(i, 0, Tone::Middle);
            if (ms == up) engine.lift_bow(at.pressure);
        }
        if (also) also(engine, ms);
        engine.process(out.data() + 96 * static_cast<std::size_t>(ms), 48);
    }
    return channel(out, 0);
}

void test_pluck_audio(const std::string& folder) {
    (void)folder;
    for (const int role : {2, 4}) {
        const Instrument instrument = role_layer(role).instrument;
        const char* const name = role == 2 ? "arpa" : "celesta";
        const auto at = [&](int midi) { return height_on(instrument, midi); };
        const int low = role == 2 ? 57 : 72, high = low + (role == 2 ? 15 : 12);

        // Resuena sola, aunque el toque dure 20 ms.
        const auto ring = play_plucks({tap(0.5, at(low), 0.6f, Tone::Middle, 0.02)}, 4.0, role);
        const auto begun = attacks_in(ring);
        check(begun.size() == 1 && std::abs(begun[0] - 0.5) < 0.004 && db(rms(ring, 1.4, 1.6) / rms(ring, 0.5, 0.7)) > -26.0, text("Resonancia: un toque de 20 ms sigue sonando (%s)", name).c_str(),
              times_text(begun) + text("; un segundo despues, %.1f dB", db(rms(ring, 1.4, 1.6) / rms(ring, 0.5, 0.7))));

        // La fuerza es de la nota: volumen y brillo.
        std::vector<double> levels, shines;
        for (const float pressure : {0.0f, 0.1f, 0.3f, 0.6f, 1.0f}) {
            const auto note = play_plucks({tap(0.1, at(low), pressure)}, 0.8, role);
            levels.push_back(fast_max(note));
            shines.push_back(partial_db(note, midi_hz(low) * (role == 2 ? 5.0 : 4.0), 0.11) - partial_db(note, midi_hz(low), 0.11));
        }
        bool grows = true;
        for (std::size_t i = 1; i < levels.size(); ++i) grows &= levels[i] > levels[i - 1] + 1.0;
        check(grows && levels.back() - levels.front() > 14.0 && levels.back() - levels.front() < 26.0, text("Fuerza: de rozar a apretar, siempre mas (%s)", name).c_str(),
              text("%.1f, %.1f, %.1f, %.1f y %.1f dB(A)", levels[0], levels[1], levels[2], levels[3], levels[4]));
        check(shines.back() > shines[1] + 2.0, "  y mas brillante", text("%+.1f dB del roce al golpe", shines.back() - shines[1]));

        // Junto a su propio bucle: una gota a media fuerza no se queda corta ni tapa.
        auto loop = std::make_unique<Engine>();
        loop->set_variation(false);
        loop->prepare(kSampleRate, 60.0);
        loop->modulation(0).reverb_send = 0.0f;
        loop->modulation(0).filter_cutoff = 1.0f;
        loop->set_layer(0, single_note(instrument, low));
        loop->set_playing(true);
        const auto looped = channel(render(*loop, 48000, {512}), 0);
        const double usual = fast_max(looped), snap = worst_click(looped, kSampleRate).ratio, own = worst_click(play_plucks({tap(0.0, at(low), 0.5f)}, 1.0, role), kSampleRate).ratio;
        check(own < 1.3 * snap + 0.2, text("Ataque: el de su instrumento, sin clicks (%s)", name).c_str(), text("ratio %.2f; en su bucle, %.2f", own, snap));
        check(std::abs(levels[2] - usual) < 6.0, "  a su nivel de siempre con la presion normal", text("%+.1f dB(A) con presion 0,3 y %+.1f con 0,6", levels[2] - usual, levels[3] - usual));

        // Un arrastre lento: se oye cada cuerda de la lista cuando toca.
        const BowStroke drag = sweep_of(0.2, 2.4, at(low), at(high), 0.5f);
        const auto notes = list_plucks(drag, instrument, one_chord(), 0.2, 60.0);
        const auto dragged = play_plucks({drag}, 3.2, role);
        double worst = 99.0;
        for (std::size_t i = 1; i < notes.size(); ++i) {
            const double hz = midi_hz(notes[i].midi), t = 0.2 + notes[i].at;
            worst = std::min(worst, partial_db(dragged, hz, t + 0.005, 0.12) - partial_db(dragged, hz, t - 0.125, 0.12));
        }
        check(notes.size() >= 4 && worst > 6.0, "Arrastre: el motor toca cada nota de la lista cuando toca", text("%zu notas; la que menos destaca, %.0f dB", notes.size(), worst));

        // Un acorde ajeno la apaga con la mano; uno al que pertenece, no.
        const auto over = [&](int midi, std::size_t second) {
            auto engine = std::make_unique<Engine>();
            engine->set_variation(false);
            engine->prepare(kSampleRate, 60.0);
            const ProgressionStep steps[] = {{HarmonyEngine::kAMinorProgression[0].chord, 1.0}, {HarmonyEngine::kAMinorProgression[second].chord, 15.0}};
            engine->harmony().set_progression(steps, Mode::AMinor);
            engine->modulation(0).reverb_send = 0.0f;
            engine->set_layer(0, pluck_layer(role));
            engine->set_bow(0, 0, tap(0.5, at(midi), 0.6f));
            engine->set_playing(true);
            auto out = render(*engine, 2 * 48000, {512});
            check_no_clicks(out, "  sin clicks");
            return channel(out, 0);
        };
        const int common = low, foreign = role == 2 ? 64 : 76; // La y Mi: sobre Fa, la segunda es ajena
        const auto stays = over(common, 1), stops = over(foreign, 1), before = over(foreign, 0);
        check(db(rms(stops, 1.6, 1.9) / rms(before, 1.6, 1.9)) < -20.0 && db(rms(stops, 1.02, 1.06) / rms(before, 1.02, 1.06)) > -6.0 && rms(stays, 1.6, 1.9) > 0.0 && db(rms(stays, 1.6, 1.9) / rms(stays, 0.6, 0.9)) > -26.0,
              text("Cambio de acorde: apaga con suavidad lo que ya no es suyo (%s)", name).c_str(),
              text("a los 40 ms, %.1f dB; a los 0,6 s, %.1f; la que es del acorde, %.1f", db(rms(stops, 1.02, 1.06) / rms(before, 1.02, 1.06)), db(rms(stops, 1.6, 1.9) / rms(before, 1.6, 1.9)), db(rms(stays, 1.6, 1.9) / rms(stays, 0.6, 0.9))));
    }

    // En vivo: espera a la fuerza 20 ms, o a que se levante.
    {
        const auto pressing = [](double t) { return BowPoint{0.0f, height_on(Instrument::Harp, 69), static_cast<float>(std::min(0.7, 0.05 + 40.0 * t)), 0.0f}; };
        std::vector<double> heard;
        std::vector<float> out;
        for (const double up : {0.800, 0.508, 0.500}) {
            auto engine = make_pluck_engine();
            const auto alone = play_touches(*engine, {{0.500, up, pressing}}, 1.0);
            if (out.empty()) out = alone;
            for (const double t : attacks_in(alone, 1.0e-4)) heard.push_back(t);
        }
        check(heard.size() == 3 && std::abs(heard[0] - 0.520) < 0.003 && std::abs(heard[1] - 0.508) < 0.003 && std::abs(heard[2] - 0.500) < 0.003, "En vivo: la nota espera 20 ms a la fuerza, o a que se levante el lapiz", times_text(heard));
        auto calm = make_pluck_engine();
        const auto soft = play_touches(*calm, {{0.5, 0.8, [](double) { return BowPoint{0.0f, height_on(Instrument::Harp, 69), 0.05f, 0.0f}; }}}, 1.0);
        check(fast_max(out) > fast_max(soft) + 6.0, "  y sale con lo mas que se haya apretado en ese rato", text("%+.1f dB(A) sobre rozar", fast_max(out) - fast_max(soft)));
    }
    // En vivo, un salto que acaba al levantarse termina su abanico, también con otro toque encima. Y suena en pausa.
    {
        const auto jump = [](double t) { return BowPoint{0.0f, t < 0.03 ? 0.1f : 0.7f, 0.6f, 0.0f}; };
        const auto still = [](double) { return BowPoint{0.0f, 0.95f, 0.6f, 0.0f}; };
        int most = 0;
        const auto also = [&most](Engine& e, int ms) {
            if (ms == 0) e.set_playing(false);
            most = std::max(most, e.feedback().active_voices.load());
        };
        auto engine = make_pluck_engine();
        const auto out = play_touches(*engine, {{0.1, 0.132, jump}, {0.150, 0.170, still}}, 1.0, also);
        const int top = bow_note(one_chord().chord_at(0.0), Tone::Middle, Instrument::Harp, 0.7f, -1);
        check(most > kMaxPlucksPerLayer && partial_db(out, midi_hz(top), 0.3) > -60.0 && engine->feedback().beat_position == 0.0, "En vivo: el abanico acaba aunque se levante el lapiz y llegue otro toque, y suena en pausa",
              text("%d voces a la vez, contando las que se apagan", most));
    }
    // Seis a la vez en la capa.
    {
        auto engine = make_pluck_engine();
        const auto strings = strings_of(one_chord().chord_at(0.0), Tone::Light, Instrument::Harp);
        for (std::size_t i = 0; i < 9; ++i) engine->set_bow(i, 0, tap(0.1 * static_cast<double>(i), height_on(Instrument::Harp, strings[i]), 0.6f, Tone::Light));
        render(*engine, 3 * 48000, {512}); // Que se apaguen las que ceden
        const int full = engine->feedback().active_voices;
        engine->clear_layer(0);
        const auto rest = render(*engine, 48000, {512});
        check(full == kMaxPlucksPerLayer && engine->feedback().active_voices == 0 && rms(channel(rest, 0), 0.5, 1.0) < 1.0e-6, "Capa: seis notas resonando como mucho, y al quitarla no queda nada", text("%d voces", full));
        check(!engine->set_bow(0, 0, tap(0.0, 0.5f, 0.5f)) && !engine->set_layer(1, pluck_layer(0)) && !engine->set_layer(1, pluck_layer(1)) && !engine->set_layer(1, pluck_layer(3)) && engine->set_layer(1, pluck_layer(4)),
              "  y solo de arpa o celesta");
    }

    // Una sesión de verdad: orquesta completa, arco, gotas en vivo y grabadas, pausas, tempo, escena y goma.
    const Scene embers = *own_scene(0), tide = *own_scene(3);
    const auto session = [&](const std::vector<std::uint32_t>& blocks, int* most = nullptr) {
        auto engine = make_breathing_engine(embers);
        return render(*engine, 20 * 48000, blocks, [&](Engine& e, std::uint32_t frame) {
            const std::uint32_t tick = frame / kGrid;
            const float t = static_cast<float>(frame) / static_cast<float>(kSampleRate);
            if (frame == 0) {
                for (std::size_t l = 0; l < kRoleCount; ++l) fx_layer(e, l, static_cast<int>(l), kEnsemblePans[l]);
                for (std::size_t l : {6u, 7u, 8u}) e.modulation(l).expression = 0.6f;
                e.set_layer(6, bow_layer(0));
                e.set_layer(7, pluck_layer(2));
                e.set_layer(8, pluck_layer(4));
                e.set_bow(0, 6, steady_bow(1.0, 5.0, 0.4f, 0.5f));
                for (std::size_t i = 1; i < 9; ++i) e.set_bow(i, 7 + i % 2, i < 5 ? tap(0.7 * static_cast<double>(i), 0.1f * static_cast<float>(i), 0.6f, kTones[i % 4], 0.05, 0.2f * static_cast<float>(i) - 0.8f)
                                                                                : sweep_of(static_cast<double>(i), 1.7, 0.1f, 0.9f, 0.5f, kTones[i % 4], -0.7f, 0.7f));
            }
            if (most && frame > 0) *most = std::max(*most, e.feedback().active_voices.load());
            e.bow_hand().height = 0.5f + 0.45f * std::sin(2.3f * t);
            e.bow_hand().pressure = 0.45f + 0.35f * std::sin(2.9f * t);
            e.bow_hand().pan = std::sin(0.8f * t);
            if (tick % 90 == 10 && tick < 1500) e.lower_bow(20 + tick / 90, tick % 180 == 10 ? 7 : 8, kTones[tick / 90 % 4]);
            if (tick % 90 == 50 && tick < 1500) e.lift_bow();
            if (tick % 90 == 51 && tick < 1500) e.set_bow(20 + tick / 90, tick % 180 == 51 ? 7 : 8, sweep_of(0.37 * (tick / 90), 0.4, 0.3f, 0.6f, 0.5f));
            if (tick == 300) e.set_playing(false);
            if (tick == 420) e.set_playing(true);
            if (tick == 800) e.set_bpm(90.0);
            if (tick == 900) e.set_scene(tide);
            if (tick == 1300) e.set_scene(embers);
            if (tick == 1600) e.set_bow_mask(6, 0xFFFF0000u);
            if (tick == 1650) e.clear_bow(7);
            if (tick == 1700) e.clear_layer(8);
        });
    };
    int most = 0;
    const auto reference = session({512}, &most);
    check(all_finite(reference) && peak(reference) < 0.98f && most <= static_cast<int>(Engine::kMaxVoices), "Conjunto: con toda la orquesta, sin NaN ni clipping y dentro de las 24", text("pico %.1f dBFS, %d voces", db(peak(reference)), most));
    check_no_clicks(reference, "  sin clicks en pausas, tempo, escenas ni altas y bajas");
    check(session({64}) == reference && session({1, 37, 211, 480, 7, 128}) == reference, "  identico bit a bit con bloques de 64, 512 e irregulares");
}

// Lo que cuestan 128 sitios con las 12 capas llenas, y el peor rato: todos los trazos cruzando cuerdas a la vez.
void test_pluck_cost() {
    const auto cost = [](int strokes, bool crowded) {
        auto engine = make_breathing_engine(*own_scene(0));
        for (std::size_t l = 0; l < 12; ++l) fx_layer(*engine, l, static_cast<int>(l % 5), 0.0f);
        if (strokes > 0) {
            engine->set_layer(10, pluck_layer(2));
            engine->set_layer(11, pluck_layer(4));
        }
        std::vector<float> block(1024);
        for (int i = 0; i < 20; ++i) engine->process(block.data(), 512); // Que acabe el fundido
        for (int i = 0; i < strokes; ++i) engine->set_bow(static_cast<std::size_t>(i), 10 + static_cast<std::size_t>(i % 2), crowded ? sweep_of(1.0 + 0.01 * i, 14.0, 0.0f, 1.0f, 0.5f) : tap(0.12 * i, 0.5f, 0.5f));
        double worst = 0.0, whole = 0.0;
        constexpr int kBlocks = 8 * 48000 / 512;
        for (int i = 0; i < kBlocks; ++i) {
            const auto start = std::chrono::steady_clock::now();
            engine->process(block.data(), 512);
            const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
            worst = std::max(worst, ms);
            whole += ms;
        }
        return std::array{whole / 8.0, worst};
    };
    const auto none = cost(0, false), taps = cost(128, false), all = cost(128, true);
    std::printf("[INFO] 12 capas: %.1f ms de CPU por segundo; con 128 toques, %.1f; con 128 barridos a la vez, %.1f (peor bloque de 10,7 ms: %.2f, %.2f y %.2f ms)\n", none[0], taps[0], all[0], none[1], taps[1], all[1]);
}

void test_pluck_pulse() {
    // Vuelve en su beat, ya ajustado, y lo recién tocado no suena dos veces: ni pronto ni tarde, en cualquier sitio del pulso.
    int doubled = 0, lost = 0, tried = 0;
    std::string worst;
    for (int i = 0; i < 24; ++i) {
        const double down = 1.0 + 0.0125 * i, held = i % 3 == 0 ? 0.004 : 0.055; // El pulso va cada 0,25
        const auto still = [](double) { return BowPoint{0.0f, 0.5f, 0.6f, 0.0f}; };
        auto engine = make_pluck_engine(2, 4.0);
        const int up = static_cast<int>(std::lround(1000.0 * (down + held)));
        const auto out = play_touches(*engine, {{down, down + held, still}}, 18.0, [&](Engine& e, int ms) {
            if (ms == up + 1 + i % 17) e.set_bow(0, 0, tap(settle_pluck(down), 0.5f, 0.6f)); // La interfaz tarda hasta un fotograma
        });
        const auto heard = attacks_in(out);
        const double live = down + std::min(held, 0.020), back = 16.0 + settle_pluck(down);
        ++tried;
        doubled += heard.size() > 2;
        lost += heard.size() < 2 || std::abs(heard[0] - live) > 0.004 || std::abs(heard[1] - back) > 0.004;
        if ((heard.size() != 2 || std::abs(heard.back() - back) > 0.004) && worst.empty()) worst = text("tocado en %.4f: ", down) + times_text(heard);
    }
    check(doubled == 0 && lost == 0, "Pulso: lo tocado suena una vez en directo y vuelve ajustado en la vuelta siguiente", text("%d sitios, %d dobles, %d perdidos; ", tried, doubled, lost) + worst);

    // En pausa queda en el beat del reloj, sin ajustar. Varios toques hacen un acorde, que suena al dar a Play y en cada vuelta.
    {
        auto engine = make_pluck_engine(2, 4.0);
        const auto still = [](double) { return BowPoint{0.0f, 0.5f, 0.6f, 0.0f}; };
        double beat = 0.0;
        int together = 0;
        const auto out = play_touches(*engine, {{2.0, 2.06, still}}, 23.0, [&](Engine& e, int ms) {
            if (ms == 1313) e.set_playing(false);
            if (ms == 1400) beat = e.feedback().scene_beat;
            if (ms == 2062) e.set_bow(0, 0, tap(beat, 0.5f, 0.6f));
            if (ms == 2300) e.set_bow(1, 0, tap(beat, 0.2f, 0.6f)); // Otro toque, ya soltado
            if (ms == 2400) e.set_bow(2, 0, tap(beat, 0.3f, 0.6f));
            if (ms == 5000) e.set_playing(true);
            if (ms == 8000) together = e.feedback().active_voices;
        });
        const auto heard = attacks_in(out);
        check(heard.size() == 3 && std::abs(heard[0] - 2.02) < 0.004 && std::abs(heard[1] - 5.0) < 0.004 && std::abs(heard[2] - 21.0) < 0.004 && together == 3 && std::abs(beat - 1.313) < 0.002,
              "Pausa: suena al tocar y queda en el beat parado; al dar a Play, en el acto, y todos juntos", times_text(heard) + text("; %d voces, beat %.3f", together, beat));
    }

    // Una melodía de cuatro compases hecha a toques no se amontona en uno: cada nota vuelve en el suyo.
    {
        auto engine = make_pluck_engine(4, 8.0);
        const std::vector<double> kMelody{0.5, 3.0, 5.5, 8.0, 10.75, 13.5};
        for (std::size_t i = 0; i < kMelody.size(); ++i) engine->set_bow(i, 0, tap(kMelody[i], 0.3f + 0.1f * static_cast<float>(i), 0.6f, Tone::Light));
        const auto heard = attacks_in(channel(render(*engine, 31 * 48000, {512}), 0));
        bool right = heard.size() == 2 * kMelody.size();
        for (std::size_t i = 0; right && i < heard.size(); ++i) right = std::abs(heard[i] - kMelody[i % kMelody.size()] - (i < kMelody.size() ? 0.0 : 16.0)) < 0.004;
        check(right, "Vueltas: una melodia de cuatro compases a toques vuelve entera, nota a nota", times_text(heard));
    }

    // Poner un gesto a mitad (deshacer, abrir): lo ya pasado no suena de golpe; lo que falta por cruzar, sí.
    {
        auto engine = make_pluck_engine(2, 8.0);
        const BowStroke drag = sweep_of(1.0, 4.0, height_on(Instrument::Harp, 57), height_on(Instrument::Harp, 81), 0.6f);
        int before = 0, after = 0;
        const auto out = channel(render(*engine, 6 * 48000, {512}, [&](Engine& e, std::uint32_t frame) {
            if (frame == 282 * kGrid) e.set_bow(0, 0, drag); // A los 3 s
            if (frame == 290 * kGrid) before = e.feedback().active_voices;
            if (frame == 460 * kGrid) after = e.feedback().active_voices;
        }), 0);
        check(before == 0 && after >= 3, "A mitad de un arrastre: solo suenan las cuerdas que faltan por cruzar", text("%d voces al ponerlo y %d despues", before, after));
        (void)out;
    }

    // A A B B: suena en las dos.
    std::string error;
    const Scene suite = *arrange_scene(suite_spec({}), error);
    const double section = suite.harmony.section_length(0) * 60.0 / suite.bpm;
    for (const int which : {0, 1}) {
        auto engine = std::make_unique<Engine>();
        engine->prepare();
        engine->set_scene(suite);
        engine->modulation(0).reverb_send = 0.0f;
        engine->set_layer(0, pluck_layer(4));
        BowStroke stroke = tap(2.0, 0.4f, 0.7f, Tone::Light);
        stroke.section = which;
        engine->set_bow(0, 0, stroke);
        engine->set_playing(true);
        const auto heard = attacks_in(channel(render(*engine, static_cast<std::uint32_t>(4.0 * section * kSampleRate), {512}), 0));
        const double pulse = 60.0 / suite.bpm;
        bool right = heard.size() == static_cast<std::size_t>(std::lround(0.25 * section / pulse)); // 4 secciones, uno cada 4 compases
        for (std::size_t i = 0; right && i < heard.size(); ++i) right = std::abs(heard[i] - (16.0 * static_cast<double>(i) + 2.0) * pulse) < 0.005;
        check(right, which == 0 ? "Vueltas: el de la A, cada cuatro compases, tambien en la B" : "  y el de la B, igual", times_text(heard));
    }

    // La cinta: suena como se tocó y vuelve ajustado, igual que en directo. Los pasos de quien repite no se notan.
    const Scene scene = *own_scene(1); // 96 BPM, 16 beats
    const double turn = scene.harmony.length_beats(), beat = 60.0 / scene.bpm;
    ScoreRecorder recorder(3);
    recorder.set_scene(scene);
    recorder.add_layer(0, pluck_layer(4), 0.0f); // La celesta se apaga antes: así se ve cada ataque
    recorder.modulation(0)->reverb_send = 0.0f;
    const double touches[] = {1.43, 3.44};
    std::array<double, 2> down{};
    std::size_t next = 0;
    bool holding = false, taken = true;
    while (recorder.beat() < 2.0 * turn) {
        if (holding) {
            taken &= recorder.set_bow(next, 0, tap(settle_pluck(down[next]), 0.5f, 0.6f, Tone::Middle, 0.0));
            holding = false;
            ++next;
        } else if (next < std::size(touches) && recorder.beat() >= touches[next]) {
            down[next] = recorder.beat();
            taken &= recorder.lower_bow(next, 0);
            holding = true;
        }
        recorder.advance(1.0 / 30.0);
    }
    recorder.finish(2.0 * turn);
    const auto tape = play_score(recorder.score(), {512});
    const auto heard = attacks_in(channel(tape, 0));
    std::vector<double> expected;
    for (const double at : down) {
        expected.push_back(at);
        for (double again = settle_pluck(at) + 16.0; again < 2.0 * turn; again += 16.0) expected.push_back(again);
    }
    std::sort(expected.begin(), expected.end());
    bool placed = heard.size() == expected.size();
    for (std::size_t i = 0; placed && i < heard.size(); ++i) placed = std::abs(heard[i] - expected[i] * beat) < 0.005;
    check(taken && placed, "Partitura: suena como se toco, vuelve ajustado, y ni un toque sin duracion se pierde", times_text(heard));
    check(tape == play_score(recorder.score(), {64}) && tape == play_score(recorder.score(), {1, 37, 211, 480, 7, 128}), "  identica bit a bit con bloques de 64, 512 e irregulares");
    check_no_clicks(tape, "  sin clicks");
}

// Para escuchar: 1) y 2) toques de flojo a fuerte, arpa y celesta; 3) barridos; 4) notas adelantadas y apagado al cambiar el
// acorde; 5) la misma melodía torpe sobre la orquesta, sin ajustar, ajustada tres cuartos y del todo.
void render_plucks(const std::string& wav_path) {
    std::vector<float> out;
    std::string marks;
    std::vector<BowStroke> strokes; // Los del capítulo
    const auto chapter = [&](const char* name, double seconds, double bpm, const std::function<void(Engine&)>& setup, const Automation& moves = {}) {
        marks += text("; %s %.1f s ", name, static_cast<double>(out.size()) / 2.0 / kSampleRate);
        auto engine = std::make_unique<Engine>();
        engine->set_variation(true, 7);
        engine->prepare(kSampleRate, bpm);
        strokes.clear();
        setup(*engine);
        engine->set_playing(true);
        auto part = render(*engine, static_cast<std::uint32_t>(seconds * kSampleRate), {512}, [&](Engine& e, std::uint32_t frame) {
            play_once(e, strokes);
            if (moves) moves(e, frame);
        });
        const std::size_t fade = 2 * 12000; // Lo que aún resuene no se corta en seco
        for (std::size_t i = 0; i < fade; ++i) part[part.size() - 1 - i] *= static_cast<float>(i / 2) / 12000.0f;
        marks += text("(%.1f dBFS) ", db(peak(part)));
        out.insert(out.end(), part.begin(), part.end());
    };
    const auto add_layer = [](Engine& engine, std::size_t layer, int role) { // Los valores de reposo de role_sound.gd
        engine.modulation(layer).filter_cutoff = role == 2 ? 0.88f : 0.92f;
        engine.modulation(layer).reverb_send = 0.36f;
        engine.modulation(layer).expression = 0.7f;
        engine.set_layer(layer, pluck_layer(role));
    };
    const ProgressionStep still[] = {{HarmonyEngine::kAMinorProgression[0].chord, 64.0}};
    for (const int role : {2, 4}) {
        const Instrument instrument = role_layer(role).instrument;
        chapter(role == 2 ? "toques de arpa" : "toques de celesta", 7.5, 60.0, [&](Engine& engine) {
            engine.harmony().set_progression(still, Mode::AMinor);
            add_layer(engine, 0, role);
            constexpr float kPressures[] = {0.04f, 0.10f, 0.20f, 0.35f, 0.55f, 0.75f, 0.95f};
            for (std::size_t i = 0; i < std::size(kPressures); ++i) strokes.push_back(tap(0.2 + 0.7 * static_cast<double>(i), height_on(instrument, role == 2 ? 69 : 81), kPressures[i]));
            constexpr int kSteps[] = {0, 3, 7, 12, 7, 3, 0};
            for (std::size_t i = 0; i < std::size(kSteps); ++i) strokes.push_back(tap(5.2 + 0.18 * static_cast<double>(i), height_on(instrument, (role == 2 ? 69 : 81) + kSteps[i]), 0.35f + 0.06f * static_cast<float>(i % 4)));
        });
    }
    // Un arpegio lento de ida y vuelta, un barrido de un segundo que crece, uno de 0,3 s y un latigazo de 60 ms.
    const auto sweeps = [&](int role, Tone tone) {
        return [&, role, tone](Engine& engine) {
            engine.harmony().set_progression(still, Mode::AMinor);
            add_layer(engine, 0, role);
            BowStroke slow = sweep_of(0.2, 1.8, 0.15f, 0.75f, 0.25f, tone, -0.6f, 0.6f);
            slow.add({3.4f, 0.15f, 0.35f, -0.6f});
            BowStroke grows = sweep_of(4.4, 1.0, 0.05f, 0.95f, 0.10f, tone, -0.7f, 0.7f);
            grows.points[1].pressure = 0.85f;
            strokes.push_back(slow);
            strokes.push_back(grows);
            strokes.push_back(sweep_of(6.6, 0.3, 0.95f, 0.1f, 0.5f, tone, 0.7f, -0.7f));
            strokes.push_back(sweep_of(8.0, 0.06, 0.05f, 0.95f, 0.6f, tone, -0.7f, 0.7f));
        };
    };
    chapter("barridos de arpa, cuerpo", 10.0, 60.0, sweeps(2, Tone::Middle));
    chapter("barridos de arpa, luces", 10.0, 60.0, sweeps(2, Tone::Light));
    chapter("barridos de celesta, luces", 10.0, 60.0, sweeps(4, Tone::Light));
    // Sobre la viola: en cada cambio de acorde, un toque algo adelantado; antes, dos notas largas que el acorde nuevo apaga o no.
    chapter("adelantarse y apagar", 17.0, 60.0, [&](Engine& engine) {
        engine.modulation(1).expression = 0.40f;
        engine.modulation(1).filter_cutoff = 0.45f;
        engine.set_layer(1, role_layer(1));
        add_layer(engine, 0, 2);
        for (std::size_t i = 0; i < 4; ++i) {
            const double bar = 4.0 * static_cast<double>(i);
            strokes.push_back(tap(bar + 1.5, height_on(Instrument::Harp, 64), 0.5f));
            strokes.push_back(tap(bar + 2.0, height_on(Instrument::Harp, 69), 0.5f));
            strokes.push_back(tap(bar + 3.90, height_on(Instrument::Harp, 81), 0.6f));
        }
    });
    // Tocada a mano con hasta 50 ms de desvío.
    const Scene scene = *own_scene(1); // Alba, 96 BPM
    const auto melody = [&](const char* name, float pulse) {
        chapter(name, 16.0 * 60.0 / scene.bpm + 1.5, scene.bpm, [&](Engine& engine) {
            engine.set_scene(scene);
            fx_layer(engine, 1, 0, -0.1f);
            fx_layer(engine, 2, 1, 0.2f);
            fx_layer(engine, 3, 2, -0.4f);
            add_layer(engine, 0, 4);
            constexpr double kBeats[] = {0.05, 1.08, 1.44, 2.07, 3.56, 4.06, 5.42, 6.09, 7.43, 8.07, 9.06, 9.58, 10.05, 11.44, 12.08, 13.57, 14.06};
            constexpr float kHeights[] = {0.35f, 0.45f, 0.55f, 0.65f, 0.55f, 0.45f, 0.40f, 0.60f, 0.70f, 0.75f, 0.65f, 0.55f, 0.50f, 0.40f, 0.45f, 0.55f, 0.35f};
            for (std::size_t i = 0; i < std::size(kBeats); ++i) strokes.push_back(tap(settle_pluck(kBeats[i], pulse), kHeights[i], i % 3 == 0 ? 0.65f : 0.4f, Tone::Middle, 0.05, 0.3f));
        }, [&](Engine& engine, std::uint32_t frame) {
            if (frame == static_cast<std::uint32_t>(16.0 * 60.0 / scene.bpm * kSampleRate) / kGrid * kGrid - 4 * kGrid) engine.set_playing(false);
        });
    };
    melody("melodia sin ajustar", 0.0f);
    melody("ajustada tres cuartos", 0.75f);
    melody("ajustada del todo", 1.0f);

    check(all_finite(out) && peak(out) < 0.7f, "Render: sin NaN ni saturacion", text("pico %.1f dBFS", db(peak(out))));
    std::printf("[INFO] %s\n", marks.c_str());
    check(write_wav(wav_path, out), "WAV: gotas sueltas", wav_path);
}

// Para escuchar: una pieza A A B B con la orquesta. Se van sumando un arco de un compás, otro de dos, otro de cuatro y, al final,
// gotas de arpa y de celesta. Cada uno vuelve en su ciclo y sus notas siguen al acorde, también en la B.
// --- Apagar y encender (Slice 19d) ---------------------------------------------------

// Una capa entera: calla sin perder su sitio ni su cuenta.
void test_muted_layers() {
    const Scene embers = *own_scene(0), tide = *own_scene(3);
    const auto name = [](int role) { return kInstrumentNames[static_cast<std::size_t>(role_layer(role).instrument)]; };
    const auto dry = [](Engine& engine) {
        engine.modulation(0).reverb_send = 0.0f;
        engine.modulation(0).filter_cutoff = 1.0f;
        engine.modulation(0).expression = 0.55f;
    };

    const auto full = render(*make_breathing_engine(tide), 6 * 48000, {512}, ensemble_session);
    check(render(*make_breathing_engine(tide), 6 * 48000, {512}, [](Engine& e, std::uint32_t frame) {
              ensemble_session(e, frame);
              for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) e.set_layer_muted(l, false);
          }) == full, "Apagar: sin nada apagado es identico bit a bit");

    // En cualquier momento: calla, conserva las voces a cero y, al volver, se oye en el acto. También el clarinete que descansaba.
    for (int role = 0; role < kRoleCount; ++role) {
        const bool rings = role == 2 || role == 4;
        double loudest = 0.0, latest = 0.0, click = 0.0;
        bool kept = true;
        for (int moment = 0; moment < 10; ++moment) {
            auto engine = make_breathing_engine(embers, 11u + static_cast<std::uint32_t>(moment));
            dry(*engine);
            engine->set_layer(0, role_layer(role));
            const std::uint32_t off = static_cast<std::uint32_t>(150 + 71 * moment) * kGrid, on = off + 400 * kGrid;
            const auto both = render(*engine, on + 48000, {512}, [&](Engine& e, std::uint32_t frame) {
                if (frame == off) e.set_layer_muted(0, true);
                if (frame == on) {
                    kept &= rings || e.feedback().active_voices.load() == 0;
                    e.set_layer_muted(0, false);
                }
            });
            const auto x = channel(both, 0);
            const double at = static_cast<double>(on) / kSampleRate;
            loudest = std::max(loudest, rms(x, at - (rings ? 0.4 : 3.0), at) / rms(x, 0.0, static_cast<double>(off) / kSampleRate));
            double heard = at;
            while (heard < at + 0.9 && rms(x, heard, heard + 0.02) < 1.5e-3) heard += 0.01;
            latest = std::max(latest, heard - at);
            if (!rings) click = std::max(click, worst_click(x, kSampleRate).ratio);
        }
        check(kept && db(std::max(loudest, 1e-9)) < (rings ? -20.0 : -50.0) && latest < (rings ? 0.4 : 0.25) && click < kClickThreshold, "Apagar: calla entera y vuelve en el acto, sin clicks",
              text("%s: %.0f dB, vuelve en %.0f ms, ratio %.1f", name(role), db(std::max(loudest, 1e-9)), 1000.0 * latest, click));
    }

    // El reloj no se entera y la capa sigue por donde iría; la máscara de la goma es otra cosa.
    const auto run = [&](bool muted, const std::vector<std::uint32_t>& blocks) {
        auto engine = make_breathing_engine(embers);
        dry(*engine);
        engine->set_layer(0, role_layer(0));
        auto out = channel(render(*engine, 16 * 48000, blocks, [&](Engine& e, std::uint32_t frame) {
            if (frame == 94 * kGrid) e.set_phase_mask(0, 0xFFFFFF0Fu);
            if (muted && frame == 188 * kGrid) e.set_layer_muted(0, true);
            if (muted && frame == 750 * kGrid) e.set_layer_muted(0, false);
        }), 0);
        return std::pair(out, engine->feedback().beat_position.load());
    };
    const auto [whole, beat] = run(false, {512});
    const auto [back, same_beat] = run(true, {512});
    double apart = 0.0;
    for (double t = 10.0; t < 15.8; t += 0.25) {
        const double a = rms(whole, t, t + 0.25), b = rms(back, t, t + 0.25);
        if (std::max(a, b) > 2.0e-3) apart = std::max(apart, std::abs(db(a / std::max(b, 1e-6))));
    }
    check(beat == same_beat && back != whole && apart < 4.0, "Apagar: vuelve a donde iria, con lo borrado aun borrado y sin mover el reloj", text("hasta %.1f dB por cuarto de segundo", apart));
    check(run(true, {64}).first == back && run(true, {1, 37, 211, 480}).first == back, "  y no depende del tamano de bloque");

    // Nace apagada, también si espera a que se vaya la anterior; en pausa no se pierde nada, y a cero la máscara la libera igual.
    for (const int role : {0, 4}) {
        auto engine = make_breathing_engine(embers);
        dry(*engine);
        LayerConfig config = role_layer(role);
        config.muted = true;
        engine->set_layer(0, config);
        const float born = peak(render(*engine, 48000, {512}));
        engine->set_layer(0, role_layer(role));
        engine->set_layer_muted(0, true); // La que espera su sitio
        const float waiting = peak(render(*engine, 48000, {512}));
        engine->set_playing(false);
        render(*engine, 4800, {512});
        engine->set_layer_muted(0, false);
        const float paused = peak(render(*engine, 4800, {512}));
        engine->set_playing(true);
        const float on = peak(render(*engine, 24000, {512}));
        engine->set_layer_muted(0, true);
        engine->set_phase_mask(0, 0);
        render(*engine, 96000, {512});
        engine->set_layer(0, role_layer(role));
        check(born == 0.0f && waiting == 0.0f && paused == 0.0f && on > 0.01f && peak(render(*engine, 24000, {512})) > 0.002f, "Apagar: nace apagada, en pausa se guarda y su sitio se libera igual", name(role));
    }

    // Un papel escrito retoma su nota al encenderlo.
    std::string error;
    const auto spec = parse_scene(read_piece("chopin_op28_4.chroma-piece"), error);
    const auto piece = spec ? arrange_scene(*spec, error) : std::nullopt;
    if (!piece) return check(false, "Apagar: la pieza no se lee", error);
    const auto play = [&](bool muted) {
        auto engine = make_breathing_engine(*piece);
        dry(*engine);
        engine->set_layer(0, role_layer(0));
        return channel(render(*engine, 12 * 48000, {512}, [&](Engine& e, std::uint32_t frame) {
            if (muted && frame == 376 * kGrid) e.set_layer_muted(0, true);
            if (muted && frame == 658 * kGrid) e.set_layer_muted(0, false);
        }), 0);
    };
    const auto written = play(false), hushed = play(true);
    check(rms(hushed, 5.0, 7.0) < 0.003 * rms(written, 5.0, 7.0) && std::abs(db(rms(hushed, 7.5, 11.5) / rms(written, 7.5, 11.5))) < 1.5, "Apagar: un papel escrito calla y retoma su parte",
          text("%+.1f dB al volver", db(rms(hushed, 7.5, 11.5) / rms(written, 7.5, 11.5))));
}

// Un trazo de arco o una gota, sin tocar a los demás de su capa.
void test_muted_bows() {
    {
        auto engine = make_bow_engine();
        engine->set_bow(0, 0, steady_bow(0.0, 3.0, 0.5f, 0.6f)); // A 60 BPM: suena 3 s de cada 4
        bool sent = !engine->set_bow_muted(1, true) && !engine->set_bow_muted(kMaxBowStrokes, true);
        const auto both = render(*engine, 16 * 48000, {512}, [&](Engine& e, std::uint32_t frame) {
            if (frame == 94 * kGrid) sent &= e.set_bow_muted(0, true);   // En 1,0 s
            if (frame == 141 * kGrid) sent &= e.set_bow_muted(0, false); // En 1,5 s
            if (frame == 188 * kGrid) sent &= e.set_bow_muted(0, true);  // En 2,0 s, y así toda la vuelta siguiente
            if (frame == 797 * kGrid) sent &= e.set_bow_muted(0, false); // En 8,5 s, a mitad de la tercera
        });
        const auto spans = heard_spans(channel(both, 0));
        const auto near = [&](std::size_t i, double from, double to) { return std::abs(spans[i][0] - from) < 0.12 && std::abs(spans[i][1] - to) < 0.45; };
        check(sent && spans.size() == 4 && near(0, 0.0, 1.0) && near(1, 1.5, 2.0) && near(2, 8.5, 11.0) && near(3, 12.0, 15.0), "Apagar un arco: suelta la cuerda y vuelve en rampa o en su vuelta", spans_text(spans));
        check_no_clicks(both, "  sin clicks");
    }
    { // Los demás, como si no estuviera
        const auto pair = [](bool muted) {
            auto engine = make_bow_engine();
            engine->set_bow(0, 0, steady_bow(0.0, 3.0, height_of(45), 0.6f));
            BowStroke other = steady_bow(0.5, 3.0, height_of(57), 0.6f);
            other.muted = true;
            if (muted) engine->set_bow(1, 0, other);
            return render(*engine, 8 * 48000, {512});
        };
        check(pair(true) == pair(false), "  y uno que nace apagado no se nota en los otros");
    }
    { // Recién tocado a mano: apagarlo y encenderlo no lo repite antes de tiempo
        auto engine = make_bow_engine();
        engine->bow_hand().height = 0.5f;
        engine->bow_hand().pressure = 0.6f;
        engine->lower_bow(0, 0, Tone::Natural);
        const auto out = channel(render(*engine, 7 * 48000, {512}, [](Engine& e, std::uint32_t frame) {
            if (frame != 94 * kGrid) {
                if (frame == 141 * kGrid) e.set_bow_muted(0, true);
                if (frame == 188 * kGrid) e.set_bow_muted(0, false);
                return;
            }
            e.lift_bow();
            e.set_bow(0, 0, steady_bow(0.0, 1.0, 0.5f, 0.6f));
        }), 0);
        const auto spans = heard_spans(out);
        check(spans.size() == 2 && std::abs(spans[1][0] - 4.0) < 0.1, "  ni repite lo que se acaba de tocar", spans_text(spans));
    }
    // Una gota: lo que ya resuena se apaga solo, igual que si no hubiera más; al volver, en su beat.
    for (const int role : {2, 4}) {
        const auto play = [&](int what) {
            auto engine = make_pluck_engine(role);
            engine->set_bow(0, 0, tap(0.5, 0.4f, 0.7f));
            return channel(render(*engine, 34 * 48000, {512}, [&](Engine& e, std::uint32_t frame) {
                if (frame == 94 * kGrid && what == 1) e.set_bow_muted(0, true);
                if (frame == 94 * kGrid && what == 2) e.clear_bow(0);
                if (frame == 1875 * kGrid && what == 1) e.set_bow_muted(0, false); // En 20 s, pasada una vuelta
            }), 0);
        };
        const auto muted = play(1), gone = play(2);
        const auto attacks = attacks_in(muted);
        const bool same = std::equal(muted.begin(), muted.begin() + 20 * 48000, gone.begin());
        check(same && attacks.size() == 2 && std::abs(attacks[0] - 0.5) < 0.02 && std::abs(attacks[1] - 32.5) < 0.02, "Apagar una gota: resuena hasta el final, calla sus vueltas y vuelve en su beat",
              text("%s, %d notas", kInstrumentNames[static_cast<std::size_t>(role_layer(role).instrument)], static_cast<int>(attacks.size())));
    }
}

// La partitura: apagar y encender en marcha, lo que nace apagado y lo que se estaba dibujando.
void test_muted_score() {
    ScoreRecorder recorder(7);
    check(!recorder.set_muted(0, true) && !recorder.set_bow_muted(0, true), "Partitura: no apaga lo que no existe");
    recorder.set_scene(*own_scene(0)); // 120 BPM
    recorder.add_layer(0, role_layer(1), 0.0f);
    recorder.add_layer(1, bow_layer(0), 0.0f);
    bool sent = true;
    for (int step = 0; recorder.beat() < 32.0; ++step) {
        if (step == 90) sent &= recorder.set_muted(0, true);   // Beat 6
        if (step == 105) sent &= recorder.lower_bow(3, 1);     // Beat 7
        if (step == 120) sent &= recorder.set_bow(3, 1, steady_bow(7.0, 1.0, 0.5f, 0.7f)) && recorder.set_bow_muted(3, true);
        if (step == 330) sent &= recorder.set_bow_muted(3, false); // Beat 22: su vuelta, en el 23
        if (step == 420) sent &= recorder.set_muted(0, false); // Beat 28
        recorder.advance(1.0 / 30.0);
    }
    recorder.finish(32.0);
    Score score = recorder.score();
    for (ScoreEvent& event : score.events) {
        if (auto* add = std::get_if<ScoreEvent::AddLayer>(&event.action)) {
            LayerModulation still;
            still.reverb_send = 0.0f;
            still.expression = 0.6f;
            add->modulation = ModulationValues(still);
        }
    }
    const auto both = play_score(score, {512});
    const auto x = channel(both, 0);
    const double music = rms(x, 0.5, 2.8);
    check(sent && rms(x, 3.5, 3.9) > 0.1 * music && rms(x, 5.5, 11.3) < 0.003 * music && rms(x, 11.55, 11.95) > 0.1 * music && rms(x, 12.6, 13.4) < 0.003 * music && rms(x, 14.3, 15.9) > 0.3 * music,
          "Partitura: lo apagado calla en su sitio, y lo que se dibujaba se oye antes", text("%.0f dB apagado", db(std::max(rms(x, 5.5, 11.3), 1e-9) / music)));
    // Hasta la cola: seca del todo, allí solo quedan restos de 1e-38 que dependen de cómo se parta.
    const auto other = play_score(score, {1, 37, 211, 480, 7, 128});
    check(other.size() == both.size() && std::equal(both.begin(), both.begin() + 2 * 16 * 48000, other.begin()), "  identica bit a bit con bloques irregulares");
}

void render_loops(const std::string& wav_path) {
    std::string error;
    const Scene scene = *arrange_scene(suite_spec({}), error);
    const double beat = 60.0 / scene.bpm, whole = scene.harmony.length_beats();
    // Un arco que nace, crece y se apaga; `lean`, hacia dónde se mueve la altura.
    const auto swell = [](double start, double beats, int midi, float lean, float strength, float pan, Tone tone) {
        BowStroke stroke;
        stroke.start_beat = start;
        stroke.tone = tone;
        for (double t = 0.0; t <= beats; t += 0.05) {
            const double shape = std::min({1.0, t / 0.35, (beats - t) / 0.8});
            const float hand = 0.004f * static_cast<float>(std::sin(7.1 * t) + 0.6 * std::sin(17.3 * t + 1.0));
            stroke.add({static_cast<float>(t), height_of(midi) + lean * static_cast<float>(std::sin(std::numbers::pi * t / beats)) + hand, strength * static_cast<float>(std::max(0.0, shape) * (0.65 + 0.35 * std::sin(std::numbers::pi * t / beats))), pan});
        }
        return stroke;
    };
    struct Entry {
        double beat; // Cuándo se oye por primera vez
        std::size_t layer;
        BowStroke stroke;
    };
    const Instrument harp = Instrument::Harp, celesta = Instrument::Celesta;
    std::vector<Entry> entries{{0.0, 8, swell(1.0, 2.6, 45, 0.10f, 0.62f, -0.3f, Tone::Dark)},
                               {16.0, 8, swell(16.0, 6.5, 57, 0.18f, 0.58f, 0.35f, Tone::Middle)},
                               {32.0, 8, swell(34.0, 13.0, 52, 0.30f, 0.60f, 0.0f, Tone::Light)}};
    entries.push_back({whole, 9, sweep_of(3.0, 0.8, height_on(harp, 57), height_on(harp, 84), 0.4f, Tone::Middle, -0.5f, 0.4f)});
    for (const auto& [at, midi] : {std::pair{0.5, 84}, {1.75, 88}, {2.5, 81}}) entries.push_back({whole + 16.0, 10, tap(at, height_on(celesta, midi), 0.45f, Tone::Light, 0.05, 0.4f)});
    entries.push_back({whole + 16.0, 9, sweep_of(5.0, 5.5, height_on(harp, 72), height_on(harp, 52), 0.35f, Tone::Light, 0.4f, -0.4f)});

    const auto play = [&](const std::vector<std::uint32_t>& blocks) {
        auto engine = make_breathing_engine(scene);
        return render(*engine, static_cast<std::uint32_t>((2.0 * whole * beat + 3.0) * kSampleRate), blocks, [&](Engine& e, std::uint32_t frame) {
            if (frame == 0) {
                fx_layer(e, 1, 1, 0.25f);
                fx_layer(e, 2, 3, -0.2f);
                for (const std::size_t layer : {8, 9, 10}) { // Los valores de reposo de role_sound.gd
                    e.modulation(layer).filter_cutoff = layer == 8 ? 0.85f : 0.90f;
                    e.modulation(layer).reverb_send = 0.34f;
                    e.modulation(layer).expression = 0.7f;
                    e.set_layer(layer, layer == 8 ? bow_layer(0) : pluck_layer(layer == 9 ? 2 : 4));
                }
            }
            for (std::size_t i = 0; i < entries.size(); ++i) {
                const auto at = static_cast<std::uint32_t>(entries[i].beat * beat * kSampleRate) / kGrid * kGrid;
                if (frame == at) e.set_bow(i, entries[i].layer, entries[i].stroke);
            }
            if (frame == static_cast<std::uint32_t>(2.0 * whole * beat * kSampleRate) / kGrid * kGrid) e.set_playing(false);
        });
    };
    const auto out = play({512});
    check(all_finite(out) && peak(out) < 0.98f, "Render: sin NaN ni saturacion", text("pico %.1f dBFS; ", db(peak(out))) + text("una vuelta de la pieza, %.0f s", whole * beat));
    check(play({1, 37, 211, 480, 7, 128}) == out, "  identico bit a bit con bloques irregulares");
    check_no_clicks(out, "  sin clicks al volver cada gesto");
    check(write_wav(wav_path, out), "WAV: gestos en bucle de 1, 2 y 4 compases", wav_path);
}

int main(int argc, char** argv) {
#if defined(_MSC_VER) && defined(_DEBUG)
    _CrtSetAllocHook(crt_hook);
#endif
    const std::string wav_path = argc > 1 ? argv[1] : "test_viola.wav";

    // Control del contador de memoria.
    g_count_memory = true;
    delete std::make_unique<int>(1).release();
    g_count_memory = false;
    const int control_ops = g_memory_ops.exchange(0);

    const std::string group = argc > 2 ? argv[2] : "";
    if (group == "escena" || group == "minuto") { // Render de un archivo, sin más tests
        std::ifstream file(argc > 3 ? argv[3] : "", std::ios::binary);
        const std::string content{std::istreambuf_iterator<char>(file), {}};
        std::string error;
        const auto spec = parse_scene(content, error);
        const auto scene = spec ? arrange_scene(*spec, error) : std::nullopt;
        if (!scene) {
            std::printf("No se puede tocar: %s\n", error.c_str());
            return EXIT_FAILURE;
        }
        if (group == "minuto") {
            test_breath_rules(spec->name.c_str(), *scene, false);
            render_minute(spec->name.c_str(), *scene, kBreathSeed + 2, wav_path, 0, true);
        } else {
            if (scene->harmony.has_sections()) {
                check_parts((spec->name + ", A").c_str(), section_of(*spec, *scene, 0));
                check_parts((spec->name + ", B").c_str(), section_of(*spec, *scene, 1), true);
            } else {
                check_parts(spec->name.c_str(), *scene);
            }
            render_scene(spec->name.c_str(), *scene, wav_path);
        }
        return g_failures == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
    }
    const auto runs = [&](const char* name) { return group.empty() || group == name; };
    if (!runs("basico") && !runs("render") && !runs("transiciones") && !runs("voces") &&
        !runs("capas") && !runs("instrumentos") && !runs("volumen") && !runs("conjunto") &&
        !runs("lienzo") && !runs("escenas") && !runs("cambio") && !runs("escena1") && !runs("escena2") &&
        !runs("escena3") && !runs("escena4") && !runs("densa") &&
        !runs("respira") && !runs("tacto") && !runs("minuto0") && !runs("minuto3") &&
        !runs("gesto") && !runs("compas") && !runs("borrar") && !runs("contraste") && !runs("mezcla7") && !runs("actividad") && !runs("pedal") &&
        !runs("color") && !runs("acorde") && !runs("motivo") && !runs("mascara") && !runs("huecos") && !runs("herramientas") && !runs("slice11") &&
        !runs("agua") && !runs("eco") && !runs("brisa") && !runs("matices") && !runs("slice12") && !runs("espejo") && !runs("reflejo") && !runs("slice12b") &&
        !runs("secciones") && !runs("costuras") && !runs("suite") && !runs("slice13") &&
        !runs("sala") && !runs("mono") && !runs("ataque") && !runs("arco") &&
        !runs("niveles") && !runs("exportar") && !runs("partitura") && !runs("pieza") &&
        !runs("frotar") && !runs("arcos") && !runs("mano") && !runs("slice19a") && !runs("viola") && !runs("slice21a") && !runs("soplo") && !runs("sopladas") && !runs("slice21c") && !runs("pulsar") && !runs("pulso") && !runs("slice20a") && !runs("slice19c") && !runs("apagar")) {
        std::printf("Grupo desconocido: %s\n", group.c_str());
        return EXIT_FAILURE;
    }

    if (runs("basico")) {
        test_harmony();
        test_svf();
        test_tuning();
        test_bow();
        test_body();
        test_timing();
        test_tempo_change();
        test_bad_modulation();
    }
    if (runs("render")) {
        auto engine = make_viola_engine();
        const auto reference = render(*engine, kRenderFrames, {512}, sweep);
        check(all_finite(reference), "Senal: cero NaN/Inf en el render principal");
        const float p = peak(reference);
        check(p < 1.0f && p > 0.1f, "Senal: sin clipping y con nivel util",
              text("pico %.3f (%.1f dBFS)", p, 20.0 * std::log10(p)));
        // El limitador solo puede actuar tras una entrada mayor que su umbral, que
        // saldría sin atenuar. Un pico menor demuestra que no ha intervenido.
        check(p < 0.5f, "Master: una sola capa no activa el limitador");
        test_block_invariance(reference);
        test_clicks(reference);
        test_sweep_is_audible(reference);
        check_unchanged("test_viola", reference, 0x93c01a935d0b2474u);
        check(write_wav(wav_path, reference), "WAV: 8 s, estereo, 48 kHz, PCM de 16 bits", wav_path);
    }
    if (runs("transiciones")) test_transitions();
    if (runs("voces")) test_voice_limit();
    if (runs("capas")) {
        test_pan();
        test_layer_fx();
        test_join();
        test_live_layers();
        test_patterns();
        const auto slash = wav_path.find_last_of("/\\") + 1; // 0 si no hay carpeta
        test_full_canvas(wav_path.substr(0, slash) + "test_capas.wav");
    }
    if (runs("instrumentos")) {
        test_instrument_tuning();
        test_instrument_timbre();
        check_transitions<CelloVoice>("cello", 43, false);
        check_transitions<HarpVoice>("arpa", 64, true);
        check_transitions<ClarinetVoice>("clarinete", 72, false);
        check_transitions<CelestaVoice>("celesta", 82, true);
    }
    if (runs("volumen")) test_loudness();
    if (runs("conjunto")) {
        const std::string folder = wav_path.substr(0, wav_path.find_last_of("/\\") + 1);
        test_solo_renders(folder);
        test_ensemble(folder);
        test_mixed_layers();
    }
    if (runs("lienzo")) test_full_ensemble();
    if (runs("escenas")) {
        test_make_chord();
        test_arranger();
        test_scene_file();
    }
    const std::string folder = wav_path.substr(0, wav_path.find_last_of("/\\") + 1);
    if (runs("cambio")) test_scene_changes(folder);
    constexpr const char* kFiles[] = {"", "test_scene_alba.wav", "test_scene_bruma.wav", "test_scene_marea.wav", "test_scene_constelacion.wav"};
    for (int id = 1; id < kOwnSceneCount; ++id) {
        if (!runs(("escena" + std::to_string(id)).c_str())) continue;
        const Scene scene = *own_scene(id);
        render_scene(kOwnSceneNames[id], scene, folder + kFiles[id]);
        test_full_ensemble(&scene);
    }
    if (runs("densa")) {
        std::string error;
        const Scene scene = *arrange_scene(dense_scene(), error);
        test_full_ensemble(&scene);
    }

    if (runs("respira")) test_breath();
    if (runs("tacto")) test_breath_audio();
    if (runs("minuto0")) render_minute("Brasas", *own_scene(0), kBreathSeed, folder + "test_breath_brasas_60s.wav", 0xeb1f4739f6d4ab4au);
    if (runs("minuto3")) render_minute("Marea", *own_scene(3), kBreathSeed + 1, folder + "test_breath_marea_60s.wav", 0x64d186d405b171b8u);

    if (runs("gesto")) {
        test_gesture_limits();
        for (int id = 0; id < kOwnSceneCount; ++id) test_gesture_harmony(kOwnSceneNames[id], *own_scene(id), id == 0);
        std::string error;
        test_gesture_harmony("densa", *arrange_scene(dense_scene(), error), false);
    }
    if (runs("compas")) test_gesture_time_and_density();
    if (runs("actividad")) test_layer_levels();
    if (runs("pedal")) {
        for (int id = 0; id < kOwnSceneCount; ++id) test_held_rules(kOwnSceneNames[id], *own_scene(id));
        test_held_audio(folder);
    }
    if (runs("color")) test_colour_rules();
    if (runs("acorde")) test_voicing_rules();
    if (runs("motivo")) test_motif_rules();
    if (runs("mascara")) test_mask_rules();
    if (runs("huecos")) test_mask_audio();
    if (runs("herramientas")) test_tools_ensemble();
    if (runs("slice11")) render_tools(folder + "test_slice11_tools_and_mask.wav");
    if (runs("agua")) test_water_bus();
    if (runs("eco")) test_echo_bus();
    if (runs("brisa")) test_breeze_bus();
    if (runs("matices")) test_tints_in_engine();
    if (runs("slice12")) render_tints(folder + "test_slice12_fx.wav");
    if (runs("espejo")) test_spread();
    if (runs("reflejo")) {
        test_mirror_rules();
        test_mirror_audio();
    }
    if (runs("slice12b")) render_mirror(folder + "test_slice12b_mirror.wav");
    if (runs("secciones")) {
        test_section_harmony();
        test_section_arranger();
        test_section_file();
        test_scene_writing();
    }
    if (runs("costuras")) test_section_breath();
    if (runs("suite")) {
        test_section_audio();
        test_section_feedback();
    }
    if (runs("slice13")) {
        render_suite(folder + "test_slice13_suite.wav");
        render_suite_pedal(folder + "test_slice13_pedal.wav");
    }
    if (runs("sala")) test_room();
    if (runs("mono")) test_mono();
    if (runs("ataque")) test_onsets();
    if (runs("arco")) test_arc();
    if (runs("niveles")) test_instrument_levels();
    if (runs("exportar")) test_offline_render(folder);
    if (runs("partitura")) test_score_recorder();
    if (runs("pieza")) test_piece(folder);
    if (runs("frotar")) {
        test_bow_notes();
        test_bow_voice();
    }
    if (runs("arcos")) {
        test_bow_passes();
        test_bow_layer();
    }
    if (runs("mano")) {
        test_bow_take();
        test_bow_editing();
        test_bow_score(folder);
    }
    if (runs("slice19a")) render_bows(folder + "test_slice19a_arco.wav");
    if (runs("viola")) {
        test_viola_voice();
        test_viola_layer();
    }
    if (runs("slice21a")) render_viola_bows(folder + "test_slice21a_viola.wav");
    if (runs("soplo")) test_blown_voice();
    if (runs("sopladas")) test_blown_layer();
    if (runs("slice21c")) render_blown(folder + "test_slice21c_soplo.wav");
    if (runs("pulsar")) {
        test_pluck_strings();
        test_pluck_ahead();
        test_pluck_audio(folder);
        test_pluck_cost();
    }
    if (runs("pulso")) test_pluck_pulse();
    if (runs("slice20a")) render_plucks(folder + "test_slice20a_gotas.wav");
    if (runs("apagar")) {
        test_muted_layers();
        test_muted_bows();
        test_muted_score();
    }
    if (runs("slice19c")) render_loops(folder + "test_slice19c_bucle.wav");
    if (runs("borrar")) test_gesture_audio();
    // Los dos trazos de arpa del mismo color, primero por separado y luego a la vez.
    if (runs("contraste")) {
        const LayerGesture calm{-5, 0.5f, 0.15f}, lively{5, 2.0f, 0.90f};
        render_gestures("contraste", *own_scene(0), {{0, {}, 0.0, 32.0, 0.0f}, {2, calm, 0.0, 9.0, -0.4f}, {2, lively, 9.0, 32.0, 0.45f}, {2, calm, 17.0, 32.0, -0.4f}}, 35.0,
                        folder + "test_gesture_contrast.wav");
    }
    if (runs("mezcla7")) {
        render_gestures("conjunto", *own_scene(1), {{0, {0, 0.5f, 0.2f}, 0.0, 42.0, 0.0f}, {2, {-4, 0.5f, 0.3f}, 0.0, 42.0, -0.45f}, {1, {0, 0.5f, 0.4f}, 5.0, 42.0, -0.2f},
                                                   {3, {-3, 1.0f, 0.6f}, 10.0, 42.0, 0.2f}, {4, {4, 2.0f, 0.8f}, 15.0, 30.0, 0.6f}, {2, {5, 2.0f, 0.7f}, 20.0, 42.0, 0.5f},
                                                   {1, {5, 1.0f, 0.8f}, 25.0, 42.0, 0.35f}, {4, {-3, 0.5f, 0.5f}, 30.0, 42.0, -0.6f}}, 45.0,
                        folder + "test_gesture_ensemble.wav");
    }

    check(g_memory_ops == 0, "Memoria: cero asignaciones y liberaciones en process()",
          text("%d operaciones", g_memory_ops.load()));
    check(control_ops >= 2, "  control: el contador detecta new/delete", text("%d operaciones", control_ops));

    std::printf("\n%s (%d fallos)\n", g_failures == 0 ? "TODO CORRECTO" : "HAY FALLOS", g_failures);
    return g_failures == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}
