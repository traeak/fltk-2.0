// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! How Arabic letters join, and where the characters of a line are when some of it is written
//! from right to left.

const std = @import("std");
const bidi = @import("bidi.zig");
const complex = @import("complex.zig");
const tables = @import("unicode_tables.zig");
const text_fonts = @import("fonts.zig");
const Codepoints = text_fonts.Codepoints;
const Font = text_fonts.Font;
const Fonts = text_fonts.Fonts;
const Allocator = std.mem.Allocator;

/// If the cursor cannot simply go from character to character in this, from left to right.
pub fn isNeeded(text: []const u8) bool {
    return bidi.isNeeded(text) or complex.isNeeded(text);
}

pub const Shown = struct {
    /// What is drawn for the character. Null for the second part of a ligature.
    code: ?u21,
    /// Goes over the letter before it, and has no width.
    is_mark: bool = false,
    /// Where the next one starts.
    next: usize,
};

/// What the character at this byte looks like next to its neighbors. They are looked for in the
/// whole text, also if only a part of it is drawn.
pub fn at(fonts: *Fonts, font: Font, text: []const u8, start: usize) error{OutOfMemory}!Shown {
    var it: Codepoints = .{ .bytes = text, .pos = start };
    const c = it.next().?;
    const plain: Shown = .{ .code = c, .next = it.pos };
    // Hebrew to Arabic, and the letters that are used with it in Africa.
    if (c < 0x590 or (0x8ff < c and c != 0xfb1e)) return plain;
    if (bidi.classOf(c) == .NSM) return .{ .code = c, .is_mark = true, .next = it.pos };
    const joining = joiningOf(c);
    if (joining != .D and joining != .R) return plain;
    const last = before(text, start);
    const joins_last = last != null and joinsNext(joiningOf(last.?.code));
    const next = after(text, it.pos);
    if (c == lam) if (next) |n| if (bidi.entryOf(tables.LamAlef, &tables.lam_alef, n)) |both| {
        const form = both[1][@intFromBool(joins_last)];
        if (try fonts.hasForm(font, c, form)) return .{ .code = form, .next = it.pos };
    };
    if (last) |l| if (l.code == lam) if (bidi.entryOf(tables.LamAlef, &tables.lam_alef, c)) |both| {
        const further = before(text, l.at);
        const form = both[1][@intFromBool(further != null and joinsNext(joiningOf(further.?.code)))];
        if (try fonts.hasForm(font, lam, form)) return .{ .code = null, .next = it.pos };
    };
    const joins_next = joining == .D and next != null and joinsLast(joiningOf(next.?));
    if (!joins_last and !joins_next) return plain;
    const forms = bidi.entryOf(tables.Forms, &tables.forms, c) orelse return plain;
    const form = forms[1][@as(usize, @intFromBool(joins_last)) + 2 * @as(usize, @intFromBool(joins_next))];
    return if (form != 0 and try fonts.hasForm(font, c, form)) .{ .code = form, .next = it.pos } else plain;
}

const lam = 0x644;

fn joiningOf(c: u21) tables.Joining {
    return bidi.rangeOf(tables.JoiningRange, &tables.joining, c)[1];
}

fn joinsNext(j: tables.Joining) bool {
    return j == .D or j == .L or j == .C;
}

fn joinsLast(j: tables.Joining) bool {
    return j == .D or j == .R or j == .C;
}

/// The letter before this place, without marks.
fn before(text: []const u8, start: usize) ?struct { code: u21, at: usize } {
    var end = start;
    while (0 < end) {
        const from = previous(text, end);
        var it: Codepoints = .{ .bytes = text, .pos = from };
        const c = it.next().?;
        if (joiningOf(c) != .T) return .{ .code = c, .at = from };
        end = from;
    }
    return null;
}

fn after(text: []const u8, start: usize) ?u21 {
    var it: Codepoints = .{ .bytes = text, .pos = start };
    while (it.next()) |c| if (joiningOf(c) != .T) return c;
    return null;
}

