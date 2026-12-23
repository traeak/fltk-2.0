// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Just enough PNG: reads 8 bit and palette images without interlacing,
//! writes uncompressed RGB.

const std = @import("std");
const Surface = @import("Surface.zig");

pub const Error = error{ InvalidPng, UnsupportedPng, OutOfMemory };

const signature = "\x89PNG\r\n\x1a\n";

pub const Image = struct {
    width: u32,
    height: u32,
    /// Four bytes per pixel, alpha not premultiplied.
    rgba: []u8,

    pub fn deinit(i: Image, gpa: std.mem.Allocator) void {
        gpa.free(i.rgba);
    }
};

const max_side = 1 << 14;

pub fn decode(gpa: std.mem.Allocator, data: []const u8) Error!Image {
    if (!std.mem.startsWith(u8, data, signature)) return error.InvalidPng;
    var pos: usize = signature.len;
    var compressed: std.ArrayList(u8) = .empty;
    defer compressed.deinit(gpa);
    var palette: []const u8 = &.{};
    var transparency: []const u8 = &.{};
    var width: u32 = 0;
    var height: u32 = 0;
    var depth: u8 = 0;
    var kind: u8 = 0;

    while (true) {
        if (data.len - pos < 12) return error.InvalidPng;
        const len = std.mem.readInt(u32, data[pos..][0..4], .big);
        if (len > data.len - pos - 12) return error.InvalidPng;
        const tag = data[pos + 4 ..][0..4];
        const body = data[pos + 8 ..][0..len];
        pos += 12 + @as(usize, len);
        if (std.mem.eql(u8, tag, "IHDR")) {
            if (len != 13) return error.InvalidPng;
            width = std.mem.readInt(u32, body[0..4], .big);
            height = std.mem.readInt(u32, body[4..8], .big);
            depth = body[8];
            kind = body[9];
            if (width == 0 or height == 0) return error.InvalidPng;
            if (width > max_side or height > max_side or body[12] != 0) return error.UnsupportedPng;
        } else if (std.mem.eql(u8, tag, "PLTE")) {
            palette = body;
        } else if (std.mem.eql(u8, tag, "tRNS")) {
            transparency = body;
        } else if (std.mem.eql(u8, tag, "IDAT")) {
            try compressed.appendSlice(gpa, body);
        } else if (std.mem.eql(u8, tag, "IEND")) {
            break;
        }
    }
    if (width == 0) return error.InvalidPng;
    const channels: usize = switch (kind) {
        0, 3 => 1,
        2 => 3,
        4 => 2,
        6 => 4,
        else => return error.InvalidPng,
    };
    if (depth != 8 and !(kind == 3 and (depth == 1 or depth == 2 or depth == 4))) return error.UnsupportedPng;

    const stride = (width * channels * depth + 7) / 8;
    const raw = try gpa.alloc(u8, (stride + 1) * height);
    defer gpa.free(raw);
    var in: std.Io.Reader = .fixed(compressed.items);
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var inflate: std.compress.flate.Decompress = .init(&in, .zlib, &window);
    inflate.reader.readSliceAll(raw) catch return error.InvalidPng;
    try unfilter(raw, stride, @max(1, channels * depth / 8));

    const rgba = try gpa.alloc(u8, @as(usize, width) * height * 4);
    errdefer gpa.free(rgba);
    for (0..height) |y| {
        const row = raw[y * (stride + 1) + 1 ..][0..stride];
        for (0..width) |x| {
            const out = rgba[(y * width + x) * 4 ..][0..4];
            const s = row[if (kind == 3) 0 else x * channels..];
            out.* = switch (kind) {
                0 => .{ s[0], s[0], s[0], if (transparency.len >= 2 and transparency[1] == s[0]) 0 else 255 },
                2 => .{ s[0], s[1], s[2], if (transparency.len >= 6 and transparency[1] == s[0] and
                    transparency[3] == s[1] and transparency[5] == s[2]) 0 else 255 },
                4 => .{ s[0], s[0], s[0], s[1] },
                6 => s[0..4].*,
                else => index: {
                    const bit = x * depth;
                    const shift: u3 = @intCast(8 - depth - bit % 8);
                    const mask: u8 = @intCast((@as(u16, 1) << @intCast(depth)) - 1);
                    const i: usize = (row[bit / 8] >> shift) & mask;
                    if (3 * i + 3 > palette.len) return error.InvalidPng;
                    const p = palette[3 * i ..];
                    break :index .{ p[0], p[1], p[2], if (i < transparency.len) transparency[i] else 255 };
                },
            };
        }
    }
    return .{ .width = width, .height = height, .rgba = rgba };
}

