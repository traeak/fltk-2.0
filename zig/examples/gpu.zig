// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A part of the window that the graphics card draws. It only fills it with a color, as shaders would have to be
//! made for each system. With SDL 3 this uses SDL's GPU functions. With X11 the program gets a window, which would
//! be for Vulkan or OpenGL; here Xlib is enough.

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");
const row = fltk.layout.row;
const column = fltk.layout.column;
const fixed = fltk.layout.fixed;
const grow = fltk.layout.grow;

const Scene = struct {
    /// Red, green and blue, from 0 to 1.
    sliders: [3]*fltk.Slider = undefined,
    pulses: *fltk.Button = undefined,
    frames: u32 = 0,
    gc: ?*anyopaque = null,

    fn from(context: *anyopaque) *Scene {
        return @ptrCast(@alignCast(context));
    }

    fn color(s: *Scene) [3]f32 {
        var out: [3]f32 = undefined;
        const phase = @as(f32, @floatFromInt(s.frames)) / 60;
        const light: f32 = if (s.pulses.widget.flags.state) 0.6 + 0.4 * @cos(phase * std.math.tau / 2) else 1;
        for (&out, s.sliders) |*v, slider| v.* = light * @as(f32, @floatCast(slider.number.value));
        return out;
    }

    fn draw(context: *anyopaque, _: *fltk.GpuView, target: fltk.GpuView.Target) fltk.app.Error!void {
        const s = from(context);
        s.frames += 1;
        const rgb = s.color();
        // Only one of these can be linked.
        if (fltk.backend == .sdl3) switch (target.on) {
            .texture => |t| {
                const pass = sdl.SDL_BeginGPURenderPass(t.commands, &.{ .texture = t.texture, .clear = .{ rgb[0], rgb[1], rgb[2], 1 } }, 1, null) orelse
                    return error.BackendFailed;
                // Here a program would draw with its pipelines.
                sdl.SDL_EndGPURenderPass(pass);
            },
            .window => {},
        };
        if (fltk.backend == .x11) switch (target.on) {
            .texture => {},
            .window => |w| {
                if (s.gc == null) s.gc = x.XCreateGC(w.display, w.id, 0, null);
                const gc = s.gc orelse return error.BackendFailed;
                var pixel: c_ulong = 0;
                for (rgb) |v| pixel = pixel << 8 | @as(c_ulong, @intFromFloat(@round(255 * v)));
                _ = x.XSetForeground(w.display, gc, pixel);
                _ = x.XFillRectangle(w.display, w.id, gc, 0, 0, target.width, target.height);
            },
        };
    }

    /// The window that was drawn on goes away.
    fn close(context: *anyopaque, v: *fltk.GpuView) void {
        const s = from(context);
        if (fltk.backend == .x11) if (s.gc) |gc| {
            _ = x.XFreeGC(v.opened.?.on.window.native.display, gc);
        };
        s.gc = null;
    }
};

const x = struct {
    extern fn XCreateGC(*anyopaque, c_ulong, c_ulong, ?*anyopaque) ?*anyopaque;
    extern fn XFreeGC(*anyopaque, *anyopaque) c_int;
    extern fn XSetForeground(*anyopaque, *anyopaque, c_ulong) c_int;
    extern fn XFillRectangle(*anyopaque, c_ulong, *anyopaque, c_int, c_int, c_uint, c_uint) c_int;
};

const sdl = struct {
    /// SDL_GPUColorTargetInfo
    const ColorTarget = extern struct {
        texture: *anyopaque,
        level: u32 = 0,
        layer: u32 = 0,
        clear: [4]f32,
        /// CLEAR and STORE
        load: c_uint = 1,
        store: c_uint = 0,
        resolve_texture: ?*anyopaque = null,
        resolve_level: u32 = 0,
        resolve_layer: u32 = 0,
        cycle: bool = false,
        cycle_resolve: bool = false,
    };
    extern fn SDL_BeginGPURenderPass(*anyopaque, *const ColorTarget, u32, ?*const anyopaque) ?*anyopaque;
    extern fn SDL_EndGPURenderPass(*anyopaque) void;
};

var view: *fltk.GpuView = undefined;

fn changed(_: *fltk.Widget, _: ?*anyopaque) void {
    view.redraw();
}

fn pulse(w: *fltk.Widget, _: ?*anyopaque) void {
    view.every = if (w.flags.state) 1.0 / 60.0 else null;
    view.redraw();
}

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "gpu");
    defer window.destroy();
    var scene: Scene = .{};
    view = try .create(&window.group, .{}, "Nothing to draw with here");
    for (&scene.sliders, [_][]const u8{ "Red:", "Green:", "Blue:" }, [_]f64{ 0.9, 0.5, 0.1 }) |*s, name, value| {
        s.* = try .create(.horizontal, &window.group, .{}, name);
        s.*.setRange(0, 1, 0.01);
        s.*.setValue(value);
        s.*.widget.setCallback(changed, null);
    }
    scene.pulses = try .createCheck(&window.group, .{}, "&Pulse");
    scene.pulses.widget.setCallback(pulse, null);
    view.setProgram(.{ .context = &scene, .draw = Scene.draw, .close = Scene.close });
    try window.group.setLayout(column(&.{
        grow(view), fixed(scene.sliders[0]), fixed(scene.sliders[1]), fixed(scene.sliders[2]), fixed(scene.pulses),
    }), .{});
    try common.run(window);
}
