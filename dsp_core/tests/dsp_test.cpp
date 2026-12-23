// Verificación offline de dsp_core. Uso: dsp_test [salida.wav]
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

#include "chroma/engine.h"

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

LayerConfig viola_layer() {
    using enum NoteRef;
    LayerConfig layer;
    layer.pattern = MidiPattern(Mode::AMinor, 4.0);
    layer.pattern.add({0.0, 3.9, {ChordTone, 0, 0, 0}, 0.55f}); // Doble cuerda: pedal grave
    layer.pattern.add({0.0, 1.5, {ChordTone, 1, 1, 0}, 0.85f});
    layer.pattern.add({1.5, 0.5, {ScaleStep, 1, 1, 0}, 0.65f});
    layer.pattern.add({2.0, 1.0, {ChordTone, 0, 1, 0}, 0.80f});
    layer.pattern.add({3.0, 0.5, {ChordTone, 2, 0, 0}, 0.70f});
    layer.pattern.add({3.5, 0.5, {ScaleStep, 5, 0, 0}, 0.65f});
    return layer;
}

std::unique_ptr<Engine> make_viola_engine(double sample_rate = kSampleRate) {
    auto engine = std::make_unique<Engine>();
    engine->prepare(sample_rate, 120.0);
    engine->set_layer(0, viola_layer());
    engine->set_playing(true);
    return engine;
}

