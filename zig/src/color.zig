// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

const std = @import("std");

/// Either an index into a 256 entry colormap or 0xRRGGBB00.
pub const Color = enum(u32) {
    /// Black, or "not set" where a style is being looked at.
    none = 0,
    gray00 = 32,
    gray33 = 39,
    gray50 = 43,
    gray60 = 45,
    gray66 = 47,
    /// The background color that setBackground changes.
    gray75 = 49,
    gray80 = 50,
    gray85 = 51,
    gray90 = 53,
    gray95 = 54,
    gray99 = 55,
    black = 0x38,
    red = 0x58,
    green = 0x3f,
    yellow = 0x5f,
    blue = 0xd8,
    magenta = 0xf8,
    cyan = 0xdf,
    white = 0xff,
    windows_blue = 0x88,
    _,

    pub const Rgb = struct { r: u8, g: u8, b: u8 };

    pub fn rgb(r: u8, g: u8, b: u8) Color {
        const v = @as(u32, r) << 24 | @as(u32, g) << 16 | @as(u32, b) << 8;
        // Zero would mean "none".
        return if (v == 0) .black else @fromBackingInt(@intCast(v));
    }

    /// The gray ramp letters used by frame boxes, 'A' (black) to 'X' (white).
    pub fn frame(letter: u8) Color {
        return @fromBackingInt(@intCast(@as(u32, letter) - 'A' + @backingInt(Color.gray00)));
    }

    pub fn split(c: Color) Rgb {
        var v = @backingInt(c);
        if (v & 0xffffff00 == 0) v = colormap[v];
        return .{ .r = @truncate(v >> 24), .g = @truncate(v >> 16), .b = @truncate(v >> 8) };
    }

    /// 0x00RRGGBB, the format of a Surface.
    pub fn pixel(c: Color) u32 {
        const s = c.split();
        return @as(u32, s.r) << 16 | @as(u32, s.g) << 8 | s.b;
    }

    pub fn lerp(a: Color, b: Color, weight: f32) Color {
        if (weight <= 0) return a;
        if (1 <= weight) return b;
        const x = a.split();
        const y = b.split();
        return .rgb(mix(x.r, y.r, weight), mix(x.g, y.g, weight), mix(x.b, y.b, weight));
    }

    fn mix(a: u8, b: u8, weight: f32) u8 {
        return @intFromFloat(@as(f32, @floatFromInt(b)) * weight + @as(f32, @floatFromInt(a)) * (1 - weight));
    }

    /// `fg` if it is readable on `bg`, otherwise black or white.
    pub fn contrast(fg: Color, bg: Color) Color {
        const f = fg.split();
        const b = bg.split();
        const dr = @as(i32, f.r) - b.r;
        const dg = @as(i32, f.g) - b.g;
        const distance = dr * dr * 3 + dg * dg * 10;
        if (@as(i32, f.r) * f.g + 0xd8 * 0xd8 < 2 * distance) return fg;
        return if (0xa0 < b.r or 0x50 < b.g) .black else .white;
    }

    /// Parses "red", "#rgb", "#rrggbb", or a decimal colormap index.
    pub fn parse(name: []const u8) ?Color {
        if (name.len == 0) return null;
        if (name.len < 3) {
            if (std.fmt.parseInt(u8, name, 10)) |index| return @fromBackingInt(@intCast(index)) else |_| {}
        }
        const hex = if (name[0] == '#') name[1..] else name;
        if (std.fmt.parseInt(u32, hex, 16)) |v| switch (hex.len) {
            3 => return .rgb(@intCast((v >> 8) * 0x11), @intCast((v >> 4 & 15) * 0x11), @intCast((v & 15) * 0x11)),
            6 => return .rgb(@truncate(v >> 16), @truncate(v >> 8), @truncate(v)),
            else => {},
        } else |_| {}
        return names.get(name);
    }

    const names: std.StaticStringMap(Color) = .initComptime(.{
        .{ "aqua", Color.rgb(0, 0xff, 0xff) },    .{ "black", Color.black },
        .{ "blue", Color.rgb(0, 0, 0xff) },       .{ "fuchsia", Color.rgb(0xff, 0, 0xff) },
        .{ "gray", Color.rgb(0x80, 0x80, 0x80) }, .{ "green", Color.rgb(0, 0x80, 0) },
        .{ "lime", Color.rgb(0, 0xff, 0) },       .{ "maroon", Color.rgb(0x80, 0, 0) },
        .{ "navy", Color.rgb(0, 0, 0x80) },       .{ "olive", Color.rgb(0x80, 0x80, 0) },
        .{ "orange", Color.rgb(0xff, 0xa5, 0) },  .{ "purple", Color.rgb(0x80, 0, 0x80) },
        .{ "red", Color.rgb(0xff, 0, 0) },        .{ "silver", Color.rgb(0xc0, 0xc0, 0xc0) },
        .{ "teal", Color.rgb(0, 0x80, 0x80) },    .{ "white", Color.rgb(0xff, 0xff, 0xff) },
        .{ "yellow", Color.rgb(0xff, 0xff, 0) },
    });
};

