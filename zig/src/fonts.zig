// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Finds font files, and turns text into cached glyph bitmaps.

const std = @import("std");
const builtin = @import("builtin");
const complex = @import("complex.zig");
const Fallback = @import("Fallback.zig");
const files = @import("files.zig");
const shape = @import("shape.zig");
const TrueType = @import("TrueType.zig");
const Raster = @import("Raster.zig");

pub const Font = enum(u4) {
    helvetica,
    helvetica_bold,
    helvetica_italic,
    helvetica_bold_italic,
    courier,
    courier_bold,
    courier_italic,
    courier_bold_italic,
    times,
    times_bold,
    times_italic,
    times_bold_italic,

    pub fn bold(f: Font) Font {
        return @fromBackingInt(@intCast(@backingInt(f) | 1));
    }
    pub fn italic(f: Font) Font {
        return @fromBackingInt(@intCast(@backingInt(f) | 2));
    }
};

const font_count = @typeInfo(Font).@"enum".field_names.len;
/// Has many symbols; the first choice for characters that a font lacks.
const fallback_slot = font_count;

/// Best first. Compared without regard to case.
const candidates: [font_count + 1][]const []const u8 = .{
    &.{ "LiberationSans-Regular.ttf", "Arimo-Regular.ttf", "arial.ttf", "DejaVuSans.ttf", "NotoSans-Regular.ttf" },
    &.{ "LiberationSans-Bold.ttf", "Arimo-Bold.ttf", "arialbd.ttf", "Arial Bold.ttf", "DejaVuSans-Bold.ttf", "NotoSans-Bold.ttf" },
    &.{ "LiberationSans-Italic.ttf", "Arimo-Italic.ttf", "ariali.ttf", "Arial Italic.ttf", "DejaVuSans-Oblique.ttf", "NotoSans-Italic.ttf" },
    &.{ "LiberationSans-BoldItalic.ttf", "Arimo-BoldItalic.ttf", "arialbi.ttf", "Arial Bold Italic.ttf", "DejaVuSans-BoldOblique.ttf", "NotoSans-BoldItalic.ttf" },
    &.{ "LiberationMono-Regular.ttf", "Cousine-Regular.ttf", "cour.ttf", "Courier New.ttf", "DejaVuSansMono.ttf" },
    &.{ "LiberationMono-Bold.ttf", "Cousine-Bold.ttf", "courbd.ttf", "Courier New Bold.ttf", "DejaVuSansMono-Bold.ttf" },
    &.{ "LiberationMono-Italic.ttf", "Cousine-Italic.ttf", "couri.ttf", "Courier New Italic.ttf", "DejaVuSansMono-Oblique.ttf" },
    &.{ "LiberationMono-BoldItalic.ttf", "Cousine-BoldItalic.ttf", "courbi.ttf", "Courier New Bold Italic.ttf", "DejaVuSansMono-BoldOblique.ttf" },
    &.{ "LiberationSerif-Regular.ttf", "Tinos-Regular.ttf", "times.ttf", "Times New Roman.ttf", "DejaVuSerif.ttf" },
    &.{ "LiberationSerif-Bold.ttf", "Tinos-Bold.ttf", "timesbd.ttf", "Times New Roman Bold.ttf", "DejaVuSerif-Bold.ttf" },
    &.{ "LiberationSerif-Italic.ttf", "Tinos-Italic.ttf", "timesi.ttf", "Times New Roman Italic.ttf", "DejaVuSerif-Italic.ttf" },
    &.{ "LiberationSerif-BoldItalic.ttf", "Tinos-BoldItalic.ttf", "timesbi.ttf", "Times New Roman Bold Italic.ttf", "DejaVuSerif-BoldItalic.ttf" },
    &.{ "DejaVuSans.ttf", "Arial Unicode.ttf", "segoeui.ttf", "NotoSans-Regular.ttf" },
};

const system_dirs: []const []const u8 = switch (builtin.os.tag) {
    .windows => &.{"C:\\Windows\\Fonts"},
    .macos => &.{ "/System/Library/Fonts", "/Library/Fonts" },
    else => &.{ "/usr/share/fonts", "/usr/local/share/fonts", "/run/current-system/sw/share/X11/fonts" },
};

/// In the home directory.
const user_dirs: []const []const u8 = switch (builtin.os.tag) {
    .windows => &.{"AppData\\Local\\Microsoft\\Windows\\Fonts"},
    .macos => &.{"Library/Fonts"},
    else => &.{ ".local/share/fonts", ".fonts" },
};

