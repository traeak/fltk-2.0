// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! The order in which Hebrew and Arabic are shown: the Unicode bidirectional algorithm (UAX 9).
//! Text is kept, and divided into lines, in the order in which it is read. Each character gets a
//! level: odd ones are written from right to left. Then each line is put in the order of the
//! screen.

const std = @import("std");
const tables = @import("unicode_tables.zig");
const Codepoints = @import("fonts.zig").Codepoints;
const Allocator = std.mem.Allocator;

pub const Class = tables.Class;

/// Which way a paragraph is written. The first letter decides if it is automatic.
pub const Direction = enum { automatic, left_to_right, right_to_left };

pub const Char = struct {
    /// Where it is in the text.
    at: u32,
    code: u21,
    class: Class,
    level: u8 = 0,

    pub fn isRtl(c: Char) bool {
        return c.level & 1 != 0;
    }
};

pub fn classOf(c: u21) Class {
    return rangeOf(tables.ClassRange, &tables.classes, c)[1];
}

/// The last range that begins at or before this.
pub fn rangeOf(comptime T: type, list: []const T, c: u21) T {
    var low: usize = 0;
    var high = list.len;
    while (high - low > 1) {
        const middle = low + (high - low) / 2;
        if (list[middle][0] <= c) low = middle else high = middle;
    }
    return list[low];
}

/// The entry for this character.
pub fn entryOf(comptime T: type, list: []const T, c: u21) ?T {
    const found = rangeOf(T, list, c);
    return if (found[0] == c) found else null;
}

/// What a character looks like where it is written from right to left.
pub fn mirrorOf(c: u21) u21 {
    return if (entryOf(tables.Pair, &tables.mirrored, c)) |pair| pair[1] else c;
}

/// False if all of this is shown in the order in which it is stored. Most text is, and is not
/// looked at any further.
pub fn isNeeded(text: []const u8) bool {
    for (text, 0..) |b, i| {
        // U+0580 and more.
        if (b < 0xd6) continue;
        var it: Codepoints = .{ .bytes = text, .pos = i };
        switch (it.next().?) {
            0...0x58f, 0x900...0x200e, 0x2070...0xfb1c, 0xff00...0x107ff, 0x11000...0x1e7ff, 0x1f000...0x10ffff => continue,
            else => |c| switch (classOf(c)) {
                .R, .AL, .AN, .RLE, .RLO, .RLI => return true,
                else => {},
            },
        }
    }
    return false;
}

pub const Paragraph = struct {
    chars: []Char,
    /// 1 if it is written from right to left.
    level: u8,

    pub fn init(gpa: Allocator, text: []const u8, direction: Direction) error{OutOfMemory}!Paragraph {
        var chars: std.ArrayList(Char) = .empty;
        errdefer chars.deinit(gpa);
        try chars.ensureTotalCapacity(gpa, text.len);
        var it: Codepoints = .{ .bytes = text };
        while (true) {
            const at = it.pos;
            const code = it.next() orelse break;
            chars.appendAssumeCapacity(.{ .at = @intCast(at), .code = code, .class = classOf(code) });
        }
        const all = try chars.toOwnedSlice(gpa);
        errdefer gpa.free(all);
        return .{ .chars = all, .level = try resolve(gpa, all, direction) };
    }

    pub fn deinit(p: Paragraph, gpa: Allocator) void {
        gpa.free(p.chars);
    }

    /// The first character that begins at or after this byte.
    pub fn indexOf(p: Paragraph, at: usize) usize {
        var low: usize = 0;
        var high = p.chars.len;
        while (low < high) {
            const middle = low + (high - low) / 2;
            if (p.chars[middle].at < at) low = middle + 1 else high = middle;
        }
        return low;
    }
};

