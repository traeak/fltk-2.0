// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A picture from a file and when its next frame is due, if it has several. For widgets that show some: they
//! ask untilNext() whenever they draw it, so that nothing happens while it cannot be seen. Picture
//! is such a widget. An ImageSymbol does it without one.

const std = @import("std");
const app = @import("app.zig");
const gif = @import("gif.zig");
const images = @import("image.zig");
const MovingImage = @This();

pub const Repeats = union(enum) {
    /// What the file says.
    file,
    forever,
    /// So often after the first time.
    times: u16,
};

content: union(enum) {
    nothing,
    still: images.Image,
    moving: struct { bytes: []u8, frames: gif.Frames },
} = .nothing,
repeats: Repeats = .file,
/// How often it was shown to the end.
rounds: u32 = 0,
/// When the next frame is due.
due: ?i96 = null,

/// Of a PNG, GIF or JPEG file, which is copied if need be.
pub fn init(bytes: []const u8) images.Error!MovingImage {
    if (images.formatOf(bytes) != .gif) return .{ .content = .{ .still = try images.decode(app.gpa, bytes) } };
    const copy = try app.gpa.dupe(u8, bytes);
    errdefer app.gpa.free(copy);
    var frames: gif.Frames = try .init(app.gpa, copy);
    errdefer frames.deinit();
    if (try frames.next()) {
        try frames.restart();
        return .{ .content = .{ .moving = .{ .bytes = copy, .frames = frames } } };
    }
    app.gpa.free(frames.saved);
    app.gpa.free(copy);
    return .{ .content = .{ .still = frames.image } };
}

pub fn deinit(m: *MovingImage) void {
    switch (m.content) {
        .nothing => {},
        .still => |i| i.deinit(app.gpa),
        .moving => |*c| {
            c.frames.deinit();
            app.gpa.free(c.bytes);
        },
    }
    m.* = .{};
}

/// What is to be shown now. Only valid until the next frame.
pub fn image(m: *const MovingImage) ?images.Image {
    return switch (m.content) {
        .nothing => null,
        .still => |i| i,
        .moving => |c| c.frames.image,
    };
}

/// Has shown all frames as often as it should.
pub fn isAtEnd(m: *const MovingImage) bool {
    if (m.content != .moving) return false;
    const wanted: ?u16 = switch (m.repeats) {
        .file => m.content.moving.frames.repeats,
        .forever => null,
        .times => |n| n,
    };
    return (wanted orelse return false) < m.rounds;
}

/// Back to the first frame.
pub fn restart(m: *MovingImage) error{OutOfMemory}!void {
    m.rounds = 0;
    m.due = null;
    if (m.content == .moving) try m.content.moving.frames.restart();
}

/// To the next frame at once. After the last one comes the first again. False if it does not move.
pub fn step(m: *MovingImage) error{OutOfMemory}!bool {
    if (m.content != .moving) return false;
    const f = &m.content.moving.frames;
    if (!try f.next()) try f.restart();
    m.due = null;
    return true;
}

/// How long this frame is shown. Many files say 0 or 1 and rely on this, as browsers do the same.
fn duration(m: *const MovingImage) i96 {
    const hundredths: i96 = m.content.moving.frames.delay;
    return (if (hundredths < 2) 10 else hundredths) * 10 * std.time.ns_per_ms;
}

/// Nanoseconds until goOn() should be called, or null if there is no need for that.
pub fn untilNext(m: *MovingImage) ?i96 {
    if (m.content != .moving or m.isAtEnd()) return null;
    const now = app.now();
    // Counts from when this frame was due, but does not hurry after a long time.
    if (m.due == null or m.due.? < now - 50 * std.time.ns_per_ms) m.due = now + m.duration();
    return @max(0, m.due.? - now);
}

pub fn isDue(m: *const MovingImage) bool {
    return (m.due orelse return false) <= app.now();
}

/// Shows the next frame, now that the time is over. False if there is none; then the last one stays.
pub fn goOn(m: *MovingImage) error{OutOfMemory}!bool {
    const f = &m.content.moving.frames;
    if (!try f.next()) {
        m.rounds +|= 1;
        if (m.isAtEnd()) {
            m.due = null;
            return false;
        }
        try f.restart();
    }
    if (m.due) |*due| due.* += m.duration();
    return true;
}
