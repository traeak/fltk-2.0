// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Turns text of scripts whose letters change with their neighbors into glyphs, with the tables of
//! the font: Arabic and its relatives, Hebrew, Thai, Lao and nine scripts of India. This goes by
//! pieces that have no influence on each other: a syllable, a letter with its marks, or Arabic
//! letters that join. They are short, so what they look like can be remembered.

const std = @import("std");
const bidi = @import("bidi.zig");
const OpenType = @import("OpenType.zig");
pub const TrueType = @import("TrueType.zig");
const tables = @import("unicode_tables.zig");
const Codepoints = @import("fonts.zig").Codepoints;
const Allocator = std.mem.Allocator;
const Glyph = OpenType.Glyph;
const Lookup = OpenType.Lookup;
const Category = tables.Category;
const Position = tables.Position;

pub const Script = enum(u8) {
    latin,
    greek,
    cyrillic,
    hebrew,
    arabic,
    syriac,
    nko,
    thai,
    lao,
    devanagari,
    bengali,
    gurmukhi,
    gujarati,
    oriya,
    tamil,
    telugu,
    kannada,
    malayalam,

    pub fn isRtl(s: Script) bool {
        return switch (s) {
            .hebrew, .arabic, .syriac, .nko => true,
            else => false,
        };
    }
    /// Letters that stay what they are, except for ligatures and the distance between them.
    pub fn isPlain(s: Script) bool {
        return @backingInt(s) <= @backingInt(Script.cyrillic);
    }
    fn joins(s: Script) bool {
        return s == .arabic or s == .syriac or s == .nko;
    }
    fn isIndic(s: Script) bool {
        return @backingInt(Script.devanagari) <= @backingInt(s);
    }
    /// The newer way to write a font for it comes first.
    fn tags(s: Script) []const [4]u8 {
        return switch (s) {
            .latin => &.{"latn".*},
            .greek => &.{"grek".*},
            .cyrillic => &.{"cyrl".*},
            .hebrew => &.{"hebr".*},
            .arabic => &.{"arab".*},
            .syriac => &.{"syrc".*},
            .nko => &.{"nko ".*},
            .thai => &.{"thai".*},
            .lao => &.{"lao ".*},
            .devanagari => &.{ "dev2".*, "deva".* },
            .bengali => &.{ "bng2".*, "beng".* },
            .gurmukhi => &.{ "gur2".*, "guru".* },
            .gujarati => &.{ "gjr2".*, "gujr".* },
            .oriya => &.{ "ory2".*, "orya".* },
            .tamil => &.{ "tml2".*, "taml".* },
            .telugu => &.{ "tel2".*, "telu".* },
            .kannada => &.{ "knd2".*, "knda".* },
            .malayalam => &.{ "mlm2".*, "mlym".* },
        };
    }
};

const zwnj = 0x200c;
const zwj = 0x200d;

/// Null for all that is shown as it is, such as digits and most punctuation.
pub fn scriptOf(c: u21) ?Script {
    switch (c) {
        0...0x590 => return null,
        0x591...0x5ff, 0xfb1d...0xfb4f => return if (isIn(c, &.{ .R, .NSM })) .hebrew else null,
        0x600...0x6ff, 0x750...0x77f, 0x870...0x8ff => return if (c != 0x61c and isIn(c, &.{ .AL, .NSM })) .arabic else null,
        0x700...0x74f, 0x860...0x86f => return if (isIn(c, &.{ .AL, .NSM })) .syriac else null,
        0x7ca...0x7f5, 0x7fa, 0x7fd => return .nko,
        0xe01...0xe3a, 0xe40...0xe4e => return .thai,
        0xe81...0xece, 0xedc...0xedf => return .lao,
        0x900...0xd7f => {
            // Dandas and digits.
            if (0x64 <= c & 0x7f and c & 0x7f <= 0x6f) return null;
            if (indicOf(c)[1] == .X) return null;
            return @fromBackingInt(@intCast(@backingInt(Script.devanagari) + ((c - 0x900) >> 7)));
        },
        else => return null,
    }
}

fn isIn(c: u21, classes: []const bidi.Class) bool {
    return std.mem.indexOfScalar(bidi.Class, classes, bidi.classOf(c)) != null;
}

/// If some of the text needs all this. Most text does not, and is not looked at any further.
pub fn isNeeded(text: []const u8) bool {
    for (text, 0..) |b, i| {
        // U+0580 to U+0FFF, and Hebrew letters with marks.
        if (b < 0xd6 or (0xe0 < b and b != 0xef)) continue;
        var it: Codepoints = .{ .bytes = text, .pos = i };
        if (scriptOf(it.next().?) != null) return true;
    }
    return false;
}

pub fn joiningOf(c: u21) tables.Joining {
    return bidi.rangeOf(tables.JoiningRange, &tables.joining, c)[1];
}

pub fn joinsNext(j: tables.Joining) bool {
    return j == .D or j == .L or j == .C;
}

pub fn joinsLast(j: tables.Joining) bool {
    return j == .D or j == .R or j == .C;
}

fn indicOf(c: u21) tables.IndicRange {
    if (c == zwnj) return .{ c, .ZWNJ, .END };
    if (c == zwj) return .{ c, .ZWJ, .END };
    if (c < 0x900 or 0xd7f < c) return .{ c, .X, .END };
    return bidi.rangeOf(tables.IndicRange, &tables.indic, c);
}

// Pieces

pub const Piece = struct { start: usize, end: usize, script: Script };

pub const longest = 48;

/// The piece that the character at this byte belongs to. Null if it does not need one, or if there
/// is no end to it.
pub fn pieceAt(text: []const u8, at: usize) ?Piece {
    var script: ?Script = null;
    var start = at;
    var it: Codepoints = .{ .bytes = text, .pos = at };
    const c = it.next().?;
    script = scriptOf(c);
    if (script == null and c != zwj and c != zwnj) return null;
    var next = c;
    for (0..longest) |_| {
        if (start == 0) break;
        const p = previous(text, start);
        const before = codeAt(text, p);
        if (before != zwj and before != zwnj) {
            const s = scriptOf(before) orelse break;
            if (script) |known| if (s != known) break;
            // A joiner belongs to what is before it.
            if (script == null) script = s;
        }
        if (script) |s| if (isBoundary(s, text, start, next)) break;
        start = p;
        next = before;
    } else return null;
    const s = script orelse return null;
    var end = it.pos;
    for (0..longest) |_| {
        if (text.len <= end) break;
        const after = codeAt(text, end);
        if (after != zwj and after != zwnj and scriptOf(after) != s) break;
        if (isBoundary(s, text, end, after)) break;
        it = .{ .bytes = text, .pos = end };
        _ = it.next();
        end = it.pos;
    } else return null;
    return .{ .start = start, .end = end, .script = s };
}

