#include "stroke_halo.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>

using namespace godot;

namespace {

constexpr float kCell = 10.0f;  // px
constexpr float kReach = 64.0f; // px desde el cuerpo: lo más lejos que llega un matiz (shaders/strokes/)
constexpr float kBlend = 13.0f; // px en los que un tramo cede a otro más próximo
constexpr int kEven = 12;       // Puntos vecinos con los que se iguala el ancho de la zona
constexpr float kCutFade = 5.0f; // Puntos en los que un matiz se apaga junto a un corte
constexpr float kLeast = 0.004f;
constexpr float kWindX = 0.97f, kWindY = -0.24f; // WIND en halo.gdshaderinc

float smooth(float from, float to, float x) {
    x = std::clamp((x - from) / (to - from), 0.0f, 1.0f);
    return x * x * (3.0f - 2.0f * x);
}

struct Point {
    float x, y, half, load, wide, water, echo, breeze;
    bool gone;
};

struct Knot {
    float nearest = 1.0e9f; // La distancia es la del tramo más próximo; lo demás, la media de los que tiene cerca
    float weight = 0.0f;
    float axis_x = 0.0f, axis_y = 0.0f, load = 0.0f, wide = 0.0f, lee = 0.0f, water = 0.0f, echo = 0.0f, breeze = 0.0f;
    std::int32_t vertex = -1;
    bool on() const { return water + echo + breeze > kLeast * weight; }
};

struct Box {
    float left = 1.0e9f, top = 1.0e9f, right = -1.0e9f, bottom = -1.0e9f;
    void add(const Box& other) {
        left = std::min(left, other.left);
        top = std::min(top, other.top);
        right = std::max(right, other.right);
        bottom = std::max(bottom, other.bottom);
    }
    bool touches(const Box& other) const { return left <= other.right && right >= other.left && top <= other.bottom && bottom >= other.top; }
};

Box around(const Point& a, const Point& b) {
    const float reach = kReach + std::max(a.half, b.half);
    return {std::min(a.x, b.x) - reach, std::min(a.y, b.y) - reach, std::max(a.x, b.x) + reach, std::max(a.y, b.y) + reach};
}

} // namespace

