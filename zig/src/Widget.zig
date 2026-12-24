// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! The part that all widgets have in common. On its own it draws a box and a
//! label. Other widgets embed one, and get back to themselves from it with
//! @fieldParentPtr.

const std = @import("std");
const app = @import("app.zig");
const platform = @import("platform.zig");
const event = @import("event.zig");
const Event = event.Event;
const Canvas = @import("Canvas.zig");
const Label = @import("Label.zig");
const Style = @import("Style.zig");
const Symbol = @import("Symbol.zig");
const Group = @import("Group.zig");
const Window = @import("Window.zig");
const boxes = @import("boxes.zig");
const label_text = @import("label.zig");
const Flags = @import("flags.zig").Flags;
const Rectangle = @import("geometry.zig").Rectangle;
const Widget = @This();

pub const Error = error{OutOfMemory};
pub const Size = Symbol.Size;

pub const VTable = struct {
    draw: *const fn (*Widget, *Canvas) Error!void = drawDefault,
    /// True if the event was used.
    handle: *const fn (*Widget, Event) bool = handleDefault,
    /// Arranges what is inside after the size or the contents changed.
    layout: *const fn (*Widget) Error!void = layoutDefault,
    /// How big it should be to show what is in it.
    measure: *const fn (*const Widget) Error!Size = measureDefault,
    /// Calls deinit() and frees the memory of the outermost struct.
    destroy: *const fn (*Widget) void,
    /// Gets the focus before others when a window opens.
    prefers_focus: bool = false,
};

pub const Kind = enum { widget, group, window };

/// For buttons and menu items.
pub const Type = enum { normal, toggle, radio, hidden };

/// Why draw() is called.
pub const Damage = packed struct(u8) {
    value: bool = false,
    pushed: bool = false,
    scroll: bool = false,
    highlight: bool = false,
    child: bool = false,
    _: u1 = 0,
    /// Every pixel in the clip area must be drawn.
    expose: bool = false,
    all: bool = false,

    pub fn any(d: Damage) bool {
        return @as(u8, @bitCast(d)) != 0;
    }
    pub fn with(a: Damage, b: Damage) Damage {
        return @bitCast(@as(u8, @bitCast(a)) | @as(u8, @bitCast(b)));
    }
    /// Whether anything but a child has to be drawn.
    pub fn own(d: Damage) bool {
        var other = d;
        other.child = false;
        return other.any();
    }
};

/// Why layout() is called.
pub const LayoutDamage = packed struct(u8) {
    x: bool = false,
    y: bool = false,
    w: bool = false,
    h: bool = false,
    child: bool = false,
    _: u2 = 0,
    contents: bool = false,

    pub fn any(d: LayoutDamage) bool {
        return @as(u8, @bitCast(d)) != 0;
    }
    pub fn with(a: LayoutDamage, b: LayoutDamage) LayoutDamage {
        return @bitCast(@as(u8, @bitCast(a)) | @as(u8, @bitCast(b)));
    }
};

pub const Side = enum {
    top,
    left,
    bottom,
    right,

    /// Whether what is there goes from the left to the right.
    pub fn isHorizontal(s: Side) bool {
        return s == .top or s == .bottom;
    }
};

/// When to call back.
pub const When = packed struct(u8) {
    changed: bool = false,
    /// Even if nothing changed.
    not_changed: bool = false,
    release: bool = false,
    enter_key: bool = false,
    _: u4 = 0,
};

pub const Callback = struct {
    function: *const fn (*Widget, ?*anyopaque) void,
    data: ?*anyopaque = null,
};

vtable: *const VTable,
/// Relative to the parent.
rect: Rectangle,
kind: Kind = .widget,
type: Type = .normal,
flags: Flags = .{ .tab_to_focus = true },
damage: Damage = .{ .all = true },
layout_damage: LayoutDamage = .{ .contents = true },
when: When = .{ .release = true },
parent: ?*Group = null,
callback: Callback = .{ .function = setChanged },
/// See label.zig for what & and @ do. Change it with setLabel or copyLabel.
label: []const u8 = "",
/// Drawn along with the label. Not owned.
image: ?*const Symbol = null,
style: *const Style = &Style.default,
/// If the style was changed for only this widget.
own_style: ?*Style = null,
shortcuts: std.ArrayList(event.Shortcut) = .empty,
/// Appears when the mouse rests here, and may have @ commands like a label. The
/// text must stay valid. Also for what is inside, unless that has its own.
tooltip: []const u8 = "",
/// Also for what is inside. Change it with setCursor(), or just set it while
/// handling an event. It can be a picture that stays in its place.
cursor: ?platform.Cursor = null,
/// Where a PackedGroup puts it.
side: Side = .top,
/// Set these for another size than the one that suits the contents.
wanted: struct { w: ?i32 = null, h: ?i32 = null } = .{},

