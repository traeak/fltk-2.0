// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Reads JPEG pictures, baseline and progressive, with 8 bits per sample: gray,
//! color, and CMYK. It only uses whole numbers, so the result is the same on
//! every computer.

const std = @import("std");
const image = @import("image.zig");

pub const Error = error{ InvalidJpeg, UnsupportedJpeg, OutOfMemory };

/// Usual are ten. Each one goes through the whole picture.
const most_scans = 100;

/// Where the numbers of a block go, from low to high frequencies.
const zigzag = [64]u8{
    0,  1,  8,  16, 9,  2,  3,  10, 17, 24, 32, 25, 18, 11, 4,  5,
    12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6,  7,  14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
};

const Huffman = struct {
    /// For codes of up to nine bits: the length and the value.
    quick: [512]u16 = @splat(0),
    values: [256]u8 = @splat(0),
    /// For each length: the first code after the last one, and what to add to a
    /// code to get its index.
    ends: [17]u32 = @splat(0),
    offsets: [17]i32 = @splat(0),

    fn init(counts: *const [16]u8, values: []const u8) error{InvalidJpeg}!Huffman {
        var h: Huffman = .{};
        @memcpy(h.values[0..values.len], values);
        var code: u32 = 0;
        var index: usize = 0;
        for (counts, 1..) |n, len| {
            h.offsets[len] = @as(i32, @intCast(index)) - @as(i32, @intCast(code));
            if (code + n > @as(u32, 1) << @intCast(len)) return error.InvalidJpeg;
            for (0..n) |_| {
                if (len <= 9) {
                    const shift: u4 = @intCast(9 - len);
                    @memset(h.quick[code << shift ..][0 .. @as(usize, 1) << shift], @intCast(len << 8 | values[index]));
                }
                code += 1;
                index += 1;
            }
            h.ends[len] = code;
            code <<= 1;
        }
        return h;
    }
};

const Component = struct {
    id: u8,
    h: u32,
    v: u32,
    quant_index: u8,
    /// Copied when it is first needed, because it may be replaced later.
    quant: ?[64]u16 = null,
    /// In samples, without what is only there to fill blocks.
    width: u32 = 0,
    height: u32 = 0,
    /// How many blocks are stored.
    blocks_wide: u32 = 0,
    blocks_high: u32 = 0,
    blocks: [][64]i16 = &.{},
    samples: []u8 = &.{},
    dc_table: u8 = 0,
    ac_table: u8 = 0,
    dc: i32 = 0,
};

const Scan = struct { start: u8, end: u8, high: u4, low: u4 };

/// The bits between two markers. Zeros after that.
const Bits = struct {
    data: []const u8,
    pos: usize,
    buffer: u64 = 0,
    count: u8 = 0,
    /// How many of these are not from the file.
    made_up: u32 = 0,

    fn fill(b: *Bits) void {
        while (b.count <= 48) {
            var byte: u8 = 0;
            if (b.pos < b.data.len and b.data[b.pos] != 0xff) {
                byte = b.data[b.pos];
                b.pos += 1;
            } else if (b.pos + 1 < b.data.len and b.data[b.pos + 1] == 0) {
                byte = 0xff;
                b.pos += 2;
            } else b.made_up +|= 8;
            b.buffer = b.buffer << 8 | byte;
            b.count += 8;
        }
    }

    /// More was read than there is.
    fn isOver(b: *const Bits) bool {
        return b.count < b.made_up;
    }

    fn peek(b: *Bits, n: u5) u32 {
        if (b.count < n) b.fill();
        return @intCast(b.buffer >> @intCast(b.count - n) & ((@as(u64, 1) << n) - 1));
    }

    fn take(b: *Bits, n: u5) u32 {
        const v = b.peek(n);
        b.count -= n;
        return v;
    }

    /// A number of so many bits, where a zero in front means a negative one.
    fn signed(b: *Bits, n: u5) i32 {
        if (n == 0) return 0;
        const v: i32 = @intCast(b.take(n));
        return if (v < @as(i32, 1) << (n - 1)) v - (@as(i32, 1) << n) + 1 else v;
    }

    fn symbol(b: *Bits, h: *const Huffman) error{InvalidJpeg}!u8 {
        const q = h.quick[b.peek(9)];
        if (q != 0) {
            b.count -= @intCast(q >> 8);
            return @truncate(q);
        }
        const all = b.peek(16);
        for (10..17) |len| {
            const code = all >> @intCast(16 - len);
            if (code < h.ends[len]) {
                b.count -= @intCast(len);
                const index = @as(i32, @intCast(code)) + h.offsets[len];
                return if (index >= 0 and index < 256) h.values[@intCast(index)] else error.InvalidJpeg;
            }
        }
        return error.InvalidJpeg;
    }

    /// Goes on after a restart marker, if the next one is one.
    fn restart(b: *Bits) bool {
        var i = b.pos;
        while (i + 1 < b.data.len) : (i += 1) {
            if (b.data[i] != 0xff or b.data[i + 1] == 0 or b.data[i + 1] == 0xff) continue;
            if (b.data[i + 1] & 0xf8 != 0xd0) break;
            b.* = .{ .data = b.data, .pos = i + 2 };
            return true;
        }
        return false;
    }
};

