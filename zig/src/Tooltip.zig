// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A small window with a hint that appears when the mouse rests on a widget.
//! Set "tooltip" of a widget, the rest happens by itself. Widgets with parts
//! that have their own hints call enter() when the mouse moves.

const std = @import("std");
const app = @import("app.zig");
const Canvas = @import("Canvas.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const Window = @import("Window.zig");
const boxes = @import("boxes.zig");
const label_text = @import("label.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Flags = @import("flags.zig").Flags;
const Event = @import("event.zig").Event;
const Tooltip = @This();

pub var default_style: Style = .{ .parent = &Style.default, .box = &boxes.border.symbol, .color = @fromBackingInt(215) };
/// In seconds. If one was seen just before, the next appears at once.
pub var delay: f64 = 1;
pub var enabled: bool = true;

/// Longer lines are wrapped.
const max_width = 400;
const text_flags: Flags = .{ .align_left = true, .align_wrap = true, .align_inside = true };

window: Window,

const vtable: Widget.VTable = .{ .draw = draw, .handle = ignore, .measure = measure, .destroy = destroy };

const Target = struct { widget: *Widget, area: Rectangle };

var target: ?Target = null;
/// A copy, because parts of widgets may have theirs only for a moment.
var text: std.ArrayList(u8) = .empty;
/// Made for the first one.
var instance: ?*Tooltip = null;
var recent: bool = false;

/// The mouse is in this area of the widget, which has this hint. If it is
/// empty the hint of the widget or of what it is in appears instead.
pub fn enter(w: *Widget, area: Rectangle, hint: []const u8) void {
    if (0 < hint.len) return start(.{ .widget = w, .area = area }, hint);
    var from: ?*Widget = w;
    while (from) |v| : (from = v.parentWidget()) {
        if (0 < v.tooltip.len) return start(.{ .widget = w, .area = .sized(w.rect.w, w.rect.h) }, v.tooltip);
    }
    exit();
}

/// For app.zig: the mouse is now over another widget.
pub fn enterWidget(w: ?*Widget) void {
    const v = w orelse return exit();
    // It may have called enter() itself.
    if (target) |t| if (t.widget == v) return;
    enter(v, .{}, "");
}

fn start(new: Target, hint: []const u8) void {
    if (!enabled) return exit();
    if (target) |t| {
        if (t.widget == new.widget and t.area.eql(new.area) and std.mem.eql(u8, text.items, hint)) return;
    }
    app.removeTimeout(.{ .function = show });
    app.removeTimeout(.{ .function = forgetRecent });
    hide();
    target = null;
    text.clearRetainingCapacity();
    text.appendSlice(app.gpa, hint) catch |err| return app.fail(err);
    target = new;
    if (recent or delay < 0.1) return show(null);
    app.addTimeout(delay, .{ .function = show }) catch |err| app.fail(err);
}

/// The mouse is not over anything with a hint.
pub fn exit() void {
    if (target == null) return;
    target = null;
    app.removeTimeout(.{ .function = show });
    hide();
    if (recent) app.addTimeout(0.2, .{ .function = forgetRecent }) catch |err| app.fail(err);
}

/// Hides it until the mouse goes somewhere else.
pub fn dismiss() void {
    app.removeTimeout(.{ .function = show });
    recent = false;
    hide();
}

/// If the mouse was over this widget or something in it, which is going away.
pub fn forget(w: *Widget) void {
    if (target) |t| if (w.contains(t.widget)) exit();
}

/// The window that is open now.
pub fn shown() ?*Window {
    const t = instance orelse return null;
    return if (t.window.isShown()) &t.window else null;
}

pub fn deinit() void {
    target = null;
    recent = false;
    if (instance) |t| t.window.destroy();
    instance = null;
    text.clearAndFree(app.gpa);
}

fn forgetRecent(_: ?*anyopaque) void {
    recent = false;
}

fn hide() void {
    if (shown()) |window| window.hide();
}

fn show(_: ?*anyopaque) void {
    const t = target orelse return;
    open(t) catch |err| switch (err) {
        // The program works without it.
        error.BackendFailed => {},
        else => app.fail(err),
    };
}

fn open(t: Target) app.Error!void {
    const parent = t.widget.topWindow() orelse return;
    if (!parent.isShown() or !t.widget.reallyVisible()) return;
    const tip = instance orelse new: {
        const new = try app.gpa.create(Tooltip);
        new.* = .{ .window = .init(&vtable, 1, 1, "") };
        new.window.kind = .tooltip;
        new.window.placed = true;
        new.window.limits = .{};
        new.window.widget().style = &default_style;
        instance = new;
        break :new new;
    };
    const w = tip.window.widget();
    w.label = text.items;
    const size = try w.measure();
    w.rect = place(t, size);
    tip.window.child_of = parent;
    try tip.window.show();
    recent = true;
}

/// Below the mouse, and not over what it is about if that is a single line.
fn place(t: Target, size: Widget.Size) Rectangle {
    const mouse_x = app.current.x_root;
    const mouse_y = app.current.y_root;
    const screen = app.screen(mouse_x, mouse_y);
    var area = t.area;
    var parent: ?*Widget = t.widget;
    while (parent) |p| : (parent = p.parentWidget()) area = area.moved(p.rect.x, p.rect.y);
    var y = mouse_y + 16;
    if (area.h < 30) {
        y = @max(y, area.bottom());
        if (screen.bottom() < y + size.h) y = area.y - size.h;
    } else if (screen.bottom() < y + size.h) y = mouse_y - size.h;
    const wanted = if (app.right_to_left) mouse_x - size.w else mouse_x;
    const x = @max(screen.x, @min(wanted, screen.right() - size.w));
    return .init(x, @max(screen.y, y), size.w, size.h);
}

fn measure(w: *const Widget) Widget.Error!Widget.Size {
    const s = w.style;
    const size = try label_text.measureWith(s.get(.text_font), s.get(.text_size), w.label, max_width, text_flags);
    return .{ .w = size.w + 7, .h = size.h + 6 };
}

fn draw(w: *Widget, c: *Canvas) Widget.Error!void {
    const all: Rectangle = .sized(w.rect.w, w.rect.h);
    c.setStyle(w.style, .{});
    const color = c.color;
    c.color = c.background;
    c.fillRect(all);
    c.color = color;
    try w.style.get(.box).draw(c, all);
    try label_text.drawText(c, w.label, .init(3, 0, all.w - 6, all.h), Widget.onScreen(text_flags));
}

fn ignore(_: *Widget, _: Event) bool {
    return false;
}

fn destroy(w: *Widget) void {
    const window = w.asWindow().?;
    const tip: *Tooltip = @alignCast(@fieldParentPtr("window", window));
    window.deinit();
    app.gpa.destroy(tip);
}