/// If what is before this byte is not part of a word.
pub fn endsWord(text: []const u8, at: usize) bool {
    const c = codeAt(text, previous(text, at));
    return scriptOf(c) == null and c != zwj and c != zwnj and !(c < 128 and std.ascii.isAlphabetic(@intCast(c)));
}

pub fn codeAt(text: []const u8, at: usize) u21 {
    var it: Codepoints = .{ .bytes = text, .pos = at };
    return it.next().?;
}

pub fn previous(text: []const u8, end: usize) usize {
    var p = end - 1;
    while (0 < p and end - p < 4 and text[p] & 0xc0 == 0x80) p -= 1;
    var it: Codepoints = .{ .bytes = text, .pos = p };
    _ = it.next();
    return if (it.pos == end) p else end - 1;
}

/// If the character `next` at this byte has nothing to do with what is before it.
fn isBoundary(script: Script, text: []const u8, at: usize, next: u21) bool {
    if (script.joins()) {
        const j = joiningOf(next);
        if (j == .T) return false;
        var end = at;
        for (0..longest) |_| {
            if (end == 0) return true;
            end = previous(text, end);
            const last = joiningOf(codeAt(text, end));
            if (last != .T) return !(joinsNext(last) and joinsLast(j));
        }
        return true;
    }
    if (next == zwj or next == zwnj) return false;
    if (!script.isIndic()) return switch (next) {
        // These have a part that goes on the letter before them.
        0xe33, 0xeb3 => false,
        else => bidi.classOf(next) != .NSM,
    };
    switch (indicOf(next)[1]) {
        .C, .Ra, .CS, .PLACEHOLDER, .Repha, .V, .Symbol => |kind| {
            var p = previous(text, at);
            var last = indicOf(codeAt(text, p))[1];
            if ((last == .Repha or last == .CS) and kind != .V) return false;
            if (last == .ZWJ and 0 < p) {
                p = previous(text, p);
                last = indicOf(codeAt(text, p))[1];
            }
            if (last != .H or p == 0) return true;
            // A virama after a vowel sign ends the syllable.
            p = previous(text, p);
            last = indicOf(codeAt(text, p))[1];
            if (kind == .V) return last != .Ra or (0 < p and !isBoundary(script, text, p, codeAt(text, p)));
            while ((last == .N or last == .ZWJ or last == .ZWNJ) and 0 < p) {
                p = previous(text, p);
                last = indicOf(codeAt(text, p))[1];
            }
            return switch (last) {
                .C, .Ra, .CS, .PLACEHOLDER, .V => kind == .Symbol,
                else => true,
            };
        },
        // After the virama of a consonant.
        .M, .MPst => |next_kind| {
            var p = previous(text, at);
            var last = indicOf(codeAt(text, p))[1];
            while ((last == .ZWJ or last == .ZWNJ) and 0 < p) {
                p = previous(text, p);
                last = indicOf(codeAt(text, p))[1];
            }
            if (last == .SM and next_kind == .M) return true;
            if (last != .H or p == 0) return false;
            last = indicOf(codeAt(text, previous(text, p)))[1];
            return last != .M and last != .MPst;
        },
        // Signs come last.
        .N => {
            const last = indicOf(codeAt(text, previous(text, at)))[1];
            return last == .SM or last == .A;
        },
        else => return false,
    }
}

// Shaping

/// A glyph of a piece, in units of the font.
pub const Placed = struct {
    glyph: u16,
    /// The byte of the character that it stands for, from the start of the piece.
    cluster: u32,
    advance: f32,
    /// From the left end of the piece, and up from the line.
    x: f32,
    y: f32,
};

const Char = struct { code: u21, cluster: u32 };

/// Null if the font cannot do this script. `starts_word` matters for some vowel signs.
pub fn shape(gpa: Allocator, font: *const TrueType, text: []const u8, script: Script, starts_word: bool) Allocator.Error!?[]Placed {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const list = run(arena.allocator(), font, text, script, starts_word) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidFont => return null,
    } orelse return null;
    return try gpa.dupe(Placed, list);
}

// Latin, Greek and Cyrillic

const common_features = [_]Shaper.Asked{ .{ .tag = "ccmp" }, .{ .tag = "locl" }, .{ .tag = "rlig" }, .{ .tag = "calt" }, .{ .tag = "clig" }, .{ .tag = "liga" }, .{ .tag = "rclt" } };

/// If the character can be part of a ligature, or be closer to its neighbors than others.
pub fn isSpaced(c: u21) bool {
    return switch (c) {
        0x21...0x7e, 0xa1...0xac, 0xae...0x2ff, 0x370...0x482, 0x48a...0x58f, 0x1e00...0x1fff, 0x2010...0x2027, 0x2030...0x205e, 0x20a0...0x20bf => true,
        else => false,
    };
}

/// What a letter belongs to. Null for digits, punctuation and the like.
fn alphabetOf(c: u21) ?Script {
    return switch (c) {
        'A'...'Z', 'a'...'z', 0xaa, 0xba, 0xc0...0xd6, 0xd8...0xf6, 0xf8...0x2ff, 0x1e00...0x1eff => .latin,
        0x370...0x37d, 0x37f...0x386, 0x388...0x3ff, 0x1f00...0x1fff => .greek,
        0x400...0x58f => .cyrillic,
        else => null,
    };
}

/// Null if they have nothing to do with each other.
pub fn scriptOfPair(a: u21, b: u21) ?Script {
    // Numbers keep their width when they change, and are below each other in tables.
    const digits = .{ isNumeric(a), isNumeric(b) };
    if (digits[0] and digits[1]) return null;
    const first = alphabetOf(a) orelse return alphabetOf(b) orelse .latin;
    const second = alphabetOf(b) orelse return first;
    return if (first == second) first else null;
}

fn isNumeric(c: u21) bool {
    return switch (c) {
        '0'...'9', '.', ',', ':', '+', '-', '%', 0x2212 => true,
        else => false,
    };
}

/// If the font has something else for two characters than their two glyphs, or may have it when there
/// are more of them, such as a ligature of three.
pub fn isExchanged(gpa: Allocator, font: *const TrueType, a: u21, b: u21, script: Script) Allocator.Error!bool {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const ids = [2]u32{ font.glyphIndex(a), font.glyphIndex(b) };
    return exchanges(arena.allocator(), font, ids, script) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.InvalidFont => false,
    };
}

fn exchanges(arena: Allocator, font: *const TrueType, ids: [2]u32, script: Script) OpenType.Error!bool {
    var s: Shaper = .init(arena, font, script, false);
    try s.takeGlyphs(ids);
    try s.exchangeAll();
    const list = s.glyphs.items;
    var lookups: std.ArrayList(Lookup) = .empty;
    if (s.gsub) |g| for (common_features) |t| {
        _ = try g.find(t.tag, &lookups, arena, t.mask);
    };
    if (try OpenType.isInLigature(&font.layout, lookups.items, @intCast(ids[0]), @intCast(ids[1]))) return true;
    return list.len != 2 or list[0].id != ids[0] or list[1].id != ids[1];
}

