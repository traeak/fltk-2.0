// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Buttons with marks, sliders, numbers and scrolling.

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");
const row = fltk.layout.row;
const column = fltk.layout.column;
const fixed = fltk.layout.fixed;
const grow = fltk.layout.grow;
const space = fltk.layout.space;

var slider: *fltk.Slider = undefined;
var number: *fltk.ValueInput = undefined;
var bar: *fltk.ProgressBar = undefined;
var level: *fltk.ProgressBar = undefined;

/// Keeps all that show the value the same.
fn show(value: f64) void {
    slider.setValue(value);
    number.setValue(value) catch {};
    bar.setValue(value);
    level.setValue(value);
}
fn slid(_: *fltk.Widget, _: ?*anyopaque) void {
    show(slider.value());
}
fn typed(_: *fltk.Widget, _: ?*anyopaque) void {
    show(number.value());
}
fn percent(w: *fltk.Widget, _: ?*anyopaque) void {
    bar.shows_percent = w.flags.state;
    bar.widget.redraw();
}
fn quit(w: *fltk.Widget, _: ?*anyopaque) void {
    w.topWindow().?.hide();
}

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "controls");
    defer window.destroy();
    const g = &window.group;

    const check: *fltk.Button = try .createCheck(g, .{}, "Show the &percentage");
    _ = check.widget.setState(true);
    check.widget.setCallback(percent, null);
    const off: *fltk.Button = try .createCheck(g, .{}, "Not available");
    off.widget.deactivate();
    const small: *fltk.Button = try .createRadio(g, .{}, "&Small");
    const medium: *fltk.Button = try .createRadio(g, .{}, "&Medium");
    const large: *fltk.Button = try .createRadio(g, .{}, "&Large");
    medium.widget.setOnly();

    slider = try .create(.horizontal, g, .{}, "");
    slider.setRange(0, 100, 1);
    slider.ticks = .{ .below = true };
    slider.widget.setCallback(slid, null);
    const logarithmic: *fltk.Slider = try .create(.horizontal, g, .{}, "");
    logarithmic.setRange(1, 1000, 0.1);
    logarithmic.logarithmic = true;
    logarithmic.ticks = .{ .above = true, .below = true };
    logarithmic.setValue(30);
    const fill: *fltk.Slider = try .create(.vertical, g, .{}, "");
    fill.knob = 0;
    try fill.widget.setStyle(.box, &fltk.boxes.down.symbol);
    try fill.widget.setStyle(.selection_color, .windows_blue);
    fill.setValue(0.6);
    const upright: *fltk.Slider = try .create(.vertical, g, .{}, "");
    upright.setRange(-5, 5, 0.5);
    upright.ticks = .{ .below = true };
    upright.widget.wanted.w = 32;

    number = try .create(g, .{}, "Value:");
    try number.setRange(0, 100, 1);
    number.group.widget.setCallback(typed, null);
    const scale: *fltk.ValueInput = try .create(g, .{}, "Scale:");
    try scale.setRange(0, 10, 0.25);
    try scale.setValue(1.5);
    bar = try .create(.horizontal, g, .{}, "Done:");
    level = try .create(.vertical, g, .{}, "");
    level.shows_percent = false;
    level.widget.wanted.w = 20;

    const scroll: *fltk.ScrollGroup = try .create(g, .{}, "");
    scroll.area.horizontal = .never;
    try scroll.group.widget.setStyle(.box, &fltk.boxes.down.symbol);
    try scroll.group.widget.setStyle(.color, .gray75);
    var cells: [30]fltk.layout.Cell = undefined;
    for (&cells, 0..) |*cell, i| {
        var text: [40]u8 = undefined;
        const b: *fltk.Button = try .createCheck(scroll.content, .{}, "");
        try b.widget.copyLabel(try std.fmt.bufPrint(&text, "Choice number {d}", .{i + 1}));
        cell.* = fixed(b);
    }
    try scroll.content.setLayout(column(&cells), .{ .spacing = 0 });

    const ok: *fltk.Button = try .createReturn(g, .{}, "OK");
    ok.widget.setCallback(quit, null);
    const cancel: *fltk.Button = try .create(g, .{}, "Cancel");
    cancel.widget.setCallback(quit, null);

    show(40);
    try g.setLayout(column(&.{
        grow(row(&.{
            fixed(column(&.{ fixed(check), fixed(off), fixed(small), fixed(medium), fixed(large), grow(space) })),
            fixed(level),
            fixed(fill),
            fixed(upright),
            grow(scroll),
        })),
        fixed(slider),
        fixed(logarithmic),
        fixed(row(&.{ grow(number), grow(scale) })),
        fixed(bar),
        fixed(row(&.{ grow(space), fixed(ok), fixed(cancel) })),
    }), .{});
    try common.run(window);
}
