// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A widget that opens a menu: a menu bar, a choice, a button, or a part of a
//! window that has a context menu. Its children are what to choose from, see
//! items.zig.

const std = @import("std");
const app = @import("app.zig");
const event = @import("event.zig");
const Event = event.Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Popup = @import("Popup.zig");
const Style = @import("Style.zig");
const Tooltip = @import("Tooltip.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const items = @import("items.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Menu = @This();

const Error = Widget.Error;

pub const Look = enum {
    /// Titles in a row, usually submenus.
    bar,
    /// Shows the current item. Up and down change it.
    choice,
    /// A button with the label of the menu.
    button,
    /// A button that shows the current item. Each click goes to the next one, or
    /// to the one before with shift or another mouse button. Never opens.
    cycle,
    /// Cannot be seen; the label is a title above the items. Opens where `mouse_button` is pushed; other events go
    /// to what is below.
    context,
};

pub var bar_style: Style = .{
    .parent = &Style.default,
    .box = &boxes.flat.symbol,
    .button_box = &boxes.highlight_up.symbol,
    .color = .gray75,
    .leading = 4,
};
pub var choice_style: Style = .{ .parent = &Style.default, .leading = 4 };
/// Also for context menus.
pub var button_style: Style = .{ .parent = &Style.default, .color = .gray75, .leading = 4 };

group: Group,
look: Look,
mouse_button: event.Button = .right,
/// Opens below the place it is opened from, or above, but not over it.
drops_down: bool = false,
/// The one that was chosen, for the callback of the menu. It is null if that
/// was called otherwise.
item: ?*Widget = null,
/// The title in the bar below the mouse.
hovered: ?usize = null,

const vtable: Widget.VTable = .{
    .draw = draw,
    .handle = handle,
    .layout = Widget.layoutDefault,
    .measure = measure,
    .destroy = destroy,
};

/// Unless it is changed, the callback of the menu calls that of the item. If
/// the item has no data it gets that of the menu.
pub fn create(look: Look, parent: *Group, rect: Rectangle, label: []const u8) Error!*Menu {
    const m = try app.gpa.create(Menu);
    m.* = .{ .group = .init(&vtable, rect, label), .look = look };
    const w = m.widget();
    m.group.resizable = .none;
    w.callback = .{ .function = callItem };
    w.style = switch (look) {
        .bar => &bar_style,
        .choice => &choice_style,
        .button, .cycle, .context => &button_style,
    };
    w.flags = switch (look) {
        .bar, .context => .{},
        .choice => .{ .align_left = true, .tab_to_focus = true, .click_to_focus = true },
        .cycle => .{ .align_left = true, .tab_to_focus = true },
        .button => .{ .tab_to_focus = true },
    };
    if (look == .choice or look == .cycle) m.group.focus_index = 0;
    errdefer w.destroy();
    try parent.add(w);
    return m;
}

fn from(w: *Widget) *Menu {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const m = from(w);
    m.group.deinit();
    app.gpa.destroy(m);
}

pub fn widget(m: *Menu) *Widget {
    return &m.group.widget;
}

/// Adds an item and the submenus it is in, as in "&File/&Open". Later uses of
/// a submenu may leave out the &. Copies the text.
pub fn add(m: *Menu, path: []const u8, shortcut: ?event.Shortcut, callback: ?Widget.Callback) Error!*Widget {
    const new = try items.add(&m.group, path);
    errdefer new.widget.destroy();
    if (shortcut) |s| try new.widget.addShortcut(s);
    if (callback) |c| new.widget.callback = c;
    return &new.widget;
}

/// Which child was chosen last.
pub fn value(m: *const Menu) ?usize {
    const i = m.group.focus_index orelse return null;
    return if (i < m.group.children.items.len) i else null;
}

/// Does not call back.
pub fn setValue(m: *Menu, index: ?usize) void {
    m.group.focus_index = index;
    m.widget().redrawFor(.{ .value = true });
}

/// The item that was chosen last, which may be in a submenu.
pub fn current(m: *const Menu) ?*Widget {
    var g = &m.group;
    var found: ?*Widget = null;
    while (g.focus_index) |i| {
        if (g.children.items.len <= i) break;
        found = g.children.items[i];
        g = found.?.asGroup() orelse break;
    }
    return found;
}

fn callItem(w: *Widget, data: ?*anyopaque) void {
    const item = from(w).item orelse return;
    item.callback.function(item, item.callback.data orelse data);
}

/// As if the user had chosen the item. It may call back, so do nothing after.
fn pick(m: *Menu, item: *Widget) void {
    switch (item.type) {
        .toggle => _ = item.setState(!item.flags.state),
        .radio => item.setOnly(),
        else => {},
    }
    m.widget().redrawFor(.{ .value = true });
    m.item = item;
    const w = m.widget();
    if (@as(u8, @bitCast(w.when)) != 0) w.doCallback();
}

/// Opens the menu and waits for a choice. The area is what it belongs to,
/// relative to this widget. It may call back, so do nothing after.
pub fn open(m: *Menu, area: Rectangle) void {
    var r = area;
    var w: ?*Widget = m.widget();
    while (w) |v| : (w = v.parentWidget()) r = r.moved(v.rect.x, v.rect.y);
    const chosen = Popup.run(m, r) catch |err| return app.fail(err);
    if (chosen) |item| m.pick(item);
}

fn openWhole(m: *Menu) void {
    m.open(.sized(m.widget().rect.w, m.widget().rect.h));
}

fn openTitle(m: *Menu, index: usize) void {
    m.group.focus_index = index;
    m.hovered = null;
    m.openWhole();
}

/// Looks for an item with this shortcut, also in submenus.
fn handleShortcut(m: *Menu) bool {
    const item = search(&m.group) orelse return false;
    m.pick(item);
    return true;
}

fn search(g: *Group) ?*Widget {
    for (g.children.items, 0..) |w, i| {
        if (w.flags.inactive) continue;
        const found = if (w.testOwnShortcut()) w else if (w.asGroup()) |sub| search(sub) else null;
        if (found) |f| {
            g.focus_index = i;
            return f;
        }
    }
    return null;
}

fn measure(w: *const Widget) Error!Widget.Size {
    const g: *const Group = @alignCast(@fieldParentPtr("widget", w));
    const m: *const Menu = @alignCast(@fieldParentPtr("group", g));
    if (m.look == .context) return .{ .w = 0, .h = 0 };
    if (m.look == .button) {
        const size = w.withPadding(try w.measureLabel(), w.style.get(.button_box));
        return .{ .w = size.w + size.h, .h = size.h };
    }
    const spacing: i32 = @intFromFloat(w.style.get(.leading));
    var row: i32 = spacing;
    var most: Widget.Size = .{ .w = 0, .h = 0 };
    for (g.children.items) |item| if (item.visible()) {
        const size = try items.measure(item, w.style);
        most = .{ .w = @max(most.w, size.w), .h = @max(most.h, size.h) };
        row += size.w + spacing;
    };
    if (m.look == .bar) return .{ .w = row, .h = most.h + 6 };
    const line: i32 = @intFromFloat(w.style.get(.text_size) + w.style.get(.leading));
    const size = w.withPadding(.{ .w = most.w, .h = @max(most.h, line) - spacing + 2 }, if (m.look == .cycle) w.style.get(.button_box) else w.style.get(.box));
    if (m.look == .cycle) return size;
    // The arrow is in a square.
    return .{ .w = size.w + size.h, .h = size.h };
}

// The bar

/// Where a title is, relative to the bar.
pub fn barItem(m: *const Menu, index: usize) Rectangle {
    const w = &m.group.widget;
    const inside = w.style.get(.box).inset(.{}, .sized(w.rect.w, w.rect.h));
    const spacing: i32 = @intFromFloat(w.style.get(.leading));
    var r: Rectangle = .init(inside.x + spacing, inside.y + 1, 0, inside.h - 2);
    for (m.group.children.items[0 .. index + 1]) |item| {
        r.x += r.w;
        r.w = 0;
        if (!item.visible()) continue;
        const size = items.measure(item, w.style) catch |err| {
            app.fail(err);
            continue;
        };
        r.w = size.w + spacing;
    }
    return Widget.placedIn(r, inside);
}

pub fn barItemAt(m: *const Menu, x: i32, y: i32) ?usize {
    const rect = m.group.widget.rect;
    if (y < 0 or rect.h <= y) return null;
    for (0..m.group.children.items.len) |i| {
        const r = m.barItem(i);
        if (r.x <= x and x < r.right()) return i;
    }
    return null;
}

// Drawing

fn openPopup(m: *const Menu) ?*Popup {
    const p = Popup.active orelse return null;
    return if (p.menu == m) p else null;
}

fn draw(w: *Widget, c: *Canvas) Error!void {
    const m = from(w);
    switch (m.look) {
        .bar => try m.drawBar(c),
        .choice => try m.drawChoice(c),
        .button => try m.drawButton(c),
        .cycle => try m.drawCycle(c),
        .context => {},
    }
}

fn drawBar(m: *Menu, c: *Canvas) Error!void {
    const w = m.widget();
    w.flags.highlight = false;
    try w.drawBox(c);
    const pushed = if (m.openPopup()) |p| p.index[0] else null;
    for (m.group.children.items, 0..) |item, i| {
        if (!item.visible()) continue;
        try items.draw(item, c, m.barItem(i), w.style, .{
            .selected = i == pushed or (i == m.hovered and m.openPopup() == null),
            .pushed = i == pushed,
            .in_bar = true,
            .inactive = !w.reallyActive(),
        });
    }
}

fn drawChoice(m: *Menu, c: *Canvas) Error!void {
    const w = m.widget();
    w.flags.highlight = false;
    try w.drawBox(c);
    const inside = w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h));
    const button = Widget.placedIn(.init(inside.right() - inside.h, inside.y, inside.h, inside.h), inside);
    const r = Widget.placedIn(.init(inside.x, inside.y, inside.w - inside.h, inside.h), inside);

    c.setStyle(w.style, w.flags.without(.{ .focused = true }).with(.{ .output = true }));
    const button_box = w.style.get(.button_box);
    try button_box.draw(c, button);
    try items.drawArrow(c, button_box.inset(c.flags, button), .down);

    const item = m.current() orelse return;
    try c.pushClip(r);
    defer c.popClip();
    c.hide_shortcuts = true;
    defer c.hide_shortcuts = false;
    const size = try items.measure(item, w.style);
    const place: Rectangle = .init(r.x + 2, r.y + ((r.h - size.h) >> 1), r.w - 4, size.h);
    try items.draw(item, c, place, w.style, .{ .selected = w.isFocused(), .inactive = !w.reallyActive() });
}