const Decoder = struct {
    arena: std.mem.Allocator,
    data: []const u8,
    pos: usize = 2,
    width: u32 = 0,
    height: u32 = 0,
    progressive: bool = false,
    components: []Component = &.{},
    most_h: u32 = 1,
    most_v: u32 = 1,
    quants: [4]?[64]u16 = @splat(null),
    dc_tables: [4]?Huffman = @splat(null),
    ac_tables: [4]?Huffman = @splat(null),
    /// Groups of blocks between restarts, or zero.
    interval: u32 = 0,
    /// What Adobe programs say about the colors.
    adobe: ?u8 = null,
    /// How the camera was held.
    turn: ?Turn = null,
    /// How many blocks have no numbers any more in a progressive scan.
    empty: u32 = 0,

    fn segment(d: *Decoder) Error![]const u8 {
        if (d.data.len - d.pos < 2) return error.InvalidJpeg;
        const len = std.mem.readInt(u16, d.data[d.pos..][0..2], .big);
        if (len < 2 or d.data.len - d.pos < len) return error.InvalidJpeg;
        defer d.pos += len;
        return d.data[d.pos + 2 .. d.pos + len];
    }

    /// Returns null at the end.
    fn marker(d: *Decoder) ?u8 {
        // Whatever is in between is skipped.
        while (d.pos + 1 < d.data.len) : (d.pos += 1) {
            const m = d.data[d.pos + 1];
            if (d.data[d.pos] != 0xff or m == 0 or m == 0xff) continue;
            d.pos += 2;
            return if (m == 0xd9) null else m;
        }
        return null;
    }

    fn readAll(d: *Decoder) Error!void {
        var scans: usize = 0;
        while (scans < most_scans) {
            const m = d.marker() orelse break;
            d.readSegment(m) catch |err| {
                // Shows what has come so far.
                if (err != error.OutOfMemory and scans > 0) break;
                return err;
            };
            if (m == 0xda) scans += 1;
        }
        if (scans == 0) return error.InvalidJpeg;
    }

    fn readSegment(d: *Decoder, m: u8) Error!void {
        switch (m) {
            0xc0, 0xc1, 0xc2 => {
                d.progressive = m == 0xc2;
                try d.readFrame(try d.segment());
            },
            0xc4 => try d.readHuffman(try d.segment()),
            0xdb => try d.readQuants(try d.segment()),
            0xdd => {
                const s = try d.segment();
                if (s.len < 2) return error.InvalidJpeg;
                d.interval = std.mem.readInt(u16, s[0..2], .big);
            },
            0xda => try d.readScan(try d.segment()),
            0xe1 => {
                const s = try d.segment();
                // Like sizeOf(), only if it comes before the size.
                if (d.turn == null and d.components.len == 0) d.turn = turnOf(s);
            },
            0xee => {
                const s = try d.segment();
                if (s.len >= 12 and std.mem.startsWith(u8, s, "Adobe")) d.adobe = s[11];
            },
            // Without loss, or with arithmetic coding.
            0xc3, 0xc5...0xc7, 0xc9...0xcb, 0xcd...0xcf => return error.UnsupportedJpeg,
            // These have no content.
            0x01, 0xd0...0xd8 => {},
            else => _ = try d.segment(),
        }
    }

    fn readFrame(d: *Decoder, s: []const u8) Error!void {
        if (d.components.len > 0 or s.len < 6) return error.InvalidJpeg;
        if (s[0] != 8) return error.UnsupportedJpeg;
        d.height = std.mem.readInt(u16, s[1..3], .big);
        d.width = std.mem.readInt(u16, s[3..5], .big);
        const n = s[5];
        if (d.width == 0) return error.InvalidJpeg;
        const size: image.Size = .{ .width = d.width, .height = d.height };
        // Without a height it would come after the picture.
        if (d.height == 0 or size.isTooLarge() or (n != 1 and n != 3 and n != 4)) return error.UnsupportedJpeg;
        if (s.len < 6 + 3 * @as(usize, n)) return error.InvalidJpeg;
        const all = try d.arena.alloc(Component, n);
        for (all, 0..) |*c, i| {
            const b = s[6 + 3 * i ..][0..3];
            c.* = .{ .id = b[0], .h = b[1] >> 4, .v = b[1] & 15, .quant_index = b[2] };
            if (c.h < 1 or c.h > 4 or c.v < 1 or c.v > 4 or c.quant_index > 3) return error.InvalidJpeg;
            d.most_h = @max(d.most_h, c.h);
            d.most_v = @max(d.most_v, c.v);
        }
        // Factors mean nothing if there is only one.
        if (n == 1) {
            all[0].h = 1;
            all[0].v = 1;
            d.most_h = 1;
            d.most_v = 1;
        }
        for (all) |*c| {
            c.width = up(d.width * c.h, d.most_h);
            c.height = up(d.height * c.v, d.most_v);
            c.blocks_wide = up(d.width, 8 * d.most_h) * c.h;
            c.blocks_high = up(d.height, 8 * d.most_v) * c.v;
            c.blocks = try d.arena.alloc([64]i16, @as(usize, c.blocks_wide) * c.blocks_high);
            @memset(c.blocks, @splat(0));
        }
        d.components = all;
    }

    fn readHuffman(d: *Decoder, segment_: []const u8) Error!void {
        var s = segment_;
        while (s.len > 0) {
            if (s.len < 17 or s[0] & 15 > 3 or s[0] >> 4 > 1) return error.InvalidJpeg;
            var n: usize = 0;
            for (s[1..17]) |c| n += c;
            if (n > 256 or s.len < 17 + n) return error.InvalidJpeg;
            const tables = if (s[0] >> 4 == 0) &d.dc_tables else &d.ac_tables;
            tables[s[0] & 15] = try .init(s[1..17], s[17..][0..n]);
            s = s[17 + n ..];
        }
    }

    fn readQuants(d: *Decoder, segment_: []const u8) Error!void {
        var s = segment_;
        while (s.len > 0) {
            const wide = s[0] >> 4 != 0;
            const len: usize = if (wide) 129 else 65;
            if (s[0] & 15 > 3 or s.len < len) return error.InvalidJpeg;
            var table: [64]u16 = undefined;
            for (zigzag, 0..) |to, i| table[to] = if (wide) std.mem.readInt(u16, s[1 + 2 * i ..][0..2], .big) else s[1 + i];
            d.quants[s[0] & 15] = table;
            s = s[len..];
        }
    }

    fn readScan(d: *Decoder, s: []const u8) Error!void {
        if (s.len < 1 or d.components.len == 0) return error.InvalidJpeg;
        const n = s[0];
        if (n < 1 or n > d.components.len or s.len < 4 + 2 * @as(usize, n)) return error.InvalidJpeg;
        const last = s[1 + 2 * @as(usize, n) ..];
        const scan: Scan = if (d.progressive)
            .{ .start = last[0], .end = last[1], .high = @intCast(last[2] >> 4), .low = @intCast(last[2] & 15) }
        else
            .{ .start = 0, .end = 63, .high = 0, .low = 0 };
        if (scan.start > scan.end or scan.end > 63 or scan.low > 13) return error.InvalidJpeg;
        if (d.progressive and ((scan.start == 0) != (scan.end == 0) or (scan.start > 0 and n > 1))) return error.InvalidJpeg;

        var chosen: [4]*Component = undefined;
        for (chosen[0..n], 0..) |*to, i| {
            const b = s[1 + 2 * i ..][0..2];
            to.* = for (d.components) |*c| {
                if (c.id == b[0]) break c;
            } else return error.InvalidJpeg;
            for (chosen[0..i]) |other| if (other == to.*) return error.InvalidJpeg;
            const c = to.*;
            c.dc_table = b[1] >> 4;
            c.ac_table = b[1] & 15;
            if (c.dc_table > 3 or c.ac_table > 3) return error.InvalidJpeg;
            if (scan.start == 0 and scan.high == 0 and d.dc_tables[c.dc_table] == null) return error.InvalidJpeg;
            if (scan.end > 0 and d.ac_tables[c.ac_table] == null) return error.InvalidJpeg;
            if (c.quant == null) c.quant = d.quants[c.quant_index] orelse return error.InvalidJpeg;
        }
        d.readBlocks(scan, chosen[0..n]);
    }

    /// Damaged parts stay as they are.
    fn readBlocks(d: *Decoder, scan: Scan, chosen: []const *Component) void {
        var bits: Bits = .{ .data = d.data, .pos = d.pos };
        defer d.pos = bits.pos;
        const alone = chosen.len == 1;
        // One component alone has only the blocks that it needs. Several take
        // turns, and fill up the last ones.
        const wide = if (alone) up(chosen[0].width, 8) else up(d.width, 8 * d.most_h);
        const high = if (alone) up(chosen[0].height, 8) else up(d.height, 8 * d.most_v);
        const count = wide * high;
        d.reset(chosen);
        var is_bad = false;
        for (0..count) |i| {
            if (d.interval > 0 and i > 0 and i % d.interval == 0) {
                if (!bits.restart()) return;
                d.reset(chosen);
                is_bad = false;
            }
            if (is_bad) continue;
            const x: u32 = @intCast(i % wide);
            const y: u32 = @intCast(i / wide);
            if (alone) {
                is_bad = !d.readBlock(&bits, scan, chosen[0], x, y);
            } else for (chosen) |c| {
                for (0..c.v) |row| for (0..c.h) |column| {
                    if (!is_bad) is_bad = !d.readBlock(&bits, scan, c, x * c.h + @as(u32, @intCast(column)), y * c.v + @as(u32, @intCast(row)));
                };
            }
            if (is_bad and d.interval == 0) return;
        }
    }

    fn reset(d: *Decoder, chosen: []const *Component) void {
        d.empty = 0;
        for (chosen) |c| c.dc = 0;
    }

    /// False if the data is damaged or over.
    fn readBlock(d: *Decoder, bits: *Bits, scan: Scan, c: *Component, x: u32, y: u32) bool {
        const block = &c.blocks[@as(usize, y) * c.blocks_wide + x];
        const done = if (!d.progressive)
            d.readWhole(bits, c, block)
        else if (scan.start == 0)
            d.readFirst(bits, scan, c, block)
        else if (scan.high == 0)
            d.readMore(bits, scan, c, block)
        else
            d.refine(bits, scan, c, block);
        done catch return false;
        return !bits.isOver();
    }

    fn difference(d: *Decoder, bits: *Bits, c: *Component) Error!void {
        const n = try bits.symbol(&d.dc_tables[c.dc_table].?);
        if (n > 15) return error.InvalidJpeg;
        c.dc +%= bits.signed(@intCast(n));
    }

    fn readWhole(d: *Decoder, bits: *Bits, c: *Component, block: *[64]i16) Error!void {
        try d.difference(bits, c);
        block[0] = @truncate(c.dc);
        const table = &d.ac_tables[c.ac_table].?;
        var k: usize = 1;
        while (k < 64) : (k += 1) {
            const s = try bits.symbol(table);
            const n: u5 = @intCast(s & 15);
            if (n == 0 and s != 0xf0) return;
            k += s >> 4;
            if (n == 0) continue;
            if (k > 63) return error.InvalidJpeg;
            block[zigzag[k]] = @truncate(bits.signed(n));
        }
    }

    fn readFirst(d: *Decoder, bits: *Bits, scan: Scan, c: *Component, block: *[64]i16) Error!void {
        if (scan.high == 0) {
            try d.difference(bits, c);
            block[0] = @truncate(c.dc << scan.low);
        } else if (bits.take(1) != 0) block[0] |= @as(i16, 1) << scan.low;
    }

    fn readMore(d: *Decoder, bits: *Bits, scan: Scan, c: *Component, block: *[64]i16) Error!void {
        if (d.empty > 0) {
            d.empty -= 1;
            return;
        }
        const table = &d.ac_tables[c.ac_table].?;
        var k: usize = scan.start;
        while (k <= scan.end) : (k += 1) {
            const s = try bits.symbol(table);
            const n: u5 = @intCast(s & 15);
            const skipped: u5 = @intCast(s >> 4);
            if (n == 0 and skipped < 15) {
                d.empty = (@as(u32, 1) << skipped) - 1 + bits.take(skipped);
                return;
            }
            k += skipped;
            if (n == 0) continue;
            if (k > scan.end) return error.InvalidJpeg;
            block[zigzag[k]] = @truncate(bits.signed(n) << scan.low);
        }
    }

    /// One more bit for each number that is not zero, and some new ones.
    fn refine(d: *Decoder, bits: *Bits, scan: Scan, c: *Component, block: *[64]i16) Error!void {
        const table = &d.ac_tables[c.ac_table].?;
        const one = @as(i16, 1) << scan.low;
        var k: usize = scan.start;
        if (d.empty == 0) while (k <= scan.end) {
            const s = try bits.symbol(table);
            var skipped: u5 = @intCast(s >> 4);
            var new: i16 = 0;
            if (s & 15 != 0) {
                new = if (bits.take(1) != 0) one else -one;
            } else if (skipped < 15) {
                d.empty = (@as(u32, 1) << skipped) + bits.take(skipped);
                break;
            }
            // Only those that are zero so far are skipped.
            while (k <= scan.end) : (k += 1) {
                const v = &block[zigzag[k]];
                if (v.* != 0) {
                    improve(bits, v, one);
                } else if (skipped > 0) {
                    skipped -= 1;
                } else {
                    v.* = new;
                    k += 1;
                    break;
                }
            }
        };
        if (d.empty == 0) return;
        d.empty -= 1;
        while (k <= scan.end) : (k += 1) {
            const v = &block[zigzag[k]];
            if (v.* != 0) improve(bits, v, one);
        }
    }

    fn improve(bits: *Bits, v: *i16, one: i16) void {
        if (bits.take(1) == 0 or v.* & one != 0) return;
        v.* +%= if (v.* > 0) one else -one;
    }

    // Pixels

    fn finish(d: *Decoder, gpa: std.mem.Allocator) Error!image.Image {
        for (d.components) |*c| {
            // A component that never came is gray.
            const quant: [64]u16 = c.quant orelse @splat(0);
            const stride = @as(usize, c.blocks_wide) * 8;
            c.samples = try d.arena.alloc(u8, c.blocks.len * 64);
            for (c.blocks, 0..) |*block, i| {
                transform(block, &quant, c.samples[i / c.blocks_wide * stride * 8 + i % c.blocks_wide * 8 ..], stride);
            }
        }
        const rgba = try gpa.alloc(u8, @as(usize, d.width) * d.height * 4);
        errdefer gpa.free(rgba);
        var lines: [4][]u8 = undefined;
        for (lines[0..d.components.len]) |*l| l.* = try d.arena.alloc(u8, d.width);
        const n = d.components.len;
        const ids_are_rgb = n == 3 and d.components[0].id == 'R' and d.components[1].id == 'G' and d.components[2].id == 'B';
        const is_luma = if (d.adobe) |a| a != 0 else n == 3 and !ids_are_rgb;
        const turn = d.turn orelse .none;
        const size = turn.apply(.{ .width = d.width, .height = d.height });
        for (0..d.height) |y| {
            for (d.components, lines[0..n]) |*c, line| d.stretch(c, y, line);
            for (0..d.width) |x| {
                const out = rgba[turn.place(x, y, d.width, d.height) * 4 ..][0..4];
                const a = lines[0][x];
                if (n == 1) {
                    out.* = .{ a, a, a, 255 };
                    continue;
                }
                var rgb: [3]u8 = if (is_luma) toRgb(a, lines[1][x], lines[2][x]) else .{ a, lines[1][x], lines[2][x] };
                if (n == 4) {
                    // Adobe programs store these the other way round.
                    const flip: u8 = if (d.adobe == null) 255 else 0;
                    const k: u32 = lines[3][x] ^ flip;
                    for (&rgb) |*v| v.* = @intCast(((v.* ^ flip) * k + 127) / 255);
                }
                out.* = rgb ++ [1]u8{255};
            }
        }
        return .{ .width = size.width, .height = size.height, .rgba = rgba };
    }

    /// One row of the picture. Components with fewer samples are made smooth.
    fn stretch(d: *const Decoder, c: *const Component, y: usize, out: []u8) void {
        const stride = @as(usize, c.blocks_wide) * 8;
        const vertical: Between = .at(y, c.v, d.most_v, c.height);
        const above = c.samples[vertical.first * stride ..][0..c.width];
        const below = c.samples[vertical.second * stride ..][0..c.width];
        if (c.h == d.most_h and c.v == d.most_v) return @memcpy(out, above[0..out.len]);
        const whole = 4 * d.most_h * d.most_v;
        for (out, 0..) |*p, x| {
            const across: Between = .at(x, c.h, d.most_h, c.width);
            const left = above[across.first] * (2 * d.most_v - vertical.part) + below[across.first] * vertical.part;
            const right = above[across.second] * (2 * d.most_v - vertical.part) + below[across.second] * vertical.part;
            p.* = @intCast((left * (2 * d.most_h - across.part) + right * across.part + whole / 2) / whole);
        }
    }
};