/// Sets the levels, and returns that of the paragraph. Where the class is BN the character has no
/// influence.
pub fn resolve(gpa: Allocator, chars: []Char, direction: Direction) error{OutOfMemory}!u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var r: Resolver = .{ .arena = arena.allocator(), .chars = chars, .base = undefined };
    r.partners = try r.arena.alloc(u32, chars.len);
    r.findIsolates();
    r.base = switch (direction) {
        .left_to_right => 0,
        .right_to_left => 1,
        .automatic => r.firstStrong(0, chars.len) orelse 0,
    };
    try r.explicitLevels();
    try r.sequences();
    // Those without influence are like what is before them.
    var last = r.base;
    for (chars) |*c| {
        if (isRemoved(c.class)) c.level = last else last = c.level;
    }
    // Tabs and the end of a paragraph; a line does the same with the spaces at its end.
    resetSpaces(chars, r.base);
    for (chars[trimmedLen(chars)..]) |*c| c.level = r.base;
    return r.base;
}

const none = std.math.maxInt(u32);
const max_depth = 125;

fn isRemoved(c: Class) bool {
    return switch (c) {
        .LRE, .LRO, .RLE, .RLO, .PDF, .BN => true,
        else => false,
    };
}

fn isInitiator(c: Class) bool {
    return c == .LRI or c == .RLI or c == .FSI;
}

/// What brackets, spaces and punctuation are, which take the direction of what is around them.
fn isNeutral(c: Class) bool {
    return switch (c) {
        .B, .S, .WS, .ON, .LRI, .RLI, .FSI, .PDI => true,
        else => false,
    };
}

/// Numbers count as if they were written from right to left.
fn strongOf(c: Class) ?Class {
    return switch (c) {
        .L => .L,
        .R, .AL, .EN, .AN => .R,
        else => null,
    };
}

fn classOfLevel(level: u8) Class {
    return if (level & 1 != 0) .R else .L;
}

