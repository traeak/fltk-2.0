// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Reads GIF pictures. Of an animation this is the first frame.

const std = @import("std");
const image = @import("image.zig");

pub const Error = error{ InvalidGif, UnsupportedGif, OutOfMemory };

pub fn sizeOf(data: []const u8) ?image.Size {
    if (data.len < 10) return null;
    return .{ .width = std.mem.readInt(u16, data[6..8], .little), .height = std.mem.readInt(u16, data[8..10], .little) };
}

/// If the file ends too early the rest of the picture is transparent.
pub fn decode(gpa: std.mem.Allocator, data: []const u8) Error!image.Image {
    if (data.len < 13 or !std.mem.startsWith(u8, data, "GIF8")) return error.InvalidGif;
    var width: u32 = sizeOf(data).?.width;
    var height: u32 = sizeOf(data).?.height;
    var pos: usize = 13;
    const global = try colors(data, &pos, data[10]);
    var transparent: ?u8 = null;
    while (true) {
        switch (try byteAt(data, pos)) {
            '!' => {
                const kind = try byteAt(data, pos + 1);
                pos += 2;
                if (kind == 0xf9 and try byteAt(data, pos) >= 4 and try byteAt(data, pos + 1) & 1 != 0) transparent = try byteAt(data, pos + 4);
                while (true) {
                    const n = try byteAt(data, pos);
                    pos += @as(usize, n) + 1;
                    if (n == 0) break;
                }
            },
            ',' => break,
            // Such as the end, without a picture before it.
            else => return error.InvalidGif,
        }
    }
    if (data.len < pos + 11) return error.InvalidGif;
    const frame = data[pos + 1 ..][0..8];
    const flags = data[pos + 9];
    const left: usize = std.mem.readInt(u16, frame[0..2], .little);
    const top: usize = std.mem.readInt(u16, frame[2..4], .little);
    const w: usize = std.mem.readInt(u16, frame[4..6], .little);
    const h: usize = std.mem.readInt(u16, frame[6..8], .little);
    pos += 10;
    const own = try colors(data, &pos, flags);
    const table = if (own.len > 0) own else global;
    // Some leave out the size of the screen.
    if (width == 0) width = @intCast(left + w);
    if (height == 0) height = @intCast(top + h);
    const size: image.Size = .{ .width = width, .height = height };
    if (width == 0 or height == 0 or w == 0 or h == 0) return error.InvalidGif;
    if (size.isTooLarge() or w * h > image.most_pixels) return error.UnsupportedGif;
    const least = try byteAt(data, pos);
    if (least < 1 or least > 8) return error.InvalidGif;

    const pixels = try gpa.alloc(u8, w * h);
    defer gpa.free(pixels);
    const count = unpack(data[pos + 1 ..], @intCast(least), pixels);

    const rgba = try gpa.alloc(u8, @as(usize, width) * height * 4);
    @memset(rgba, 0);
    var rows: Rows = .{ .height = h, .interlaced = flags & 0x40 != 0 };
    var at: usize = 0;
    while (at < count) : (at += w) {
        const y = top + rows.next();
        if (y >= height) continue;
        for (pixels[at..@min(at + w, count)], left..) |index, x| {
            if (x >= width) break;
            if (index == transparent) continue;
            const c = 3 * @as(usize, index);
            // Black, if it is not in the table.
            const color: [3]u8 = if (c + 3 <= table.len) table[c..][0..3].* else .{ 0, 0, 0 };
            rgba[(y * width + x) * 4 ..][0..4].* = color ++ [1]u8{255};
        }
    }
    return .{ .width = width, .height = height, .rgba = rgba };
}

fn byteAt(data: []const u8, pos: usize) Error!u8 {
    return if (pos < data.len) data[pos] else error.InvalidGif;
}

/// The table of colors that begins there, if the flags say so.
fn colors(data: []const u8, pos: *usize, flags: u8) Error![]const u8 {
    if (flags & 0x80 == 0) return "";
    const len = @as(usize, 6) << @intCast(flags & 7);
    if (data.len - pos.* < len) return error.InvalidGif;
    defer pos.* += len;
    return data[pos.*..][0..len];
}

/// The order in which the rows come.
const Rows = struct {
    height: usize,
    interlaced: bool,
    y: usize = 0,
    pass: u2 = 0,

    fn next(r: *Rows) usize {
        const y = r.y;
        const steps = [4]usize{ 8, 8, 4, 2 };
        r.y += if (r.interlaced) steps[r.pass] else 1;
        while (r.interlaced and r.y >= r.height and r.pass < 3) {
            r.pass += 1;
            r.y = ([4]usize{ 0, 4, 2, 1 })[r.pass];
        }
        return y;
    }
};

/// The data comes in blocks with their length in front.
const Bits = struct {
    data: []const u8,
    pos: usize = 0,
    /// Bytes until the next length.
    left: usize = 0,
    buffer: u32 = 0,
    count: u5 = 0,

    fn next(b: *Bits, n: u4) ?u16 {
        while (b.count < n) {
            if (b.left == 0) {
                if (b.pos >= b.data.len or b.data[b.pos] == 0) return null;
                b.left = b.data[b.pos];
                b.pos += 1;
            }
            if (b.pos >= b.data.len) return null;
            b.buffer |= @as(u32, b.data[b.pos]) << b.count;
            b.count += 8;
            b.pos += 1;
            b.left -= 1;
        }
        const v: u16 = @intCast(b.buffer & ((@as(u32, 1) << n) - 1));
        b.buffer >>= n;
        b.count -= n;
        return v;
    }
};

/// LZW. Returns how many pixels there were.
fn unpack(data: []const u8, least: u4, out: []u8) usize {
    var bits: Bits = .{ .data = data };
    const clear = @as(u16, 1) << least;
    var before: [4096]u16 = undefined;
    var last: [4096]u8 = undefined;
    var lengths: [4096]u16 = undefined;
    for (0..clear) |i| {
        last[i] = @intCast(i);
        lengths[i] = 1;
    }
    var known: u16 = clear + 2;
    var width: u4 = least + 1;
    var previous: ?u16 = null;
    var n: usize = 0;
    while (n < out.len) {
        const code = bits.next(width) orelse break;
        if (code == clear) {
            known = clear + 2;
            width = least + 1;
            previous = null;
            continue;
        }
        if (code == clear + 1) break;
        const p = previous orelse {
            // The first one stands for itself.
            if (code > clear) break;
            out[n] = @intCast(code);
            n += 1;
            previous = code;
            continue;
        };
        if (code > known or (code == known and known == 4096)) break;
        // The one that is about to be made is the previous one with its own first
        // pixel at the end.
        const is_new = code == known;
        const len: usize = if (is_new) @as(usize, lengths[p]) + 1 else lengths[code];
        var c = if (is_new) p else code;
        var i = if (is_new) len - 1 else len;
        var first: u8 = undefined;
        while (i > 0) {
            i -= 1;
            first = last[c];
            if (n + i < out.len) out[n + i] = first;
            if (i > 0) c = before[c];
        }
        if (is_new and n + len - 1 < out.len) out[n + len - 1] = first;
        n = @min(out.len, n + len);
        if (known < 4096) {
            before[known] = p;
            last[known] = first;
            lengths[known] = lengths[p] + 1;
            known += 1;
            if (known == @as(u16, 1) << width and width < 12) width += 1;
        }
        previous = code;
    }
    return n;
}
