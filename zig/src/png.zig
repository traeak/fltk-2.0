// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Reads all kinds of PNG images, with 16 bits per sample reduced to 8. Writes
//! uncompressed RGB.

const std = @import("std");
const Surface = @import("Surface.zig");

pub const Error = error{ InvalidPng, UnsupportedPng, OutOfMemory };

const signature = "\x89PNG\r\n\x1a\n";

const pictures = @import("image.zig");
pub const Image = pictures.Image;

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
    var interlaced = false;

    while (true) {
        if (data.len - pos < 12) return error.InvalidPng;
        const len = std.mem.readInt(u32, data[pos..][0..4], .big);
        if (data.len - pos - 12 < len) return error.InvalidPng;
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
            const size: pictures.Size = .{ .width = width, .height = height };
            if (size.isTooLarge() or 1 < body[12]) return error.UnsupportedPng;
            interlaced = body[12] == 1;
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
    const is_known = switch (depth) {
        1, 2, 4 => channels == 1,
        8 => true,
        16 => kind != 3,
        else => false,
    };
    if (!is_known) return error.InvalidPng;

    const passes: []const Pass = if (interlaced) &adam7 else &.{.{ .x = 0, .y = 0, .dx = 1, .dy = 1 }};
    const pixel_bits = channels * depth;
    var total: usize = 0;
    for (passes) |p| total += p.bytes(width, height, pixel_bits);
    const raw = try gpa.alloc(u8, total);
    defer gpa.free(raw);
    var in: std.Io.Reader = .fixed(compressed.items);
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var inflate: std.compress.flate.Decompress = .init(&in, .zlib, &window);
    inflate.reader.readSliceAll(raw) catch return error.InvalidPng;

    // The one color that is transparent in images without alpha or a palette.
    var clear: ?[3]u16 = null;
    if (kind != 3 and channels % 2 == 1 and 2 * channels <= transparency.len) {
        clear = @splat(0);
        for (clear.?[0..channels], 0..) |*v, i| v.* = std.mem.readInt(u16, transparency[2 * i ..][0..2], .big);
    }

    const rgba = try gpa.alloc(u8, @as(usize, width) * height * 4);
    errdefer gpa.free(rgba);
    var at: usize = 0;
    for (passes) |p| {
        const len = p.bytes(width, height, pixel_bits);
        if (len == 0) continue;
        const part = raw[at..][0..len];
        at += len;
        const columns = p.columns(width);
        const stride = (columns * pixel_bits + 7) / 8;
        try unfilter(part, stride, @max(1, pixel_bits / 8));
        for (0..p.rows(height)) |row_index| {
            const row = part[row_index * (stride + 1) + 1 ..][0..stride];
            const y = p.y + row_index * p.dy;
            for (0..columns) |column| {
                const out = rgba[(y * width + p.x + column * p.dx) * 4 ..][0..4];
                var s: [4]u16 = @splat(0);
                for (s[0..channels], column * channels..) |*v, i| v.* = sample(row, i, depth);
                if (kind == 3) {
                    const i: usize = s[0];
                    if (palette.len < 3 * i + 3) return error.InvalidPng;
                    out.* = palette[3 * i ..][0..3].* ++ [1]u8{if (i < transparency.len) transparency[i] else 255};
                    continue;
                }
                const is_clear = if (clear) |c| std.mem.eql(u16, c[0..channels], s[0..channels]) else false;
                var b: [4]u8 = undefined;
                for (&b, s) |*to, v| to.* = toByte(v, depth);
                out.* = switch (channels) {
                    1 => .{ b[0], b[0], b[0], 255 },
                    2 => .{ b[0], b[0], b[0], b[1] },
                    3 => .{ b[0], b[1], b[2], 255 },
                    else => b,
                };
                if (is_clear) out[3] = 0;
            }
        }
    }
    return .{ .width = width, .height = height, .rgba = rgba };
}

/// Which pixels a part of the file has: the first one, and the steps.
const Pass = struct {
    x: usize,
    y: usize,
    dx: usize,
    dy: usize,

    fn columns(p: Pass, width: usize) usize {
        return (width + p.dx - 1 - p.x) / p.dx;
    }

    fn rows(p: Pass, height: usize) usize {
        return (height + p.dy - 1 - p.y) / p.dy;
    }

    /// With one more for each row, that says how it is filtered.
    fn bytes(p: Pass, width: usize, height: usize, pixel_bits: usize) usize {
        const n = p.columns(width);
        return if (n == 0) 0 else ((n * pixel_bits + 7) / 8 + 1) * p.rows(height);
    }
};

/// The order of interlaced images.
const adam7 = [7]Pass{
    .{ .x = 0, .y = 0, .dx = 8, .dy = 8 },
    .{ .x = 4, .y = 0, .dx = 8, .dy = 8 },
    .{ .x = 0, .y = 4, .dx = 4, .dy = 8 },
    .{ .x = 2, .y = 0, .dx = 4, .dy = 4 },
    .{ .x = 0, .y = 2, .dx = 2, .dy = 4 },
    .{ .x = 1, .y = 0, .dx = 2, .dy = 2 },
    .{ .x = 0, .y = 1, .dx = 1, .dy = 2 },
};

fn sample(row: []const u8, i: usize, depth: u8) u16 {
    return switch (depth) {
        8 => row[i],
        16 => std.mem.readInt(u16, row[2 * i ..][0..2], .big),
        else => {
            const bit = i * depth;
            const shift: u3 = @intCast(8 - depth - bit % 8);
            return (row[bit / 8] >> shift) & ((@as(u8, 1) << @intCast(depth)) - 1);
        },
    };
}

fn toByte(v: u16, depth: u8) u8 {
    return switch (depth) {
        8 => @intCast(v),
        16 => @intCast((@as(u32, v) * 255 + 32767) / 65535),
        else => @intCast(v * 255 / ((@as(u16, 1) << @intCast(depth)) - 1)),
    };
}

fn unfilter(raw: []u8, stride: usize, bpp: usize) Error!void {
    var previous: ?[]const u8 = null;
    var at: usize = 0;
    while (at < raw.len) : (at += stride + 1) {
        const row = raw[at + 1 ..][0..stride];
        for (row, 0..) |*v, i| {
            const left: u8 = if (bpp <= i) row[i - bpp] else 0;
            const up: u8 = if (previous) |p| p[i] else 0;
            const corner: u8 = if (previous != null and bpp <= i) previous.?[i - bpp] else 0;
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