/// How much farther apart two glyphs are than their widths say, in units of the font.
pub fn kerning(gpa: Allocator, font: *const TrueType, a: u32, b: u32, script: Script) Allocator.Error!i32 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    return findKerning(arena.allocator(), font, .{ a, b }, script) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.InvalidFont => 0,
    };
}

fn findKerning(arena: Allocator, font: *const TrueType, ids: [2]u32, script: Script) OpenType.Error!i32 {
    var s: Shaper = .init(arena, font, script, false);
    try s.takeGlyphs(ids);
    try s.placeAll();
    var total: i64 = 0;
    for (s.glyphs.items, ids) |g, id| total += @as(i64, g.advance) - @as(i64, @intFromFloat(font.advance(id)));
    return std.math.cast(i32, total) orelse error.InvalidFont;
}

/// The width of a ligature belongs to all of its letters, so that the cursor can go between them.
fn share(arena: Allocator, text: []const u8, list: []const Placed) Allocator.Error![]Placed {
    var out: std.ArrayList(Placed) = .empty;
    var i: usize = 0;
    while (i < list.len) {
        const cluster = list[i].cluster;
        var width: f32 = 0;
        const start = i;
        while (i < list.len and list[i].cluster == cluster) : (i += 1) width += list[i].advance;
        const end = if (i < list.len) list[i].cluster else text.len;
        var letters: usize = 0;
        var it: Codepoints = .{ .bytes = text, .pos = cluster };
        while (it.pos < end) : (letters += 1) _ = it.next();
        if (letters < 2) {
            try out.appendSlice(arena, list[start..i]);
            continue;
        }
        const part = width / @as(f32, @floatFromInt(letters));
        for (list[start..i], 0..) |g, k| {
            var first = g;
            first.advance = if (k == 0) part else 0;
            try out.append(arena, first);
        }
        it.pos = cluster;
        _ = it.next();
        while (it.pos < end) {
            try out.append(arena, .{ .glyph = 0xffff, .cluster = @intCast(it.pos), .advance = part, .x = 0, .y = 0 });
            _ = it.next();
        }
    }
    return out.items;
}

fn run(arena: Allocator, font: *const TrueType, text: []const u8, script: Script, starts_word: bool) OpenType.Error!?[]Placed {
    var s: Shaper = .init(arena, font, script, starts_word);
    s.machine.glyphs = &s.glyphs;
    if (script.isPlain()) {
        // Without tables there is nothing to do.
    } else if (script.joins()) {
        const g = s.gsub orelse return null;
        if (!try s.hasFeature(g, "fina") or !try s.hasFeature(g, "init")) return null;
    } else if (script.isIndic()) {
        const g = s.gsub orelse return null;
        for (script.tags()) |tag| {
            if (std.mem.eql(u8, &g.tag, &tag)) break;
        } else return null;
    } else {
        const g = s.gpos orelse return null;
        if (!try s.hasFeature(g, "mark")) return null;
    }
    try s.readText(text);
    if (script.joins()) try s.joinLetters() else if (script.isIndic()) try s.shapeSyllable() else try s.exchangeAll();
    try s.placeAll();
    const placed = try s.finish();
    return if (script.isPlain()) try share(arena, text, placed) else placed;
}

/// The bits of features that only apply to some glyphs.
const Bit = struct {
    const isol = 1 << 1;
    const fina = 1 << 2;
    const medi = 1 << 3;
    const init = 1 << 4;
    const fin2 = 1 << 5;
    const fin3 = 1 << 6;
    const med2 = 1 << 7;
    const rphf = 1 << 8;
    const pref = 1 << 9;
    const blwf = 1 << 10;
    const abvf = 1 << 11;
    const half = 1 << 12;
    const pstf = 1 << 13;
};