const plain_vtable: VTable = .{ .destroy = destroyPlain };

/// A widget that only shows its box and label. Like all widgets it belongs
/// to the group, which destroys it.
pub fn create(group: *Group, rect: Rectangle, label: []const u8) Error!*Widget {
    const w = try app.gpa.create(Widget);
    w.* = .{ .vtable = &plain_vtable, .rect = rect, .label = label };
    errdefer w.destroy();
    try group.add(w);
    return w;
}

/// Text without a box.
pub fn createLabel(group: *Group, text: []const u8) Error!*Widget {
    const w = try create(group, .{}, text);
    w.flags = .{ .align_left = true, .align_inside = true };
    errdefer w.destroy();
    try w.setStyle(.box, &boxes.none.symbol);
    return w;
}

fn destroyPlain(w: *Widget) void {
    w.deinit();
    app.gpa.destroy(w);
}

/// For the destroy functions of widgets. Others want destroy().
pub fn deinit(w: *Widget) void {
    w.removeTimeout();
    if (w.parent) |p| p.remove(w);
    app.forget(w);
    Label.forget(w);
    _ = app.cancelPendingCallback(w);
    if (w.own_style) |s| app.gpa.destroy(s);
    if (w.flags._copied_label) app.gpa.free(w.label);
    w.shortcuts.deinit(app.gpa);
    w.* = undefined;
}

pub fn destroy(w: *Widget) void {
    w.vtable.destroy(w);
}
pub fn handle(w: *Widget, e: Event) bool {
    return w.vtable.handle(w, e);
}
pub fn layout(w: *Widget) Error!void {
    return w.vtable.layout(w);
}
pub fn draw(w: *Widget, c: *Canvas) Error!void {
    return w.vtable.draw(w, c);
}

// The tree

pub fn asGroup(w: *Widget) ?*Group {
    return if (w.kind == .widget) null else @alignCast(@fieldParentPtr("widget", w));
}
pub fn asWindow(w: *Widget) ?*Window {
    if (w.kind != .window) return null;
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}
pub fn parentWidget(w: *const Widget) ?*Widget {
    return if (w.parent) |p| &p.widget else null;
}

/// True for the widget itself, too.
pub fn contains(w: *const Widget, other: *const Widget) bool {
    var o: ?*const Widget = other;
    while (o) |v| : (o = v.parentWidget()) if (v == w) return true;
    return false;
}
pub fn containsOptional(w: *const Widget, other: ?*const Widget) bool {
    return if (other) |o| w.contains(o) else false;
}

/// The outermost window around the widget, which may be the widget itself.
pub fn topWindow(w: *Widget) ?*Window {
    var top = w;
    while (top.parentWidget()) |p| top = p;
    return top.asWindow();
}

// Properties

/// The text must stay valid for as long as it is used.
pub fn setLabel(w: *Widget, text: []const u8) void {
    if (w.flags._copied_label) app.gpa.free(w.label);
    w.flags._copied_label = false;
    w.label = text;
    w.labelChanged();
}

pub fn copyLabel(w: *Widget, text: []const u8) Error!void {
    const copy = try app.gpa.dupe(u8, text);
    w.setLabel(copy);
    w.flags._copied_label = true;
}

fn labelChanged(w: *Widget) void {
    w.relayout();
    w.redrawLabel();
    if (w.asWindow()) |window| window.titleChanged();
}

/// What the mouse pointer looks like over this widget. With null that depends
/// on what the widget is in.
pub fn setCursor(w: *Widget, cursor: ?platform.Cursor) void {
    w.cursor = cursor;
    app.updateCursor();
}

