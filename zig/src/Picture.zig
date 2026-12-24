// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows a picture, at its own size or smaller if there is less room. A GIF with several frames moves,
//! but only while it can be seen.

const std = @import("std");
const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const MovingImage = @import("MovingImage.zig");
const images = @import("image.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Picture = @This();

const Error = Widget.Error;

/// With another box than boxes.none a moving picture need not draw what is around it again.
pub var default_style: Style = .{ .parent = &Style.default, .box = &boxes.flat.symbol };

widget: Widget,
/// Whether it repeats, and how far it is.
moving: MovingImage = .{},
/// If it moves, as long as there are frames left. Change it with play() and pause().
plays: bool = true,
/// For the next frame. Only drawing starts this, so nothing happens while the picture cannot be seen.
is_waiting: bool = false,

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .destroy = destroy };

/// Calls back when a moving picture has come to its end.
pub fn create(group: *Group, rect: Rectangle) Error!*Picture {
    const p = try app.gpa.create(Picture);
    p.* = .{ .widget = .{ .vtable = &vtable, .rect = rect, .style = &default_style } };
    errdefer p.widget.destroy();
    try group.add(&p.widget);
    return p;
}

fn from(w: *Widget) *Picture {
    return @alignCast(@fieldParentPtr("widget", w));
}

fn destroy(w: *Widget) void {
    const p = from(w);
    p.moving.deinit();
    w.deinit();
    app.gpa.destroy(p);
}

/// A PNG, GIF or JPEG file, which is copied if need be. If it cannot be read the old picture stays.
pub fn setBytes(p: *Picture, bytes: []const u8) images.Error!void {
    p.replace(try .init(bytes));
}

/// Shows nothing.
pub fn clear(p: *Picture) void {
    p.replace(.{});
}

fn replace(p: *Picture, new: MovingImage) void {
    const repeats = p.moving.repeats;
    p.moving.deinit();
    p.moving = new;
    p.moving.repeats = repeats;
    p.stopWaiting();
    p.widget.relayout();
    p.widget.redrawBehind();
}

/// What is shown now. Only valid until the next frame or picture.
pub fn image(p: *const Picture) ?images.Image {
    return p.moving.image();
}

/// Goes on, or begins again if it was at the end.
pub fn play(p: *Picture) Error!void {
    p.plays = true;
    if (p.moving.isAtEnd()) try p.restart();
    p.widget.redrawBehind();
}

/// Stays at this frame.
pub fn pause(p: *Picture) void {
    p.plays = false;
    p.stopWaiting();
}

/// Shows the first frame. It goes on from there if it plays.
pub fn restart(p: *Picture) Error!void {
    p.stopWaiting();
    try p.moving.restart();
    p.widget.redrawBehind();
}

/// Shows the next frame, also while it is paused. After the last one comes the first again. False if it does
/// not move.
pub fn step(p: *Picture) Error!bool {
    if (!try p.moving.step()) return false;
    p.stopWaiting();
    p.widget.redrawBehind();
    return true;
}

fn stopWaiting(p: *Picture) void {
    p.is_waiting = false;
    p.widget.removeTimeout();
}

fn waitForNext(p: *Picture) Error!void {
    if (!p.plays or p.is_waiting) return;
    const left = p.moving.untilNext() orelse return;
    p.is_waiting = true;
    try p.widget.addTimeout(@as(f64, @floatFromInt(left)) / std.time.ns_per_s);
}

fn advance(p: *Picture) Error!void {
    if (!p.is_waiting) return;
    p.is_waiting = false;
    if (try p.moving.goOn()) p.widget.redrawBehind() else p.widget.doCallback();
}

fn handle(w: *Widget, e: Event) bool {
    if (e == .timeout) {
        from(w).advance() catch |err| app.fail(err);
        return true;
    }
    return Widget.handleDefault(w, e);
}

fn measure(w: *const Widget) Error!Widget.Size {
    const i = from(@constCast(w)).image();
    const inside = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    return .{
        .w = (if (i) |v| @as(i32, @intCast(v.width)) else 0) + 1000 - inside.w,
        .h = (if (i) |v| @as(i32, @intCast(v.height)) else 0) + 1000 - inside.h,
    };
}

fn draw(w: *Widget, c: *Canvas) Error!void {
    const p = from(w);
    w.flags.highlight = false;
    try w.drawBox(c);
    const r = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    if (r.isEmpty()) return;
    try c.pushClip(r);
    defer c.popClip();
    if (p.image()) |i| try drawIn(c, i, r);
    try p.waitForNext();
}

/// In the middle, and never larger than it is.
pub fn drawIn(c: *Canvas, picture: images.Image, r: Rectangle) Error!void {
    const iw: i64 = picture.width;
    const ih: i64 = picture.height;
    if (iw == 0 or ih == 0 or r.w <= 0 or r.h <= 0) return;
    var w = iw;
    var h = ih;
    if (r.w < w) {
        w = r.w;
        h = @max(1, @divTrunc(ih * w, iw));
    }
    if (r.h < h) {
        h = r.h;
        w = @max(1, @divTrunc(iw * h, ih));
    }
    const place: Rectangle = .init(r.x + @divTrunc(r.w - @as(i32, @intCast(w)), 2), r.y + @divTrunc(r.h - @as(i32, @intCast(h)), 2), @intCast(w), @intCast(h));
    // As many pixels as there are, if the picture has them.
    const d = c.transform(place);
    if (iw <= d.w or ih <= d.h) return c.drawImageIn(picture.rgba, picture.width, place);
    w = d.w;
    h = d.h;
    const small = try app.gpa.alloc([4]u8, @intCast(w * h));
    defer app.gpa.free(small);
    for (small, 0..) |*pixel, i| {
        const x = @mod(@as(i64, @intCast(i)), w);
        const y = @divTrunc(@as(i64, @intCast(i)), w);
        pixel.* = average(picture, @divTrunc(x * iw, w), @divTrunc(y * ih, h), @divTrunc((x + 1) * iw, w), @divTrunc((y + 1) * ih, h));
    }
    c.drawImageIn(std.mem.sliceAsBytes(small), @intCast(w), place);
}

/// Looks at no more than 4 by 4 places in there.
fn average(picture: images.Image, x0: i64, y0: i64, x1: i64, y1: i64) [4]u8 {
    const nx = std.math.clamp(x1 - x0, 1, 4);
    const ny = std.math.clamp(y1 - y0, 1, 4);
    var sum: [4]u32 = @splat(0);
    var j: i64 = 0;
    while (j < ny) : (j += 1) {
        var i: i64 = 0;
        while (i < nx) : (i += 1) {
            const x = x0 + @divTrunc(i * @max(1, x1 - x0), nx);
            const y = y0 + @divTrunc(j * @max(1, y1 - y0), ny);
            const s = picture.rgba[@intCast(4 * (y * picture.width + x))..][0..4];
            for (0..3) |k| sum[k] += @as(u32, s[k]) * s[3];
            sum[3] += s[3];
        }
    }
    const a = sum[3];
    if (a == 0) return @splat(0);
    return .{ @intCast(sum[0] / a), @intCast(sum[1] / a), @intCast(sum[2] / a), @intCast(a / @as(u32, @intCast(nx * ny))) };
}