pub const Glyph = struct {
    /// From the pen position to the top left of the bitmap.
    left: i32 = 0,
    top: i32 = 0,
    width: u32 = 0,
    height: u32 = 0,
    coverage: []u8 = &.{},
};

pub const Metrics = struct { ascent: f32, descent: f32 };

const Key = packed struct(u64) {
    /// Or the number of a glyph in a face.
    codepoint: u21,
    /// In 1/64 pixel.
    size: u20,
    /// Horizontal position within the pixel, in quarters.
    phase: u2,
    font: Font,
    face: u16 = 0,
    is_glyph: bool = false,
};

/// Letters that change with their neighbors, as they are drawn.
const Look = struct {
    face: u16,
    glyphs: []complex.Placed,
};

pub const Piece = struct {
    /// In the text.
    start: usize,
    end: usize,
    is_rtl: bool,
    face: u16,
    units_per_em: f32,
    /// Valid until the next piece is asked for.
    glyphs: []const complex.Placed,
    /// If a part of it is drawn by cutting it off, as with ligatures in Latin text. Of others whole
    /// glyphs belong to a character.
    is_cut: bool = false,

    /// Left and right of the characters between these bytes, from the left end.
    pub fn sides(p: Piece, start: usize, end: usize, size: f32) [2]f32 {
        var before: f32 = 0;
        var inside: f32 = 0;
        var total: f32 = 0;
        for (p.glyphs) |g| {
            total += g.advance;
            const at = p.start + g.cluster;
            if (at < start) before += g.advance else if (at < end) inside += g.advance;
        }
        const left = if (p.is_rtl) total - before - inside else before;
        const scale = size / p.units_per_em;
        return .{ left * scale, (left + inside) * scale };
    }
};

/// How many pieces are remembered.
const most_looks = 4096;
const most_pairs = 1 << 16;

/// Two characters of Latin, Greek or Cyrillic text next to each other.
const Pair = packed struct(u32) {
    /// What goes between them, in units of the font.
    kerning: i16 = 0,
    /// If the font has other glyphs for them, such as a ligature.
    is_exchanged: bool = false,
    is_known: bool = true,
    unused: u14 = 0,
};

const PairKey = packed struct(u64) {
    /// Or the numbers of glyphs.
    left: u21,
    right: u21,
    font: Font,
    is_glyphs: bool = false,
    script: u8 = 0,
    unused: u9 = 0,
};

const first_ascii = '!';
const ascii_count = '~' - '!' + 1;
const AsciiPairs = [ascii_count * ascii_count]Pair;

const Face = struct { bytes: []u8, font: TrueType };

