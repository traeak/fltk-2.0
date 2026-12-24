// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

const std = @import("std");

/// Widget state and drawing options. The bits match fltk/Flags.h.
pub const Flags = packed struct(u32) {
    align_top: bool = false,
    align_bottom: bool = false,
    align_left: bool = false,
    align_right: bool = false,
    /// Center the image without moving the label.
    align_center: bool = false,
    /// Draw the label inside the widget even if an edge is given.
    align_inside: bool = false,
    align_clip: bool = false,
    align_wrap: bool = false,
    inactive: bool = false,
    /// On a widget: gets no events. When drawing: use the label colors.
    output: bool = false,
    state: bool = false,
    selected: bool = false,
    /// On a widget: hidden. When drawing a box: draw only the border.
    invisible: bool = false,
    highlight: bool = false,
    changed: bool = false,
    _copied_label: bool = false,
    /// Do not interpret & and @ in the label.
    raw_label: bool = false,
    layout_vertical: bool = false,
    tab_to_focus: bool = false,
    click_to_focus: bool = false,
    /// This widget or a parent of it is inactive.
    inactive_r: bool = false,
    focused: bool = false,
    pushed: bool = false,
    resize_fill: bool = false,
    resize_fit: bool = false,
    _unused: u7 = 0,

    pub const align_mask: Flags = @bitCast(@as(u32, 0xff));
    pub const position_mask: Flags = @bitCast(@as(u32, 0x0f));

    fn bits(f: Flags) u32 {
        return @bitCast(f);
    }
    pub fn with(a: Flags, b: Flags) Flags {
        return @bitCast(a.bits() | b.bits());
    }
    pub fn without(a: Flags, b: Flags) Flags {
        return @bitCast(a.bits() & ~b.bits());
    }
    pub fn toggled(a: Flags, b: Flags) Flags {
        return @bitCast(a.bits() ^ b.bits());
    }
    pub fn any(a: Flags, b: Flags) bool {
        return a.bits() & b.bits() != 0;
    }
    /// With left and right exchanged.
    pub fn mirrored(f: Flags) Flags {
        var out = f;
        out.align_left = f.align_right;
        out.align_right = f.align_left;
        return out;
    }
    /// True if the label belongs outside the widget, drawn by its parent.
    pub fn labelOutside(f: Flags) bool {
        return f.any(position_mask) and !f.align_inside;
    }
};

test "bits match the C++ values" {
    const bits = struct {
        fn of(f: Flags) u32 {
            return @bitCast(f);
        }
    }.of;
    try std.testing.expectEqual(0x20, bits(.{ .align_inside = true }));
    try std.testing.expectEqual(0x1000, bits(.{ .invisible = true }));
    try std.testing.expectEqual(0x100000, bits(.{ .inactive_r = true }));
    try std.testing.expectEqual(0x400000, bits(.{ .pushed = true }));
    try std.testing.expectEqual(0x1000000, bits(.{ .resize_fit = true }));
}
