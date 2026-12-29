#include "chroma/audio_device.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <random>
#include <thread>
#include <utility>
#include <vector>

#include "chroma/spsc_queue.h"
#include "miniaudio.h"
#include "output_tuner.h"
#include "stream_health.h"

namespace chroma {
namespace {

constexpr std::uint32_t kPreferredSampleRate = 48000;
// Por encima, la convolución de la caja se dispara sin ganancia audible.
constexpr std::uint32_t kMaxSampleRate = 96000;
constexpr double kFadeOutSeconds = 0.005;
constexpr double kMuteSeconds = 0.03;
constexpr auto kFadeOutTimeout = std::chrono::milliseconds(200);

enum class CommandType : std::uint8_t { Play, Stop, AddStroke, RemoveStroke, TouchLayer, SetGesture, SetMask, SetLayerMuted, ClearStrokes, SetBpm, SetScene, SetSeed, SetCues, LowerBow, LiftBow, SetBow, SetBowMask, SetBowMuted, ClearBow, SetFeel };

struct Command {
    CommandType type = CommandType::Stop;
    std::uint8_t layer = 0; // En SetCues, el papel
    std::uint8_t slot = 0; // Posición en stroke_slots, en scene_slots o en bow_slots
    std::uint8_t bow = 0;  // Sitio del trazo de arco en el motor
    Tone tone = Tone::Natural;
    double bpm = 0.0;
    LayerGesture gesture; // Unos pocos números: viajan en la propia cola
    std::uint32_t mask = 0;
    std::uint32_t seed = 0;
    bool enabled = false; // En SetLayerMuted y SetBowMuted, si se apaga
    BowPoint at;           // En LowerBow, dónde se apoya
    float peak = 0.0f;     // En LiftBow, lo más que se ha apretado
    PluckFeel feel;
};

// Los datos de un trazo, de un gesto de arco o de una escena no viajan por la cola: el hilo de control rellena
// un slot libre y el de audio lo marca como libre tras copiarlo.
struct StrokeSlot {
    std::atomic<bool> busy{false};
    LayerConfig config;
};
struct SceneSlot {
    std::atomic<bool> busy{false};
    Scene scene;
};
struct BowSlot {
    std::atomic<bool> busy{false};
    BowStroke stroke;
};

// Al abrir una obra o deshacer la papelera llegan de golpe todos los arcos y las gotas sueltas, más lo que ya estuviera de camino.
constexpr std::size_t kBowSlots = kMaxBowStrokes + 16;
constexpr std::size_t kQueueSize = 512;
static_assert(kBowSlots <= 256); // Command::slot

template <typename Slots>
auto find_free(Slots& slots) {
    return std::find_if(slots.begin(), slots.end(),
                        [](const auto& slot) { return !slot.busy.load(std::memory_order_acquire); });
}

// 48 kHz si el dispositivo lo admite; si no, su frecuencia nativa.
std::uint32_t choose_sample_rate(const ma_device_info& info) {
    std::uint32_t native = 0;
    for (ma_uint32 i = 0; i < info.nativeDataFormatCount; ++i) {
        const std::uint32_t rate = info.nativeDataFormats[i].sampleRate;
        if (rate == 0 || rate == kPreferredSampleRate) return kPreferredSampleRate;
        if (native == 0) native = rate;
    }
    return native == 0 || native > kMaxSampleRate ? kPreferredSampleRate : native;
}

// Un punto de lectura de la repetición, con su rampa.
struct ReplayHead {
    std::uint64_t at = 0;
    float gain = 0.0f;
};

} // namespace

struct AudioDevice::Impl {
    Engine engine;
    SpscQueue<Command, kQueueSize> commands;
    std::array<StrokeSlot, 16> stroke_slots;
    std::array<SceneSlot, 4> scene_slots;
    std::array<BowSlot, kBowSlots> bow_slots;

