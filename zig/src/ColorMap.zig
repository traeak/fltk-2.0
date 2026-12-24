// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! The 256 colors that have an index, to choose one of them. ask() shows them in a
//! window at the mouse. For all colors there is the ColorChooser.

const std = @import("std");
const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const Window = @import("Window.zig");
const boxes = @import("boxes.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Color = @import("color.zig").Color;
const ColorMap = @This();

pub var default_style: Style = .{ .parent = &Style.default, .box = &boxes.up.symbol, .color = .gray75 };

/// Eight in a row show the order of the colors best.
const across = 8;
const down = 256 / across;
const cell_size = 14;
const border = 3;

widget: Widget,
/// Which color is chosen, if any.
index: ?u8 = null,
/// Before the user began to change it.
previous: ?u8 = null,
popup: ?*Popup = null,

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .destroy = destroy };

pub fn create(group: *Group, rect: Rectangle, label: []const u8) Widget.Error!*ColorMap {
    const m = try app.gpa.create(ColorMap);
    m.* = .{ .widget = .{
        .vtable = &vtable,
        .rect = rect,
        .label = label,
        .style = &default_style,
        .when = .{ .changed = true },
        .flags = .{ .align_bottom = true, .tab_to_focus = true, .click_to_focus = true },
    } };
    errdefer m.widget.destroy();
    try group.add(&m.widget);
    return m;
}

fn from(w: *Widget) *ColorMap {
    return @alignCast(@fieldParentPtr("widget", w));
}

fn destroy(w: *Widget) void {
    const m = from(w);
    w.deinit();
    app.gpa.destroy(m);
}

pub fn color(m: *const ColorMap) ?Color {
    return @fromBackingInt(@as(u32, m.index orelse return null));
}

/// Nothing is chosen if the color has no index. Does not call back.
pub fn setColor(m: *ColorMap, to: ?Color) void {
    m.set(indexOf(to));
}

fn indexOf(c: ?Color) ?u8 {
    return std.math.cast(u8, @backingInt(c orelse return null));
}

fn set(m: *ColorMap, index: ?u8) void {
    m.widget.flags.changed = false;
    if (m.index == index) return;
    m.index = index;
    m.widget.redrawFor(.{ .value = true });
}

fn measure(w: *const Widget) Widget.Error!Widget.Size {
    const inside = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    return .{
        .w = across * cell_size + 2 * border + 1000 - inside.w,
        .h = down * cell_size + 2 * border + 1000 - inside.h,
    };
}

/// All cells have the same size.
fn grid(w: *const Widget) Rectangle {
    const r = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h)).inset(border);
    const cw = @divFloor(r.w, across);
    const ch = @divFloor(r.h, down);
    if (cw < 1 or ch < 1) return .{};
    return .init(r.x + @divTrunc(r.w - cw * across, 2), r.y + @divTrunc(r.h - ch * down, 2), cw * across, ch * down);
}

fn cell(g: Rectangle, index: u8) Rectangle {
    const w = @divExact(g.w, across);
    const h = @divExact(g.h, down);
    return .init(g.x + index % across * w, g.y + index / across * h, w, h);
}

fn hit(w: *const Widget) ?u8 {
    const g = grid(w);
    if (g.isEmpty() or !g.contains(app.current.x, app.current.y)) return null;
    const x = @divFloor(app.current.x - g.x, @divExact(g.w, across));
    const y = @divFloor(app.current.y - g.y, @divExact(g.h, down));
    return @intCast(y * across + x);
}

fn keyTarget(m: *const ColorMap) ?u8 {
    const key = app.current.key;
    switch (key) {
        .home => return 0,
        .end => return 255,
        .left, .right, .up, .down => {},
        else => return null,
    }
    const i: i32 = m.index orelse return 0;
    const to = switch (key) {
        .left => i - 1,
        .right => i + 1,
        .up => i - across,
        else => i + across,
    };
    return if (to < 0 or 255 < to) m.index else @intCast(to);
}

/// This may call back, so do nothing after it.
fn change(m: *ColorMap, to: ?u8, held: bool) void {
    if (m.index == to) return;
    const w = &m.widget;
    m.set(to);
    if (w.when.changed or (w.when.release and !held)) return w.doCallback();
    w.flags.changed = true;
}

