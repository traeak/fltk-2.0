// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! The two scrollbars of a widget that shows a part of something larger, and
//! which part that is.

const std = @import("std");
const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Scrollbar = @import("Scrollbar.zig");
const Widget = @import("Widget.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const ScrollArea = @This();

const Error = Widget.Error;

pub const Mode = enum {
    /// The content always fits in this direction.
    never,
    /// There is a scrollbar if the content does not fit.
    automatic,
    always,
};

vertical_bar: *Scrollbar,
horizontal_bar: *Scrollbar,
vertical: Mode = .automatic,
horizontal: Mode = .automatic,
/// How much is hidden above and to the left. Change it with scrollTo().
x: i32 = 0,
y: i32 = 0,
/// Where the content is seen.
view: Rectangle = .{},
/// At least as large as the view.
content: Widget.Size = .{ .w = 0, .h = 0 },
/// Parts of a pixel that a smooth wheel has turned.
turned: [2]f64 = .{ 0, 0 },

/// The area must stay where it is. The group lays itself out again when a
/// scrollbar moves.
pub fn init(a: *ScrollArea, group: *Group) Error!void {
    a.* = .{ .vertical_bar = undefined, .horizontal_bar = undefined };
    a.vertical_bar = try .create(.vertical, group, .{});
    a.horizontal_bar = try .create(.horizontal, group, .{});
    for (a.bars()) |bar| {
        bar.slider.number.line_size = 16;
        bar.slider.widget.flags.invisible = true;
        bar.slider.widget.setCallback(barMoved, a);
    }
}

fn bars(a: *const ScrollArea) [2]*Scrollbar {
    return .{ a.vertical_bar, a.horizontal_bar };
}

fn owner(a: *const ScrollArea) *Widget {
    return &a.vertical_bar.slider.widget.parent.?.widget;
}

/// What the arrows and the wheel move by.
pub fn setLine(a: *ScrollArea, pixels: i32) void {
    for (a.bars()) |bar| bar.slider.number.line_size = @floatFromInt(pixels);
}

fn barMoved(_: *Widget, data: ?*anyopaque) void {
    const a: *ScrollArea = @ptrCast(@alignCast(data.?));
    a.scrollTo(@intFromFloat(a.horizontal_bar.value()), @intFromFloat(a.vertical_bar.value()));
}

/// Puts this point of the content at the top left, as far as possible.
pub fn scrollTo(a: *ScrollArea, x: i32, y: i32) void {
    if (x == a.x and y == a.y) return;
    a.x = x;
    a.y = y;
    a.owner().relayout();
}

pub fn scrollBy(a: *ScrollArea, dx: f64, dy: f64) void {
    const right: f64 = @floatFromInt(a.content.w - a.view.w);
    const bottom: f64 = @floatFromInt(a.content.h - a.view.h);
    a.scrollTo(
        @intFromFloat(std.math.clamp(@as(f64, @floatFromInt(a.x)) + dx, 0, @max(0, right))),
        @intFromFloat(std.math.clamp(@as(f64, @floatFromInt(a.y)) + dy, 0, @max(0, bottom))),
    );
}

/// Scrolls no more than needed to show this part of the content.
pub fn reveal(a: *ScrollArea, r: Rectangle) void {
    a.scrollTo(
        @min(@max(a.x, r.right() - a.view.w), r.x),
        @min(@max(a.y, r.bottom() - a.view.h), r.y),
    );
}

/// For the mouse wheel. False at the end, then it is for what is around this.
pub fn turn(a: *ScrollArea, dx: f64, dy: f64) bool {
    const lines = Scrollbar.wheel_lines * a.vertical_bar.slider.number.line();
    var whole: [2]f64 = undefined;
    for (&whole, &a.turned, [_]f64{ dx, dy }) |*pixels, *rest, by| {
        const all = rest.* + by * lines;
        pixels.* = @trunc(all);
        rest.* = all - pixels.*;
    }
    const old = .{ a.x, a.y };
    a.scrollBy(whole[0], whole[1]);
    return a.x != old[0] or a.y != old[1] or (whole[0] == 0 and whole[1] == 0);
}

/// Decides which bars there are and places them. This is for layout() of the
/// widget, which must lay out its children afterwards.
pub fn arrange(a: *ScrollArea, all: Rectangle, size: Widget.Size) void {
    var down = a.vertical == .always;
    var across = a.horizontal == .always;
    // One bar takes room away, such that the other may be needed, too.
    for (0..3) |_| {
        a.view = .init(
            all.x,
            all.y,
            @max(0, all.w - if (down) Scrollbar.thickness else 0),
            @max(0, all.h - if (across) Scrollbar.thickness else 0),
        );
        down = down or (a.vertical == .automatic and size.h > a.view.h);
        across = across or (a.horizontal == .automatic and size.w > a.view.w);
    }
    const v = a.view;
    a.content = .{
        .w = if (a.horizontal == .never) v.w else @max(v.w, size.w),
        .h = if (a.vertical == .never) v.h else @max(v.h, size.h),
    };
    a.x = std.math.clamp(a.x, 0, a.content.w - v.w);
    a.y = std.math.clamp(a.y, 0, a.content.h - v.h);
    a.showBar(a.vertical_bar, down, .init(v.right(), v.y, Scrollbar.thickness, v.h));
    a.showBar(a.horizontal_bar, across, .init(v.x, v.bottom(), v.w, Scrollbar.thickness));
    a.vertical_bar.set(@floatFromInt(a.y), @floatFromInt(v.h), @floatFromInt(a.content.h));
    a.horizontal_bar.set(@floatFromInt(a.x), @floatFromInt(v.w), @floatFromInt(a.content.w));
}

fn showBar(a: *ScrollArea, bar: *Scrollbar, on: bool, place: Rectangle) void {
    const w = &bar.slider.widget;
    if (on) w.resize(place);
    if (on == w.visible()) return;
    w.flags.invisible = !on;
    // Not hide(), because that would start another layout.
    if (!on) {
        app.forget(w);
        _ = w.handle(.hide);
    }
    a.owner().redraw();
}

pub fn send(a: *const ScrollArea, e: Event) bool {
    for (a.bars()) |bar| {
        const w = &bar.slider.widget;
        if (w.visible() and Widget.eventInside(w.rect)) return w.send(e);
    }
    return false;
}

/// Draws the bars where they need it, or everything after the background.
pub fn draw(a: *const ScrollArea, c: *Canvas, all: bool) Error!void {
    const down = &a.vertical_bar.slider.widget;
    const across = &a.horizontal_bar.slider.widget;
    if (all and down.visible() and across.visible()) {
        c.color = a.owner().style.get(.button_color);
        c.fillRect(.init(down.rect.x, across.rect.y, down.rect.w, across.rect.h));
    }
    for ([_]*Widget{ down, across }) |w| {
        if (all) w.damage = .{ .all = true, .expose = true };
        if (w.damage.any()) try Group.drawChild(w, c);
    }
}