fn previous(text: []const u8, end: usize) usize {
    var p = end - 1;
    while (0 < p and end - p < 4 and text[p] & 0xc0 == 0x80) p -= 1;
    var it: Codepoints = .{ .bytes = text, .pos = p };
    _ = it.next();
    return if (it.pos == end) p else end - 1;
}

/// A place in the text. At the end of a line, and where the direction changes, there are two
/// places on the screen for it.
pub const Spot = struct {
    at: usize,
    /// Beside the character before this place, and not beside the one after it.
    ends: bool = false,
};

/// A character of a line.
pub const Cell = struct {
    at: usize,
    end: usize,
    /// The left edge.
    x: f32 = 0,
    w: f32,
    level: u8 = 0,
    is_space: bool = false,

    pub fn isRtl(c: Cell) bool {
        return c.level & 1 != 0;
    }
    /// Where the cursor is in front of it, and behind it.
    fn front(c: Cell) f32 {
        return if (c.isRtl()) c.x + c.w else c.x;
    }
    fn back(c: Cell) f32 {
        return if (c.isRtl()) c.x else c.x + c.w;
    }
};

/// A line of text in the order of the screen.
pub const Row = struct {
    /// In the order in which they are read.
    cells: []Cell,
    /// The index of the one at the left, and so on.
    order: []u32,
    /// Of the paragraph.
    level: u8,
    width: f32 = 0,
    /// Of an empty line.
    start: usize = 0,

    /// Takes the cells, whose widths are known. Where they are in the text is counted from
    /// `base`, the start of the paragraph.
    pub fn init(gpa: Allocator, p: bidi.Paragraph, cells: []Cell, start: usize, base: usize) error{OutOfMemory}!Row {
        errdefer gpa.free(cells);
        const list = try gpa.alloc(u32, cells.len);
        errdefer gpa.free(list);
        const levels = try gpa.alloc(u8, cells.len);
        defer gpa.free(levels);
        const first = p.indexOf(start - base);
        const chars = p.chars[first..@min(p.chars.len, first + cells.len)];
        const end = bidi.trimmedLen(chars);
        for (cells, levels, 0..) |*c, *level, i| {
            c.level = if (i < end) chars[i].level else p.level;
            level.* = c.level;
        }
        bidi.order(levels, list);
        var x: f32 = 0;
        for (list) |i| {
            cells[i].x = x;
            x += cells[i].w;
        }
        return .{ .cells = cells, .order = list, .level = p.level, .width = x, .start = start };
    }

    pub fn deinit(r: Row, gpa: Allocator) void {
        gpa.free(r.cells);
        gpa.free(r.order);
    }

    /// A paragraph that is written from right to left begins at the right, if there is room.
    /// Spaces at the end of its lines go over the left edge.
    pub fn alignIn(r: *Row, room: f32) void {
        if (r.level & 1 == 0) return;
        var spaces: f32 = 0;
        for (r.order) |i| {
            if (r.cells[i].level != r.level or !r.cells[i].is_space) break;
            spaces += r.cells[i].w;
        }
        // From where it is now, so that it can be done again.
        const left = if (0 < r.order.len) r.cells[r.order[0]].x else 0;
        const dx = @max(0, room - (r.width - left - spaces)) - spaces - left;
        for (r.cells) |*c| c.x += dx;
        r.width += dx;
    }

    /// Where the cursor is.
    pub fn xOf(r: Row, spot: Spot) f32 {
        if (r.cells.len == 0) return 0;
        const next = r.indexOf(spot.at);
        if (0 < next and (spot.ends or next == r.cells.len)) return r.cells[next - 1].back();
        return r.cells[next].front();
    }

    /// If what comes after this place is written from right to left.
    pub fn isRtlAt(r: Row, byte: usize) bool {
        const i = r.indexOf(byte);
        return if (i < r.cells.len) r.cells[i].isRtl() else r.level & 1 != 0;
    }

    /// The first one that does not end before or at this byte.
    fn indexOf(r: Row, byte: usize) usize {
        for (r.cells, 0..) |c, i| if (byte < c.end) return i;
        return r.cells.len;
    }

    /// The nearest place between two characters.
    pub fn nearest(r: Row, x: f32) Spot {
        if (r.cells.len == 0) return .{ .at = r.start, .ends = true };
        for (r.order) |i| {
            const c = r.cells[i];
            if (c.w == 0) continue;
            if (x < c.x + c.w / 2) return if (c.isRtl()) r.behind(i) else .{ .at = c.at };
            if (x < c.x + c.w) return if (c.isRtl()) .{ .at = c.at } else r.behind(i);
        }
        // Right of all.
        const last = r.order[r.order.len - 1];
        return if (r.cells[last].isRtl()) .{ .at = r.cells[last].at } else r.behind(last);
    }

    /// With the marks on it.
    fn behind(r: Row, index: usize) Spot {
        var i = index;
        while (i + 1 < r.cells.len and r.cells[i + 1].w == 0 and r.cells[i + 1].level == r.cells[index].level) i += 1;
        return .{ .at = r.cells[i].end, .ends = true };
    }

    /// The next place to the left or right on the screen. Null if that is in another line.
    pub fn beside(r: Row, spot: Spot, right: bool) ?Spot {
        const x = r.xOf(spot);
        var k: usize = r.order.len;
        if (right) k = 0;
        while (if (right) k < r.order.len else 0 < k) {
            if (!right) k -= 1;
            defer if (right) {
                k += 1;
            };
            const i = r.order[k];
            const c = r.cells[i];
            if (c.w == 0) continue;
            // The edges are sums of the same numbers, but not always in the same order.
            if (right and x + 0.01 < c.x + c.w) return if (c.isRtl()) .{ .at = c.at } else r.behind(i);
            if (!right and c.x < x - 0.01) return if (c.isRtl()) r.behind(i) else .{ .at = c.at };
        }
        return null;
    }

    /// Characters next to each other, from one side to the other.
    pub const Part = struct { at: usize, end: usize, x: f32, w: f32, rtl: bool };

    /// What starts at this cell and goes on for as long as the direction, and what `same` tells
    /// about two bytes, are the same. Moves the index on.
    pub fn part(r: Row, index: *usize, context: anytype) Part {
        const first = r.cells[index.*];
        var out: Part = .{ .at = first.at, .end = first.end, .x = first.x, .w = first.w, .rtl = first.isRtl() };
        index.* += 1;
        while (index.* < r.cells.len) : (index.* += 1) {
            const c = r.cells[index.*];
            if (c.level != first.level or !context.same(first.at, c.at)) break;
            out.end = c.end;
            out.x = @min(out.x, c.x);
            out.w += c.w;
        }
        return out;
    }
};