pub fn setAlign(w: *Widget, flags: Flags) void {
    w.redrawLabel();
    const bits: u32 = @bitCast(flags);
    const mask: u32 = @bitCast(Flags.align_mask);
    w.flags = w.flags.without(.align_mask).with(@bitCast(bits & mask));
    w.redrawLabel();
}

/// Changes how this widget looks, without affecting others.
pub fn setStyle(w: *Widget, comptime field: Style.Field, value: Style.Value(field)) Error!void {
    if (w.own_style == null) {
        const s = try app.gpa.create(Style);
        s.* = .{ .parent = w.style };
        w.own_style = s;
        w.style = s;
    }
    @field(w.own_style.?, @tagName(field)) = value;
    w.redrawLabel();
    w.redraw();
}

pub fn setCallback(w: *Widget, function: *const fn (*Widget, ?*anyopaque) void, data: ?*anyopaque) void {
    w.callback = .{ .function = function, .data = data };
}
pub fn doCallback(w: *Widget) void {
    w.callback.function(w, w.callback.data);
}
fn setChanged(w: *Widget, _: ?*anyopaque) void {
    w.flags.changed = true;
}

/// True if this changed anything.
pub fn setState(w: *Widget, on: bool) bool {
    w.flags.changed = false;
    if (w.flags.state == on) return false;
    w.flags.state = on;
    w.redrawFor(.{ .value = true });
    return true;
}

/// Turns this on, and the radio buttons next to it off.
pub fn setOnly(w: *Widget) void {
    _ = w.setState(true);
    const group = w.parent orelse return;
    const all = group.children.items;
    const me = group.find(w).?;
    var i = me;
    while (0 < i and all[i - 1].type == .radio) : (i -= 1) _ = all[i - 1].setState(false);
    i = me + 1;
    while (i < all.len and all[i].type == .radio) : (i += 1) _ = all[i].setState(false);
}

// Size

pub fn resize(w: *Widget, r: Rectangle) void {
    const change: LayoutDamage = .{
        .x = r.x != w.rect.x,
        .y = r.y != w.rect.y,
        .w = r.w != w.rect.w,
        .h = r.h != w.rect.h,
    };
    if (!change.any()) return;
    w.rect = r;
    if (w.parent) |p| {
        w.layout_damage = w.layout_damage.with(change);
        p.widget.relayoutFor(.{ .contents = true, .child = true });
    } else {
        w.relayoutFor(change);
    }
}

/// How big it should be, not counting a label outside of it.
pub fn measure(w: *const Widget) Error!Size {
    if (w.wanted.w) |width| if (w.wanted.h) |height| return .{ .w = width, .h = height };
    const size = try w.vtable.measure(w);
    return .{ .w = w.wanted.w orelse size.w, .h = w.wanted.h orelse size.h };
}

/// Makes it that big.
pub fn fit(w: *Widget) Error!void {
    const size = try w.measure();
    w.resize(.init(w.rect.x, w.rect.y, size.w, size.h));
}

/// Around the contents of buttons, fields and so on.
pub const padding = 5;

fn measureDefault(w: *const Widget) Error!Size {
    const box = w.style.get(.box);
    const size = try w.measureLabel();
    if (box == &boxes.none.symbol) return size;
    return w.withPadding(size, box);
}

/// Adds room for the box and some more.
pub fn withPadding(w: *const Widget, size: Size, box: *const Symbol) Size {
    const inside = box.inset(w.flags, .sized(1000, 1000));
    return .{
        .w = size.w + @max(2 * padding, 1000 - inside.w + 4),
        .h = size.h + @max(2 * padding, 1000 - inside.h + 4),
    };
}

/// The size of the image and, if it is inside, the label.
pub fn measureLabel(w: *const Widget) Error!Size {
    var size: Size = .{ .w = 0, .h = 0 };
    if (!w.flags.labelOutside()) size = try w.measureText();
    const image = w.image orelse return size;
    const i = image.measure(.{ .w = 0, .h = 0 });
    if (w.flags.align_center) return .{ .w = @max(size.w, i.w), .h = @max(size.h, i.h) };
    const beside = (w.flags.align_left or w.flags.align_right) and !w.flags.align_top and !w.flags.align_bottom;
    if (beside) return .{ .w = size.w + i.w, .h = @max(size.h, i.h) };
    return .{ .w = @max(size.w, i.w), .h = size.h + i.h };
}