fn drawButton(m: *Menu, c: *Canvas) Error!void {
    const w = m.widget();
    const box = w.style.get(.button_box);
    if (!box.fills_rectangle) try w.drawBackground(c);
    var flags = w.flags.with(.{ .output = true });
    if (m.openPopup() != null) flags.pushed = true;
    const all: Rectangle = .sized(w.rect.w, w.rect.h);
    c.setStyle(w.style, flags);
    try box.draw(c, all);
    const inside = box.inset(flags, all);
    try w.drawLabelIn(c, Widget.placedIn(.init(inside.x, inside.y, inside.w - inside.h, inside.h), inside), flags);
    try items.drawArrow(c, Widget.placedIn(.init(inside.right() - inside.h, inside.y, inside.h, inside.h), inside), .down);
    try box.overlay(c, all);
}

fn drawCycle(m: *Menu, c: *Canvas) Error!void {
    const w = m.widget();
    const box = w.style.get(.button_box);
    if (!box.fills_rectangle) try w.drawBackground(c);
    const flags = w.flags.with(.{ .output = true });
    const all: Rectangle = .sized(w.rect.w, w.rect.h);
    c.setStyle(w.style, flags);
    try box.draw(c, all);
    const inside = box.inset(flags, all);
    if (m.current()) |item| {
        try c.pushClip(inside);
        defer c.popClip();
        c.hide_shortcuts = true;
        defer c.hide_shortcuts = false;
        const size = try items.measure(item, w.style);
        // Transparent, as the button is below it.
        try items.draw(item, c, .init(inside.x + 2, inside.y + ((inside.h - size.h) >> 1), inside.w - 4, size.h), w.style, .{ .inactive = !w.reallyActive() });
    }
    c.setStyle(w.style, flags);
    try box.overlay(c, all);
}

