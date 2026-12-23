// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! The tables of a font that exchange glyphs (GSUB) and place them (GPOS), for scripts whose
//! letters change with their neighbors. Every access is bounds checked, and there is a limit to
//! the work, so that a broken font gives an error or a strange text, but no more than that.

const std = @import("std");
const TrueType = @import("TrueType.zig");
const Allocator = std.mem.Allocator;
const OpenType = @This();

pub const Error = TrueType.Error || Allocator.Error;

gsub: []const u8 = &.{},
gpos: []const u8 = &.{},
gdef: []const u8 = &.{},

/// Any glyph in the buffer has these bits for the features that apply to all.
pub const everywhere = 1;
/// More glyphs than this do not come from a piece of real text.
const most_glyphs = 1024;
const deepest = 6;

pub const Kind = enum(u8) { none, base, ligature, mark, component };

pub const Glyph = struct {
    id: u16,
    /// Where the character is in the text.
    cluster: u32,
    code: u21 = 0,
    /// The features that apply to this one.
    mask: u32 = everywhere,
    kind: Kind = .none,
    /// Which ligature it belongs to, and to which part of it. If it is the ligature then `parts` is
    /// how many it has.
    ligature: u16 = 0,
    part: u8 = 0,
    parts: u8 = 0,
    is_ligated: bool = false,
    is_multiplied: bool = false,
    is_substituted: bool = false,
    is_joiner: bool = false,
    is_non_joiner: bool = false,
    /// In units of the font.
    advance: i32 = 0,
    dx: i32 = 0,
    dy: i32 = 0,
    /// What it is placed on, and then dx and dy are relative to that.
    on: ?u16 = null,
    /// Its height depends on that one.
    beside: ?u16 = null,
    /// For the shaper.
    category: u8 = 0,
    position: u8 = 0,

    pub fn isMark(g: Glyph) bool {
        return g.kind == .mark;
    }
    fn isIgnorable(g: Glyph) bool {
        return (g.is_joiner or g.is_non_joiner) and !g.is_substituted;
    }
};

fn u16At(data: []const u8, at: usize) TrueType.Error!u16 {
    return TrueType.int(u16, data, at);
}

/// What is at the place that the 16 bits at `at` tell. Empty if they are 0.
fn follow(data: []const u8, at: usize) TrueType.Error![]const u8 {
    const offset = try u16At(data, at);
    if (offset == 0) return &.{};
    if (offset > data.len) return error.InvalidFont;
    return data[offset..];
}

/// The number of a glyph in a coverage table.
fn covered(table: []const u8, glyph: u16) TrueType.Error!?u16 {
    if (table.len == 0) return null;
    const count = try u16At(table, 2);
    var low: usize = 0;
    var high: usize = count;
    switch (try u16At(table, 0)) {
        1 => while (low < high) {
            const middle = low + (high - low) / 2;
            const g = try u16At(table, 4 + 2 * middle);
            if (g == glyph) return @intCast(middle);
            if (g < glyph) low = middle + 1 else high = middle;
        },
        2 => while (low < high) {
            const middle = low + (high - low) / 2;
            const at = 4 + 6 * middle;
            if (glyph < try u16At(table, at)) {
                high = middle;
            } else if (glyph > try u16At(table, at + 2)) {
                low = middle + 1;
            } else return (try u16At(table, at + 4)) +% (glyph - try u16At(table, at));
        },
        else => {},
    }
    return null;
}

fn classOf(table: []const u8, glyph: u16) TrueType.Error!u16 {
    if (table.len == 0) return 0;
    switch (try u16At(table, 0)) {
        1 => {
            const first = try u16At(table, 2);
            if (glyph < first or glyph - first >= try u16At(table, 4)) return 0;
            return u16At(table, 6 + 2 * @as(usize, glyph - first));
        },
        2 => {
            var low: usize = 0;
            var high: usize = try u16At(table, 2);
            while (low < high) {
                const middle = low + (high - low) / 2;
                const at = 4 + 6 * middle;
                if (glyph < try u16At(table, at)) {
                    high = middle;
                } else if (glyph > try u16At(table, at + 2)) {
                    low = middle + 1;
                } else return u16At(table, at + 4);
            }
            return 0;
        },
        else => return 0,
    }
}

pub fn kindOf(o: *const OpenType, glyph: u16) Kind {
    if (o.gdef.len == 0) return .none;
    const class = classOf(follow(o.gdef, 4) catch return .none, glyph) catch return .none;
    return if (class <= 4) @fromBackingInt(@intCast(class)) else .none;
}

pub fn hasKinds(o: *const OpenType) bool {
    return o.gdef.len > 6 and (u16At(o.gdef, 4) catch 0) != 0;
}

