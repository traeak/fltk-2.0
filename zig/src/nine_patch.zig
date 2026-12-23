// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Boxes made from an image that grows without distorting its corners.
//!
//! The image format is that of zninepatch: a one pixel border around the
//! picture says what each row and column does. Border pixels with the color
//! of the top left corner mark parts that keep their size, the color of the
//! top right corner marks tiles, and any other color marks parts that stretch.
//!
//! A run of tile pixels is one repeat of a pattern. If something in the same
//! direction stretches then that gets all of the room and tiles are shown
//! once. Otherwise they repeat, and the last one is cut off where it ends. An
//! image that is all tile makes a plain repeated background.

const std = @import("std");
const scaler = @import("nine_patch_scale.zig");
const png = @import("png.zig");
const Canvas = @import("Canvas.zig");
const Symbol = @import("Symbol.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Insets = @import("geometry.zig").Insets;
const Flags = @import("flags.zig").Flags;

pub const Error = png.Error || error{InvalidNinePatch};

pub const NinePatch = struct {
    gpa: std.mem.Allocator,
    rgba: []u8,
    size: scaler.WideHigh,
    /// Where the contents of the widget go. Starts out as the parts of fixed
    /// size at the edges of the image.
    insets: Insets,
    is_opaque: bool,
    /// Pixels of the picture per unit, see setDensity().
    density: f32 = 1,
    /// Widgets are redrawn far more often than resized.
    cache: [8]Cached = @splat(.{}),
    next: usize = 0,

    const Cached = struct { w: u32 = 0, h: u32 = 0, rgba: []u8 = &.{} };

    pub fn initPng(gpa: std.mem.Allocator, bytes: []const u8) Error!NinePatch {
        const image = try png.decode(gpa, bytes);
        defer image.deinit(gpa);
        return .init(gpa, image.rgba, image.width, image.height);
    }

    /// Copies the pixels: four bytes each, alpha not premultiplied. The size
    /// includes the border.
    pub fn init(gpa: std.mem.Allocator, rgba: []const u8, width: u32, height: u32) Error!NinePatch {
        std.debug.assert(rgba.len == @as(usize, width) * height * 4);
        const size: scaler.WideHigh = .init(width, height);
        const pieces = try scaler.parseAll(gpa, rgba, size);
        defer gpa.free(pieces.h_pieces);
        defer gpa.free(pieces.v_pieces);
        var is_opaque = true;
        for (1..height - 1) |y| {
            for (1..width - 1) |x| {
                if (rgba[(y * width + x) * 4 + 3] != 255) is_opaque = false;
            }
        }
        return .{
            .gpa = gpa,
            .rgba = try gpa.dupe(u8, rgba),
            .size = size,
            .insets = .{
                .left = fixedLength(pieces.h_pieces, 0),
                .right = fixedLength(pieces.h_pieces, pieces.h_pieces.len - 1),
                .top = fixedLength(pieces.v_pieces, 0),
                .bottom = fixedLength(pieces.v_pieces, pieces.v_pieces.len - 1),
            },
            .is_opaque = is_opaque,
        };
    }

    fn fixedLength(pieces: []const scaler.Piece, i: usize) i32 {
        // A single piece is all there is, not an edge.
        if (pieces.len < 2 or pieces[i].kind != .fixed) return 0;
        return @intCast(pieces[i].len_px);
    }

    /// For a picture that was drawn larger, such as 2 if a screen with twice as many
    /// pixels should show each of them. Its fixed parts become that much smaller. Before
    /// making a box from it.
    pub fn setDensity(n: *NinePatch, density: f32) void {
        const change = n.density / density;
        inline for (.{ "left", "right", "top", "bottom" }) |side| {
            const v = &@field(n.insets, side);
            v.* = @intFromFloat(@round(@as(f32, @floatFromInt(v.*)) * change));
        }
        n.density = density;
    }

    pub fn deinit(n: *NinePatch) void {
        for (n.cache) |c| n.gpa.free(c.rgba);
        n.gpa.free(n.rgba);
        n.* = undefined;
    }

    pub fn draw(n: *NinePatch, c: *Canvas, r: Rectangle) Canvas.Error!void {
        if (r.isEmpty() or !c.isVisible(r)) return;
        const w = n.pixels(r.w);
        c.drawImageIn(try n.scaled(w, n.pixels(r.h)), w, r);
    }

    fn pixels(n: *const NinePatch, units: i32) u32 {
        return @max(1, @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(units)) * n.density))));
    }

    fn scaled(n: *NinePatch, w: u32, h: u32) error{OutOfMemory}![]const u8 {
        for (n.cache) |c| if (c.w == w and c.h == h) return c.rgba;
        const image = scaler.scale(n.gpa, n.rgba, n.size, .init(w, h)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidNinePatch => unreachable, // checked by init
        };
        // The scaler returns another size if the box is smaller than the
        // image or there is nothing to stretch.
        const rgba = if (image.size.wide == w and image.size.high == h) image.px else fit: {
            defer n.gpa.free(image.px);
            break :fit try resample(n.gpa, image, w, h);
        };
        const slot = &n.cache[n.next];
        n.gpa.free(slot.rgba);
        slot.* = .{ .w = w, .h = h, .rgba = rgba };
        n.next = (n.next + 1) % n.cache.len;
        return rgba;
    }
};