const Resolver = struct {
    arena: Allocator,
    chars: []Char,
    base: u8,
    /// Of isolates: where they end, and the other way around.
    partners: []u32 = &.{},
    /// The class after what was applied to it.
    now: []Class = &.{},
    /// Levels before what the classes add to them.
    explicit: []u8 = &.{},

    fn findIsolates(r: *Resolver) void {
        @memset(r.partners, none);
        // Linked by the partners that are not known yet.
        var open: u32 = none;
        for (r.chars, 0..) |c, i| switch (c.class) {
            .LRI, .RLI, .FSI => {
                r.partners[i] = open;
                open = @intCast(i);
            },
            .PDI => if (open != none) {
                const start = open;
                open = r.partners[start];
                r.partners[start] = @intCast(i);
                r.partners[i] = start;
            },
            .B => while (open != none) {
                const next = r.partners[open];
                r.partners[open] = none;
                open = next;
            },
            else => {},
        };
        while (open != none) {
            const next = r.partners[open];
            r.partners[open] = none;
            open = next;
        }
    }

    /// P2 and P3.
    fn firstStrong(r: *Resolver, from: usize, to: usize) ?u8 {
        var i = from;
        while (i < to) : (i += 1) switch (r.chars[i].class) {
            .L => return 0,
            .R, .AL => return 1,
            .LRI, .RLI, .FSI => i = if (r.partners[i] == none) return null else r.partners[i],
            .B => return null,
            else => {},
        };
        return null;
    }

    /// X1 to X8.
    fn explicitLevels(r: *Resolver) error{OutOfMemory}!void {
        const Status = struct { level: u8, override: ?Class, isolate: bool };
        r.now = try r.arena.alloc(Class, r.chars.len);
        var stack: [max_depth + 2]Status = undefined;
        stack[0] = .{ .level = r.base, .override = null, .isolate = false };
        var depth: usize = 0;
        var overflow_isolates: usize = 0;
        var overflow_embeddings: usize = 0;
        var valid_isolates: usize = 0;
        for (r.chars, r.now, 0..) |*c, *now, i| {
            const top = stack[depth];
            now.* = c.class;
            c.level = top.level;
            switch (c.class) {
                .RLE, .LRE, .RLO, .LRO => {
                    const rtl = c.class == .RLE or c.class == .RLO;
                    const level = nextLevel(top.level, rtl);
                    if (level <= max_depth and overflow_isolates == 0 and overflow_embeddings == 0) {
                        depth += 1;
                        stack[depth] = .{
                            .level = level,
                            .override = if (c.class == .RLO) .R else if (c.class == .LRO) .L else null,
                            .isolate = false,
                        };
                    } else if (overflow_isolates == 0) overflow_embeddings += 1;
                },
                .RLI, .LRI, .FSI => {
                    if (top.override) |o| now.* = o;
                    const rtl = switch (c.class) {
                        .RLI => true,
                        .LRI => false,
                        else => (r.firstStrong(i + 1, if (r.partners[i] == none) r.chars.len else r.partners[i]) orelse 0) == 1,
                    };
                    const level = nextLevel(top.level, rtl);
                    if (level <= max_depth and overflow_isolates == 0 and overflow_embeddings == 0) {
                        valid_isolates += 1;
                        depth += 1;
                        stack[depth] = .{ .level = level, .override = null, .isolate = true };
                    } else overflow_isolates += 1;
                },
                .PDI => {
                    if (overflow_isolates > 0) {
                        overflow_isolates -= 1;
                    } else if (valid_isolates > 0) {
                        overflow_embeddings = 0;
                        while (!stack[depth].isolate) depth -= 1;
                        depth -= 1;
                        valid_isolates -= 1;
                    }
                    c.level = stack[depth].level;
                    if (stack[depth].override) |o| now.* = o;
                },
                .PDF => if (overflow_isolates == 0) {
                    if (overflow_embeddings > 0) {
                        overflow_embeddings -= 1;
                    } else if (!top.isolate and depth > 0) depth -= 1;
                },
                .B => {
                    c.level = r.base;
                    depth = 0;
                    overflow_isolates = 0;
                    overflow_embeddings = 0;
                    valid_isolates = 0;
                },
                .BN => {},
                else => if (top.override) |o| {
                    now.* = o;
                },
            }
        }
    }

    fn nextLevel(level: u8, rtl: bool) u8 {
        return if (rtl) (level + 1) | 1 else (level + 2) & ~@as(u8, 1);
    }

    /// X10: what is at the same level belongs together, also around isolates.
    fn sequences(r: *Resolver) error{OutOfMemory}!void {
        // Without those that have no influence.
        var kept: std.ArrayList(u32) = .empty;
        for (r.chars, 0..) |c, i| if (!isRemoved(c.class)) try kept.append(r.arena, @intCast(i));
        const list = kept.items;
        r.explicit = try r.arena.alloc(u8, r.chars.len);
        for (r.chars, r.explicit) |c, *level| level.* = c.level;
        const Run = struct { start: usize, end: usize };
        var runs: std.ArrayList(Run) = .empty;
        // Of each character that begins a run.
        const run_at = try r.arena.alloc(u32, r.chars.len);
        for (list, 0..) |i, k| {
            if (k == 0 or r.chars[i].level != r.chars[list[k - 1]].level or r.chars[list[k - 1]].class == .B) {
                run_at[i] = @intCast(runs.items.len);
                try runs.append(r.arena, .{ .start = k, .end = k + 1 });
            } else runs.items[runs.items.len - 1].end = k + 1;
        }
        var sequence: std.ArrayList(u32) = .empty;
        for (runs.items) |first| {
            const head = list[first.start];
            // Belongs to an earlier one.
            if (r.chars[head].class == .PDI and r.partners[head] != none) continue;
            sequence.clearRetainingCapacity();
            const level = r.explicit[head];
            var run = first;
            while (true) {
                try sequence.appendSlice(r.arena, list[run.start..run.end]);
                const tail = list[run.end - 1];
                if (!isInitiator(r.chars[tail].class) or r.partners[tail] == none) break;
                run = runs.items[run_at[r.partners[tail]]];
            }
            const before = if (first.start == 0) r.base else r.explicit[list[first.start - 1]];
            const tail = list[run.end - 1];
            const after = if (run.end == list.len or isInitiator(r.chars[tail].class)) r.base else r.explicit[list[run.end]];
            try r.weak(sequence.items, classOfLevel(@max(before, level)));
            try r.brackets(sequence.items, level, classOfLevel(@max(before, level)));
            r.neutral(sequence.items, level, classOfLevel(@max(before, level)), classOfLevel(@max(after, level)));
            for (sequence.items) |i| r.chars[i].level += switch (r.now[i]) {
                .R => if (level & 1 == 0) @as(u8, 1) else 0,
                .L => if (level & 1 != 0) @as(u8, 1) else 0,
                .AN, .EN => if (level & 1 == 0) @as(u8, 2) else 1,
                else => 0,
            };
        }
    }

    /// W1 to W7: marks, and what belongs to numbers.
    fn weak(r: *Resolver, list: []const u32, start: Class) error{OutOfMemory}!void {
        const now = r.now;
        var last = start;
        for (list) |i| {
            if (now[i] == .NSM) now[i] = if (isInitiator(last) or last == .PDI) .ON else last;
            // Those that were overridden count as what they became.
            last = now[i];
        }
        var strong = start;
        for (list) |i| switch (now[i]) {
            .L, .R => strong = now[i],
            .AL => {
                strong = .AL;
                now[i] = .R;
            },
            .EN => if (strong == .AL) {
                now[i] = .AN;
            },
            else => {},
        };
        for (list, 0..) |i, k| {
            if (k == 0 or k + 1 == list.len) continue;
            const a = now[list[k - 1]];
            const b = now[list[k + 1]];
            if (a != b) continue;
            if (now[i] == .ES and a == .EN) now[i] = .EN;
            if (now[i] == .CS and (a == .EN or a == .AN)) now[i] = a;
        }
        var k: usize = 0;
        while (k < list.len) {
            if (now[list[k]] != .ET) {
                k += 1;
                continue;
            }
            var end = k;
            while (end < list.len and now[list[end]] == .ET) end += 1;
            const number = (k > 0 and now[list[k - 1]] == .EN) or (end < list.len and now[list[end]] == .EN);
            for (list[k..end]) |i| now[i] = if (number) .EN else .ON;
            k = end;
        }
        strong = start;
        for (list) |i| switch (now[i]) {
            .ES, .CS => now[i] = .ON,
            .L, .R => strong = now[i],
            .EN => if (strong == .L) {
                now[i] = .L;
            },
            else => {},
        };
    }

    /// N0: both brackets of a pair have the same direction.
    fn brackets(r: *Resolver, list: []const u32, level: u8, start: Class) error{OutOfMemory}!void {
        const Open = struct { closes: u21, k: u32 };
        const Pair = struct { u32, u32 };
        var stack: [63]Open = undefined;
        var depth: usize = 0;
        var pairs: std.ArrayList(Pair) = .empty;
        for (list, 0..) |i, k| {
            if (r.now[i] != .ON) continue;
            const b = entryOf(tables.Bracket, &tables.brackets, r.chars[i].code) orelse continue;
            if (b[2] == .open) {
                if (depth == stack.len) break;
                stack[depth] = .{ .closes = plain(b[1]), .k = @intCast(k) };
                depth += 1;
                continue;
            }
            var d = depth;
            while (d > 0) {
                d -= 1;
                if (stack[d].closes != plain(b[0])) continue;
                try pairs.append(r.arena, .{ stack[d].k, @intCast(k) });
                depth = d;
                break;
            }
        }
        std.mem.sort(Pair, pairs.items, {}, struct {
            fn f(_: void, a: Pair, b: Pair) bool {
                return a[0] < b[0];
            }
        }.f);
        const same = classOfLevel(level);
        // Goes on from pair to pair. What is before a pair does not change any more.
        var before = start;
        var seen: usize = 0;
        for (pairs.items) |pair| {
            while (seen < pair[0]) : (seen += 1) {
                if (strongOf(r.now[list[seen]])) |s| before = s;
            }
            var other = false;
            const inside = for (list[pair[0] + 1 .. pair[1]]) |i| {
                const s = strongOf(r.now[i]) orelse continue;
                if (s == same) break true;
                other = true;
            } else false;
            if (!inside and !other) continue;
            const new = if (inside) same else before;
            for ([_]u32{ pair[0], pair[1] }) |k| {
                r.now[list[k]] = new;
                // Marks on a bracket go with it.
                for (list[k + 1 ..]) |i| {
                    if (r.chars[i].class != .NSM) break;
                    r.now[i] = new;
                }
            }
        }
    }

    /// These two are written in two ways.
    fn plain(c: u21) u21 {
        return switch (c) {
            0x2329 => 0x3008,
            0x232a => 0x3009,
            else => c,
        };
    }

    /// N1 and N2.
    fn neutral(r: *Resolver, list: []const u32, level: u8, start: Class, stop: Class) void {
        var before = start;
        var k: usize = 0;
        while (k < list.len) {
            if (!isNeutral(r.now[list[k]])) {
                before = strongOf(r.now[list[k]]) orelse before;
                k += 1;
                continue;
            }
            var end = k;
            while (end < list.len and isNeutral(r.now[list[end]])) end += 1;
            const after = if (end < list.len) strongOf(r.now[list[end]]) orelse stop else stop;
            for (list[k..end]) |i| r.now[i] = if (before == after) before else classOfLevel(level);
            k = end;
        }
    }
};

