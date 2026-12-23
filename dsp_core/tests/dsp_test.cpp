// Verificación offline de dsp_core. Uso: dsp_test [salida.wav] [grupo]
// Grupos: basico, render, transiciones, voces, capas. Sin grupo se ejecutan todos.
//
// Los detectores (afinación, clicks, asignaciones) se prueban también con una
// señal defectuosa a propósito: un detector que nunca falla no demuestra nada.

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <complex>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <functional>
#include <limits>
#include <memory>
#include <new>
#include <numbers>
#include <string>
#include <vector>

#if defined(_MSC_VER) && defined(_DEBUG)
#include <crtdbg.h>
#endif

#include "chroma/demo_layers.h"
#include "chroma/engine.h"
#include "chroma/stroke_patterns.h"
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
    const auto [centre_l, centre_r] = levels(0.0f);
    const double reference = std::hypot(centre_l, centre_r);
    double worst = 0.0;
    for (const float pan : {-1.0f, -0.6f, -0.2f, 0.3f, 0.7f, 1.0f}) {
        const auto [l, r] = levels(pan);
        worst = std::max(worst, std::abs(db(std::hypot(l, r) / reference)));
    }
    const auto [left_l, left_r] = levels(-1.0f);
    const auto [right_l, right_r] = levels(1.0f);
    check(std::abs(db(centre_l / centre_r)) < 0.01 && worst < 0.05, "Paneo: potencia constante",
          text("desvio maximo %.3f dB", worst));
    check(left_r < 1.0e-4 * left_l && right_l < 1.0e-4 * right_r, "Paneo: los extremos quedan en un solo canal");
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

std::unique_ptr<Engine> make_empty_engine() {
    auto engine = std::make_unique<Engine>();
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
    check(write_wav(wav_path, out), "WAV: los cinco patrones, 28 s", wav_path);
}

} // namespace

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
    const auto runs = [&](const char* name) { return group.empty() || group == name; };
    if (!runs("basico") && !runs("render") && !runs("transiciones") && !runs("voces") &&
        !runs("capas")) {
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

    check(g_memory_ops == 0, "Memoria: cero asignaciones y liberaciones en process()",
          text("%d operaciones", g_memory_ops.load()));
    check(control_ops >= 2, "  control: el contador detecta new/delete", text("%d operaciones", control_ops));

    std::printf("\n%s (%d fallos)\n", g_failures == 0 ? "TODO CORRECTO" : "HAY FALLOS", g_failures);
    return g_failures == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}
