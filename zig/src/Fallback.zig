// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Finds a font for characters that the usual ones lack, among all that are installed.

const std = @import("std");
const builtin = @import("builtin");
const TrueType = @import("TrueType.zig");
const Fallback = @This();

gpa: std.mem.Allocator,
io: std.Io,
sources: std.ArrayList(Source) = .empty,
sorted: bool = false,
/// What was found for a character. Null if no font has it.
found: std.AutoHashMapUnmanaged(u21, ?u32) = .empty,

const Source = struct {
    path: []u8,
    /// Of the font, in files with several.
    index: u32 = 0,
    rank: u32 = 0,
    /// Null until the file was looked at. Empty if it cannot be used.
    coverage: ?[]TrueType.Range = null,
    bytes: []u8 = &.{},
    font: ?TrueType = null,

    fn has(s: *const Source, c: u21) bool {
        const list = s.coverage orelse return false;
        var low: usize = 0;
        var high = list.len;
        while (low < high) {
            const middle = low + (high - low) / 2;
            if (c < list[middle].first) high = middle else if (c > list[middle].last) low = middle + 1 else return true;
        }
        return false;
    }
};

/// Chinese, Japanese and Korean share characters that look a bit different in each.
pub const Language = enum { japanese, korean, simplified, traditional, other };

/// From names such as ja_JP.UTF-8.
pub fn languageOf(locale: []const u8) Language {
    if (std.mem.startsWith(u8, locale, "ja")) return .japanese;
    if (std.mem.startsWith(u8, locale, "ko")) return .korean;
    if (!std.mem.startsWith(u8, locale, "zh")) return .other;
    for ([_][]const u8{ "TW", "HK", "MO", "Hant" }) |place| if (std.mem.indexOf(u8, locale, place) != null) return .traditional;
    return .simplified;
}

fn systemLanguage() Language {
    if (!builtin.link_libc or builtin.os.tag == .windows) return .other;
    for ([_][:0]const u8{ "LC_ALL", "LC_CTYPE", "LANG" }) |name| {
        const value = std.mem.span(std.c.getenv(name) orelse continue);
        if (value.len > 0) return languageOf(value);
    }
    return .other;
}

/// How the names of good fonts begin, best first. Those for another language come later.
const preferred = [_]struct { []const u8, Language }{
    .{ "NotoSansCJKjp", .japanese },
    .{ "NotoSansCJKkr", .korean },
    .{ "NotoSansCJKsc", .simplified },
    .{ "NotoSansCJKtc", .traditional },
    .{ "NotoSansCJKhk", .traditional },
    .{ "NotoSansCJK", .other },
    .{ "SourceHanSansJP", .japanese },
    .{ "SourceHanSansKR", .korean },
    .{ "SourceHanSansK-", .korean },
    .{ "SourceHanSansCN", .simplified },
    .{ "SourceHanSansSC", .simplified },
    .{ "SourceHanSansTW", .traditional },
    .{ "SourceHanSansTC", .traditional },
    .{ "SourceHanSansHK", .traditional },
    .{ "SourceHanSansHC", .traditional },
    .{ "SourceHanSans", .other },
    .{ "NotoSansJP", .japanese },
    .{ "NotoSansKR", .korean },
    .{ "NotoSansSC", .simplified },
    .{ "NotoSansTC", .traditional },
    .{ "YuGoth", .japanese },
    .{ "meiryo", .japanese },
    .{ "msgothic", .japanese },
    .{ "Hiragino", .japanese },
    .{ "ipaexg", .japanese },
    .{ "ipag", .japanese },
    .{ "TakaoGothic", .japanese },
    .{ "malgun", .korean },
    .{ "AppleSDGothicNeo", .korean },
    .{ "NanumGothic", .korean },
    .{ "msyh", .simplified },
    .{ "PingFang", .simplified },
    .{ "wqy-", .simplified },
    .{ "simsun", .simplified },
    .{ "msjh", .traditional },
    .{ "DejaVuSans", .other },
    .{ "NotoSans", .other },
    .{ "NotoEmoji", .other },
    .{ "segoeui", .other },
    .{ "seguisym", .other },
    .{ "seguiemj", .other },
    .{ "Nirmala", .other },
    .{ "LeelawUI", .other },
    .{ "Arial Unicode", .other },
    .{ "Apple Symbols", .other },
    .{ "DroidSansFallbackFull", .other },
    .{ "DroidSans", .other },
    .{ "FreeSans", .other },
    .{ "FreeSerif", .other },
    .{ "NotoSerif", .other },
};

/// Less is better.
pub fn rankOf(path: []const u8, language: Language) u32 {
    const name = std.fs.path.basename(path);
    var rank: u32 = 200;
    for (preferred, 0..) |p, i| if (std.ascii.startsWithIgnoreCase(name, p[0])) {
        rank = @intCast(i);
        if (language != .other and p[1] != .other and p[1] != language) rank += 100;
        break;
    };
    for ([_][]const u8{ "bold", "italic", "oblique", "light", "thin", "black", "heavy", "medium", "condensed", "expanded" }) |word| {
        if (std.ascii.findIgnoreCase(name, word) != null) rank += 1000;
    }
    for ([_][]const u8{ "mono", "display", "script" }) |word| {
        if (std.ascii.findIgnoreCase(name, word) != null) rank += 40;
    }
    // These have odd things where others have icons.
    if (std.ascii.findIgnoreCase(name, "math") != null) rank += 300;
    // Their pictures are not outlines, but some have those, too.
    if (std.ascii.findIgnoreCase(name, "color") != null) rank += 500;
    return rank;
}

