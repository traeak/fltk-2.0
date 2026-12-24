#version 450
// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

layout(location = 0) in vec3 color;
layout(location = 0) out vec4 pixel;

void main() {
    pixel = vec4(color, 1.0);
}
