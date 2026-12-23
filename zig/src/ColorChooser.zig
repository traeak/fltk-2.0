// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows all colors to pick one, with a bar for the brightness and cells to
//! keep some. ask() opens a window with one.

const std = @import("std");
const app = @import("app.zig");
const Button = @import("Button.zig");
const Canvas = @import("Canvas.zig");
const Color = @import("color.zig").Color;
const Event = @import("event.zig").Event;
const Group = @import("Group.zig");
const Input = @import("Input.zig");
const Menu = @import("Menu.zig");
const Style = @import("Style.zig");
const ValueInput = @import("ValueInput.zig");
const Widget = @import("Widget.zig");
const Window = @import("Window.zig");
const boxes = @import("boxes.zig");
const dialog = @import("dialog.zig");
const label_text = @import("label.zig");
const layouts = @import("Layout.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const row = layouts.row;
const column = layouts.column;
const fixed = layouts.fixed;
const grow = layouts.grow;
const ColorChooser = @This();

const Error = Widget.Error;

pub var default_style: Style = .{ .parent = &Style.default };

const cell_rows = 4;
const cell_columns = 16;

/// Shared by all choosers. The user puts colors there with the right button.
/// The first one means no color for choosers that allow it.
pub var cells: [cell_rows * cell_columns]Color = start: {
    var all: [cell_rows * cell_columns]Color = undefined;
    for (all[0..32], 0..) |*c, i| c.* = @fromBackingInt(@intCast(i));
    all[0] = .black;
    // Grays from black by 1/4, 1/3, 1/2, 2/3 and 3/4 to white.
    const grays = [16]u32{ 32, 32, 32, 37, 37, 39, 39, 43, 43, 47, 47, 49, 49, 55, 55, 55 };
    for (all[32..], 0..) |*c, i| c.* = @fromBackingInt(@intCast(grays[i % 16]));
    break :start all;
};

/// From 0 to 1.
pub const Rgb = struct {
    r: f32,
    g: f32,
    b: f32,

    pub fn of(c: Color) Rgb {
        const s = c.split();
        return .{ .r = fraction(s.r), .g = fraction(s.g), .b = fraction(s.b) };
    }
    pub fn color(c: Rgb) Color {
        return .rgb(byte(c.r), byte(c.g), byte(c.b));
    }
    /// Gray has no hue and black has no saturation. Those are the old ones.
    pub fn hsv(c: Rgb, old: Hsv) Hsv {
        const most = @max(c.r, c.g, c.b);
        const least = @min(c.r, c.g, c.b);
        var out: Hsv = .{ .h = old.h, .s = old.s, .v = most };
        if (most <= 0) return out;
        out.s = 1 - least / most;
        const range = most - least;
        if (range <= 0) return out;
        out.h = if (most == c.r) (c.g - c.b) / range else if (most == c.g) 2 + (c.b - c.r) / range else 4 + (c.r - c.g) / range;
        if (out.h < 0) out.h += 6;
        return out;
    }
};

/// The hue goes from 0 to 6: red, yellow, green, cyan, blue and magenta. The
/// others go from 0 to 1.
pub const Hsv = struct {
    h: f32 = 0,
    s: f32 = 0,
    v: f32 = 0,

    pub fn rgb(c: Hsv) Rgb {
        if (c.s < 5.0e-6) return .{ .r = c.v, .g = c.v, .b = c.v };
        const f = c.h - @floor(c.h);
        const p1 = c.v * (1 - c.s);
        const p2 = c.v * (1 - c.s * f);
        const p3 = c.v * (1 - c.s * (1 - f));
        return switch (@as(u32, @intFromFloat(@max(0, c.h))) % 6) {
            0 => .{ .r = c.v, .g = p3, .b = p1 },
            1 => .{ .r = p2, .g = c.v, .b = p1 },
            2 => .{ .r = p1, .g = c.v, .b = p3 },
            3 => .{ .r = p1, .g = p2, .b = c.v },
            4 => .{ .r = p3, .g = p1, .b = c.v },
            else => .{ .r = c.v, .g = p1, .b = p2 },
        };
    }
};

fn byte(v: f32) u8 {
    return @intFromFloat(std.math.clamp(v, 0, 1) * 255 + 0.5);
}
fn fraction(v: u8) f32 {
    return @as(f32, @floatFromInt(v)) / 255;
}

group: Group,
hues: *Part,
values: *Part,
/// Hidden until showAlpha().
alphas: *Part,
cell_part: *Part,
rgb: Rgb = .{ .r = 0, .g = 0, .b = 0 },
hsv: Hsv = .{},
alpha: f32 = 1,
/// If the user can choose to have no color.
allows_none: bool = false,
is_none: bool = false,

const vtable: Widget.VTable = .{ .draw = Group.drawWidget, .handle = Group.handleWidget, .measure = measure, .layout = layout, .destroy = destroy };

/// Calls back for every change by the user; with when.release only when the
/// mouse button goes up.
pub fn create(parent: *Group, rect: Rectangle, label: []const u8) Error!*ColorChooser {
    const k = try app.gpa.create(ColorChooser);
    k.* = .{ .group = .init(&vtable, rect, label), .hues = undefined, .values = undefined, .alphas = undefined, .cell_part = undefined };
    const w = &k.group.widget;
    w.when = .{ .changed = true };
    errdefer w.destroy();
    k.hues = try .create(&k.group, .hue, "Drag to change hue and saturation.\nWith ctrl only the saturation changes.");
    k.values = try .create(&k.group, .value, "Drag to change the brightness");
    k.alphas = try .create(&k.group, .alpha, "Drag to change how opaque it is");
    k.cell_part = try .create(&k.group, .cells, "Click to take a color.\nClick with the right button to keep the current one here.");
    k.alphas.widget.hide();
    try parent.add(w);
    return k;
}

fn from(w: *Widget) *ColorChooser {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const k = from(w);
    k.group.deinit();
    app.gpa.destroy(k);
}

/// Null if there is none, see allows_none.
pub fn color(k: *const ColorChooser) ?Color {
    return if (k.is_none) null else k.rgb.color();
}

/// None of these functions call back. True if this is another color.
pub fn setColor(k: *ColorChooser, to: ?Color) bool {
    if (to) |c| return k.setRgb(.of(c));
    if (k.is_none) return false;
    _ = k.setRgb(.of(k.group.widget.style.get(.color)));
    k.is_none = true;
    k.redrawParts();
    return true;
}

pub fn setRgb(k: *ColorChooser, to: Rgb) bool {
    const c: Rgb = .{ .r = std.math.clamp(to.r, 0, 1), .g = std.math.clamp(to.g, 0, 1), .b = std.math.clamp(to.b, 0, 1) };
    if (!k.is_none and std.meta.eql(c, k.rgb)) return false;
    k.is_none = false;
    k.rgb = c;
    k.hsv = c.hsv(k.hsv);
    k.redrawParts();
    return true;
}

pub fn setHsv(k: *ColorChooser, to: Hsv) bool {
    const c: Hsv = .{ .h = @mod(to.h, 6), .s = std.math.clamp(to.s, 0, 1), .v = std.math.clamp(to.v, 0, 1) };
    if (!k.is_none and std.meta.eql(c, k.hsv)) return false;
    k.is_none = false;
    k.hsv = c;
    k.rgb = c.rgb();
    k.redrawParts();
    return true;
}

pub fn setAlpha(k: *ColorChooser, to: f32) bool {
    const a = std.math.clamp(to, 0, 1);
    if (!k.is_none and a == k.alpha) return false;
    k.is_none = false;
    k.alpha = a;
    k.alphas.widget.redraw();
    return true;
}

pub fn showAlpha(k: *ColorChooser, on: bool) void {
    if (on) k.alphas.widget.show() else k.alphas.widget.hide();
    k.group.widget.relayout();
}

fn redrawParts(k: *ColorChooser) void {
    for ([_]*Part{ k.hues, k.values, k.alphas }) |p| p.widget.redraw();
}

/// This may call back, so do nothing after it.
fn tell(k: *ColorChooser) void {
    const w = &k.group.widget;
    w.flags.changed = !w.when.changed;
    if (w.when.changed) w.doCallback();
}

fn measure(w: *const Widget) Error!Widget.Size {
    const k: *const ColorChooser = from(@constCast(w));
    return .{ .w = if (k.alphas.widget.visible()) 228 else 200, .h = 155 };
}

fn layout(w: *Widget) Error!void {
    const k = from(w);
    try Widget.layoutDefault(w);
    const all = w.rect;
    const cells_h = @min(@divTrunc(all.w * cell_rows, cell_columns), @divTrunc(all.h, 3));
    const h = all.h - cells_h;
    const bar = @min(28, @divTrunc(all.w, 7));
    k.cell_part.widget.resize(.init(0, h, all.w, cells_h));
    var x = all.w;
    for ([_]*Part{ k.alphas, k.values }) |p| if (p.widget.visible()) {
        x -= bar;
        p.widget.resize(.init(x, 0, bar, h));
    };
    k.hues.widget.resize(.init(0, 0, x, h));
    for (k.group.children.items) |child| {
        if (!child.layout_damage.any()) continue;
        try child.layout();
        child.layout_damage = .{};
    }
}

const Part = struct {
    widget: Widget,
    what: What,
    /// When the mouse button went down. The color stays exactly the same
    /// while the mouse is near to where it was.
    start: Hsv = .{},
    start_alpha: f32 = 0,

    const What = enum { hue, value, alpha, cells };
    const knob = 6;

    const part_vtable: Widget.VTable = .{ .draw = drawPart, .handle = handle, .destroy = destroyPart };

    fn create(g: *Group, what: What, tooltip: []const u8) Error!*Part {
        const p = try app.gpa.create(Part);
        p.* = .{ .what = what, .widget = .{ .vtable = &part_vtable, .rect = .{}, .style = &default_style, .tooltip = tooltip } };
        errdefer p.widget.destroy();
        try g.add(&p.widget);
        return p;
    }

    fn destroyPart(w: *Widget) void {
        const p: *Part = @alignCast(@fieldParentPtr("widget", w));
        w.deinit();
        app.gpa.destroy(p);
    }

    fn chooser(p: *const Part) *ColorChooser {
        return @alignCast(@fieldParentPtr("group", p.widget.parent.?));
    }

    fn inside(p: *const Part) Rectangle {
        const w = &p.widget;
        return w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    }

    fn handle(w: *Widget, e: Event) bool {
        const p: *Part = @alignCast(@fieldParentPtr("widget", w));
        const k = p.chooser();
        switch (e) {
            .push => {
                if (w.isPushed()) return true;
                p.start = k.hsv;
                p.start_alpha = k.alpha;
                p.drag();
                return true;
            },
            .drag => {
                p.drag();
                return true;
            },
            .release => {
                if (w.isPushed()) return true;
                if (p.what == .cells) return p.clickCell();
                const g = &k.group.widget;
                if (g.when.release and (g.flags.changed or g.when.not_changed)) {
                    g.flags.changed = false;
                    g.doCallback();
                }
                return true;
            },
            else => return Widget.handleDefault(w, e),
        }
    }

    fn near(now: f32, start: f32, reach: f32) f32 {
        return if (@abs(now - start) < reach) start else now;
    }

    fn drag(p: *Part) void {
        const k = p.chooser();
        const r = p.inside();
        const w: f32 = @floatFromInt(@max(1, r.w));
        const h: f32 = @floatFromInt(@max(1, r.h));
        const x = @as(f32, @floatFromInt(app.current.x - r.x)) / w;
        const y = std.math.clamp(1 - @as(f32, @floatFromInt(app.current.y - r.y)) / h, 0, 1);
        const changed = switch (p.what) {
            .hue => change: {
                // Just before the end, as there it starts again with red.
                const hue = near(std.math.clamp(x * 6, 0, 5.999), p.start.h, 18 / w);
                break :change k.setHsv(.{
                    .h = if (app.current.modifiers.ctrl) k.hsv.h else hue,
                    .s = near(y, p.start.s, 3 / h),
                    .v = k.hsv.v,
                });
            },
            .value => k.setHsv(.{ .h = k.hsv.h, .s = k.hsv.s, .v = near(y, p.start.v, 3 / h) }),
            .alpha => k.setAlpha(near(y, p.start_alpha, 3 / h)),
            .cells => false,
        };
        if (changed) k.tell();
    }

    fn clickCell(p: *Part) bool {
        const w = &p.widget;
        if (!Widget.eventInside(.sized(w.rect.w, w.rect.h))) return true;
        const x: usize = @intCast(@divTrunc(app.current.x * cell_columns, w.rect.w));
        const y: usize = @intCast(@divTrunc(app.current.y * cell_rows, w.rect.h));
        const i = y * cell_columns + x;
        const k = p.chooser();
        if (app.current.button == .left) {
            const g = &k.group.widget;
            if (!k.setColor(if (i == 0 and k.allows_none) null else cells[i])) return true;
            // There is nothing to wait for.
            if (g.when.changed or g.when.release) g.doCallback();
        } else if (i > 0) if (k.color()) |c| {
            cells[i] = c;
            w.redraw();
        };
        return true;
    }

    fn drawPart(w: *Widget, c: *Canvas) Error!void {
        const p: *Part = @alignCast(@fieldParentPtr("widget", w));
        w.flags.highlight = false;
        if (p.what == .cells) return p.drawCells(c);
        try w.drawBox(c);
        const r = p.inside();
        if (r.w <= 0 or r.h <= 0) return;
        const d = c.transform(r);
        const pixels = try app.gpa.alloc([4]u8, @as(usize, @intCast(d.w)) * @as(usize, @intCast(d.h)));
        defer app.gpa.free(pixels);
        p.fill(pixels, @intCast(d.w), @intCast(d.h));
        c.drawImageIn(std.mem.sliceAsBytes(pixels), @intCast(d.w), r);

        const k = p.chooser();
        const y = place(1 - switch (p.what) {
            .hue => k.hsv.s,
            .value => k.hsv.v,
            else => k.alpha,
        }, r.h);
        const mark: Rectangle = if (p.what == .hue)
            .init(r.x + place(k.hsv.h / 6, r.w), r.y + y, knob, knob)
        else
            .init(r.x, r.y + y, r.w, knob);
        c.setStyle(w.style, .{ .output = true });
        c.background = w.style.get(.button_color);
        try w.style.get(.button_box).draw(c, mark);
    }

    fn place(v: f32, length: i32) i32 {
        const most = @max(0, length - knob);
        return std.math.clamp(@as(i32, @intFromFloat(v * @as(f32, @floatFromInt(most)))), 0, most);
    }

    fn fill(p: *const Part, pixels: [][4]u8, w: usize, h: usize) void {
        const k = p.chooser();
        const full = (Hsv{ .h = k.hsv.h, .s = k.hsv.s, .v = 1 }).rgb();
        for (0..h) |y| {
            const line = pixels[y * w ..][0..w];
            const down = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(h));
            // The middle of the knob shows the color.
            const past = std.math.clamp((@as(f32, @floatFromInt(y)) - 3) / @max(1, @as(f32, @floatFromInt(h)) - 6), 0, 1);
            for (line, 0..) |*pixel, x| {
                const v: Rgb = switch (p.what) {
                    .hue => (Hsv{ .h = 6 * @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(w)), .s = 1 - down, .v = k.hsv.v }).rgb(),
                    .value => .{ .r = full.r * (1 - past), .g = full.g * (1 - past), .b = full.b * (1 - past) },
                    else => over: {
                        const behind: f32 = if ((x ^ y) & 8 != 0) past else 0;
                        const a = 1 - past;
                        break :over .{ .r = k.rgb.r * a + behind, .g = k.rgb.g * a + behind, .b = k.rgb.b * a + behind };
                    },
                };
                pixel.* = .{ byte(v.r), byte(v.g), byte(v.b), 255 };
            }
        }
    }

    fn drawCells(p: *Part, c: *Canvas) Error!void {
        const w = &p.widget;
        const none = p.chooser().allows_none;
        for (cells, 0..) |value, i| {
            const x: i32 = @intCast(i % cell_columns);
            const y: i32 = @intCast(i / cell_columns);
            const left = @divTrunc(x * w.rect.w, cell_columns);
            const top = @divTrunc(y * w.rect.h, cell_rows);
            const r: Rectangle = .init(left, top, @divTrunc((x + 1) * w.rect.w, cell_columns) - left, @divTrunc((y + 1) * w.rect.h, cell_rows) - top);
            try drawSample(w, c, r, &boxes.thin_down.symbol, if (i == 0 and none) null else value);
        }
    }
};