fn unfilter(raw: []u8, stride: usize, bpp: usize) Error!void {
    var previous: ?[]const u8 = null;
    var at: usize = 0;
    while (at < raw.len) : (at += stride + 1) {
        const row = raw[at + 1 ..][0..stride];
        for (row, 0..) |*v, i| {
            const left: u8 = if (i >= bpp) row[i - bpp] else 0;
            const up: u8 = if (previous) |p| p[i] else 0;
            const corner: u8 = if (previous != null and i >= bpp) previous.?[i - bpp] else 0;
            v.* +%= switch (raw[at]) {
                0 => 0,
                1 => left,
                2 => up,
                3 => @intCast((@as(u16, left) + up) / 2),
                4 => paeth(left, up, corner),
                else => return error.InvalidPng,
            };
        }
        previous = row;
    }
}

fn paeth(a: u8, b: u8, c: u8) u8 {
    const p = @as(i32, a) + b - c;
    const pa = @abs(p - a);
    const pb = @abs(p - b);
    const pc = @abs(p - c);
    if (pa <= pb and pa <= pc) return a;
    return if (pb <= pc) b else c;
}

/// For screenshots and tests. The caller frees the result.
pub fn encode(gpa: std.mem.Allocator, s: *const Surface) error{OutOfMemory}![]u8 {
    var raw: std.ArrayList(u8) = .empty;
    defer raw.deinit(gpa);
    for (0..s.height) |y| {
        try raw.append(gpa, 0);
        for (s.pixels[y * s.width ..][0..s.width]) |p|
            try raw.appendSlice(gpa, &.{ @truncate(p >> 16), @truncate(p >> 8), @truncate(p) });
    }

    // Stored blocks only.
    var z: std.ArrayList(u8) = .empty;
    defer z.deinit(gpa);
    try z.appendSlice(gpa, &.{ 0x78, 0x01 });
    var rest: []const u8 = raw.items;
    while (true) {
        const n: u16 = @intCast(@min(rest.len, 0xffff));
        const last = n == rest.len;
        try z.append(gpa, @intFromBool(last));
        try z.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToLittle(u16, n)));
        try z.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToLittle(u16, ~n)));
        try z.appendSlice(gpa, rest[0..n]);
        rest = rest[n..];
        if (last) break;
    }
    var a: u32 = 1;
    var b: u32 = 0;
    for (raw.items) |v| {
        a = (a + v) % 65521;
        b = (b + a) % 65521;
    }
    try z.appendSlice(gpa, &big(b << 16 | a));

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, signature);
    try chunk(gpa, &out, "IHDR", &(big(s.width) ++ big(s.height) ++ [_]u8{ 8, 2, 0, 0, 0 }));
    try chunk(gpa, &out, "IDAT", z.items);
    try chunk(gpa, &out, "IEND", "");
    return out.toOwnedSlice(gpa);
}

fn big(v: u32) [4]u8 {
    return std.mem.toBytes(std.mem.nativeToBig(u32, v));
}

fn chunk(gpa: std.mem.Allocator, out: *std.ArrayList(u8), tag: *const [4]u8, body: []const u8) !void {
    try out.appendSlice(gpa, &big(@intCast(body.len)));
    const start = out.items.len;
    try out.appendSlice(gpa, tag);
    try out.appendSlice(gpa, body);
    try out.appendSlice(gpa, &big(std.hash.Crc32.hash(out.items[start..])));
}

test "round trip" {
    const gpa = std.testing.allocator;
    var s: Surface = .{};
    defer s.deinit(gpa);
    try s.resize(gpa, 200, 150);
    for (s.pixels, 0..) |*p, i| p.* = @truncate(i *% 2654435 & 0xffffff);
    const bytes = try encode(gpa, &s);
    defer gpa.free(bytes);
    const image = try decode(gpa, bytes);
    defer image.deinit(gpa);
    try std.testing.expectEqual(200, image.width);
    for (s.pixels, 0..) |p, i| {
        const v = image.rgba[4 * i ..][0..4];
        try std.testing.expectEqual(p, @as(u32, v[0]) << 16 | @as(u32, v[1]) << 8 | v[2]);
    }
    try std.testing.expectError(error.InvalidPng, decode(gpa, bytes[0..60]));
}
