// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A backend without a screen, for tests and for making pictures of windows.
//! Events come from post().

const std = @import("std");
const app = @import("app.zig");
const platform = @import("platform.zig");
const event = @import("event.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Surface = @import("Surface.zig");
const Window = @import("Window.zig");
const Headless = @This();

const Error = platform.Error;

gpa: std.mem.Allocator,
io: std.Io,
queue: std.ArrayList(Posted) = .empty,
woken: std.atomic.Value(bool) = .init(false),
/// What present() was last called with.
presented: Rectangle = .{},
present_count: usize = 0,
clipboards: std.EnumArray(event.Clipboard, std.ArrayList(u8)) = .initFill(.empty),
grabbed: bool = false,
cursor: platform.Cursor = .default,
screen_rect: Rectangle = .sized(1920, 1080),
/// Pixels per unit.
scale: f32 = 1,
/// What a window was last asked to be. Post a `state` to make it happen.
state: platform.State = .normal,
/// Where the text cursor was last, in its window.
text_spot: Rectangle = .{},
/// What the input method keeps of composed text when it is interrupted.
composed_kept: []const u8 = "",
/// How often it was.
composing_ended: usize = 0,
/// The size of the last icon.
icon_size: Rectangle = .{},
/// What setShape() was last called with. The pixels are ours.
mask: platform.Mask = .{ .width = 0, .height = 0, .pixels = &.{} },

/// Which kind a GpuView gets. Nothing is drawn; textures end up in gpu_color.
gpu: ?std.meta.Tag(platform.Gpu) = null,
gpu_color: u32 = 0,
gpu_open: usize = 0,
/// Where the last window of a view was put.
gpu_whole: Rectangle = .{},
gpu_seen: Rectangle = .{},

const Posted = struct { window: *Window, incoming: platform.Incoming };

pub fn init(gpa: std.mem.Allocator, io: std.Io) Headless {
    return .{ .gpa = gpa, .io = io };
}

/// Valid until app.deinit().
pub fn backend(h: *Headless) platform.Backend {
    return .{ .context = h, .vtable = &.{
        .deinit = deinit,
        .create = create,
        .destroy = destroy,
        .show = ignore,
        .gpu = gpuOf,
        .setTitle = setTitle,
        .setLimits = setLimits,
        .setRect = setRect,
        .scale = scaleOf,
        .present = present,
        .setClipboard = setClipboard,
        .requestClipboard = requestClipboard,
        .grab = grab,
        .setCursor = setCursor,
        .setShape = setShape,
        .setState = setState,
        .setIcon = setIcon,
        .setTextSpot = setTextSpot,
        .endComposing = endComposing,
        .screen = screen,
        .wait = wait,
        .wake = wake,
    } };
}

pub fn post(h: *Headless, window: *Window, incoming: platform.Incoming) error{OutOfMemory}!void {
    try h.queue.append(h.gpa, .{ .window = window, .incoming = incoming });
}

/// Moves there, pushes and releases the left button.
pub fn click(h: *Headless, window: *Window, x: i32, y: i32) error{OutOfMemory}!void {
    try h.post(window, .{ .pointer_move = .{ .x = x, .y = y } });
    for ([_]bool{ true, false }) |down|
        try h.post(window, .{ .button = .{ .at = .{ .x = x, .y = y }, .button = .left, .down = down, .time_ms = 0 } });
}

fn from(context: *anyopaque) *Headless {
    return @ptrCast(@alignCast(context));
}

fn deinit(context: *anyopaque) void {
    const h = from(context);
    h.queue.deinit(h.gpa);
    h.gpa.free(h.mask.pixels);
    for (&h.clipboards.values) |*text| text.deinit(h.gpa);
}

fn setClipboard(context: *anyopaque, which: event.Clipboard, text: []const u8) Error!void {
    const h = from(context);
    const kept = h.clipboards.getPtr(which);
    kept.clearRetainingCapacity();
    try kept.appendSlice(h.gpa, text);
}
fn requestClipboard(context: *anyopaque, which: event.Clipboard) void {
    app.pasted(from(context).clipboards.get(which).items);
}
fn grab(context: *anyopaque, handle: ?platform.Handle) void {
    from(context).grabbed = handle != null;
}
fn setCursor(context: *anyopaque, _: platform.Handle, cursor: platform.Cursor) void {
    from(context).cursor = cursor;
}
fn setShape(context: *anyopaque, _: platform.Handle, mask: platform.Mask) Error!void {
    const h = from(context);
    const copy = try h.gpa.dupe(bool, mask.pixels);
    h.gpa.free(h.mask.pixels);
    h.mask = .{ .width = mask.width, .height = mask.height, .pixels = copy };
}
fn setState(context: *anyopaque, _: platform.Handle, state: platform.State) void {
    from(context).state = state;
}
fn setTextSpot(context: *anyopaque, _: platform.Handle, r: Rectangle) void {
    from(context).text_spot = r;
}
fn endComposing(context: *anyopaque, _: platform.Handle) error{OutOfMemory}!?[]u8 {
    const h = from(context);
    h.composing_ended += 1;
    return if (0 < h.composed_kept.len) try app.gpa.dupe(u8, h.composed_kept) else null;
}
fn setIcon(context: *anyopaque, _: platform.Handle, icon: *const @import("image.zig").Image) Error!void {
    from(context).icon_size = .sized(@intCast(icon.width), @intCast(icon.height));
}
fn screen(context: *anyopaque, _: i32, _: i32) Rectangle {
    return from(context).screen_rect;
}

fn scaleOf(context: *anyopaque, _: ?platform.Handle) f32 {
    return app.forced_scale orelse from(context).scale;
}

fn create(_: *anyopaque, options: platform.Options) Error!platform.Handle {
    return @fromBackingInt(@intCast(@intFromPtr(options.window)));
}

fn destroy(context: *anyopaque, handle: platform.Handle) void {
    const h = from(context);
    var i = h.queue.items.len;
    while (0 < i) {
        i -= 1;
        if (@intFromPtr(h.queue.items[i].window) == @backingInt(handle)) _ = h.queue.orderedRemove(i);
    }
}

fn ignore(_: *anyopaque, _: platform.Handle) void {}
fn setTitle(_: *anyopaque, _: platform.Handle, _: []const u8) Error!void {}
fn setLimits(_: *anyopaque, _: platform.Handle, _: platform.SizeLimits) void {}
fn setRect(_: *anyopaque, _: platform.Handle, _: Rectangle) void {}

fn present(context: *anyopaque, _: platform.Handle, _: *const Surface, r: Rectangle) Error!void {
    const h = from(context);
    h.presented = r;
    h.present_count += 1;
}

fn gpuOf(context: *anyopaque) ?platform.Gpu {
    return switch (from(context).gpu orelse return null) {
        .textures => .{ .textures = .{ .open = openTexture, .begin = beginTexture, .finish = finishTexture, .close = closeGpu } },
        .windows => .{ .windows = .{ .open = openView, .place = placeView, .close = closeGpu } },
    };
}
fn openTexture(context: *anyopaque, _: u32, _: u32) Error!usize {
    from(context).gpu_open += 1;
    return 1;
}
fn beginTexture(context: *anyopaque, _: usize) Error!platform.Gpu.Texture {
    return .{ .device = context, .commands = context, .texture = context };
}
fn finishTexture(context: *anyopaque, _: usize, pixels: []u32) Error!void {
    @memset(pixels, from(context).gpu_color);
}
fn openView(context: *anyopaque, _: platform.Handle, _: *@import("GpuView.zig")) Error!platform.Gpu.NativeWindow {
    from(context).gpu_open += 1;
    return .{ .display = context, .id = 1, .visual = context, .depth = 24 };
}
fn placeView(context: *anyopaque, _: usize, whole: Rectangle, seen: Rectangle) void {
    const h = from(context);
    h.gpu_whole = whole;
    h.gpu_seen = seen;
}
fn closeGpu(context: *anyopaque, _: usize) void {
    from(context).gpu_open -= 1;
}

fn wait(context: *anyopaque, timeout_ns: ?u64) Error!void {
    const h = from(context);
    if (h.queue.items.len == 0 and !h.woken.load(.acquire)) {
        // Nothing could ever end this.
        const ns = timeout_ns orelse return error.BackendFailed;
        if (0 < ns) h.io.sleep(.fromNanoseconds(ns), .awake) catch return error.BackendFailed;
    }
    h.woken.store(false, .release);
    while (0 < h.queue.items.len) {
        const p = h.queue.orderedRemove(0);
        app.dispatch(p.window, p.incoming);
    }
}

fn wake(context: *anyopaque) void {
    from(context).woken.store(true, .release);
}
