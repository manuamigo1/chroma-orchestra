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
#include "chroma/buffer_tuner.h"
#include "chroma/demo_layers.h"
#include "chroma/mix_export.h"
#include "chroma/own_scenes.h"
#include "chroma/spsc_queue.h"
#include "chroma/role_layers.h"
#include "chroma/score_recorder.h"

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
// Una obra guardada sigue con su semilla sin cerrar el dispositivo.
void test_seed() {
    const auto play = [](AudioDevice& audio) {
        audio.set_playing(true);
        audio.add_stroke(0, role_layer(3), 0.0f);
        audio.add_stroke(1, role_layer(2), 0.0f);
        std::vector<float> out(2 * 48000 * 12);
        audio.render(out.data(), 48000 * 12);
        return out;
    };
    AudioDevice born, changed, other;
    born.set_variation(true, 99);
    changed.set_variation(true, 7);
    other.set_variation(true, 7);
    check(changed.set_variation_seed(99) && changed.variation_seed() == 99, "Semilla: se cambia en marcha, por la cola");
    for (AudioDevice* audio : {&born, &changed, &other}) pump(*audio, 64); // Todos por la misma muestra
    const std::vector<float> expected = play(born);
    check(expected == play(changed) && expected != play(other), "  y desde ahi suena la musica de esa semilla");
    check(g_memory_ops == 0, "Memoria: cero asignaciones al cambiarla en render()");
}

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

