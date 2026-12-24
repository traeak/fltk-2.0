// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Looks that are made of pictures and a list of colors, see the directory examples/themes. They are
//! part of this program, but can also be read from a directory:
//!   zig build run-theme -- examples/themes/dark

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");
const Theme = fltk.Theme;
const fixed = fltk.layout.fixed;
const grow = fltk.layout.grow;
const row = fltk.layout.row;
const column = fltk.layout.column;

fn pictures(comptime path: []const u8) []const Theme.File {
    const names = [_][]const u8{ "button.png", "button-highlight.png", "button-pushed.png", "button-inactive.png", "field.png", "menu.png" };
    var out: [names.len]Theme.File = undefined;
    for (names, &out) |name, *f| f.* = .{ .name = name, .bytes = @embedFile(path ++ "/" ++ name) };
    const list = out;
    return &list;
}

/// The first one is none at all.
var themes: [4]?*Theme = @splat(null);

fn choose(_: *fltk.Widget, data: ?*anyopaque) void {
    const menu: *fltk.Menu = @ptrCast(@alignCast(data.?));
    use(menu.value() orelse 0);
}

fn use(index: usize) void {
    if (themes[index]) |t| t.apply() else if (Theme.current) |t| t.remove();
}

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    defer for (themes) |theme| if (theme) |t| t.deinit();
    themes[1] = try .parse(@embedFile("themes/blue/theme.txt"), comptime pictures("themes/blue"), null);
    themes[2] = try .parse(@embedFile("themes/dark/theme.txt"), comptime pictures("themes/dark"), null);

    const window: *fltk.Window = try .create(0, 0, "theme");
    defer window.destroy();
    const g = &window.group;
    const bar: *fltk.Menu = try .create(.bar, g, .{}, "");
    for ([_][]const u8{ "&File/&Open...", "&File/&Save", "&Edit/&Copy", "&Edit/&Paste" }) |path| _ = try bar.add(path, null, null);
    const choice: *fltk.Menu = try .create(.choice, g, .{}, "Theme:");
    for ([_][]const u8{ "None", "Blue", "Dark" }) |name| _ = try choice.add(name, null, .{ .function = choose, .data = choice });
    const name: *fltk.Input = try .create(g, .{}, "Name:");
    try name.setText("Some text");
    const list: *fltk.Browser = try .create(g, .{}, "");
    for ([_][]const u8{ "Oak", "Beech", "Pine", "Birch", "Maple", "Willow", "Elm" }) |tree| _ = try list.add(tree);
    list.rows = 5;
    const check: *fltk.Button = try .createCheck(g, .{}, "Checked");
    _ = check.widget.setState(true);
    const radio: *fltk.Button = try .createRadio(g, .{}, "Chosen");
    _ = radio.widget.setState(true);
    const slider: *fltk.Slider = try .create(.horizontal, g, .{}, "");
    slider.setValue(0.4);
    const progress: *fltk.ProgressBar = try .create(.horizontal, g, .{}, "");
    progress.setValue(60);
    const on: *fltk.Button = try .create(g, .{}, "On");
    on.widget.type = .toggle;
    _ = on.widget.setState(true);
    const off: *fltk.Button = try .create(g, .{}, "Inactive");
    off.widget.deactivate();
    const ok: *fltk.Button = try .createReturn(g, .{}, "OK");
    try g.setLayout(column(&.{
        fixed(bar),
        fixed(choice),
        fixed(name),
        grow(row(&.{ grow(list), fixed(column(&.{ fixed(check), fixed(radio), fixed(slider), fixed(progress) })) })),
        fixed(row(&.{ grow(on), grow(off), grow(ok) })),
    }), .{});

    var chosen: usize = 1;
    const args = try process.minimal.args.toSlice(process.arena.allocator());
    if (1 < args.len and !std.mem.startsWith(u8, args[1], "--")) {
        var problem: Theme.Problem = .{};
        themes[3] = Theme.load(args[1], &problem) catch |err| {
            if (err == error.InvalidTheme) std.debug.print("{f}\n", .{problem});
            return err;
        };
        _ = try choice.add("Directory", null, .{ .function = choose, .data = choice });
        chosen = 3;
    }
    choice.setValue(chosen);
    use(chosen);
    try common.run(window);
}