pub const Fonts = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    paths: [font_count + 1]?[]u8 = @splat(null),
    faces: [font_count + 1]?Face = @splat(null),
    /// The face to use when another one is missing.
    default_slot: usize = 0,
    glyphs: std.AutoHashMapUnmanaged(Key, Glyph) = .empty,
    /// By font and text. Null if no font can do it, and then the characters are drawn one by one.
    looks: std.StringHashMapUnmanaged(?Look) = .empty,
    pairs: std.AutoHashMapUnmanaged(PairKey, Pair) = .empty,
    /// The same for the most common characters.
    ascii_pairs: [font_count]?*AsciiPairs = @splat(null),
    raster: Raster = .{},
    /// All other fonts, for what the ones above do not have.
    fallback: Fallback,

    /// `extra_dirs` are absolute, and searched along with the system's.
    pub fn init(gpa: std.mem.Allocator, io: std.Io, extra_dirs: []const []const u8) error{ OutOfMemory, NoFontFound }!Fonts {
        var f: Fonts = .{ .gpa = gpa, .io = io, .fallback = .{ .gpa = gpa, .io = io } };
        errdefer f.deinit();
        var ranks: [font_count + 1]usize = @splat(std.math.maxInt(usize));
        for ([_][]const []const u8{ extra_dirs, system_dirs }) |dirs| {
            for (dirs) |dir| try f.search(dir, &ranks);
        }
        if (files.home()) |home| for (user_dirs) |dir| {
            const path = try std.fs.path.join(gpa, &.{ home, dir });
            defer gpa.free(path);
            try f.search(path, &ranks);
        };
        for (0..f.paths.len) |slot| {
            if (try f.load(slot)) {
                f.default_slot = slot;
                return f;
            }
        }
        return error.NoFontFound;
    }

    pub fn deinit(f: *Fonts) void {
        var it = f.glyphs.valueIterator();
        while (it.next()) |g| f.gpa.free(g.coverage);
        f.glyphs.deinit(f.gpa);
        f.forgetLooks();
        f.looks.deinit(f.gpa);
        f.pairs.deinit(f.gpa);
        for (f.ascii_pairs) |table| if (table) |t| f.gpa.destroy(t);
        f.raster.deinit(f.gpa);
        f.fallback.deinit();
        for (f.paths) |path| if (path) |p| f.gpa.free(p);
        for (f.faces) |loaded| if (loaded) |v| f.gpa.free(v.bytes);
        f.* = undefined;
    }

    /// Directories that cannot be read are skipped.
    fn search(f: *Fonts, path: []const u8, ranks: *[font_count + 1]usize) error{OutOfMemory}!void {
        var dir = std.Io.Dir.cwd().openDir(f.io, path, .{ .iterate = true }) catch return;
        defer dir.close(f.io);
        var walker = try dir.walk(f.gpa);
        defer walker.deinit();
        while (true) {
            const entry = walker.next(f.io) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => continue,
            } orelse return;
            if (entry.kind == .directory) continue;
            {
                const full = try std.fs.path.join(f.gpa, &.{ path, entry.path });
                defer f.gpa.free(full);
                try f.fallback.add(full);
            }
            for (candidates, &f.paths, ranks) |names, *slot, *rank| {
                for (names, 0..) |name, i| {
                    if (rank.* <= i) break;
                    if (!std.ascii.eqlIgnoreCase(name, entry.basename)) continue;
                    const full = try std.fs.path.join(f.gpa, &.{ path, entry.path });
                    if (slot.*) |old| f.gpa.free(old);
                    slot.* = full;
                    rank.* = i;
                    break;
                }
            }
        }
    }

    /// False if there is no such font or it is broken.
    fn load(f: *Fonts, slot: usize) error{OutOfMemory}!bool {
        if (f.faces[slot] != null) return true;
        const path = f.paths[slot] orelse return false;
        const bytes = std.Io.Dir.cwd().readFileAlloc(f.io, path, f.gpa, .limited(64 << 20)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                f.forget(slot);
                return false;
            },
        };
        const font = TrueType.init(bytes, 0) catch {
            f.gpa.free(bytes);
            f.forget(slot);
            return false;
        };
        f.faces[slot] = .{ .bytes = bytes, .font = font };
        return true;
    }

    fn forget(f: *Fonts, slot: usize) void {
        f.gpa.free(f.paths[slot].?);
        f.paths[slot] = null;
    }

    fn face(f: *Fonts, font: Font) error{OutOfMemory}!*const TrueType {
        const slot: usize = @backingInt(font);
        const use = if (try f.load(slot)) slot else f.default_slot;
        return &f.faces[use].?.font;
    }

    const Found = Fallback.Found;

    fn find(f: *Fonts, font: Font, codepoint: u21) error{OutOfMemory}!Found {
        const main = try f.face(font);
        const glyph = main.glyphIndex(codepoint);
        if (glyph == 0 and try f.load(fallback_slot)) {
            const other = &f.faces[fallback_slot].?.font;
            const replacement = other.glyphIndex(codepoint);
            if (replacement != 0) return .{ .face = other, .glyph = replacement };
        }
        if (glyph == 0) if (try f.fallback.find(codepoint)) |found| return found;
        return .{ .face = main, .glyph = glyph };
    }

    /// If the letter and another form of it are in the same font.
    pub fn hasForm(f: *Fonts, font: Font, codepoint: u21, form: u21) error{OutOfMemory}!bool {
        const a = try f.find(font, codepoint);
        const b = try f.find(font, form);
        return a.face == b.face and a.glyph != 0 and b.glyph != 0;
    }

    pub fn metrics(f: *Fonts, font: Font, size: f32) error{OutOfMemory}!Metrics {
        const v = try f.face(font);
        const scale = size / v.units_per_em;
        return .{ .ascent = @round(v.ascent * scale), .descent = @round(v.descent * scale) };
    }

    pub fn width(f: *Fonts, font: Font, size: f32, text: []const u8) error{OutOfMemory}!f32 {
        var total: f32 = 0;
        var at: usize = 0;
        while (at < text.len) total += try f.widthAt(font, size, text, &at);
        return total;
    }

    /// Of the character at this byte, next to its neighbors. Moves on to the next one.
    pub fn widthAt(f: *Fonts, font: Font, size: f32, text: []const u8, at: *usize) error{OutOfMemory}!f32 {
        if (f.quickKerning(font, text, at.*)) |kerning| {
            const w = try f.advance(font, size, text[at.*]);
            at.* += 1;
            return if (kerning == 0) w else w + @as(f32, @floatFromInt(kerning)) * size / (try f.face(font)).units_per_em;
        }
        if (try f.pieceAt(font, text, at.*)) |p| {
            var it: Codepoints = .{ .bytes = text, .pos = at.* };
            _ = it.next();
            const left, const right = p.sides(at.*, it.pos, size);
            const is_last = it.pos == p.end;
            at.* = it.pos;
            return right - left + if (is_last) try f.spaceAfter(font, size, text, it.pos) else 0;
        }
        const s = try shape.at(f, font, text, at.*);
        at.* = s.next;
        if (s.is_mark) return 0;
        const c = s.code orelse return 0;
        return try f.advance(font, size, c) + try f.spaceAfter(font, size, text, s.next);
    }

    // Kerning and ligatures

    /// The fixed ones have columns that have to stay below each other.
    pub fn isSpaced(font: Font) bool {
        return @backingInt(font) & 12 != @backingInt(Font.courier);
    }

    /// For most text, as this is done a lot. Null if it is not that simple, or not known yet.
    fn quickKerning(f: *const Fonts, font: Font, text: []const u8, at: usize) ?i16 {
        if (128 <= text[at]) return null;
        if (!isSpaced(font)) return 0;
        const table = f.ascii_pairs[@backingInt(font)] orelse return null;
        const near: [4]u8 = .{
            if (0 < at) text[at - 1] else ' ',
            text[at],
            if (at + 1 < text.len) text[at + 1] else ' ',
            if (at + 2 < text.len) text[at + 2] else ' ',
        };
        var kerning: i16 = 0;
        for (near[0..3], near[1..4], 0..) |a, b, i| {
            if (128 <= a or 128 <= b) return null;
            if (a <= ' ' or b <= ' ' or a == 127 or b == 127) continue;
            const p = table[@as(usize, a - first_ascii) * ascii_count + (b - first_ascii)];
            if (!p.is_known or p.is_exchanged) return null;
            if (i == 1) kerning = p.kerning;
        }
        return kerning;
    }

    fn pair(f: *Fonts, font: Font, a: u21, b: u21) error{OutOfMemory}!Pair {
        if (!isSpaced(font) or !complex.isSpaced(a) or !complex.isSpaced(b)) return .{};
        if (a <= '~' and b <= '~') {
            const slot = &f.ascii_pairs[@backingInt(font)];
            if (slot.* == null) {
                slot.* = try f.gpa.create(AsciiPairs);
                @memset(slot.*.?, .{ .is_known = false });
            }
            const known = &slot.*.?[@as(usize, a - first_ascii) * ascii_count + (b - first_ascii)];
            if (!known.is_known) known.* = try f.findPair(font, a, b);
            return known.*;
        }
        const key: PairKey = .{ .left = a, .right = b, .font = font };
        if (f.pairs.get(key)) |known| return known;
        const new = try f.findPair(font, a, b);
        try f.rememberPair(key, new);
        return new;
    }

    fn rememberPair(f: *Fonts, key: PairKey, new: Pair) error{OutOfMemory}!void {
        if (most_pairs <= f.pairs.count()) f.pairs.clearRetainingCapacity();
        try f.pairs.put(f.gpa, key, new);
    }

    /// Only for characters that the font has itself.
    fn findPair(f: *Fonts, font: Font, a: u21, b: u21) error{OutOfMemory}!Pair {
        const script = complex.scriptOfPair(a, b) orelse return .{};
        const main = try f.face(font);
        const left = main.glyphIndex(a);
        const right = main.glyphIndex(b);
        if (left == 0 or right == 0) return .{};
        if (try complex.isExchanged(f.gpa, main, a, b, script)) return .{ .is_exchanged = true };
        return .{ .kerning = small(try complex.kerning(f.gpa, main, left, right, script)) };
    }

    fn small(v: i32) i16 {
        return std.math.lossyCast(i16, v);
    }

    /// Between what ends at this byte and what comes next in the text. It belongs to the first of
    /// them.
    pub fn spaceAfter(f: *Fonts, font: Font, size: f32, text: []const u8, end: usize) error{OutOfMemory}!f32 {
        if (end == 0 or text.len <= end or text[end] <= ' ' or text[end - 1] <= ' ' or !isSpaced(font)) return 0;
        const at = complex.previous(text, end);
        const a = complex.codeAt(text, at);
        const b = complex.codeAt(text, end);
        const p = try f.pair(font, a, b);
        // Within a ligature it is in there already.
        if (p.is_exchanged) return 0;
        const main = try f.face(font);
        var kerning = p.kerning;
        const left = try f.edgeGlyph(font, text, at, true);
        const right = try f.edgeGlyph(font, text, end, false);
        if (left != null or right != null) if (complex.scriptOfPair(a, b)) |script| {
            const l = left orelse main.glyphIndex(a);
            const r = right orelse main.glyphIndex(b);
            if (l == 0 or r == 0) return 0;
            const key: PairKey = .{ .left = @intCast(l), .right = @intCast(r), .font = font, .is_glyphs = true, .script = @backingInt(script) };
            kerning = if (f.pairs.get(key)) |known| known.kerning else new: {
                const v = small(try complex.kerning(f.gpa, main, l, r, script));
                try f.rememberPair(key, .{ .kerning = v });
                break :new v;
            };
        };
        return @as(f32, @floatFromInt(kerning)) * size / main.units_per_em;
    }

    /// The last or first glyph of the ligature that the character at this byte belongs to.
    fn edgeGlyph(f: *Fonts, font: Font, text: []const u8, at: usize, is_last: bool) error{OutOfMemory}!?u16 {
        const p = try f.letters(font, text, at) orelse return null;
        const look = try f.lookOf(font, text, p, false) orelse return null;
        var found: ?u16 = null;
        for (look.glyphs) |g| if (g.glyph != 0xffff) {
            found = g.glyph;
            if (!is_last) break;
        };
        return found;
    }

    /// Latin, Greek or Cyrillic letters around this byte that the font exchanges for others. Null if
    /// there are none, or too many.
    fn letters(f: *Fonts, font: Font, text: []const u8, at: usize) error{OutOfMemory}!?complex.Piece {
        const c = complex.codeAt(text, at);
        if (!isSpaced(font) or !complex.isSpaced(c)) return null;
        var count: usize = 1;
        var start = at;
        var first = c;
        while (0 < start) {
            const p = complex.previous(text, start);
            const before = complex.codeAt(text, p);
            if (!(try f.pair(font, before, first)).is_exchanged) break;
            count += 1;
            if (complex.longest < count) return null;
            start = p;
            first = before;
        }
        var it: Codepoints = .{ .bytes = text, .pos = at };
        var last = it.next().?;
        var end = it.pos;
        while (it.next()) |after| {
            if (!(try f.pair(font, last, after)).is_exchanged) break;
            count += 1;
            if (complex.longest < count) return null;
            end = it.pos;
            last = after;
        }
        if (count == 1) return null;
        const second = complex.codeAt(text, blk: {
            var next: Codepoints = .{ .bytes = text, .pos = start };
            _ = next.next();
            break :blk next.pos;
        });
        return .{ .start = start, .end = end, .script = complex.scriptOfPair(first, second) orelse return null };
    }

    /// The letters around this byte, if they have to be drawn together.
    pub fn pieceAt(f: *Fonts, font: Font, text: []const u8, at: usize) error{OutOfMemory}!?Piece {
        const p = try f.letters(font, text, at) orelse other: {
            // Below U+0580 there are no others.
            if (text[at] < 0xd6) return null;
            break :other complex.pieceAt(text, at) orelse return null;
        };
        const starts_word = !p.script.isPlain() and (p.start == 0 or complex.endsWord(text, p.start));
        const look = try f.lookOf(font, text, p, starts_word) orelse return null;
        return .{
            .start = p.start,
            .end = p.end,
            .is_rtl = p.script.isRtl(),
            .face = look.face,
            .units_per_em = f.numbered(look.face).units_per_em,
            .glyphs = look.glyphs,
            .is_cut = p.script.isPlain(),
        };
    }

    fn lookOf(f: *Fonts, font: Font, text: []const u8, p: complex.Piece, starts_word: bool) error{OutOfMemory}!?Look {
        const bytes = text[p.start..p.end];
        var key: [512]u8 = undefined;
        if (key.len <= bytes.len) return null;
        key[0] = @as(u8, @backingInt(font)) | @as(u8, @intFromBool(starts_word)) << 4;
        @memcpy(key[1..][0..bytes.len], bytes);
        const name = key[0 .. bytes.len + 1];
        if (f.looks.get(name)) |known| return known;
        {
            if (most_looks <= f.looks.count()) f.forgetLooks();
            const new = try f.findLook(font, bytes, p.script, starts_word);
            errdefer if (new) |l| f.gpa.free(l.glyphs);
            const copy = try f.gpa.dupe(u8, name);
            errdefer f.gpa.free(copy);
            try f.looks.put(f.gpa, copy, new);
            return new;
        }
    }

    fn forgetLooks(f: *Fonts) void {
        var it = f.looks.iterator();
        while (it.next()) |entry| {
            f.gpa.free(entry.key_ptr.*);
            if (entry.value_ptr.*) |l| f.gpa.free(l.glyphs);
        }
        f.looks.clearRetainingCapacity();
    }

    /// Our own come first, then all others.
    fn numbered(f: *Fonts, number: u16) *const TrueType {
        return if (number < f.faces.len) &f.faces[number].?.font else &f.fallback.sources.items[number - f.faces.len].font.?;
    }

    /// From the first font that has all of the characters and knows the script.
    fn findLook(f: *Fonts, font: Font, bytes: []const u8, script: complex.Script, starts_word: bool) error{OutOfMemory}!?Look {
        var codes: [128]u21 = undefined;
        var count: usize = 0;
        var all: usize = 0;
        var it: Codepoints = .{ .bytes = bytes };
        while (it.next()) |c| {
            all += 1;
            if (isInvisible(c)) continue;
            if (count == codes.len) return null;
            codes[count] = c;
            count += 1;
        }
        if (script.isPlain()) {
            const main_face = try f.face(font);
            const glyphs = try complex.shape(f.gpa, main_face, bytes, script, false) orelse return null;
            const slot: usize = @backingInt(font);
            return .{ .face = @intCast(if (f.faces[slot] != null) slot else f.default_slot), .glyphs = glyphs };
        }
        // A letter alone is itself in these.
        if (all == 1 and (script == .hebrew or script == .thai or script == .lao)) return null;
        const main: usize = @backingInt(font);
        for ([_]usize{ if (try f.load(main)) main else f.default_slot, fallback_slot }) |slot| {
            if (!try f.load(slot)) continue;
            const own = &f.faces[slot].?.font;
            for (codes[0..count]) |c| {
                if (own.glyphIndex(c) == 0) break;
            } else if (try complex.shape(f.gpa, own, bytes, script, starts_word)) |glyphs| return .{ .face = @intCast(slot), .glyphs = glyphs };
        }
        var from: usize = 0;
        while (try f.fallback.findAll(codes[0..count], from)) |i| {
            const number = std.math.cast(u16, i + f.faces.len) orelse return null;
            if (try complex.shape(f.gpa, f.numbered(number), bytes, script, starts_word)) |glyphs| return .{ .face = number, .glyphs = glyphs };
            from = i + 1;
        }
        return null;
    }

    pub fn advance(f: *Fonts, font: Font, size: f32, codepoint: u21) error{OutOfMemory}!f32 {
        if (codepoint < ' ' or isInvisible(codepoint)) return 0;
        const found = try f.find(font, codepoint);
        return found.face.advance(found.glyph) * size / found.face.units_per_em;
    }

    /// `phase` is how many quarter pixels the glyph is moved right.
    pub fn glyphBitmap(f: *Fonts, font: Font, size: f32, codepoint: u21, phase: u2) error{OutOfMemory}!Glyph {
        const key: Key = .{
            .codepoint = codepoint,
            .size = @intFromFloat(std.math.clamp(size, 0, 4096) * 64),
            .phase = phase,
            .font = font,
        };
        if (f.glyphs.get(key)) |g| return g;
        return f.remember(key, if (isInvisible(codepoint)) null else try f.find(font, codepoint));
    }

    /// One of a piece.
    pub fn pieceBitmap(f: *Fonts, face_number: u16, size: f32, glyph: u16, phase: u2) error{OutOfMemory}!Glyph {
        const key: Key = .{
            .codepoint = glyph,
            .size = @intFromFloat(std.math.clamp(size, 0, 4096) * 64),
            .phase = phase,
            .font = .helvetica,
            .face = face_number,
            .is_glyph = true,
        };
        if (f.glyphs.get(key)) |g| return g;
        return f.remember(key, .{ .face = f.numbered(face_number), .glyph = glyph });
    }

    fn remember(f: *Fonts, key: Key, wanted: ?Found) error{OutOfMemory}!Glyph {
        const glyph = if (wanted) |found| f.render(found, @as(f32, @floatFromInt(key.size)) / 64, key.phase) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidFont => Glyph{},
        } else Glyph{};
        errdefer f.gpa.free(glyph.coverage);
        try f.glyphs.put(f.gpa, key, glyph);
        return glyph;
    }

    fn render(f: *Fonts, found: Found, size: f32, phase: u2) (TrueType.Error || error{OutOfMemory})!Glyph {
        const box = try found.face.bounds(found.glyph) orelse return .{};
        const scale = size / found.face.units_per_em;
        const shift = @as(f32, @floatFromInt(phase)) / 4;
        const left = @floor(box.x0 * scale + shift);
        const right = @ceil(box.x1 * scale + shift);
        const top = @floor(-box.y1 * scale);
        const bottom = @ceil(-box.y0 * scale);
        for ([_]f32{ left, right, top, bottom }) |v| if (!(@abs(v) < 1e6)) return error.InvalidFont;
        if (right <= left or bottom <= top) return .{};
        // The header of a broken font could claim any size.
        if (16384 < right - left or 16384 < bottom - top) return error.InvalidFont;
        const w: u32 = @intFromFloat(right - left);
        const h: u32 = @intFromFloat(bottom - top);
        try f.raster.reset(f.gpa, w, h);
        try found.face.draw(found.glyph, .{ .xx = scale, .yy = -scale, .dx = shift - left, .dy = -top }, &f.raster);
        const coverage = try f.gpa.alloc(u8, @as(usize, w) * h);
        for (0..h) |y| f.raster.coverage(y, coverage[y * w ..][0..w]);
        return .{
            .left = @intFromFloat(left),
            .top = @intFromFloat(top),
            .width = w,
            .height = h,
            .coverage = coverage,
        };
    }
};