/// Two neighbors, and how near the second one is, in halves of the most samples.
const Between = struct {
    first: usize,
    second: usize,
    part: u32,

    fn at(i: usize, factor: u32, most: u32, len: u32) Between {
        // The samples are in the middle of what they stand for.
        const n = @as(i64, @intCast(2 * i + 1)) * factor - most;
        const first = @divFloor(n, 2 * most);
        return .{
            .first = @intCast(std.math.clamp(first, 0, len - 1)),
            .second = @intCast(std.math.clamp(first + 1, 0, len - 1)),
            .part = @intCast(n - first * 2 * most),
        };
    }
};

/// How to turn the stored picture to see it upright, with the numbers of Exif.
const Turn = enum(u8) {
    none = 1,
    mirror = 2,
    half = 3,
    flip = 4,
    /// At the diagonal from the top left.
    transpose = 5,
    right = 6,
    /// At the other diagonal.
    transverse = 7,
    left = 8,

    fn apply(t: Turn, s: image.Size) image.Size {
        return switch (t) {
            .none, .mirror, .half, .flip => s,
            .transpose, .right, .transverse, .left => .{ .width = s.height, .height = s.width },
        };
    }

    /// Which pixel of the result this one is. The size is that of the stored one.
    fn place(t: Turn, x: usize, y: usize, w: usize, h: usize) usize {
        return switch (t) {
            .none => y * w + x,
            .mirror => y * w + (w - 1 - x),
            .half => (h - 1 - y) * w + (w - 1 - x),
            .flip => (h - 1 - y) * w + x,
            .transpose => x * h + y,
            .right => x * h + (h - 1 - y),
            .transverse => (w - 1 - x) * h + (h - 1 - y),
            .left => (w - 1 - x) * h + y,
        };
    }
};

