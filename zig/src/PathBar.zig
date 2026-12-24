// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows a directory as a row of buttons, one for each directory it is in. A
//! click on one goes there. If there is not enough room the first ones are left
//! out.

const std = @import("std");
const app = @import("app.zig");
const Canvas = @import("Canvas.zig");
const Event = @import("event.zig").Event;
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const label_text = @import("label.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const PathBar = @This();

const Error = Widget.Error;

pub var default_style: Style = .{ .parent = &Style.default, .box = &@import("boxes.zig").none.symbol };

const Part = struct {
    /// Up to where in the path.
    end: usize,
    name: []const u8,
    x: i32 = 0,
    w: i32 = 0,
};

widget: Widget,
path: []u8 = &.{},
parts: []Part = &.{},
/// What was clicked last, as a length of the path.
chosen_end: usize = 0,
pushed: ?usize = null,

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .destroy = destroy };

pub fn create(parent: *Group, rect: Rectangle) Error!*PathBar {
    const b = try app.gpa.create(PathBar);
    b.* = .{ .widget = .{ .vtable = &vtable, .rect = rect, .style = &default_style } };
    errdefer b.widget.destroy();
    try parent.add(&b.widget);
    return b;
}

fn from(w: *Widget) *PathBar {
    return @alignCast(@fieldParentPtr("widget", w));
}

fn destroy(w: *Widget) void {
    const b = from(w);
    app.gpa.free(b.path);
    app.gpa.free(b.parts);
    w.deinit();
    app.gpa.destroy(b);
}

/// An absolute path. Copies it.
pub fn setPath(b: *PathBar, path: []const u8) Error!void {
    const copy = try app.gpa.dupe(u8, path);
    errdefer app.gpa.free(copy);
    var parts: std.ArrayList(Part) = .empty;
    errdefer parts.deinit(app.gpa);
    var it = std.fs.path.componentIterator(copy);
    if (it.root()) |root| try parts.append(app.gpa, .{ .end = root.len, .name = root });
    while (it.next()) |part| try parts.append(app.gpa, .{ .end = part.path.len, .name = part.name });
    const all = try parts.toOwnedSlice(app.gpa);
    app.gpa.free(b.path);
    app.gpa.free(b.parts);
    b.path = copy;
    b.parts = all;
    b.pushed = null;
    b.widget.redraw();
}

/// The directory that was clicked, for the callback. Valid until setPath().
pub fn chosen(b: *const PathBar) []const u8 {
    return b.path[0..b.chosen_end];
}

fn partWidth(w: *const Widget, name: []const u8) Error!i32 {
    const size = try label_text.measureWith(w.style.get(.label_font), w.style.get(.label_size), name, 0, .{ .raw_label = true });
    return size.w + 12;
}

fn measure(w: *const Widget) Error!Widget.Size {
    const line: i32 = @intFromFloat(w.style.get(.label_size) + w.style.get(.leading));
    return .{ .w = 200, .h = line + 11 };
}

fn place(b: *PathBar) Error!void {
    var total: i32 = 0;
    for (b.parts) |*p| {
        p.w = try partWidth(&b.widget, p.name);
        total += p.w;
    }
    // The last one is always there.
    for (b.parts, 1..) |*p, n| {
        if (total <= b.widget.rect.w or n == b.parts.len) break;
        total -= p.w;
        p.w = 0;
    }
    var x: i32 = 0;
    for (b.parts) |*p| {
        p.w = @min(p.w, b.widget.rect.w - x);
        p.x = b.widget.placed(.init(x, 0, p.w, 0)).x;
        x += p.w;
    }
}

fn partAtMouse(b: *const PathBar) ?usize {
    return for (b.parts, 0..) |p, i| {
        if (Widget.eventInside(.init(p.x, 0, p.w, b.widget.rect.h))) break i;
    } else null;
}

fn handle(w: *Widget, e: Event) bool {
    const b = from(w);
    switch (e) {
        .push, .drag => {
            if (e == .push and w.isPushed()) return true;
            const at = b.partAtMouse();
            if (at != b.pushed) w.redraw();
            b.pushed = at;
            return true;
        },
        .release => {
            if (w.isPushed()) return true;
            const at = b.pushed orelse return true;
            b.pushed = null;
            w.redraw();
            b.chosen_end = b.parts[at].end;
            w.doCallback();
            return true;
        },
        else => return Widget.handleDefault(w, e),
    }
}

fn draw(w: *Widget, c: *Canvas) Error!void {
    const b = from(w);
    try b.place();
    try w.drawBackground(c);
    const box = w.style.get(.button_box);
    for (b.parts, 0..) |p, i| if (0 < p.w) {
        const r: Rectangle = .init(p.x, 0, p.w, w.rect.h);
        c.setStyle(w.style, .{ .output = true, .pushed = b.pushed == i, .inactive_r = !w.reallyActive() });
        c.background = w.style.get(.button_color);
        try box.draw(c, r);
        c.color = w.style.get(.label_color);
        // Where we are.
        if (i + 1 == b.parts.len) c.font = c.font.bold();
        const inside = box.inset(c.flags, r);
        try c.pushClip(inside);
        defer c.popClip();
        try label_text.drawText(c, p.name, inside, .{ .raw_label = true });
    };
}