/// These only tell how to show the characters next to them. Few fonts have them, and a box for
/// something missing would be wrong.
fn isInvisible(c: u21) bool {
    return switch (c) {
        0x200b...0x200f, 0x2028...0x202e, 0x2060...0x206f, 0xfe00...0xfe0f, 0xfeff, 0xe0000...0xe01ef => true,
        else => false,
    };
}

/// Bytes that are not UTF-8 are taken to be Latin-1.
pub const Codepoints = struct {
    bytes: []const u8,
    pos: usize = 0,

    pub fn next(it: *Codepoints) ?u21 {
        if (it.bytes.len <= it.pos) return null;
        const first = it.bytes[it.pos];
        const len = std.unicode.utf8ByteSequenceLength(first) catch 1;
        if (1 < len and it.pos + len <= it.bytes.len) {
            if (std.unicode.utf8Decode(it.bytes[it.pos..][0..len])) |c| {
                it.pos += len;
                return c;
            } else |_| {}
        }
        it.pos += 1;
        return first;
    }
};

test "glyphs that are too large or too far away" {
    const gpa = std.testing.allocator;
    var f: Fonts = .{ .gpa = gpa, .io = std.testing.io, .fallback = .{ .gpa = gpa, .io = std.testing.io } };
    defer f.deinit();
    const face: TrueType = try .init(@embedFile("testdata/outline.otf"), 0);
    const found: Fonts.Found = .{ .face = &face, .glyph = face.glyphIndex('A') };
    const good = try f.render(found, 10, 0);
    defer gpa.free(good.coverage);
    try std.testing.expectEqual(5, good.width);
    for ([_]f32{ 1e5, 1e12, 1e30, std.math.inf(f32), std.math.nan(f32) }) |size|
        try std.testing.expectError(error.InvalidFont, f.render(found, size, 0));
}

test "codepoints of good and bad UTF-8" {
    var it: Codepoints = .{ .bytes = "a\u{e9}\xe9b\xe2\x82" };
    for ([_]u21{ 'a', 0xe9, 0xe9, 'b', 0xe2, 0x82 }) |c| try std.testing.expectEqual(c, it.next().?);
    try std.testing.expectEqual(null, it.next());
}