test "letters that join" {
    const gpa = std.testing.allocator;
    var fonts = Fonts.init(gpa, std.testing.io, &.{}) catch |err| switch (err) {
        error.NoFontFound => return error.SkipZigTest,
        else => return err,
    };
    defer fonts.deinit();
    // Without the forms, letters stay as they are.
    if (!try fonts.hasForm(.helvetica, 0x628, 0xfe91)) return error.SkipZigTest;
    const Case = struct { []const u8, []const ?u21 };
    for ([_]Case{
        // Beh, teh, alef, beh: the alef does not join what is after it.
        .{ "\u{628}\u{62a}\u{627}\u{628}", &.{ 0xfe91, 0xfe98, 0xfe8e, 0x628 } },
        // Marks do not separate, spaces do.
        .{ "\u{628}\u{64e}\u{628} \u{628}", &.{ 0xfe91, 0x64e, 0xfe90, ' ', 0x628 } },
        // Lam and alef are one, alone and after another letter.
        .{ "\u{644}\u{627}", &.{ 0xfefb, null } },
        .{ "\u{628}\u{644}\u{627}\u{628}", &.{ 0xfe91, 0xfefc, null, 0x628 } },
        // A joiner without a width, and one that separates.
        .{ "\u{628}\u{200d}", &.{ 0xfe91, 0x200d } },
        .{ "\u{628}\u{200c}\u{628}", &.{ 0x628, 0x200c, 0x628 } },
        .{ "a\u{5d0}\xd8", &.{ 'a', 0x5d0, 0xd8 } },
    }) |case| {
        var i: usize = 0;
        for (case[1]) |wanted| {
            const s = try at(&fonts, .helvetica, case[0], i);
            try std.testing.expectEqual(wanted, s.code);
            i = s.next;
        }
        try std.testing.expectEqual(case[0].len, i);
    }
}

