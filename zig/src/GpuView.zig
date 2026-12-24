// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A part of a window that the program draws with the graphics card, for instance in 3D.
//!
//! What it gets for that depends on the backend, see Target. With SDL 3 it is a texture for SDL's GPU
//! functions, which use Vulkan, Direct3D 12 or Metal; the picture is then copied into the window, so the view
//! can be cut off or have other widgets on top of it like any widget. With X11 it is a window inside of the other one,
//! for a surface of Vulkan or OpenGL. That is always on top of other widgets, but not of menus.
//!
//! Without a graphics card, or with a backend that has nothing for this, the label is shown.

const std = @import("std");
const app = @import("app.zig");
const platform = @import("platform.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const ScrollGroup = @import("ScrollGroup.zig");
const Style = @import("Style.zig");
const Surface = @import("Surface.zig");
const Widget = @import("Widget.zig");
const Window = @import("Window.zig");
const boxes = @import("boxes.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const GpuView = @This();

const Error = Widget.Error;

pub var default_style: Style = .{ .parent = &Style.default, .box = &boxes.flat.symbol, .color = .black, .text_color = .white };

/// The kinds of shaders that the program has, as SDL_GPUShaderFormat. SDL chooses between Vulkan, Direct3D 12
/// and Metal by that. Set it before the first window with a view is shown.
pub var shader_formats: u32 = 2 | 4 | 8 | 16 | 32;

pub const Texture = platform.Gpu.Texture;
pub const NativeWindow = platform.Gpu.NativeWindow;

/// What to draw on. The size is in pixels, and may be another one each time.
pub const Target = struct {
    width: u32,
    height: u32,
    on: union(enum) { texture: Texture, window: NativeWindow },
};

/// None of these may destroy the view or wait for events. draw() should not wait for the screen either, or else the
/// program does not react meanwhile; see redrawAfter().
pub const Program = struct {
    context: *anyopaque,
    /// Draws all of it. Called when the view is seen first, after redraw(), and when the size has changed.
    draw: *const fn (*anyopaque, *GpuView, Target) app.Error!void,
    /// What the target had is about to go away, with the window or the view. Release all that was made with it, and
    /// wait until the graphics card is done. draw() may be called again later, with another target.
    close: ?*const fn (*anyopaque, *GpuView) void = null,
    /// True if the event was used. As with any widget this decides if the view gets the focus, and more after a push.
    handle: ?*const fn (*anyopaque, *GpuView, Event) bool = null,
};

widget: Widget,
/// Change it with setProgram().
program: ?Program = null,
/// How large the picture is, in units, if there is no reason for another size. See measure().
natural: Widget.Size = .{ .w = 320, .h = 240 },
/// Draw again so many seconds after each time, but only while it can be seen.
every: ?f64 = null,
/// The system has nothing to draw with. Then this will not be tried again until setProgram().
is_unavailable: bool = false,
wants_frame: bool = true,
/// The program wants to try again.
is_waiting: bool = false,
opened: ?Opened = null,
next: ?*GpuView = null,

/// When the last one of all was drawn, by app.now(). For the backend.
pub var last_drawn: ?i96 = null;

/// All that exist.
var first: ?*GpuView = null;

const Opened = struct {
    window: *Window,
    on: union(enum) {
        texture: struct { id: usize, pixels: Surface },
        window: struct { native: NativeWindow, seen: Rectangle = .{}, whole: Rectangle = .{} },
    },
};

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .destroy = destroy };

pub fn create(group: *Group, rect: Rectangle, label: []const u8) Error!*GpuView {
    const v = try app.gpa.create(GpuView);
    v.* = .{ .widget = .{ .vtable = &vtable, .rect = rect, .label = label, .style = &default_style }, .next = first };
    first = v;
    errdefer v.widget.destroy();
    try group.add(&v.widget);
    return v;
}

fn from(w: *Widget) *GpuView {
    return @alignCast(@fieldParentPtr("widget", w));
}

fn destroy(w: *Widget) void {
    const v = from(w);
    v.shut();
    var link = &first;
    while (link.*) |other| : (link = &other.next) if (other == v) {
        link.* = v.next;
        break;
    };
    w.deinit();
    app.gpa.destroy(v);
}

/// The old one is closed before that.
pub fn setProgram(v: *GpuView, program: ?Program) void {
    v.shut();
    v.program = program;
    v.is_unavailable = false;
    v.widget.redraw();
}

/// Has the program draw again once this time is over. Its draw() can call this and return, for instance if there is
/// no free image yet. Goes before "every".
pub fn redrawAfter(v: *GpuView, seconds: f64) Error!void {
    v.widget.removeTimeout();
    try v.widget.addTimeout(seconds);
    v.is_waiting = true;
}

/// Has the program draw again. Not from its draw(), see "every" and redrawAfter().
pub fn redraw(v: *GpuView) void {
    v.wants_frame = true;
    v.widget.redrawFor(.{ .value = true });
}

fn shut(v: *GpuView) void {
    v.wants_frame = true;
    v.widget.removeTimeout();
    if (v.opened == null) return;
    if (v.program) |p| if (p.close) |close| close(p.context, v);
    const context = app.backend.context;
    const gpu = app.backend.vtable.gpu.?(context).?;
    switch (v.opened.?.on) {
        .texture => |*t| {
            t.pixels.deinit(app.gpa);
            gpu.textures.close(context, t.id);
        },
        .window => |t| gpu.windows.close(context, t.native.id),
    }
    v.opened = null;
}

fn giveUp(v: *GpuView) void {
    v.shut();
    v.is_unavailable = true;
    v.widget.redraw();
}

/// The window is about to go away.
pub fn closeIn(window: *Window) void {
    var it = first;
    while (it) |v| : (it = v.next) if (v.opened) |o| if (o.window == window) v.shut();
}

/// Moves the windows of the system to where the views are. Called after the layout, before drawing.
pub fn placeIn(window: *Window) Error!void {
    var it = first;
    while (it) |v| : (it = v.next) {
        const is_here = v.widget.topWindow() == window;
        if (!is_here) if (v.opened) |o| if (o.window == window) v.shut();
        if (is_here) v.place(window) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BackendFailed => v.giveUp(),
        };
    }
}

