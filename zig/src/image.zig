// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Reads pictures: PNG, GIF and JPEG. What it is follows from the content, as the
//! names of files are often wrong about it.

const std = @import("std");
const gif = @import("gif.zig");
const jpeg = @import("jpeg.zig");
const png = @import("png.zig");

pub const Error = png.Error || gif.Error || jpeg.Error || error{UnknownFormat};

pub const Image = struct {
    width: u32,
    height: u32,
    /// Four bytes per pixel, alpha not premultiplied.
    rgba: []u8,

    pub fn deinit(i: Image, gpa: std.mem.Allocator) void {
        gpa.free(i.rgba);
    }
};

pub const Size = struct {
    width: u32,
    height: u32,

    /// A small file can claim to be huge.
    pub fn isTooLarge(s: Size) bool {
        return @as(u64, s.width) * s.height > most_pixels;
    }
};

/// Pictures with more are refused.
pub const most_pixels = 40_000_000;

pub const Format = enum { png, gif, jpeg };

/// The first few bytes are enough.
pub fn formatOf(bytes: []const u8) ?Format {
    if (std.mem.startsWith(u8, bytes, "\x89PNG")) return .png;
    if (std.mem.startsWith(u8, bytes, "GIF8")) return .gif;
    if (std.mem.startsWith(u8, bytes, "\xff\xd8\xff")) return .jpeg;
    return null;
}

/// Only looks at the header. Null if there is none.
pub fn sizeOf(bytes: []const u8) ?Size {
    switch (formatOf(bytes) orelse return null) {
        .png => {
            if (bytes.len < 24) return null;
            return .{ .width = std.mem.readInt(u32, bytes[16..20], .big), .height = std.mem.readInt(u32, bytes[20..24], .big) };
        },
        .gif => return gif.sizeOf(bytes),
        .jpeg => return jpeg.sizeOf(bytes),
    }
}

pub fn decode(gpa: std.mem.Allocator, bytes: []const u8) Error!Image {
    return switch (formatOf(bytes) orelse return error.UnknownFormat) {
        .png => png.decode(gpa, bytes),
        .gif => gif.decode(gpa, bytes),
        .jpeg => jpeg.decode(gpa, bytes),
    };
}

const testing = std.testing;

fn expectLike(comptime name: []const u8, comptime reference: []const u8, tolerance: u8) !void {
    const gpa = testing.allocator;
    const bytes = @embedFile("testdata/" ++ name);
    const got = try decode(gpa, bytes);
    defer got.deinit(gpa);
    const wanted = try png.decode(gpa, @embedFile("testdata/" ++ reference));
    defer wanted.deinit(gpa);
    try testing.expectEqual(Size{ .width = wanted.width, .height = wanted.height }, sizeOf(bytes).?);
    try testing.expectEqual(wanted.width, got.width);
    try testing.expectEqual(wanted.height, got.height);
    for (got.rgba, wanted.rgba, 0..) |a, b, i| {
        // The color of what is transparent does not matter.
        if (wanted.rgba[i | 3] == 0 and i % 4 != 3) continue;
        const difference = @abs(@as(i32, a) - b);
        if (difference > tolerance) {
            std.debug.print("{s}: {d} instead of {d} at {d}, {d}\n", .{ name, a, b, i / 4 % got.width, i / 4 / got.width });
            return error.TestUnexpectedResult;
        }
    }
}

test "PNG pictures" {
    try expectLike("interlaced.png", "plain.png", 0);
    try expectLike("rgb16.png", "plain.png", 0);
    // With alpha.
    try expectLike("alpha16_interlaced.png", "frames.png", 0);
    try expectLike("gray16.png", "gray.png", 0);
    // Few bits, and one of the grays is transparent.
    inline for (.{ "gray1", "gray2", "gray4", "gray4_interlaced", "gray16_clear" }) |name| {
        const got = try decode(testing.allocator, @embedFile("testdata/" ++ name ++ ".png"));
        defer got.deinit(testing.allocator);
        const most: usize = if (name[4] == '1' and name.len == 5) 1 else if (name[4] == '2') 3 else 15;
        try testing.expectEqual(19, got.width);
        try testing.expectEqual(11, got.height);
        for (0..11) |y| for (0..19) |x| {
            const v = (x + 3 * y) % (most + 1);
            const gray: u8 = @intCast(v * 255 / most);
            const alpha: u8 = if (v == 1) 0 else 255;
            try testing.expectEqualSlices(u8, &.{ gray, gray, gray, alpha }, got.rgba[(y * 19 + x) * 4 ..][0..4]);
        };
    }
}

test "GIF pictures" {
    try expectLike("plain.gif", "plain.png", 0);
    try expectLike("interlaced.gif", "plain.png", 0);
    // Smaller than the screen, transparent, and with a second frame.
    try expectLike("frames.gif", "frames.png", 0);
}