// Events

fn handle(w: *Widget, e: Event) bool {
    const m = from(w);
    if (m.openPopup()) |p| return p.handle(e);
    return switch (m.look) {
        .bar => m.handleBar(e),
        .choice => m.handleChoice(e),
        .button => m.handleButton(e),
        .cycle => m.handleCycle(e),
        .context => m.handleContext(e),
    };
}

fn handleBar(m: *Menu, e: Event) bool {
    switch (e) {
        .enter, .move, .leave => {
            const now = if (e == .leave) null else m.barItemAt(app.current.x, app.current.y);
            if (e != .leave) app.setBelowMouse(m.widget());
            if (now != m.hovered) m.widget().redrawFor(.{ .highlight = true });
            m.hovered = now;
            if (e != .leave) {
                const hint = if (now) |i| m.group.children.items[i].tooltip else "";
                Tooltip.enter(m.widget(), if (now) |i| m.barItem(i) else .{}, hint);
            }
            return true;
        },
        .push => {
            const i = m.barItemAt(app.current.x, app.current.y) orelse return false;
            if (m.group.children.items[i].takesEvents()) m.openTitle(i);
            return true;
        },
        .shortcut => {
            if (m.handleShortcut()) return true;
            if (!app.current.modifiers.alt) return false;
            for (m.group.children.items, 0..) |item, i| {
                if (!item.takesEvents() or !item.testLabelShortcut()) continue;
                if (item.asGroup() != null) {
                    m.openTitle(i);
                } else {
                    m.group.focus_index = i;
                    m.pick(item);
                }
                return true;
            }
            return false;
        },
        .menu_key => {
            for (m.group.children.items, 0..) |item, i| {
                if (!item.takesEvents() or item.asGroup() == null) continue;
                m.openTitle(i);
                return true;
            }
            return false;
        },
        else => return false,
    }
}

