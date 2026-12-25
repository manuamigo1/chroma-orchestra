#pragma once

#include <cstdint>

namespace chroma {

enum class Instrument : std::uint8_t { Viola, Cello, Harp, Clarinet, Celesta };
inline constexpr int kInstrumentCount = 5;

// Una nota de un instrumento. El motor crea todas las voces al arrancar y las reutiliza;
// solo prepare() puede reservar memoria.
class IInstrumentVoice {
public:
    virtual ~IInstrumentVoice() = default;

    virtual void prepare(double sample_rate) = 0;
    // `gate_samples`: cuánto se mantiene la nota antes de soltarse sola. `seed` fija lo
    // aleatorio, de modo que el render es reproducible.
    virtual void start(int midi, float velocity, std::uint64_t gate_samples,
                       std::uint32_t seed) noexcept = 0;
    // Justo tras start(): la nota no ataca, entra en una rampa de `attack_s`. Las pulsadas, que
    // no pueden, lo ignoran.
    virtual void soften(double /*attack_s*/) noexcept {}
    // Justo tras start(): añade el roce del ataque (onset_grain.h). Sin esto, la nota no lo lleva.
    virtual void touch(float amount) noexcept = 0;
    virtual void release() noexcept = 0;
    virtual void steal() noexcept = 0; // Apagado rápido (5 ms)
    virtual void kill() noexcept = 0;  // Corte inmediato: solo si ya no se oye

    virtual bool is_idle() const noexcept = 0;
    virtual bool is_held() const noexcept = 0;
    virtual bool is_fading() const noexcept = 0;
    // Nivel actual en [0, 1] respecto al de la nota. Decide qué voz se roba.
    virtual float envelope() const noexcept = 0;

    // Suma la nota a `out`. `expression`, en [0, 1] y con un valor por muestra, solo
    // cambia el timbre; el volumen lo aplica la capa.
    virtual void render_add(float* out, const float* expression, std::uint32_t frames) noexcept = 0;

protected:
    IInstrumentVoice() = default;
    IInstrumentVoice(const IInstrumentVoice&) = default;
    IInstrumentVoice& operator=(const IInstrumentVoice&) = default;
};

} // namespace chroma
