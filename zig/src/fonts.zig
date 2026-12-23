// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Finds font files, and turns text into cached glyph bitmaps.

const std = @import("std");
const builtin = @import("builtin");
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
/// Has many symbols; used for characters the chosen font lacks.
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
    codepoint: u21,
    /// In 1/64 pixel.
    size: u20,
    /// Horizontal position within the pixel, in quarters.
    phase: u2,
    font: Font,
    _: u17 = 0,
};

const Face = struct { bytes: []u8, font: TrueType };

pub const Fonts = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    paths: [font_count + 1]?[]u8 = @splat(null),
    faces: [font_count + 1]?Face = @splat(null),
    /// The face to use when another one is missing.
    default_slot: usize = 0,
    glyphs: std.AutoHashMapUnmanaged(Key, Glyph) = .empty,
    raster: Raster = .{},

    /// `extra_dirs` are absolute, and searched along with the system's.
    pub fn init(gpa: std.mem.Allocator, io: std.Io, extra_dirs: []const []const u8) error{ OutOfMemory, NoFontFound }!Fonts {
        var f: Fonts = .{ .gpa = gpa, .io = io };
        errdefer f.deinit();
        var ranks: [font_count + 1]usize = @splat(std.math.maxInt(usize));
        for ([_][]const []const u8{ extra_dirs, system_dirs }) |dirs| {
            for (dirs) |dir| try f.search(dir, &ranks);
        }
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
        f.raster.deinit(f.gpa);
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
            for (candidates, &f.paths, ranks) |names, *slot, *rank| {
                for (names, 0..) |name, i| {
                    if (i >= rank.*) break;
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
        const font = TrueType.init(bytes) catch {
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

    const Found = struct { face: *const TrueType, glyph: u32 };

    fn find(f: *Fonts, font: Font, codepoint: u21) error{OutOfMemory}!Found {
        const main = try f.face(font);
        const glyph = main.glyphIndex(codepoint);
        if (glyph == 0 and try f.load(fallback_slot)) {
            const other = &f.faces[fallback_slot].?.font;
            const replacement = other.glyphIndex(codepoint);
            if (replacement != 0) return .{ .face = other, .glyph = replacement };
        }
        return .{ .face = main, .glyph = glyph };
    }

    pub fn metrics(f: *Fonts, font: Font, size: f32) error{OutOfMemory}!Metrics {
        const v = try f.face(font);
        const scale = size / v.units_per_em;
        return .{ .ascent = @round(v.ascent * scale), .descent = @round(v.descent * scale) };
    }

    pub fn width(f: *Fonts, font: Font, size: f32, text: []const u8) error{OutOfMemory}!f32 {
        var total: f32 = 0;
        var it: Codepoints = .{ .bytes = text };
        while (it.next()) |c| total += try f.advance(font, size, c);
        return total;
    }

    pub fn advance(f: *Fonts, font: Font, size: f32, codepoint: u21) error{OutOfMemory}!f32 {
        if (codepoint < ' ') return 0;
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
        const found = try f.find(font, codepoint);
        const glyph = f.render(found, @as(f32, @floatFromInt(key.size)) / 64, phase) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidFont => Glyph{},
        };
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
        if (right <= left or bottom <= top) return .{};
        // The header of a broken font could claim any size.
        if (right - left > 16384 or bottom - top > 16384) return error.InvalidFont;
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

/// Bytes that are not UTF-8 are taken to be Latin-1.
pub const Codepoints = struct {
    bytes: []const u8,
    pos: usize = 0,

    pub fn next(it: *Codepoints) ?u21 {
        if (it.pos >= it.bytes.len) return null;
        const first = it.bytes[it.pos];
        const len = std.unicode.utf8ByteSequenceLength(first) catch 1;
        if (len > 1 and it.pos + len <= it.bytes.len) {
            if (std.unicode.utf8Decode(it.bytes[it.pos..][0..len])) |c| {
                it.pos += len;
                return c;
            } else |_| {}
        }
        it.pos += 1;
        return first;
    }
};

test "codepoints of good and bad UTF-8" {
    var it: Codepoints = .{ .bytes = "a\u{e9}\xe9b\xe2\x82" };
    for ([_]u21{ 'a', 0xe9, 0xe9, 'b', 0xe2, 0x82 }) |c| try std.testing.expectEqual(c, it.next().?);
    try std.testing.expectEqual(null, it.next());
}