const Shaper = struct {
    arena: Allocator,
    font: *const TrueType,
    script: Script,
    starts_word: bool,
    glyphs: std.ArrayList(Glyph) = .empty,
    machine: OpenType.Machine,
    gsub: ?OpenType.Script,
    gpos: ?OpenType.Script,

    /// The list of glyphs has to be set after that, as this moves.
    fn init(arena: Allocator, font: *const TrueType, wanted: Script, starts_word: bool) Shaper {
        return .{
            .arena = arena,
            .font = font,
            .script = wanted,
            .starts_word = starts_word,
            .machine = .{ .font = &font.layout, .gpa = arena, .glyphs = undefined, .rtl = wanted.isRtl(), .table = font.layout.gsub },
            .gsub = OpenType.script(font.layout.gsub, wanted.tags()),
            .gpos = OpenType.script(font.layout.gpos, wanted.tags()),
        };
    }

    fn takeGlyphs(s: *Shaper, ids: [2]u32) OpenType.Error!void {
        s.machine.glyphs = &s.glyphs;
        for (ids, 0..) |wide, i| {
            const id = std.math.cast(u16, wide) orelse return error.InvalidFont;
            try s.glyphs.append(s.arena, .{ .id = id, .cluster = @intCast(i), .code = 'a', .kind = if (s.font.layout.hasKinds()) s.font.layout.kindOf(id) else .base });
        }
    }

    fn hasFeature(s: *Shaper, from: OpenType.Script, tag: *const [4]u8) OpenType.Error!bool {
        var list: std.ArrayList(Lookup) = .empty;
        return from.find(tag, &list, s.arena, OpenType.everywhere);
    }

    fn isSpacedByGpos(s: *Shaper) OpenType.Error!bool {
        return if (s.gpos) |g| try s.hasFeature(g, "kern") else false;
    }

    // The characters

    fn has(s: *Shaper, c: u21) bool {
        return s.font.glyphIndex(c) != 0;
    }

    fn readText(s: *Shaper, text: []const u8) OpenType.Error!void {
        var chars: std.ArrayList(Char) = .empty;
        var it: Codepoints = .{ .bytes = text };
        while (true) {
            // All of a syllable is one, as its parts change places.
            const cluster: u32 = if (s.script.joins() or s.script.isPlain()) @intCast(it.pos) else 0;
            const c = it.next() orelse break;
            try s.addParts(&chars, c, cluster);
        }
        var i: usize = 0;
        while (i < chars.items.len) {
            if (combiningOf(chars.items[i].code, s.script) == 0) {
                i += 1;
                continue;
            }
            const start = i;
            while (i < chars.items.len and combiningOf(chars.items[i].code, s.script) != 0) i += 1;
            s.sortMarks(chars.items[start..i]);
        }
        // Letters and marks that the font has as one.
        var k: usize = 1;
        var letter: usize = 0;
        while (k < chars.items.len) {
            const c = chars.items[k];
            const class = combiningOf(c.code, s.script);
            const free = letter + 1 == k or combiningOf(chars.items[k - 1].code, s.script) < class;
            if (class != 0 and free) if (compose(chars.items[letter].code, c.code)) |both| if (s.has(both)) {
                chars.items[letter].code = both;
                _ = chars.orderedRemove(k);
                continue;
            };
            if (class == 0) letter = k;
            k += 1;
        }
        const has_kinds = s.font.layout.hasKinds();
        for (chars.items) |c| {
            const id = std.math.cast(u16, s.font.glyphIndex(c.code)) orelse return error.InvalidFont;
            const joiner = c.code == zwj or c.code == zwnj;
            try s.glyphs.append(s.arena, .{
                .id = id,
                .cluster = c.cluster,
                .code = c.code,
                .kind = if (has_kinds) s.font.layout.kindOf(id) else if (!joiner and bidi.classOf(c.code) == .NSM) .mark else .base,
                .is_joiner = c.code == zwj,
                .is_non_joiner = c.code == zwnj,
            });
        }
    }

    fn addParts(s: *Shaper, chars: *std.ArrayList(Char), c: u21, cluster: u32) OpenType.Error!void {
        const more: Char = .{ .code = c, .cluster = cluster };
        switch (c) {
            // A vowel sign that has a ring, which goes on the letter, below the marks for tones.
            0xe33, 0xeb3 => if (s.has(c - 0xe33 + 0xe4d) and s.has(c - 1)) {
                var at = chars.items.len;
                while (0 < at and isAbove(chars.items[at - 1].code)) at -= 1;
                try chars.insert(s.arena, at, .{ .code = c - 0xe33 + 0xe4d, .cluster = cluster });
                return chars.append(s.arena, .{ .code = c - 1, .cluster = cluster });
            },
            // Taken apart so that the marks can be sorted. They are put together again after that.
            0x622...0x626 => for (tables.compositions) |p| if (p[2] == c and s.has(p[0]) and s.has(p[1])) {
                try chars.append(s.arena, .{ .code = p[0], .cluster = cluster });
                return chars.append(s.arena, .{ .code = p[1], .cluster = cluster });
            },
            0x900...0xd7f => if (bidi.entryOf(tables.Parts, &tables.indic_parts, c)) |p| {
                const all = for (p[1]) |part| {
                    if (part != 0 and !s.has(part)) break false;
                } else true;
                if (all) {
                    for (p[1]) |part| if (part != 0) try chars.append(s.arena, .{ .code = part, .cluster = cluster });
                    return;
                }
            },
            else => {},
        }
        try chars.append(s.arena, more);
    }

    fn isAbove(c: u21) bool {
        return switch (c & ~@as(u21, 0x80)) {
            0xe31, 0xe34...0xe37, 0xe3b, 0xe47...0xe4e => true,
            else => false,
        };
    }

    fn compose(a: u21, b: u21) ?u21 {
        for (tables.compositions) |c| if (c[0] == a and c[1] == b) return c[2];
        return null;
    }

    /// Those that are closer to the letter first, as far as it matters.
    fn sortMarks(s: *Shaper, marks: []Char) void {
        std.mem.sort(Char, marks, s.script, struct {
            fn less(script: Script, a: Char, b: Char) bool {
                return combiningOf(a.code, script) < combiningOf(b.code, script);
            }
        }.less);
        if (s.script != .arabic) return;
        // Hamza and the like are part of the letter.
        var done: usize = 0;
        for ([_]u8{ 220, 230 }) |class| {
            var i = done;
            while (i < marks.len and combiningOf(marks[i].code, s.script) < class) i += 1;
            const start = i;
            while (i < marks.len and combiningOf(marks[i].code, s.script) == class and isPartOfLetter(marks[i].code)) i += 1;
            std.mem.rotate(Char, marks[done..i], start - done);
            done += i - start;
        }
    }

    fn isPartOfLetter(c: u21) bool {
        return switch (c) {
            0x654, 0x655, 0x658, 0x6dc, 0x6e3, 0x6e7, 0x6e8, 0x8ca, 0x8cb, 0x8cd...0x8cf, 0x8d3, 0x8f3 => true,
            else => false,
        };
    }

    // Exchanging glyphs

    const Asked = struct { tag: *const [4]u8, mask: u32 = OpenType.everywhere };

    /// These features, all at once.
    fn stage(s: *Shaper, from: ?OpenType.Script, tags: []const Asked, sees_joiners: bool) OpenType.Error!void {
        const g = from orelse return;
        var list: std.ArrayList(Lookup) = .empty;
        for (tags) |t| _ = try g.find(t.tag, &list, s.arena, t.mask);
        for (list.items) |*l| l.sees_joiners = sees_joiners;
        try s.machine.applyAll(list.items);
    }

    fn exchangeAll(s: *Shaper) OpenType.Error!void {
        try s.stage(s.gsub, &common_features, false);
    }

    fn joinLetters(s: *Shaper) OpenType.Error!void {
        var last: ?usize = null;
        const list = s.glyphs.items;
        const forms = struct {
            /// Joined to the last one, to the next one.
            fn bit(before: bool, after: bool) u32 {
                return if (before) (if (after) Bit.medi else Bit.fina) else if (after) Bit.init else Bit.isol;
            }
        };
        var joined = false;
        for (list, 0..) |*g, i| {
            const j = joiningOf(g.code);
            if (j == .T) continue;
            const joins = if (last) |l| joinsNext(joiningOf(list[l].code)) and joinsLast(j) else false;
            if (last) |l| if (joiningOf(list[l].code) != .U) {
                list[l].mask |= forms.bit(joined, joins);
            };
            joined = joins;
            last = i;
        }
        if (last) |l| if (joiningOf(list[l].code) != .U) {
            list[l].mask |= forms.bit(joined, false);
        };
        if (s.script == .syriac) for (list, 0..) |*g, i| {
            // The alaph at the end of a word looks different after some letters.
            if (g.code != 0x710 or g.mask & (Bit.isol | Bit.fina) == 0) continue;
            const before: ?u21 = for (0..i) |k| {
                if (joiningOf(list[i - 1 - k].code) != .T) break list[i - 1 - k].code;
            } else null;
            const b = before orelse continue;
            if (g.mask & Bit.fina != 0) continue;
            g.mask = OpenType.everywhere | @as(u32, if (b == 0x715 or b == 0x716 or b == 0x72a or b == 0x72f) Bit.fin3 else Bit.fin2);
        };
        try s.stage(s.gsub, &.{ .{ .tag = "ccmp" }, .{ .tag = "locl" } }, false);
        for ([_]Asked{
            .{ .tag = "isol", .mask = Bit.isol },
            .{ .tag = "fina", .mask = Bit.fina },
            .{ .tag = "fin2", .mask = Bit.fin2 },
            .{ .tag = "fin3", .mask = Bit.fin3 },
            .{ .tag = "medi", .mask = Bit.medi },
            .{ .tag = "med2", .mask = Bit.med2 },
            .{ .tag = "init", .mask = Bit.init },
        }) |t| try s.stage(s.gsub, &.{t}, false);
        try s.stage(s.gsub, &.{.{ .tag = "rlig" }}, true);
        try s.stage(s.gsub, &.{.{ .tag = "calt" }}, true);
        try s.stage(s.gsub, &.{ .{ .tag = "liga" }, .{ .tag = "clig" }, .{ .tag = "rclt" }, .{ .tag = "mset" } }, true);
    }

    // Syllables of India

    const Rules = struct {
        virama: u21,
        /// Where the hook goes that stands for a ra at the start.
        reph: Position,
        reph_by: enum { implicit, explicit, repha } = .implicit,
        /// If consonants before the main one can take their form below it.
        below_before: bool = true,
    };

    fn rules(s: *Shaper) Rules {
        return switch (s.script) {
            .devanagari => .{ .virama = 0x94d, .reph = .BEFORE_POST },
            .bengali => .{ .virama = 0x9cd, .reph = .AFTER_SUB },
            .gurmukhi => .{ .virama = 0xa4d, .reph = .BEFORE_SUB },
            .gujarati => .{ .virama = 0xacd, .reph = .BEFORE_POST },
            .oriya => .{ .virama = 0xb4d, .reph = .AFTER_MAIN },
            .tamil => .{ .virama = 0xbcd, .reph = .AFTER_POST },
            .telugu => .{ .virama = 0xc4d, .reph = .AFTER_POST, .reph_by = .explicit, .below_before = false },
            .kannada => .{ .virama = 0xccd, .reph = .AFTER_POST, .below_before = false },
            else => .{ .virama = 0xd4d, .reph = .AFTER_MAIN, .reph_by = .repha },
        };
    }

    fn would(s: *Shaper, tag: *const [4]u8, glyphs: []const u16) OpenType.Error!bool {
        var list: std.ArrayList(Lookup) = .empty;
        _ = try s.gsub.?.find(tag, &list, s.arena, OpenType.everywhere);
        return s.machine.wouldChange(list.items, glyphs);
    }

    fn category(g: Glyph) Category {
        return @fromBackingInt(@intCast(g.category));
    }
    fn position(g: Glyph) Position {
        return @fromBackingInt(@intCast(g.position));
    }
    fn setPosition(g: *Glyph, p: Position) void {
        g.position = @backingInt(p);
    }

    /// Once letters are part of a ligature they are not what they were.
    fn is(g: Glyph, wanted: []const Category) bool {
        return !g.is_ligated and std.mem.indexOfScalar(Category, wanted, category(g)) != null;
    }
    fn isJoiner(g: Glyph) bool {
        return is(g, &.{ .ZWJ, .ZWNJ });
    }
    fn isHalant(g: Glyph) bool {
        return is(g, &.{.H});
    }
    fn isConsonant(g: Glyph) bool {
        return is(g, &.{ .C, .CS, .Ra, .CM, .V, .PLACEHOLDER });
    }
    fn isLigature(g: Glyph) bool {
        return g.is_ligated and !g.is_multiplied;
    }

    fn shapeSyllable(s: *Shaper) OpenType.Error!void {
        const r = s.rules();
        const old = s.gsub.?.tag[3] != '2';
        for (s.glyphs.items) |*g| {
            const known = indicOf(g.code);
            g.category = @backingInt(known[1]);
            g.position = @backingInt(known[2]);
        }
        try s.stage(s.gsub, &.{ .{ .tag = "locl" }, .{ .tag = "ccmp" } }, false);
        const is_syllable = 0 < s.glyphs.items.len and !is(s.glyphs.items[0], &.{ .X, .Symbol });
        if (is_syllable) try s.orderBefore(r, old);
        for ([_]Asked{
            .{ .tag = "nukt" },
            .{ .tag = "akhn" },
            .{ .tag = "rphf", .mask = Bit.rphf },
            .{ .tag = "rkrf" },
            .{ .tag = "pref", .mask = Bit.pref },
            .{ .tag = "blwf", .mask = Bit.blwf },
            .{ .tag = "abvf", .mask = Bit.abvf },
            .{ .tag = "half", .mask = Bit.half },
            .{ .tag = "pstf", .mask = Bit.pstf },
            .{ .tag = "vatu" },
            .{ .tag = "cjct" },
        }) |t| try s.stage(s.gsub, &.{t}, true);
        if (is_syllable) try s.orderAfter(r);
        try s.stage(s.gsub, &.{
            .{ .tag = "init", .mask = Bit.init },
            .{ .tag = "pres" },
            .{ .tag = "abvs" },
            .{ .tag = "blws" },
            .{ .tag = "psts" },
            .{ .tag = "haln" },
            .{ .tag = "calt" },
            .{ .tag = "clig" },
            .{ .tag = "rlig" },
            .{ .tag = "rclt" },
        }, true);
    }

    /// Puts the glyphs in the order that fonts expect, and tells which features they can have.
    fn orderBefore(s: *Shaper, r: Rules, old: bool) OpenType.Error!void {
        const list = s.glyphs.items;
        const end = list.len;
        const virama = std.math.cast(u16, s.font.glyphIndex(r.virama)) orelse 0;
        if (virama != 0) for (list) |*g| if (position(g.*) == .BASE_C) {
            const both = [3]u16{ virama, g.id, virama };
            if (try s.would("blwf", both[0..2]) or try s.would("blwf", both[1..3]) or
                try s.would("vatu", both[0..2]) or try s.would("vatu", both[1..3]))
            {
                setPosition(g, .BELOW_C);
            } else if (try s.would("pstf", both[0..2]) or try s.would("pstf", both[1..3]) or
                try s.would("pref", both[0..2]) or try s.would("pref", both[1..3])) setPosition(g, .POST_C);
        };
        if (s.script == .kannada and 3 <= end and is(list[0], &.{.Ra}) and is(list[1], &.{.H}) and is(list[2], &.{.ZWJ}))
            std.mem.swap(Glyph, &list[1], &list[2]);

        // The main consonant is the last one that is not written below or after another.
        var base = end;
        var has_reph = false;
        var limit: usize = 0;
        if (r.reph_by == .repha) {
            if (category(list[0]) == .Repha) {
                limit = 1;
                has_reph = true;
            }
        } else if (3 <= end and try s.hasFeature(s.gsub.?, "rphf") and
            (if (r.reph_by == .implicit) !isJoiner(list[2]) else category(list[2]) == .ZWJ))
        {
            const three = [3]u16{ list[0].id, list[1].id, list[2].id };
            if (try s.would("rphf", three[0..2]) or (r.reph_by == .explicit and try s.would("rphf", &three))) {
                limit = 2;
                has_reph = true;
            }
        }
        if (has_reph) {
            while (limit < end and isJoiner(list[limit])) limit += 1;
            base = 0;
        }
        var i = end;
        var seen_below = false;
        while (limit < i) {
            i -= 1;
            if (isConsonant(list[i])) {
                const p = position(list[i]);
                base = i;
                if (p != .BELOW_C and (p != .POST_C or seen_below)) break;
                if (p == .BELOW_C) seen_below = true;
            } else if (0 < i and category(list[i]) == .ZWJ and category(list[i - 1]) == .H) break;
        }
        if (has_reph and base == 0 and limit <= 2) has_reph = false;

        for (list[0..@min(base, end)]) |*g| g.position = @min(g.position, @backingInt(Position.PRE_C));
        if (base < end) setPosition(&list[base], .BASE_C);
        if (has_reph) setPosition(&list[0], .RA_TO_BECOME_REPH);

        // Older fonts want the virama after the consonants that are below the main one.
        if (old and base < end) for (base + 1..end) |k| if (category(list[k]) == .H) {
            var j = end - 1;
            while (k < j) : (j -= 1) if (isConsonant(list[j]) or (s.script == .kannada and category(list[j]) == .H)) break;
            if (category(list[j]) != .H and k < j) std.mem.rotate(Glyph, list[k .. j + 1], 1);
            break;
        };

        // Signs without a place of their own stay with what is before them.
        var last: Position = .START;
        for (list, 0..) |*g, k| {
            if (is(g.*, &.{ .ZWJ, .ZWNJ, .N, .RS, .CM, .H })) {
                setPosition(g, last);
                if (category(g.*) == .H and last == .PRE_M) {
                    var j = k;
                    while (0 < j) : (j -= 1) if (position(list[j - 1]) != .PRE_M) {
                        g.position = list[j - 1].position;
                        break;
                    };
                }
            } else if (position(g.*) != .SMVD) {
                if (category(g.*) == .MPst and 0 < k and category(list[k - 1]) == .SM) list[k - 1].position = g.position;
                last = position(g.*);
            }
        }
        // And consonants after the main one take what is before them along.
        if (base < end) {
            var from = base;
            for (base + 1..end) |k| {
                if (isConsonant(list[k])) {
                    for (list[from + 1 .. k]) |*g| if (g.position < @backingInt(Position.SMVD)) {
                        g.position = list[k].position;
                    };
                    from = k;
                } else if (is(list[k], &.{ .M, .MPst })) from = k;
            }
        }
        std.mem.sort(Glyph, list, {}, struct {
            fn less(_: void, a: Glyph, b: Glyph) bool {
                return a.position < b.position;
            }
        }.less);
        base = end;
        var first_left: ?usize = null;
        var last_left: usize = 0;
        for (list, 0..) |g, k| {
            if (position(g) == .BASE_C) {
                base = k;
                break;
            }
            if (position(g) == .PRE_M) {
                if (first_left == null) first_left = k;
                last_left = k;
            }
        }
        // Several vowel signs at the left are written from the inside out.
        if (first_left) |f| if (f < last_left) {
            std.mem.reverse(Glyph, list[f .. last_left + 1]);
            var from = f;
            for (f..last_left + 1) |j| if (is(list[j], &.{ .M, .MPst })) {
                std.mem.reverse(Glyph, list[from .. j + 1]);
                from = j + 1;
            };
        };

        for (list) |*g| {
            if (position(g.*) != .RA_TO_BECOME_REPH) break;
            g.mask |= Bit.rphf;
        }
        for (list[0..base]) |*g| g.mask |= Bit.half | @as(u32, if (!old and r.below_before) Bit.blwf else 0);
        if (base < end) for (list[base + 1 ..]) |*g| {
            g.mask |= Bit.blwf | Bit.abvf | Bit.pstf;
        };
        if (old and s.script == .devanagari) for (0..base) |k| {
            if (k + 1 < base and category(list[k]) == .Ra and category(list[k + 1]) == .H and (k + 2 == base or category(list[k + 2]) != .ZWJ)) {
                list[k].mask |= Bit.blwf;
                list[k + 1].mask |= Bit.blwf;
            }
        };
        if (base + 2 < end and try s.hasFeature(s.gsub.?, "pref")) for (base + 1..end - 1) |k| {
            if (!try s.would("pref", &.{ list[k].id, list[k + 1].id })) continue;
            list[k].mask |= Bit.pref;
            list[k + 1].mask |= Bit.pref;
            break;
        };
        for (1..end) |k| if (isJoiner(list[k])) {
            const separates = category(list[k]) == .ZWNJ;
            var j = k;
            while (0 < j) {
                j -= 1;
                if (separates) list[j].mask &= ~@as(u32, Bit.half);
                if (isConsonant(list[j])) break;
            }
        };
    }

    /// Now that it is known what became of the consonants.
    fn orderAfter(s: *Shaper, r: Rules) OpenType.Error!void {
        const list = s.glyphs.items;
        const end = list.len;
        if (end == 0) return;
        const virama = std.math.cast(u16, s.font.glyphIndex(r.virama)) orelse 0;
        if (virama != 0) for (list) |*g| if (g.id == virama and g.is_ligated and g.is_multiplied) {
            g.category = @backingInt(Category.H);
            g.is_ligated = false;
            g.is_multiplied = false;
        };
        const slides = s.script == .malayalam or s.script == .tamil;
        var try_pref = try s.hasFeature(s.gsub.?, "pref");
        var base: usize = 0;
        while (base < end) : (base += 1) {
            if (@backingInt(position(list[base])) < @backingInt(Position.BASE_C)) continue;
            if (try_pref and base + 1 < end) for (base + 1..end) |i| if (list[i].mask & Bit.pref != 0) {
                if (!(list[i].is_substituted and isLigature(list[i]))) {
                    // It did not take that form, so it is the main one.
                    base = i;
                    while (base < end and isHalant(list[base])) base += 1;
                    if (base < end) setPosition(&list[base], .BASE_C);
                    try_pref = false;
                }
                break;
            };
            if (base == end) break;
            if (s.script == .malayalam) {
                var i = base + 1;
                while (i < end) : (i += 1) {
                    while (i < end and isJoiner(list[i])) i += 1;
                    if (i == end or !isHalant(list[i])) break;
                    i += 1;
                    while (i < end and isJoiner(list[i])) i += 1;
                    if (i < end and isConsonant(list[i]) and position(list[i]) == .BELOW_C) {
                        base = i;
                        setPosition(&list[base], .BASE_C);
                    }
                }
            }
            if (0 < base and @backingInt(Position.BASE_C) < @backingInt(position(list[base]))) base -= 1;
            break;
        }
        if (base == end and 0 < base and is(list[base - 1], &.{.ZWJ})) base -= 1;
        if (base < end) while (0 < base and is(list[base], &.{ .N, .H })) {
            base -= 1;
        };

        // Vowel signs at the left go before the main consonant, but after a visible virama.
        if (1 < end and 0 < base) {
            var to = if (base == end) base -| 2 else base - 1;
            if (!slides) {
                while (true) {
                    while (0 < to and !is(list[to], &.{ .M, .MPst, .H })) to -= 1;
                    if (isHalant(list[to]) and position(list[to]) != .PRE_M) {
                        if (to + 1 < end and category(list[to + 1]) == .ZWJ and 0 < to) {
                            to -= 1;
                            continue;
                        }
                    } else to = 0;
                    break;
                }
            }
            if (0 < to and position(list[to]) != .PRE_M) {
                var i = to;
                while (0 < i) : (i -= 1) if (position(list[i - 1]) == .PRE_M) {
                    if (i - 1 < base and base <= to) base -= 1;
                    std.mem.rotate(Glyph, list[i - 1 .. to + 1], 1);
                    if (to == 0) break;
                    to -= 1;
                };
            }
        }

        if (1 < end and position(list[0]) == .RA_TO_BECOME_REPH and (category(list[0]) == .Repha) != isLigature(list[0])) {
            const to = placeOfReph(list, base, r.reph);
            std.mem.rotate(Glyph, list[0 .. to + 1], 1);
            if (0 < base and base <= to) base -= 1;
        }

        // A consonant that is written before the main one, but spoken after it.
        if (try_pref and base + 1 < end) for (base + 1..end) |i| if (list[i].mask & Bit.pref != 0) {
            if (isLigature(list[i])) {
                var to = base;
                if (!slides) while (0 < to and !is(list[to - 1], &.{ .M, .MPst, .H })) {
                    to -= 1;
                };
                if (0 < to and isHalant(list[to - 1]) and isJoiner(list[to])) to += 1;
                if (to < i) std.mem.rotate(Glyph, list[to .. i + 1], i - to);
                if (to <= base and base < i) base += 1;
            }
            break;
        };
        if (position(list[0]) == .PRE_M and s.starts_word) list[0].mask |= Bit.init;
    }

    fn placeOfReph(list: []const Glyph, base: usize, wanted: Position) usize {
        const end = list.len;
        const after_halant = for (1..end) |i| {
            if (base <= i) break null;
            if (isHalant(list[i])) break if (i + 1 < base and isJoiner(list[i + 1])) i + 1 else i;
        } else null;
        if (after_halant) |i| return i;
        if (wanted == .AFTER_MAIN or wanted == .AFTER_SUB) {
            var to = base;
            while (to + 1 < end) : (to += 1) {
                const p = position(list[to + 1]);
                if (wanted == .AFTER_MAIN and @backingInt(Position.AFTER_MAIN) < @backingInt(p)) break;
                if (wanted == .AFTER_SUB and (p == .POST_C or p == .AFTER_POST or p == .SMVD)) break;
            }
            if (to < end) return to;
        }
        var to = end - 1;
        while (0 < to and position(list[to]) == .SMVD) to -= 1;
        if (isHalant(list[to])) for (list[@min(base + 1, to)..to]) |g| if (is(g, &.{ .M, .MPst })) {
            to -|= 1;
        };
        return to;
    }

    // Places

    fn placeAll(s: *Shaper) OpenType.Error!void {
        for (s.glyphs.items) |*g| g.advance = @intFromFloat(s.font.advance(g.id));
        s.machine.table = s.font.layout.gpos;
        s.machine.places = true;
        try s.stage(s.gpos, &.{
            .{ .tag = "abvm" }, .{ .tag = "blwm" }, .{ .tag = "curs" }, .{ .tag = "dist" },
            .{ .tag = "kern" }, .{ .tag = "mark" }, .{ .tag = "mkmk" },
        }, false);
        if (s.script.isPlain() and !try s.isSpacedByGpos()) for (s.glyphs.items, 1..) |*g, i| {
            if (i < s.glyphs.items.len) g.advance += s.font.oldKerning(g.id, s.glyphs.items[i].id);
        };
        const has_marks = if (s.gpos) |g| try s.hasFeature(g, "mark") else false;
        if (!s.script.isIndic()) for (s.glyphs.items, 0..) |*g, i| if (g.kind == .mark) {
            // Without a place from the font it goes to the middle of the letter.
            if (g.on == null and !has_marks and s.script.isRtl()) s.center(i);
            g.advance = 0;
        };
        for (s.glyphs.items) |*g| if ((g.is_joiner or g.is_non_joiner) and !g.is_substituted) {
            g.advance = 0;
        };
    }

    fn center(s: *Shaper, i: usize) void {
        const list = s.glyphs.items;
        var k = i;
        while (0 < k) {
            k -= 1;
            if (list[k].kind == .mark) continue;
            const box = (s.font.bounds(list[i].id) catch null) orelse return;
            list[i].on = @intCast(k);
            list[i].dx = @divTrunc(list[k].advance, 2) - @as(i32, @intFromFloat((box.x0 + box.x1) / 2));
            return;
        }
    }

    fn finish(s: *Shaper) OpenType.Error![]Placed {
        const list = s.glyphs.items;
        var out: std.ArrayList(Placed) = .empty;
        const origins = try s.arena.alloc(i64, list.len);
        var total: i64 = 0;
        for (list) |g| total += g.advance;
        var pen: i64 = if (s.script.isRtl()) total else 0;
        for (list, origins) |g, *x| {
            if (s.script.isRtl()) pen -= g.advance;
            x.* = pen;
            if (!s.script.isRtl()) pen += g.advance;
        }
        for (list, 0..) |g, i| {
            const hidden = (g.is_joiner or g.is_non_joiner) and !g.is_substituted;
            var x: i64 = g.dx;
            var y: i64 = 0;
            // Marks on marks, on a letter that is beside another.
            var at = i;
            for (0..list.len) |_| {
                const now = list[at];
                y += now.dy;
                if (now.on) |on| {
                    at = on;
                    x += list[at].dx;
                } else if (now.beside) |next| at = next else break;
            }
            var root = i;
            for (0..list.len) |_| root = list[root].on orelse break;
            try out.append(s.arena, .{
                .glyph = if (hidden) 0xffff else g.id,
                .cluster = g.cluster,
                .advance = @floatFromInt(g.advance),
                .x = @floatFromInt(origins[root] + x),
                .y = @floatFromInt(y),
            });
        }
        // No character may have a negative width.
        if (s.script.joins()) {
            var i: usize = 0;
            while (i < out.items.len) {
                const start = i;
                var sum: f32 = 0;
                while (i < out.items.len and out.items[i].cluster == out.items[start].cluster) : (i += 1) sum += out.items[i].advance;
                if (sum < 0 and 0 < start) {
                    const last = out.items[start - 1].cluster;
                    for (out.items[start..i]) |*g| g.cluster = last;
                }
            }
        }
        return out.items;
    }
};