/// The features of one script.
pub const Script = struct {
    table: []const u8,
    /// Its default language. Empty if it has none.
    language: []const u8,
    /// Which one of those that were asked for it is.
    tag: [4]u8,

    /// Calls `each` with the number of every lookup of a feature. False if there is no such
    /// feature.
    pub fn find(s: Script, tag: *const [4]u8, list: *std.ArrayList(Lookup), gpa: Allocator, mask: u32) Error!bool {
        const features = try follow(s.table, 6);
        const count = if (s.language.len > 0) try u16At(s.language, 4) else 0;
        var found = false;
        for (0..@as(usize, count) + 1) |i| {
            // The first one is what the language always needs.
            const index: usize = if (s.language.len == 0) break else try u16At(s.language, if (i == 0) 2 else 4 + 2 * i);
            if (index == 0xffff or index >= try u16At(features, 0)) continue;
            const record = try TrueType.slice(features, 2 + 6 * index, 6);
            if (!std.mem.eql(u8, record[0..4], tag)) continue;
            const feature = try follow(features, 2 + 6 * index + 4);
            if (feature.len == 0) continue;
            found = true;
            for (0..try u16At(feature, 2)) |k| try list.append(gpa, .{ .index = try u16At(feature, 4 + 2 * k), .mask = mask });
            break;
        }
        return found;
    }
};

pub const Lookup = struct {
    index: u16,
    /// Applies to glyphs that have one of these bits.
    mask: u32,
    /// If joiners are something to look for, and not skipped.
    sees_joiners: bool = false,

    fn less(_: void, a: Lookup, b: Lookup) bool {
        return a.index < b.index;
    }
};

/// The first one of these that the table has, or else the one for all scripts.
pub fn script(table: []const u8, tags: []const [4]u8) ?Script {
    return findScript(table, tags) catch null;
}

fn findScript(table: []const u8, tags: []const [4]u8) TrueType.Error!?Script {
    if (table.len == 0) return null;
    const scripts = try follow(table, 4);
    if (scripts.len == 0) return null;
    const others = [_][4]u8{ "DFLT".*, "dflt".*, "latn".* };
    for ([_][]const [4]u8{ tags, &others }) |list| for (list) |tag| for (0..try u16At(scripts, 0)) |i| {
        const record = try TrueType.slice(scripts, 2 + 6 * i, 6);
        if (!std.mem.eql(u8, record[0..4], &tag)) continue;
        const found = try follow(scripts, 2 + 6 * i + 4);
        if (found.len == 0) continue;
        return .{ .table = table, .language = try follow(found, 0), .tag = tag };
    };
    return null;
}

/// If one of the lookups makes a ligature that has these two next to each other.
pub fn isInLigature(o: *const OpenType, lookups: []const Lookup, a: u16, b: u16) TrueType.Error!bool {
    if (o.gsub.len == 0) return false;
    const list = try follow(o.gsub, 8);
    if (list.len == 0) return false;
    // A broken font could be endless.
    var left: usize = 200_000;
    for (lookups) |l| {
        if (l.index >= try u16At(list, 0)) continue;
        const lookup = try follow(list, 2 + 2 * @as(usize, l.index));
        if (lookup.len == 0) continue;
        for (0..try u16At(lookup, 4)) |i| {
            var sub = try follow(lookup, 6 + 2 * i);
            if (sub.len == 0) continue;
            var kind = try u16At(lookup, 0);
            if (kind == 7) {
                kind = try u16At(sub, 2);
                const offset = try TrueType.int(u32, sub, 4);
                if (offset > sub.len) return error.InvalidFont;
                sub = sub[offset..];
            }
            if (kind != 4 or sub.len == 0) continue;
            const start = try covered(try follow(sub, 2), a);
            for (0..try u16At(sub, 4)) |s| {
                const set = try follow(sub, 6 + 2 * s);
                if (set.len == 0) continue;
                for (0..try u16At(set, 0)) |k| {
                    const ligature = try follow(set, 2 + 2 * k);
                    if (ligature.len == 0) continue;
                    var last: ?u16 = if (start != null and start.? == s) a else null;
                    for (1..@max(1, try u16At(ligature, 2))) |n| {
                        const next = try u16At(ligature, 2 + 2 * n);
                        if (last == a and next == b) return true;
                        last = next;
                        left -= 1;
                        if (left == 0) return false;
                    }
                }
            }
        }
    }
    return false;
}

