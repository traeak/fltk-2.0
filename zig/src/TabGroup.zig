// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Cards on top of each other, with a tab for each. The children are the cards,
//! usually groups, and their labels are on the tabs. The cards get all of the
//! room, so give them layouts.

const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Style = @import("Style.zig");
const Tooltip = @import("Tooltip.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const label_text = @import("label.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const TabGroup = @This();

const Error = Widget.Error;

/// The selection colors are for the tab in front.
pub var default_style: Style = .{ .parent = &Style.default, .box = &boxes.thin_up.symbol, .color = .gray75 };

/// The sides of a tab lean by this much.
const slope = 5;
/// The tabs behind are lower.
const lower = 3;

group: Group,
at_bottom: bool = false,
/// The tab that the mouse button went down on.
pushed: ?*Widget = null,

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .layout = layout, .destroy = destroy };

/// Calls back when the user changes to another card.
pub fn create(parent: *Group, rect: Rectangle) Error!*TabGroup {
    const t = try app.gpa.create(TabGroup);
    t.* = .{ .group = .init(&vtable, rect, "") };
    t.group.widget.style = &default_style;
    t.group.mirrors = true;
    errdefer t.group.widget.destroy();
    try parent.add(&t.group.widget);
    return t;
}

fn from(w: *Widget) *TabGroup {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const t = from(w);
    t.group.deinit();
    app.gpa.destroy(t);
}

/// The index of the card in front.
pub fn value(t: *const TabGroup) ?usize {
    const all = t.group.children.items;
    for (all, 0..) |card, i| if (card.visible()) return i;
    return if (all.len == 0) null else all.len - 1;
}

pub fn current(t: *const TabGroup) ?*Widget {
    return t.group.children.items[t.value() orelse return null];
}

/// Does not call back.
pub fn setCurrent(t: *TabGroup, card: *Widget) void {
    const w = &t.group.widget;
    const inside = w.containsOptional(app.focus()) and !w.isFocused();
    for (t.group.children.items) |other| if (other != card and other.visible()) other.hide();
    if (card.visible()) return;
    card.show();
    w.redraw();
    if (inside and !card.takeFocus()) _ = w.takeFocus();
}

/// May call back, so do nothing after it.
fn choose(t: *TabGroup, card: *Widget) void {
    if (card == t.current()) return;
    t.setCurrent(card);
    t.group.widget.doCallback();
}

fn step(t: *TabGroup, back: bool) void {
    const all = t.group.children.items;
    const i = t.value() orelse return;
    t.choose(all[if (back) (if (i == 0) all.len - 1 else i - 1) else (i + 1) % all.len]);
}

// Places

fn stripHeight(t: *const TabGroup) Error!i32 {
    var high: i32 = 0;
    for (t.group.children.items) |card| high = @max(high, (try tabLabelSize(card)).h);
    return high + 2 * lower + 4;
}

fn tabLabelSize(card: *const Widget) Error!Widget.Size {
    const s = card.style;
    var size = try label_text.measureWith(s.get(.label_font), s.get(.label_size), card.label, 0, .{ .raw_label = card.flags.raw_label });
    if (card.image) |image| {
        const i = image.measure(.{ .w = 0, .h = 0 });
        size = .{ .w = size.w + i.w, .h = @max(size.h, i.h) };
    }
    return size;
}

fn tabWidth(card: *const Widget) Error!i32 {
    return (try tabLabelSize(card)).w + 10 + slope;
}

/// Goes through the tabs. They get narrower if there is not enough room.
const Tabs = struct {
    t: *const TabGroup,
    y: i32,
    h: i32,
    total: i32,
    room: i32,
    sum: i32 = 0,
    i: usize = 0,

    /// Without the slope at the right, which overlaps the next one.
    fn next(it: *Tabs) Error!?struct { *Widget, Rectangle } {
        const all = it.t.group.children.items;
        if (it.i == all.len) return null;
        const card = all[it.i];
        const left = it.scaled(it.sum);
        it.sum += try tabWidth(card);
        it.i += 1;
        return .{ card, it.t.group.widget.placed(.init(left, it.y, it.scaled(it.sum) - left, it.h)) };
    }
    fn strip(it: *const Tabs) Rectangle {
        return .init(0, it.y, it.t.group.widget.rect.w, it.h);
    }
    fn scaled(it: *const Tabs, x: i32) i32 {
        if (it.total <= it.room) return x;
        return @intCast(@divTrunc(@as(i64, x) * @max(0, it.room), it.total));
    }
};