/// L1, for tabs and the ends of paragraphs.
fn resetSpaces(chars: []Char, base: u8) void {
    var blank: usize = 0;
    for (chars, 0..) |*c, i| {
        switch (c.class) {
            .B, .S => {
                c.level = base;
                for (chars[blank..i]) |*space| space.level = base;
                blank = i + 1;
            },
            else => if (!isBlank(c.class)) {
                blank = i + 1;
            },
        }
    }
}

fn isBlank(c: Class) bool {
    return switch (c) {
        .WS, .LRI, .RLI, .FSI, .PDI => true,
        else => isRemoved(c),
    };
}

/// The level of a character in a line, where the spaces at the end are like the paragraph.
/// Returns where these spaces start.
pub fn trimmedLen(line: []const Char) usize {
    var n = line.len;
    while (n > 0 and isBlank(line[n - 1].class)) n -= 1;
    return n;
}

/// L2: which one is shown first at the left, and so on. The levels are those of one line.
pub fn order(levels: []const u8, out: []u32) void {
    std.debug.assert(levels.len == out.len);
    var highest: u8 = 0;
    var lowest_odd: u8 = 255;
    for (levels, out, 0..) |level, *o, i| {
        o.* = @intCast(i);
        highest = @max(highest, level);
        if (level & 1 != 0) lowest_odd = @min(lowest_odd, level);
    }
    var level = highest;
    while (level >= lowest_odd) : (level -= 1) {
        var i: usize = 0;
        while (i < levels.len) {
            if (levels[i] < level) {
                i += 1;
                continue;
            }
            const first = i;
            while (i < levels.len and levels[i] >= level) i += 1;
            // Only whole parts were reversed so far, so they are still in the same place.
            std.mem.reverse(u32, out[first..i]);
        }
    }
}