fn measureText(w: *const Widget) Error!Size {
    if (w.label.len == 0) return .{ .w = 0, .h = 0 };
    const s = w.style;
    const flags = w.flags.without(.{ .align_wrap = true });
    var size = try label_text.measureWith(s.get(.label_font), s.get(.label_size), w.label, 0, flags);
    // As in drawLabelIn().
    if (w.flags.align_left or w.flags.align_right) size.w += 6;
    return size;
}

// From right to left. What widgets have inside is worked out as if it began at the left, and
// goes through one of these at the end.

/// Where this is on the screen, if it was meant for a place in `outer`.
pub fn placedIn(r: Rectangle, outer: Rectangle) Rectangle {
    return if (app.right_to_left) r.mirroredIn(outer) else r;
}

/// The same for a place in this widget.
pub fn placed(w: *const Widget, r: Rectangle) Rectangle {
    return placedIn(r, .sized(w.rect.w, w.rect.h));
}

/// The side of the screen that these flags stand for. Not for what goes to drawLabelIn(), which
/// does it itself.
pub fn onScreen(flags: Flags) Flags {
    return if (app.right_to_left) flags.mirrored() else flags;
}

/// The room that a label outside of the widget needs.
pub fn labelMargins(w: *const Widget) Error!@import("geometry.zig").Insets {
    if (w.label.len == 0 or !w.flags.labelOutside()) return .all(0);
    const size = try w.measureText();
    const f = w.flags;
    const beside = !f.align_top and !f.align_bottom or f.align_top and f.align_bottom;
    if (!beside) return .{ .left = 0, .right = 0, .top = if (f.align_top) size.h else 0, .bottom = if (f.align_bottom) size.h else 0 };
    const on_right = f.align_right and !f.align_left or f.align_top and f.align_right;
    return if (on_right != app.right_to_left) .{ .left = 0, .right = size.w, .top = 0, .bottom = 0 } else .{ .left = size.w, .right = 0, .top = 0, .bottom = 0 };
}

/// The contents changed such that things may have to move.
pub fn relayout(w: *Widget) void {
    w.relayoutFor(.{ .contents = true });
}

pub fn relayoutFor(w: *Widget, why: LayoutDamage) void {
    w.layout_damage = w.layout_damage.with(why);
    var parent = w.parentWidget();
    while (parent) |p| : (parent = p.parentWidget()) p.layout_damage.child = true;
    app.damaged = true;
}

pub fn layoutDefault(w: *Widget) Error!void {
    var own = w.layout_damage;
    own.child = false;
    if (own.any()) w.redraw();
}

// Drawing

pub fn redraw(w: *Widget) void {
    w.redrawFor(.{ .all = true });
}

pub fn redrawFor(w: *Widget, why: Damage) void {
    w.damage = w.damage.with(why);
    var parent = w.parentWidget();
    while (parent) |p| : (parent = p.parentWidget()) p.damage.child = true;
    app.damaged = true;
}

/// Everything in this part of the widget will be drawn again.
pub fn redrawPart(w: *Widget, part: Rectangle) void {
    var r = part;
    var v = w;
    while (true) {
        r = r.intersect(.sized(v.rect.w, v.rect.h));
        if (r.isEmpty()) return;
        const p = v.parentWidget() orelse break;
        r = r.moved(v.rect.x, v.rect.y);
        v = p;
    }
    const window = v.asWindow() orelse return;
    window.redraw_area = window.redraw_area.merge(r);
    app.damaged = true;
}

pub fn redrawLabel(w: *Widget) void {
    if (w.label.len == 0 and w.image == null) return;
    if (!w.flags.labelOutside()) return w.redraw();
    if (w.topWindow()) |window| window.widget().redraw();
}

/// After the mouse has entered or left.
pub fn redrawHighlight(w: *Widget) void {
    if (w.flags.inactive) return;
    if (w.style.get(.highlight_color) != .none or w.style.get(.box) != &boxes.none.symbol or
        w.style.get(.button_box) != &boxes.up.symbol) w.redrawFor(.{ .highlight = true });
}

fn drawDefault(w: *Widget, c: *Canvas) Error!void {
    w.flags.highlight = false;
    if (w.style.get(.box) == &boxes.none.symbol) {
        const shows_label = 0 < w.label.len and !w.flags.labelOutside();
        if (w.image == null and !shows_label) return;
        try w.drawBackground(c);
    } else {
        try w.drawBox(c);
    }
    try w.drawLabel(c);
}