fn tabs(t: *const TabGroup) Error!Tabs {
    const r = t.group.widget.rect;
    const h = try t.stripHeight();
    var total: i32 = 0;
    for (t.group.children.items) |card| total += try tabWidth(card);
    return .{ .t = t, .y = if (t.at_bottom) r.h - h else 0, .h = h, .total = total, .room = r.w - slope - 1 };
}

fn cardArea(t: *const TabGroup) Error!Rectangle {
    const r = t.group.widget.rect;
    const h = try t.stripHeight();
    return .init(0, if (t.at_bottom) 0 else h, r.w, r.h - h);
}

fn tabAtMouse(t: *const TabGroup) Error!?*Widget {
    var it = try t.tabs();
    while (try it.next()) |tab| if (Widget.eventInside(tab[1])) return tab[0];
    return null;
}

fn measure(w: *const Widget) Error!Widget.Size {
    const t = from(@constCast(w));
    var size: Widget.Size = .{ .w = 0, .h = 0 };
    for (t.group.children.items) |card| {
        const v = try card.measure();
        size = .{ .w = @max(size.w, v.w), .h = @max(size.h, v.h) };
    }
    const inside = w.style.get(.box).inset(.{}, .sized(1000, 1000));
    return .{
        .w = @max(size.w + 1000 - inside.w, (try t.tabs()).total + slope + 1),
        .h = size.h + 1000 - inside.h + try t.stripHeight(),
    };
}

fn layout(w: *Widget) Error!void {
    const t = from(w);
    try Widget.layoutDefault(w);
    // New cards are visible.
    if (t.current()) |card| t.setCurrent(card);
    const place = w.style.get(.box).inset(.{}, try t.cardArea());
    for (t.group.children.items) |card| {
        card.resize(place);
        if (!card.layout_damage.any()) continue;
        // A label may have changed.
        if (card.layout_damage.contents) w.redraw();
        try card.layout();
        card.layout_damage = .{};
    }
}

// Events

fn handle(w: *Widget, e: Event) bool {
    return from(w).handleEvent(e) catch |err| {
        app.fail(err);
        return true;
    };
}

fn handleEvent(t: *TabGroup, e: Event) Error!bool {
    const w = &t.group.widget;
    const card = t.current() orelse return Widget.handleDefault(w, e);
    const contents = try t.cardArea();
    switch (e) {
        .push => {
            if (w.isPushed()) return true;
            if (Widget.eventInside(contents)) return card.send(e);
            t.pushed = try t.tabAtMouse();
            w.redraw();
            return t.pushed != null;
        },
        .drag => {
            const at = try t.tabAtMouse();
            if (at != t.pushed) w.redraw();
            t.pushed = at;
            return true;
        },
        .release => {
            if (w.isPushed()) return true;
            const at = try t.tabAtMouse();
            t.pushed = null;
            w.redraw();
            if (at) |chosen| t.choose(chosen);
            return true;
        },
        .hide => t.pushed = null,
        .mouse_wheel, .dnd_drag => return Widget.eventInside(contents) and card.send(e),
        .enter, .move => {
            if (Widget.eventInside(contents) and card.send(e)) return true;
            _ = Widget.handleDefault(w, e);
            // The hint of a card is also on its tab.
            const tab = try t.tabAtMouse();
            Tooltip.enter(w, (try t.tabs()).strip(), if (tab) |other| other.tooltip else "");
            return true;
        },
        .focus => {
            if (w.isFocused()) {
                w.redraw();
                return true;
            }
            // The tabs come first, or last if they are at the bottom.
            const tabs_next = switch (t.group.navigationKey()) {
                .left, .up => t.at_bottom,
                .right, .down => !t.at_bottom,
                else => false,
            };
            return tabs_next or card.takeFocus() or true;
        },
        .unfocus => {
            w.redraw();
            return true;
        },
        .key => {
            const key = app.readingKey();
            if (w.isFocused()) switch (key) {
                .space, .right => {
                    t.step(false);
                    return true;
                },
                .backspace, .left => {
                    t.step(true);
                    return true;
                },
                else => {},
            };
            if (t.otherCard()) return true;
            const to_contents = switch (t.group.navigationKey()) {
                .left, .up => t.at_bottom,
                .right, .down => !t.at_bottom,
                else => return false,
            };
            if (to_contents and w.isFocused()) return card.takeFocus();
            if (to_contents or w.isFocused()) return false;
            app.setFocus(w);
            return true;
        },
        .shortcut => {
            if (card.send(e) or t.otherCard()) return true;
            if (!w.reallyVisible()) return false;
            for (t.group.children.items) |other| if (other.reallyActive() and other.testLabelShortcut()) {
                t.choose(other);
                return true;
            };
            return false;
        },
        else => {},
    }
    return Group.handleWidget(w, e);
}

