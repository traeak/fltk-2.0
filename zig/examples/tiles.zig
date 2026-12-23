// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Edges that can be dragged. At the left the tiles follow from what they show,
//! at the right they have the places from test/tile.cxx of FLTK 2.

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");
const row = fltk.layout.row;
const column = fltk.layout.column;
const fixed = fltk.layout.fixed;
const grow = fltk.layout.grow;

fn box(tiles: *fltk.TiledGroup, r: fltk.Rectangle, label: []const u8, color: fltk.Color) !void {
    const w: *fltk.Widget = try .create(&tiles.group, r, label);
    try w.setStyle(.box, &fltk.boxes.down.symbol);
    try w.setStyle(.color, color);
    try w.setStyle(.label_size, 24);
}

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "tiles");
    defer window.destroy();

    const work: *fltk.TiledGroup = try .create(&window.group, .{});
    const tree: *fltk.Browser = try .create(&work.group, .{}, "");
    tree.columns = 14;
    for ([_][]const u8{ "src/main.zig", "src/draw.zig", "test/draw.zig", "README" }) |path| _ = try tree.add(path);
    _ = try tree.setOpen(.init(&.{0}), true);
    const text: *fltk.Input = try .create(&work.group, .{}, "");
    text.kind = .multiline;
    text.rows = 8;
    try text.setText("Drag the edges between\nthese three.");
    const log: *fltk.Input = try .createOutput(&work.group, .{}, "");
    log.kind = .multiline;
    log.rows = 3;
    try log.setText("Nothing to report");
    try work.setTiles(row(&.{ fixed(tree), grow(column(&.{ grow(text), fixed(log) })) }));

    const old: *fltk.TiledGroup = try .create(&window.group, .sized(200, 200));
    old.group.resizable = .all;
    try box(old, .init(0, 0, 100, 100), "0", .rgb(255, 160, 160));
    try box(old, .init(100, 0, 100, 100), "1", .rgb(160, 200, 255));
    try box(old, .init(0, 100, 47, 100), "2a", .rgb(170, 230, 170));
    try box(old, .init(47, 100, 53, 100), "2b", .rgb(250, 230, 140));
    try box(old, .init(100, 100, 100, 47), "3a", .rgb(170, 230, 170));
    try box(old, .init(100, 147, 100, 53), "3b", .rgb(250, 230, 140));

    try window.group.setLayout(row(&.{ grow(work), grow(old) }), .{});
    try common.run(window);
}