/// The text as it is shown, for tests.
fn shown(gpa: Allocator, text: []const u8, direction: Direction) ![]u8 {
    const p: Paragraph = try .init(gpa, text, direction);
    defer p.deinit(gpa);
    const levels = try gpa.alloc(u8, p.chars.len);
    defer gpa.free(levels);
    const list = try gpa.alloc(u32, p.chars.len);
    defer gpa.free(list);
    const end = trimmedLen(p.chars);
    for (p.chars, levels, 0..) |c, *l, i| l.* = if (i < end) c.level else p.level;
    order(levels, list);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    for (list) |i| {
        var bytes: [4]u8 = undefined;
        const c = p.chars[i];
        const n = std.unicode.utf8Encode(if (levels[i] & 1 != 0) mirrorOf(c.code) else c.code, &bytes) catch unreachable;
        try out.appendSlice(gpa, bytes[0..n]);
    }
    return out.toOwnedSlice(gpa);
}

fn expectShown(wanted: []const u8, text: []const u8, direction: Direction) !void {
    const got = try shown(std.testing.allocator, text, direction);
    defer std.testing.allocator.free(got);
    try std.testing.expectEqualStrings(wanted, got);
}

test "the order of Hebrew, Arabic and numbers" {
    const alef = "\u{5d0}";
    const bet = "\u{5d1}";
    const gimel = "\u{5d2}";
    try expectShown("plain (text) 12", "plain (text) 12", .automatic);
    try expectShown(gimel ++ bet ++ alef, alef ++ bet ++ gimel, .automatic);
    // Numbers are written from left to right, and brackets are turned around.
    try expectShown("12 (" ++ bet ++ ") " ++ alef, alef ++ " (" ++ bet ++ ") 12", .automatic);
    // The first letter decides, or whoever uses it.
    try expectShown("a " ++ bet ++ alef ++ "!", "a " ++ alef ++ bet ++ "!", .automatic);
    try expectShown("!" ++ bet ++ alef ++ " a", "a " ++ alef ++ bet ++ "!", .right_to_left);
    try expectShown(bet ++ alef ++ " a!", alef ++ bet ++ " a!", .left_to_right);
    // Numbers after Arabic letters, and a price.
    try expectShown("12/34 \u{628}", "\u{628} 12/34", .automatic);
    try expectShown("$12.50 " ++ alef, alef ++ " $12.50", .automatic);
    // An isolate does not change what is around it.
    try expectShown("a \u{2067}" ++ bet ++ alef ++ "\u{2069} 1", "a \u{2067}" ++ alef ++ bet ++ "\u{2069} 1", .automatic);
    // Spaces at the end stay there.
    try expectShown("a " ++ bet ++ alef ++ "  ", "a " ++ alef ++ bet ++ "  ", .automatic);
}

