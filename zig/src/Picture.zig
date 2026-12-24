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
const gif = @import("gif.zig");
const images = @import("image.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Picture = @This();

const Error = Widget.Error;

/// With another box than boxes.none a moving picture need not draw what is around it again.
pub var default_style: Style = .{ .parent = &Style.default, .box = &boxes.flat.symbol };

pub const Repeats = union(enum) {
    /// What the file says.
    file,
    forever,
    /// So often after the first time.
    times: u16,
};

const Content = union(enum) {
    nothing,
    still: images.Image,
    moving: struct { bytes: []u8, frames: gif.Frames },

    fn deinit(c: *Content) void {
        switch (c.*) {
            .nothing => {},
            .still => |i| i.deinit(app.gpa),
            .moving => |*m| {
                m.frames.deinit();
                app.gpa.free(m.bytes);
            },
        }
        c.* = .nothing;
    }
};

widget: Widget,
content: Content = .nothing,
/// If it moves, as long as there are frames left. Change it with play() and pause().
plays: bool = true,
repeats: Repeats = .file,
/// How often it was shown to the end.
rounds: u32 = 0,
/// When the next frame is due.
due: ?i96 = null,
/// For that. Only drawing starts it, so nothing happens while the picture cannot be seen.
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
    p.content.deinit();
    w.deinit();
    app.gpa.destroy(p);
}

/// A PNG, GIF or JPEG file, which is copied if need be. If it cannot be read the old picture stays.
pub fn setBytes(p: *Picture, bytes: []const u8) images.Error!void {
    const content: Content = if (images.formatOf(bytes) == .gif) moving: {
        const copy = try app.gpa.dupe(u8, bytes);
        errdefer app.gpa.free(copy);
        var frames: gif.Frames = try .init(app.gpa, copy);
        errdefer frames.deinit();
        if (try frames.next()) {
            try frames.restart();
            break :moving .{ .moving = .{ .bytes = copy, .frames = frames } };
        }
        app.gpa.free(frames.saved);
        app.gpa.free(copy);
        break :moving .{ .still = frames.image };
    } else .{ .still = try images.decode(app.gpa, bytes) };
    p.replace(content);
}

/// Shows nothing.
pub fn clear(p: *Picture) void {
    p.replace(.nothing);
}

fn replace(p: *Picture, content: Content) void {
    p.content.deinit();
    p.content = content;
    p.rounds = 0;
    p.stopWaiting();
    p.widget.relayout();
    p.widget.redrawBehind();
}

/// What is shown now. Only valid until the next frame or picture.
pub fn image(p: *const Picture) ?images.Image {
    return switch (p.content) {
        .nothing => null,
        .still => |i| i,
        .moving => |m| m.frames.image,
    };
}

/// Goes on, or begins again if it was at the end.
pub fn play(p: *Picture) Error!void {
    p.plays = true;
    if (p.isAtEnd()) try p.restart();
    p.widget.redrawBehind();
}

/// Stays at this frame.
pub fn pause(p: *Picture) void {
    p.plays = false;
    p.stopWaiting();
}

/// Shows the first frame. It goes on from there if it plays.
pub fn restart(p: *Picture) Error!void {
    p.rounds = 0;
    p.stopWaiting();
    if (p.content == .moving) try p.content.moving.frames.restart();
    p.widget.redrawBehind();
}

/// Has shown all frames as often as it should.
pub fn isAtEnd(p: *const Picture) bool {
    if (p.content != .moving) return false;
    const wanted: ?u16 = switch (p.repeats) {
        .file => p.content.moving.frames.repeats,
        .forever => null,
        .times => |n| n,
    };
    return p.rounds > wanted orelse return false;
}

/// Shows the next frame, also while it is paused. After the last one comes the first again. False if it does
/// not move.
pub fn step(p: *Picture) Error!bool {
    if (p.content != .moving) return false;
    const f = &p.content.moving.frames;
    if (!try f.next()) try f.restart();
    p.stopWaiting();
    p.widget.redrawBehind();
    return true;
}

fn stopWaiting(p: *Picture) void {
    p.due = null;
    p.is_waiting = false;
    p.widget.removeTimeout();
}

/// How long this frame is shown. Many files say 0 or 1 and rely on this, as browsers do the same.
fn duration(p: *const Picture) i96 {
    const hundredths: i96 = p.content.moving.frames.delay;
    return (if (hundredths < 2) 10 else hundredths) * 10 * std.time.ns_per_ms;
}

fn waitForNext(p: *Picture) Error!void {
    if (!p.plays or p.content != .moving or p.is_waiting or p.isAtEnd()) return;
    const now = app.now();
    // Counts from when this frame was due, but does not hurry after a long time.
    if (p.due == null or p.due.? < now - 50 * std.time.ns_per_ms) p.due = now + p.duration();
    p.is_waiting = true;
    try p.widget.addTimeout(@as(f64, @floatFromInt(@max(0, p.due.? - now))) / std.time.ns_per_s);
}

fn advance(p: *Picture) Error!void {
    if (!p.is_waiting) return;
    p.is_waiting = false;
    const f = &p.content.moving.frames;
    if (!try f.next()) {
        p.rounds +|= 1;
        if (p.isAtEnd()) {
            // The last frame stays.
            p.due = null;
            return p.widget.doCallback();
        }
        try f.restart();
    }
    p.due = p.due.? + p.duration();
    p.widget.redrawBehind();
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
    if (w > r.w) {
        w = r.w;
        h = @max(1, @divTrunc(ih * w, iw));
    }
    if (h > r.h) {
        h = r.h;
        w = @max(1, @divTrunc(iw * h, ih));
    }
    const place: Rectangle = .init(r.x + @divTrunc(r.w - @as(i32, @intCast(w)), 2), r.y + @divTrunc(r.h - @as(i32, @intCast(h)), 2), @intCast(w), @intCast(h));
    // As many pixels as there are, if the picture has them.
    const d = c.transform(place);
    if (d.w >= iw or d.h >= ih) return c.drawImageIn(picture.rgba, picture.width, place);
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
