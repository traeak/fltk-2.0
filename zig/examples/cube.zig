// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A cube that the graphics card draws in a GpuView, with SDL's GPU functions or with Vulkan. Drag it with the mouse to
//! turn it. This one needs the headers of SDL 3 or Vulkan:
//!   zig build run-cube

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");
const app = fltk.app;
const row = fltk.layout.row;
const column = fltk.layout.column;
const fixed = fltk.layout.fixed;
const grow = fltk.layout.grow;

const Renderer = switch (fltk.backend) {
    .sdl3 => @import("cube/sdl.zig"),
    .x11 => @import("cube/vulkan.zig"),
    .none => @compileError("this needs a backend"),
};

const Cube = struct {
    renderer: Renderer = .{},
    view: *fltk.GpuView,
    spins: *fltk.Button,
    speed: *fltk.Slider,
    /// To the side and up.
    turned: [2]f32 = .{ 0.6, 0.45 },
    /// When it was drawn last, if it has turned by itself since then.
    last: ?i96 = null,
    /// Where the mouse was, while it is dragged.
    held: ?[2]i32 = null,

    fn from(context: *anyopaque) *Cube {
        return @ptrCast(@alignCast(context));
    }

    fn draw(context: *anyopaque, view: *fltk.GpuView, target: fltk.GpuView.Target) app.Error!void {
        const q = from(context);
        const now = app.now();
        if (q.spins.widget.flags.state and q.held == null) {
            // Not a jump, if it could not be seen for a while.
            if (q.last) |last| q.turned[0] += @as(f32, @floatCast(q.speed.number.value)) * @as(f32, @floatFromInt(@min(now - last, std.time.ns_per_s / 10))) / std.time.ns_per_s;
            q.last = now;
        } else q.last = null;
        // It would become less exact.
        q.turned[0] = @mod(q.turned[0], std.math.tau);
        const aspect = @as(f32, @floatFromInt(target.width)) / @as(f32, @floatFromInt(target.height));
        try q.renderer.draw(view, target, .{ q.turned[0], q.turned[1], aspect, 0 });
    }

    fn close(context: *anyopaque, _: *fltk.GpuView) void {
        from(context).renderer.close();
    }

    fn handle(context: *anyopaque, view: *fltk.GpuView, e: fltk.event.Event) bool {
        const q = from(context);
        const at: [2]i32 = .{ app.current.x, app.current.y };
        switch (e) {
            .push => q.held = at,
            .drag => {
                const old = q.held orelse return false;
                q.held = at;
                q.turned[0] += 0.01 * @as(f32, @floatFromInt(at[0] - old[0]));
                q.turned[1] = std.math.clamp(q.turned[1] + 0.01 * @as(f32, @floatFromInt(at[1] - old[1])), -1.5, 1.5);
                view.redraw();
            },
            .release => {
                q.held = null;
                view.redraw();
            },
            else => return false,
        }
        return true;
    }

    fn changed(_: *fltk.Widget, data: ?*anyopaque) void {
        const q = from(data.?);
        q.view.every = if (q.spins.widget.flags.state) 1.0 / 60.0 else null;
        q.view.redraw();
    }
};

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    fltk.GpuView.shader_formats = Renderer.shader_formats;
    const window: *fltk.Window = try .create(0, 0, "cube");
    defer window.destroy();
    var cube: Cube = .{
        .view = try .create(&window.group, .{}, "No graphics card"),
        .spins = try .createCheck(&window.group, .{}, "&Spin"),
        .speed = try .create(.horizontal, &window.group, .{}, ""),
    };
    cube.view.setProgram(.{ .context = &cube, .draw = Cube.draw, .close = Cube.close, .handle = Cube.handle });
    cube.speed.setRange(-4, 4, 0.1);
    cube.speed.setValue(1);
    cube.speed.widget.tooltip = "How fast, and which way";
    _ = cube.spins.widget.setState(true);
    cube.spins.widget.setCallback(Cube.changed, &cube);
    Cube.changed(&cube.spins.widget, &cube);
    try window.group.setLayout(column(&.{ grow(cube.view), fixed(row(&.{ fixed(cube.spins), grow(cube.speed) })) }), .{});
    try common.run(window);
}
