// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A group with a place on the screen. A window inside of another one is
//! drawn as part of that, and clips its contents.

const std = @import("std");
const app = @import("app.zig");
const platform = @import("platform.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Color = @import("color.zig").Color;
const png = @import("png.zig");
const GpuView = @import("GpuView.zig");
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Surface = @import("Surface.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Window = @This();

const Error = app.Error;

pub var default_style: Style = .{ .parent = &Style.default, .box = &boxes.flat.symbol, .color = .gray75 };
/// For windows without their own. The same rules as for setIcon().
pub var default_icon: ?*const png.Image = null;

group: Group,
handle: ?platform.Handle = null,
kind: platform.Kind = .normal,
/// Set this before showing the window to choose where it goes.
placed: bool = false,
/// If null this follows from group.resizable.
limits: ?platform.SizeLimits = null,
/// Stay above this one.
child_of: ?*Window = null,
/// What the backend was told last.
known_limits: platform.SizeLimits = .{},
surface: Surface = .{},
/// What app.restyled was when the widgets were measured.
restyled: u32 = 0,
/// Has to be drawn even though no widget changed.
redraw_area: Rectangle = .{},
/// See Canvas.drawAgain().
later: std.ArrayList(Canvas.Later) = .empty,
/// When the timeout for the first of them is.
wakes_at: ?i96 = null,
/// What the backend was told last, or told us.
system_rect: Rectangle = .{},

/// Use setState() to change it. The user may do that, too.
state: platform.State = .normal,
/// Set this before showing the window. Without one the user cannot move or close it,
/// except with keys.
has_frame: bool = true,
/// See setIcon().
icon: ?*const png.Image = null,

/// See setShape().
shape: ?Shape = null,
shape_changed: bool = false,
/// How large it was drawn, in pixels.
shape_size: Rectangle = .{},

/// Draws all that is part of the window. Any colors but white will do, on a white
/// canvas of this size.
pub const Shape = struct {
    draw: *const fn (canvas: *Canvas, size: Rectangle, data: ?*anyopaque) error{OutOfMemory}!void,
    data: ?*anyopaque = null,

    /// The part of a picture that is not transparent, at the top left. The picture
    /// must stay in its place.
    pub fn fromImage(image: *const png.Image) Shape {
        return .{ .draw = drawImage, .data = @constCast(image) };
    }

    fn drawImage(c: *Canvas, _: Rectangle, data: ?*anyopaque) error{OutOfMemory}!void {
        const image: *const png.Image = @ptrCast(@alignCast(data.?));
        c.color = .black;
        for (0..image.height) |y| for (0..image.width) |x| {
            if (128 <= image.rgba[4 * (y * image.width + x) + 3]) c.fillRect(.init(@intCast(x), @intCast(y), 1, 1));
        };
    }
};

const vtable: Widget.VTable = .{
    .draw = Group.drawWidget,
    .handle = handleWidget,
    .layout = Group.layoutWidget,
    .measure = Group.measureWidget,
    .destroy = destroyWidget,
};

/// Hidden until show(). By default closing it only hides it. If the size is
/// zero then show() makes it as big as its contents, see Group.setLayout.
pub fn create(width: i32, height: i32, title: []const u8) error{OutOfMemory}!*Window {
    const w = try app.gpa.create(Window);
    errdefer app.gpa.destroy(w);
    w.* = init(&vtable, width, height, title);
    errdefer w.group.deinit();
    try w.widget().addShortcut(.{ .key = .escape });
    return w;
}

/// For structs that embed a window. They have their own vtable.
pub fn init(own_vtable: *const Widget.VTable, width: i32, height: i32, title: []const u8) Window {
    var w: Window = .{ .group = .init(own_vtable, .sized(width, height), title), .restyled = app.restyled };
    const base = w.widget();
    base.kind = .window;
    base.style = &default_style;
    base.flags.invisible = true;
    base.callback = .{ .function = hideOnClose };
    w.group.resizable = .none;
    return w;
}

/// For structs that embed a window.
pub fn deinit(w: *Window) void {
    w.close();
    w.group.deinit();
}

/// A window inside of a group.
pub fn createInside(parent: *Group, rect: Rectangle, title: []const u8) error{OutOfMemory}!*Window {
    const w = try create(rect.w, rect.h, title);
    errdefer w.destroy();
    w.widget().rect = rect;
    w.widget().flags.invisible = false;
    try parent.add(w.widget());
    return w;
}

pub fn destroy(w: *Window) void {
    w.widget().destroy();
}

fn destroyWidget(base: *Widget) void {
    const w = base.asWindow().?;
    w.deinit();
    app.gpa.destroy(w);
}

/// Makes a window that is no rectangle and has no frame. Set it before showing the
/// window; after that only another shape has an effect. It is drawn again when
/// the size changes. The widgets know nothing about it. Without a frame the user
/// needs another way to close the window; the escape key does that by default.
pub fn setShape(w: *Window, shape: ?Shape) void {
    w.shape = shape;
    w.shape_changed = true;
    w.widget().redraw();
}

fn sendShape(w: *Window, h: platform.Handle) Error!void {
    w.shape_changed = false;
    const set = app.backend.vtable.setShape orelse return;
    const shape = w.shape orelse return;
    const size: Rectangle = .sized(@max(1, w.widget().rect.w), @max(1, w.widget().rect.h));
    // The surface of the window may not be there yet.
    var surface: Surface = .{ .scale = app.scaleOf(w) };
    defer surface.deinit(app.gpa);
    try surface.resize(app.gpa, Surface.count(size.w, surface.scale), Surface.count(size.h, surface.scale));
    w.shape_size = surface.bounds();
    @memset(surface.pixels, Color.white.pixel());
    {
        var canvas: Canvas = .init(app.gpa, &surface, &app.fonts);
        defer canvas.deinit();
        canvas.color = .black;
        try shape.draw(&canvas, size, shape.data);
    }
    const pixels = try app.gpa.alloc(bool, surface.pixels.len);
    defer app.gpa.free(pixels);
    // More than half of it is covered, if the edges are smooth.
    for (pixels, surface.pixels) |*p, v| p.* = (v & 0xff) + (v >> 8 & 0xff) + (v >> 16) < 3 * 128;
    try set(app.backend.context, h, .{ .width = surface.width, .height = surface.height, .pixels = pixels });
}

pub fn widget(w: *Window) *Widget {
    return &w.group.widget;
}

fn hideOnClose(base: *Widget, _: ?*anyopaque) void {
    // The last chance for a text field that was edited.
    app.callPending();
    base.asWindow().?.hide();
}

/// Opens the window, or raises it if it is open.
pub fn show(w: *Window) Error!void {
    const base = w.widget();
    if (base.parent != null) return base.show();
    const vt = app.backend.vtable;
    if (w.handle) |h| {
        vt.show(app.backend.context, h);
        return;
    }
    const is_new_look = w.restyled != app.restyled;
    if (is_new_look) w.restyle();
    if (base.rect.w <= 0 or base.rect.h <= 0) {
        try base.fit();
    } else if (is_new_look and w.limits == null and w.group.kept_layout != null) {
        // As in updateLimits() for those that were open.
        const least = try w.naturalLimits();
        base.resize(.init(base.rect.x, base.rect.y, @max(base.rect.w, least.min_w), @max(base.rect.h, least.min_h)));
    }
    try base.layout();
    base.layout_damage = .{};
    const limits = w.limits orelse try w.naturalLimits();
    w.known_limits = limits;
    try app.windows.ensureUnusedCapacity(app.gpa, 1);
    const parent = if (w.child_of) |p| p.handle else null;
    const h = try vt.create(app.backend.context, .{
        .window = w,
        .title = base.label,
        .rect = base.rect,
        .position = if (w.placed) .{ .x = base.rect.x, .y = base.rect.y } else null,
        .kind = w.kind,
        .parent = parent,
        .limits = limits,
        .is_shaped = w.shape != null and vt.setShape != null,
        .has_frame = w.has_frame,
    });
    w.handle = h;
    w.system_rect = base.rect;
    app.windows.insertAssumeCapacity(0, w);
    base.flags.invisible = false;
    base.redraw();
    for (w.group.children.items) |child| _ = child.send(.show);
    try w.sendShape(h);
    if (w.kind == .normal) {
        try w.sendIcon(h);
        if (w.state != .normal) if (vt.setState) |set| set(app.backend.context, h, w.state);
    }
    vt.show(app.backend.context, h);
}

/// Everything in it is measured and drawn again.
pub fn restyle(w: *Window) void {
    w.restyled = app.restyled;
    restyleAll(w.widget());
}

fn restyleAll(w: *Widget) void {
    w.relayout();
    w.redraw();
    if (w.asGroup()) |g| for (g.children.items) |child| restyleAll(child);
}

pub fn hide(w: *Window) void {
    if (w.widget().parent != null) return w.widget().hide();
    w.close();
}

fn close(w: *Window) void {
    const h = w.handle orelse return;
    // Take along the windows that depend on this one.
    var i: usize = 0;
    while (i < app.windows.items.len) {
        const other = app.windows.items[i];
        if (other != w and other.child_of == w) {
            other.close();
            i = 0;
        } else i += 1;
    }
    for (w.group.children.items) |child| _ = child.send(.hide);
    w.handle = null;
    const index = std.mem.indexOfScalar(*Window, app.windows.items, w).?;
    _ = app.windows.orderedRemove(index);
    w.widget().throwFocus();
    w.widget().flags.invisible = true;
    GpuView.closeIn(w);
    app.backend.vtable.destroy(app.backend.context, h);
    w.surface.deinit(app.gpa);
    w.redraw_area = .{};
    w.later.clearAndFree(app.gpa);
    if (w.wakes_at != null) app.removeTimeout(.{ .function = laterIsNow, .data = w });
    w.wakes_at = null;
}

pub fn isShown(w: *const Window) bool {
    return w.handle != null;
}

/// Shows the window and blocks input to others until it is closed or
/// app.exitModal() is called.
pub fn exec(w: *Window) Error!void {
    const saved = app.modal();
    if (w.child_of == null) for (app.windows.items) |other| {
        if (other != w and other.kind == .normal) {
            w.child_of = other;
            break;
        }
    };
    try w.show();
    app.setModal(w.widget());
    while (app.modal() == w.widget() and !app.exitingModal()) try app.wait(null);
    w.hide();
    app.setModal(saved);
}

/// A window with something resizable may shrink until that is small.
fn naturalLimits(w: *Window) error{OutOfMemory}!platform.SizeLimits {
    if (w.group.kept_layout != null) {
        const size = try w.widget().measure();
        return .{ .min_w = size.w, .min_h = size.h };
    }
    const r = w.widget().rect;
    var inner: *Widget = w.widget();
    while (inner.asGroup()) |g| switch (g.resizable) {
        .none => {
            if (inner == w.widget()) return .{ .min_w = r.w, .min_h = r.h, .max_w = r.w, .max_h = r.h };
            break;
        },
        .all => break,
        .child => |c| inner = c,
    };
    return .{ .min_w = r.w - @max(0, inner.rect.w - 72), .min_h = r.h - @max(0, inner.rect.h - 72) };
}

pub fn setLimits(w: *Window, limits: platform.SizeLimits) void {
    w.limits = limits;
    if (w.handle) |h| app.backend.vtable.setLimits(app.backend.context, h, limits);
}

/// Works before the window is shown, too. It is only a wish: a desktop may not have all
/// of these, and a window that cannot change its size may stay as it is. "state" has what
/// really happened, at the latest when the program waits for events again. show() brings
/// back a minimized window.
pub fn setState(w: *Window, state: platform.State) void {
    if (w.kind != .normal or w.widget().parent != null) return;
    const h = w.handle orelse {
        w.state = state;
        return;
    };
    if (app.backend.vtable.setState) |set| set(app.backend.context, h, state);
}

/// For the title bar and lists of windows, if the desktop shows any there. 64 by 64 pixels
/// are a good size. The picture must stay in its place while the window exists. With null it
/// is default_icon; what is shown already keeps the old one then, if there is none.
pub fn setIcon(w: *Window, icon: ?*const png.Image) Error!void {
    w.icon = icon;
    if (w.handle) |h| if (w.kind == .normal) try w.sendIcon(h);
}

fn sendIcon(w: *Window, h: platform.Handle) Error!void {
    const set = app.backend.vtable.setIcon orelse return;
    const icon = w.icon orelse default_icon orelse return;
    if (0 < icon.width and 0 < icon.height) try set(app.backend.context, h, icon);
}

pub fn titleChanged(w: *Window) void {
    const h = w.handle orelse return;
    // Not worth failing for.
    app.backend.vtable.setTitle(app.backend.context, h, w.widget().label) catch {};
}

fn handleWidget(base: *Widget, e: Event) bool {
    if (Group.handleWidget(base, e)) return true;
    if (base.parent != null) return false;
    if (e == .shortcut and base.testShortcut()) {
        // Do not close everything if the key is held.
        if (!app.current.key_repeated) base.doCallback();
        return true;
    }
    return false;
}

/// The system moved or resized the window.
pub fn systemMoved(w: *Window, r: Rectangle) void {
    w.system_rect = r;
    w.widget().resize(r);
}

/// The surface still has the pixels, they only have to be shown again.
pub fn exposed(w: *Window, r: Rectangle) void {
    const pixels: platform.Units = .{ .scale = 1 / w.surface.scale };
    w.surface.dirty = w.surface.dirty.merge(pixels.areaBack(r));
    app.damaged = true;
}

/// Lays out, draws and shows what has changed.
pub fn flush(w: *Window) Error!void {
    const h = w.handle orelse return;
    const base = w.widget();
    if (base.layout_damage.any()) {
        if (w.limits == null and w.group.kept_layout != null) try w.updateLimits(h);
        try base.layout();
        base.layout_damage = .{};
    }
    if (!base.rect.eql(w.system_rect)) {
        w.system_rect = base.rect;
        app.backend.vtable.setRect(app.backend.context, h, base.rect);
    }
    try GpuView.placeIn(w);
    try w.render();
    if (w.shape != null and (w.shape_changed or !w.shape_size.eql(w.surface.bounds()))) try w.sendShape(h);
    const dirty = w.surface.dirty.intersect(w.surface.bounds());
    w.surface.dirty = .{};
    if (!dirty.isEmpty()) try app.backend.vtable.present(app.backend.context, h, &w.surface, dirty);
}

/// The contents may need more room than before.
fn updateLimits(w: *Window, h: platform.Handle) error{OutOfMemory}!void {
    const new = try w.naturalLimits();
    if (std.meta.eql(new, w.known_limits)) return;
    w.known_limits = new;
    app.backend.vtable.setLimits(app.backend.context, h, new);
    const r = w.widget().rect;
    w.widget().resize(.init(r.x, r.y, @max(r.w, new.min_w), @max(r.h, new.min_h)));
}

/// Brings the surface up to date.
fn render(w: *Window) error{OutOfMemory}!void {
    const base = w.widget();
    const scale = app.scaleOf(w);
    const width = Surface.count(base.rect.w, scale);
    const height = Surface.count(base.rect.h, scale);
    if (w.surface.width != width or w.surface.height != height or w.surface.scale != scale) {
        try w.surface.resize(app.gpa, width, height);
        w.surface.scale = scale;
        base.damage.all = true;
    }
    if (!base.damage.any() and w.redraw_area.isEmpty()) return;
    var canvas: Canvas = .init(app.gpa, &w.surface, &app.fonts);
    defer canvas.deinit();
    canvas.later = &w.later;
    const all = base.damage.all;
    if (base.damage.any()) {
        try base.draw(&canvas);
        base.damage = .{};
    }
    if (!all and !w.redraw_area.isEmpty()) {
        try canvas.pushClip(w.redraw_area);
        defer canvas.popClip();
        base.damage = .{ .expose = true };
        try base.draw(&canvas);
        base.damage = .{};
    }
    w.redraw_area = .{};
    try w.waitForLater();
}

fn waitForLater(w: *Window) error{OutOfMemory}!void {
    var first: ?i96 = null;
    for (w.later.items) |l| first = @min(first orelse l.at, l.at);
    if (w.wakes_at == first) return;
    const callback: app.Callback = .{ .function = laterIsNow, .data = w };
    app.removeTimeout(callback);
    w.wakes_at = null;
    if (first) |at| try app.addTimeoutAt(at, callback);
    w.wakes_at = first;
}

fn laterIsNow(data: ?*anyopaque) void {
    const w: *Window = @ptrCast(@alignCast(data.?));
    w.wakes_at = null;
    const now = app.now();
    var i = w.later.items.len;
    while (0 < i) {
        i -= 1;
        if (now < w.later.items[i].at) continue;
        w.redraw_area = w.redraw_area.merge(w.later.swapRemove(i).area);
        app.damaged = true;
    }
    w.waitForLater() catch |err| app.fail(err);
}