/// What an Exif segment says about it. Null if it says nothing.
fn turnOf(segment: []const u8) ?Turn {
    if (!std.mem.startsWith(u8, segment, "Exif\x00\x00")) return null;
    const s = segment[6..];
    if (s.len < 8) return null;
    const order: std.builtin.Endian = if (std.mem.startsWith(u8, s, "II")) .little else if (std.mem.startsWith(u8, s, "MM")) .big else return null;
    const start: usize = std.mem.readInt(u32, s[4..8], order);
    if (start > s.len or s.len - start < 2) return null;
    const count = std.mem.readInt(u16, s[start..][0..2], order);
    var rest = s[start + 2 ..];
    for (0..count) |_| {
        if (rest.len < 12) return null;
        const is_short = std.mem.readInt(u16, rest[2..4], order) == 3;
        if (std.mem.readInt(u16, rest[0..2], order) == 0x112 and is_short) {
            const v = std.mem.readInt(u16, rest[8..10], order);
            return if (v >= 1 and v <= 8) @fromBackingInt(@intCast(v)) else null;
        }
        rest = rest[12..];
    }
    return null;
}

fn up(a: u32, b: u32) u32 {
    return (a + b - 1) / b;
}

fn byteOf(v: i32) u8 {
    return @intCast(std.math.clamp(v, 0, 255));
}

