// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

// The same as cube.vert and cube.frag, for macOS.

#include <metal_stdlib>
using namespace metal;

struct Corner {
    float4 place [[position]];
    float3 color;
};

static float3 turned(float3 p, float4 view) {
    float s = sin(view.x), c = cos(view.x);
    p = float3(c * p.x + s * p.z, p.y, c * p.z - s * p.x);
    s = sin(view.y);
    c = cos(view.y);
    return float3(p.x, c * p.y - s * p.z, c * p.z + s * p.y);
}

vertex Corner corner_main(uint number [[vertex_id]], constant float4 &view [[buffer(0)]]) {
    const float3 colors[6] = {
        float3(0.90, 0.30, 0.25), float3(0.95, 0.65, 0.20), float3(0.95, 0.90, 0.35),
        float3(0.35, 0.75, 0.40), float3(0.30, 0.55, 0.90), float3(0.65, 0.40, 0.85) };
    const int corners[6] = { 0, 1, 2, 2, 1, 3 };
    int side = number / 6;
    int corner = corners[number % 6];
    int axis = side / 2;
    float way = side % 2 == 0 ? 1.0 : -1.0;
    float3 normal = float3(0.0);
    normal[axis] = way;
    float3 p = normal;
    p[(axis + 1) % 3] = way * float(2 * (corner & 1) - 1);
    p[(axis + 2) % 3] = float(2 * (corner >> 1) - 1);

    p = turned(p, view) - float3(0.0, 0.0, 5.0);
    float zoom = 2.4 * min(view.z, 1.0);
    const float near = 1.0, far = 10.0;
    Corner out;
    out.place = float4(p.x * zoom / view.z, p.y * zoom, (p.z + near) * far / (near - far), -p.z);
    float light = max(dot(turned(normal, view), normalize(float3(-0.4, 0.6, 1.0))), 0.0);
    out.color = colors[side] * (0.3 + 0.7 * light);
    return out;
}

fragment float4 pixel_main(Corner in [[stage_in]]) {
    return float4(in.color, 1.0);
}
