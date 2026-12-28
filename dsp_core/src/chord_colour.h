#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

#include "chroma/gesture.h"
#include "harmony_tools.h"

// Qué notas del acorde pide el color de un trazo y cómo se apilan. Sin memoria dinámica: vale
// en el hilo de audio.
namespace chroma {

// Las notas elegidas, un bit por intervalo desde la fundamental.
struct Colour {
    std::uint32_t notes = 0;
    bool higher = false; // Luz sobre un acorde sin tensiones: lo mismo, en la octava alta
};

inline Colour colour_of(const Chord& chord, Tone tone) noexcept {
    std::uint32_t all = 0;
    for (int i = 0; i < chord.tone_count; ++i) all |= 1u << tone_interval(chord, i);
    const auto first = [&](std::array<int, 4> intervals) -> std::uint32_t { // La primera que tenga el acorde
        for (const int interval : intervals) {
            if (interval >= 0 && (all >> interval) & 1u) return 1u << interval;
        }
        return 0;
    };
    const std::uint32_t third = first({4, 3, 5, 2}), fifth = first({7, 6, 8, -1}) & ~third;
    const std::uint32_t triad = (all & 1u) | third | fifth;
    std::uint32_t notes = all;
    switch (tone) {
        case Tone::Natural: break;
        case Tone::Dark: notes = (all & 1u) | fifth; break;
        case Tone::Middle: notes = triad; break;
        case Tone::Light: notes = all & ~triad; break;
    }
    return {notes ? notes : all, tone == Tone::Light && notes == 0};
}

inline bool in_colour(const Chord& chord, const Colour& colour, int midi) noexcept {
    return (colour.notes >> mod12(midi - chord.root_pc)) & 1u;
}
inline int lowest_in(const Chord& chord, const Colour& colour, int floor) noexcept {
    while (!in_colour(chord, colour, floor)) ++floor;
    return floor;
}
inline int highest_in(const Chord& chord, const Colour& colour, int ceiling) noexcept {
    while (!in_colour(chord, colour, ceiling)) --ceiling;
    return ceiling;
}
// `rank` peldaños por encima de la nota más grave a partir de `floor`.
inline int rung(const Chord& chord, const Colour& colour, int floor, int rank) noexcept {
    int midi = lowest_in(chord, colour, floor);
    for (; rank > 0; --rank) midi = lowest_in(chord, colour, midi + 1);
    return midi;
}

// Entre qué notas elige lo que se toca a mano (bow.h, pluck.h). Las luces, sobre una tríada, ganan la séptima y la novena de
// su escala.
inline Colour bow_colour(const Chord& chord, Tone tone, Instrument instrument) noexcept {
    const Tone asked = tone == Tone::Natural ? home_tone(instrument) : tone;
    if (asked != Tone::Light) return colour_of(chord, asked);
    Colour colour = colour_of(chord, Tone::Natural);
    if (chord.tone_count == 3 && (has_interval(chord, 3) || has_interval(chord, 4))) {
        for (const int interval : chord.scale) { // La novena menor chocaría
            if (interval == 2 || interval >= 10) colour.notes |= 1u << interval;
        }
    }
    return colour;
}

struct ChordStack {
    static constexpr int kMaxVoices = 4;
    std::array<int, kMaxVoices> notes{}; // De grave a agudo
    int count = 0;
};

namespace detail {

// Lo que cuesta un acorde completo: que falten las notas que lo definen, que se aprieten o se
// alejen, y que se vaya de su zona. Como no depende del acorde anterior, el mismo acorde suena
// siempre igual, y los parecidos se mueven poco.
inline double stack_cost(const Chord& chord, Tone tone, const ChordStack& stack, double centre) noexcept {
    const Colour asked = colour_of(chord, tone == Tone::Natural ? Tone::Middle : tone);
    std::uint32_t used = 0;
    double cost = 0.0, sum = 0.0;
    for (int i = 0; i < stack.count; ++i) {
        const int midi = stack.notes[static_cast<std::size_t>(i)];
        const std::uint32_t pc = 1u << mod12(midi - chord.root_pc);
        if (used & pc) cost += tone == Tone::Dark ? 0.2 : 1.5;
        used |= pc;
        sum += midi;
        if (i == 0) continue;
        const int gap = midi - stack.notes[static_cast<std::size_t>(i - 1)];
        cost += gap == 1 ? 5.0 : gap == 2 ? 1.5 : gap > 9 ? 2.0 : 0.0;
    }
    for (int i = 0; i < chord.tone_count; ++i) {
        const int interval = tone_interval(chord, i);
        if ((used >> interval) & 1u) continue;
        cost += guide_weight(chord, interval);
        if (tone != Tone::Natural && (asked.notes >> interval) & 1u) cost += 6.0;
    }
    return cost + 0.25 * std::abs(sum / stack.count - centre);
}

inline void search_stack(const Chord& chord, Tone tone, const Colour& allowed, int from, int high, double centre,
                         int voices, ChordStack& trial, ChordStack& best, double& best_cost) noexcept {
    if (trial.count == voices) {
        const double cost = stack_cost(chord, tone, trial, centre);
        if (cost < best_cost) {
            best_cost = cost;
            best = trial;
        }
        return;
    }
    for (int midi = from; midi <= high; ++midi) {
        if (!in_colour(chord, allowed, midi)) continue;
        trial.notes[static_cast<std::size_t>(trial.count++)] = midi;
        search_stack(chord, tone, allowed, midi + 1, high, centre, voices, trial, best, best_cost);
        --trial.count;
    }
}

} // namespace detail

// El acorde de la viola: solo su nota más aguda, completo a `voices` voces o solo la fundamental.
inline ChordStack stack_chord(const Chord& chord, Tone tone, Voicing voicing, int voices) noexcept {
    ChordStack stack;
    const Colour colour = colour_of(chord, tone);
    if (voicing == Voicing::Air) {
        const int ceiling = tone == Tone::Dark ? 76 : tone == Tone::Light ? 84 : 79;
        stack.notes[0] = highest_in(chord, colour, ceiling);
        stack.count = 1;
        return stack;
    }
    if (voicing == Voicing::Root) {
        const int floor = tone == Tone::Light ? 62 : 50;
        stack.notes[0] = floor + mod12(chord.root_pc - floor);
        stack.count = 1;
        return stack;
    }
    // Oscuro, abierto y grave; claro, con sus tensiones y sin fundamental, que ya la lleva el bajo.
    Colour allowed = colour_of(chord, tone == Tone::Dark ? Tone::Dark : Tone::Natural);
    if (tone == Tone::Light && !colour.higher && (allowed.notes & ~1u)) allowed.notes &= ~1u;
    const int low = tone == Tone::Dark ? 50 : tone == Tone::Light ? 60 : 55;
    const int high = tone == Tone::Dark ? 74 : tone == Tone::Light ? 82 : 76;
    ChordStack trial;
    for (int count = std::clamp(voices, 1, ChordStack::kMaxVoices); count > 0 && stack.count == 0; --count) {
        double cost = 1.0e9;
        detail::search_stack(chord, tone, allowed, low, high, 0.5 * (low + high), count, trial, stack, cost);
    }
    return stack;
}

} // namespace chroma