test "text that needs no order" {
    for ([_][]const u8{ "", "plain", "caf\u{e9} \u{416}", "\u{6f22}\u{5b57}\u{3002}", "\u{201c}x\u{201d} \u{1f600}", "\xd7", "\u{915}" }) |text| try std.testing.expect(!isNeeded(text));
    for ([_][]const u8{ "a\u{5d0}", "\u{627}", "x \u{200f}", "\u{202e}abc", "\u{fb2a}", "\u{fe91}", "\u{1e900}", "\u{661}" }) |text| try std.testing.expect(isNeeded(text));
}

test "deep and unbalanced directions" {
    const gpa = std.testing.allocator;
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    var prng: std.Random.DefaultPrng = .init(7);
    const random = prng.random();
    const pieces = [_][]const u8{ "a", "\u{5d0}", "\u{628}", "1", "(", ")", " ", "\u{202a}", "\u{202b}", "\u{202c}", "\u{202d}", "\u{202e}", "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}", "\u{301}", "\n", "\t", "\xff" };
    for (0..300) |_| {
        text.clearRetainingCapacity();
        for (0..random.uintLessThan(usize, 400)) |_| try text.appendSlice(gpa, pieces[random.uintLessThan(usize, pieces.len)]);
        const p: Paragraph = try .init(gpa, text.items, .automatic);
        defer p.deinit(gpa);
        for (p.chars) |c| try std.testing.expect(c.level <= max_depth + 1);
    }
}