// Barrido 0 -> 1 -> 0 durante los 8 segundos.
void sweep(Engine& engine, std::uint32_t frame) {
    const float t = static_cast<float>(frame) / static_cast<float>(kRenderFrames);
    const float value = 1.0f - std::abs(2.0f * t - 1.0f);
    engine.modulation(0).filter_cutoff = value;
    engine.modulation(0).reverb_send = value;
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
// comparado con la mediana de las 10 ventanas anteriores y de las 10 siguientes.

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
        const double ratio = peaks[i] / std::max({before, after, 1.0e-3});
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

std::vector<float> render_voice(int midi, double sr, float vibrato_cents) {
    BowedStringPreset preset = kViola;
    preset.vibrato_cents = vibrato_cents;
    BowedStringVoice voice;
    voice.prepare(sr);
    voice.start(preset, midi, 0.8f, static_cast<std::uint64_t>(10 * sr), 1);
    std::vector<float> out(static_cast<std::size_t>(sr));
    voice.render_add(out.data(), static_cast<std::uint32_t>(out.size()));
    return {out.begin() + static_cast<std::ptrdiff_t>(0.4 * sr), out.end()};
}

void test_tuning() {
    double worst = 0.0;
    for (double sr : {44100.0, 48000.0, 96000.0}) {
        for (int midi = kViola.lowest_midi; midi <= kViola.highest_midi; midi += 4) {
            const double error = cents(measure_hz(render_voice(midi, sr, 0.0f), sr), midi_hz(midi));
            if (std::abs(error) > std::abs(worst)) worst = error;
        }
    }
    check(std::abs(worst) < 1.0, "Afinacion: Do3-Mi6 a 44.1, 48 y 96 kHz",
          text("peor error %+.3f cents (limite 1)", worst));

    // Control: la misma voz medida contra una referencia desafinada 5 cents.
    const double control = cents(measure_hz(render_voice(60, kSampleRate, 0.0f), kSampleRate), midi_hz(60.05));
    check(std::abs(control + 5.0) < 1.0, "  control: el detector mide un desvio de 5 cents",
          text("%+.3f cents", control));

    // Cadena completa armonía -> reloj -> voz, promediando un ciclo de vibrato.
    LayerConfig layer;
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
    for (std::size_t i = 2 * 192000 + 200; i < damaged.size(); ++i) damaged[i] += 0.1f;
    const ClickReport control = worst_click(channel(damaged, 0), kSampleRate);
    check(control.ratio > kClickThreshold && std::abs(control.seconds - 4.0) < 0.02,
          "  control: el detector encuentra un escalon de 0.1",
          text("ratio %.2f en %.2f s", control.ratio, control.seconds));

    // Saltos bruscos de todos los parámetros y paradas a mitad de nota.
    auto engine = make_viola_engine();
    const auto jumps = render(*engine, 4 * 48000, {512}, [](Engine& e, std::uint32_t frame) {
        const std::uint32_t step = frame / kGrid;
        const float value = (step / 40) % 2 ? 1.0f : 0.0f;
        e.modulation(0).filter_cutoff = value;
        e.modulation(0).reverb_send = value;
        e.modulation(0).expression = 0.4f + 0.6f * value;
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
            std::vector<float> lead(at);
            voice.render_add(lead.data(), at);
            BowedStringVoice twin = voice;
            if (action == Action::Release) voice.release();
            if (action == Action::Steal) voice.steal();
            if (action == Action::HardCut) voice.prepare(kSampleRate);

            std::vector<float> a(48000), b(48000);
            voice.render_add(a.data(), 48000);
            twin.render_add(b.data(), 48000);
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
    });
    check(all_finite(out) && peak(out) < 1.0f, "Robustez: modulacion NaN, Inf o fuera de rango",
          text("pico %.3f", peak(out)));
}

// 12 capas x 6 notas = 72 notas pedidas a la vez y renovadas cada medio beat.
void test_voice_limit() {
    auto engine = std::make_unique<Engine>();
    engine->prepare();
    for (std::size_t l = 0; l < Engine::kMaxLayers; ++l) {
        LayerConfig layer;
        for (int n = 0; n < 6; ++n) {
            const double start = 0.5 * n + 0.04 * static_cast<double>(l);
            layer.pattern.add({start, 3.0, {NoteRef::ChordTone, n, 0, 0}, 0.8f});
        }
        engine->set_layer(l, layer);
    }
    engine->set_playing(true);
    int most = 0;
    const auto begin = std::chrono::steady_clock::now();
    const auto out = render(*engine, kRenderFrames, {256}, [&](Engine& e, std::uint32_t) {
        most = std::max(most, e.feedback().active_voices.load());
    });
    const std::chrono::duration<double> elapsed = std::chrono::steady_clock::now() - begin;
    check(most == static_cast<int>(Engine::kMaxVoices), "Voces: tope global de 24 con 72 notas pedidas",
          text("maximo %d", most));
    check(all_finite(out), "Voces: sin NaN/Inf a plena carga");
    check_no_clicks(out, "Clicks: robo continuo de voces");
    std::printf("[INFO] Plena carga (12 capas, 24 voces): pico %.2f, %.1f %% de un nucleo\n", peak(out),
                100.0 * elapsed.count() / 8.0);

    // Vientos: con max_polyphony = 1 solo queda una nota sostenida.
    LayerConfig mono_layer = viola_layer();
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
    // Proporción de energía por encima de ~3 kHz (primera diferencia frente a señal).
    const auto brightness = [&](double from_s, double to_s) {
        double hf = 0.0, all = 0.0;
        for (auto i = static_cast<std::size_t>(from_s * kSampleRate); i < static_cast<std::size_t>(to_s * kSampleRate); ++i) {
            const double x = reference[2 * i], d = x - reference[2 * i - 2];
            hf += d * d;
            all += x * x;
        }
        return 10.0 * std::log10(hf / all);
    };
    const double start = brightness(0.1, 0.6), middle = brightness(3.8, 4.3), end = brightness(7.1, 7.6);
    check(middle > start + 3.0 && middle > end + 3.0, "Barrido: el brillo sube y vuelve a bajar",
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

    test_harmony();
    test_svf();
    test_tuning();
    test_timing();

    auto engine = make_viola_engine();
    const auto reference = render(*engine, kRenderFrames, {512}, sweep);
    check(all_finite(reference), "Senal: cero NaN/Inf en el render principal");
    const float p = peak(reference);
    check(p < 1.0f && p > 0.1f, "Senal: sin clipping y con nivel util",
          text("pico %.3f (%.1f dBFS)", p, 20.0 * std::log10(p)));

    test_block_invariance(reference);
    test_clicks(reference);
    test_transitions();
    test_bad_modulation();
    test_voice_limit();
    test_sweep_is_audible(reference);

    check(g_memory_ops == 0, "Memoria: cero asignaciones y liberaciones en process()",
          text("%d operaciones", g_memory_ops.load()));
    check(control_ops >= 2, "  control: el contador detecta new/delete", text("%d operaciones", control_ops));

    check(write_wav(wav_path, reference), "WAV: 8 s, estereo, 48 kHz, PCM de 16 bits", wav_path);

    std::printf("\n%s (%d fallos)\n", g_failures == 0 ? "TODO CORRECTO" : "HAY FALLOS", g_failures);
    return g_failures == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}