pub fn drawBox(w: *Widget, c: *Canvas) Error!void {
    const box = w.style.get(.box);
    if (!box.fills_rectangle) try w.drawBackground(c);
    c.setStyle(w.style, w.flags.without(.{ .output = true }));
    try box.draw(c, .sized(w.rect.w, w.rect.h));
}

/// What the parents show at the place of this widget.
pub fn drawBackground(w: *Widget, c: *Canvas) Error!void {
    // Then the parent has been drawn just now.
    if (w.damage.expose) return;
    const parent = w.parentWidget() orelse return;
    try c.pushClip(.sized(w.rect.w, w.rect.h));
    defer c.popClip();
    try c.pushMatrix();
    defer c.popMatrix();
    c.translate(-w.rect.x, -w.rect.y);
    if (!parent.style.get(.box).fills_rectangle) try parent.drawBackground(c);
    try parent.drawBox(c);
    try parent.drawLabel(c);
}

/// Draws the label and the image inside of the box.
pub fn drawLabel(w: *Widget, c: *Canvas) Error!void {
    if (w.image == null and (w.label.len == 0 or w.flags.labelOutside())) return;
    const r = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    c.setStyle(w.style, w.flags.toggled(.{ .output = true }));
    try w.drawLabelIn(c, r, w.flags);
}

/// With the current font and color.
pub fn drawLabelIn(w: *Widget, c: *Canvas, area: Rectangle, given: Flags) Error!void {
    var r = area;
    var flags = onScreen(given);
    if (flags.align_clip) try c.pushClip(r);
    defer if (given.align_clip) c.popClip();

    if (w.image) |image| {
        var size = image.measure(.{ .w = r.w, .h = r.h });
        if (flags.resize_fit) {
            if (0 < size.w and 0 < size.h and (flags.resize_fill or r.w < size.w or r.h < size.h)) {
                if (@as(i64, size.h) * r.w < @as(i64, size.w) * r.h) {
                    size = .{ .w = r.w, .h = @intCast(@divTrunc(@as(i64, size.h) * r.w, size.w)) };
                } else {
                    size = .{ .w = @intCast(@divTrunc(@as(i64, size.w) * r.h, size.h)), .h = r.h };
                }
            }
        } else if (flags.resize_fill) {
            size = .{ .w = r.w, .h = r.h };
        }
        if (0 < w.label.len and !flags.any(.position_mask) and !flags.align_center and !flags.align_inside) {
            // Center the image above the label, or next to it if that is too high.
            const line: i32 = @intFromFloat(w.style.get(.label_size) + w.style.get(.leading) + 0.5);
            const above = (r.h - size.h - line) >> 1;
            var beside: i32 = -1;
            if (above < 0 and size.w < r.w) {
                const text = try label_text.measure(c, w.label, r.w - size.w, flags);
                beside = (r.w - size.w - text.w) >> 1;
            }
            if (0 <= beside) {
                if (app.right_to_left) r.setRight(r.right() - beside) else r.setLeft(r.x + beside);
                flags = flags.with(onScreen(.{ .align_left = true }));
            } else {
                r.setTop(r.y + @max(0, above));
                flags.align_top = true;
            }
            flags.align_inside = true;
        }
        if (flags.align_center) {
            try image.draw(c, r.aligned(size.w, size.h, .{}));
        } else {
            const at = r.aligned(size.w, size.h, flags);
            try image.draw(c, at);
            if (flags.align_top) {
                r.setTop(at.bottom());
            } else if (flags.align_bottom) {
                r.setBottom(at.y);
            } else if (flags.align_left) {
                r.setLeft(at.right());
            } else if (flags.align_right) {
                r.setRight(at.x);
            } else {
                r.setTop(at.bottom());
            }
        }
    }

    if (w.label.len == 0 or flags.labelOutside() or r.w <= 0) return;
    const logical = onScreen(flags);
    if (logical.align_left and 9 < r.w) r = .init(r.x + 3, r.y, r.w - 6, r.h);
    if (logical.align_right and 9 < r.w) r = placedIn(.init(r.x, r.y, r.w - 6, r.h), r);
    try w.style.get(.label_type).draw(c, w.label, r, flags);
}