/// Averages the source pixels below each destination pixel, weighted by alpha.
fn resample(gpa: std.mem.Allocator, src: scaler.Image, w: u32, h: u32) error{OutOfMemory}![]u8 {
    const out = try gpa.alloc(u8, @as(usize, w) * h * 4);
    for (0..h) |y| {
        const y0 = y * src.size.high / h;
        const y1 = @max(y0 + 1, (y + 1) * src.size.high / h);
        for (0..w) |x| {
            const x0 = x * src.size.wide / w;
            const x1 = @max(x0 + 1, (x + 1) * src.size.wide / w);
            var color: [3]u64 = @splat(0);
            var alpha: u64 = 0;
            for (y0..y1) |sy| {
                for (x0..x1) |sx| {
                    const p = src.px[(sy * src.size.wide + sx) * 4 ..][0..4];
                    for (&color, p[0..3]) |*sum, v| sum.* += @as(u64, v) * p[3];
                    alpha += p[3];
                }
            }
            const o = out[(y * w + x) * 4 ..][0..4];
            for (o[0..3], color) |*v, sum| v.* = if (alpha == 0) 0 else @intCast(sum / alpha);
            o[3] = @intCast(alpha / ((y1 - y0) * (x1 - x0)));
        }
    }
    return out;
}

/// Use it in a style as &box.symbol. The images must outlive the box.
pub const NinePatchBox = struct {
    symbol: Symbol,
    normal: *NinePatch,
    /// The others are used in place of `normal` while they apply.
    pushed: ?*NinePatch = null,
    highlight: ?*NinePatch = null,
    inactive: ?*NinePatch = null,
    /// Drawn on top, instead of the dotted line.
    focus: ?*NinePatch = null,

    pub const Images = struct {
        normal: *NinePatch,
        pushed: ?*NinePatch = null,
        highlight: ?*NinePatch = null,
        inactive: ?*NinePatch = null,
        focus: ?*NinePatch = null,
    };

    pub fn init(images: Images) NinePatchBox {
        var fills = images.normal.is_opaque;
        for ([_]?*NinePatch{ images.pushed, images.highlight, images.inactive }) |image|
            if (image) |i| {
                fills = fills and i.is_opaque;
            };
        return .{
            .symbol = .{
                .vtable = &.{ .draw = NinePatchBox.draw, .inset = NinePatchBox.inset, .overlay = NinePatchBox.overlay },
                .insets = images.normal.insets,
                .fills_rectangle = fills,
            },
            .normal = images.normal,
            .pushed = images.pushed,
            .highlight = images.highlight,
            .inactive = images.inactive,
            .focus = images.focus,
        };
    }

    fn from(s: *const Symbol) *const NinePatchBox {
        return @alignCast(@fieldParentPtr("symbol", s));
    }

    fn imageFor(b: *const NinePatchBox, flags: Flags) *NinePatch {
        const special = if (flags.inactive_r)
            b.inactive
        else if (flags.pushed or flags.state)
            b.pushed
        else if (flags.highlight)
            b.highlight
        else
            null;
        return special orelse b.normal;
    }

    fn inset(s: *const Symbol, flags: Flags, r: Rectangle) Rectangle {
        return from(s).imageFor(flags).insets.apply(r);
    }

    fn draw(s: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
        const image = from(s).imageFor(c.flags);
        if (!c.flags.invisible) return image.draw(c, r);
        const in = image.insets.apply(r);
        const edges = [_]Rectangle{
            .init(r.x, r.y, r.w, in.y - r.y),
            .init(r.x, in.bottom(), r.w, r.bottom() - in.bottom()),
            .init(r.x, in.y, in.x - r.x, in.h),
            .init(in.right(), in.y, r.right() - in.right(), in.h),
        };
        for (edges) |edge| {
            try c.pushClip(edge);
            defer c.popClip();
            try image.draw(c, r);
        }
    }

    fn overlay(s: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
        if (!c.flags.focused) return;
        const image = from(s).focus orelse return Symbol.drawFocus(s, c, r);
        try image.draw(c, r);
    }
};
