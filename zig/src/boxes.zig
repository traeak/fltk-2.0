// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! The built in boxes. Use them in a style as &boxes.up.symbol.

const std = @import("std");
const Canvas = @import("Canvas.zig");
const Symbol = @import("Symbol.zig");
const Style = @import("Style.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Insets = @import("geometry.zig").Insets;
const Flags = @import("flags.zig").Flags;
const Color = @import("color.zig").Color;

const Error = Canvas.Error;

pub const Plain = struct { symbol: Symbol };

pub const none: Plain = .{ .symbol = .{ .vtable = &.{ .draw = drawNothing } } };
pub const flat: Plain = .{ .symbol = .{ .vtable = &.{ .draw = drawFlat }, .fills_rectangle = true } };
/// Only a line around the widget.
pub const border_frame: Plain = .{ .symbol = .{ .vtable = &.{ .draw = drawBorder }, .insets = .all(1) } };

pub const down: Frame = .init(.all(2), "WWNNRRAA", null);
/// What `up` looks like while it is pushed.
const pushed: Frame = .init(.{ .left = 2, .top = 2, .right = 1, .bottom = 1 }, "2NNWWAA", null);
pub const up: Frame = .init(.{ .left = 1, .top = 1, .right = 2, .bottom = 2 }, "AAWWNN", &pushed.symbol);
pub const thin_down: Frame = .init(.all(1), "WWII", null);
pub const thin_up: Frame = .init(.all(1), "IIWW", &thin_down.symbol);
pub const engraved: Frame = .init(.all(2), "2IIWWWWII", &down.symbol);
pub const embossed: Frame = .init(.all(2), "IIWWWWII", &down.symbol);
pub const border: Frame = .init(.all(1), "KKLL", &down.symbol);

/// Nothing, until the mouse points at the widget.
pub const highlight_up: Highlight = .{ .on = &thin_up.symbol };
pub const highlight_down: Highlight = .{ .on = &thin_down.symbol };

pub const round_down: Frame = .variant(.all(2), "WWMMPPAA", null, &.{ .draw = drawRound, .inset = Frame.inset }, false);
pub const round_up: Frame = .variant(.all(2), "AAWWMMTT", &round_down.symbol, &.{ .draw = drawRound, .inset = Frame.inset }, false);
pub const plastic_down: Frame = .variant(.all(2), "STUVWWWVT", null, &.{ .draw = drawPlastic, .inset = Frame.inset }, true);
pub const plastic_up: Frame = .variant(.all(2), "TXSPPQQRSSTTUVS", &plastic_down.symbol, &.{ .draw = drawPlastic, .inset = Frame.inset }, true);

/// An ellipse with a thin line around it, for dials and clocks.
pub const oval: Plain = .{ .symbol = .{ .vtable = &.{ .draw = drawOval, .overlay = focusOval }, .insets = .all(1) } };

fn drawNothing(_: *const Symbol, _: *Canvas, _: Rectangle) Error!void {}

fn drawFlat(_: *const Symbol, c: *Canvas, r: Rectangle) Error!void {
    if (!c.flags.invisible) fillWith(c, c.background, r);
}

fn drawBorder(_: *const Symbol, c: *Canvas, r: Rectangle) Error!void {
    c.strokeRect(r);
}

fn traceOval(c: *Canvas, r: Rectangle, inside: f32) Error!void {
    const w: f32 = @floatFromInt(r.w);
    const h: f32 = @floatFromInt(r.h);
    try c.addArc(@as(f32, @floatFromInt(r.x)) + inside, @as(f32, @floatFromInt(r.y)) + inside, w - 2 * inside, h - 2 * inside, 0, 360);
}

fn drawOval(_: *const Symbol, c: *Canvas, r: Rectangle) Error!void {
    if (r.w < 2 or r.h < 2) return;
    const saved = c.color;
    defer c.color = saved;
    if (!c.flags.invisible) {
        c.color = c.background;
        try traceOval(c, r, 0.5);
        try c.fillPath();
    }
    c.color = if (c.flags.inactive_r) .gray50 else .black;
    try traceOval(c, r, 0.5);
    try c.strokePath();
}

fn focusOval(_: *const Symbol, c: *Canvas, r: Rectangle) Error!void {
    if (!c.flags.focused or r.w < 9 or r.h < 9) return;
    const saved = c.color;
    defer c.color = saved;
    c.color = c.color.lerp(c.background, 0.5);
    try traceOval(c, r, 2.5);
    try c.strokePath();
}

fn fillWith(c: *Canvas, color: Color, r: Rectangle) void {
    const saved = c.color;
    defer c.color = saved;
    c.color = color;
    c.fillRect(r);
}

pub const Frame = struct {
    symbol: Symbol,
    /// Gray levels from 'A' (black) to 'X' (white) of the lines around the
    /// box from the outside in: bottom, right, top, left and so on. After a
    /// '2' the order is top, left, bottom, right.
    pattern: []const u8,
    /// Drawn instead while the widget is pushed or on.
    down: ?*const Symbol,

    pub fn init(insets: Insets, pattern: []const u8, down_box: ?*const Symbol) Frame {
        return .variant(insets, pattern, down_box, &.{ .draw = Frame.draw, .inset = Frame.inset }, true);
    }

    fn variant(insets: Insets, pattern: []const u8, down_box: ?*const Symbol, vtable: *const Symbol.VTable, fills: bool) Frame {
        return .{
            .symbol = .{ .vtable = vtable, .insets = insets, .fills_rectangle = fills },
            .pattern = pattern,
            .down = down_box,
        };
    }

    fn from(s: *const Symbol) *const Frame {
        return @alignCast(@fieldParentPtr("symbol", s));
    }

    fn downFor(f: *const Frame, flags: Flags) ?*const Symbol {
        return if (flags.pushed or flags.state) f.down else null;
    }

    fn inset(s: *const Symbol, flags: Flags, r: Rectangle) Rectangle {
        if (from(s).downFor(flags)) |d| return d.inset(flags, r);
        return s.insets.apply(r);
    }

    fn draw(s: *const Symbol, c: *Canvas, r: Rectangle) Error!void {
        const f = from(s);
        if (f.downFor(c.flags)) |d| return d.draw(c, r);
        const saved = c.color;
        defer c.color = saved;
        var buffer: [32]u8 = undefined;
        drawFrame(c, f.levels(c, &buffer), r);
        if (!c.flags.invisible) fillWith(c, c.background, s.insets.apply(r));
    }

    /// The pattern, with less contrast if the widget is inactive.
    fn levels(f: *const Frame, c: *const Canvas, buffer: *[32]u8) []const u8 {
        if (!c.flags.inactive_r or !Style.draw_boxes_inactive) return f.pattern;
        const out = buffer[0..f.pattern.len];
        for (f.pattern, out) |level, *o| o.* = if (level == '2') level else 'M' + (level - 'A') / 3;
        return out;
    }
};

pub fn drawFrame(c: *Canvas, pattern: []const u8, area: Rectangle) void {
    const Edge = enum { bottom, right, top, left };
    const swapped = pattern.len > 0 and pattern[0] == '2';
    const order: [4]Edge = if (swapped) .{ .top, .left, .bottom, .right } else .{ .bottom, .right, .top, .left };
    var r = area;
    for (pattern[@intFromBool(swapped)..], 0..) |level, i| {
        if (r.isEmpty()) return;
        c.color = .frame(level);
        switch (order[i % 4]) {
            .bottom => {
                c.fillRect(.init(r.x, r.bottom() - 1, r.w, 1));
                r.h -= 1;
            },
            .right => {
                c.fillRect(.init(r.right() - 1, r.y, 1, r.h));
                r.w -= 1;
            },
            .top => {
                c.fillRect(.init(r.x, r.y, r.w, 1));
                r.setTop(r.y + 1);
            },
            .left => {
                c.fillRect(.init(r.x, r.y, 1, r.h));
                r.setLeft(r.x + 1);
            },
        }
    }
}

pub const Highlight = struct {
    symbol: Symbol = .{ .vtable = &.{ .draw = Highlight.draw }, .insets = .all(1) },
    on: *const Symbol,

    fn draw(s: *const Symbol, c: *Canvas, r: Rectangle) Error!void {
        const h: *const Highlight = @alignCast(@fieldParentPtr("symbol", s));
        if (c.flags.highlight or c.flags.state or c.flags.pushed) try h.on.draw(c, r);
    }
};

const Half = enum { upper_left, lower_right, both };

/// Traces a box whose short sides are half circles.
fn lozenge(c: *Canvas, half: Half, r: Rectangle, offset: f32) Error!void {
    const x = @as(f32, @floatFromInt(r.x)) + offset;
    const y = @as(f32, @floatFromInt(r.y)) + offset;
    const w = @as(f32, @floatFromInt(r.w)) - 2 * offset;
    const h = @as(f32, @floatFromInt(r.h)) - 2 * offset;
    const d = @min(w, h);
    const x1 = x + w - d;
    const y1 = y + h - d;
    const turn: f32 = if (w <= h) 180 else 90;
    switch (half) {
        .upper_left => {
            try c.addArc(x1, y, d, d, 45, turn);
            try c.addArc(x, y1, d, d, turn, 225);
        },
        .lower_right => {
            try c.addArc(x, y1, d, d, 225, turn + 180);
            try c.addArc(x1, y, d, d, turn + 180, 405);
        },
        .both => {
            try c.addArc(x1, y, d, d, turn - 180, turn);
            try c.addArc(x, y1, d, d, turn, turn + 180);
        },
    }
}

fn drawRound(s: *const Symbol, c: *Canvas, area: Rectangle) Error!void {
    const f = Frame.from(s);
    if (f.downFor(c.flags)) |d| return d.draw(c, area);
    if (area.w < 2 or area.h < 2) return;
    const saved_color = c.color;
    const saved_width = c.line_width;
    defer {
        c.color = saved_color;
        c.line_width = saved_width;
    }
    if (!c.flags.invisible) {
        c.color = c.background;
        try lozenge(c, .both, area, 0.5);
        try c.fillPath();
    }
    c.line_width = 1;
    var buffer: [32]u8 = undefined;
    const levels = f.levels(c, &buffer);
    var r = area;
    var i: usize = 0;
    while (i + 4 <= levels.len and r.w > 1 and r.h > 1) : (i += 4) {
        c.color = .frame(levels[i + 2]);
        try lozenge(c, .upper_left, r, 0.5);
        try c.strokePath();
        c.color = .frame(levels[i]);
        try lozenge(c, .lower_right, r, 0.5);
        try c.strokePath();
        r = r.inset(1);
    }
}

fn drawPlastic(s: *const Symbol, c: *Canvas, r: Rectangle) Error!void {
    const f = Frame.from(s);
    if (f.downFor(c.flags)) |d| return d.draw(c, r);
    const saved = c.color;
    defer c.color = saved;
    var buffer: [32]u8 = undefined;
    const levels = f.levels(c, &buffer);
    // The bands do not get narrower than two pixels.
    try c.pushClip(r);
    defer c.popClip();
    const last = levels.len - 1;
    const half = last / 2;
    // Shaded across the shorter side.
    const wide = r.h < r.w * 2;
    const depth = if (wide) r.h else r.w;
    const step: usize = if (last >= depth) 2 else 1;
    var i: i32 = 0;
    while (@as(usize, @intCast(i)) * step < half) : (i += 1) {
        const n: usize = @intCast(i);
        plasticLine(c, r, wide, i, 1, levels[n]);
        plasticLine(c, r, wide, depth - 1 - i, 1, levels[last - n]);
    }
    plasticLine(c, r, wide, i, depth - 2 * i, levels[half]);
}

/// A band across the box, with slightly darker ends.
fn plasticLine(c: *Canvas, r: Rectangle, wide: bool, at: i32, thickness: i32, level: u8) void {
    const ends = [_]struct { i32, i32, u8 }{
        .{ 0, 1, level - 2 },
        .{ 1, (if (wide) r.w else r.h) - 2, level },
        .{ (if (wide) r.w else r.h) - 1, 1, level - 2 },
    };
    for (ends) |e| {
        c.color = Color.frame(e[2]).lerp(c.background, 0.25);
        c.fillRect(if (wide) .init(r.x + e[0], r.y + at, e[1], thickness) else .init(r.x + at, r.y + e[0], thickness, e[1]));
    }
}
