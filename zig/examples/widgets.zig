// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Text fields and menus, placed without any coordinates.

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");
const row = fltk.layout.row;
const stack = fltk.layout.stack;
const column = fltk.layout.column;
const fixed = fltk.layout.fixed;
const grow = fltk.layout.grow;
const space = fltk.layout.space;

var status: *fltk.Widget = undefined;

/// Shows what was chosen or typed.
fn report(w: *fltk.Widget, _: ?*anyopaque) void {
    var buffer: [200]u8 = undefined;
    const text = if (w.vtable == name.widget.vtable) name.text() else w.label;
    const line = std.fmt.bufPrint(&buffer, "{s}{s}", .{ text, if (w.flags.state) " (on)" else "" }) catch text;
    status.copyLabel(line) catch {};
}

var name: *fltk.Input = undefined;

fn quit(_: *fltk.Widget, data: ?*anyopaque) void {
    const window: *fltk.Window = @ptrCast(@alignCast(data.?));
    window.hide();
}

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "widgets");
    defer window.destroy();
    const g = &window.group;

    const bar: *fltk.Menu = try .create(.bar, g, .{}, "");
    _ = try bar.add("&File/&Open...", .{ .key = .char('o'), .ctrl = true }, .{ .function = report });
    _ = try bar.add("&File/&Save", .{ .key = .char('s'), .ctrl = true }, .{ .function = report });
    _ = try bar.add("&File/&Recent/one.txt", null, .{ .function = report });
    _ = try bar.add("&File/&Recent/two.txt", null, .{ .function = report });
    _ = try fltk.Divider.create(bar.group.children.items[0].asGroup().?);
    _ = try bar.add("&File/&Quit", .{ .key = .char('q'), .ctrl = true }, .{ .function = quit, .data = window });
    const grid = try bar.add("&View/Show &grid", .{ .key = .char('g'), .ctrl = true }, .{ .function = report });
    grid.type = .toggle;
    _ = grid.setState(true);
    for ([_][]const u8{ "View/S&mall", "View/&Large" }, 0..) |path, i| {
        const size = try bar.add(path, null, .{ .function = report });
        size.type = .radio;
        if (i == 0) _ = size.setState(true);
    }

    name = try .create(g, .{}, "Name");
    try name.setText("FLTK");
    name.widget.setCallback(report, null);
    name.widget.when = .{ .changed = true };
    const password: *fltk.Input = try .create(g, .{}, "Password");
    password.kind = .secret;
    try password.setText("secret");
    const color: *fltk.Menu = try .create(.choice, g, .{}, "Favorite color");
    for ([_][]const u8{ "@Cred;@square; Red", "@Cgreen;@square; Green", "@Cblue;@square; Blue" }) |label|
        _ = try color.add(label, null, .{ .function = report });
    const notes: *fltk.Input = try .create(g, .{}, "Notes");
    notes.kind = .word_wrap;
    notes.rows = 5;
    notes.columns = 40;
    try notes.setText("This field wraps its text between words. It gets all of the room that is left over when the window grows.\n\nTabs\tand\nlines work, too.");

    status = try .createLabel(g, "Try the menus, or the right mouse button");
    const tools: *fltk.Menu = try .create(.button, g, .{}, "&Tools");
    _ = try tools.add("Hammer", null, .{ .function = report });
    _ = try tools.add("Saw", null, .{ .function = report });
    const close: *fltk.Button = try .create(g, .{}, "&Close");
    close.widget.setCallback(quit, window);

    // Covers everything, but only reacts to the right button.
    const context: *fltk.Menu = try .create(.context, g, .{}, "");
    _ = try context.add("Cut", null, .{ .function = report });
    _ = try context.add("Copy", null, .{ .function = report });

    // The menu bar goes from edge to edge, so the rest has a layout inside.
    try g.setLayout(stack(&.{ fixed(column(&.{
        fixed(bar),
        grow(row(&.{
            fixed(fltk.layout.gap(1, 0)),
            grow(column(&.{
                fixed(name),
                fixed(password),
                fixed(color),
                grow(notes),
                fixed(row(&.{ grow(status), fixed(tools), fixed(close) })),
                fixed(fltk.layout.gap(0, 1)),
            })),
            fixed(fltk.layout.gap(1, 0)),
        })),
    })), fixed(context) }), .{ .border = 0 });

    try common.run(window);
}