fn handleChoice(m: *Menu, e: Event) bool {
    const w = m.widget();
    switch (e) {
        .focus, .unfocus => w.redrawFor(.{ .value = true }),
        .enter, .move, .leave => return Widget.handleDefault(w, e),
        .push => {
            _ = w.takeFocus();
            // Leaving another field may have called back.
            if (!w.isFocused()) return true;
            m.openWhole();
        },
        .shortcut => {
            if (w.testShortcut()) m.openWhole() else return m.handleShortcut();
        },
        .key => switch (app.current.key) {
            .enter, .keypad_enter, .space => m.openWhole(),
            .up, .down => |key| {
                const all = m.group.children.items;
                var i = m.value() orelse if (key == .up) all.len else std.math.maxInt(usize);
                while (true) {
                    if (key == .up and i == 0) return true;
                    if (key == .up) i -= 1 else i +%= 1;
                    if (all.len <= i) return true;
                    if (all[i].takesEvents() and all[i].asGroup() == null) break;
                }
                m.setValue(i);
                m.pick(all[i]);
            },
            else => return false,
        },
        else => return false,
    }
    return true;
}

fn handleButton(m: *Menu, e: Event) bool {
    const w = m.widget();
    switch (e) {
        .focus, .unfocus => w.redrawFor(.{ .highlight = true }),
        .enter, .move, .leave => return Widget.handleDefault(w, e),
        .push => m.openWhole(),
        .shortcut => {
            if (w.testShortcut()) m.openWhole() else return m.handleShortcut();
        },
        .key => switch (app.current.key) {
            .enter, .keypad_enter, .space => m.openWhole(),
            else => return false,
        },
        else => return false,
    }
    return true;
}

fn handleCycle(m: *Menu, e: Event) bool {
    const w = m.widget();
    const k = app.current.modifiers;
    switch (e) {
        .focus, .unfocus => w.redrawFor(.{ .value = true }),
        .push, .drag => {
            if (e == .push and w.isPushed()) return true;
            const inside = Widget.eventInside(.sized(w.rect.w, w.rect.h));
            if (inside != w.flags.pushed) w.redrawFor(.{ .value = true });
            w.flags.pushed = inside;
        },
        .hide, .deactivate => w.flags.pushed = false,
        .release => {
            if (w.isPushed() or !w.flags.pushed) return true;
            w.flags.pushed = false;
            w.redrawFor(.{ .value = true });
            m.cycle(app.current.button != .left or k.shift or k.ctrl or k.alt or k.meta);
        },
        .shortcut => if (w.testShortcut()) m.cycle(false) else return m.handleShortcut(),
        .key => switch (app.current.key) {
            .up => m.cycle(true),
            .down, .enter, .keypad_enter, .space => m.cycle(false),
            else => return false,
        },
        else => return Widget.handleDefault(w, e),
    }
    return true;
}

/// Chooses the next item that can be. This may call back, so do nothing after it.
fn cycle(m: *Menu, back: bool) void {
    const all = m.group.children.items;
    if (all.len == 0) return;
    const start = m.value() orelse 0;
    var i = start;
    while (true) {
        i = if (!back) (i + 1) % all.len else if (i == 0) all.len - 1 else i - 1;
        if (i == start) return;
        if (all[i].takesEvents() and all[i].asGroup() == null) break;
    }
    m.setValue(i);
    m.pick(all[i]);
}

fn handleContext(m: *Menu, e: Event) bool {
    switch (e) {
        .push => {
            if (app.current.button != m.mouse_button) return false;
            m.open(.init(app.current.x, app.current.y, 0, 0));
            return true;
        },
        .shortcut => return m.handleShortcut(),
        else => return false,
    }
}
