// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows a picture, also one that moves:
//!   zig-out/bin/moving FILE

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");
const row = fltk.layout.row;
const column = fltk.layout.column;
const fixed = fltk.layout.fixed;
const grow = fltk.layout.grow;
const space = fltk.layout.space;

var picture: *fltk.Picture = undefined;
var play: *fltk.Button = undefined;
var status: *fltk.Input = undefined;

fn load(path: []const u8) !void {
    const gpa = fltk.app.gpa;
    const bytes = std.Io.Dir.cwd().readFileAlloc(fltk.app.io, path, gpa, .limited(64 << 20)) catch |err| {
        return status.setText(@errorName(err));
    };
    defer gpa.free(bytes);
    picture.setBytes(bytes) catch |err| return status.setText(@errorName(err));
    try status.setText(std.fs.path.basename(path));
    _ = play.widget.setState(picture.plays);
}

fn open(_: *fltk.Widget, _: ?*anyopaque) void {
    ask() catch |err| fltk.app.fail(err);
}
fn ask() fltk.app.Error!void {
    const result = try fltk.FileChooser.ask("Open a picture", .{
        .filters = &.{.{ .label = "Pictures", .pattern = "*.{gif,png,jpg,jpeg}" }},
    }) orelse return;
    defer result.deinit();
    try load(result.path());
}
fn toggle(w: *fltk.Widget, _: ?*anyopaque) void {
    if (w.flags.state) picture.play() catch |err| fltk.app.fail(err) else picture.pause();
}
fn step(_: *fltk.Widget, _: ?*anyopaque) void {
    picture.pause();
    _ = play.widget.setState(false);
    _ = picture.step() catch |err| fltk.app.fail(err);
}
fn ended(_: *fltk.Widget, _: ?*anyopaque) void {
    _ = play.widget.setState(false);
}

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "moving");
    defer window.destroy();
    const g = &window.group;
    picture = try .create(g, .{});
    try picture.setBytes(@embedFile("moving.gif"));
    picture.widget.setCallback(ended, null);
    status = try .createOutput(g, .{}, "");
    try status.setText("moving.gif");
    play = try .createCheck(g, .{}, "&Play");
    _ = play.widget.setState(true);
    play.widget.setCallback(toggle, null);
    const next: *fltk.Button = try .create(g, .{}, "&Step");
    next.widget.setCallback(step, null);
    const other: *fltk.Button = try .create(g, .{}, "&Open...");
    other.widget.setCallback(open, null);
    const args = try process.minimal.args.toSlice(process.arena.allocator());
    if (args.len == 2 and !std.mem.startsWith(u8, args[1], "--")) try load(args[1]);
    try g.setLayout(column(&.{
        grow(picture),
        fixed(status),
        fixed(row(&.{ fixed(play), grow(space), fixed(next), fixed(other) })),
    }), .{});
    try common.run(window);
}