pub fn deinit(f: *Fallback) void {
    for (f.sources.items) |s| {
        f.gpa.free(s.path);
        if (s.coverage) |c| f.gpa.free(c);
        f.gpa.free(s.bytes);
    }
    f.sources.deinit(f.gpa);
    f.found.deinit(f.gpa);
}

/// If it is a font, going by the name. Copies the path.
pub fn add(f: *Fallback, path: []const u8) error{OutOfMemory}!void {
    const extension = std.fs.path.extension(path);
    for ([_][]const u8{ ".ttf", ".otf", ".ttc", ".otc" }) |e| {
        if (std.ascii.eqlIgnoreCase(e, extension)) break;
    } else return;
    const copy = try f.gpa.dupe(u8, path);
    errdefer f.gpa.free(copy);
    try f.sources.append(f.gpa, .{ .path = copy });
}

pub fn sort(f: *Fallback, language: Language) void {
    f.sorted = true;
    for (f.sources.items) |*s| {
        s.rank = rankOf(s.path, language);
        // These have one for each, in this order.
        const name = std.fs.path.basename(s.path);
        if (std.ascii.findIgnoreCase(name, "CJK") != null or std.ascii.startsWithIgnoreCase(name, "SourceHan"))
            s.index = switch (language) {
                .japanese, .other => 0,
                .korean => 1,
                .simplified => 2,
                .traditional => 3,
            };
    }
    std.mem.sort(Source, f.sources.items, {}, struct {
        fn less(_: void, a: Source, b: Source) bool {
            if (a.rank != b.rank) return a.rank < b.rank;
            return std.mem.lessThan(u8, a.path, b.path);
        }
    }.less);
}

pub const Found = struct { face: *const TrueType, glyph: u32 };

/// The result is valid until deinit().
pub fn find(f: *Fallback, c: u21) error{OutOfMemory}!?Found {
    if (!f.sorted) f.sort(systemLanguage());
    if (f.found.get(c)) |known| {
        const face = &f.sources.items[known orelse return null].font.?;
        return .{ .face = face, .glyph = face.glyphIndex(c) };
    }
    try f.found.ensureUnusedCapacity(f.gpa, 1);
    for (f.sources.items, 0..) |*s, i| {
        const face = try f.faceWith(s, &.{c}) orelse continue;
        const glyph = face.glyphIndex(c);
        if (glyph == 0) continue;
        // Blank where there should be something: maybe a picture in colors.
        if (!isSpace(c) and (face.bounds(glyph) catch null) == null) continue;
        f.found.putAssumeCapacity(c, @intCast(i));
        return .{ .face = face, .glyph = glyph };
    }
    f.found.putAssumeCapacity(c, null);
    return null;
}

/// The first font from this number on that has all of these, or null.
pub fn findAll(f: *Fallback, codes: []const u21, from: usize) error{OutOfMemory}!?usize {
    if (!f.sorted) f.sort(systemLanguage());
    next: for (from..f.sources.items.len) |i| {
        const face = try f.faceWith(&f.sources.items[i], codes) orelse continue;
        for (codes) |c| if (face.glyphIndex(c) == 0) continue :next;
        return i;
    }
    return null;
}

/// Loads it if it says that it has all of these.
fn faceWith(f: *Fallback, s: *Source, codes: []const u21) error{OutOfMemory}!?*const TrueType {
    if (s.coverage == null) s.coverage = f.examine(s) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => &.{},
    };
    for (codes) |c| if (!s.has(c)) return null;
    if (s.font == null) f.load(s) catch |err| {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        f.gpa.free(s.coverage.?);
        s.coverage = &.{};
        return null;
    };
    return &s.font.?;
}

fn isSpace(c: u21) bool {
    return switch (c) {
        ' ', 0xa0, 0x1680, 0x2000...0x200a, 0x202f, 0x205f, 0x2800, 0x3000, 0x3164 => true,
        else => false,
    };
}

/// Reads only what is needed to know the characters, as there may be hundreds of files.
fn examine(f: *Fallback, s: *const Source) ![]TrueType.Range {
    const file = try std.Io.Dir.cwd().openFile(f.io, s.path, .{});
    defer file.close(f.io);
    var head: [12 + 4 * 64]u8 = undefined;
    const got = try file.readPositionalAll(f.io, &head, 0);
    const start = try TrueType.startOf(head[0..got], s.index);
    var directory: [12 + 16 * 64]u8 = undefined;
    const list = directory[0..try file.readPositionalAll(f.io, &directory, start)];
    var has_outlines = false;
    var cmap: ?[2]u32 = null;
    for (0..@min(64, try TrueType.int(u16, list, 4))) |i| {
        const record = try TrueType.slice(list, 12 + 16 * i, 16);
        const tag = record[0..4];
        if (std.mem.eql(u8, tag, "glyf") or std.mem.eql(u8, tag, "CFF ")) has_outlines = true;
        if (std.mem.eql(u8, tag, "cmap")) cmap = .{ try TrueType.int(u32, record, 8), try TrueType.int(u32, record, 12) };
    }
    const at, const len = cmap orelse return error.InvalidFont;
    if (!has_outlines or len > 16 << 20) return error.InvalidFont;
    const bytes = try f.gpa.alloc(u8, len);
    defer f.gpa.free(bytes);
    if (try file.readPositionalAll(f.io, bytes, at) != len) return error.InvalidFont;
    return TrueType.coverage(f.gpa, try TrueType.pickCmap(bytes));
}

fn load(f: *Fallback, s: *Source) !void {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(f.io, s.path, f.gpa, .limited(256 << 20));
    errdefer f.gpa.free(bytes);
    s.font = try .init(bytes, s.index);
    s.bytes = bytes;
}
