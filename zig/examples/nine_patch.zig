// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Buttons drawn from images that grow without distorting their corners, on a
//! background that repeats.

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");

const size = 26;

/// Paints a rounded button with the border that marks the parts. Normally
/// this would be a file, see NinePatch.initPng.
fn paint(top: [3]f32, bottom: [3]f32) [size * size * 4]u8 {
    var out: [size * size * 4]u8 = @splat(0);
    const radius = 8;
    for (0..size) |y| {
        for (0..size) |x| {
            const p = out[(y * size + x) * 4 ..][0..4];
            const inner = size - 1;
            if (x == 0 or y == 0 or x == inner or y == inner) {
                const along = if (y == 0) x else y;
                // Red marks what is fixed, black (the top right corner) tiles.
                p.* = if (x == inner) .{ 0, 0, 0, 255 } else if (along <= radius or along >= inner - radius) .{ 255, 0, 0, 255 } else .{ 0, 255, 0, 255 };
                continue;
            }
            const fx: f32 = @floatFromInt(x - 1);
            const fy: f32 = @floatFromInt(y - 1);
            const last: f32 = size - 3;
            const dx = @max(0, @max(radius - 0.5 - fx, fx - (last - radius + 0.5)));
            const dy = @max(0, @max(radius - 0.5 - fy, fy - (last - radius + 0.5)));
            const distance = @sqrt(dx * dx + dy * dy);
            const outside = std.math.clamp(distance - (radius - 1), 0, 1);
            const edge = std.math.clamp(distance - (radius - 2.2), 0, 1);
            const t = fy / last;
            for (p[0..3], top, bottom) |*v, a, b| v.* = @intFromFloat((a + (b - a) * t) * (1 - 0.45 * edge));
            p[3] = @intFromFloat(255 * (1 - outside));
        }
    }
    return out;
}

const period = 12;

/// Paints one repeat of a weave between fixed edges of two pixels.
fn paintBackground() [(period + 6) * (period + 6) * 4]u8 {
    const all = period + 6;
    const inner = all - 1;
    var out: [all * all * 4]u8 = @splat(0);
    for (0..all) |y| {
        for (0..all) |x| {
            const p = out[(y * all + x) * 4 ..][0..4];
            if (x == 0 or y == 0 or x == inner or y == inner) {
                const along = if (y == 0) x else y;
                p.* = if (along < 3 or (along > inner - 3 and along < inner)) .{ 255, 0, 0, 255 } else .{ 0, 0, 0, 255 };
                continue;
            }
            const on_edge = @min(x, y) < 3 or @max(x, y) > inner - 3;
            // Threads that go over and below each other by turns.
            const tx = (x - 1) % period;
            const ty = (y - 1) % period;
            const across = (tx < period / 2) == (ty < period / 2);
            const in_thread = (if (across) ty else tx) % (period / 2);
            const shade: u8 = if (on_edge) 120 else ([_]u8{ 196, 214, 222, 222, 214, 196 })[in_thread];
            p.* = .{ shade, shade, shade - 10, 255 };
        }
    }
    return out;
}

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const gpa = process.gpa;

    var normal: fltk.NinePatch = try .init(gpa, &paint(.{ 150, 200, 255 }, .{ 60, 120, 210 }), size, size);
    defer normal.deinit();
    var pushed: fltk.NinePatch = try .init(gpa, &paint(.{ 40, 90, 170 }, .{ 90, 150, 230 }), size, size);
    defer pushed.deinit();
    var highlight: fltk.NinePatch = try .init(gpa, &paint(.{ 190, 225, 255 }, .{ 90, 150, 235 }), size, size);
    defer highlight.deinit();
    var inactive: fltk.NinePatch = try .init(gpa, &paint(.{ 220, 220, 220 }, .{ 180, 180, 180 }), size, size);
    defer inactive.deinit();
    const box: fltk.NinePatchBox = .init(.{
        .normal = &normal,
        .pushed = &pushed,
        .highlight = &highlight,
        .inactive = &inactive,
    });

    var weave: fltk.NinePatch = try .init(gpa, &paintBackground(), period + 6, period + 6);
    defer weave.deinit();
    const background: fltk.NinePatchBox = .init(.{ .normal = &weave });

    const window: *fltk.Window = try .create(400, 200, "nine patch");
    defer window.destroy();
    try window.widget().setStyle(.box, &background.symbol);
    window.group.resizable = .all;
    // For every button at once.
    const saved = fltk.Button.default_style;
    defer fltk.Button.default_style = saved;
    fltk.Button.default_style.button_box = &box.symbol;

    const g = &window.group;
    _ = try fltk.Button.create(g, .init(20, 20, 80, 30), "Small");
    _ = try fltk.Button.create(g, .init(120, 20, 260, 30), "Wide");
    const on = try fltk.Button.create(g, .init(20, 70, 120, 110), "On");
    on.widget.type = .toggle;
    _ = on.widget.setState(true);
    const off = try fltk.Button.create(g, .init(160, 70, 120, 110), "Inactive");
    off.widget.deactivate();
    _ = try fltk.Button.create(g, .init(300, 70, 80, 110), "@b@s+2;Tall\nand\nbold");
    _ = try fltk.Button.create(g, .init(290, 185, 12, 10), "");
    try common.run(window);
}