/// Changes gray75 and fits the rest of the gray ramp to it. Redraw afterwards.
pub fn setBackground(c: Color) void {
    const base = c.split();
    const lo: u32 = @backingInt(Color.gray00);
    const mid: u32 = @backingInt(Color.gray75);
    const hi: u32 = @backingInt(Color.gray99);
    for (lo..hi + 1) |i| {
        const n: u32 = @intCast(i);
        const ramp = struct {
            fn at(v: u8, index: u32) u32 {
                if (index <= mid) return @as(u32, v) * (index - lo) / (mid - lo);
                return @min(255, v + (0xff - 0xe0) * (index - mid) / (hi - mid));
            }
        }.at;
        colormap[i] = ramp(base.r, n) << 24 | ramp(base.g, n) << 16 | ramp(base.b, n) << 8;
    }
}

pub fn resetColormap() void {
    colormap = default_colormap;
}

pub const Colormap = [256]u32;
pub var colormap: Colormap = default_colormap;

const default_colormap: Colormap = .{
    0x00000000, 0xff000000, 0x00ff0000, 0xffff0000, 0x0000ff00, 0xff00ff00, 0x00ffff00, 0xffffff00,
    0x55555500, 0xc6717100, 0x71c67100, 0x8e8e3800, 0x7171c600, 0x8e388e00, 0x388e8e00, 0xaaaaaa00,
    0xa8a89800, 0xe8e8d800, 0x68685800, 0x98a8a800, 0xd8e8e800, 0x58686800, 0x9c9ca800, 0xdcdce800,
    0x5c5c6800, 0x9ca89c00, 0xdce8dc00, 0x5c685c00, 0x90909000, 0xc0c0c000, 0x50505000, 0xa0a0a000,
    0x00000000, 0x0d0d0d00, 0x1a1a1a00, 0x27272700, 0x34343400, 0x41414100, 0x4f4f4f00, 0x5c5c5c00,
    0x69696900, 0x76767600, 0x83838300, 0x90909000, 0x9e9e9e00, 0xababab00, 0xb8b8b800, 0xc5c5c500,
    0xd2d2d200, 0xe0e0e000, 0xe5e5e500, 0xeaeaea00, 0xefefef00, 0xf4f4f400, 0xf9f9f900, 0xffffff00,
    0x00000000, 0x00240000, 0x00480000, 0x006d0000, 0x00910000, 0x00b60000, 0x00da0000, 0x00ff0000,
    0x3f000000, 0x3f240000, 0x3f480000, 0x3f6d0000, 0x3f910000, 0x3fb60000, 0x3fda0000, 0x3fff0000,
    0x7f000000, 0x7f240000, 0x7f480000, 0x7f6d0000, 0x7f910000, 0x7fb60000, 0x7fda0000, 0x7fff0000,
    0xbf000000, 0xbf240000, 0xbf480000, 0xbf6d0000, 0xbf910000, 0xbfb60000, 0xbfda0000, 0xbfff0000,
    0xff000000, 0xff240000, 0xff480000, 0xff6d0000, 0xff910000, 0xffb60000, 0xffda0000, 0xffff0000,
    0x00003f00, 0x00243f00, 0x00483f00, 0x006d3f00, 0x00913f00, 0x00b63f00, 0x00da3f00, 0x00ff3f00,
    0x3f003f00, 0x3f243f00, 0x3f483f00, 0x3f6d3f00, 0x3f913f00, 0x3fb63f00, 0x3fda3f00, 0x3fff3f00,
    0x7f003f00, 0x7f243f00, 0x7f483f00, 0x7f6d3f00, 0x7f913f00, 0x7fb63f00, 0x7fda3f00, 0x7fff3f00,
    0xbf003f00, 0xbf243f00, 0xbf483f00, 0xbf6d3f00, 0xbf913f00, 0xbfb63f00, 0xbfda3f00, 0xbfff3f00,
    0xff003f00, 0xff243f00, 0xff483f00, 0xff6d3f00, 0xff913f00, 0xffb63f00, 0xffda3f00, 0xffff3f00,
    0x00007f00, 0x00247f00, 0x00487f00, 0x006d7f00, 0x00917f00, 0x00b67f00, 0x00da7f00, 0x00ff7f00,
    0x3f007f00, 0x3f247f00, 0x3f487f00, 0x3f6d7f00, 0x3f917f00, 0x3fb67f00, 0x3fda7f00, 0x3fff7f00,
    0x7f007f00, 0x7f247f00, 0x7f487f00, 0x7f6d7f00, 0x7f917f00, 0x7fb67f00, 0x7fda7f00, 0x7fff7f00,
    0xbf007f00, 0xbf247f00, 0xbf487f00, 0xbf6d7f00, 0xbf917f00, 0xbfb67f00, 0xbfda7f00, 0xbfff7f00,
    0xff007f00, 0xff247f00, 0xff487f00, 0xff6d7f00, 0xff917f00, 0xffb67f00, 0xffda7f00, 0xffff7f00,
    0x0000bf00, 0x0024bf00, 0x0048bf00, 0x006dbf00, 0x0091bf00, 0x00b6bf00, 0x00dabf00, 0x00ffbf00,
    0x3f00bf00, 0x3f24bf00, 0x3f48bf00, 0x3f6dbf00, 0x3f91bf00, 0x3fb6bf00, 0x3fdabf00, 0x3fffbf00,
    0x7f00bf00, 0x7f24bf00, 0x7f48bf00, 0x7f6dbf00, 0x7f91bf00, 0x7fb6bf00, 0x7fdabf00, 0x7fffbf00,
    0xbf00bf00, 0xbf24bf00, 0xbf48bf00, 0xbf6dbf00, 0xbf91bf00, 0xbfb6bf00, 0xbfdabf00, 0xbfffbf00,
    0xff00bf00, 0xff24bf00, 0xff48bf00, 0xff6dbf00, 0xff91bf00, 0xffb6bf00, 0xffdabf00, 0xffffe100,
    0x0000ff00, 0x0024ff00, 0x0048ff00, 0x006dff00, 0x0091ff00, 0x00b6ff00, 0x00daff00, 0x00ffff00,
    0x3f00ff00, 0x3f24ff00, 0x3f48ff00, 0x3f6dff00, 0x3f91ff00, 0x3fb6ff00, 0x3fdaff00, 0x3fffff00,
    0x7f00ff00, 0x7f24ff00, 0x7f48ff00, 0x7f6dff00, 0x7f91ff00, 0x7fb6ff00, 0x7fdaff00, 0x7fffff00,
    0xbf00ff00, 0xbf24ff00, 0xbf48ff00, 0xbf6dff00, 0xbf91ff00, 0xbfb6ff00, 0xbfdaff00, 0xbfffff00,
    0xff00ff00, 0xff24ff00, 0xff48ff00, 0xff6dff00, 0xff91ff00, 0xffb6ff00, 0xffdaff00, 0xffffff00,
};

test "parse and contrast" {
    const expectEqual = std.testing.expectEqual;
    try expectEqual(Color.rgb(0xff, 0, 0x88), Color.parse("#f08").?);
    try expectEqual(Color.rgb(1, 2, 3), Color.parse("010203").?);
    try expectEqual(Color.rgb(0, 0, 0x80), Color.parse("navy").?);
    try expectEqual(Color.white, Color.contrast(.black, .windows_blue));
    try expectEqual(Color.black, Color.contrast(.black, .gray75));
    try expectEqual(0xe0e0e0, Color.gray75.pixel());
}