Array StrokeHalo::build(const PackedVector2Array& points, const PackedFloat32Array& half_widths, const PackedFloat32Array& loads,
                        const PackedFloat32Array& until_cut, const PackedFloat32Array& water, const PackedFloat32Array& echo,
                        const PackedFloat32Array& breeze) {
    const int count = static_cast<int>(points.size());
    for (const PackedFloat32Array* values : {&half_widths, &loads, &until_cut, &water, &echo, &breeze}) {
        ERR_FAIL_COND_V_MSG(values->size() != count, Array(), "Cada punto del trazo necesita todos sus valores.");
    }
    std::vector<Point> path(static_cast<std::size_t>(count));
    for (int i = 0; i < count; ++i) {
        const float left = smooth(0.0f, kCutFade, until_cut[i]);
        path[i] = {points[i].x, points[i].y, half_widths[i], loads[i], 0.0f, water[i] * left, echo[i] * left, breeze[i] * left, until_cut[i] <= 0.0f};
    }
    for (int i = 0; i < count; ++i) {
        float sum = 0.0f;
        int seen = 0;
        for (int j = std::max(0, i - kEven); j <= std::min(count - 1, i + kEven); ++j) {
            if (path[j].gone) continue;
            sum += path[j].half;
            ++seen;
        }
        path[i].wide = seen > 0 ? sum / static_cast<float>(seen) : 0.0f;
    }

    // Solo se calcula donde hay algo pintado, aunque el trazo siga.
    Box painted;
    const auto is_painted = [](const Point& p) { return p.water + p.echo + p.breeze > kLeast; };
    for (int i = 1; i < count; ++i) {
        if (!path[i].gone && !path[i - 1].gone && (is_painted(path[i]) || is_painted(path[i - 1]))) painted.add(around(path[i - 1], path[i]));
    }
    if (painted.left > painted.right) return Array();
    const int from_x = static_cast<int>(std::floor(painted.left / kCell)), from_y = static_cast<int>(std::floor(painted.top / kCell));
    const int columns = static_cast<int>(std::ceil(painted.right / kCell)) - from_x + 1, rows = static_cast<int>(std::ceil(painted.bottom / kCell)) - from_y + 1;
    std::vector<Knot> nodes(static_cast<std::size_t>(columns) * static_cast<std::size_t>(rows));

    for (int i = 1; i < count; ++i) {
        const Point &a = path[i - 1], &b = path[i];
        if (a.gone || b.gone) continue;
        const Box box = around(a, b);
        if (!box.touches(painted)) continue;
        const float dx = b.x - a.x, dy = b.y - a.y, squared = std::max(dx * dx + dy * dy, 1.0e-6f);
        const float furthest = kReach + std::max(a.half, b.half);
        for (int row = std::max(0, static_cast<int>(std::floor(box.top / kCell)) - from_y); row <= std::min(rows - 1, static_cast<int>(std::ceil(box.bottom / kCell)) - from_y); ++row) {
            for (int column = std::max(0, static_cast<int>(std::floor(box.left / kCell)) - from_x); column <= std::min(columns - 1, static_cast<int>(std::ceil(box.right / kCell)) - from_x); ++column) {
                const float px = static_cast<float>(column + from_x) * kCell - a.x, py = static_cast<float>(row + from_y) * kCell - a.y;
                const float t = std::clamp((px * dx + py * dy) / squared, 0.0f, 1.0f);
                const float qx = px - t * dx, qy = py - t * dy, away_squared = qx * qx + qy * qy;
                if (away_squared > furthest * furthest) continue;
                const float away = std::sqrt(away_squared);
                const auto at = [t](float from, float to) { return from + (to - from) * t; };
                const float distance = away - at(a.half, b.half);
                if (distance > kReach) continue;
                Knot& node = nodes[static_cast<std::size_t>(row) * static_cast<std::size_t>(columns) + static_cast<std::size_t>(column)];
                const float weight = std::exp(-std::max(distance, -8.0f) / kBlend);
                node.nearest = std::min(node.nearest, distance);
                node.weight += weight;
                node.axis_x -= weight * qx;
                node.axis_y -= weight * qy;
                node.load += weight * at(a.load, b.load);
                node.wide += weight * at(a.wide, b.wide);
                node.lee += weight * (qx * kWindX + qy * kWindY) / std::max(away, 1.0f);
                node.water += weight * at(a.water, b.water);
                node.echo += weight * at(a.echo, b.echo);
                node.breeze += weight * at(a.breeze, b.breeze);
            }
        }
    }

    // Las celdas que enseñan algo, y los nudos que usan.
    std::vector<std::int32_t> triangles;
    std::vector<std::size_t> used;
    const auto vertex_of = [&](std::size_t index) {
        if (nodes[index].vertex < 0) {
            nodes[index].vertex = static_cast<std::int32_t>(used.size());
            used.push_back(index);
        }
        return nodes[index].vertex;
    };
    for (int row = 0; row + 1 < rows; ++row) {
        for (int column = 0; column + 1 < columns; ++column) {
            const std::size_t a = static_cast<std::size_t>(row) * static_cast<std::size_t>(columns) + static_cast<std::size_t>(column), b = a + 1, c = a + static_cast<std::size_t>(columns), d = c + 1;
            if (nodes[a].weight <= 0.0f || nodes[b].weight <= 0.0f || nodes[c].weight <= 0.0f || nodes[d].weight <= 0.0f) continue;
            if (!nodes[a].on() && !nodes[b].on() && !nodes[c].on() && !nodes[d].on()) continue;
            const std::int32_t va = vertex_of(a), vb = vertex_of(b), vc = vertex_of(c), vd = vertex_of(d);
            triangles.insert(triangles.end(), {va, vb, vc, vb, vd, vc});
        }
    }
    if (triangles.empty()) return Array();

    PackedVector2Array vertices, uvs;
    PackedFloat32Array custom0, custom1;
    PackedInt32Array indices;
    const auto size = static_cast<std::int64_t>(used.size());
    vertices.resize(size);
    uvs.resize(size);
    custom0.resize(4 * size);
    custom1.resize(4 * size);
    indices.resize(static_cast<std::int64_t>(triangles.size()));
    Vector2 *const vertex = vertices.ptrw(), *const uv = uvs.ptrw();
    float *const first = custom0.ptrw(), *const second = custom1.ptrw();
    for (std::size_t i = 0; i < used.size(); ++i) {
        const Knot& node = nodes[used[i]];
        const float scale = 1.0f / node.weight;
        const auto column = static_cast<int>(used[i] % static_cast<std::size_t>(columns)), row = static_cast<int>(used[i] / static_cast<std::size_t>(columns));
        vertex[i] = Vector2(static_cast<float>(column + from_x) * kCell, static_cast<float>(row + from_y) * kCell);
        uv[i] = Vector2(node.breeze * scale, 0.0f);
        const float values[] = {node.axis_x * scale, node.axis_y * scale, node.nearest, node.lee * scale};
        const float more[] = {node.load * scale, node.wide * scale, node.water * scale, node.echo * scale};
        std::copy(std::begin(values), std::end(values), first + 4 * i);
        std::copy(std::begin(more), std::end(more), second + 4 * i);
    }
    std::copy(triangles.begin(), triangles.end(), indices.ptrw());

    Array arrays;
    arrays.resize(Mesh::ARRAY_MAX);
    arrays[Mesh::ARRAY_VERTEX] = vertices;
    arrays[Mesh::ARRAY_TEX_UV] = uvs;
    arrays[Mesh::ARRAY_CUSTOM0] = custom0;
    arrays[Mesh::ARRAY_CUSTOM1] = custom1;
    arrays[Mesh::ARRAY_INDEX] = indices;
    return arrays;
}

void StrokeHalo::_bind_methods() {
    ClassDB::bind_static_method("StrokeHalo", D_METHOD("build", "points", "half_widths", "loads", "until_cut", "water", "echo", "breeze"), &StrokeHalo::build);
}