test "GIF pictures that move" {
    const gpa = testing.allocator;
    // Each frame as ImageMagick shows it, one below the other. They leave what was there before in every
    // way that there is.
    const wanted = try png.decode(gpa, @embedFile("testdata/moving.png"));
    defer wanted.deinit(gpa);
    var frames: gif.Frames = try .init(gpa, @embedFile("testdata/moving.gif"));
    defer frames.deinit();
    const size = frames.image.rgba.len;
    for (0..2) |_| {
        for ([_]u16{ 5, 0, 7, 3, 300, 2 }, 0..) |delay, i| {
            errdefer std.debug.print("frame {d}\n", .{i});
            if (i > 0) try testing.expect(try frames.next());
            try testing.expectEqual(i, frames.index);
            try testing.expectEqual(delay, frames.delay);
            for (0..size / 4) |n| {
                const a = frames.image.rgba[4 * n ..][0..4];
                const b = wanted.rgba[i * size + 4 * n ..][0..4];
                if (a[3] != 0 or b[3] != 0) try testing.expectEqualSlices(u8, b, a);
            }
        }
        try testing.expect(!try frames.next());
        try testing.expectEqual(2, frames.repeats.?);
        try frames.restart();
    }
}

test "a GIF begins again without what the last frame left" {
    const gpa = testing.allocator;
    // Its first frame does not cover all of it.
    var frames: gif.Frames = try .init(gpa, @embedFile("testdata/frames.gif"));
    defer frames.deinit();
    const first = try gpa.dupe(u8, frames.image.rgba);
    defer gpa.free(first);
    try testing.expect(try frames.next());
    try testing.expect(!std.mem.eql(u8, first, frames.image.rgba));
    try frames.restart();
    try testing.expectEqualSlices(u8, first, frames.image.rgba);
}

test "JPEG pictures" {
    // The same picture stored in another way has the same pixels.
    inline for (.{
        .{ "444", "444" },     .{ "420", "420" },         .{ "422", "422" },               .{ "gray", "gray" },
        .{ "restart", "420" }, .{ "progressive", "420" }, .{ "progressive_gray", "gray" }, .{ "progressive_restart", "444" },
    }) |names| try expectLike(names[0] ++ ".jpg", names[1] ++ ".png", 2);
    try expectLike("cmyk.jpg", "cmyk.png", 3);
}

test "photos are turned as the camera says" {
    const gpa = testing.allocator;
    const plain = @embedFile("testdata/444.jpg");
    const upright = try decode(gpa, plain);
    defer upright.deinit(gpa);
    const w = upright.width;
    const h = upright.height;
    // Where the pixels 3, 0 and 0, 5 of the stored picture go.
    const places = [8][2][2]u32{
        .{ .{ 3, 0 }, .{ 0, 5 } },                 .{ .{ w - 4, 0 }, .{ w - 1, 5 } },
        .{ .{ w - 4, h - 1 }, .{ w - 1, h - 6 } }, .{ .{ 3, h - 1 }, .{ 0, h - 6 } },
        .{ .{ 0, 3 }, .{ 5, 0 } },                 .{ .{ h - 1, 3 }, .{ h - 6, 0 } },
        .{ .{ h - 1, w - 4 }, .{ h - 6, w - 1 } }, .{ .{ 0, w - 4 }, .{ 5, w - 1 } },
    };
    for ([_]bool{ false, true }) |is_big| for (0..10) |value| {
        const v: u8 = @intCast(value);
        const exif = if (is_big)
            "Exif\x00\x00MM\x00\x2a\x00\x00\x00\x08\x00\x01\x01\x12\x00\x03\x00\x00\x00\x01".* ++ [_]u8{ 0, v, 0, 0 }
        else
            "Exif\x00\x00II\x2a\x00\x08\x00\x00\x00\x01\x00\x12\x01\x03\x00\x01\x00\x00\x00".* ++ [_]u8{ v, 0, 0, 0 };
        const file = try std.mem.concat(gpa, u8, &.{ plain[0..2], &.{ 0xff, 0xe1, 0, exif.len + 2 }, &exif, plain[2..] });
        defer gpa.free(file);
        const got = try decode(gpa, file);
        defer got.deinit(gpa);
        try testing.expectEqual(Size{ .width = got.width, .height = got.height }, sizeOf(file).?);
        const is_known = v >= 1 and v <= 8;
        try testing.expectEqual(if (is_known and v >= 5) h else w, got.width);
        for (places[if (is_known) v - 1 else 0], [_]u32{ 3, 5 * w }) |to, from|
            try testing.expectEqualSlices(u8, upright.rgba[4 * from ..][0..4], got.rgba[4 * (to[1] * got.width + to[0]) ..][0..4]);
    };
}

test "damaged pictures" {
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(6);
    const random = prng.random();
    inline for (.{ "interlaced.png", "gray4_interlaced.png", "alpha16_interlaced.png", "plain.gif", "frames.gif", "moving.gif", "420.jpg", "restart.jpg", "progressive.jpg", "cmyk.jpg", "plain.png" }) |name| {
        const good = @embedFile("testdata/" ++ name);
        for (0..150) |round| {
            const copy = try gpa.dupe(u8, good);
            defer gpa.free(copy);
            for (0..random.uintAtMost(usize, 6)) |_| copy[random.uintLessThan(usize, copy.len)] = random.int(u8);
            const part = if (round % 2 == 0) copy else copy[0..random.uintAtMost(usize, copy.len)];
            // Not one that has become huge, as that takes long.
            const size = sizeOf(part) orelse continue;
            if (@as(u64, size.width) * size.height > 1 << 20) continue;
            const image = decode(gpa, part) catch continue;
            try testing.expectEqual(@as(usize, image.width) * image.height * 4, image.rgba.len);
            image.deinit(gpa);
            if (formatOf(part) != .gif) continue;
            var frames: gif.Frames = try .init(gpa, part);
            defer frames.deinit();
            while (try frames.next()) {}
            try frames.restart();
        }
    }
}