// Apagar y encender: por la cola, sin soltar la capa ni el sitio del arco, y en la foto.
void test_muting() {
    AudioDevice audio;
    audio.set_variation(true, 7);
    check(!audio.set_layer_muted(0, true) && !audio.set_layer_muted(-1, true) && !audio.set_bow_muted(0, true) && !audio.set_bow_muted(-1, true), "Apagar: rechaza lo que no existe");
    audio.add_stroke(0, role_layer(1), 0.0f);
    audio.set_playing(true);
    pump(audio, 48000);
    const bool sent = audio.set_layer_muted(0, true);
    for (int i = 0; i < 20; ++i) pump(audio, 4800);
    const int silent = audio.feedback().active_voices.load();
    const bool kept = audio.modulation(0) && !audio.add_stroke(0, role_layer(0), 0.0f) && audio.set_layer_mask(0, 0x0FFFFFFFu);
    const Score off = audio.snapshot(*own_scene(0));
    audio.set_layer_mask(0, 0xFFFFFFFFu);
    audio.set_layer_muted(0, false);
    pump(audio, 64);
    check(sent && silent == 0 && kept && audio.feedback().active_voices.load() == 2, "Apagar: calla, conserva la capa y vuelve en el bloque siguiente");
    check(off.layers.size() == 1 && off.layers[0].muted && off.layers[0].phase_mask == 0x0FFFFFFFu && !audio.snapshot(*own_scene(0)).layers[0].muted, "  y la foto lo sabe");

    BowStroke stroke;
    stroke.start_beat = 1.0;
    stroke.add({0.0f, 0.5f, 0.6f, 0.0f});
    stroke.add({2.0f, 0.5f, 0.6f, 0.0f});
    BowStroke born = stroke;
    born.muted = true;
    bool bows = audio.add_stroke(5, bow_layer(0)) && audio.set_bow(0, 5, stroke) && audio.set_bow(1, 5, born) && audio.set_bow_muted(0, true) && audio.set_bow_muted(1, false);
    const Score score = audio.snapshot(*own_scene(0));
    bows &= score.bows.size() == 2 && score.bows[0].muted && !score.bows[1].muted;
    for (int i = 0; i < 300; ++i) { // De un lado a otro, sin que se llene la cola
        bows &= audio.set_bow_muted(0, i % 2 != 0) && audio.set_layer_muted(0, i % 3 == 0);
        pump(audio, 800);
    }
    check(bows && audio.clear_bow(0) && !audio.set_bow_muted(0, true), "Apagar: un arco conserva su sitio hasta que se borra");
    audio.remove_stroke(0);
    pump(audio, 4800);
    check(audio.add_stroke(0, role_layer(0), 0.0f) && pump(audio, 24000) > 0.002f, "  y la capa que ocupa el sitio de otra nace encendida");
    check(g_memory_ops == 0, "Memoria: cero asignaciones al apagar y encender en render()");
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

// Trazos de arco: a mano por atomics, y los gestos por la cola con sus slots.
BowStroke bow_of(double start, float height) {
    BowStroke stroke;
    stroke.start_beat = start;
    stroke.add({0.0f, height, 0.0f, 0.0f});
    stroke.add({0.05f, height, 0.6f, 0.0f});
    stroke.add({2.0f, height, 0.6f, 0.0f});
    return stroke;
}

void test_bows() {
    constexpr int kSlots = static_cast<int>(kMaxBowStrokes);
    const Scene scene = *own_scene(1);
    AudioDevice audio;
    audio.set_variation(true, 7);
    audio.add_stroke(0, role_layer(0));
    check(!audio.lower_bow(0, 0, Tone::Natural, 0.5f, 0.5f, 0.0f) && !audio.set_bow(0, 0, bow_of(0.0, 0.5f)) && !audio.set_bow(0, 3, bow_of(0.0, 0.5f)) && !audio.add_stroke(1, bow_layer(2)) &&
              audio.add_stroke(3, bow_layer(0)) && !audio.set_bow(-1, 3, bow_of(0.0, 0.5f)) && !audio.set_bow(kSlots, 3, bow_of(0.0, 0.5f)) && !audio.set_bow(0, 3, {}) && !audio.set_bow_mask(0, 1u) &&
              !audio.clear_bow(0),
          "Arco: solo en su capa, en un sitio que exista y con un gesto que diga algo");
    audio.remove_stroke(0);

    // En pausa, a mano: suena al apoyar, sigue a la mano y calla al levantar.
    pump(audio, 4800);
    const bool lowered = audio.lower_bow(9, 3, Tone::Natural, 0.4f, 0.7f, 0.0f);
    pump(audio, 9600);
    const float loud = pump(audio, 9600);
    audio.move_bow(0.4f, 0.0f, 0.0f);
    pump(audio, 24000);
    const float apart = pump(audio, 4800);
    audio.move_bow(0.4f, 0.7f, 0.0f);
    const float back = pump(audio, 14400);
    const bool lifted = audio.lift_bow();
    for (int i = 0; i < 5; ++i) pump(audio, 48000);
    const float hush = pump(audio, 4800);
    check(lowered && lifted && loud > 0.01f && apart < 0.1f * loud && back > 0.5f * loud && hush < 0.001f && beat(audio) == 0.0, "Arco: en pausa suena bajo el lapiz, sigue a la presion y calla al levantarlo");
    check(audio.set_bow(9, 3, bow_of(0.0, 0.4f)) && pump(audio, 9600) < 0.001f, "  el gesto grabado espera a Play");
    audio.set_playing(true);
    const float played = pump(audio, 24000);
    check(played > 0.01f, "  y entonces suena desde su principio");

    // Abrir una obra llena: se quita todo y llegan de golpe doce capas, 128 arcos y sus máscaras.
    bool sent = true;
    for (int turn = 0; turn < 3; ++turn) {
        sent &= audio.clear_strokes() && audio.set_scene(scene);
        for (int i = 0; i < 12; ++i) sent &= audio.add_stroke(i, i == 5 ? bow_layer(0) : role_layer(i % 5));
        for (int i = 0; i < 12; ++i) sent &= audio.set_layer_gesture(i, {}) && audio.touch_layer(i);
        for (int i = 0; i < kSlots; ++i) sent &= audio.set_bow(i, 5, bow_of(0.2 * i, static_cast<float>(i) / 64.0f));
        for (int i = 0; i < kSlots; ++i) sent &= audio.set_bow_mask(i, 0x0FFFFFFFu);
        pump(audio, 480);
    }
    check(sent, "Arco: 128 gestos con sus mascaras y doce capas caben en un solo bloque");
    bool steady = true;
    for (int i = 0; i < 600; ++i) { // La goma y Deshacer, sin parar
        steady &= audio.set_bow_mask(i % kSlots, 0xFFFFu << (i % 15)) && audio.set_bow((i + 7) % kSlots, 5, bow_of(0.1 * (i % 40), 0.5f));
        pump(audio, 800);
    }
    check(steady, "  y 600 cambios seguidos, sin quedarse sin slots");

    // La foto: los que hay, con su capa, su sitio y su máscara.
    for (int i = 3; i < kSlots; ++i) steady &= audio.clear_bow(i);
    audio.set_bow(0, 5, bow_of(1.0, 0.3f));
    audio.set_bow(1, 5, bow_of(2.0, 0.5f));
    audio.set_bow_mask(1, 0x0000FFFFu);
    steady &= audio.set_bow_mask(2, 0u) && !audio.clear_bow(2);
    const auto placed = [&](const Score& score) {
        std::vector<ScoreEvent::SetBow> found;
        bool after = false;
        for (const ScoreEvent& event : score.events) {
            const auto* add = std::get_if<ScoreEvent::AddLayer>(&event.action);
            after |= add && add->layer == 5 && score.layers[add->config].bowed;
            if (const auto* bow = std::get_if<ScoreEvent::SetBow>(&event.action); bow && after) found.push_back(*bow);
        }
        return found;
    };
    const Score score = audio.snapshot(scene);
    const auto bows = placed(score);
    check(steady && bows.size() == 2 && score.bows.size() == 2 && bows[0].slot == 0 && bows[1].slot == 1 && bows[1].layer == 5 && score.bows[bows[0].stroke].start_beat == 1.0 &&
              score.bows[bows[1].stroke].phase_mask == 0x0000FFFFu,
          "Foto: los arcos vivos, despues de su capa y con lo borrado");
    audio.lower_bow(0, 5, Tone::Light, 0.5f, 0.5f, 0.0f); // El que se está dibujando encima aún no tiene gesto
    check(placed(audio.snapshot(scene)).size() == 1, "  sin el que se esta dibujando");
    audio.lift_bow();
    audio.remove_stroke(5);
    check(!audio.set_bow_mask(1, 1u) && audio.snapshot(scene).bows.empty() && audio.add_stroke(5, bow_layer(0)) && audio.snapshot(scene).bows.empty(), "  y se van con su capa, tambien si vuelve otra a su sitio");

    // El clarinete se sopla con las mismas órdenes, en su capa y con su límite.
    audio.clear_strokes();
    pump(audio, 48000);
    const bool blows = audio.add_stroke(6, bow_layer(3)) && audio.lower_bow(4, 6, Tone::Natural, 0.4f, 0.7f, 0.0f);
    const float blown = pump(audio, 24000);
    const bool rests = audio.lift_bow();
    for (int i = 0; i < 4; ++i) pump(audio, 48000);
    const bool kept = audio.set_bow(4, 6, bow_of(0.0, 0.4f)) && audio.set_bow_muted(4, true);
    const Score reed = audio.snapshot(scene);
    check(blows && rests && kept && blown > 0.01f && reed.bows.size() == 1 && reed.bows[0].muted && reed.layers.size() == 1 && reed.layers[0].bowed && reed.layers[0].instrument == Instrument::Clarinet,
          "Soplo: el clarinete suena bajo el lapiz y sale en la foto");
    check(g_memory_ops == 0, "Memoria: cero asignaciones con arcos en render()");
}

// Gotas sueltas: las órdenes de los arcos en una capa que se pulsa.
BowStroke drop_of(double start, float height, float pressure = 0.6f) {
    BowStroke stroke;
    stroke.start_beat = start;
    stroke.add({0.0f, height, pressure, 0.0f});
    return stroke;
}

void test_plucks() {
    constexpr int kSlots = static_cast<int>(kMaxBowStrokes);
    const Scene scene = *own_scene(1);
    AudioDevice audio;
    audio.set_variation(true, 7);
    check(!audio.add_stroke(0, pluck_layer(0)) && !audio.add_stroke(0, pluck_layer(3)) && audio.add_stroke(2, pluck_layer(2)) && audio.add_stroke(4, pluck_layer(4)) &&
              audio.add_stroke(3, bow_layer(0)) && audio.set_bow(0, 2, drop_of(0.0, 0.5f)) && !audio.set_bow(1, 3, drop_of(0.0, 0.5f)),
          "Gotas: solo arpa y celesta, y un toque sin duracion vale ahi y no en un arco");
    audio.clear_bow(0);
    pump(audio, 4800);

    // El toque más corto: apoyar y levantar antes de que el motor pida un bloque. Suena, con su presión, y se apaga solo.
    const auto tap = [&](float pressure) {
        audio.lower_bow(9, 2, Tone::Natural, 0.5f, 0.1f, 0.0f);
        audio.move_bow(0.5f, pressure, 0.0f); // El pico se conserva aunque el lápiz ya se esté yendo
        audio.move_bow(0.5f, 0.0f, 0.0f);
        audio.lift_bow();
        const float loud = pump(audio, 9600);
        for (int i = 0; i < 8; ++i) pump(audio, 48000);
        return loud;
    };
    const float soft = tap(0.15f), strong = tap(0.9f);
    check(soft > 0.003f && strong > 1.5f * soft && pump(audio, 4800) < 0.001f && beat(audio) == 0.0, "Gotas: en pausa suena hasta el toque mas corto, y mas fuerte cuanto mas se aprieta");
    check(audio.set_bow(9, 2, drop_of(0.0, 0.5f)) && pump(audio, 9600) < 0.001f, "  el gesto grabado espera a Play");
    audio.set_playing(true);
    check(pump(audio, 9600) > 0.01f, "  y entonces suena en su beat");

    // El tacto: con una espera más larga, la misma nota llega más tarde.
    audio.set_playing(false);
    audio.clear_bow(9);
    const auto silence_before = [&] {
        for (int i = 0; i < 8; ++i) pump(audio, 48000);
        audio.lower_bow(9, 2, Tone::Natural, 0.5f, 0.8f, 0.0f);
        int blocks = 0;
        while (blocks < 200 && pump(audio, 48) < 0.002f) ++blocks;
        audio.lift_bow();
        return blocks; // Milisegundos
    };
    const int usual = silence_before();
    PluckFeel slow;
    slow.wait_s = 0.080;
    const bool eased = audio.set_pluck_feel(slow);
    const int later = silence_before();
    check(eased && usual >= 15 && usual <= 30 && later - usual >= 55 && later - usual <= 65, "Gotas: la espera a la fuerza se puede ajustar");
    std::printf("[INFO] Del toque al sonido, %d ms; con 80 de espera, %d\n", usual, later);
    audio.set_pluck_feel({});

    bool sent = true;
    for (int turn = 0; turn < 3; ++turn) {
        sent &= audio.clear_strokes() && audio.set_scene(scene);
        for (int i = 0; i < 12; ++i) sent &= audio.add_stroke(i, i == 5 ? pluck_layer(2) : i == 6 ? pluck_layer(4) : role_layer(i % 5));
        for (int i = 0; i < 12; ++i) sent &= audio.set_layer_gesture(i, {}) && audio.touch_layer(i);
        for (int i = 0; i < kSlots; ++i) sent &= audio.set_bow(i, 5 + i % 2, drop_of(0.1 * i, static_cast<float>(i) / 128.0f));
        for (int i = 0; i < kSlots; ++i) sent &= audio.set_bow_mask(i, 0x0FFFFFFFu);
        pump(audio, 480);
    }
    audio.set_playing(true);
    check(sent && pump(audio, 24000) > 0.01f, "Gotas: 128 con sus mascaras y doce capas caben en un solo bloque");

    for (int i = 1; i < kSlots; ++i) sent &= audio.clear_bow(i);
    const Score score = audio.snapshot(scene);
    bool found = false;
    for (const ScoreEvent& event : score.events) {
        if (const auto* bow = std::get_if<ScoreEvent::SetBow>(&event.action)) found = bow->slot == 0 && bow->layer == 5;
    }
    check(sent && found && score.bows.size() == 1 && score.bows[0].count == 1 && score.bows[0].phase_mask == 0x0FFFFFFFu, "Foto: las gotas vivas, con lo borrado");
    check(g_memory_ops == 0, "Memoria: cero asignaciones con gotas en render()");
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

    // Los tramos de una pieza (Scene::cues): solo se apunta lo que cambia, y antes que las capas.
    const auto cues_in = [](const Score& from) {
        std::vector<std::pair<int, bool>> found; // Papel, y si va delante de todas las capas
        bool layers_yet = false;
        for (const ScoreEvent& event : from.events) {
            layers_yet |= std::holds_alternative<ScoreEvent::AddLayer>(event.action);
            if (const auto* cues = std::get_if<ScoreEvent::SetCues>(&event.action)) found.emplace_back(cues->role, !layers_yet && !cues->enabled);
        }
        return found;
    };
    const bool none = cues_in(score).empty();
    check(audio.set_cues(2, false) && !audio.set_cues(5, false) && !audio.set_cues(-1, false), "Tramos: solo de papeles que existen");
    const auto freed = cues_in(audio.snapshot(scene));
    audio.set_cues(2, true);
    check(none && freed == std::vector<std::pair<int, bool>>{{2, true}} && cues_in(audio.snapshot(scene)).empty(), "Foto: el instrumento que no espera a sus tramos, delante de las capas");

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

// La repetición: el motor en vivo se congela y al volver sigue en la misma muestra.
void test_replay() {
    constexpr std::uint32_t kBlock = 480;
    const auto fill = [](AudioDevice& audio) {
        audio.set_variation(true, 5);
        for (int role = 0; role < 3; ++role) audio.add_stroke(role, role_layer(role), 0.3f * static_cast<float>(role) - 0.3f);
        audio.set_playing(true);
    };
    const auto listen = [](AudioDevice& audio, std::uint32_t frames) {
        std::vector<float> out(2 * static_cast<std::size_t>(frames));
        for (std::uint32_t n = 0; n < frames; n += kBlock) {
            g_count_memory = true;
            audio.render(out.data() + 2 * static_cast<std::size_t>(n), std::min(kBlock, frames - n));
            g_count_memory = false;
        }
        return out;
    };
    const auto top = [](const std::vector<float>& sound) {
        float peak = 0.0f;
        for (const float s : sound) peak = std::max(peak, std::abs(s));
        return peak;
    };
    const auto roughest = [](const std::vector<float>& sound) { // El mayor salto entre dos muestras seguidas de un canal
        float jump = 0.0f;
        for (std::size_t i = 2; i < sound.size(); ++i) jump = std::max(jump, std::abs(sound[i] - sound[i - 2]));
        return jump;
    };

    ScoreRecorder recorder(9);
    recorder.set_scene(*own_scene(0));
    for (std::size_t role = 0; role < 3; ++role) recorder.add_layer(role, role_layer(static_cast<int>(role)), 0.0f);
    recorder.finish(24.0); // 12 s y la cola
    Score reference = recorder.score();
    OfflineRenderer renderer(reference);
    std::vector<float> wanted(2 * 16 * 48000);
    renderer.render(wanted.data(), 16 * 48000);
    const auto sound = std::make_shared<ReplaySound>(recorder.score(), 48000, recorder.duration());
    check(sound->frames() == 16 * 48000 && sound->sample_rate() == 48000, "Repeticion: dura la pieza y su cola");

    AudioDevice audio, twin;
    fill(audio);
    fill(twin);
    const auto before = listen(audio, 48000);
    listen(twin, 48000);
    const double paused = beat(audio);
    const int memory = g_memory_ops;
    audio.play_replay(true); // Sin ninguna abierta no hace nada
    audio.open_replay(sound);
    const auto leaving = listen(audio, 4800);
    check(audio.in_replay() && std::all_of(leaving.end() - 2 * 4000, leaving.end(), [](float s) { return s == 0.0f; }) &&
              roughest(leaving) <= 1.2f * roughest(before) && beat(audio) - paused < 0.02,
          "Repeticion: el motor calla sin chasquido y se para");
    const double frozen = beat(audio);
    check(audio.replay_seconds() == 0.0, "Repeticion: espera al principio");

    audio.play_replay(true);
    while (sound->ready() < sound->frames() && !sound->failed()) std::this_thread::sleep_for(1ms);
    const auto heard = listen(audio, 2 * 48000);
    float worst = 0.0f;
    for (std::size_t i = 2 * 400; i < heard.size(); ++i) worst = std::max(worst, std::abs(heard[i] - wanted[i]));
    check(worst < 5.0e-5f && std::abs(audio.replay_seconds() - 2.0) < 1.0e-3, "Repeticion: se oye lo mismo que se exporta");
    const auto levels = sound->levels(45);
    check(*std::max_element(levels.begin(), levels.end()) > 0.01f && levels[7] == 0.0f && sound->levels(1u << 20)[0] == 0.0f,
          "Repeticion: sabe cuanto suena cada capa en cada paso");

    // Recorrerla a saltos seguidos, cada vez más juntos que su fundido.
    std::vector<float> scrubbed;
    for (int i = 0; i < 120; ++i) {
        audio.seek_replay(1.0 + 0.09 * (i * 37 % 120));
        if (i % 3 == 0) audio.seek_replay(2.0 + 0.05 * i);
        const auto part = listen(audio, i % 4 == 0 ? 96 : 700);
        scrubbed.insert(scrubbed.end(), part.begin(), part.end());
    }
    std::printf("[INFO] Salto entre muestras: %.4f al recorrer, %.4f al escuchar seguido\n", roughest(scrubbed), roughest(wanted));
    check(top(scrubbed) > 0.05f && roughest(scrubbed) < 1.5f * roughest(wanted), "Repeticion: recorrerla no da chasquidos");
    audio.seek_replay(7.5);
    check(audio.replay_seconds() == 7.5, "Repeticion: un salto se sabe antes de que suene");
    listen(audio, 960);
    check(std::abs(audio.replay_seconds() - 7.52) < 0.002, "  y despues sigue desde ahi");
    audio.set_muted(true);
    listen(audio, 4800);
    const double muted_at = audio.replay_seconds();
    check(top(listen(audio, 4800)) == 0.0f && std::abs(audio.replay_seconds() - muted_at - 0.1) < 1.0e-3, "Repeticion: el altavoz la calla y ella sigue");
    audio.set_muted(false);
    audio.play_replay(false);
    listen(audio, 4800);
    const double held = audio.replay_seconds();
    check(top(listen(audio, 4800)) == 0.0f && audio.replay_seconds() == held, "Repeticion: en pausa, silencio y quieta");
    audio.play_replay(true);
    audio.seek_replay(99.0);
    listen(audio, 9600);
    check(audio.replay_seconds() == 16.0 && top(listen(audio, 4800)) == 0.0f, "Repeticion: al final se queda en el final");
    audio.seek_replay(3.0);
    listen(audio, 4800);
    check(beat(audio) == frozen, "Repeticion: mientras tanto, el reloj en vivo no se mueve");

    const auto blank = std::make_shared<ReplaySound>(ScoreRecorder(1).score(), 48000, 4.0);
    while (blank->ready() < blank->frames()) std::this_thread::sleep_for(1ms); // Su hilo sí reserva,
    blank->cancel(); // y aún libera lo suyo después de avisar
    listen(audio, 4800);
    audio.open_replay(blank); // Una por otra, sin cerrarla
    const auto swapped = listen(audio, 9600);
    check(roughest(swapped) < 1.5f * roughest(wanted) && top({swapped.end() - 9600, swapped.end()}) == 0.0f && beat(audio) == frozen,
          "Repeticion: se cambia por otra sin que asome el motor");

    audio.close_replay();
    auto back = listen(audio, 9600);
    check(!audio.in_replay() && roughest(back) < 1.5f * roughest(wanted), "Repeticion: vuelve sin chasquido");
    const auto resumed = static_cast<std::uint32_t>(std::llround((beat(audio) - paused) * 24000.0));
    std::vector<float> same = listen(twin, resumed);
    const auto after = listen(audio, 48000), expected = listen(twin, 48000);
    check(after == expected, "Repeticion: el motor sigue como si nada, muestra a muestra");
    check(g_memory_ops == memory, "Repeticion: ni una reserva de memoria en el hilo de audio");

    // Leer por delante de lo que ya está tocado, y soltarla a medias.
    recorder.finish(4000.0);
    const auto endless = std::make_shared<ReplaySound>(recorder.score(), 48000, recorder.duration());
    audio.open_replay(endless);
    audio.play_replay(true);
    listen(audio, 960);
    audio.seek_replay(1900.0);
    check(top(listen(audio, 9600)) < 1.0f && std::abs(audio.replay_seconds() - 1900.0) < 0.001, "Repeticion: si aun no esta tocado, espera callada");
    audio.open_replay(sound); // Sin cerrar la anterior
    audio.play_replay(true);
    listen(audio, 9600);
    check(top(listen(audio, 48000)) > 0.02f, "Repeticion: se puede cambiar por otra en marcha");
    const auto begin = std::chrono::steady_clock::now();
    endless->cancel();
    check(std::chrono::steady_clock::now() - begin < 200ms && endless->ready() < endless->frames(), "Repeticion: se deja a medias al momento");
    audio.close_replay();
    listen(audio, 960);
}

// Medir no cambia ni una muestra, no reserva memoria y, apagado, no cuenta nada.
void test_meter() {
    AudioDevice plain, metered;
    for (AudioDevice* audio : {&plain, &metered}) {
        audio->set_variation(true, 7);
        paint(*audio);
        audio->set_playing(true);
    }
    pump(metered, 480);
    std::vector<float> a(2 * 480), b(2 * 480);
    plain.render(a.data(), 480);
    check(metered.read_meter().blocks == 0, "Medidor: apagado no cuenta nada");
    metered.set_metering(true);
    const int memory_before = g_memory_ops;
    bool same = true;
    g_count_memory = true;
    for (int i = 0; i < 200; ++i) {
        plain.render(a.data(), 480);
        metered.render(b.data(), 480);
        same &= a == b;
    }
    g_count_memory = false;
    check(same, "Medidor: el sonido es identico bit a bit");
    check(g_memory_ops == memory_before, "Medidor: no reserva memoria");
    const AudioMeterReading reading = metered.read_meter();
    std::printf("[INFO] %.1f %% de un nucleo, %.1f %% el peor bloque\n", 100.0 * reading.load, 100.0 * reading.worst);
    check(reading.blocks == 200 && reading.load > 0.0 && reading.worst >= reading.load, "Medidor: cuenta los bloques y lo que cuestan");
    check(reading.cuts == -1 && reading.latency_ms == -1.0, "Medidor: sin salida abierta no se inventa cortes ni latencia");
    check(metered.read_meter().blocks == 0, "Medidor: cada lectura empieza otra cuenta");

    AudioMeter meter;
    meter.add(2ms, 48, 48000); // 2 ms para un bloque de 1 ms
    meter.add(500us, 48, 48000);
    const AudioMeterReading late = meter.read();
    check(late.late == 1 && std::abs(late.load - 1.25) < 1e-6 && std::abs(late.worst - 2.0) < 1e-6, "Medidor: un bloque mas lento que su musica es tarde");
}

// El búfer de AAudio, imitado: ráfagas de 192 muestras (4 ms) y 2.400 de serie (50 ms).
void test_buffer_tuner() {
    constexpr int kBurst = 192, kUsual = 2400, kCapacity = 4800;
    constexpr double kTick = 0.02;
    int cuts = 0;
    const auto run = [&](BufferTuner& tuner, double load, double seconds) {
        int size = 0;
        for (double t = 0.0; t < seconds; t += kTick) size = tuner.next(BufferTuner::need_of(kBurst, load * kBurst), cuts, kTick);
        return size;
    };
    BufferTuner tuner;
    tuner.start(kBurst, kUsual, kCapacity, cuts, 48000.0);
    check(run(tuner, 0.2, 2.5) == kUsual, "Bufer: empieza con el del sistema y espera antes de bajar");
    const int light = run(tuner, 0.2, 15.0);
    check(light == 3 * kBurst, "Bufer: con poca carga baja a tres rafagas (12 ms en lugar de 50)");

    // Lo más que se ha medido en la tablet: un bloque que tarda un 130 % de lo que dura.
    const int heavy = tuner.next(BufferTuner::need_of(kBurst, 1.3 * kBurst), cuts, kTick);
    check(heavy > light && heavy >= kBurst + 1.3 * kBurst && heavy < kUsual, "Bufer: sube en el acto si un bloque cuesta mas, antes de cortarse");
    check(run(tuner, 0.2, 2.5) == heavy && run(tuner, 0.2, 10.0) == light, "Bufer: y vuelve a bajar cuando pasa un rato");
    check(tuner.next(BufferTuner::need_of(kBurst, 40.0 * kBurst), cuts, kTick) == kUsual, "Bufer: sin cortes nunca pasa del que da el sistema");
    run(tuner, 0.2, 15.0);

    ++cuts;
    const int after_cut = tuner.next(BufferTuner::need_of(kBurst, 0.2 * kBurst), cuts, kTick);
    check(after_cut == light + kBurst && run(tuner, 0.2, 60.0) == after_cut, "Bufer: un corte sube una rafaga y ya no se baja de ahi");
    for (int i = 0; i < 100; ++i) tuner.next(0.0, ++cuts, kTick);
    check(run(tuner, 0.2, 1.0) == kCapacity, "Bufer: con cortes seguidos llega hasta la capacidad, no mas");

    BufferTuner coarse; // Un sistema con ráfagas de 20 ms y solo dos en su búfer
    cuts = 0;
    coarse.start(960, 1920, 3840, 0, 48000.0);
    for (int i = 0; i < 1000; ++i) coarse.next(BufferTuner::need_of(960, 300), 0, kTick);
    check(coarse.next(BufferTuner::need_of(960, 300), 0, kTick) == 1920, "Bufer: si ya es el minimo, no se toca");
}

void test_live(AudioBackend backend) {
    AudioDevice audio;
    audio.set_muted(true); // Antes de abrir: por la salida real no sale nada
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
    test_seed();
    test_gesture();
    test_mask();
    test_muting();
    test_bows();
    test_plucks();
    test_mute();
    test_snapshot();
    test_export();
    test_replay();
    test_meter();
    test_buffer_tuner();
    test_live(AudioBackend::Null);
    if (argc > 1 && std::strcmp(argv[1], "system") == 0) test_live(AudioBackend::System);
    std::printf("\n%s (%d fallos)\n", g_failures == 0 ? "TODO CORRECTO" : "HAY FALLOS", g_failures);
    return g_failures == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}
