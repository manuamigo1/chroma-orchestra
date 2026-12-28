#include "bow_take.h"

#include <godot_cpp/core/class_db.hpp>

#include "layer_orders.h"

using namespace godot;

void BowTake::begin(double bpm, double seconds, float height, float pressure, float pan, float place, double strike) {
    take_.begin(bpm, seconds, {height, pressure, pan, place}, strike);
}

void BowTake::add(double seconds, float height, float pressure, float pan, float place) { take_.add(seconds, {height, pressure, pan, place}); }

PackedFloat32Array BowTake::finish() {
    take_.finish();
    return points_of(take_);
}

PackedFloat32Array BowTake::peek() const {
    chroma::BowTake lifted = take_;
    lifted.finish();
    return points_of(lifted);
}

PackedFloat32Array BowTake::points_of(const chroma::BowTake& take) {
    const chroma::BowStroke& stroke = take.stroke();
    PackedFloat32Array points;
    points.resize(static_cast<std::int64_t>(kBowNumbers * stroke.count));
    float* to = points.ptrw();
    for (std::size_t i = 0; i < stroke.count; ++i) {
        const chroma::BowPoint& at = stroke.points[i];
        for (const float number : {at.beat, at.height, at.pressure, at.pan, take.place(i)}) *to++ = number;
    }
    return points;
}

void BowTake::_bind_methods() {
    ClassDB::bind_method(D_METHOD("begin", "bpm", "seconds", "height", "pressure", "pan", "place", "strike"), &BowTake::begin, DEFVAL(0.0));
    ClassDB::bind_method(D_METHOD("add", "seconds", "height", "pressure", "pan", "place"), &BowTake::add);
    ClassDB::bind_method(D_METHOD("finish"), &BowTake::finish);
    ClassDB::bind_method(D_METHOD("peek"), &BowTake::peek);
}