/// With ctrl and the tab key.
fn otherCard(t: *TabGroup) bool {
    const m = app.current.modifiers;
    if (app.current.key != .tab or !m.ctrl or !t.group.widget.reallyVisible()) return false;
    t.step(m.shift);
    return true;
}

// Appearance

fn draw(w: *Widget, c: *Canvas) Error!void {
    const t = from(w);
    const card = t.current();
    if (!w.damage.own()) {
        if (card) |v| if (v.damage.any()) try Group.drawChild(v, c);
        return;
    }
    w.flags.highlight = false;
    try w.drawBackground(c);
    const area = try t.cardArea();
    c.setStyle(w.style, w.flags);
    try w.style.get(.box).draw(c, area);
    // From both sides to the one in front.
    var it = try t.tabs();
    var front: ?Rectangle = null;
    while (try it.next()) |tab| {
        if (tab[0] == card) front = tab[1] else try t.drawTab(c, tab[0], tab[1], false);
    }
    if (front) |r| try t.drawTab(c, card.?, r, true);
    if (card) |v| {
        v.damage = .{ .all = true, .expose = true };
        try Group.drawChild(v, c);
    }
}

fn drawTab(t: *const TabGroup, c: *Canvas, card: *Widget, place: Rectangle, front: bool) Error!void {
    if (place.w <= 0) return;
    // The slope that overlaps the next one is at the left then.
    const r = if (app.right_to_left) place.moved(-slope - 1, 0) else place;
    const w = &t.group.widget;
    const d: i32 = if (front) 0 else lower;
    // Where it stands, and its other edge. The one in front covers the edge of
    // the card.
    const foot = if (t.at_bottom) r.y - @intFromBool(front) else r.bottom() - 1 + @intFromBool(front);
    const top = if (t.at_bottom) r.bottom() - 1 - d else r.y + d;
    const active = card.reallyActive();
    c.color = if (front) w.style.get(.selection_color) else card.style.get(.color);
    for ([_][2]i32{ .{ r.x, foot }, .{ r.x + slope, top }, .{ r.right(), top }, .{ r.right() + slope, foot } }) |p|
        try c.addVertex(@as(f32, @floatFromInt(p[0])) + 0.5, @as(f32, @floatFromInt(p[1])) + 0.5);
    try c.fillPath();
    const down = !front and t.pushed == card;
    c.color = if (down) .gray33 else .gray99;
    c.drawLine(r.x, foot, r.x + slope, top);
    if (!t.at_bottom) c.drawLine(r.x + slope, top, r.right(), top);
    c.color = if (down) .gray99 else .gray33;
    if (t.at_bottom) c.drawLine(r.x + slope, top, r.right(), top);
    c.drawLine(r.right(), top, r.right() + slope, foot);

    const inside: Rectangle = .init(if (app.right_to_left) place.x else r.x + slope, if (t.at_bottom) r.y else r.y + d, r.w - slope, r.h - d);
    if (inside.w <= 0) return;
    try c.pushClip(inside);
    defer c.popClip();
    var flags = card.flags.without(.align_mask).with(.{ .output = true, .align_inside = true });
    flags.highlight = false;
    flags.focused = front and w.isFocused();
    c.setStyle(card.style, flags);
    if (front) c.color = w.style.get(.selection_text_color).contrast(w.style.get(.selection_color));
    if (!active) c.color = c.color.lerp(if (front) w.style.get(.selection_color) else card.style.get(.color), 0.5);
    var text = inside;
    if (card.image) |image| {
        const size = image.measure(.{ .w = 0, .h = 0 });
        const before = @max(0, (text.w - (try tabLabelSize(card)).w) >> 1);
        try image.draw(c, Widget.placedIn(.init(text.x + before, text.y + ((text.h - size.h) >> 1), size.w, size.h), text));
        var rest = text;
        rest.setLeft(text.x + before + size.w);
        text = Widget.placedIn(rest, text);
        flags = flags.with(Widget.onScreen(.{ .align_left = true }));
    }
    try card.style.get(.label_type).draw(c, card.label, text, flags);
    if (flags.focused) c.focusRect(.init(inside.x + 1, inside.y + 2, inside.w - 2, inside.h - 4));
}