fn toRgb(y: u8, blue: u8, red: u8) [3]u8 {
    const l = (@as(i32, y) << 16) + 32768;
    const cb = @as(i32, blue) - 128;
    const cr = @as(i32, red) - 128;
    return .{
        byteOf((l + 91881 * cr) >> 16),
        byteOf((l - 22554 * cb - 46802 * cr) >> 16),
        byteOf((l + 116130 * cb) >> 16),
    };
}

/// From frequencies to samples, with the usual method for whole numbers by
/// Loeffler, Ligtenberg and Moschytz. Damaged files may overflow; that is harmless.
fn transform(block: *const [64]i16, quant: *const [64]u16, out: []u8, stride: usize) void {
    var t: [64]i32 = undefined;
    for (&t, block, quant) |*to, v, q| to.* = @as(i32, v) *% q;
    // Keeps two more bits after the first pass.
    for (0..8) |i| pass(&t, i, 8, 11);
    for (0..8) |i| {
        pass(&t, 8 * i, 1, 18);
        for (out[i * stride ..][0..8], t[8 * i ..][0..8]) |*p, v| p.* = byteOf(v +| 128);
    }
}

fn pass(t: *[64]i32, start: usize, step: usize, comptime shift: u5) void {
    var s: [8]i32 = undefined;
    for (&s, 0..) |*v, i| v.* = t[start + i * step];
    const z1 = (s[2] +% s[6]) *% 4433;
    const even2 = z1 -% s[6] *% 15137;
    const even3 = z1 +% s[2] *% 6270;
    const even0 = (s[0] +% s[4]) *% 8192;
    const even1 = (s[0] -% s[4]) *% 8192;
    const a = [4]i32{ even0 +% even3, even1 +% even2, even1 -% even2, even0 -% even3 };

    const z5 = (s[7] +% s[3] +% s[5] +% s[1]) *% 9633;
    const z3 = z5 -% (s[7] +% s[3]) *% 16069;
    const z4 = z5 -% (s[5] +% s[1]) *% 3196;
    const y1 = (s[7] +% s[1]) *% -7373;
    const y2 = (s[5] +% s[3]) *% -20995;
    const b = [4]i32{
        s[1] *% 12299 +% y1 +% z4,
        s[3] *% 25172 +% y2 +% z3,
        s[5] *% 16819 +% y2 +% z4,
        s[7] *% 2446 +% y1 +% z3,
    };
    const half = @as(i32, 1) << (shift - 1);
    for (0..4) |i| {
        t[start + i * step] = (a[i] +% b[i] +% half) >> shift;
        t[start + (7 - i) * step] = (a[i] -% b[i] +% half) >> shift;
    }
}

