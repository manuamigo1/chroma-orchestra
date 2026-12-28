#include "chroma/offline_render.h"

#include <algorithm>
#include <cmath>
#include <utility>

namespace chroma {
namespace {

constexpr double kShortestPiece = 16 * kBeatsPerBar;
constexpr double kFadeInSeconds = 0.005;
constexpr double kFadeOutSeconds = 0.150; // El Eco con Agua puede no haberse apagado del todo
constexpr double kRounding = 1.0e-7;      // Beats: menos que una muestra
constexpr float kTailShare = 0.05f;       // Lo que cuenta la cola en el progreso

template <typename... Cases>
struct Overload : Cases... {
    using Cases::operator()...;
};
template <typename... Cases>
Overload(Cases...) -> Overload<Cases...>;

float smooth(double x) noexcept { return static_cast<float>(x * x * (3.0 - 2.0 * x)); }

} // namespace

double piece_beats(const Scene& scene) noexcept {
    const double once = scene.harmony.length_beats();
    return once * std::max(1.0, std::ceil(kShortestPiece / once - 1.0e-9));
}

OfflineRenderer::OfflineRenderer(Score score) : score_(std::move(score)), engine_(std::make_unique<Engine>()) {
    std::stable_sort(score_.events.begin(), score_.events.end(), [](const ScoreEvent& a, const ScoreEvent& b) { return a.beat < b.beat; });
    engine_->set_variation(true, score_.seed);
    engine_->prepare(score_.sample_rate);
    const auto samples = [this](double seconds) { return static_cast<std::uint32_t>(std::lround(seconds * score_.sample_rate)); };
    fade_in_ = samples(kFadeInSeconds);
    fade_out_ = samples(kFadeOutSeconds);
    tail_ = tail_left_ = samples(kTailSeconds);
    // Con el transporte parado, lo del principio entra en el acto y sin rampas.
    // El principio es el beat 0 o, en cuanto entra una pieza, el de su primera nota.
    const std::atomic<double>& opening = engine_->feedback().beat_position;
    while (next_ < score_.events.size() && score_.events[next_].beat <= opening.load(std::memory_order_relaxed) + kRounding) apply(score_.events[next_++]);
    engine_->set_playing(true);
}

void OfflineRenderer::apply(const ScoreEvent& event) {
    Engine& engine = *engine_;
    std::visit(Overload{
        [&](const ScoreEvent::SetScene& e) { engine.set_scene(score_.scenes.at(e.scene)); },
        [&](const ScoreEvent::AddLayer& e) {
            if (e.layer >= Engine::kMaxLayers) return;
            if (drawing_ && drawing_->layer == e.layer) finish_drawing();
            e.modulation.write_to(engine.modulation(e.layer)); // Antes: la capa parte de estos valores
            engine.set_layer(e.layer, score_.layers.at(e.config));
        },
        [&](const ScoreEvent::RemoveLayer& e) {
            if (drawing_ && drawing_->layer == e.layer) finish_drawing();
            engine.clear_layer(e.layer);
        },
        [&](const ScoreEvent::TouchLayer& e) { engine.touch_layer(e.layer); },
        [&](const ScoreEvent::SetGesture& e) { engine.set_gesture(e.layer, e.gesture); },
        [&](const ScoreEvent::SetMask& e) { engine.set_phase_mask(e.layer, e.mask); },
        [&](const ScoreEvent::SetMuted& e) { engine.set_layer_muted(e.layer, e.muted); },
        [&](const ScoreEvent::Modulate& e) {
            if (e.layer < Engine::kMaxLayers) e.modulation.write_to(engine.modulation(e.layer));
        },
        [&](const ScoreEvent::SetLevel& e) { engine.instrument_level(e.instrument) = e.level; },
        [&](const ScoreEvent::SetCues& e) { engine.set_cues(e.role, e.enabled); },
        // Lo que se dibujaba puede acabar un paso más tarde que en la grabación: antes de tocar ese sitio, se deja puesto.
        [&](const ScoreEvent::SetBow& e) {
            if (drawing_ && drawing_->slot == e.slot) finish_drawing();
            engine.set_bow(e.slot, e.layer, score_.bows.at(e.stroke));
        },
        [&](const ScoreEvent::DrawBow& e) {
            finish_drawing(); // Solo hay una mano
            const BowPoint& first = score_.bows.at(e.stroke).points[0];
            engine.bow_hand().peak.store(first.pressure, std::memory_order_relaxed);
            if (!engine.lower_bow(e.slot, e.layer, score_.bows[e.stroke].tone, first)) return;
            drawing_ = e;
            drawn_from_ = event.beat;
        },
        [&](const ScoreEvent::SetBowMask& e) {
            if (drawing_ && drawing_->slot == e.slot) finish_drawing();
            engine.set_bow_mask(e.slot, e.mask);
        },
        [&](const ScoreEvent::SetBowMuted& e) {
            if (drawing_ && drawing_->slot == e.slot) finish_drawing();
            engine.set_bow_muted(e.slot, e.muted);
        },
        [&](const ScoreEvent::ClearBow& e) {
            if (drawing_ && drawing_->slot == e.slot) finish_drawing();
            engine.clear_bow(e.slot);
        },
    }, event.action);
}

void OfflineRenderer::finish_drawing() noexcept {
    if (!drawing_) return;
    engine_->lift_bow();
    engine_->set_bow(drawing_->slot, drawing_->layer, score_.bows[drawing_->stroke]);
    drawing_.reset();
}

// En la rejilla en la que el motor la lee: así da igual el tamaño de bloque.
std::uint64_t OfflineRenderer::move_hand() noexcept {
    const BowStroke& stroke = score_.bows[drawing_->stroke];
    const std::uint64_t until_end = engine_->samples_until(drawn_from_ + stroke.length());
    if (until_end == 0) {
        finish_drawing();
        return ~std::uint64_t{0};
    }
    const BowPoint at = stroke.at(engine_->feedback().beat_position.load(std::memory_order_relaxed) - drawn_from_);
    BowHand& hand = engine_->bow_hand();
    hand.height.store(at.height, std::memory_order_relaxed);
    hand.pressure.store(at.pressure, std::memory_order_relaxed);
    hand.pan.store(at.pan, std::memory_order_relaxed);
    return std::min<std::uint64_t>(until_end, Engine::kControlInterval - position_ % Engine::kControlInterval);
}

std::uint32_t OfflineRenderer::render(float* out, std::uint32_t frames) {
    std::uint32_t done = 0;
    while (done < frames && tail_left_ > 0) {
        std::uint64_t segment = frames - done;
        if (!ringing_) {
            while (next_ < score_.events.size() && score_.events[next_].beat < score_.beats &&
                   engine_->samples_until(score_.events[next_].beat) == 0) {
                apply(score_.events[next_++]);
            }
            const std::uint64_t until_end = engine_->samples_until(score_.beats);
            if (until_end == 0) {
                finish_drawing();
                engine_->let_ring();
                ringing_ = true;
                continue;
            }
            segment = std::min(segment, until_end);
            if (drawing_) segment = std::min(segment, move_hand());
            if (next_ < score_.events.size()) {
                const std::uint64_t until_event = engine_->samples_until(score_.events[next_].beat);
                if (until_event > 0) segment = std::min(segment, until_event);
            }
            // Una escena en espera puede cambiar el tempo en el compás: ahí se vuelve a medir.
            const double beat = engine_->feedback().beat_position.load(std::memory_order_relaxed);
            for (double bar = kBeatsPerBar * std::floor(beat / kBeatsPerBar);; bar += kBeatsPerBar) {
                const std::uint64_t until_bar = engine_->samples_until(bar);
                if (until_bar == 0) continue;
                segment = std::min(segment, until_bar);
                break;
            }
        } else {
            segment = std::min<std::uint64_t>(segment, tail_left_);
        }
        const auto count = static_cast<std::uint32_t>(segment);
        float* const block = out + 2 * static_cast<std::size_t>(done);
        engine_->process(block, count);
        for (std::uint32_t n = 0; n < count; ++n) {
            float gain = 1.0f;
            if (position_ + n < fade_in_) gain = smooth(static_cast<double>(position_ + n) / fade_in_);
            if (ringing_ && tail_left_ - n <= fade_out_) gain *= smooth((tail_left_ - n - 1.0) / fade_out_);
            block[2 * n] *= gain;
            block[2 * n + 1] *= gain;
        }
        position_ += count;
        done += count;
        if (ringing_) tail_left_ -= count;
    }
    return done;
}

float OfflineRenderer::progress() const noexcept {
    if (ringing_) return 1.0f - kTailShare * static_cast<float>(tail_left_) / static_cast<float>(tail_);
    const double beat = engine_->feedback().beat_position.load(std::memory_order_relaxed);
    return (1.0f - kTailShare) * static_cast<float>(std::clamp(beat / score_.beats, 0.0, 1.0));
}

} // namespace chroma