// Events

pub fn handleDefault(w: *Widget, e: Event) bool {
    switch (e) {
        .enter => {
            w.redrawHighlight();
            app.setBelowMouse(w);
            return true;
        },
        .move => {
            app.setBelowMouse(w);
            return true;
        },
        .leave => {
            w.redrawHighlight();
            return true;
        },
        else => return false,
    }
}

/// Passes an event to this widget if it may have it, with the coordinates
/// made relative to it. Updates the focus and so on if the widget uses it.
pub fn send(w: *Widget, e: Event) bool {
    const saved_x = app.current.x;
    const saved_y = app.current.y;
    defer {
        app.current.x = saved_x;
        app.current.y = saved_y;
    }
    w.placeMouse();

    switch (e) {
        .focus => {
            if (!w.takesEvents() or !w.handle(.focus)) return false;
            w.flags.focused = true;
            if (!w.containsOptional(app.focus())) app.setFocus(w);
            return true;
        },
        .enter, .move => {
            if (!w.visible()) return false;
            if (!w.flags.inactive) w.flags.highlight = true;
            const used = w.handle(if (w.containsOptional(app.belowMouse())) .move else .enter);
            if (!used) {
                // For what is below this one.
                w.flags.highlight = false;
            } else if (!w.containsOptional(app.belowMouse())) app.setBelowMouse(w);
            return used;
        },
        .leave => {
            w.flags.highlight = false;
            return w.handle(.leave);
        },
        .push => {
            // Inactive widgets swallow clicks.
            if (!w.takesEvents()) return !w.flags.output and !w.flags.invisible;
            if (!w.handle(.push)) return false;
            if (app.current.buttons != 0 and !w.containsOptional(app.pushed())) {
                app.setPushed(w);
                if (w.flags.click_to_focus) _ = w.takeFocus();
            }
            return true;
        },
        .show => {
            if (w.visible()) _ = w.handle(.show);
            return false;
        },
        .hide => {
            if (w.visible()) {
                w.throwFocus();
                _ = w.handle(.hide);
            }
            return false;
        },
        .activate => {
            if (!w.flags.inactive) {
                w.flags.inactive_r = false;
                _ = w.handle(.activate);
            }
            return false;
        },
        .deactivate => {
            if (!w.flags.inactive) {
                w.throwFocus();
                w.flags.inactive_r = true;
                _ = w.handle(.deactivate);
            }
            return false;
        },
        .shortcut => return !w.flags.inactive and w.handle(.shortcut),
        .dnd_drag => {
            if (!w.takesEvents() or !w.handle(.dnd_drag)) return false;
            app.foundDropTarget(w);
            return true;
        },
        else => return w.takesEvents() and w.handle(e),
    }
}

/// Makes the coordinates of the event relative to this widget.
fn placeMouse(w: *const Widget) void {
    var x = app.current.x_root - w.rect.x;
    var y = app.current.y_root - w.rect.y;
    var parent = w.parent;
    while (parent) |g| : (parent = g.widget.parent) {
        x -= g.widget.rect.x;
        y -= g.widget.rect.y;
    }
    app.current.x = x;
    app.current.y = y;
}

/// The mouse is inside of the rectangle, which is relative to the widget.
pub fn eventInside(r: Rectangle) bool {
    return r.contains(app.current.x, app.current.y);
}

pub fn isFocused(w: *const Widget) bool {
    return app.focus() == w;
}
pub fn isPushed(w: *const Widget) bool {
    return app.pushed() == w;
}
pub fn isBelowMouse(w: *const Widget) bool {
    return app.belowMouse() == w;
}

/// Tries to move the focus to this widget or one inside of it.
pub fn takeFocus(w: *Widget) bool {
    if (w.isFocused()) return true;
    if (!w.takesEvents() or !w.handle(.focus)) return false;
    if (!w.containsOptional(app.focus())) app.setFocus(w);
    return true;
}

pub fn throwFocus(w: *Widget) void {
    app.leaveDropTarget(w);
    w.flags.highlight = false;
    w.flags.focused = false;
    app.forget(w);
}

pub fn takesEvents(w: *const Widget) bool {
    return !w.flags.output and !w.flags.invisible and !w.flags.inactive;
}

