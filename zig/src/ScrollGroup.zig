// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows a part of something larger, with scrollbars. Put widgets into
//! "content", which may have a layout like any group.

const std = @import("std");
const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Scrollbar = @import("Scrollbar.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const ScrollGroup = @This();

const Error = Widget.Error;

pub const Mode = enum {
    /// The content always fits in this direction. If it has a layout, that
    /// gets just the room there is.
    never,
    /// There is a scrollbar if the content does not fit.
    automatic,
    always,
};

/// As much of the content is shown if there is no reason for another size.
/// To change it for one group set "wanted" of its widget.
pub var default_view: Widget.Size = .{ .w = 300, .h = 150 };

group: Group,
content: *Group,
vertical_bar: *Scrollbar,
horizontal_bar: *Scrollbar,
vertical: Mode = .automatic,
horizontal: Mode = .automatic,
/// How much is hidden above and to the left. Change it with scrollTo().
x: i32 = 0,
y: i32 = 0,
/// Parts of a pixel that a smooth wheel has turned.
turned: [2]f64 = .{ 0, 0 },
/// Where the content is seen.
view: Rectangle = .{},

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .layout = layout, .destroy = destroy };

pub fn create(parent: *Group, rect: Rectangle, label: []const u8) Error!*ScrollGroup {
    const s = try app.gpa.create(ScrollGroup);
    s.* = .{ .group = .init(&vtable, rect, label), .content = undefined, .vertical_bar = undefined, .horizontal_bar = undefined };
    errdefer s.group.widget.destroy();
    s.content = try .create(&s.group, .{}, "");
    s.content.resizable = .none;
    s.vertical_bar = try .create(.vertical, &s.group, .{});
    s.horizontal_bar = try .create(.horizontal, &s.group, .{});
    for ([_]*Scrollbar{ s.vertical_bar, s.horizontal_bar }) |bar| {
        bar.slider.number.line_size = 16;
        bar.slider.widget.flags.invisible = true;
        bar.slider.widget.setCallback(barMoved, s);
    }
    try parent.add(&s.group.widget);
    return s;
}

fn from(w: *Widget) *ScrollGroup {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const s = from(w);
    s.group.deinit();
    app.gpa.destroy(s);
}

fn barMoved(_: *Widget, data: ?*anyopaque) void {
    const s: *ScrollGroup = @ptrCast(@alignCast(data.?));
    s.scrollTo(@intFromFloat(s.horizontal_bar.value()), @intFromFloat(s.vertical_bar.value()));
}

/// Puts this point of the content at the top left, as far as possible.
pub fn scrollTo(s: *ScrollGroup, x: i32, y: i32) void {
    if (x == s.x and y == s.y) return;
    s.x = x;
    s.y = y;
    s.group.widget.relayout();
}

/// Scrolls no more than needed to show a widget that is in the content. This
/// does not happen by itself when the focus moves.
pub fn reveal(s: *ScrollGroup, w: *Widget) Error!void {
    // It may have been added just now.
    if (s.group.widget.layout_damage.any()) try s.group.widget.layout();
    var r = w.rect;
    var parent = w.parent;
    while (parent) |p| : (parent = p.widget.parent) {
        if (p == s.content) break;
        r = r.moved(p.widget.rect.x, p.widget.rect.y);
    } else return;
    s.scrollTo(
        @min(@max(s.x, r.right() - s.view.w), r.x),
        @min(@max(s.y, r.bottom() - s.view.h), r.y),
    );
}

/// Without a layout, as large as it takes to show all the children.
fn contentSize(s: *const ScrollGroup) Error!Widget.Size {
    const g = s.content;
    if (g.kept_layout != null) return g.widget.measure();
    var size: Widget.Size = .{ .w = 0, .h = 0 };
    for (g.children.items) |child| if (child.visible()) {
        size.w = @max(size.w, child.rect.right());
        size.h = @max(size.h, child.rect.bottom());
    };
    return .{ .w = g.widget.wanted.w orelse size.w, .h = g.widget.wanted.h orelse size.h };
}

fn measure(w: *const Widget) Error!Widget.Size {
    const s = from(@constCast(w));
    const content = try s.contentSize();
    const inside = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    var out: Widget.Size = .{ .w = 1000 - inside.w, .h = 1000 - inside.h };
    out.w += if (s.horizontal == .never) content.w else @min(content.w, default_view.w);
    out.h += if (s.vertical == .never) content.h else @min(content.h, default_view.h);
    // Those that may be needed count, so that showing one takes no room away.
    if (s.vertical == .always or s.vertical == .automatic and content.h > default_view.h) out.w += Scrollbar.thickness;
    if (s.horizontal == .always or s.horizontal == .automatic and content.w > default_view.w) out.h += Scrollbar.thickness;
    return out;
}

