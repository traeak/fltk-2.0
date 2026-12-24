// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Three tables: one that can be sorted and edited, with a color for each column, one with widgets in its
//! cells, and one with a million rows. Double click a number in the first one, or press F2.

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");
const column = fltk.layout.column;
const fixed = fltk.layout.fixed;
const grow = fltk.layout.grow;

const Planet = struct { name: []const u8, kilometers: u32, moons: u16, degrees: i16 };

/// The rows of the first table, in the order in which it shows them.
const Planets = struct {
    list: [8]Planet = .{
        .{ .name = "Mercury", .kilometers = 4_879, .moons = 0, .degrees = 167 },
        .{ .name = "Venus", .kilometers = 12_104, .moons = 0, .degrees = 464 },
        .{ .name = "Earth", .kilometers = 12_756, .moons = 1, .degrees = 15 },
        .{ .name = "Mars", .kilometers = 6_792, .moons = 2, .degrees = -65 },
        .{ .name = "Jupiter", .kilometers = 142_984, .moons = 95, .degrees = -110 },
        .{ .name = "Saturn", .kilometers = 120_536, .moons = 146, .degrees = -140 },
        .{ .name = "Uranus", .kilometers = 51_118, .moons = 28, .degrees = -195 },
        .{ .name = "Neptune", .kilometers = 49_528, .moons = 16, .degrees = -200 },
    },
    text: [40]u8 = undefined,
    number: [10]u8 = undefined,

    fn rows(context: *anyopaque) usize {
        const p: *Planets = @ptrCast(@alignCast(context));
        return p.list.len;
    }
    fn cell(context: *anyopaque, row: usize, i: usize) error{OutOfMemory}!fltk.Table.Cell {
        const p: *Planets = @ptrCast(@alignCast(context));
        const v = p.list[row];
        return switch (i) {
            0 => .{ .text = v.name, .font = .helvetica_bold },
            1 => .{ .text = p.print("{d}", .{v.kilometers}) },
            2 => .{ .text = p.print("{d}", .{v.moons}) },
            // Its own color goes before that of the column.
            else => .{ .text = p.print("{d} °C", .{v.degrees}), .edit_text = p.printNumber(v.degrees), .text_color = if (v.degrees < 0) .rgb(0, 60, 200) else null },
        };
    }
    fn print(p: *Planets, comptime format: []const u8, arguments: anytype) []const u8 {
        return std.fmt.bufPrint(&p.text, format, arguments) catch unreachable;
    }
    fn printNumber(p: *Planets, x: i16) []const u8 {
        return std.fmt.bufPrint(&p.number, "{d}", .{x}) catch unreachable;
    }
    /// What is no number, or too large, stays in the field.
    fn edit(context: *anyopaque, row: usize, i: usize, text: []const u8) error{OutOfMemory}!bool {
        const p: *Planets = @ptrCast(@alignCast(context));
        const v = &p.list[row];
        switch (i) {
            1 => v.kilometers = std.fmt.parseInt(u32, text, 10) catch return false,
            2 => v.moons = std.fmt.parseInt(u16, text, 10) catch return false,
            else => v.degrees = std.fmt.parseInt(i16, text, 10) catch return false,
        }
        return true;
    }
    fn less(by: fltk.Table.Sorted, a: Planet, b: Planet) bool {
        const x, const y = if (by.descending) .{ b, a } else .{ a, b };
        return switch (by.column) {
            0 => std.mem.lessThan(u8, x.name, y.name),
            1 => x.kilometers < y.kilometers,
            2 => x.moons < y.moons,
            else => x.degrees < y.degrees,
        };
    }
    const vtable: fltk.Table.Source.VTable = .{ .rows = rows, .cell = cell, .edit = edit };
};

var planets: Planets = .{};

fn planetsCallback(w: *fltk.Widget, data: ?*anyopaque) void {
    const t: *fltk.Table = @ptrCast(@alignCast(data.?));
    if (t.reason != .column) return;
    std.mem.sort(Planet, &planets.list, t.sorted.?, Planets.less);
    // The numbers of the rows mean other planets now.
    _ = t.selectOnly(null);
    w.redraw();
}