/// The order of marks, where it differs from Unicode's as in other programs.
fn combiningOf(c: u21, script: Script) u8 {
    const entry = bidi.entryOf(tables.Combining, &tables.combining, c) orelse return 0;
    return switch (entry[1]) {
        10 => 22,
        11 => 15,
        12 => 16,
        13 => 17,
        14 => 23,
        15 => 18,
        16 => 19,
        17 => 20,
        18 => 21,
        19 => 14,
        20 => 24,
        21 => 12,
        22 => 25,
        23 => 13,
        24 => 10,
        25 => 11,
        27 => 28,
        28 => 29,
        29 => 30,
        30 => 31,
        31 => 32,
        32 => 33,
        33 => 27,
        84, 91 => 0,
        103 => if (script == .thai) 3 else 103,
        else => |v| v,
    };
}

test "pieces of text" {
    const Case = struct { Script, []const u8 };
    for ([_]Case{
        // Arabic letters that join, with marks.
        .{ .arabic, "\u{628}\u{64e}\u{627}|\u{628}\u{62a}" },
        .{ .arabic, "\u{62f}|\u{628}\u{640}\u{200d}" },
        .{ .hebrew, "\u{5e9}\u{5c1}\u{5b8}|\u{5dc}" },
        .{ .thai, "\u{e01}\u{e49}\u{e33}|\u{e40}|\u{e01}\u{e34}" },
        // Syllables: kshi, rka; a virama that is shown; two vowels.
        .{ .devanagari, "\u{915}\u{94d}\u{937}\u{93f}|\u{930}\u{94d}\u{915}" },
        .{ .devanagari, "\u{915}\u{94d}\u{200c}|\u{937}\u{902}|\u{905}|\u{906}" },
        .{ .devanagari, "\u{915}\u{94d}\u{200d}\u{937}|\u{915}\u{93e}\u{94d}|\u{915}" },
        .{ .bengali, "\u{995}\u{9cb}|\u{9b0}\u{9cd}\u{9af}" },
    }) |case| {
        var text: [100]u8 = undefined;
        var starts: [20]usize = undefined;
        var n: usize = 0;
        var len: usize = 0;
        var it = std.mem.splitScalar(u8, case[1], '|');
        while (it.next()) |part| {
            starts[n] = len;
            n += 1;
            @memcpy(text[len..][0..part.len], part);
            len += part.len;
        }
        starts[n] = len;
        for (starts[0..n], starts[1 .. n + 1]) |start, end| {
            var at = start;
            while (at < end) {
                const p = pieceAt(text[0..len], at).?;
                try std.testing.expectEqual(Piece{ .start = start, .end = end, .script = case[0] }, p);
                var chars: Codepoints = .{ .bytes = text[0..len], .pos = at };
                _ = chars.next();
                at = chars.pos;
            }
        }
    }
    for ([_][]const u8{ "a", "\u{660}", "\u{60c}", "\u{966}", "\u{964}", "\u{e50}", "\u{6f22}", "\u{200d}" }) |text| try std.testing.expectEqual(null, pieceAt(text, 0));
    // Without an end.
    const long: [200]u8 = @bitCast(@as([100][2]u8, @splat("\u{628}".*)));
    try std.testing.expectEqual(null, pieceAt(&long, 100));
}

