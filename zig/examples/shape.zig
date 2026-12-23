// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A round window without a frame. The escape key or the button closes it.

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");

fn circle(c: *fltk.Canvas, r: fltk.Rectangle, _: ?*anyopaque) !void {
    try c.addArc(0, 0, @floatFromInt(r.w), @floatFromInt(r.h), 0, 360);
    try c.fillPath();
}

fn close(w: *fltk.Widget, _: ?*anyopaque) void {
    w.topWindow().?.hide();
}

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const window: *fltk.Window = try .create(260, 260, "Shape");
    defer window.destroy();
    window.setShape(.{ .draw = circle });
    try window.widget().setStyle(.color, .rgb(0x5a, 0x7a, 0xa8));
    const clock: *fltk.Clock = try .create(&window.group, .init(30, 30, 200, 200), "");
    try clock.widget.setStyle(.box, &fltk.boxes.none.symbol);
    const button: *fltk.Button = try .create(&window.group, .init(100, 228, 60, 22), "Close");
    button.widget.setCallback(close, null);
    try common.run(window);
}
