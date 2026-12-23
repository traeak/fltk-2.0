// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A number that the user can change, for sliders and the like.

const std = @import("std");
const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Widget = @import("Widget.zig");
const Valuator = @This();

/// Change it with set() or a function of the widget, so that it shows.
value: f64 = 0,
/// May be more than the maximum, to turn the direction around.
minimum: f64 = 0,
maximum: f64 = 1,
/// The user only gets multiples of this. Zero allows everything.
step: f64 = 0,
/// How far an arrow key goes, or null for something that suits the range.
line_size: ?f64 = null,
/// Before the user began to change it.
previous: f64 = 0,
/// Smooth wheels turn by less than a step at a time. This is what is left.
turned: f64 = 0,

pub fn line(v: *const Valuator) f64 {
    if (v.line_size) |size| return size;
    if (v.step >= 1) return v.step;
    return @max(v.step, @min(1, @abs(v.maximum - v.minimum) / 50));
}

/// True if this is another value than before. Does not call back.
pub fn set(v: *Valuator, w: *Widget, to: f64) bool {
    w.flags.changed = false;
    if (to == v.value) return false;
    v.value = to;
    w.redrawFor(.{ .value = true });
    return true;
}

/// Call this when the user starts to change the value.
pub fn begin(v: *Valuator) void {
    v.previous = v.value;
    v.turned = 0;
}

/// Where the mouse wheel goes, for change() or the like.
pub fn wheelTarget(v: *Valuator, by: f64) f64 {
    const wanted = v.value + v.turned + by;
    v.begin();
    const to = v.rounded(wanted);
    if (@abs(wanted - to) < v.step) v.turned = wanted - to;
    return to;
}

/// The nearest value that the user may choose. If it was outside of the range
/// at the beginning it can stay there.
pub fn rounded(v: *const Valuator, wanted: f64) f64 {
    var to = wanted;
    if (v.step > 0) {
        // Dividing by the whole number gives the exact 0.3 instead of 3 * 0.1.
        const parts = @round(1 / v.step);
        to = if (v.step < 1 and @abs(parts * v.step - 1) < 0.001)
            @round(to * parts) / parts
        else
            @round(to / v.step) * v.step;
    } else if (v.previous != 0 and @abs(to / v.previous) < 1e-5) {
        to = 0;
    }
    const low = @min(v.minimum, v.maximum);
    const high = @max(v.minimum, v.maximum);
    if (to < low and v.previous >= low) return low;
    if (to > high and v.previous <= high) return high;
    return to;
}

/// Tells the program about a change by the user. Do nothing after it. With
/// when.changed the program must not destroy the widget, as for buttons.
pub fn notify(w: *Widget) void {
    if (w.when.changed or (w.when.release and !isHeld(w))) return w.doCallback();
    w.flags.changed = true;
}

/// If the button will go up later. While a push is handled the widget does not
/// count as pushed yet.
pub fn isHeld(w: *const Widget) bool {
    return w.isPushed() or (app.pushed() == null and app.current.buttons != 0);
}

/// For when the mouse button goes up. Do nothing after it.
pub fn released(v: *const Valuator, w: *Widget) void {
    if (!w.when.release or w.isPushed()) return;
    w.flags.changed = false;
    if (v.value != v.previous or w.when.not_changed) w.doCallback();
}

/// Where the current key goes, if it is one that changes the value.
pub fn keyTarget(v: *const Valuator) ?f64 {
    const m = app.current.modifiers;
    var by = v.line();
    if (m.shift or m.ctrl or m.alt) by *= 10;
    if (v.maximum < v.minimum) by = -by;
    return switch (app.current.key) {
        .left, .down => v.value - by,
        .right, .up => v.value + by,
        .home => if (std.math.isFinite(v.minimum)) v.minimum else null,
        .end => if (std.math.isFinite(v.maximum)) v.maximum else null,
        else => null,
    };
}

/// A change by the user. This may call back, so do nothing after it.
pub fn change(v: *Valuator, w: *Widget, to: f64) void {
    if (v.set(w, v.rounded(to))) notify(w);
}

/// What all widgets with a number do with the keys, the wheel and so on. This
/// may call back, so do nothing after it.
pub fn handle(v: *Valuator, w: *Widget, e: Event) bool {
    switch (e) {
        .focus, .unfocus => w.redraw(),
        .release => {
            w.redrawFor(.{ .highlight = true });
            v.released(w);
        },
        .key => {
            const to = v.keyTarget() orelse return false;
            v.begin();
            v.change(w, to);
        },
        .mouse_wheel => {
            const by: f64 = app.current.dx - app.current.dy;
            if (by == 0) return false;
            v.change(w, v.wheelTarget(by * v.line()));
        },
        else => return Widget.handleDefault(w, e),
    }
    return true;
}

/// How far along the range the value is, from 0 to 1.
pub fn fraction(v: *const Valuator) f64 {
    const f = (v.value - v.minimum) / (v.maximum - v.minimum);
    return if (std.math.isFinite(f)) std.math.clamp(f, 0, 1) else 0;
}

pub const Buffer = [400]u8;

/// With as many digits as the step has.
pub fn format(v: *const Valuator, buffer: *Buffer) []const u8 {
    if (v.step == 0) return formatShort(v.value, buffer);
    var digits: usize = 0;
    var scaled = v.step;
    while (digits < 8 and @abs(scaled - @round(scaled)) > 1e-6 * scaled) : (digits += 1) scaled *= 10;
    // Avoids "-0".
    const value = if (@abs(v.value) * std.math.pow(f64, 10, @floatFromInt(digits)) < 0.5) 0 else v.value;
    return std.fmt.bufPrint(buffer, "{[v]d:.[digits]}", .{ .v = value, .digits = digits }) catch unreachable;
}

/// Six digits, or as many as it takes to the left of the point.
pub fn formatShort(value: f64, buffer: *Buffer) []const u8 {
    if (value == 0 or !std.math.isFinite(value)) return std.fmt.bufPrint(buffer, "{d}", .{value}) catch unreachable;
    const size = @floor(@log10(@abs(value)));
    if (size > 14 or size < -9) return std.fmt.bufPrint(buffer, "{e:.5}", .{value}) catch unreachable;
    const scale = std.math.pow(f64, 10, @max(0, 5 - size));
    return std.fmt.bufPrint(buffer, "{d}", .{@round(value * scale) / scale}) catch unreachable;
}

test rounded {
    const expectEqual = std.testing.expectEqual;
    var v: Valuator = .{ .step = 0.1 };
    try expectEqual(0.3, v.rounded(0.31));
    try expectEqual(1, v.rounded(7));
    v = .{ .value = 20, .maximum = 10, .step = 5 };
    v.begin();
    try expectEqual(15, v.rounded(16)); // Can come back into the range.
    try expectEqual(25, v.rounded(24));
    v = .{ .minimum = 10, .maximum = 0, .step = 1 };
    try expectEqual(10, v.rounded(12));
}

test format {
    var b: Buffer = undefined;
    const expect = std.testing.expectEqualStrings;
    try expect("0.25", (Valuator{ .value = 0.25, .step = 0.05 }).format(&b));
    try expect("3", (Valuator{ .value = 3, .step = 1 }).format(&b));
    try expect("0.0", (Valuator{ .value = -0.01, .step = 0.5 }).format(&b));
    try expect("0.3", (Valuator{ .value = 0.1 + 0.2 }).format(&b));
    try expect("1234567", (Valuator{ .value = 1234567 }).format(&b));
    try expect("1.00000e30", formatShort(1e30, &b));
}