test "the same glyphs and places as HarfBuzz" {
    const gpa = std.testing.allocator;
    const font: TrueType = try .init(@embedFile("testdata/shaping.ttf"), 0);
    var lines = std.mem.tokenizeScalar(u8, @embedFile("testdata/shaping.txt"), '\n');
    while (lines.next()) |line| {
        var fields = std.mem.splitScalar(u8, line, '\t');
        var text: [64]u8 = undefined;
        var len: usize = 0;
        var codes = std.mem.tokenizeScalar(u8, fields.next().?, ' ');
        while (codes.next()) |code| len += try std.unicode.utf8Encode(try std.fmt.parseInt(u21, code, 16), text[len..]);
        const p = pieceAt(text[0..len], 0).?;
        try std.testing.expectEqual(len, p.end);
        const placed = (try shape(gpa, &font, text[0..len], p.script, true)).?;
        defer gpa.free(placed);
        std.mem.sort(Placed, placed, {}, struct {
            fn less(_: void, a: Placed, b: Placed) bool {
                if (a.glyph != b.glyph) return a.glyph < b.glyph;
                return if (a.x != b.x) a.x < b.x else a.y < b.y;
            }
        }.less);
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(gpa);
        var total: f32 = 0;
        for (placed, 0..) |g, i| {
            try out.print(gpa, "{s}{d},{d},{d}", .{ if (i == 0) "" else " ", g.glyph, g.x, g.y });
            total += g.advance;
        }
        try out.print(gpa, "\t{d}", .{total});
        std.testing.expectEqualStrings(fields.rest(), out.items) catch |err| {
            std.debug.print("in: {s}\n", .{line});
            return err;
        };
    }
}