    // Solo del hilo de control.
    std::array<bool, Engine::kMaxLayers> layer_used{};
    std::array<LayerConfig, Engine::kMaxLayers> sent{}; // Lo que toca cada capa ocupada, con su gesto y su máscara
    std::array<std::uint32_t, Engine::kMaxLayers> birth{}; // Y su turno de llegada
    std::uint32_t births = 0;
    static constexpr int kNoLayer = -1;
    std::array<BowStroke, kMaxBowStrokes> bows; // Los gestos puestos, con su máscara
    std::array<int, kMaxBowStrokes> bow_layers; // Y su capa, o kNoLayer
    std::array<bool, kRoleCount> heeds_cues{true, true, true, true, true};
    float peak = 0.0f; // Lo más que se ha apretado en el toque de ahora
    std::uint32_t seed = std::random_device{}();
    double bpm = 120.0;
    ma_context context{};
    ma_device device{};
    bool open = false;
    AudioDeviceInfo info;
    std::string error;
    AudioMeter meter;
    OutputTuner tuner;
    std::uint32_t open_rate = kPreferredSampleRate; // La del motor. Cambia solo con el dispositivo cerrado

    // Fundido de cierre: el control pide silencio y el hilo de audio confirma.
    std::atomic<bool> fade_requested{false};
    std::atomic<bool> silent{false};
    float fade_gain = 1.0f; // Solo del hilo de audio
    float fade_step = 0.0f;

    std::atomic<bool> muted{false};
    float mute_gain = 1.0f; // Solo del hilo de audio
    float mute_step = static_cast<float>(1.0 / (kMuteSeconds * kPreferredSampleRate));

    // Repetición. `replay` la mantiene viva; el hilo de audio publica en `replay_held` la que está leyendo.
    std::shared_ptr<const ReplaySound> replay, retired;
    std::atomic<const ReplaySound*> replay_wanted{nullptr};
    std::atomic<const ReplaySound*> replay_held{nullptr};
    std::atomic<bool> replay_playing{false};
    std::atomic<std::uint64_t> replay_target{0}; // Turno del salto (16 bits) y muestra (48): un solo valor, siempre coherente
    std::atomic<std::uint64_t> replay_jumped{0}; // El último salto atendido
    std::atomic<std::uint64_t> replay_at{0};
    ReplayHead head, leaving; // Solo del hilo de audio: el que suena y el que se apaga tras un salto
    float live_gain = 1.0f;
    float replay_step = static_cast<float>(1.0 / (kReplayFadeSeconds * kPreferredSampleRate));

    // Sin preparar, el motor no tiene líneas de retardo y no se puede procesar.
    Impl() {
        bow_layers.fill(kNoLayer);
        engine.set_variation(true, seed);
        engine.prepare(kPreferredSampleRate, bpm);
    }

    // Hilo consumidor: el de audio, o el de control con el dispositivo cerrado.
    void apply_commands() noexcept {
        Command command;
        while (commands.pop(command)) {
            switch (command.type) {
                case CommandType::Play: engine.set_playing(true); break;
                case CommandType::Stop: engine.set_playing(false); break;
                case CommandType::AddStroke: {
                    StrokeSlot& slot = stroke_slots[command.slot];
                    engine.set_layer(command.layer, slot.config);
                    slot.busy.store(false, std::memory_order_release);
                    break;
                }
                case CommandType::RemoveStroke: engine.clear_layer(command.layer); break;
                case CommandType::TouchLayer: engine.touch_layer(command.layer); break;
                case CommandType::SetGesture: engine.set_gesture(command.layer, command.gesture); break;
                case CommandType::SetMask: engine.set_phase_mask(command.layer, command.mask); break;
                case CommandType::SetLayerMuted: engine.set_layer_muted(command.layer, command.enabled); break;
                case CommandType::ClearStrokes:
                    for (std::size_t i = 0; i < Engine::kMaxLayers; ++i) engine.clear_layer(i);
                    break;
                case CommandType::SetBpm: engine.set_bpm(command.bpm); break;
                case CommandType::SetSeed: engine.set_variation(true, command.seed); break;
                case CommandType::SetCues: engine.set_cues(command.layer, command.enabled); break;
                case CommandType::LowerBow: engine.lower_bow(command.bow, command.layer, command.tone, command.at); break;
                case CommandType::LiftBow: engine.lift_bow(command.peak); break;
                case CommandType::SetFeel: engine.set_pluck_feel(command.feel); break;
                case CommandType::SetBow: {
                    BowSlot& slot = bow_slots[command.slot];
                    engine.set_bow(command.bow, command.layer, slot.stroke);
                    slot.busy.store(false, std::memory_order_release);
                    break;
                }
                case CommandType::SetBowMask: engine.set_bow_mask(command.bow, command.mask); break;
                case CommandType::SetBowMuted: engine.set_bow_muted(command.bow, command.enabled); break;
                case CommandType::ClearBow: engine.clear_bow(command.bow); break;
                case CommandType::SetScene: {
                    SceneSlot& slot = scene_slots[command.slot];
                    engine.set_scene(slot.scene);
                    slot.busy.store(false, std::memory_order_release);
                    break;
                }
            }
        }
    }

