#!/usr/bin/env python3
# Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
# Copyright 1998-2011 by Bill Spitzak and others.
# Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
# see COPYING at the top of the repository.

# Makes the pictures of the example themes, next to this file:
#   python3 make.py
#
# They are twice as large as they are shown, for screens with a high resolution. The border of one
# pixel tells which parts keep their size (red, like the top left corner) and which stretch (green).

import math, os, struct, zlib

here = os.path.dirname(os.path.abspath(__file__))
fixed, tile, stretch = (255, 0, 0, 255), (0, 0, 0, 255), (0, 255, 0, 255)


def color(text):
    return tuple(int(text[i:i + 2], 16) for i in (1, 3, 5))


def mix(a, b, t):
    return tuple(x + (y - x) * t for x, y in zip(a, b))


def save(name, rows):
    data = b''.join(b'\0' + bytes(v for p in row for v in p) for row in rows)
    chunk = lambda kind, d: struct.pack('>I', len(d)) + kind + d + struct.pack('>I', zlib.crc32(kind + d))
    head = struct.pack('>IIBBBBB', len(rows[0]), len(rows), 8, 6, 0, 0, 0)
    with open(os.path.join(here, name), 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', head) + chunk(b'IDAT', zlib.compress(data, 9)) + chunk(b'IEND', b''))


def box(name, top, bottom, edge, radius=8, width=2, side=40, inset=None, clear=False):
    """A rounded box whose color changes from top to bottom, with a line around it. In pixels."""
    inset = inset or radius
    top, bottom, edge = color(top), color(bottom), color(edge)
    rows = []
    for y in range(side + 2):
        row = []
        for x in range(side + 2):
            if x in (0, side + 1) or y in (0, side + 1):
                along = x if y == 0 else y
                row.append(tile if (x, y) == (side + 1, 0) else fixed if along <= inset or along > side - inset else stretch)
                continue
            px, py = x - 0.5, y - 0.5
            dx = max(radius - px, px - (side - radius), 0)
            dy = max(radius - py, py - (side - radius), 0)
            # From the outline, less than zero is inside.
            if dx and dy:
                out = math.hypot(dx, dy) - radius
            else:
                out = max(-px, px - side, -py, py - side)
            covered = min(1, max(0, 0.5 - out))
            line = min(1, max(0, out + width + 0.5))
            c = mix(mix(top, bottom, (py - 1) / (side - 2)), edge, line)
            alpha = covered * (line if clear else 1)
            row.append(tuple(min(255, max(0, round(v))) for v in c) + (round(255 * alpha),))
        rows.append(row)
    save(name, rows)


box('blue/button.png', '#ffffff', '#c9d8ee', '#7f9cc6')
box('blue/button-highlight.png', '#ffffff', '#dce9ff', '#4d7fd0')
box('blue/button-pushed.png', '#8fb2e6', '#b9d0f2', '#4a6fa8')
box('blue/button-inactive.png', '#eef1f6', '#e4e9f1', '#bcc6d6')
box('blue/field.png', '#ffffff', '#ffffff', '#8fa5c4', radius=6)
box('blue/menu.png', '#fbfcff', '#eef3fb', '#7f9cc6', radius=4, inset=6)

box('dark/button.png', '#565d69', '#424853', '#23262c')
box('dark/button-highlight.png', '#667082', '#4e5665', '#e0933a')
box('dark/button-pushed.png', '#b8701f', '#d98a30', '#23262c')
box('dark/button-inactive.png', '#3f444d', '#3b4048', '#2b2f36')
box('dark/field.png', '#24272d', '#24272d', '#15171a', radius=6)
box('dark/menu.png', '#3a3f48', '#343841', '#15171a', radius=4, inset=6)