fn place(v: *GpuView, window: *Window) app.Error!void {
    if (v.opened) |o| if (o.window != window) v.shut();
    if (v.program == null or v.is_unavailable) return;
    const context = app.backend.context;
    const gpu = (if (app.backend.vtable.gpu) |get| get(context) else null) orelse return v.giveUp();
    if (gpu != .windows) return;
    const whole, const seen = v.places();
    if (v.opened == null) {
        if (seen.isEmpty()) return;
        v.opened = .{ .window = window, .on = .{ .window = .{ .native = try gpu.windows.open(context, window.handle.?, v) } } };
    }
    const t = &v.opened.?.on.window;
    if (t.seen.eql(seen) and (t.whole.eql(whole) or seen.isEmpty())) return;
    gpu.windows.place(context, t.native.id, whole, seen);
    t.seen = seen;
    if (seen.isEmpty()) return;
    if (t.whole.w != whole.w or t.whole.h != whole.h) v.redraw();
    t.whole = whole;
}

/// All of the picture and what can be seen of that, in pixels of the window.
fn places(v: *GpuView) struct { Rectangle, Rectangle } {
    const w = &v.widget;
    var whole = v.inside();
    var seen = if (w.reallyVisible()) whole else Rectangle{};
    var child = w;
    while (child.parentWidget()) |p| : (child = p) {
        whole = whole.moved(child.rect.x, child.rect.y);
        seen = seen.moved(child.rect.x, child.rect.y).intersect(ScrollGroup.viewOf(p, child) orelse .sized(p.rect.w, p.rect.h));
    }
    const scale = app.scaleOf(child.asWindow());
    return .{ inPixels(whole, scale), if (seen.isEmpty()) .{} else inPixels(seen, scale) };
}

fn inPixels(r: Rectangle, scale: f32) Rectangle {
    const x = edge(r.x, scale);
    const y = edge(r.y, scale);
    return .init(x, y, edge(r.right(), scale) - x, edge(r.bottom(), scale) - y);
}

