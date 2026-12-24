// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A line with texts at the left, in the center and at the right, usually at the
//! bottom of a window: in a layout with fixed(), or in a PackedGroup.

const std = @import("std");
const app = @import("app.zig");
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Symbol = @import("Symbol.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const label_text = @import("label.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const StatusBar = @This();

const Error = Widget.Error;

pub var default_style: Style = .{ .parent = &Style.default, .box = &boxes.thin_down.symbol, .color = .gray75, .label_size = 10 };

pub const Position = enum { left, center, right };

widget: Widget,
texts: [3][]u8 = @splat(&.{}),
/// Around each of the texts, if there is one.
text_boxes: [3]*const Symbol = @splat(&boxes.flat.symbol),

const vtable: Widget.VTable = .{ .draw = draw, .measure = measure, .destroy = destroy };

pub fn create(parent: *Group, rect: Rectangle) Error!*StatusBar {
    const s = try app.gpa.create(StatusBar);
    s.* = .{ .widget = .{ .vtable = &vtable, .rect = rect, .style = &default_style, .flags = .{ .output = true }, .side = .bottom } };
    errdefer s.widget.destroy();
    try parent.add(&s.widget);
    return s;
}

fn from(w: *Widget) *StatusBar {
    return @alignCast(@fieldParentPtr("widget", w));
}

fn destroy(w: *Widget) void {
    const s = from(w);
    for (s.texts) |t| app.gpa.free(t);
    w.deinit();
    app.gpa.destroy(s);
}

/// The text is shown as it is, without looking for & and @ in it.
pub fn set(s: *StatusBar, position: Position, comptime format: []const u8, args: anytype) Error!void {
    const new = try std.fmt.allocPrint(app.gpa, format, args);
    const old = &s.texts[@backingInt(position)];
    if (std.mem.eql(u8, old.*, new)) return app.gpa.free(new);
    app.gpa.free(old.*);
    old.* = new;
    s.widget.redraw();
}

pub fn text(s: *const StatusBar, position: Position) []const u8 {
    return s.texts[@backingInt(position)];
}

pub fn setBox(s: *StatusBar, position: Position, box: *const Symbol) void {
    s.text_boxes[@backingInt(position)] = box;
    s.widget.redraw();
}

/// Does not depend on the texts, or the window would change size with them.
fn measure(w: *const Widget) Error!Widget.Size {
    const line: i32 = @intFromFloat(w.style.get(.label_size) + w.style.get(.leading));
    return w.withPadding(.{ .w = 100, .h = line }, w.style.get(.box));
}

fn draw(w: *Widget, c: *Canvas) Error!void {
    const s = from(w);
    w.flags.highlight = false;
    try w.drawBox(c);
    const all = w.style.get(.box).inset(.{}, .sized(w.rect.w, w.rect.h)).inset(2);
    // The one at the right is the last to be cut off.
    var end = all.right();
    for ([_]Position{ .right, .center, .left }) |position| {
        const t = s.text(position);
        if (t.len == 0) continue;
        const size = try label_text.measureWith(w.style.get(.label_font), w.style.get(.label_size), t, 0, .{ .raw_label = true });
        const width = size.w + 8;
        var r: Rectangle = .init(all.x, all.y, width, all.h);
        switch (position) {
            .left => {},
            .center => r.x = @max(all.x, all.x + @divTrunc(all.w - width, 2)),
            .right => r.x = @max(all.x, all.right() - width),
        }
        r.w = @min(width, end - r.x);
        if (r.w <= 0) continue;
        end = r.x;
        c.setStyle(w.style, .{ .output = true, .inactive_r = !w.reallyActive() });
        const color = c.color;
        c.background = w.style.get(.color);
        const box = s.text_boxes[@backingInt(position)];
        const at = Widget.placedIn(r, all);
        try box.draw(c, at);
        c.color = color;
        try c.pushClip(at);
        defer c.popClip();
        try label_text.drawText(c, t, Widget.placedIn(.init(at.x + 4, at.y, size.w, at.h), at), .{ .raw_label = true, .align_left = true });
    }
}