/// Calls handle(.timeout) once.
pub fn addTimeout(w: *Widget, seconds: f64) Error!void {
    try app.addTimeout(seconds, .{ .function = timedOut, .data = w });
}
pub fn repeatTimeout(w: *Widget, seconds: f64) Error!void {
    try app.repeatTimeout(seconds, .{ .function = timedOut, .data = w });
}
pub fn removeTimeout(w: *Widget) void {
    app.removeTimeout(.{ .function = timedOut, .data = w });
}
fn timedOut(data: ?*anyopaque) void {
    const w: *Widget = @ptrCast(@alignCast(data.?));
    const x = app.current.x;
    const y = app.current.y;
    defer {
        app.current.x = x;
        app.current.y = y;
    }
    w.placeMouse();
    _ = w.handle(.timeout);
}

// Shortcuts

pub fn addShortcut(w: *Widget, shortcut: event.Shortcut) Error!void {
    try w.shortcuts.append(app.gpa, shortcut);
}

/// The current event is one of the shortcuts, or if there are none the letter
/// after the & in the label.
pub fn testShortcut(w: *const Widget) bool {
    return w.testOwnShortcut() or (w.shortcuts.items.len == 0 and w.testLabelShortcut());
}

/// Does not consider the label.
pub fn testOwnShortcut(w: *const Widget) bool {
    const now = app.current;
    const m = now.modifiers;
    for (w.shortcuts.items) |s| {
        const same = m.ctrl == s.ctrl and m.alt == s.alt and m.meta == s.meta;
        if (same and m.shift == s.shift and now.key == s.key) return true;
        // Such as '+', which needs shift on some keyboards but not on others.
        if (same and now.text.len == 1 and !std.ascii.isAlphabetic(now.text[0]) and
            ' ' < now.text[0] and @backingInt(s.key) == now.text[0]) return true;
    }
    return false;
}

pub fn testLabelShortcut(w: *const Widget) bool {
    if (w.flags.raw_label) return false;
    const typed = app.current.letter() orelse return false;
    var i: usize = 0;
    while (i + 1 < w.label.len) : (i += 1) {
        if (w.label[i] != '&') continue;
        i += 1;
        if (w.label[i] != '&' and std.ascii.toLower(w.label[i]) == std.ascii.toLower(typed)) return true;
    }
    return false;
}

// Visible and active

pub fn visible(w: *const Widget) bool {
    return !w.flags.invisible;
}

/// Also considers the parents.
pub fn reallyVisible(w: *const Widget) bool {
    var v: ?*const Widget = w;
    while (v) |o| : (v = o.parentWidget()) if (!o.visible()) return false;
    return true;
}

pub fn show(w: *Widget) void {
    if (w.visible()) return;
    w.flags.invisible = false;
    if (!w.reallyVisible()) return;
    w.redrawLabel();
    w.redraw();
    w.relayout();
    _ = w.handle(.show);
}

pub fn hide(w: *Widget) void {
    const was_visible = w.reallyVisible();
    w.flags.invisible = true;
    if (!was_visible) return;
    w.throwFocus();
    w.relayout();
    if (w.parentWidget()) |p| p.redrawBehind();
    _ = w.handle(.hide);
}

/// Redraws the first of this and its parents that has a box.
pub fn redrawBehind(w: *Widget) void {
    var v = w;
    while (v.style.get(.box) == &boxes.none.symbol) v = v.parentWidget() orelse break;
    v.redraw();
}

/// Also considers the parents.
pub fn reallyActive(w: *const Widget) bool {
    return !w.flags.inactive and !w.flags.inactive_r;
}

pub fn activate(w: *Widget) void {
    if (!w.flags.inactive) return;
    w.flags.inactive = false;
    if (w.parent) |p| if (!p.widget.reallyActive()) return;
    w.flags.inactive_r = false;
    _ = w.handle(.activate);
    Label.activeChanged(w);
    w.redrawLabel();
    w.redraw();
}

pub fn deactivate(w: *Widget) void {
    const was_active = w.reallyActive();
    w.flags.inactive = true;
    w.flags.inactive_r = true;
    if (!was_active) return;
    w.throwFocus();
    w.redrawLabel();
    w.redraw();
    _ = w.handle(.deactivate);
    Label.activeChanged(w);
}