test "shaping with a broken font" {
    const gpa = std.testing.allocator;
    const good = @embedFile("testdata/shaping.ttf");
    var prng: std.Random.DefaultPrng = .init(7);
    const random = prng.random();
    const bytes = try gpa.dupe(u8, good);
    defer gpa.free(bytes);
    const texts = [_][]const u8{ "\u{633}\u{64e}\u{628}\u{651}\u{64e}\u{644}\u{627}", "\u{5e9}\u{5c1}\u{5b8}", "\u{e01}\u{e34}\u{e49}\u{e33}", "\u{930}\u{94d}\u{915}\u{94d}\u{937}\u{94d}\u{930}\u{93f}\u{902}", "AVffi" };
    for (0..4000) |_| {
        @memcpy(bytes, good);
        for ([_][]const u8{ "GSUB", "GPOS", "GDEF" }) |tag| {
            // The directory has the place and the size.
            const entry = std.mem.indexOf(u8, bytes[0..400], tag).?;
            const at = std.mem.readInt(u32, bytes[entry + 8 ..][0..4], .big);
            const len = std.mem.readInt(u32, bytes[entry + 12 ..][0..4], .big);
            for (0..random.uintLessThan(usize, 6)) |_| bytes[at + random.uintLessThan(usize, len)] = if (random.boolean()) random.int(u8) else random.uintLessThan(u8, 4);
        }
        const font = TrueType.init(bytes, 0) catch continue;
        for (texts) |text| {
            const p = pieceAt(text, 0) orelse Piece{ .start = 0, .end = text.len, .script = .latin };
            if (p.script == .latin) for (text[0 .. text.len - 1], text[1..]) |a, b| {
                _ = try isExchanged(gpa, &font, a, b, .latin);
                _ = try kerning(gpa, &font, font.glyphIndex(a), font.glyphIndex(b), .latin);
            };
            const placed = try shape(gpa, &font, text[p.start..p.end], p.script, true) orelse continue;
            defer gpa.free(placed);
            for (placed) |g| {
                try std.testing.expect(g.cluster < p.end);
                try std.testing.expect(std.math.isFinite(g.x + g.y + g.advance));
            }
        }
    }
}