fn testRow(text: []const u8, direction: bidi.Direction) !Row {
    const gpa = std.testing.allocator;
    const p: bidi.Paragraph = try .init(gpa, text, direction);
    defer p.deinit(gpa);
    const cells = try gpa.alloc(Cell, p.chars.len);
    for (cells, p.chars, 0..) |*c, char, i| {
        const end = if (i + 1 < p.chars.len) p.chars[i + 1].at else text.len;
        c.* = .{ .at = char.at, .end = end, .w = if (char.class == .NSM) 0 else 10 };
    }
    return .init(gpa, p, cells, 0, 0);
}

test "the cursor where the direction changes" {
    const gpa = std.testing.allocator;
    // On the screen: a b 2 1 c, each 10 wide. The letters 1 and 2 have two bytes.
    const r = try testRow("ab\u{5d0}\u{5d1}c", .automatic);
    defer r.deinit(gpa);
    try std.testing.expectEqual(50, r.width);
    // After the b, or in front of the first Hebrew letter, which is at its right.
    try std.testing.expectEqual(20, r.xOf(.{ .at = 2, .ends = true }));
    try std.testing.expectEqual(40, r.xOf(.{ .at = 2 }));
    try std.testing.expectEqual(30, r.xOf(.{ .at = 4 }));
    try std.testing.expectEqual(20, r.xOf(.{ .at = 6, .ends = true }));
    try std.testing.expectEqual(40, r.xOf(.{ .at = 6 }));
    // From side to side, and there is a way back.
    var spot: Spot = .{ .at = 0 };
    for (1..6) |n| {
        spot = r.beside(spot, true).?;
        try std.testing.expectEqual(@as(f32, @floatFromInt(10 * n)), r.xOf(spot));
    }
    try std.testing.expectEqual(null, r.beside(spot, true));
    for (1..6) |n| {
        spot = r.beside(spot, false).?;
        try std.testing.expectEqual(@as(f32, @floatFromInt(50 - 10 * n)), r.xOf(spot));
    }
    try std.testing.expectEqual(null, r.beside(spot, false));
    // Clicks are answered by the nearest place.
    for (0..50) |x| {
        const there = r.xOf(r.nearest(@as(f32, @floatFromInt(x)) + 0.5));
        try std.testing.expect(@abs(there - @as(f32, @floatFromInt(x)) - 0.5) <= 5);
    }
}

test "lines that begin at the right" {
    const gpa = std.testing.allocator;
    var r = try testRow("\u{5d0}\u{5d1} ", .automatic);
    defer r.deinit(gpa);
    r.cells[2].is_space = true;
    r.alignIn(100);
    try std.testing.expectEqual(100, r.xOf(.{ .at = 0 }));
    try std.testing.expectEqual(80, r.xOf(.{ .at = 4 }));
    try std.testing.expectEqual(100, r.width);
    // Without room only the space is outside.
    r.alignIn(5);
    try std.testing.expectEqual(-10, r.xOf(.{ .at = 5 }));
    var other = try testRow("a\u{5d0}", .automatic);
    defer other.deinit(gpa);
    other.alignIn(100);
    try std.testing.expectEqual(0, other.xOf(.{ .at = 0 }));
}

test "the cursor does not stop at marks" {
    const gpa = std.testing.allocator;
    const r = try testRow("\u{5d0}\u{5b8}\u{5d1}", .automatic);
    defer r.deinit(gpa);
    try std.testing.expectEqual(1, r.level);
    try std.testing.expectEqual(20, r.xOf(.{ .at = 0 }));
    const next = r.beside(.{ .at = 0 }, false).?;
    // After the mark.
    try std.testing.expectEqual(Spot{ .at = 4, .ends = true }, next);
    try std.testing.expectEqual(Spot{ .at = 6, .ends = true }, r.beside(next, false).?);
    try std.testing.expectEqual(6, r.nearest(-5).at);
    try std.testing.expectEqual(0, r.nearest(500).at);
}
