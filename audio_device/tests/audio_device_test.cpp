// Verificación de audio_device. Uso: audio_device_test [system]
// Sin argumentos no necesita hardware (backend nulo). Con `system` abre además la
// salida real, en silencio, y mide el reloj y el tamaño de bloque.

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <memory>
#include <new>
#include <thread>
#include <vector>

#include "chroma/audio_device.h"
#include "chroma/demo_layers.h"
#include "chroma/mix_export.h"
#include "chroma/own_scenes.h"
#include "chroma/spsc_queue.h"
#include "chroma/role_layers.h"

namespace {
std::atomic<bool> g_count_memory{false};
std::atomic<int> g_memory_ops{0};
void note_memory_op() noexcept {
    if (g_count_memory.load(std::memory_order_relaxed)) ++g_memory_ops;
}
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
using namespace std::chrono_literals;

int g_failures = 0;

void check(bool ok, const char* name) {
    std::printf("[%s] %s\n", ok ? " OK " : "FALLO", name);
    if (!ok) ++g_failures;
}

double beat(const AudioDevice& audio) { return audio.feedback().beat_position.load(); }

// Hace de hilo de audio y devuelve el pico.
float pump(AudioDevice& audio, std::uint32_t frames) {
    static std::vector<float> buffer(2 * 48000);
    g_count_memory = true;
    audio.render(buffer.data(), frames);
    g_count_memory = false;
    float peak = 0.0f;
    for (std::uint32_t i = 0; i < 2 * frames; ++i) peak = std::max(peak, std::abs(buffer[i]));
    return peak;
}

void test_queue() {
    SpscQueue<int, 4> small;
    int value = 0;
    bool ok = !small.pop(value);
    for (int i = 0; i < 4; ++i) ok &= small.push(i);
    ok &= !small.push(99);
    for (int i = 0; i < 4; ++i) ok &= small.pop(value) && value == i;
    check(ok && !small.pop(value), "Cola: llena, vacia y en orden");

    struct Item {
        std::uint64_t id, check;
    };
    constexpr std::uint64_t kCount = 2'000'000;
    const auto queue = std::make_unique<SpscQueue<Item, 64>>();
    std::thread producer([&] {
        for (std::uint64_t i = 0; i < kCount; ++i) {
            while (!queue->push({i, ~i})) std::this_thread::yield();
        }
    });
    bool intact = true;
    for (std::uint64_t i = 0; i < kCount; ++i) {
        Item item{};
        while (!queue->pop(item)) std::this_thread::yield();
        intact &= item.id == i && item.check == ~i;
    }
    producer.join();
    check(intact, "Cola: 2 millones de elementos entre dos hilos, sin perdidas ni cortes");
}

void test_commands() {
    AudioDevice audio;
    check(!audio.set_bpm(0.0) && !audio.set_bpm(std::nan("")) && audio.add_stroke({}) == -1 &&
              !audio.remove_stroke(0) && !audio.modulation(0) && !audio.modulation(-1),
          "Comandos: rechaza tempo, trazo y capa no validos");

    const int first = audio.add_stroke(viola_demo_layer());
    check(first == 0 && pump(audio, 4800) == 0.0f && beat(audio) == 0.0, "Comandos: en Stop, silencio");
    audio.set_playing(true);
    check(pump(audio, 24000) > 0.05f && beat(audio) == 1.0, "Comandos: Play suena y avanza el reloj");
    audio.set_bpm(60.0);
    pump(audio, 24000);
    check(std::abs(beat(audio) - 1.5) < 1e-9, "Comandos: SetBpm cambia el tempo en marcha");
    audio.remove_stroke(first);
    for (int i = 0; i < 6; ++i) pump(audio, 48000); // Se apagan las notas y la reverb
    check(pump(audio, 48000) < 1.0e-3f && !audio.modulation(first), "Comandos: RemoveStroke calla la capa");
    audio.set_playing(false);
    const double stopped = beat(audio);
    pump(audio, 4800);
    check(beat(audio) == stopped, "Comandos: Stop detiene el reloj");

    // Muchos más ciclos que slots y posiciones de la cola: nada se agota.
    bool reuse = true;
    for (int i = 0; i < 200; ++i) {
        const int layer = audio.add_stroke(viola_demo_layer());
        reuse &= layer == 0 && audio.remove_stroke(layer);
        pump(audio, 64);
    }
    check(reuse, "Slots: se reutilizan tras 200 trazos creados y borrados");

    bool full = true;
    for (int i = 0; i < static_cast<int>(Engine::kMaxLayers); ++i) {
        full &= audio.add_stroke(viola_demo_layer()) == i;
    }
    check(full && audio.add_stroke(viola_demo_layer()) == -1, "Slots: 12 capas como maximo");

    audio.set_playing(true);
    pump(audio, 24000);
    check(!audio.add_stroke(3, viola_pattern_layer(0)) && !audio.add_stroke(12, viola_pattern_layer(0)) &&
              !audio.add_stroke(-1, viola_pattern_layer(0)),
          "Capas: rechaza una ocupada o fuera de rango");
    const bool cleared = audio.clear_strokes() && !audio.modulation(0) && !audio.modulation(11);
    const bool again = audio.add_stroke(7, viola_pattern_layer(2), -0.5f);
    check(cleared && again && audio.modulation(7)->pan == -0.5f && !audio.modulation(0),
          "Capas: clear_strokes las libera y se elige una concreta con su paneo");
    LayerModulation& tinted = *audio.modulation(7);
    tinted.send_water = tinted.send_echo = tinted.send_breeze = 1.0f;
    audio.remove_stroke(7);
    pump(audio, 9600);
    const bool reborn = audio.add_stroke(7, viola_pattern_layer(2), -0.5f);
    check(reborn && audio.modulation(7)->send_water == 0.0f && audio.modulation(7)->send_echo == 0.0f && audio.modulation(7)->send_breeze == 0.0f,
          "Capas: una capa nueva no hereda los matices de la anterior");
    pump(audio, 4800);
    check(audio.feedback().active_voices.load() >= 1 && audio.feedback().active_voices.load() <= 2,
          "Capas: tras limpiar solo suena la nueva");

    // El lienzo lleno, tal como lo pide el puente: los cinco instrumentos en 12 capas.
    audio.clear_strokes();
    bool ensemble = true;
    for (int i = 0; i < static_cast<int>(Engine::kMaxLayers); ++i) {
        ensemble &= audio.add_stroke(i, role_layer(i % kStrokePatternCount), 0.0f);
    }
    float loudest = 0.0f;
    for (int i = 0; i < 40; ++i) loudest = std::max(loudest, pump(audio, 4800));
    check(ensemble && loudest > 0.1f && loudest < 0.98f && audio.feedback().active_voices.load() <= 24,
          "Capas: 12 trazos con los cinco instrumentos");
    audio.set_playing(false);
    check(g_memory_ops == 0, "Memoria: cero asignaciones en render(), comandos incluidos");
}

void test_scenes() {
    AudioDevice audio;
    const Scene tide = *own_scene(3), mist = *own_scene(2);
    Scene broken = tide;
    broken.bpm = 0.0;
    check(!audio.set_scene(broken) && !audio.set_scene(Scene{}), "Escenas: rechaza un tempo o unas partes no validos");

    for (int i = 0; i < 5; ++i) audio.add_stroke(i, role_layer(i), 0.0f);
    audio.set_scene(tide); // 108 BPM: en Stop entra en el acto
    audio.set_playing(true);
    pump(audio, 48000);
    check(std::abs(beat(audio) - 1.8) < 1e-9, "Escenas: en Stop, la escena y su tempo entran en el acto");
    audio.set_scene(mist); // 60 BPM desde el beat 4, que llega en la muestra 106667
    pump(audio, 48000);
    check(std::abs(beat(audio) - 3.6) < 1e-9, "Escenas: en marcha, el tempo no cambia a mitad de compas");
    pump(audio, 10667);
    pump(audio, 48000);
    check(std::abs(beat(audio) - 5.0) < 1e-9, "Escenas: cambia justo en la frontera del compas");
    check(audio.modulation(0) && audio.modulation(4) && audio.feedback().active_voices.load() > 0,
          "Escenas: los trazos siguen vivos");

    bool reuse = true;
    for (int i = 0; i < 100; ++i) {
        reuse &= audio.set_scene(i % 2 ? mist : tide);
        pump(audio, 64);
    }
    check(reuse, "Escenas: 100 cambios seguidos sin agotar los slots");
    check(g_memory_ops == 0, "Memoria: cero asignaciones al cambiar de escena en render()");
}

// La interfaz sabe qué escena suena por la etiqueta que devuelve el motor.
void test_scene_tag() {
    AudioDevice audio;
    const auto entered = [&] { return audio.feedback().scene_tag.load(); };
    Scene tide = *own_scene(3), mist = *own_scene(2);
    tide.tag = 7;
    mist.tag = 8;
    audio.set_scene(tide);
    check(entered() == 7, "Etiqueta: en Stop se publica en el acto");
    audio.set_playing(true); // 108 BPM: el beat 4 llega en la muestra 106667
    pump(audio, 24000);
    audio.set_scene(mist);
    pump(audio, 24000);
    tide.tag = 9;
    audio.set_scene(tide); // Se arrepiente antes de la frontera
    pump(audio, 48000);
    check(entered() == 7 && beat(audio) < 4.0, "Etiqueta: en cola, sigue la de la escena que suena");
    pump(audio, 10666);
    const bool before = entered() == 7;
    pump(audio, 2);
    check(before && entered() == 9, "Etiqueta: cambia justo en la frontera, y solo con la ultima pedida");
    mist.tag = 10;
    audio.set_scene(mist);
    pump(audio, 64);
    audio.set_playing(false);
    pump(audio, 64);
    check(entered() == 10, "Etiqueta: pausar con una escena en cola la hace entrar");
    check(g_memory_ops == 0, "Memoria: cero asignaciones al publicar la escena");
}

// Un trazo que se suma a un clarinete que descansa lo despierta.
void test_touch() {
    AudioDevice audio;
    check(audio.set_variation(true, 7) && !audio.touch_layer(0) && !audio.touch_layer(-1), "Tacto: rechaza una capa que no existe");
    audio.add_stroke(0, role_layer(3), 0.0f);
    audio.set_playing(true);
    int quiet = 0;
    for (int i = 0; i < 600 && quiet < 10; ++i) { // Hasta un minuto, en bloques de 0.1 s
        pump(audio, 4800);
        quiet = audio.feedback().active_voices.load() == 0 ? quiet + 1 : 0;
    }
    check(quiet == 10, "Tacto: el clarinete descansa entre frases");
    const bool sent = audio.touch_layer(0);
    pump(audio, 64);
    check(sent && audio.feedback().active_voices.load() == 1, "Tacto: touch_layer lo despierta en el bloque siguiente");
    check(g_memory_ops == 0, "Memoria: cero asignaciones al respirar en render()");
}

// El gesto de un trazo viaja por la cola; borrarlo libera la capa sin voces huérfanas.
void test_gesture() {
    AudioDevice audio;
    audio.set_variation(true, 7);
    check(!audio.set_layer_gesture(0, {}) && !audio.set_layer_gesture(-1, {}) && !audio.set_layer_gesture(12, {}), "Gesto: rechaza una capa que no existe");
    audio.add_stroke(0, role_layer(2), 0.0f);
    audio.set_playing(true);
    // Ataques del arpa en 8 s: los cuenta el contador de voces, que sube con cada uno.
    const auto busy = [&](const LayerGesture& gesture) {
        audio.set_layer_gesture(0, gesture);
        pump(audio, 48000);
        double sum = 0.0;
        for (int i = 0; i < 400; ++i) {
            pump(audio, 960);
            sum += audio.feedback().active_voices.load();
        }
        return sum / 400.0;
    };
    const double calm = busy({0, 0.5f, 0.0f}), lively = busy({0, 2.0f, 1.0f});
    std::printf("[INFO] Voces de media: %.1f con el gesto lento y liso, %.1f con el rapido y rizado\n", calm, lively);
    check(lively > 1.5 * calm, "Gesto: llega al motor por la cola");
    bool sent = true;
    for (int i = 0; i < 200; ++i) { // Uno por fotograma, durante más de 3 s
        sent &= audio.set_layer_gesture(0, {i % 15 - 7, i % 2 ? 2.0f : 0.5f, 0.005f * i});
        pump(audio, 800);
    }
    check(sent, "Gesto: 200 cambios seguidos sin llenar la cola");
    const bool removed = audio.remove_stroke(0);
    pump(audio, 1600); // 33 ms
    check(removed && audio.feedback().active_voices.load() == 0 && !audio.set_layer_gesture(0, {}), "Borrar: en 33 ms no queda ninguna voz y la capa esta libre");
    check(audio.add_stroke(0, role_layer(0), 0.0f) && pump(audio, 24000) > 0.01f, "  y se puede volver a usar");
    check(g_memory_ops == 0, "Memoria: cero asignaciones al aplicar gestos en render()");
}

// La máscara de lo borrado, por el mismo camino.
void test_mask() {
    AudioDevice audio;
    audio.set_variation(true, 7);
    check(!audio.set_layer_mask(0, 1) && !audio.set_layer_mask(-1, 1) && !audio.set_layer_mask(0, 0), "Mascara: rechaza una capa que no existe");
    audio.add_stroke(0, role_layer(1), 0.0f);
    audio.set_playing(true); // 120 BPM y 16 beats por vuelta: cada mitad dura 4 s
    pump(audio, 48000);
    const bool sent = audio.set_layer_mask(0, 0xFFFF0000u);
    for (int i = 0; i < 20; ++i) pump(audio, 4800);
    const int muted = audio.feedback().active_voices.load();
    const double at = beat(audio);
    audio.set_layer_mask(0, 0xFFFFFFFFu);
    pump(audio, 64);
    check(sent && muted == 0 && audio.feedback().active_voices.load() == 2 && std::abs(beat(audio) - at) < 0.01, "Mascara: calla el tramo borrado y, al deshacer, vuelve en el bloque siguiente");
    bool kept = true;
    for (int i = 1; i <= 300; ++i) { // La goma, un cambio por fotograma
        kept &= audio.set_layer_mask(0, 0xFFFFFFFFu << (i % 31));
        pump(audio, 800);
    }
    check(kept, "Mascara: 300 cambios seguidos sin llenar la cola");
    check(audio.set_layer_mask(0, 0) && !audio.modulation(0) && audio.add_stroke(0, role_layer(0), 0.0f), "Mascara: a cero deja la capa libre");
    pump(audio, 24000);
    check(audio.feedback().active_voices.load() >= 1, "  y la que ocupa su sitio nace entera");
    check(g_memory_ops == 0, "Memoria: cero asignaciones al aplicar mascaras en render()");
}

void test_mute() {
    AudioDevice audio, twin; // Iguales; solo uno se calla
    for (AudioDevice* each : {&audio, &twin}) {
        each->set_variation(true, 7);
        each->add_stroke(0, role_layer(1), 0.0f);
        each->set_playing(true);
    }
    std::vector<float> a(2 * 480), b(2 * 480);
    const auto render = [](AudioDevice& device, std::vector<float>& out) {
        g_count_memory = true;
        device.render(out.data(), 480);
        g_count_memory = false;
    };
    float widest = 0.0f; // Mayor cambio de ganancia entre dos muestras
    float last = 1.0f;
    bool same = true;
    double silence = 0.0;
    for (int i = 0; i < 400; ++i) { // 4 s: callado del segundo 1 al 2,5
        if (i == 100) audio.set_muted(true);
        if (i == 250) audio.set_muted(false);
        render(audio, a);
        render(twin, b);
        for (std::size_t n = 0; n < a.size(); ++n) {
            if (i < 100 || i >= 254) same &= a[n] == b[n];
            if (i >= 104 && i < 250) silence = std::max(silence, static_cast<double>(std::abs(a[n])));
            if (std::abs(b[n]) > 0.01f) {
                const float gain = a[n] / b[n];
                if (n > 0 && std::abs(b[n - 1]) > 0.01f) widest = std::max(widest, std::abs(gain - last));
                last = gain;
            }
        }
    }
    check(silence == 0.0 && same, "Silencio: calla del todo y, al volver, la musica va por donde iria");
    check(widest < 0.002f, "  entrando y saliendo en rampa, sin clicks");
    audio.set_muted(true);
    for (int i = 0; i < 20; ++i) render(audio, a);
    check(audio.feedback().layer_level[0].load() > 0.0f && beat(audio) > 8.0, "  y el lienzo sigue sabiendo lo que suena cada capa");
    check(g_memory_ops == 0, "Memoria: cero asignaciones al callar en render()");
}

// Un lienzo pequeño, con un poco de todo.
void paint(AudioDevice& audio) {
    audio.set_variation(true, 7);
    LayerGesture high;
    high.register_shift = 4;
    audio.add_stroke(5, role_layer(3), -0.4f);
    audio.add_stroke(2, role_layer(1), 0.3f);
    audio.add_stroke(8, role_layer(2));
    audio.add_stroke(9, role_layer(0));
    audio.remove_stroke(9);
    audio.set_layer_gesture(5, high);
    audio.set_layer_mask(8, 0x00FFFFFFu);
    audio.modulation(2)->send_water = 0.8f;
    audio.modulation(8)->send_echo = 0.5f;
    audio.set_instrument_level(Instrument::Viola, 0.5f);
}

void test_snapshot() {
    const Scene scene = *own_scene(3);
    AudioDevice audio;
    paint(audio);
    audio.set_muted(true); // El altavoz es de la sala, no de la pieza
    const Score score = audio.snapshot(scene);
    std::vector<ScoreEvent::AddLayer> layers;
    float viola = 0.0f, harp = 0.0f;
    for (const ScoreEvent& event : score.events) {
        if (const auto* add = std::get_if<ScoreEvent::AddLayer>(&event.action)) layers.push_back(*add);
        if (const auto* level = std::get_if<ScoreEvent::SetLevel>(&event.action)) {
            if (level->instrument == Instrument::Viola) viola = level->level;
            if (level->instrument == Instrument::Harp) harp = level->level;
        }
    }
    check(score.seed == 7 && score.beats == piece_beats(scene) && score.scenes.size() == 1, "Foto: la escena entera, con su semilla");
    check(layers.size() == 3 && layers[0].layer == 5 && layers[1].layer == 2 && layers[2].layer == 8, "Foto: las capas vivas, en el orden en que llegaron");
    check(score.layers[0].gesture.register_shift == 4 && score.layers[2].phase_mask == 0x00FFFFFFu && viola == 0.5f && harp == 1.0f, "Foto: gestos, goma y niveles");

    // Que suene igual que el motor en vivo lo comprueba dsp_test, bit a bit.
    audio.set_muted(false);
    OfflineRenderer hushed(score), open(audio.snapshot(scene));
    std::vector<float> a(2 * 96000), b(2 * 96000);
    hushed.render(a.data(), 96000);
    open.render(b.data(), 96000);
    float loudest = 0.0f;
    for (const float v : a) loudest = std::max(loudest, std::abs(v));
    check(a == b && loudest > 0.05f, "Foto: hecha con el altavoz en silencio, suena igual");
}

std::vector<char> contents(const std::filesystem::path& path) {
    std::ifstream file(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>()};
}

void test_export() {
    namespace fs = std::filesystem;
    const Scene scene = *own_scene(1);
    const fs::path folder = fs::temp_directory_path() / u8"chroma_exportación";
    fs::remove_all(folder);
    fs::create_directories(folder);
    const fs::path first = folder / u8"canción_1.wav", second = folder / "2.wav";
    const auto wait = [](const MixExport& mix) {
        while (mix.state() == ExportState::Running) std::this_thread::sleep_for(5ms);
        return mix.state();
    };

    AudioDevice audio;
    paint(audio);
    check(audio.start(AudioBackend::Null), "Exportar: con el dispositivo abierto");
    audio.set_scene(scene);
    audio.set_playing(true);
    std::this_thread::sleep_for(50ms);
    {
        MixExport mix;
        const Score score = audio.snapshot(scene);
        const double from = beat(audio);
        const auto begin = std::chrono::steady_clock::now();
        const bool started = mix.start(score, first);
        const std::chrono::duration<double> call = std::chrono::steady_clock::now() - begin;
        check(started && !mix.start(score, second) && call.count() < 0.1, "Exportar: arranca sin hacer esperar y de una en una");
        float last = 0.0f;
        bool rising = true;
        while (mix.state() == ExportState::Running) {
            rising &= mix.progress() >= last;
            last = mix.progress();
            std::this_thread::sleep_for(2ms);
        }
        const std::chrono::duration<double> took = std::chrono::steady_clock::now() - begin;
        const double seconds = score.beats * 60.0 / scene.bpm + OfflineRenderer::kTailSeconds;
        std::printf("[INFO] %.1f s de musica en %.2f s\n", seconds, took.count());
        check(mix.state() == ExportState::Done && rising && last > 0.0f, "Exportar: termina y el progreso solo sube");
        check(std::abs((beat(audio) - from) / took.count() - scene.bpm / 60.0) < 0.15, "Exportar: el reloj en vivo no se entera");
        check(mix.start(score, second) && wait(mix) == ExportState::Done, "Exportar: se puede repetir");
        const auto bytes = contents(first);
        check(bytes.size() == 44 + 6 * static_cast<std::size_t>(std::llround(seconds * score.sample_rate)) && bytes == contents(second),
              "Exportar: archivo completo, y el mismo lienzo da los mismos bytes");
        check(!fs::exists(MixExport::partial_path(first)) && !fs::exists(MixExport::partial_path(second)), "Exportar: sin temporales al acabar");
        check(mix.start(score, folder / "no_existe" / "x.wav") && wait(mix) == ExportState::Failed, "Exportar: si no puede escribir, lo dice");

        const fs::path stopped = folder / "3.wav";
        mix.start(score, stopped);
        std::this_thread::sleep_for(150ms);
        const bool writing = fs::exists(MixExport::partial_path(stopped));
        mix.cancel();
        check(writing && mix.state() == ExportState::Idle && !fs::exists(stopped) && !fs::exists(MixExport::partial_path(stopped)), "Exportar: al cancelar no queda nada");
        mix.start(score, second); // Encima de uno que ya existe
        mix.cancel();
        check(contents(second) == bytes, "Exportar: cancelar no estropea el archivo que habia");
        mix.start(score, stopped);
        std::this_thread::sleep_for(50ms);
    } // Se cierra la app a medias
    check(std::distance(fs::directory_iterator(folder), fs::directory_iterator()) == 2, "Exportar: cerrar la app a medias no deja basura");
    audio.stop();
    fs::remove_all(folder);
}

void test_live(AudioBackend backend) {
    AudioDevice audio;
    if (!audio.start(backend)) {
        std::printf("       %s\n", audio.last_error().c_str());
        check(false, "Dispositivo: abre");
        return;
    }
    const AudioDeviceInfo& info = audio.info();
    std::printf("[INFO] %s (%s): motor a %u Hz, dispositivo a %u Hz, %u x %u muestras\n",
                info.name.c_str(), info.backend.c_str(), info.sample_rate, info.device_sample_rate,
                info.periods, info.period_frames);

    const int layer = audio.add_stroke(viola_demo_layer());
    audio.modulation(layer)->expression = 0.0f; // Todo el camino real, pero sin sonar
    audio.set_playing(true);
    std::this_thread::sleep_for(300ms);
    const double from = beat(audio);
    const auto begin = std::chrono::steady_clock::now();
    std::this_thread::sleep_for(2s);
    const double beats = beat(audio) - from;
    const std::chrono::duration<double> elapsed = std::chrono::steady_clock::now() - begin;
    std::printf("[INFO] %.3f beats en %.3f s; %d voces\n", beats, elapsed.count(),
                audio.feedback().active_voices.load());
    check(std::abs(beats / elapsed.count() - 2.0) < 0.1, "Dispositivo: 120 BPM en tiempo real");
    check(audio.feedback().active_voices > 0, "Dispositivo: el trazo enviado en marcha tiene voces");

    audio.stop();
    const double stopped = beat(audio);
    std::this_thread::sleep_for(50ms);
    check(!audio.is_running() && beat(audio) == stopped, "Dispositivo: se cierra");
    check(audio.start(backend) && audio.modulation(layer), "Dispositivo: reabre y conserva el trazo");
    std::this_thread::sleep_for(100ms);
    check(beat(audio) == 0.0, "Dispositivo: al reabrir queda en Stop y en el beat 0");
}

} // namespace

int main(int argc, char** argv) {
    test_queue();
    test_commands();
    test_scenes();
    test_scene_tag();
    test_touch();
    test_gesture();
    test_mask();
    test_mute();
    test_snapshot();
    test_export();
    test_live(AudioBackend::Null);
    if (argc > 1 && std::strcmp(argv[1], "system") == 0) test_live(AudioBackend::System);
    std::printf("\n%s (%d fallos)\n", g_failures == 0 ? "TODO CORRECTO" : "HAY FALLOS", g_failures);
    return g_failures == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}