/// Applies lookups to a list of glyphs.
pub const Machine = struct {
    font: *const OpenType,
    gpa: Allocator,
    glyphs: *std.ArrayList(Glyph),
    /// GSUB or GPOS.
    table: []const u8 = &.{},
    places: bool = false,
    rtl: bool = false,
    /// Of the lookup that is applied now.
    flags: u16 = 0,
    filter: u16 = 0,
    mask: u32 = 0,
    sees_joiners: bool = false,
    ligatures: u16 = 0,
    /// How much may still be done.
    steps: u32 = 500_000,

    /// All of these, in the order in which the font has them.
    pub fn applyAll(m: *Machine, lookups: []Lookup) Error!void {
        std.mem.sort(Lookup, lookups, {}, Lookup.less);
        var i: usize = 0;
        while (i < lookups.len) {
            var l = lookups[i];
            while (i < lookups.len and lookups[i].index == l.index) : (i += 1) {
                l.mask |= lookups[i].mask;
                l.sees_joiners = l.sees_joiners and lookups[i].sees_joiners;
            }
            try m.applyLookup(l);
        }
    }

    const Data = struct { bytes: []const u8, kind: u16 };

    /// Sets the flags, too.
    fn open(m: *Machine, index: u16) TrueType.Error!Data {
        const list = try follow(m.table, 8);
        if (list.len == 0 or index >= try u16At(list, 0)) return error.InvalidFont;
        const bytes = try follow(list, 2 + 2 * @as(usize, index));
        m.flags = try u16At(bytes, 2);
        m.filter = if (m.flags & 0x10 != 0) try u16At(bytes, 6 + 2 * @as(usize, try u16At(bytes, 4))) else 0;
        return .{ .bytes = bytes, .kind = try u16At(bytes, 0) };
    }

    fn applyLookup(m: *Machine, l: Lookup) Error!void {
        const data = m.open(l.index) catch return;
        m.mask = l.mask;
        m.sees_joiners = l.sees_joiners;
        if (!m.places and try m.kindOfLookup(data) == 8) {
            var i = m.glyphs.items.len;
            while (i > 0) {
                i -= 1;
                if (i < m.glyphs.items.len and m.glyphs.items[i].mask & l.mask != 0 and try m.mayUse(i)) _ = try m.applyAt(data, i, 0);
            }
            return;
        }
        var i: usize = 0;
        while (i < m.glyphs.items.len) {
            const next = if (m.glyphs.items[i].mask & l.mask != 0 and try m.mayUse(i)) try m.applyAt(data, i, 0) else null;
            i = if (next) |n| n else i + 1;
        }
    }

    /// Some lookups only say where the real one is, further than 16 bits can tell.
    fn kindOfLookup(m: *Machine, data: Data) TrueType.Error!u16 {
        if (data.kind != @as(u16, if (m.places) 9 else 7)) return data.kind;
        return u16At(try follow(data.bytes, 6), 2);
    }

    /// If lookups of a feature would change these glyphs. For finding out what a font does with
    /// a consonant.
    pub fn wouldChange(m: *Machine, lookups: []const Lookup, glyphs: []const u16) bool {
        for (lookups) |l| if (m.wouldApply(l, glyphs) catch false) return true;
        return false;
    }

    fn wouldApply(m: *Machine, l: Lookup, glyphs: []const u16) Error!bool {
        const data = try m.open(l.index);
        var list: std.ArrayList(Glyph) = .empty;
        defer list.deinit(m.gpa);
        for (glyphs) |id| try list.append(m.gpa, .{ .id = id, .cluster = 0, .kind = m.font.kindOf(id) });
        const kept = m.glyphs;
        defer m.glyphs = kept;
        m.glyphs = &list;
        m.mask = everywhere;
        // All of them have to take part, and nothing else around them.
        const next = try m.applyAt(data, 0, 0) orelse return false;
        return next >= list.items.len;
    }

    /// Returns where to go on if this did something.
    fn applyAt(m: *Machine, data: Data, i: usize, depth: u32) Error!?usize {
        for (0..try u16At(data.bytes, 4)) |k| {
            if (m.steps == 0) return error.InvalidFont;
            m.steps -= 1;
            var sub = try follow(data.bytes, 6 + 2 * k);
            var kind = data.kind;
            if (kind == @as(u16, if (m.places) 9 else 7)) {
                kind = try u16At(sub, 2);
                const offset = try TrueType.int(u32, sub, 4);
                if (offset > sub.len) return error.InvalidFont;
                sub = sub[offset..];
            }
            if (sub.len == 0) continue;
            const next = if (m.places) try m.place(kind, sub, i, depth) else try m.exchange(kind, sub, i, depth);
            if (next) |n| return n;
        }
        return null;
    }

    // Which glyphs count

    fn mayUse(m: *Machine, i: usize) TrueType.Error!bool {
        const g = m.glyphs.items[i];
        switch (g.kind) {
            .base => if (m.flags & 2 != 0) return false,
            .ligature => if (m.flags & 4 != 0) return false,
            .mark => {
                if (m.flags & 8 != 0) return false;
                if (m.flags & 0x10 != 0) {
                    const sets = try follow(m.font.gdef, 12);
                    if (sets.len == 0 or m.filter >= try u16At(sets, 2)) return false;
                    const offset = try TrueType.int(u32, sets, 4 + 4 * @as(usize, m.filter));
                    if (offset > sets.len) return error.InvalidFont;
                    return try covered(sets[offset..], g.id) != null;
                }
                if (m.flags & 0xff00 != 0) return try classOf(try follow(m.font.gdef, 10), g.id) == m.flags >> 8;
            },
            else => {},
        }
        return true;
    }

    const Wanted = union(enum) {
        glyph: u16,
        coverage: []const u8,
        class: struct { u16, []const u8 },
        any,

        fn fits(w: Wanted, glyph: u16) TrueType.Error!bool {
            return switch (w) {
                .glyph => |id| id == glyph,
                .coverage => |table| try covered(table, glyph) != null,
                .class => |c| try classOf(c[1], glyph) == c[0],
                .any => true,
            };
        }
    };

    const Range = enum { input, context };

    /// The next one that counts, forward or backward, if it is what is wanted.
    fn neighbor(m: *Machine, from: usize, forward: bool, wanted: Wanted, range: Range) Error!?usize {
        var i = from;
        while (true) {
            if (m.steps == 0) return error.InvalidFont;
            m.steps -= 1;
            if (forward) {
                i += 1;
                if (i >= m.glyphs.items.len) return null;
            } else {
                if (i == 0) return null;
                i -= 1;
            }
            const g = m.glyphs.items[i];
            if (!try m.mayUse(i)) continue;
            // Joiners are skipped if they are not asked for.
            const optional = g.isIgnorable() and
                (!g.is_non_joiner or m.places or (range == .context and !m.sees_joiners)) and
                (!g.is_joiner or range == .context or !m.sees_joiners);
            const fits = (range == .context or g.mask & m.mask != 0) and try wanted.fits(g.id);
            if (fits and !(optional and wanted == .any)) return i;
            if (!optional) return null;
        }
    }

    const Places = struct {
        at: [64]usize = undefined,
        len: usize = 0,
    };

    /// Glyphs that follow each other, the first of which is known.
    fn input(m: *Machine, i: usize, count: usize, context: anytype) Error!?Places {
        if (count == 0 or count > 64) return null;
        var p: Places = .{ .len = count };
        p.at[0] = i;
        const first = m.glyphs.items[i];
        for (1..count) |k| {
            const at = try m.neighbor(p.at[k - 1], true, try context.wanted(k), .input) orelse return null;
            p.at[k] = at;
            // Marks on different parts of a ligature have nothing to do with each other.
            const g = m.glyphs.items[at];
            if (first.ligature != 0 and first.part != 0) {
                if (first.ligature != g.ligature or first.part != g.part) return null;
            } else if (g.ligature != 0 and g.part != 0 and g.ligature != first.ligature) return null;
        }
        return p;
    }

    /// 16 bits for each glyph.
    const Ids = struct {
        table: []const u8,
        /// Of the second one.
        at: usize,
        classes: ?[]const u8 = null,

        fn wanted(c: Ids, k: usize) TrueType.Error!Wanted {
            const v = try u16At(c.table, c.at + 2 * (k - 1));
            return if (c.classes) |t| .{ .class = .{ v, t } } else .{ .glyph = v };
        }
    };
    const Coverages = struct {
        table: []const u8,
        at: usize,

        fn wanted(c: Coverages, k: usize) TrueType.Error!Wanted {
            return .{ .coverage = try follow(c.table, c.at + 2 * (k - 1)) };
        }
    };

    fn around(m: *Machine, from: usize, forward: bool, count: usize, context: anytype) Error!bool {
        var at = from;
        for (1..count + 1) |k| at = try m.neighbor(at, forward, try context.wanted(k), .context) orelse return false;
        return true;
    }

    // Exchanging

    fn setGlyph(m: *Machine, g: *Glyph, id: u16) void {
        g.id = id;
        g.is_substituted = true;
        if (m.font.hasKinds()) g.kind = m.font.kindOf(id);
    }

    fn exchange(m: *Machine, kind: u16, sub: []const u8, i: usize, depth: u32) Error!?usize {
        const g = &m.glyphs.items[i];
        switch (kind) {
            1 => {
                const n = try covered(try follow(sub, 2), g.id) orelse return null;
                m.setGlyph(g, if (try u16At(sub, 0) == 1) g.id +% try u16At(sub, 4) else if (n < try u16At(sub, 4)) try u16At(sub, 6 + 2 * @as(usize, n)) else return null);
                return i + 1;
            },
            2 => {
                const n = try covered(try follow(sub, 2), g.id) orelse return null;
                if (n >= try u16At(sub, 4)) return null;
                const new = try follow(sub, 6 + 2 * @as(usize, n));
                const count = try u16At(new, 0);
                if (count == 0) {
                    _ = m.glyphs.orderedRemove(i);
                    return i;
                }
                if (m.glyphs.items.len + count > most_glyphs) return error.InvalidFont;
                const old = g.*;
                for (1..count) |_| try m.glyphs.insert(m.gpa, i + 1, old);
                for (m.glyphs.items[i..][0..count], 0..) |*to, k| {
                    m.setGlyph(to, try u16At(new, 2 + 2 * k));
                    if (count == 1) continue;
                    to.is_multiplied = true;
                    if (old.kind != .ligature) {
                        to.ligature = 0;
                        to.parts = 0;
                        to.part = @truncate(k);
                    }
                    if (old.kind == .ligature and !m.font.hasKinds()) to.kind = .base;
                }
                return i + count;
            },
            3 => {
                const n = try covered(try follow(sub, 2), g.id) orelse return null;
                if (n >= try u16At(sub, 4)) return null;
                const set = try follow(sub, 6 + 2 * @as(usize, n));
                if (try u16At(set, 0) == 0) return null;
                m.setGlyph(g, try u16At(set, 2));
                return i + 1;
            },
            4 => {
                const n = try covered(try follow(sub, 2), g.id) orelse return null;
                if (n >= try u16At(sub, 4)) return null;
                const set = try follow(sub, 6 + 2 * @as(usize, n));
                for (0..try u16At(set, 0)) |k| {
                    const l = try follow(set, 2 + 2 * k);
                    const count = try u16At(l, 2);
                    if (count == 1) {
                        m.setGlyph(g, try u16At(l, 0));
                        return i + 1;
                    }
                    const p = try m.input(i, count, Ids{ .table = l, .at = 4 }) orelse continue;
                    return m.join(p, try u16At(l, 0));
                }
                return null;
            },
            5, 6 => return m.inContext(kind == 6, sub, i, depth),
            8 => {
                const n = try covered(try follow(sub, 2), g.id) orelse return null;
                const before = try u16At(sub, 4);
                const after_at = 6 + 2 * @as(usize, before);
                const after = try u16At(sub, after_at);
                if (!try m.around(i, false, before, Coverages{ .table = sub, .at = 6 })) return null;
                if (!try m.around(i, true, after, Coverages{ .table = sub, .at = after_at + 2 })) return null;
                const new_at = after_at + 2 + 2 * @as(usize, after);
                if (n >= try u16At(sub, new_at)) return null;
                m.setGlyph(g, try u16At(sub, new_at + 2 + 2 * @as(usize, n)));
                return i + 1;
            },
            else => return null,
        }
    }

    /// Several glyphs become one. The marks between them remember which part they belong to.
    fn join(m: *Machine, p: Places, id: u16) Error!?usize {
        const list = m.glyphs.items;
        const first = list[p.at[0]];
        var marks = first.kind == .mark;
        var on_base = first.kind == .base;
        var total: u32 = 0;
        for (p.at[0..p.len], 0..) |at, k| {
            total += partsOf(list[at]);
            if (k > 0 and list[at].kind != .mark) {
                marks = false;
                on_base = false;
            }
        }
        const is_ligature = !marks and !on_base;
        if (is_ligature) m.ligatures += 1;
        var last = first.ligature;
        var last_parts = partsOf(first);
        var so_far = last_parts;
        const g = &list[p.at[0]];
        if (is_ligature) {
            g.ligature = m.ligatures;
            g.part = 0;
            g.parts = @intCast(@min(total, 255));
            if (g.kind == .mark or g.kind == .base) g.kind = .ligature;
        }
        g.is_ligated = true;
        g.is_multiplied = false;
        for (list[p.at[0] .. p.at[p.len - 1] + 1]) |c| g.cluster = @min(g.cluster, c.cluster);
        m.setGlyph(g, id);
        if (is_ligature and !m.font.hasKinds()) g.kind = .ligature;
        for (1..p.len) |k| {
            if (is_ligature) for (p.at[k - 1] + 1..p.at[k]) |i| {
                const c = &list[i];
                const part: u32 = if (c.part == 0) last_parts else c.part;
                c.* = onPart(c.*, m.ligatures, so_far - last_parts + @min(part, last_parts));
            };
            last = list[p.at[k]].ligature;
            last_parts = partsOf(list[p.at[k]]);
            so_far += last_parts;
        }
        if (!marks and last != 0) for (list[p.at[p.len - 1] + 1 ..]) |*c| {
            if (c.ligature != last or c.part == 0) break;
            c.* = onPart(c.*, if (is_ligature) m.ligatures else c.ligature, so_far - last_parts + @min(c.part, last_parts));
        };
        var k = p.len;
        while (k > 1) {
            k -= 1;
            _ = m.glyphs.orderedRemove(p.at[k]);
        }
        return p.at[p.len - 1] + 1 - (p.len - 1);
    }

    fn partsOf(g: Glyph) u32 {
        return if (g.kind == .ligature and g.parts > 0) g.parts else 1;
    }

    fn onPart(g: Glyph, ligature: u16, part: u32) Glyph {
        var out = g;
        out.ligature = ligature;
        out.part = @intCast(@min(part, 255));
        out.parts = 0;
        return out;
    }

    // Lookups that use others

    fn inContext(m: *Machine, chained: bool, sub: []const u8, i: usize, depth: u32) Error!?usize {
        const id = m.glyphs.items[i].id;
        switch (try u16At(sub, 0)) {
            1, 2 => |format| {
                const n = try covered(try follow(sub, 2), id) orelse return null;
                var classes: [3]?[]const u8 = @splat(null);
                var set_index: usize = n;
                var sets_at: usize = 4;
                if (format == 2) {
                    // Before, input, after; or only for the input.
                    for (&classes, 0..) |*c, k| c.* = if (chained) try follow(sub, 4 + 2 * k) else try follow(sub, 4);
                    set_index = try classOf(classes[1].?, id);
                    sets_at = if (chained) 10 else 6;
                }
                if (set_index >= try u16At(sub, sets_at)) return null;
                const set = try follow(sub, sets_at + 2 + 2 * set_index);
                if (set.len == 0) return null;
                for (0..try u16At(set, 0)) |k| {
                    const rule = try follow(set, 2 + 2 * k);
                    if (!chained) {
                        const count = try u16At(rule, 0);
                        const p = try m.input(i, count, Ids{ .table = rule, .at = 4, .classes = classes[1] }) orelse continue;
                        return try m.useOthers(p, rule, 4 + 2 * (@as(usize, count) - 1), try u16At(rule, 2), depth);
                    }
                    const before: usize = try u16At(rule, 0);
                    const input_at = 2 + 2 * before;
                    const count: usize = try u16At(rule, input_at);
                    if (count == 0) continue;
                    const after_at = input_at + 2 + 2 * (count - 1);
                    const after: usize = try u16At(rule, after_at);
                    const p = try m.input(i, count, Ids{ .table = rule, .at = input_at + 2, .classes = classes[1] }) orelse continue;
                    if (!try m.around(i, false, before, Ids{ .table = rule, .at = 2, .classes = classes[0] })) continue;
                    if (!try m.around(p.at[p.len - 1], true, after, Ids{ .table = rule, .at = after_at + 2, .classes = classes[2] })) continue;
                    const records = after_at + 2 + 2 * after;
                    return try m.useOthers(p, rule, records + 2, try u16At(rule, records), depth);
                }
                return null;
            },
            3 => {
                if (!chained) {
                    const count: usize = try u16At(sub, 2);
                    if (count == 0 or try covered(try follow(sub, 6), id) == null) return null;
                    const p = try m.input(i, count, Coverages{ .table = sub, .at = 8 }) orelse return null;
                    return try m.useOthers(p, sub, 6 + 2 * count, try u16At(sub, 4), depth);
                }
                const before: usize = try u16At(sub, 2);
                const input_at = 4 + 2 * before;
                const count: usize = try u16At(sub, input_at);
                if (count == 0 or try covered(try follow(sub, input_at + 2), id) == null) return null;
                const after_at = input_at + 2 + 2 * count;
                const after: usize = try u16At(sub, after_at);
                const p = try m.input(i, count, Coverages{ .table = sub, .at = input_at + 4 }) orelse return null;
                if (!try m.around(i, false, before, Coverages{ .table = sub, .at = 4 })) return null;
                if (!try m.around(p.at[p.len - 1], true, after, Coverages{ .table = sub, .at = after_at + 2 })) return null;
                const records = after_at + 2 + 2 * after;
                return try m.useOthers(p, sub, records + 2, try u16At(sub, records), depth);
            },
            else => return null,
        }
    }

    fn useOthers(m: *Machine, found: Places, rule: []const u8, at: usize, count: usize, depth: u32) Error!usize {
        var p = found;
        var end = p.at[p.len - 1] + 1;
        if (depth >= deepest) return end;
        const flags = m.flags;
        const filter = m.filter;
        defer {
            m.flags = flags;
            m.filter = filter;
        }
        for (0..count) |k| {
            const which: usize = try u16At(rule, at + 4 * k);
            if (which >= p.len) continue;
            const from = p.at[which];
            const len = m.glyphs.items.len;
            if (from >= len) continue;
            const data = m.open(try u16At(rule, at + 4 * k + 2)) catch continue;
            if (!try m.mayUse(from)) continue;
            _ = try m.applyAt(data, from, depth + 1) orelse continue;
            const now = m.glyphs.items.len;
            if (now == len) continue;
            // What comes after it has moved.
            if (now > len) {
                const more = now - len;
                end += more;
                if (p.len + more > p.at.len) break;
                std.mem.copyBackwards(usize, p.at[which + 1 + more .. p.len + more], p.at[which + 1 .. p.len]);
                for (0..more) |n| p.at[which + 1 + n] = p.at[which] + 1 + n;
                p.len += more;
                for (p.at[which + 1 + more .. p.len]) |*v| v.* += more;
            } else {
                const less = len - now;
                end -|= less;
                const gone = @min(less, p.len - which - 1);
                std.mem.copyForwards(usize, p.at[which + 1 .. p.len - gone], p.at[which + 1 + gone .. p.len]);
                p.len -= gone;
                for (p.at[which + 1 .. p.len]) |*v| v.* -|= less;
            }
        }
        return @max(end, p.at[0] + 1);
    }

    // Placing

    fn valueSize(format: u16) usize {
        return 2 * @as(usize, @popCount(format & 0xff));
    }

    fn addValue(m: *Machine, table: []const u8, at: usize, format: u16, i: usize) TrueType.Error!void {
        const g = &m.glyphs.items[i];
        var pos = at;
        for (0..4) |bit| {
            if (format >> @intCast(bit) & 1 == 0) continue;
            const v: i32 = try TrueType.int(i16, table, pos);
            pos += 2;
            switch (bit) {
                0 => g.dx +|= v,
                1 => g.dy +|= v,
                2 => g.advance +|= v,
                else => {},
            }
        }
    }

    const Anchor = struct { x: i32, y: i32 };

    fn anchor(table: []const u8) TrueType.Error!Anchor {
        return .{ .x = try TrueType.int(i16, table, 2), .y = try TrueType.int(i16, table, 4) };
    }

    fn place(m: *Machine, kind: u16, sub: []const u8, i: usize, depth: u32) Error!?usize {
        const id = m.glyphs.items[i].id;
        switch (kind) {
            1 => {
                const n: usize = try covered(try follow(sub, 2), id) orelse return null;
                const format = try u16At(sub, 4);
                if (try u16At(sub, 0) == 1) {
                    try m.addValue(sub, 6, format, i);
                } else {
                    if (n >= try u16At(sub, 6)) return null;
                    try m.addValue(sub, 8 + n * valueSize(format), format, i);
                }
                return i + 1;
            },
            2 => {
                const n: usize = try covered(try follow(sub, 2), id) orelse return null;
                const next = try m.neighbor(i, true, .any, .input) orelse return null;
                const second = m.glyphs.items[next].id;
                const formats = [2]u16{ try u16At(sub, 4), try u16At(sub, 6) };
                const sizes = [2]usize{ valueSize(formats[0]), valueSize(formats[1]) };
                const table: []const u8, const at: usize = switch (try u16At(sub, 0)) {
                    1 => pair: {
                        if (n >= try u16At(sub, 8)) return null;
                        const set = try follow(sub, 10 + 2 * n);
                        const size = 2 + sizes[0] + sizes[1];
                        var low: usize = 0;
                        var high: usize = try u16At(set, 0);
                        while (low < high) {
                            const middle = low + (high - low) / 2;
                            const g = try u16At(set, 2 + size * middle);
                            if (g == second) break :pair .{ set, 2 + size * middle + 2 };
                            if (g < second) low = middle + 1 else high = middle;
                        }
                        return null;
                    },
                    2 => .{ sub, at: {
                        const a: usize = try classOf(try follow(sub, 8), id);
                        const b: usize = try classOf(try follow(sub, 10), second);
                        const counts = [2]usize{ try u16At(sub, 12), try u16At(sub, 14) };
                        if (a >= counts[0] or b >= counts[1]) return null;
                        break :at 16 + (a * counts[1] + b) * (sizes[0] + sizes[1]);
                    } },
                    else => return null,
                };
                try m.addValue(table, at, formats[0], i);
                try m.addValue(table, at + sizes[0], formats[1], next);
                return if (formats[1] != 0) next + 1 else next;
            },
            3 => {
                const coverage = try follow(sub, 2);
                const n: usize = try covered(coverage, id) orelse return null;
                const entry = try follow(sub, 6 + 4 * n);
                if (entry.len == 0) return null;
                const last = try m.neighbor(i, false, .any, .context) orelse return null;
                const l: usize = try covered(coverage, m.glyphs.items[last].id) orelse return null;
                const exit = try follow(sub, 6 + 4 * l + 2);
                if (exit.len == 0) return null;
                const from = try anchor(exit);
                const to = try anchor(entry);
                const a = &m.glyphs.items[last];
                const b = &m.glyphs.items[i];
                if (m.rtl) {
                    const d = from.x +| a.dx;
                    a.advance -|= d;
                    a.dx -|= d;
                    b.advance = to.x +| b.dx;
                } else {
                    a.advance = from.x +| a.dx;
                    const d = to.x +| b.dx;
                    b.advance -|= d;
                    b.dx -|= d;
                }
                // The end of the word is on the line, or its start.
                if (m.flags & 1 != 0) {
                    a.beside = @intCast(i);
                    a.dy = to.y - from.y;
                    if (b.beside == @as(u16, @intCast(last))) b.beside = null;
                } else {
                    b.beside = @intCast(last);
                    b.dy = from.y - to.y;
                    if (a.beside == @as(u16, @intCast(i))) a.beside = null;
                }
                return i + 1;
            },
            4, 5, 6 => {
                const n: usize = try covered(try follow(sub, 2), id) orelse return null;
                const g = m.glyphs.items[i];
                const base = (if (kind == 6) try m.markBefore(i) else m.baseBefore(i)) orelse return null;
                const b = m.glyphs.items[base];
                const k: usize = try covered(try follow(sub, 4), b.id) orelse return null;
                const classes: usize = try u16At(sub, 6);
                const marks = try follow(sub, 8);
                if (n >= try u16At(marks, 0)) return null;
                const class: usize = try u16At(marks, 2 + 4 * n);
                if (class >= classes) return null;
                var table = try follow(sub, 10);
                var row = k;
                if (kind == 5) {
                    table = try follow(table, 2 + 2 * k);
                    const parts = try u16At(table, 0);
                    if (parts == 0) return null;
                    row = if (b.ligature != 0 and b.ligature == g.ligature and g.part > 0) @min(parts, g.part) - 1 else parts - 1;
                }
                const there = try follow(table, 2 + 2 * (row * classes + class));
                if (there.len == 0) return null;
                const to = try anchor(there);
                const from = try anchor(try follow(marks, 2 + 4 * n + 2));
                const mark = &m.glyphs.items[i];
                mark.on = @intCast(base);
                mark.dx = to.x - from.x;
                mark.dy = to.y - from.y;
                return i + 1;
            },
            7, 8 => return m.inContext(kind == 8, sub, i, depth),
            else => return null,
        }
    }

    fn baseBefore(m: *Machine, i: usize) ?usize {
        var k = i;
        while (k > 0) {
            k -= 1;
            const g = m.glyphs.items[k];
            if (g.kind == .mark or g.isIgnorable()) continue;
            // Of several that come from one character the first one counts.
            if (g.is_multiplied and g.part > 0 and k > 0) {
                const before = m.glyphs.items[k - 1];
                if (before.is_multiplied and before.kind != .mark and before.ligature == g.ligature and before.part + 1 == g.part) continue;
            }
            return k;
        }
        return null;
    }

    fn markBefore(m: *Machine, i: usize) Error!?usize {
        const flags = m.flags;
        defer m.flags = flags;
        m.flags &= ~@as(u16, 0xe);
        const k = try m.neighbor(i, false, .any, .context) orelse return null;
        const a = m.glyphs.items[i];
        const b = m.glyphs.items[k];
        if (b.kind != .mark) return null;
        const same = if (a.ligature == b.ligature)
            a.ligature == 0 or a.part == b.part
        else
            (a.ligature > 0 and a.part == 0) or (b.ligature > 0 and b.part == 0);
        return if (same) k else null;
    }
};

