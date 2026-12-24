// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows one of several pictures, depending on the state of the widget: such as another
//! one while a button is on, or while the mouse points at it. Use it like any other
//! symbol, for Widget.image or as a box:
//!
//!     const picture: StateImage = .init(&off.symbol, &.{
//!         .{ .flags = .{ .state = true }, .symbol = &on.symbol },
//!         .{ .flags = .{ .inactive_r = true }, .symbol = &dim.symbol },
//!         .{ .flags = .{ .inactive_r = true, .state = true }, .symbol = &dim_on.symbol },
//!     });

const Canvas = @import("Canvas.zig");
const Symbol = @import("Symbol.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Flags = @import("flags.zig").Flags;
const StateImage = @This();

pub const State = struct {
    /// Those that must be on. The most useful are state, pushed, highlight, focused
    /// and inactive_r.
    flags: Flags,
    symbol: *const Symbol,
};

symbol: Symbol,
/// If no other fits. Also gives the size, so all should have the same.
base: *const Symbol,
/// The last one that fits is shown. Not owned, like all the symbols.
states: []const State,

pub fn init(base: *const Symbol, states: []const State) StateImage {
    return .{
        .symbol = .{
            .vtable = &.{ .draw = draw, .inset = inset, .measure = measure, .overlay = overlay },
            .insets = base.insets,
            .fills_rectangle = base.fills_rectangle,
        },
        .base = base,
        .states = states,
    };
}

pub fn current(i: *const StateImage, flags: Flags) *const Symbol {
    var n = i.states.len;
    while (0 < n) {
        n -= 1;
        const s = i.states[n];
        if (flags.with(s.flags) == flags) return s.symbol;
    }
    return i.base;
}

fn from(s: *const Symbol) *const StateImage {
    return @alignCast(@fieldParentPtr("symbol", s));
}

fn draw(s: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
    try from(s).current(c.flags).draw(c, r);
}

fn inset(s: *const Symbol, flags: Flags, r: Rectangle) Rectangle {
    return from(s).current(flags).inset(flags, r);
}

fn measure(s: *const Symbol, space: Symbol.Size) Symbol.Size {
    return from(s).base.measure(space);
}

fn overlay(s: *const Symbol, c: *Canvas, r: Rectangle) Canvas.Error!void {
    try from(s).current(c.flags).overlay(c, r);
}
