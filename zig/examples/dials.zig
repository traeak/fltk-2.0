// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Dials, wheels, a clock, more kinds of buttons, and pages.

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");
const row = fltk.layout.row;
const column = fltk.layout.column;
const fixed = fltk.layout.fixed;
const grow = fltk.layout.grow;
const space = fltk.layout.space;

var dials: [3]*fltk.Dial = undefined;
var wheel: *fltk.ThumbWheel = undefined;
var slider: *fltk.ValueSlider = undefined;
var shown: *fltk.ValueOutput = undefined;
var pages: *fltk.WizardGroup = undefined;
var back: *fltk.Button = undefined;
var forward: *fltk.Button = undefined;

fn show(value: f64) void {
    for (dials) |d| d.setValue(value);
    wheel.setValue(value);
    slider.setValue(value) catch |err| fltk.app.fail(err);
    shown.setValue(value);
}
fn turned(w: *fltk.Widget, _: ?*anyopaque) void {
    show(@as(*fltk.Dial, @alignCast(@fieldParentPtr("widget", w))).value());
}
fn rolled(_: *fltk.Widget, _: ?*anyopaque) void {
    show(wheel.value());
}
fn slid(_: *fltk.Widget, _: ?*anyopaque) void {
    show(slider.value());
}
fn more(_: *fltk.Widget, _: ?*anyopaque) void {
    show(@min(100, shown.value() + 1));
}
fn light(w: *fltk.Widget, _: ?*anyopaque) void {
    for (dials) |d| if (w.flags.state) d.widget.activate() else d.widget.deactivate();
}
fn look(w: *fltk.Widget, _: ?*anyopaque) void {
    const m: *fltk.Menu = @alignCast(@fieldParentPtr("group", w.asGroup().?));
    const color: fltk.Color = ([_]fltk.Color{ .gray60, .red, .windows_blue })[m.value() orelse 0];
    for (dials) |d| {
        d.widget.setStyle(.selection_color, color) catch |err| fltk.app.fail(err);
        d.widget.redraw();
    }
}

fn step(_: *fltk.Widget, data: ?*anyopaque) void {
    if (data == null) pages.next() else pages.previous();
    const i = pages.value().?;
    if (i > 0) back.widget.activate() else back.widget.deactivate();
    if (i + 1 < pages.group.children.items.len) forward.widget.activate() else forward.widget.deactivate();
}

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "dials");
    defer window.destroy();
    const g = &window.group;

    for (&dials, [_]fltk.Dial.Look{ .knob, .line, .fill }) |*d, kind| {
        d.* = try .create(kind, g, .{}, @tagName(kind));
        d.*.setRange(0, 100, 1);
        d.*.widget.setCallback(turned, null);
    }
    const clock: *fltk.Clock = try .create(g, .{}, "");
    // Always the same picture.
    const args = try process.minimal.args.toSlice(process.arena.allocator());
    for (args) |arg| if (std.mem.eql(u8, arg, "--png")) clock.setTime(.{ .hour = 10, .minute = 8, .second = 42 });

    wheel = try .create(.horizontal, g, .{}, "");
    wheel.setRange(0, 100, 0.5);
    wheel.widget.setCallback(rolled, null);
    const upright: *fltk.ThumbWheel = try .create(.vertical, g, .{}, "");
    upright.setRange(-std.math.inf(f64), std.math.inf(f64), 1);
    slider = try .create(.horizontal, g, .{}, "&Value:");
    try slider.setRange(0, 100, 0.5);
    slider.group.widget.setCallback(slid, null);
    shown = try .create(g, .{}, "Shown:");
    shown.setRange(0, 100, 0.5);

    const on: *fltk.Button = try .createLight(g, .{}, "&Active");
    _ = on.widget.setState(true);
    on.widget.setCallback(light, null);
    const flat: *fltk.Button = try .createHighlight(g, .{}, "&Flat");
    const again: *fltk.Button = try .createRepeat(g, .{}, "&More");
    again.widget.setCallback(more, null);
    const colors: *fltk.Menu = try .create(.cycle, g, .{}, "&Color:");
    for ([_][]const u8{ "Gray", "Red", "Blue" }) |name| _ = try colors.add(name, null, null);
    colors.widget().setCallback(look, null);

    pages = try .create(g, .{});
    try pages.group.widget.setStyle(.box, &fltk.boxes.engraved.symbol);
    for ([_][]const u8{ "This is the first page.", "The second one\nhas two lines.", "And this is the last." }) |text| {
        const page: *fltk.Group = try .create(&pages.group, .{}, "");
        try page.setLayout(column(&.{grow(try fltk.Widget.createLabel(page, text))}), .{ .border = 8 });
    }
    back = try .create(g, .{}, "&Back");
    back.widget.setCallback(step, @constCast(&{}));
    back.widget.deactivate();
    forward = try .create(g, .{}, "&Next");
    forward.widget.setCallback(step, null);

    show(30);
    try g.setLayout(column(&.{
        fixed(row(&.{ fixed(dials[0]), fixed(dials[1]), fixed(dials[2]), fixed(clock), fixed(upright), grow(space) })),
        fixed(wheel),
        fixed(slider),
        fixed(row(&.{ fixed(shown), fixed(on), fixed(again), fixed(flat), fixed(colors), grow(space) })),
        grow(pages),
        fixed(row(&.{ grow(space), fixed(back), fixed(forward) })),
    }), .{});
    try common.run(window);
}