test "junk tables" {
    const gpa = std.testing.allocator;
    var prng: std.Random.DefaultPrng = .init(3);
    const random = prng.random();
    var bytes: [600]u8 = undefined;
    for (0..20_000) |round| {
        // Small numbers, so that some of it makes sense.
        for (&bytes, 0..) |*b, i| b.* = if (i % 2 == 0) 0 else random.uintLessThan(u8, if (round % 2 == 0) 40 else 255);
        const o: OpenType = .{ .gsub = &bytes, .gpos = &bytes, .gdef = &bytes };
        var list: std.ArrayList(Glyph) = .empty;
        defer list.deinit(gpa);
        for (0..12) |i| try list.append(gpa, .{ .id = random.uintLessThan(u16, 40), .cluster = @intCast(i), .kind = o.kindOf(random.uintLessThan(u16, 40)) });
        var m: Machine = .{ .font = &o, .gpa = gpa, .glyphs = &list, .table = &bytes };
        for ([_]bool{ false, true }) |places| {
            m.places = places;
            var lookups: [6]Lookup = undefined;
            for (&lookups) |*l| l.* = .{ .index = random.uintLessThan(u16, 8), .mask = everywhere };
            m.applyAll(&lookups) catch |err| if (err == error.OutOfMemory) return err;
        }
        try std.testing.expect(list.items.len <= most_glyphs);
    }
}
