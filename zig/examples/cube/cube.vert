#version 450
// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

// A cube without any buffers: the number of a vertex says where it is. The .spv files are made from this with
//   glslc -O cube.vert -o cube.vert.spv
//   glslc -O -DPUSH cube.vert -o cube_push.vert.spv
//   glslc -O cube.frag -o cube.frag.spv

#ifdef PUSH
layout(push_constant) uniform View {
#else
// The place that SDL wants.
layout(set = 1, binding = 0) uniform View {
#endif
    // How far it is turned to the side and up, and the width of the picture divided by its height.
    vec4 view;
};

layout(location = 0) out vec3 color;

const vec3 colors[6] = vec3[](
    vec3(0.90, 0.30, 0.25), vec3(0.95, 0.65, 0.20), vec3(0.95, 0.90, 0.35),
    vec3(0.35, 0.75, 0.40), vec3(0.30, 0.55, 0.90), vec3(0.65, 0.40, 0.85));

vec3 turned(vec3 p) {
    float s = sin(view.x), c = cos(view.x);
    p = vec3(c * p.x + s * p.z, p.y, c * p.z - s * p.x);
    s = sin(view.y);
    c = cos(view.y);
    return vec3(p.x, c * p.y - s * p.z, c * p.z + s * p.y);
}

void main() {
    int side = gl_VertexIndex / 6;
    int corner = int[](0, 1, 2, 2, 1, 3)[gl_VertexIndex % 6];
    int axis = side / 2;
    float way = side % 2 == 0 ? 1.0 : -1.0;
    vec3 normal = vec3(0.0);
    normal[axis] = way;
    vec3 p = normal;
    // Such that all sides are counterclockwise from outside.
    p[(axis + 1) % 3] = way * float(2 * (corner & 1) - 1);
    p[(axis + 2) % 3] = float(2 * (corner >> 1) - 1);

    p = turned(p) - vec3(0.0, 0.0, 5.0);
    float zoom = 2.4 * min(view.z, 1.0);
    const float near = 1.0, far = 10.0;
    gl_Position = vec4(p.x * zoom / view.z, p.y * zoom, (p.z + near) * far / (near - far), -p.z);
    float light = max(dot(turned(normal), normalize(vec3(-0.4, 0.6, 1.0))), 0.0);
    color = colors[side] * (0.3 + 0.7 * light);
}