fn drawSample(w: *const Widget, c: *Canvas, r: Rectangle, box: *const @import("Symbol.zig"), value: ?Color) Error!void {
    c.setStyle(w.style, .{ .output = true });
    c.background = value orelse .gray75;
    try box.draw(c, r);
    if (value != null) return;
    c.color = .black;
    const inner = box.inset(.{}, r);
    try c.pushClip(inner);
    defer c.popClip();
    try label_text.drawText(c, "@7+", inner, .{});
}

// The window

pub const Choice = struct { color: ?Color, alpha: f32 = 1 };

pub const Options = struct {
    /// Lets the user change it.
    alpha: bool = false,
    /// Lets the user choose no color.
    none: bool = false,
};

/// Waits until the user has chosen. Null for cancel.
pub fn ask(title: []const u8, start: Choice, options: Options) app.Error!?Choice {
    var p: Picker = undefined;
    try p.init(title, start, options);
    defer p.deinit();
    try p.window.exec();
    return if (p.accepted) .{ .color = p.chooser.color(), .alpha = p.chooser.alpha } else null;
}

/// What the numbers in the window mean. It is remembered.
pub var mode: Mode = .rgb;

pub const Mode = enum { rgb, byte, hsv };

/// The window of ask(), for programs that do not want to wait.
pub const Picker = struct {
    window: *Window,
    chooser: *ColorChooser,
    numbers: [4]*ValueInput,
    hex: *Input,
    modes: *Menu,
    new: *Widget,
    accepted: bool = false,

    const sample_vtable: Widget.VTable = .{ .draw = drawNew, .destroy = destroySample };
    const Sample = struct { widget: Widget, color: ?Color };

    fn createSample(g: *Group, value: ?Color) Error!*Widget {
        const s = try app.gpa.create(Sample);
        s.* = .{ .color = value, .widget = .{ .vtable = &sample_vtable, .rect = .{}, .style = &default_style, .wanted = .{ .h = 21 } } };
        errdefer s.widget.destroy();
        try g.add(&s.widget);
        return &s.widget;
    }
    fn destroySample(w: *Widget) void {
        const s: *Sample = @alignCast(@fieldParentPtr("widget", w));
        w.deinit();
        app.gpa.destroy(s);
    }
    fn drawNew(w: *Widget, c: *Canvas) Error!void {
        const s: *Sample = @alignCast(@fieldParentPtr("widget", w));
        try drawSample(w, c, .sized(w.rect.w, w.rect.h), &boxes.engraved.symbol, s.color);
    }

    /// It must stay in the same place until deinit().
    pub fn init(p: *Picker, title: []const u8, start: Choice, options: Options) Error!void {
        p.* = .{ .window = try .create(0, 0, title), .chooser = undefined, .numbers = undefined, .hex = undefined, .modes = undefined, .new = undefined };
        errdefer p.window.destroy();
        const g = &p.window.group;
        const k: *ColorChooser = try .create(g, .{}, "");
        p.chooser = k;
        k.allows_none = options.none;
        k.showAlpha(options.alpha);
        _ = k.setColor(start.color orelse if (options.none) null else .black);
        k.alpha = std.math.clamp(start.alpha, 0, 1);
        k.group.widget.setCallback(chosen, p);

        for (&p.numbers) |*n| {
            n.* = try .create(g, .{}, "");
            n.*.input.columns = 6;
            n.*.group.widget.setCallback(typedNumber, p);
        }
        if (!options.alpha) p.numbers[3].group.widget.hide();
        p.modes = try .create(.choice, g, .{}, "");
        for (std.enums.values(Mode)) |m| _ = try p.modes.add(@tagName(m), null, null);
        p.modes.setValue(@backingInt(mode));
        p.modes.widget().setCallback(changeMode, p);
        p.hex = try .create(g, .{}, "");
        p.hex.columns = 8;
        p.hex.widget.when = .{ .changed = true };
        p.hex.widget.tooltip = "Red, green and blue as in #ff8000";
        p.hex.widget.setCallback(typedHex, p);

        p.new = try createSample(g, k.color());
        const old = try createSample(g, k.color());
        const accept: *Button = try .createReturn(g, .{}, dialog.ok);
        accept.widget.setCallback(acceptIt, p);
        const refuse: *Button = try .create(g, .{}, dialog.cancel);
        refuse.widget.setCallback(refuseIt, p);
        try layouts.sameWidth(&.{ &accept.widget, &refuse.widget });
        try g.setLayout(column(&.{
            grow(k),
            fixed(row(&.{ grow(p.numbers[0]), grow(p.numbers[1]), grow(p.numbers[2]), grow(p.numbers[3]) })),
            fixed(row(&.{ fixed(p.modes), grow(p.hex) })),
            fixed(row(&.{
                grow(column(&.{ fixed(p.new), fixed(accept) })),
                grow(column(&.{ fixed(old), fixed(refuse) })),
            })),
        }), .{});
        try p.refresh(.all);
    }

    pub fn deinit(p: *Picker) void {
        p.window.destroy();
    }

    fn picker(data: ?*anyopaque) *Picker {
        return @ptrCast(@alignCast(data.?));
    }

    /// Leaves alone what the user is typing into.
    fn refresh(p: *Picker, what: enum { all, not_numbers, not_hex }) Error!void {
        const k = p.chooser;
        const sample: *Sample = @alignCast(@fieldParentPtr("widget", p.new));
        sample.color = k.color();
        p.new.redraw();
        if (what != .not_hex) {
            var buffer: [7]u8 = undefined;
            const text = std.fmt.bufPrint(&buffer, "#{x:0>2}{x:0>2}{x:0>2}", .{ byte(k.rgb.r), byte(k.rgb.g), byte(k.rgb.b) }) catch unreachable;
            try p.hex.setText(if (k.is_none) "" else text);
        }
        if (what == .not_numbers) return;
        const most: f64 = if (mode == .byte) 255 else 1;
        const step: f64 = if (mode == .byte) 1 else 0.001;
        const values: [4]f32 = switch (mode) {
            .rgb => .{ k.rgb.r, k.rgb.g, k.rgb.b, k.alpha },
            .byte => .{ @floatFromInt(byte(k.rgb.r)), @floatFromInt(byte(k.rgb.g)), @floatFromInt(byte(k.rgb.b)), @floatFromInt(byte(k.alpha)) },
            .hsv => .{ k.hsv.h * 60, k.hsv.s, k.hsv.v, k.alpha },
        };
        for (p.numbers, values, 0..) |n, v, i| {
            const hue = mode == .hsv and i == 0;
            // In whole steps, as the digits are shown.
            const wanted = if (hue) @round(v) else if (mode == .byte) v else @round(v * 1000) / 1000;
            n.number.value = wanted;
            try n.setRange(0, if (hue) 360 else most, if (hue) 1 else step);
            try n.setValue(wanted);
        }
    }

    fn chosen(_: *Widget, data: ?*anyopaque) void {
        picker(data).refresh(.all) catch |err| app.fail(err);
    }

    fn typedNumber(_: *Widget, data: ?*anyopaque) void {
        const p = picker(data);
        const k = p.chooser;
        var v: [4]f32 = undefined;
        for (p.numbers, &v) |n, *to| to.* = @floatCast(n.value());
        if (mode == .byte) for (&v) |*to| {
            to.* /= 255;
        };
        _ = if (mode == .hsv) k.setHsv(.{ .h = v[0] / 60, .s = v[1], .v = v[2] }) else k.setRgb(.{ .r = v[0], .g = v[1], .b = v[2] });
        if (k.alphas.widget.visible()) _ = k.setAlpha(v[3]);
        p.refresh(.not_numbers) catch |err| app.fail(err);
    }

    fn typedHex(_: *Widget, data: ?*anyopaque) void {
        const p = picker(data);
        const text = std.mem.trim(u8, p.hex.text(), " ");
        // Not yet complete.
        const c = Color.parse(text) orelse return;
        if (text[0] == '#' and text.len != 7) return;
        _ = p.chooser.setColor(c);
        p.refresh(.not_hex) catch |err| app.fail(err);
    }

    fn changeMode(_: *Widget, data: ?*anyopaque) void {
        const p = picker(data);
        mode = @fromBackingInt(@intCast(p.modes.value() orelse return));
        p.refresh(.all) catch |err| app.fail(err);
    }

    fn acceptIt(_: *Widget, data: ?*anyopaque) void {
        const p = picker(data);
        p.accepted = true;
        p.window.hide();
    }

    fn refuseIt(_: *Widget, data: ?*anyopaque) void {
        picker(data).window.hide();
    }
};