    bool send(const Command& command) noexcept {
        if (!commands.push(command)) return false;
        if (!open) apply_commands();
        return true;
    }

    bool fail(const char* step, ma_result result) {
        error = std::string(step) + ": " + ma_result_description(result);
        return false;
    }

    void process_replay(float* out, std::uint32_t frames, const ReplaySound& sound, bool stays) noexcept;
    void retire(std::shared_ptr<const ReplaySound> sound, bool running);
    // El motor o la repetición, y el paso de uno a otra.
    void process(float* out, std::uint32_t frames) noexcept;
    void render(float* interleaved_stereo, std::uint32_t frames) noexcept;

    void close() {
        if (!open) return;
        tuner.stop();
        if (ma_device_is_started(&device)) {
            fade_requested.store(true, std::memory_order_release);
            const auto deadline = std::chrono::steady_clock::now() + kFadeOutTimeout;
            while (!silent.load(std::memory_order_acquire) &&
                   std::chrono::steady_clock::now() < deadline) {
                std::this_thread::sleep_for(std::chrono::milliseconds(1));
            }
        }
        ma_device_uninit(&device); // Espera a que termine el hilo de audio
        ma_context_uninit(&context);
        open = false;
        replay_held = nullptr; // Ya no hay hilo de audio
        live_gain = 1.0f;
        apply_commands();
        engine.set_playing(false);
    }
};

AudioDevice::AudioDevice() : impl_(std::make_unique<Impl>()) {}
AudioDevice::~AudioDevice() { impl_->close(); }

bool AudioDevice::start(AudioBackend backend) {
    Impl& s = *impl_;
    if (is_running()) return true;
    s.close(); // El dispositivo pudo pararse solo, p. ej. al desconectarlo
    s.error.clear();

    const ma_backend null_backend = ma_backend_null;
    const bool use_null = backend == AudioBackend::Null;
    ma_result result =
        ma_context_init(use_null ? &null_backend : nullptr, use_null ? 1 : 0, nullptr, &s.context);
    if (result != MA_SUCCESS) return s.fail("No se pudo iniciar el sistema de audio", result);

    ma_device_info device_info{};
    result = ma_context_get_device_info(&s.context, ma_device_type_playback, nullptr, &device_info);
    if (result != MA_SUCCESS) {
        ma_context_uninit(&s.context);
        return s.fail("No hay dispositivo de salida", result);
    }

    ma_device_config config = ma_device_config_init(ma_device_type_playback);
    config.playback.format = ma_format_f32;
    config.playback.channels = 2;
    config.sampleRate = choose_sample_rate(device_info);
    config.performanceProfile = ma_performance_profile_low_latency;
    config.wasapi.usage = ma_wasapi_usage_pro_audio;
    // El motor escribe todas las muestras, nunca pasa de 0 dBFS y admite bloques
    // de cualquier tamaño: sobran el silencio previo, el recorte y el buffer intermedio.
    config.noPreSilencedOutputBuffer = MA_TRUE;
    config.noClip = MA_TRUE;
    config.noFixedSizedCallback = MA_TRUE;
    config.pUserData = this;
    config.dataCallback = [](ma_device* device, void* output, const void*, ma_uint32 frames) {
        static_cast<AudioDevice*>(device->pUserData)->render(static_cast<float*>(output), frames);
    };
    result = ma_device_init(&s.context, &config, &s.device);
    if (result != MA_SUCCESS) {
        ma_context_uninit(&s.context);
        return s.fail("No se pudo abrir el dispositivo", result);
    }

    s.engine.prepare(s.device.sampleRate, s.bpm);
    s.open_rate = s.device.sampleRate;
    s.fade_requested.store(false, std::memory_order_relaxed);
    s.silent.store(false, std::memory_order_relaxed);
    s.fade_gain = 1.0f;
    s.fade_step = static_cast<float>(1.0 / (kFadeOutSeconds * s.device.sampleRate));
    s.mute_gain = s.muted.load(std::memory_order_relaxed) ? 0.0f : 1.0f;
    s.mute_step = static_cast<float>(1.0 / (kMuteSeconds * s.device.sampleRate));
    s.replay_step = static_cast<float>(1.0 / (kReplayFadeSeconds * s.device.sampleRate));
    s.open = true;

    result = ma_device_start(&s.device);
    if (result != MA_SUCCESS) {
        s.close();
        return s.fail("No se pudo arrancar el dispositivo", result);
    }
    s.info = {device_info.name,
              ma_get_backend_name(s.context.backend),
              s.device.sampleRate,
              s.device.playback.internalSampleRate,
              s.device.playback.internalPeriodSizeInFrames,
              s.device.playback.internalPeriods};
    s.tuner.start(s.device);
    return true;
}

bool AudioDevice::set_variation(bool enabled, std::uint32_t seed) {
    if (impl_->open) return false;
    impl_->engine.set_variation(enabled, seed);
    impl_->seed = seed;
    return true;
}

std::uint32_t AudioDevice::variation_seed() const { return impl_->seed; }

bool AudioDevice::set_variation_seed(std::uint32_t seed) {
    if (!impl_->send({.type = CommandType::SetSeed, .seed = seed})) return false;
    impl_->seed = seed;
    return true;
}

void AudioDevice::stop() { impl_->close(); }

bool AudioDevice::is_running() const {
    return impl_->open && ma_device_is_started(&impl_->device);
}
const AudioDeviceInfo& AudioDevice::info() const { return impl_->info; }
const std::string& AudioDevice::last_error() const { return impl_->error; }

bool AudioDevice::set_playing(bool playing) {
    return impl_->send({.type = playing ? CommandType::Play : CommandType::Stop});
}

bool AudioDevice::set_bpm(double bpm) {
    if (!(bpm >= Engine::kMinBpm && bpm <= Engine::kMaxBpm)) return false;
    if (!impl_->send({.type = CommandType::SetBpm, .bpm = bpm})) return false;
    impl_->bpm = bpm;
    return true;
}

void AudioDevice::set_muted(bool muted) { impl_->muted.store(muted, std::memory_order_relaxed); }

bool AudioDevice::set_scene(const Scene& scene) {
    Impl& s = *impl_;
    if (!(scene.bpm >= Engine::kMinBpm && scene.bpm <= Engine::kMaxBpm)) return false;
    if (!is_complete(scene)) return false;
    const auto slot = find_free(s.scene_slots);
    if (slot == s.scene_slots.end()) return false;
    slot->scene = scene;
    slot->busy.store(true, std::memory_order_relaxed); // Lo publica el push de la cola
    if (!s.send({.type = CommandType::SetScene,
                 .slot = static_cast<std::uint8_t>(slot - s.scene_slots.begin())})) {
        slot->busy.store(false, std::memory_order_relaxed);
        return false;
    }
    s.bpm = scene.bpm;
    return true;
}

int AudioDevice::add_stroke(const LayerConfig& config) {
    const auto& used = impl_->layer_used;
    const auto free = std::find(used.begin(), used.end(), false);
    if (free == used.end()) return -1;
    const int layer = static_cast<int>(free - used.begin());
    return add_stroke(layer, config) ? layer : -1;
}

bool AudioDevice::add_stroke(int layer, const LayerConfig& config, float pan) {
    Impl& s = *impl_;
    if (!is_playable(config)) return false;
    if (layer < 0 || layer >= static_cast<int>(Engine::kMaxLayers)) return false;
    const auto index = static_cast<std::size_t>(layer);
    if (s.layer_used[index]) return false;
    const auto slot = find_free(s.stroke_slots);
    if (slot == s.stroke_slots.end()) return false;

    // Antes de enviar la orden: la capa parte de estos valores en cuanto empieza.
    const LayerModulation defaults;
    LayerModulation& target = s.engine.modulation(index);
    target.filter_cutoff = defaults.filter_cutoff.load();
    target.reverb_send = defaults.reverb_send.load();
    target.tremolo = defaults.tremolo.load();
    target.pitch_wobble = defaults.pitch_wobble.load();
    target.expression = defaults.expression.load();
    target.spread = defaults.spread.load();
    target.send_water = defaults.send_water.load();
    target.send_echo = defaults.send_echo.load();
    target.send_breeze = defaults.send_breeze.load();
    target.pan = pan;

    slot->config = config;
    slot->busy.store(true, std::memory_order_relaxed); // Lo publica el push de la cola
    if (!s.send({.type = CommandType::AddStroke,
                 .layer = static_cast<std::uint8_t>(index),
                 .slot = static_cast<std::uint8_t>(slot - s.stroke_slots.begin())})) {
        slot->busy.store(false, std::memory_order_relaxed);
        return false;
    }
    s.layer_used[index] = true;
    s.sent[index] = config;
    s.birth[index] = ++s.births;
    return true;
}

bool AudioDevice::remove_stroke(int layer) {
    if (!modulation(layer)) return false;
    if (!impl_->send({.type = CommandType::RemoveStroke, .layer = static_cast<std::uint8_t>(layer)})) {
        return false;
    }
    impl_->layer_used[static_cast<std::size_t>(layer)] = false;
    std::replace(impl_->bow_layers.begin(), impl_->bow_layers.end(), layer, Impl::kNoLayer); // Se van con ella
    return true;
}

bool AudioDevice::touch_layer(int layer) {
    return modulation(layer) &&
           impl_->send({.type = CommandType::TouchLayer, .layer = static_cast<std::uint8_t>(layer)});
}

bool AudioDevice::set_layer_gesture(int layer, const LayerGesture& gesture) {
    if (!modulation(layer) ||
        !impl_->send({.type = CommandType::SetGesture, .layer = static_cast<std::uint8_t>(layer), .gesture = gesture})) {
        return false;
    }
    impl_->sent[static_cast<std::size_t>(layer)].gesture = gesture;
    return true;
}

bool AudioDevice::set_layer_mask(int layer, std::uint32_t mask) {
    if (mask == 0) return remove_stroke(layer);
    if (!modulation(layer) ||
        !impl_->send({.type = CommandType::SetMask, .layer = static_cast<std::uint8_t>(layer), .mask = mask})) {
        return false;
    }
    impl_->sent[static_cast<std::size_t>(layer)].phase_mask = mask;
    return true;
}

bool AudioDevice::set_layer_muted(int layer, bool muted) {
    if (!modulation(layer) ||
        !impl_->send({.type = CommandType::SetLayerMuted, .layer = static_cast<std::uint8_t>(layer), .enabled = muted})) {
        return false;
    }
    impl_->sent[static_cast<std::size_t>(layer)].muted = muted;
    return true;
}

bool AudioDevice::clear_strokes() {
    if (!impl_->send({.type = CommandType::ClearStrokes})) return false;
    impl_->layer_used.fill(false);
    impl_->bow_layers.fill(Impl::kNoLayer);
    return true;
}

// --- Trazos de arco -----------------------------------------------------------------------

namespace {
bool is_bow_slot(int slot) { return slot >= 0 && slot < static_cast<int>(kMaxBowStrokes); }
} // namespace

bool AudioDevice::lower_bow(int slot, int layer, Tone tone, float height, float pressure, float pan) {
    Impl& s = *impl_;
    if (!is_bow_slot(slot) || !modulation(layer) || !s.sent[static_cast<std::size_t>(layer)].bowed) return false;
    s.peak = 0.0f;
    move_bow(height, pressure, pan); // Antes: la nota parte de aquí
    if (!s.send({.type = CommandType::LowerBow, .layer = static_cast<std::uint8_t>(layer), .bow = static_cast<std::uint8_t>(slot), .tone = tone, .at = {0.0f, height, pressure, pan}})) return false;
    s.bow_layers[static_cast<std::size_t>(slot)] = Impl::kNoLayer; // Lo que hubiera ahí, fuera
    return true;
}

void AudioDevice::move_bow(float height, float pressure, float pan) {
    BowHand& hand = impl_->engine.bow_hand();
    impl_->peak = std::max(impl_->peak, pressure);
    hand.peak.store(impl_->peak, std::memory_order_relaxed);
    hand.height.store(height, std::memory_order_relaxed);
    hand.pressure.store(pressure, std::memory_order_relaxed);
    hand.pan.store(pan, std::memory_order_relaxed);
}

bool AudioDevice::lift_bow() { return impl_->send({.type = CommandType::LiftBow, .peak = impl_->peak}); }

bool AudioDevice::set_pluck_feel(const PluckFeel& feel) { return impl_->send({.type = CommandType::SetFeel, .feel = feel}); }

bool AudioDevice::set_bow(int slot, int layer, const BowStroke& stroke) {
    Impl& s = *impl_;
    if (!is_bow_slot(slot) || !modulation(layer) || !s.sent[static_cast<std::size_t>(layer)].bowed) return false;
    BowStroke limited = stroke;
    if (!limit_bow(limited, plucks(s.sent[static_cast<std::size_t>(layer)]))) return false;
    const auto free = find_free(s.bow_slots);
    if (free == s.bow_slots.end()) return false;
    free->stroke = limited;
    free->busy.store(true, std::memory_order_relaxed); // Lo publica el push de la cola
    if (!s.send({.type = CommandType::SetBow,
                 .layer = static_cast<std::uint8_t>(layer),
                 .slot = static_cast<std::uint8_t>(free - s.bow_slots.begin()),
                 .bow = static_cast<std::uint8_t>(slot)})) {
        free->busy.store(false, std::memory_order_relaxed);
        return false;
    }
    s.bows[static_cast<std::size_t>(slot)] = limited;
    s.bow_layers[static_cast<std::size_t>(slot)] = layer;
    return true;
}

bool AudioDevice::set_bow_mask(int slot, std::uint32_t mask) {
    if (mask == 0) return clear_bow(slot);
    Impl& s = *impl_;
    if (!is_bow_slot(slot) || s.bow_layers[static_cast<std::size_t>(slot)] == Impl::kNoLayer) return false;
    if (!s.send({.type = CommandType::SetBowMask, .bow = static_cast<std::uint8_t>(slot), .mask = mask})) return false;
    s.bows[static_cast<std::size_t>(slot)].phase_mask = mask;
    return true;
}

bool AudioDevice::set_bow_muted(int slot, bool muted) {
    Impl& s = *impl_;
    if (!is_bow_slot(slot) || s.bow_layers[static_cast<std::size_t>(slot)] == Impl::kNoLayer) return false;
    if (!s.send({.type = CommandType::SetBowMuted, .bow = static_cast<std::uint8_t>(slot), .enabled = muted})) return false;
    s.bows[static_cast<std::size_t>(slot)].muted = muted;
    return true;
}

bool AudioDevice::clear_bow(int slot) {
    Impl& s = *impl_;
    if (!is_bow_slot(slot) || s.bow_layers[static_cast<std::size_t>(slot)] == Impl::kNoLayer) return false;
    if (!s.send({.type = CommandType::ClearBow, .bow = static_cast<std::uint8_t>(slot)})) return false;
    s.bow_layers[static_cast<std::size_t>(slot)] = Impl::kNoLayer;
    return true;
}

bool AudioDevice::set_cues(int role, bool enabled) {
    if (role < 0 || role >= kRoleCount) return false;
    if (!impl_->send({.type = CommandType::SetCues, .layer = static_cast<std::uint8_t>(role), .enabled = enabled})) return false;
    impl_->heeds_cues[static_cast<std::size_t>(role)] = enabled;
    return true;
}

LayerModulation* AudioDevice::modulation(int layer) {
    if (layer < 0 || layer >= static_cast<int>(Engine::kMaxLayers)) return nullptr;
    const auto index = static_cast<std::size_t>(layer);
    return impl_->layer_used[index] ? &impl_->engine.modulation(index) : nullptr;
}

void AudioDevice::set_instrument_level(Instrument instrument, float level) {
    impl_->engine.instrument_level(instrument).store(level, std::memory_order_relaxed);
}

Score AudioDevice::snapshot(const Scene& scene) const {
    Impl& s = *impl_;
    Score score;
    score.seed = s.seed;
    score.sample_rate = s.open ? s.device.sampleRate : kPreferredSampleRate;
    score.beats = piece_beats(scene);
    score.scenes.push_back(scene);
    score.events.push_back({0.0, ScoreEvent::SetScene{0}});
    for (int i = 0; i < kInstrumentCount; ++i) {
        const auto instrument = static_cast<Instrument>(i);
        score.events.push_back({0.0, ScoreEvent::SetLevel{instrument, s.engine.instrument_level(instrument).load(std::memory_order_relaxed)}});
    }
    for (int role = 0; role < kRoleCount; ++role) {
        if (!s.heeds_cues[static_cast<std::size_t>(role)]) score.events.push_back({0.0, ScoreEvent::SetCues{role, false}});
    }
    std::vector<std::size_t> order; // Cada capa improvisa según el turno en que llegó
    for (std::size_t i = 0; i < Engine::kMaxLayers; ++i) {
        if (s.layer_used[i]) order.push_back(i);
    }
    std::sort(order.begin(), order.end(), [&](std::size_t a, std::size_t b) { return s.birth[a] < s.birth[b]; });
    for (const std::size_t i : order) {
        score.events.push_back({0.0, ScoreEvent::AddLayer{i, score.layers.size(), ModulationValues(s.engine.modulation(i))}});
        score.layers.push_back(s.sent[i]);
    }
    for (std::size_t slot = 0; slot < s.bows.size(); ++slot) {
        if (s.bow_layers[slot] == Impl::kNoLayer) continue;
        score.events.push_back({0.0, ScoreEvent::SetBow{slot, static_cast<std::size_t>(s.bow_layers[slot]), score.bows.size()}});
        score.bows.push_back(s.bows[slot]);
    }
    return score;
}

void AudioDevice::set_metering(bool on) { impl_->meter.turn_on(on); }
void AudioDevice::set_buffer_tuning(bool on) { impl_->tuner.turn_on(on); }

AudioMeterReading AudioDevice::read_meter() {
    AudioMeterReading reading = impl_->meter.read();
    if (is_running()) read_stream_health(impl_->device, reading);
    return reading;
}

const EngineFeedback& AudioDevice::feedback() const { return impl_->engine.feedback(); }

std::uint32_t AudioDevice::sample_rate() const { return impl_->open ? impl_->device.sampleRate : kPreferredSampleRate; }

// --- Repetición ---------------------------------------------------------------------------

namespace {
constexpr int kFrameBits = 48;
constexpr std::uint64_t kFrameMask = (std::uint64_t{1} << kFrameBits) - 1;
} // namespace

// Espera a que el hilo de audio deje de leer la que había, unos bloques. Se guarda hasta el siguiente cambio: si justo
// ahora la estuviera cogiendo, la soltará en su próximo bloque.
void AudioDevice::Impl::retire(std::shared_ptr<const ReplaySound> sound, bool running) {
    if (!sound) return;
    const auto deadline = std::chrono::steady_clock::now() + kFadeOutTimeout;
    while (running && replay_held.load(std::memory_order_acquire) == sound.get() && std::chrono::steady_clock::now() < deadline) {
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    retired = std::move(sound);
}

void AudioDevice::open_replay(std::shared_ptr<const ReplaySound> sound) {
    Impl& s = *impl_;
    auto before = std::exchange(s.replay, std::move(sound));
    s.replay_playing = false;
    seek_replay(0.0);
    s.replay_wanted.store(s.replay.get(), std::memory_order_release);
    s.retire(std::move(before), is_running());
}

void AudioDevice::close_replay() {
    Impl& s = *impl_;
    s.replay_wanted.store(nullptr, std::memory_order_release);
    s.retire(std::move(s.replay), is_running());
    s.replay.reset();
}

bool AudioDevice::in_replay() const { return impl_->replay_wanted.load(std::memory_order_relaxed) != nullptr; }

void AudioDevice::play_replay(bool playing) { impl_->replay_playing.store(playing, std::memory_order_relaxed); }

void AudioDevice::seek_replay(double seconds) {
    Impl& s = *impl_;
    if (!s.replay) return;
    const auto frame = std::min(static_cast<std::uint64_t>(std::max(seconds, 0.0) * s.replay->sample_rate()), s.replay->frames());
    const std::uint64_t turn = (s.replay_target.load(std::memory_order_relaxed) >> kFrameBits) + 1;
    s.replay_target.store(turn << kFrameBits | (frame & kFrameMask), std::memory_order_release);
}

double AudioDevice::replay_seconds() const {
    const Impl& s = *impl_;
    if (!s.replay) return 0.0;
    const std::uint64_t target = s.replay_target.load(std::memory_order_relaxed);
    const bool arrived = s.replay_jumped.load(std::memory_order_acquire) == target;
    return static_cast<double>(arrived ? s.replay_at.load(std::memory_order_relaxed) : target & kFrameMask) / s.replay->sample_rate();
}

void AudioDevice::Impl::process(float* out, std::uint32_t frames) noexcept {
    const ReplaySound* const wanted = replay_wanted.load(std::memory_order_acquire);
    const ReplaySound* const held = replay_held.load(std::memory_order_relaxed);
    if (!wanted && !held && live_gain == 1.0f) { // Lo de siempre
        engine.process(out, frames);
        return;
    }
    if (held) {
        process_replay(out, frames, *held, held == wanted);
        return;
    }
    // El motor se apaga y se para en esa misma muestra, o vuelve a entrar desde ella.
    const float step = wanted ? -replay_step : replay_step;
    std::uint32_t sounding = frames;
    if (wanted) sounding = std::min(frames, static_cast<std::uint32_t>(std::ceil(live_gain / replay_step)));
    engine.process(out, sounding);
    for (std::uint32_t n = 0; n < sounding; ++n) {
        live_gain = std::clamp(live_gain + step, 0.0f, 1.0f);
        out[2 * n] *= live_gain;
        out[2 * n + 1] *= live_gain;
    }
    std::fill(out + 2 * static_cast<std::size_t>(sounding), out + 2 * static_cast<std::size_t>(frames), 0.0f);
    if (wanted && live_gain == 0.0f) {
        head = leaving = {};
        replay_held.store(wanted, std::memory_order_release);
    }
}

void AudioDevice::Impl::process_replay(float* out, std::uint32_t frames, const ReplaySound& sound, bool stays) noexcept {
    const std::uint64_t target = replay_target.load(std::memory_order_acquire);
    const bool playing = stays && replay_playing.load(std::memory_order_relaxed);
    const std::uint64_t ready = sound.ready();
    // Si se acerca a lo que aún no está escrito, se apaga a tiempo y espera ahí.
    const auto ramp = static_cast<std::uint64_t>(std::ceil(1.0f / replay_step)) + 1;
    const std::uint64_t edge = ready >= sound.frames() ? ready : (ready > ramp ? ready - ramp : 0);
    bool jump = target != replay_jumped.load(std::memory_order_relaxed);
    const auto play = [&](ReplayHead& from, bool on, float& left, float& right) {
        from.gain = std::clamp(from.gain + (on ? replay_step : -replay_step), 0.0f, 1.0f);
        if (from.gain == 0.0f || from.at >= ready) return;
        float l = 0.0f, r = 0.0f;
        sound.read(from.at++, l, r);
        left += l * from.gain;
        right += r * from.gain;
    };
    for (std::uint32_t n = 0; n < frames; ++n) {
        if (jump && leaving.gain == 0.0f) { // Con otro salto a medio apagar, espera: son 8 ms
            leaving = head;
            head = {target & kFrameMask, 0.0f};
            jump = false;
            replay_jumped.store(target, std::memory_order_release);
        }
        float left = 0.0f, right = 0.0f;
        play(head, playing && head.at < edge, left, right);
        if (leaving.gain > 0.0f) play(leaving, false, left, right);
        out[2 * n] = left;
        out[2 * n + 1] = right;
    }
    replay_at.store(head.at, std::memory_order_relaxed);
    if (!stays && head.gain == 0.0f && leaving.gain == 0.0f) replay_held.store(nullptr, std::memory_order_release);
}

void AudioDevice::render(float* interleaved_stereo, std::uint32_t frames) noexcept {
    Impl& s = *impl_;
    if (!s.meter.is_on() && !s.tuner.is_watching()) {
        s.render(interleaved_stereo, frames);
        return;
    }
    const auto began = AudioMeter::Clock::now();
    s.render(interleaved_stereo, frames);
    const auto spent = AudioMeter::Clock::now() - began;
    if (s.meter.is_on()) s.meter.add(spent, frames, s.open_rate);
    if (s.tuner.is_watching()) s.tuner.add(std::chrono::duration<double>(spent).count(), frames, s.open_rate);
}

void AudioDevice::Impl::render(float* interleaved_stereo, std::uint32_t frames) noexcept {
    Impl& s = *this;
    s.apply_commands();
    s.process(interleaved_stereo, frames);

    const bool hushed = s.muted.load(std::memory_order_relaxed);
    if (hushed || s.mute_gain < 1.0f) {
        const float step = hushed ? -s.mute_step : s.mute_step;
        for (std::uint32_t n = 0; n < frames; ++n) {
            s.mute_gain = std::clamp(s.mute_gain + step, 0.0f, 1.0f);
            interleaved_stereo[2 * n] *= s.mute_gain;
            interleaved_stereo[2 * n + 1] *= s.mute_gain;
        }
    }

    if (!s.fade_requested.load(std::memory_order_acquire)) return;
    for (std::uint32_t n = 0; n < frames; ++n) {
        s.fade_gain = std::max(0.0f, s.fade_gain - s.fade_step);
        interleaved_stereo[2 * n] *= s.fade_gain;
        interleaved_stereo[2 * n + 1] *= s.fade_gain;
    }
    if (s.fade_gain == 0.0f) s.silent.store(true, std::memory_order_release);
}

} // namespace chroma