/// Only looks for the size, as decode() returns it.
pub fn sizeOf(data: []const u8) ?image.Size {
    if (!std.mem.startsWith(u8, data, "\xff\xd8")) return null;
    var pos: usize = 2;
    var turn: ?Turn = null;
    while (pos + 9 <= data.len) {
        const m = data[pos + 1];
        if (data[pos] != 0xff or m == 0 or m == 0xff or m == 1 or m & 0xf8 == 0xd0) {
            pos += 1;
            continue;
        }
        if (m == 0xda or m == 0xd9) return null;
        if (m >= 0xc0 and m <= 0xcf and m != 0xc4 and m != 0xc8 and m != 0xcc) return (turn orelse Turn.none).apply(.{
            .width = std.mem.readInt(u16, data[pos + 7 ..][0..2], .big),
            .height = std.mem.readInt(u16, data[pos + 5 ..][0..2], .big),
        });
        const len: usize = std.mem.readInt(u16, data[pos + 2 ..][0..2], .big);
        if (m == 0xe1 and turn == null and len >= 2 and pos + 2 + len <= data.len) turn = turnOf(data[pos + 4 .. pos + 2 + len]);
        pos += 2 + len;
    }
    return null;
}

/// If the file is damaged or ends too early, this has the part that could be read.
pub fn decode(gpa: std.mem.Allocator, data: []const u8) Error!image.Image {
    if (!std.mem.startsWith(u8, data, "\xff\xd8")) return error.InvalidJpeg;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var d: Decoder = .{ .arena = arena.allocator(), .data = data };
    try d.readAll();
    return d.finish(gpa);
}
