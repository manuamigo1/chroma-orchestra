#include "chroma/audio_device.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <random>
#include <thread>
#include <vector>

#include "chroma/spsc_queue.h"
#include "miniaudio.h"

namespace chroma {
namespace {

constexpr std::uint32_t kPreferredSampleRate = 48000;
// Por encima, la convolución de la caja se dispara sin ganancia audible.
constexpr std::uint32_t kMaxSampleRate = 96000;
constexpr double kFadeOutSeconds = 0.005;
constexpr double kMuteSeconds = 0.03;
constexpr auto kFadeOutTimeout = std::chrono::milliseconds(200);

enum class CommandType : std::uint8_t { Play, Stop, AddStroke, RemoveStroke, TouchLayer, SetGesture, SetMask, ClearStrokes, SetBpm, SetScene };

struct Command {
    CommandType type = CommandType::Stop;
    std::uint8_t layer = 0;
    std::uint8_t slot = 0; // Posición en stroke_slots o, en SetScene, en scene_slots
    double bpm = 0.0;
    LayerGesture gesture; // Unos pocos números: viajan en la propia cola
    std::uint32_t mask = 0;
};

// Los datos de un trazo o de una escena no viajan por la cola: el hilo de control rellena
// un slot libre y el de audio lo marca como libre tras copiarlo.
struct StrokeSlot {
    std::atomic<bool> busy{false};
    LayerConfig config;
};
struct SceneSlot {
    std::atomic<bool> busy{false};
    Scene scene;
};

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

} // namespace

struct AudioDevice::Impl {
    Engine engine;
    SpscQueue<Command, 64> commands;
    std::array<StrokeSlot, 16> stroke_slots;
    std::array<SceneSlot, 4> scene_slots;

    // Solo del hilo de control.
    std::array<bool, Engine::kMaxLayers> layer_used{};
    std::array<LayerConfig, Engine::kMaxLayers> sent{}; // Lo que toca cada capa ocupada, con su gesto y su máscara
    std::array<std::uint32_t, Engine::kMaxLayers> birth{}; // Y su turno de llegada
    std::uint32_t births = 0;
    std::uint32_t seed = std::random_device{}();
    double bpm = 120.0;
    ma_context context{};
    ma_device device{};
    bool open = false;
    AudioDeviceInfo info;
    std::string error;

    // Fundido de cierre: el control pide silencio y el hilo de audio confirma.
    std::atomic<bool> fade_requested{false};
    std::atomic<bool> silent{false};
    float fade_gain = 1.0f; // Solo del hilo de audio
    float fade_step = 0.0f;

    std::atomic<bool> muted{false};
    float mute_gain = 1.0f; // Solo del hilo de audio
    float mute_step = static_cast<float>(1.0 / (kMuteSeconds * kPreferredSampleRate));

    // Sin preparar, el motor no tiene líneas de retardo y no se puede procesar.
    Impl() {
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
                case CommandType::ClearStrokes:
                    for (std::size_t i = 0; i < Engine::kMaxLayers; ++i) engine.clear_layer(i);
                    break;
                case CommandType::SetBpm: engine.set_bpm(command.bpm); break;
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

    void close() {
        if (!open) return;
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
    s.fade_requested.store(false, std::memory_order_relaxed);
    s.silent.store(false, std::memory_order_relaxed);
    s.fade_gain = 1.0f;
    s.fade_step = static_cast<float>(1.0 / (kFadeOutSeconds * s.device.sampleRate));
    s.mute_gain = s.muted.load(std::memory_order_relaxed) ? 0.0f : 1.0f;
    s.mute_step = static_cast<float>(1.0 / (kMuteSeconds * s.device.sampleRate));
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
    return true;
}

bool AudioDevice::set_variation(bool enabled, std::uint32_t seed) {
    if (impl_->open) return false;
    impl_->engine.set_variation(enabled, seed);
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
    if (config.pattern.size() == 0 || config.max_polyphony < 1) return false;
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

bool AudioDevice::clear_strokes() {
    if (!impl_->send({.type = CommandType::ClearStrokes})) return false;
    impl_->layer_used.fill(false);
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
    std::vector<std::size_t> order; // Cada capa improvisa según el turno en que llegó
    for (std::size_t i = 0; i < Engine::kMaxLayers; ++i) {
        if (s.layer_used[i]) order.push_back(i);
    }
    std::sort(order.begin(), order.end(), [&](std::size_t a, std::size_t b) { return s.birth[a] < s.birth[b]; });
    for (const std::size_t i : order) {
        score.events.push_back({0.0, ScoreEvent::AddLayer{i, score.layers.size(), ModulationValues(s.engine.modulation(i))}});
        score.layers.push_back(s.sent[i]);
    }
    return score;
}

const EngineFeedback& AudioDevice::feedback() const { return impl_->engine.feedback(); }

void AudioDevice::render(float* interleaved_stereo, std::uint32_t frames) noexcept {
    Impl& s = *impl_;
    s.apply_commands();
    s.engine.process(interleaved_stereo, frames);

    const bool muted = s.muted.load(std::memory_order_relaxed);
    if (muted || s.mute_gain < 1.0f) {
        const float step = muted ? -s.mute_step : s.mute_step;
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