/// The rows of the second table, with widgets that belong to whatever row is in sight.
const Downloads = struct {
    table: *fltk.Table,
    list: std.ArrayList(File) = .empty,
    text: [40]u8 = undefined,

    const File = struct { number: u32, is_wanted: bool = true, speed: u8 = 1 };
    const count = 1000;

    fn from(context: ?*anyopaque) *Downloads {
        return @ptrCast(@alignCast(context.?));
    }
    fn rows(context: *anyopaque) usize {
        return from(context).list.items.len;
    }
    fn cell(context: *anyopaque, row: usize, i: usize) error{OutOfMemory}!fltk.Table.Cell {
        const d = from(context);
        const file = d.list.items[row];
        if (i != 1) return .{};
        return .{ .text = std.fmt.bufPrint(&d.text, "picture{d}.png", .{file.number}) catch unreachable };
    }
    fn create(context: *anyopaque, group: *fltk.Group, i: usize) error{OutOfMemory}!*fltk.Widget {
        switch (i) {
            0 => {
                const wanted: *fltk.Button = try .createCheck(group, .{}, "");
                wanted.widget.setCallback(want, context);
                return &wanted.widget;
            },
            2 => return &(try fltk.ProgressBar.create(.horizontal, group, .{}, "")).widget,
            3 => {
                const speed: *fltk.Menu = try .create(.choice, group, .{}, "");
                for ([_][]const u8{ "slow", "normal", "fast" }) |name| _ = try speed.add(name, null, .{ .function = chooseSpeed, .data = context });
                return &speed.group.widget;
            },
            else => {
                const button: *fltk.Button = try .create(group, .{}, "Remove");
                button.widget.setCallback(remove, context);
                return &button.widget;
            },
        }
    }
    fn fill(context: *anyopaque, row: usize, i: usize, w: *fltk.Widget) error{OutOfMemory}!void {
        const file = from(context).list.items[row];
        switch (i) {
            0 => _ = w.setState(file.is_wanted),
            2 => @as(*fltk.ProgressBar, @alignCast(@fieldParentPtr("widget", w))).setValue(@floatFromInt(file.number * 37 % 101)),
            3 => @as(*fltk.Menu, @alignCast(@fieldParentPtr("group", w.asGroup().?))).setValue(file.speed),
            else => {},
        }
    }
    fn want(w: *fltk.Widget, data: ?*anyopaque) void {
        const d = from(data);
        d.list.items[d.table.placeOf(w).?.row].is_wanted = w.flags.state;
    }
    fn chooseSpeed(item: *fltk.Widget, data: ?*anyopaque) void {
        const d = from(data);
        d.list.items[d.table.placeOf(item).?.row].speed = @intCast(item.parent.?.find(item).?);
    }
    fn remove(w: *fltk.Widget, data: ?*anyopaque) void {
        const d = from(data);
        const row = d.table.placeOf(w).?.row;
        _ = d.list.orderedRemove(row);
        d.table.rowsRemoved(row, 1) catch |err| std.debug.panic("{t}", .{err});
    }
    const widgets: fltk.Table.Source.Widgets = .{ .create = create, .fill = fill };
    const vtable: fltk.Table.Source.VTable = .{ .rows = rows, .cell = cell, .widgets = &widgets };
};

/// Makes up its cells.
const Numbers = struct {
    text: [40]u8 = undefined,

    fn rows(_: *anyopaque) usize {
        return 1_000_000;
    }
    fn cell(context: *anyopaque, row: usize, i: usize) error{OutOfMemory}!fltk.Table.Cell {
        const n: *Numbers = @ptrCast(@alignCast(context));
        const x: u64 = row + 1;
        return switch (i) {
            0 => .{ .text = n.print(x) },
            1 => .{ .text = n.print(x * x) },
            2 => .{ .text = n.print(x * x * x) },
            else => if (isPrime(x)) .{ .text = "prime", .color = .rgb(255, 225, 130) } else .{},
        };
    }
    fn print(n: *Numbers, x: u64) []const u8 {
        return std.fmt.bufPrint(&n.text, "{d}", .{x}) catch unreachable;
    }
    fn isPrime(x: u64) bool {
        if (x < 2) return false;
        var d: u64 = 2;
        while (d * d <= x) : (d += 1) if (x % d == 0) return false;
        return true;
    }
    const vtable: fltk.Table.Source.VTable = .{ .rows = rows, .cell = cell };
};

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "table");
    defer window.destroy();

    const first: *fltk.Table = try .create(&window.group, .{}, "");
    try first.setColumns(&.{
        .{ .label = "Planet", .width = 90, .grow = 1, .color = .rgb(235, 235, 245) },
        .{ .label = "Diameter", .width = 90, .alignment = .right, .editable = true, .accepts = .integer },
        .{ .label = "Moons", .width = 70, .alignment = .right, .color = .rgb(230, 245, 230), .text_color = .rgb(0, 90, 0), .editable = true, .accepts = .integer },
        .{ .label = "Temperature", .width = 100, .alignment = .right, .text_color = .rgb(190, 40, 0), .editable = true, .accepts = .integer },
    });
    first.sorts = true;
    first.rows = 8;
    first.group.widget.setCallback(planetsCallback, first);
    try first.setSource(.{ .context = &planets, .vtable = &Planets.vtable });

    var downloads: Downloads = .{ .table = try .create(&window.group, .{}, "") };
    defer downloads.list.deinit(process.gpa);
    for (0..Downloads.count) |i| try downloads.list.append(process.gpa, .{ .number = @intCast(i + 1), .is_wanted = i % 3 != 0, .speed = @intCast(i % 3) });
    const middle = downloads.table;
    // Those without a width are as wide as their widgets.
    try middle.setColumns(&.{
        .{ .label = "Load", .widgets = true, .alignment = .center },
        .{ .label = "File", .width = 100, .grow = 1 },
        .{ .label = "Done", .width = 100, .widgets = true },
        .{ .label = "Speed", .widgets = true },
        .{ .label = "", .widgets = true },
    });
    middle.rows = 4;
    try middle.setSource(.{ .context = &downloads, .vtable = &Downloads.vtable });

    var numbers: Numbers = .{};
    const second: *fltk.Table = try .create(&window.group, .{}, "");
    try second.setColumns(&.{
        .{ .label = "Number", .width = 80, .alignment = .right },
        .{ .label = "Square", .width = 100, .grow = 1, .alignment = .right },
        .{ .label = "Cube", .width = 140, .grow = 1, .alignment = .right },
        .{ .label = "Kind", .width = 60, .alignment = .center },
    });
    second.multiple = true;
    second.stripe_color = .rgb(240, 244, 250);
    try second.setSource(.{ .context = &numbers, .vtable = &Numbers.vtable });

    try window.group.setLayout(column(&.{ fixed(first), fixed(middle), grow(second) }), .{});
    if (common.isPicture()) {
        _ = middle.selectOnly(1);
        std.mem.sort(Planet, &planets.list, fltk.Table.Sorted{ .column = 1, .descending = true }, Planets.less);
        first.setSorted(.{ .column = 1, .descending = true });
        for ([_]usize{ 2, 3, 6 }) |row| _ = second.setSelected(row, true);
    }
    try common.run(window);
}
