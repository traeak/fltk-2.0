// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

const Flags = @import("flags.zig").Flags;

/// A plain value: widgets have one, they are not one.
pub const Rectangle = struct {
    x: i32 = 0,
    y: i32 = 0,
    w: i32 = 0,
    h: i32 = 0,

    pub fn init(x: i32, y: i32, w: i32, h: i32) Rectangle {
        return .{ .x = x, .y = y, .w = w, .h = h };
    }

    pub fn sized(w: i32, h: i32) Rectangle {
        return .{ .w = w, .h = h };
    }

    /// A w by h rectangle placed in or against `outer` as the alignment says.
    pub fn aligned(outer: Rectangle, w: i32, h: i32, flags: Flags) Rectangle {
        var out: Rectangle = .sized(w, h);
        if (flags.align_left) {
            out.x = if (flags.align_right and outer.w < w) outer.right() - w else outer.x;
        } else if (flags.align_right) {
            out.x = outer.right() - w;
        } else {
            out.x = outer.x + ((outer.w - w) >> 1);
        }
        if (flags.align_top) {
            out.y = if (flags.align_bottom and outer.h < h) outer.bottom() - h else outer.y;
        } else if (flags.align_bottom) {
            out.y = outer.bottom() - h;
        } else {
            out.y = outer.y + ((outer.h - h) >> 1);
        }
        return out;
    }

    pub fn right(r: Rectangle) i32 {
        return r.x + r.w;
    }
    pub fn bottom(r: Rectangle) i32 {
        return r.y + r.h;
    }
    /// The largest square in the middle of it.
    pub fn square(r: Rectangle) Rectangle {
        const size = @min(r.w, r.h);
        return .init(r.x + ((r.w - size) >> 1), r.y + ((r.h - size) >> 1), size, size);
    }
    pub fn centerX(r: Rectangle) i32 {
        return r.x + (r.w >> 1);
    }
    pub fn centerY(r: Rectangle) i32 {
        return r.y + (r.h >> 1);
    }
    pub fn isEmpty(r: Rectangle) bool {
        return r.w <= 0 or r.h <= 0;
    }
    pub fn contains(r: Rectangle, x: i32, y: i32) bool {
        return r.x <= x and r.y <= y and x < r.right() and y < r.bottom();
    }
    pub fn eql(a: Rectangle, b: Rectangle) bool {
        return a.x == b.x and a.y == b.y and a.w == b.w and a.h == b.h;
    }

    pub fn moved(r: Rectangle, dx: i32, dy: i32) Rectangle {
        return .init(r.x + dx, r.y + dy, r.w, r.h);
    }
    /// As seen in a mirror that shows `outer` in the same place.
    pub fn mirroredIn(r: Rectangle, outer: Rectangle) Rectangle {
        return .init(outer.x + outer.right() - r.right(), r.y, r.w, r.h);
    }
    pub fn inset(r: Rectangle, d: i32) Rectangle {
        return .init(r.x + d, r.y + d, r.w - 2 * d, r.h - 2 * d);
    }

    // These move one edge and leave the opposite one where it is.
    pub fn setLeft(r: *Rectangle, v: i32) void {
        r.w -= v - r.x;
        r.x = v;
    }
    pub fn setTop(r: *Rectangle, v: i32) void {
        r.h -= v - r.y;
        r.y = v;
    }
    pub fn setRight(r: *Rectangle, v: i32) void {
        r.w = v - r.x;
    }
    pub fn setBottom(r: *Rectangle, v: i32) void {
        r.h = v - r.y;
    }

    pub fn intersect(a: Rectangle, b: Rectangle) Rectangle {
        const x = @max(a.x, b.x);
        const y = @max(a.y, b.y);
        const w = @min(a.right(), b.right()) - x;
        const h = @min(a.bottom(), b.bottom()) - y;
        if (w <= 0 or h <= 0) return .{ .x = x, .y = y };
        return .init(x, y, w, h);
    }

    /// The smallest rectangle around both; empty rectangles are ignored.
    pub fn merge(a: Rectangle, b: Rectangle) Rectangle {
        if (b.isEmpty()) return a;
        if (a.isEmpty()) return b;
        const x = @min(a.x, b.x);
        const y = @min(a.y, b.y);
        return .init(x, y, @max(a.right(), b.right()) - x, @max(a.bottom(), b.bottom()) - y);
    }
};

/// How far a box's border reaches in from each edge.
pub const Insets = struct {
    left: i32 = 0,
    top: i32 = 0,
    right: i32 = 0,
    bottom: i32 = 0,

    pub fn all(d: i32) Insets {
        return .{ .left = d, .top = d, .right = d, .bottom = d };
    }

    pub fn apply(i: Insets, r: Rectangle) Rectangle {
        return .init(r.x + i.left, r.y + i.top, r.w - i.left - i.right, r.h - i.top - i.bottom);
    }
};

test "aligned, merge and intersect" {
    const expect = @import("std").testing.expect;
    const outer: Rectangle = .init(10, 10, 100, 50);
    try expect(outer.aligned(20, 10, .{}).eql(.init(50, 30, 20, 10)));
    try expect(outer.aligned(20, 10, .{ .align_right = true, .align_bottom = true }).eql(.init(90, 50, 20, 10)));
    try expect(outer.intersect(.init(0, 0, 20, 20)).eql(.init(10, 10, 10, 10)));
    try expect(outer.intersect(.init(200, 0, 20, 20)).isEmpty());
    try expect(outer.merge(.init(0, 0, 1, 1)).eql(.init(0, 0, 110, 60)));
}