fn layout(w: *Widget) Error!void {
    const s = from(w);
    try Widget.layoutDefault(w);
    const size = try s.contentSize();
    const all = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));

    var down = s.vertical == .always or (s.vertical == .automatic and size.h > all.h);
    var across = s.horizontal == .always;
    s.view = all;
    // One bar takes room away, such that the other may be needed, too.
    for (0..2) |_| {
        s.view = .init(all.x, all.y, @max(0, all.w - if (down) Scrollbar.thickness else 0), @max(0, all.h - if (across) Scrollbar.thickness else 0));
        across = across or (s.horizontal == .automatic and size.w > s.view.w);
        down = down or (s.vertical == .automatic and size.h > s.view.h);
    }
    s.view = .init(all.x, all.y, @max(0, all.w - if (down) Scrollbar.thickness else 0), @max(0, all.h - if (across) Scrollbar.thickness else 0));

    const v = s.view;
    const width = if (s.horizontal == .never) v.w else @max(v.w, size.w);
    const height = if (s.vertical == .never) v.h else @max(v.h, size.h);
    s.x = std.math.clamp(s.x, 0, width - v.w);
    s.y = std.math.clamp(s.y, 0, height - v.h);
    const place: Rectangle = .init(v.x - s.x, v.y - s.y, width, height);
    if (!place.eql(s.content.widget.rect)) w.redraw();
    s.content.widget.resize(place);
    s.showBar(s.vertical_bar, down, .init(v.right(), v.y, Scrollbar.thickness, v.h));
    s.showBar(s.horizontal_bar, across, .init(v.x, v.bottom(), v.w, Scrollbar.thickness));
    s.vertical_bar.set(@floatFromInt(s.y), @floatFromInt(v.h), @floatFromInt(height));
    s.horizontal_bar.set(@floatFromInt(s.x), @floatFromInt(v.w), @floatFromInt(width));
    for (s.group.children.items) |child| {
        if (!child.layout_damage.any()) continue;
        try child.layout();
        child.layout_damage = .{};
    }
}

fn showBar(s: *ScrollGroup, bar: *Scrollbar, on: bool, place: Rectangle) void {
    const w = &bar.slider.widget;
    if (on) w.resize(place);
    if (on == w.visible()) return;
    w.flags.invisible = !on;
    // Not hide(), because that would start another layout.
    if (!on) {
        app.forget(w);
        _ = w.handle(.hide);
    }
    s.group.widget.redraw();
}

fn handle(w: *Widget, e: Event) bool {
    const s = from(w);
    switch (e) {
        .push, .enter, .move, .mouse_wheel => {
            // What is cut off cannot be clicked.
            const on_content = Widget.eventInside(s.view);
            const used = if (on_content) s.content.widget.send(e) else for ([_]*Scrollbar{ s.vertical_bar, s.horizontal_bar }) |bar| {
                const b = &bar.slider.widget;
                if (b.visible() and Widget.eventInside(b.rect) and b.send(e)) break true;
            } else false;
            if (used) return true;
            if (e != .mouse_wheel) return Widget.handleDefault(w, e);
            return s.turn(app.current.dx, app.current.dy);
        },
        .shortcut => {
            if (Group.handleWidget(w, e)) return true;
            if (!w.reallyVisible()) return false;
            const bar = if (s.vertical_bar.slider.widget.visible()) s.vertical_bar else s.horizontal_bar;
            const line = bar.slider.number.line();
            const m = app.current.modifiers;
            if (m.ctrl or m.alt or m.meta or m.shift) return false;
            const old = .{ s.x, s.y };
            switch (app.current.key) {
                .left => s.scrollBy(-line, 0),
                .right => s.scrollBy(line, 0),
                .up => s.scrollBy(0, -line),
                .down => s.scrollBy(0, line),
                .page_up => s.scrollBy(0, -s.vertical_bar.page()),
                .page_down => s.scrollBy(0, s.vertical_bar.page()),
                .home => s.scrollTo(s.x, 0),
                .end => s.scrollBy(0, s.vertical_bar.total),
                else => return false,
            }
            return s.x != old[0] or s.y != old[1];
        },
        else => return Group.handleWidget(w, e),
    }
}

/// False at the end, then the wheel is for what is around this.
fn turn(s: *ScrollGroup, dx: f64, dy: f64) bool {
    const lines = Scrollbar.wheel_lines * s.vertical_bar.slider.number.line();
    var whole: [2]f64 = undefined;
    for (&whole, &s.turned, [_]f64{ dx, dy }) |*pixels, *rest, by| {
        const all = rest.* + by * lines;
        pixels.* = @trunc(all);
        rest.* = all - pixels.*;
    }
    const old = .{ s.x, s.y };
    s.scrollBy(whole[0], whole[1]);
    return s.x != old[0] or s.y != old[1] or (whole[0] == 0 and whole[1] == 0);
}

fn scrollBy(s: *ScrollGroup, dx: f64, dy: f64) void {
    const r = s.content.widget.rect;
    const right: f64 = @floatFromInt(@max(0, r.w - s.view.w));
    const bottom: f64 = @floatFromInt(@max(0, r.h - s.view.h));
    s.scrollTo(
        @intFromFloat(std.math.clamp(@as(f64, @floatFromInt(s.x)) + dx, 0, right)),
        @intFromFloat(std.math.clamp(@as(f64, @floatFromInt(s.y)) + dy, 0, bottom)),
    );
}

fn draw(w: *Widget, c: *Canvas) Error!void {
    const s = from(w);
    const own = w.damage.own();
    w.flags.highlight = false;
    if (own) {
        if (w.style.get(.box) == &boxes.none.symbol) try w.drawBackground(c) else try w.drawBox(c);
        try w.drawLabel(c);
        for (s.group.children.items) |child| child.damage = .{ .all = true, .expose = true };
        const down = &s.vertical_bar.slider.widget;
        const across = &s.horizontal_bar.slider.widget;
        if (down.visible() and across.visible()) {
            c.color = w.style.get(.button_color);
            c.fillRect(.init(down.rect.x, across.rect.y, down.rect.w, across.rect.h));
        }
    }
    if (s.content.widget.damage.any()) {
        try c.pushClip(s.view);
        defer c.popClip();
        try Group.drawChild(&s.content.widget, c);
    }
    for ([_]*Scrollbar{ s.vertical_bar, s.horizontal_bar }) |bar|
        if (bar.slider.widget.damage.any()) try Group.drawChild(&bar.slider.widget, c);
}
