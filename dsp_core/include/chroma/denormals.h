#pragma once

#include <cstdint>

#if defined(_M_X64) || defined(__x86_64__) || defined(__SSE2__)
#include <xmmintrin.h>
#define CHROMA_DENORMALS_SSE 1
#elif defined(__aarch64__)
#define CHROMA_DENORMALS_ARM64 1
#endif

namespace chroma {

// Activa FTZ/DAZ mientras vive y restaura el estado previo del hilo al salir.
class ScopedFlushDenormals {
public:
    ScopedFlushDenormals() noexcept {
#if defined(CHROMA_DENORMALS_SSE)
        saved_ = _mm_getcsr();
        _mm_setcsr(static_cast<unsigned int>(saved_) | 0x8040u); // FTZ | DAZ
#elif defined(CHROMA_DENORMALS_ARM64)
        __asm__ __volatile__("mrs %0, fpcr" : "=r"(saved_));
        __asm__ __volatile__("msr fpcr, %0" : : "r"(saved_ | (std::uint64_t{1} << 24))); // FZ
#endif
    }

    ~ScopedFlushDenormals() noexcept {
#if defined(CHROMA_DENORMALS_SSE)
        _mm_setcsr(static_cast<unsigned int>(saved_));
#elif defined(CHROMA_DENORMALS_ARM64)
        __asm__ __volatile__("msr fpcr, %0" : : "r"(saved_));
#endif
    }

    ScopedFlushDenormals(const ScopedFlushDenormals&) = delete;
    ScopedFlushDenormals& operator=(const ScopedFlushDenormals&) = delete;

private:
    std::uint64_t saved_ = 0;
};

} // namespace chroma