fn handle(w: *Widget, e: Event) bool {
    const m = from(w);
    if (m.popup) |p| return p.handle(m, e);
    switch (e) {
        .push => {
            if (w.isPushed()) return true;
            m.previous = m.index;
            if (hit(w)) |i| m.change(i, true);
        },
        .drag => if (hit(w)) |i| m.change(i, true),
        .release => if (w.when.release and !w.isPushed()) {
            w.flags.changed = false;
            if (m.index != m.previous or w.when.not_changed) w.doCallback();
        },
        .key => m.change(m.keyTarget() orelse return false, false),
        .focus, .unfocus => w.redraw(),
        else => return Widget.handleDefault(w, e),
    }
    return true;
}

fn draw(w: *Widget, c: *Canvas) Widget.Error!void {
    const m = from(w);
    const all: Rectangle = .sized(w.rect.w, w.rect.h);
    const box = w.style.get(.box);
    try w.drawBox(c);
    const g = grid(w);
    if (!g.isEmpty()) {
        for (0..256) |i| {
            const own: Color = @fromBackingInt(@as(u32, @intCast(i)));
            c.color = if (w.flags.inactive_r) own.lerp(c.background, 0.5) else own;
            c.fillRect(cell(g, @intCast(i)));
        }
        if (m.index) |i| {
            c.flags = .{ .invisible = true };
            try boxes.down.symbol.draw(c, cell(g, i));
        }
    }
    c.setStyle(w.style, w.flags);
    try box.overlay(c, all);
}

const Popup = struct {
    start: ?u8,
    chosen: bool = false,
    /// The button that opened it is still down.
    opening: bool,
    last_x: i32,
    last_y: i32,

    fn handle(p: *Popup, m: *ColorMap, e: Event) bool {
        switch (e) {
            .enter, .move, .drag, .push => {
                const x = app.current.x_root;
                const y = app.current.y_root;
                // It did not move if the window opened below it.
                if (e != .push and x == p.last_x and y == p.last_y) return true;
                p.last_x = x;
                p.last_y = y;
                if (e == .push) p.opening = false;
                m.set(hit(&m.widget) orelse p.start);
            },
            .release => {
                const was_opening = p.opening;
                p.opening = false;
                if (app.current.buttons != 0 or (was_opening and app.current.is_click)) return true;
                p.chosen = hit(&m.widget) != null;
                app.exitModal();
            },
            .key => switch (app.current.key) {
                .escape => app.exitModal(),
                .enter, .keypad_enter, .space => {
                    p.chosen = m.index != null;
                    app.exitModal();
                },
                else => if (m.keyTarget()) |i| m.set(i),
            },
            else => {},
        }
        return true;
    }
};

/// Shows the colors with this one below the mouse, and waits. Null if the user did
/// not choose any.
pub fn ask(opener: *Widget, start: ?Color) app.Error!?Color {
    const parent = opener.topWindow() orelse return null;
    const handle_ = parent.handle orelse return null;
    const window: *Window = try .create(1, 1, "");
    defer window.destroy();
    const m: *ColorMap = try .create(&window.group, .{}, "");
    m.setColor(start);
    var p: Popup = .{
        .start = m.index,
        .opening = app.current.buttons != 0,
        .last_x = app.current.x_root,
        .last_y = app.current.y_root,
    };
    m.popup = &p;
    const size = try m.widget.measure();
    m.widget.rect = .sized(size.w, size.h);
    const near = cell(grid(&m.widget), m.index orelse 0);
    const screen = app.screen(p.last_x, p.last_y);
    const x = p.last_x - near.centerX();
    const y = p.last_y - near.centerY();
    window.widget().rect = .init(
        @max(screen.x, @min(x, screen.right() - size.w)),
        @max(screen.y, @min(y, screen.bottom() - size.h)),
        size.w,
        size.h,
    );
    window.group.original_size = .sized(size.w, size.h);
    window.kind = .popup;
    window.placed = true;
    window.child_of = parent;
    window.limits = .{};
    try window.show();
    const saved = app.beginGrab(&m.widget, handle_);
    // It is closed together with its parent, if that goes away meanwhile.
    defer app.endGrab(if (window.isShown()) saved else null);
    while (!app.exitingModal() and window.isShown()) try app.wait(null);
    return if (p.chosen) m.color() else null;
}
