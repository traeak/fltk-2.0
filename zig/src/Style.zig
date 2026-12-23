// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! How a widget looks. Anything left null comes from the parent style.

const std = @import("std");
const Color = @import("color.zig").Color;
const Font = @import("fonts.zig").Font;
const Symbol = @import("Symbol.zig");
const boxes = @import("boxes.zig");
const LabelType = @import("label.zig").LabelType;
const Style = @This();

parent: ?*const Style = null,
box: ?*const Symbol = null,
/// The box of the raised parts of a widget, and of buttons.
button_box: ?*const Symbol = null,
label_font: ?Font = null,
text_font: ?Font = null,
label_type: ?LabelType = null,
color: ?Color = null,
text_color: ?Color = null,
selection_color: ?Color = null,
selection_text_color: ?Color = null,
button_color: ?Color = null,
label_color: ?Color = null,
/// With .none widgets do not change below the mouse.
highlight_color: ?Color = null,
highlight_text_color: ?Color = null,
label_size: ?f32 = null,
text_size: ?f32 = null,
/// Extra space between lines.
leading: ?f32 = null,

/// The top of every chain of parents. Must have all fields but `parent`.
/// Change it to change the look of everything.
pub var default: Style = original;

/// If boxes are drawn lighter on inactive widgets.
pub var draw_boxes_inactive: bool = true;

const original: Style = .{
    .box = &boxes.down.symbol,
    .button_box = &boxes.up.symbol,
    .label_font = .helvetica,
    .text_font = .helvetica,
    .label_type = .normal,
    .color = .white,
    .text_color = .black,
    .selection_color = .windows_blue,
    .selection_text_color = .white,
    .button_color = .gray75,
    .label_color = .black,
    .highlight_color = .none,
    .highlight_text_color = .none,
    .label_size = 12,
    .text_size = 12,
    .leading = 2,
};

pub const Field = std.meta.FieldEnum(Style);

/// All but `parent`.
pub const fields = [_][]const u8{
    "box",             "button_box",           "label_font",   "text_font",   "label_type",      "color",                "text_color",
    "selection_color", "selection_text_color", "button_color", "label_color", "highlight_color", "highlight_text_color", "label_size",
    "text_size",       "leading",
};

comptime {
    std.debug.assert(fields.len + 1 == @typeInfo(Style).@"struct".field_names.len);
}

pub fn Value(comptime field: Field) type {
    return std.meta.Child(@FieldType(Style, @tagName(field)));
}

pub fn get(style: *const Style, comptime field: Field) Value(field) {
    comptime std.debug.assert(field != .parent);
    var s: ?*const Style = style;
    while (s) |v| : (s = v.parent) if (@field(v, @tagName(field))) |value| return value;
    return @field(original, @tagName(field)).?;
}

test get {
    const base: Style = .{ .parent = &default, .color = .red };
    const s: Style = .{ .parent = &base, .label_size = 20 };
    try std.testing.expectEqual(Color.red, s.get(.color));
    try std.testing.expectEqual(20, s.get(.label_size));
    try std.testing.expectEqual(12, s.get(.text_size));
}
