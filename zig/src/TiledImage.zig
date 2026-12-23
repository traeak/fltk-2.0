// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Repeats another symbol, usually an image, from the top left until the area is full.
//! As the box of a widget it makes a background. It has no size of its own.

const Canvas = @import("Canvas.zig");
const Symbol = @import("Symbol.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const TiledImage = @This();

symbol: Symbol = .{ .vtable = &.{ .draw = draw } },
/// Not owned.
image: *const Symbol,

pub fn init(image: *const Symbol) TiledImage {
    return .{ .image = image };
}

fn draw(s: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
    const t: *const TiledImage = @alignCast(@fieldParentPtr("symbol", s));
    const size = t.image.measure(.{ .w = r.w, .h = r.h });
    if (size.w <= 0 or size.h <= 0) return;
    try c.pushClip(r);
    defer c.popClip();
    var y = r.y;
    while (y < r.bottom()) : (y += size.h) {
        if (!c.isVisible(.init(r.x, y, r.w, size.h))) continue;
        var x = r.x;
        while (x < r.right()) : (x += size.w) {
            const at: Rectangle = .init(x, y, size.w, size.h);
            if (c.isVisible(at)) try t.image.draw(c, at);
        }
    }
}