/// As a Canvas does it.
fn edge(at: i32, scale: f32) i32 {
    const nudge: f32 = if (scale == 1) 0 else 1.0 / 256.0;
    return @intFromFloat(@floor(@as(f32, @floatFromInt(at)) * scale + 0.5 + nudge));
}

fn inside(v: *const GpuView) Rectangle {
    const w = &v.widget;
    return w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
}

fn measure(w: *const Widget) Error!Widget.Size {
    const v: *const GpuView = @alignCast(@fieldParentPtr("widget", w));
    const inner = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    return .{ .w = v.natural.w + 1000 - inner.w, .h = v.natural.h + 1000 - inner.h };
}

fn handle(w: *Widget, e: Event) bool {
    const v = from(w);
    if (e == .timeout) {
        v.redraw();
        return true;
    }
    if (v.program) |p| if (p.handle) |f| if (f(p.context, v, e)) return true;
    return Widget.handleDefault(w, e);
}

fn draw(w: *Widget, c: *Canvas) Error!void {
    const v = from(w);
    w.flags.highlight = false;
    // Then what is around it is there already.
    const is_frame = w.damage == Widget.Damage{ .value = true };
    if (!is_frame) try w.drawBox(c);
    if (v.program != null and !v.is_unavailable) {
        if (v.drawPicture(c)) return else |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BackendFailed => {
                v.shut();
                v.is_unavailable = true;
            },
        }
    }
    if (is_frame) try w.drawBox(c);
    if ((w.label.len == 0 and w.image == null) or w.flags.labelOutside()) return;
    // The color of labels is for what is around it.
    c.setStyle(w.style, w.flags);
    try w.drawLabelIn(c, v.inside(), w.flags);
}

fn drawPicture(v: *GpuView, c: *Canvas) app.Error!void {
    const context = app.backend.context;
    const gpu = (if (app.backend.vtable.gpu) |get| get(context) else null) orelse return error.BackendFailed;
    const window = v.widget.topWindow() orelse return;
    const r = v.inside();
    if (gpu == .windows) {
        const o = v.opened orelse return;
        const t = o.on.window;
        if (!v.wants_frame or t.seen.isEmpty()) return;
        return v.drawFrame(.{ .width = @intCast(t.whole.w), .height = @intCast(t.whole.h), .on = .{ .window = t.native } });
    }
    const size = c.transform(r);
    if (size.isEmpty()) return;
    const width: u32 = @intCast(size.w);
    const height: u32 = @intCast(size.h);
    if (v.opened) |*o| {
        const t = &o.on.texture;
        if (t.pixels.width != width or t.pixels.height != height) {
            // The program may keep the rest of what it has.
            const id = try gpu.textures.open(context, width, height);
            gpu.textures.close(context, t.id);
            t.id = id;
            try t.pixels.resize(app.gpa, width, height);
            v.wants_frame = true;
        }
    } else {
        var pixels: Surface = .{};
        try pixels.resize(app.gpa, width, height);
        errdefer pixels.deinit(app.gpa);
        v.opened = .{ .window = window, .on = .{ .texture = .{ .id = try gpu.textures.open(context, width, height), .pixels = pixels } } };
        v.wants_frame = true;
    }
    const t = &v.opened.?.on.texture;
    t.pixels.scale = c.density;
    if (v.wants_frame) {
        const texture = try gpu.textures.begin(context, t.id);
        const drawn = v.drawFrame(.{ .width = width, .height = height, .on = .{ .texture = texture } });
        try gpu.textures.finish(context, t.id, t.pixels.pixels);
        try drawn;
    }
    try c.pushClip(r);
    defer c.popClip();
    c.drawSurface(&t.pixels, r.x, r.y);
}

fn drawFrame(v: *GpuView, target: Target) Error!void {
    const p = v.program.?;
    v.wants_frame = false;
    v.is_waiting = false;
    v.widget.removeTimeout();
    // Its own mistakes are not a reason to go on without it.
    p.draw(p.context, v, target) catch |err| app.fail(err);
    last_drawn = app.now();
    if (v.is_waiting) return;
    if (v.every) |seconds| try v.widget.addTimeout(seconds);
}
