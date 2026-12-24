// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Reads GIF pictures, also those that move: see Frames.

const std = @import("std");
const image = @import("image.zig");

pub const Error = error{ InvalidGif, UnsupportedGif, OutOfMemory };

pub fn sizeOf(data: []const u8) ?image.Size {
    if (data.len < 10) return null;
    return .{ .width = std.mem.readInt(u16, data[6..8], .little), .height = std.mem.readInt(u16, data[8..10], .little) };
}

/// The first frame. If the file ends too early the rest of the picture is transparent.
pub fn decode(gpa: std.mem.Allocator, data: []const u8) Error!image.Image {
    const frames: Frames = try .init(gpa, data);
    // Nothing was saved yet, as only a second frame needs that.
    defer gpa.free(frames.saved);
    return frames.image;
}

/// Goes through the frames of a GIF. Each is drawn over what the ones before have left, so there is
/// only one picture in memory, or two for some files.
pub const Frames = struct {
    gpa: std.mem.Allocator,
    /// The file. Not owned.
    data: []const u8,
    /// The frame as it is to be shown. The next one changes it.
    image: image.Image,
    /// Which one it is, from 0.
    index: usize = 0,
    /// How long to show it, in hundredths of a second.
    delay: u16 = 0,
    /// How often all of it is shown after the first time, or null for forever.
    repeats: ?u16 = 0,

    global: []const u8,
    first: usize,
    pos: usize,
    /// What to do with this frame before the next one.
    disposal: Disposal = .keep,
    place: Place = .{},
    /// What was there before this frame, if that has to come back.
    saved: []u8 = &.{},

    const Disposal = enum { keep, clear, restore };
    const Place = struct { left: usize = 0, top: usize = 0, w: usize = 0, h: usize = 0 };

    pub fn init(gpa: std.mem.Allocator, data: []const u8) Error!Frames {
        if (data.len < 13 or !std.mem.startsWith(u8, data, "GIF8")) return error.InvalidGif;
        const size = sizeOf(data).?;
        var pos: usize = 13;
        const global = try colors(data, &pos, data[10]);
        var f: Frames = .{
            .gpa = gpa,
            .data = data,
            .image = .{ .width = size.width, .height = size.height, .rgba = &.{} },
            .global = global,
            .first = pos,
            .pos = pos,
        };
        errdefer f.deinit();
        if (!try f.read()) return error.InvalidGif;
        return f;
    }

    pub fn deinit(f: *Frames) void {
        f.image.deinit(f.gpa);
        f.gpa.free(f.saved);
    }

    /// False if that was the last one, or if what follows is damaged. Then the picture stays as it is.
    pub fn next(f: *Frames) error{OutOfMemory}!bool {
        const there = f.read() catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => false,
        };
        if (there) f.index += 1;
        return there;
    }

    /// Back to the first one.
    pub fn restart(f: *Frames) error{OutOfMemory}!void {
        f.pos = f.first;
        f.index = 0;
        f.disposal = .keep;
        @memset(f.image.rgba, 0);
        // It could be read before.
        _ = f.read() catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        };
    }

    /// False at the end of the file. Changes nothing in the picture if there is an error.
    fn read(f: *Frames) Error!bool {
        const data = f.data;
        var pos = f.pos;
        var transparent: ?u8 = null;
        var delay: u16 = 0;
        var disposal: Disposal = .keep;
        while (true) {
            switch (try byteAt(data, pos)) {
                '!' => {
                    const kind = try byteAt(data, pos + 1);
                    pos += 2;
                    if (kind == 0xf9 and try byteAt(data, pos) >= 4) {
                        const flags = try byteAt(data, pos + 1);
                        delay = @as(u16, try byteAt(data, pos + 3)) << 8 | try byteAt(data, pos + 2);
                        transparent = if (flags & 1 != 0) try byteAt(data, pos + 4) else null;
                        disposal = switch (flags >> 2 & 7) {
                            2 => .clear,
                            3 => .restore,
                            else => .keep,
                        };
                    }
                    if (kind == 0xff and std.mem.startsWith(u8, data[@min(pos, data.len)..], "\x0bNETSCAPE2.0\x03\x01")) {
                        const n = @as(u16, try byteAt(data, pos + 15)) << 8 | try byteAt(data, pos + 14);
                        f.repeats = if (n == 0) null else n;
                    }
                    pos = afterBlocks(data, pos) orelse return error.InvalidGif;
                },
                ',' => break,
                ';' => return false,
                else => return error.InvalidGif,
            }
        }
        if (data.len < pos + 11) return error.InvalidGif;
        const frame = data[pos + 1 ..][0..8];
        const flags = data[pos + 9];
        const place: Place = .{
            .left = std.mem.readInt(u16, frame[0..2], .little),
            .top = std.mem.readInt(u16, frame[2..4], .little),
            .w = std.mem.readInt(u16, frame[4..6], .little),
            .h = std.mem.readInt(u16, frame[6..8], .little),
        };
        pos += 10;
        const own = try colors(data, &pos, flags);
        const table = if (own.len > 0) own else f.global;
        const w = place.w;
        const h = place.h;
        const i = &f.image;
        if (i.rgba.len == 0) {
            // Some leave out the size of the screen.
            if (i.width == 0) i.width = @intCast(place.left + w);
            if (i.height == 0) i.height = @intCast(place.top + h);
            if (i.width == 0 or i.height == 0) return error.InvalidGif;
            if ((image.Size{ .width = i.width, .height = i.height }).isTooLarge()) return error.UnsupportedGif;
        }
        if (w == 0 or h == 0) return error.InvalidGif;
        if (w * h > image.most_pixels) return error.UnsupportedGif;
        const least = try byteAt(data, pos);
        if (least < 1 or least > 8) return error.InvalidGif;

        const pixels = try f.gpa.alloc(u8, w * h);
        defer f.gpa.free(pixels);
        const count = unpack(data[pos + 1 ..], @intCast(least), pixels);
        if (i.rgba.len == 0) {
            i.rgba = try f.gpa.alloc(u8, @as(usize, i.width) * i.height * 4);
            @memset(i.rgba, 0);
        }
        if (disposal == .restore and f.saved.len == 0) f.saved = try f.gpa.alloc(u8, i.rgba.len);

        f.dispose();
        if (disposal == .restore) @memcpy(f.saved, i.rgba);
        f.draw(place, pixels[0..count], table, transparent, flags & 0x40 != 0);
        f.place = place;
        f.disposal = disposal;
        f.delay = delay;
        f.pos = afterBlocks(data, pos + 1) orelse data.len;
        return true;
    }

    fn dispose(f: *Frames) void {
        const i = &f.image;
        switch (f.disposal) {
            .keep => {},
            .clear => {
                const right = @min(i.width, f.place.left + f.place.w);
                if (f.place.left >= right) return;
                for (f.place.top..@max(f.place.top, @min(i.height, f.place.top + f.place.h))) |y| {
                    @memset(i.rgba[4 * (y * i.width + f.place.left) .. 4 * (y * i.width + right)], 0);
                }
            },
            .restore => @memcpy(i.rgba, f.saved),
        }
    }

    fn draw(f: *Frames, place: Place, pixels: []const u8, table: []const u8, transparent: ?u8, interlaced: bool) void {
        const i = &f.image;
        var rows: Rows = .{ .height = place.h, .interlaced = interlaced };
        var at: usize = 0;
        while (at < pixels.len) : (at += place.w) {
            const y = place.top + rows.next();
            if (y >= i.height) continue;
            for (pixels[at..@min(at + place.w, pixels.len)], place.left..) |index, x| {
                if (x >= i.width) break;
                if (index == transparent) continue;
                const c = 3 * @as(usize, index);
                // Black, if it is not in the table.
                const color: [3]u8 = if (c + 3 <= table.len) table[c..][0..3].* else .{ 0, 0, 0 };
                i.rgba[(y * i.width + x) * 4 ..][0..4].* = color ++ [1]u8{255};
            }
        }
    }
};

/// Where the blocks that begin here end. Null if the file ends before that.
fn afterBlocks(data: []const u8, start: usize) ?usize {
    var pos = start;
    while (pos < data.len) {
        const n = data[pos];
        pos += @as(usize, n) + 1;
        if (n == 0) return pos;
    }
    return null;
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
