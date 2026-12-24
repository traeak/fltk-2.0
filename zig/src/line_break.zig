// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Where a line may be divided without a space: between Chinese and Japanese characters, but not
//! before a full stop or after an opening bracket. A small part of the Unicode rules (UAX 14).
//! Korean is only divided at spaces, as its words have them.

const std = @import("std");

/// If a new line may begin with the character at this byte. False next to spaces, as those that
/// wrap text know about them.
pub fn allowed(text: []const u8, at: usize) bool {
    if (at == 0 or text.len <= at) return false;
    if (text[at] < 128 and text[at - 1] < 128) return false;
    const after = decode(text, at) orelse return false;
    if (isMark(after) or never(after)) return false;
    // Marks belong to the character before them.
    var i = at;
    while (true) {
        i = start(text, i) orelse return false;
        const before = decode(text, i) orelse return false;
        if (before == 0x200b) return true;
        // These hold together what is on both sides.
        if (before == 0x200d or never(before)) return false;
        if (isMark(before) and 0 < i) continue;
        return between(before, after);
    }
}

fn between(before: u21, after: u21) bool {
    if (!isIdeograph(before) and !isIdeograph(after)) return false;
    if (before <= ' ' or after <= ' ') return false;
    return !opens(before) and !cannotBegin(after);
}

fn decode(text: []const u8, at: usize) ?u21 {
    const len = std.unicode.utf8ByteSequenceLength(text[at]) catch return null;
    if (text.len - at < len) return null;
    return std.unicode.utf8Decode(text[at..][0..len]) catch null;
}

/// Of the character that ends here.
fn start(text: []const u8, end: usize) ?usize {
    for (1..5) |n| {
        if (end < n) return null;
        if (text[end - n] & 0xc0 != 0x80) return end - n;
    }
    return null;
}

/// No line is divided next to one of these.
fn never(c: u21) bool {
    return switch (c) {
        '"', '\'', 0xa0, 0x202f, 0x2060, 0xfeff => true,
        else => false,
    };
}

fn isMark(c: u21) bool {
    return switch (c) {
        0x300...0x36f, 0x200d, 0x20d0...0x20ff, 0x302a...0x302f, 0x3099, 0x309a, 0xfe00...0xfe0f, 0xfe20...0xfe2f => true,
        // The colors of skins, and variants of ideographs.
        0x1f3fb...0x1f3ff, 0xe0100...0xe01ef => true,
        else => false,
    };
}

fn isIdeograph(c: u21) bool {
    return switch (c) {
        0x2e80...0x30ff, 0x3105...0x312f, 0x3190...0x4dbf, 0x4e00...0xa4cf, 0xf900...0xfaff => true,
        0xfe30...0xfe4f, 0xff01...0xff9f, 0xffe0...0xffe6 => true,
        0x1f300...0x1faff, 0x20000...0x3fffd => true,
        else => false,
    };
}

fn opens(c: u21) bool {
    return switch (c) {
        '(', '[', '{', '$', '#', 0xa3, 0xa5, 0xab, 0x2018, 0x201c, 0x20ac => true,
        0x3008, 0x300a, 0x300c, 0x300e, 0x3010, 0x3014, 0x3016, 0x3018, 0x301a, 0x301d => true,
        0xff04, 0xff08, 0xff3b, 0xff5b, 0xff5f, 0xff62, 0xffe1, 0xffe5 => true,
        else => false,
    };
}

/// Ends of sentences and brackets, what makes the character before it longer, and units.
fn cannotBegin(c: u21) bool {
    return switch (c) {
        '!', ')', ',', '.', '/', ':', ';', '?', ']', '}', '-', '%' => true,
        0xa2, 0xb0, 0xb7, 0xbb, 0x2010...0x2015, 0x2019, 0x201d, 0x2025, 0x2026, 0x2030, 0x2032, 0x2033, 0x203c, 0x2047...0x2049, 0x2103 => true,
        0x3000...0x3002, 0x3005, 0x3009, 0x300b, 0x300d, 0x300f, 0x3011, 0x3015, 0x3017, 0x3019, 0x301b, 0x301c, 0x301e, 0x301f, 0x303b => true,
        // Small kana, and signs for repeating.
        0x3041, 0x3043, 0x3045, 0x3047, 0x3049, 0x3063, 0x3083, 0x3085, 0x3087, 0x308e, 0x3095, 0x3096, 0x309b...0x309e => true,
        0x30a0, 0x30a1, 0x30a3, 0x30a5, 0x30a7, 0x30a9, 0x30c3, 0x30e3, 0x30e5, 0x30e7, 0x30ee, 0x30f5, 0x30f6, 0x30fb...0x30fe, 0x31f0...0x31ff => true,
        0xff01, 0xff05, 0xff09, 0xff0c...0xff0f, 0xff1a, 0xff1b, 0xff1f, 0xff3d, 0xff5d, 0xff5e, 0xff60, 0xff61, 0xff63...0xff65, 0xff67...0xff70, 0xff9e, 0xff9f, 0xffe0 => true,
        else => false,
    };
}

/// The text with a bar wherever a line may be divided.
fn expectBreaks(comptime wanted: []const u8) !void {
    var text: [wanted.len]u8 = undefined;
    var len: usize = 0;
    for (wanted) |c| if (c != '|') {
        text[len] = c;
        len += 1;
    };
    var out: [2 * wanted.len]u8 = undefined;
    var n: usize = 0;
    for (text[0..len], 0..) |c, i| {
        if (allowed(text[0..len], i)) {
            out[n] = '|';
            n += 1;
        }
        out[n] = c;
        n += 1;
    }
    try std.testing.expectEqualStrings(wanted, out[0..n]);
}

test "where lines may be divided" {
    try expectBreaks("plain words, 1.5 (or not)");
    try expectBreaks("caf\u{e9} \u{411}\u{443}\u{43a}\u{432}\u{44b}");
    try expectBreaks("日|本|語|の|テ|キ|ス|ト。|次|の|文");
    try expectBreaks("「日|本」|と|（漢|字）|が|あ|る、|と");
    try expectBreaks("コー|ヒー|が|あっ|た");
    try expectBreaks("人々|は|100|円");
    try expectBreaks("漢 字|a|字 b");
    try expectBreaks("한국어 텍스트");
    // Marks stay with what they change.
    try expectBreaks("か\u{3099}|は|葛\u{e0100}|飾");
    try expectBreaks("😀|👍\u{1f3fd}|👩\u{200d}👧|x");
    try expectBreaks("日\u{2060}本\u{a0}語|x");
    try expectBreaks("漢……|字");
    // Broken text.
    try expectBreaks("漢\xe6\xbc" ++ "a\xff");
}

test "a space without a width" {
    try std.testing.expect(allowed("ab\u{200b}cd", 5));
    try std.testing.expect(!allowed("ab\u{200b}cd", 2));
}
