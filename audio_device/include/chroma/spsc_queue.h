#pragma once

#include <array>
#include <atomic>
#include <cstddef>
#include <type_traits>

namespace chroma {

// Cola lock-free de capacidad fija para UN hilo productor y UN hilo consumidor.
// Los índices crecen sin límite y solo se enmascaran al acceder, así que se usan
// las `Capacity` posiciones.
template <typename T, std::size_t Capacity>
class SpscQueue {
    static_assert(Capacity > 0 && (Capacity & (Capacity - 1)) == 0, "Debe ser potencia de 2");
    static_assert(std::is_trivially_copyable_v<T>);
    static_assert(std::atomic<std::size_t>::is_always_lock_free);

public:
    // Solo el productor. Devuelve false si está llena.
    bool push(const T& item) noexcept {
        const std::size_t tail = tail_.load(std::memory_order_relaxed);
        if (tail - head_.load(std::memory_order_acquire) == Capacity) return false;
        items_[tail & (Capacity - 1)] = item;
        tail_.store(tail + 1, std::memory_order_release);
        return true;
    }

    // Solo el consumidor. Devuelve false si está vacía.
    bool pop(T& item) noexcept {
        const std::size_t head = head_.load(std::memory_order_relaxed);
        if (head == tail_.load(std::memory_order_acquire)) return false;
        item = items_[head & (Capacity - 1)];
        head_.store(head + 1, std::memory_order_release);
        return true;
    }

private:
    // Cada índice en su línea de caché: los dos hilos no se estorban.
    alignas(64) std::atomic<std::size_t> head_{0};
    alignas(64) std::atomic<std::size_t> tail_{0};
    alignas(64) std::array<T, Capacity> items_{};
};

} // namespace chroma
