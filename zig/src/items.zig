// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! What goes into menus. Menus own them, like all groups own their children.

const std = @import("std");
const app = @import("app.zig");
const event = @import("event.zig");
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Symbol = @import("Symbol.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const label_text = @import("label.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Flags = @import("flags.zig").Flags;

const Error = Widget.Error;

/// What is not set here comes from the menu that shows the item.
pub var default_style: Style = .{ .box = &boxes.flat.symbol };

const item_flags: Flags = .{ .align_left = true, .align_inside = true };

/// Something to choose. As a .toggle or .radio it has a mark.
pub const Item = struct {
    widget: Widget,

    const vtable: Widget.VTable = .{ .draw = drawItem, .handle = ignore, .measure = measureItem, .destroy = destroy };

    pub fn create(group: *Group, label: []const u8, shortcut: ?event.Shortcut) Error!*Item {
        const i = try app.gpa.create(Item);
        i.* = .{ .widget = .{ .vtable = &vtable, .rect = .{}, .label = label, .style = &default_style, .flags = item_flags } };
        errdefer i.widget.destroy();
        if (shortcut) |s| try i.widget.addShortcut(s);
        try group.add(&i.widget);
        return i;
    }

    fn destroy(w: *Widget) void {
        const i: *Item = @alignCast(@fieldParentPtr("widget", w));
        w.deinit();
        app.gpa.destroy(i);
    }
};

/// A menu inside of a menu. Add items to its group.
pub const Submenu = struct {
    group: Group,

    const vtable: Widget.VTable = .{ .draw = drawItem, .handle = passOn, .measure = measureItem, .destroy = destroy };

    pub fn create(parent: *Group, label: []const u8) Error!*Submenu {
        const s = try app.gpa.create(Submenu);
        s.* = .{ .group = .init(&vtable, .{}, label) };
        s.group.widget.style = &default_style;
        s.group.widget.flags = item_flags;
        s.group.resizable = .none;
        errdefer s.group.widget.destroy();
        try parent.add(&s.group.widget);
        return s;
    }

    fn destroy(w: *Widget) void {
        const s: *Submenu = @alignCast(@fieldParentPtr("group", w.asGroup().?));
        s.group.deinit();
        app.gpa.destroy(s);
    }
};

/// Adds an item and the groups it is in, as in "&File/&Open". Later uses of a
/// group may leave out the &. Copies the text.
pub fn add(group: *Group, path: []const u8) Error!*Item {
    var g = group;
    var rest = path;
    while (std.mem.indexOfScalar(u8, rest, '/')) |slash| : (rest = rest[slash + 1 ..]) {
        const title = rest[0..slash];
        g = for (g.children.items) |w| {
            if (rowsIn(w)) |sub| if (sameTitle(w.label, title)) break sub;
        } else sub: {
            const new: *Submenu = try .create(g, "");
            errdefer new.group.widget.destroy();
            try new.group.widget.copyLabel(title);
            break :sub &new.group;
        };
    }
    const new: *Item = try .create(g, "", null);
    errdefer new.widget.destroy();
    try new.widget.copyLabel(rest);
    return new;
}

fn sameTitle(a: []const u8, b: []const u8) bool {
    var i: usize = 0;
    var j: usize = 0;
    while (true) {
        while (i < a.len and a[i] == '&') i += 1;
        while (j < b.len and b[j] == '&') j += 1;
        if (i == a.len or j == b.len) return i == a.len and j == b.len;
        if (a[i] != b[j]) return false;
        i += 1;
        j += 1;
    }
}

/// A line between items.
pub const Divider = struct {
    widget: Widget,

    const vtable: Widget.VTable = .{ .draw = drawDivider, .handle = ignore, .measure = measureDivider, .destroy = destroy };

    pub fn create(group: *Group) Error!*Divider {
        const d = try app.gpa.create(Divider);
        d.* = .{ .widget = .{ .vtable = &vtable, .rect = .{}, .style = &default_style, .flags = .{ .output = true } } };
        errdefer d.widget.destroy();
        try group.add(&d.widget);
        return d;
    }

    fn destroy(w: *Widget) void {
        const d: *Divider = @alignCast(@fieldParentPtr("widget", w));
        w.deinit();
        app.gpa.destroy(d);
    }

    fn measureDivider(_: *const Widget) Error!Widget.Size {
        return .{ .w = 2, .h = 4 };
    }

    fn drawDivider(w: *Widget, c: *Canvas) Error!void {
        const y = (w.rect.h - 2) >> 1;
        c.color = .gray33;
        c.fillRect(.init(0, y, w.rect.w, 1));
        c.color = .gray99;
        c.fillRect(.init(0, y + 1, w.rect.w, 1));
    }
};

fn ignore(_: *Widget, _: event.Event) bool {
    return false;
}

/// Only what widgets in the rows of a Browser have to know.
fn passOn(w: *Widget, e: event.Event) bool {
    switch (e) {
        .show, .hide, .activate, .deactivate => for (w.asGroup().?.children.items) |child| {
            _ = child.send(e);
        },
        else => {},
    }
    return false;
}

/// If it only shows something, and the menu or browser does the rest.
pub fn isPlain(w: *const Widget) bool {
    return w.vtable.handle == &ignore or w.vtable.handle == &passOn;
}

/// The group of a Submenu.
pub fn rowsIn(w: *Widget) ?*Group {
    return if (isPlain(w)) w.asGroup() else null;
}

/// How big a widget wants to be in a menu with this style.
pub fn measure(w: *Widget, menu_style: *const Style) Error!Widget.Size {
    var chain: Chain = undefined;
    const saved = w.style;
    defer w.style = saved;
    w.style = chain.link(w, menu_style, false);
    return w.measure();
}

fn measureItem(w: *const Widget) Error!Widget.Size {
    const s = w.style;
    const size = s.get(.text_size);
    var out: Widget.Size = .{ .w = 0, .h = 0 };
    if (0 < w.label.len) {
        out = try label_text.measureWith(s.get(.text_font), size, w.label, 0, w.flags);
        out.w += @intFromFloat(size / 2);
        out.h += @intFromFloat(s.get(.leading));
    }
    if (w.image) |image| {
        const i = image.measure(.{ .w = 0, .h = 0 });
        out = .{ .w = out.w + i.w, .h = @max(out.h, i.h) };
    }
    out.w += if (w.type == .toggle or w.type == .radio) @as(i32, @intFromFloat(size)) + 8 else 6;
    return out;
}

/// Puts the style of the menu below that of the item.
const Chain = struct {
    base: Style,
    own: Style,

    fn link(chain: *Chain, w: *const Widget, menu_style: *const Style, in_bar: bool) *const Style {
        chain.base = default_style;
        chain.base.parent = menu_style;
        if (in_bar) {
            chain.base.box = menu_style.get(.button_box);
            const highlight = menu_style.get(.highlight_color);
            chain.base.selection_color = if (highlight != .none) highlight else menu_style.get(.color);
            if (highlight == .none) chain.base.selection_text_color = menu_style.get(.text_color);
        }
        if (w.style == &default_style) return &chain.base;
        chain.own = w.style.*;
        if (chain.own.parent == &default_style) chain.own.parent = &chain.base;
        return &chain.own;
    }
};

pub const Look = struct {
    selected: bool = false,
    pushed: bool = false,
    in_bar: bool = false,
    inactive: bool = false,
};

/// Draws any widget as part of a menu.
pub fn draw(w: *Widget, c: *Canvas, r: Rectangle, menu_style: *const Style, look: Look) Error!void {
    var chain: Chain = undefined;
    const saved = .{ w.rect, w.flags, w.style };
    defer w.rect, w.flags, w.style = saved;
    w.style = chain.link(w, menu_style, look.in_bar);
    w.rect = r;
    w.flags.selected = look.selected and !w.flags.output and !w.flags.inactive;
    w.flags.highlight = w.flags.selected;
    w.flags.pushed = look.pushed;
    w.flags.inactive_r = w.flags.inactive or look.inactive;
    if (look.in_bar) w.flags = w.flags.without(.align_mask);
    try c.pushMatrix();
    defer c.popMatrix();
    c.translate(r.x, r.y);
    try w.draw(c);
    w.damage = .{};
}

fn drawItem(w: *Widget, c: *Canvas) Error!void {
    c.setStyle(w.style, w.flags.without(.{ .output = true, .state = true }));
    if (w.flags.selected) {
        c.background = w.style.get(.selection_color);
        c.color = w.style.get(.selection_text_color).contrast(c.background);
    }
    const box = w.style.get(.box);
    const all: Rectangle = .sized(w.rect.w, w.rect.h);
    try box.draw(c, all);
    const inside = box.inset(w.flags, all);
    var r = inside;
    if (w.type == .toggle or w.type == .radio) {
        const size = @as(i32, @intFromFloat(w.style.get(.text_size))) + 2;
        const mark = Widget.placedIn(.init(r.x + 3, r.y + ((r.h - size) >> 1), size, size), inside);
        if (w.type == .radio) try drawRadioMark(c, mark, w.flags.state) else try drawCheckMark(c, mark, w.flags.state);
        r.setLeft(r.x + size + 3);
        r = Widget.placedIn(r, inside);
    }
    try w.drawLabelIn(c, r, w.flags);
}

/// A small box, checked or not.
pub fn drawCheckMark(c: *Canvas, r: Rectangle, on: bool) Error!void {
    const saved = .{ c.color, c.background };
    defer c.color, c.background = saved;
    c.background = .white;
    c.color = if (c.flags.inactive_r) .gray60 else .black;
    try drawCheckIn(c, r, on, &boxes.down.symbol);
}

/// With the current colors.
pub fn drawCheckIn(c: *Canvas, r: Rectangle, on: bool, box: *const Symbol) Error!void {
    try box.draw(c, r);
    if (!on) return;
    // Three pixels thick, down and then up again.
    const i = r.inset(3);
    const turn = @divTrunc(i.w, 3);
    if (c.density != 1) {
        const left: f32 = @floatFromInt(i.x);
        const low: f32 = @floatFromInt(i.bottom());
        const w: f32 = @floatFromInt(i.w);
        const t: f32 = @floatFromInt(turn);
        for ([_][2]f32{ .{ 0, -3 - t }, .{ t, -3 }, .{ w, -3 - (w - t) }, .{ w, t - w }, .{ t, 0 }, .{ 0, -t } }) |p| try c.addVertex(left + p[0], low + p[1]);
        return c.fillPath();
    }
    var x: i32 = 0;
    while (x < i.w) : (x += 1) {
        const y = i.bottom() - 3 - (if (x < turn) turn - x else x - turn);
        c.fillRect(.init(i.x + x, y, 1, 3));
    }
}

pub fn drawRadioMark(c: *Canvas, r: Rectangle, on: bool) Error!void {
    const saved = .{ c.color, c.background };
    defer c.color, c.background = saved;
    c.background = .white;
    c.color = if (c.flags.inactive_r) .gray60 else .black;
    try drawRadioIn(c, r, on, &boxes.round_down.symbol);
}

/// With the current colors.
pub fn drawRadioIn(c: *Canvas, r: Rectangle, on: bool, box: *const Symbol) Error!void {
    try box.draw(c, r);
    if (!on) return;
    const i = r.inset(4);
    try c.addArc(@floatFromInt(i.x), @floatFromInt(i.y), @floatFromInt(i.w), @floatFromInt(i.h), 0, 360);
    try c.fillPath();
}

pub const Arrow = enum { up, down, left, right };

/// A triangle.
pub fn drawArrow(c: *Canvas, r: Rectangle, direction: Arrow) Error!void {
    const n = @divTrunc(@min(r.w, r.h) + 2, 3);
    const flat = direction == .up or direction == .down;
    const x = r.x + ((r.w - if (flat) 2 * n else n) >> 1);
    const y = r.y + ((r.h - if (flat) n else 2 * n) >> 1);
    // Rows of units would look like stairs.
    if (c.density != 1) {
        const left: f32 = @floatFromInt(x);
        const top: f32 = @floatFromInt(y);
        const h: f32 = @floatFromInt(n);
        const w = 2 * h - 1;
        const corners: [3][2]f32 = switch (direction) {
            .down => .{ .{ 0, 0 }, .{ w, 0 }, .{ w / 2, h } },
            .up => .{ .{ 0, h }, .{ w, h }, .{ w / 2, 0 } },
            .right => .{ .{ 0, 0 }, .{ 0, w }, .{ h, w / 2 } },
            .left => .{ .{ h, 0 }, .{ h, w }, .{ 0, w / 2 } },
        };
        for (corners) |p| try c.addVertex(left + p[0], top + p[1]);
        return c.fillPath();
    }
    var i: i32 = 0;
    while (i < n) : (i += 1) {
        const length = 2 * (n - i) - 1;
        c.fillRect(switch (direction) {
            .down => .init(x + i, y + i, length, 1),
            .up => .init(x + i, y + n - 1 - i, length, 1),
            .right => .init(x + i, y + i, 1, length),
            .left => .init(x + n - 1 - i, y + i, 1, length),
        });
    }
}
