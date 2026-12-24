// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows a menu and waits until something is chosen. Meanwhile the menu that
//! opened it gets all events and passes them on to here, so the windows only
//! draw. All places are relative to the screen.

const std = @import("std");
const app = @import("app.zig");
const event = @import("event.zig");
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const Menu = @import("Menu.zig");
const Style = @import("Style.zig");
const Symbol = @import("Symbol.zig");
const Tooltip = @import("Tooltip.zig");
const Widget = @import("Widget.zig");
const Window = @import("Window.zig");
const boxes = @import("boxes.zig");
const items = @import("items.zig");
const label_text = @import("label.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const Popup = @This();

const Error = app.Error;

/// The frame around menus. A nine patch works here, too.
pub var box: *const Symbol = &boxes.up.symbol;

const max_levels = 16;

menu: *Menu,
anchor: Rectangle,
/// What is selected at each level, null after the last one.
index: [max_levels]?usize = @splat(null),
/// Where the user is.
level: usize = 0,
panels: [max_levels]?*Panel = @splat(null),
/// How many levels are shown. If a menu bar opened this then it is the first
/// one, and has no panel.
count: usize = 0,
/// The button that opened the menu is still down.
opening: bool = true,
finished: bool = false,
chosen: ?*Widget = null,
/// Menus that open below the pointer should not think that it moved.
last_x: i32,
last_y: i32,

pub var active: ?*Popup = null;

/// Returns null if nothing was chosen, or the menu is gone. The anchor is what
/// the menu should cover or be below of.
pub fn run(menu: *Menu, anchor: Rectangle) Error!?*Widget {
    const window = menu.widget().topWindow() orelse return null;
    const handle_ = window.handle orelse return null;
    if (active != null) return null;
    var p: Popup = .{
        .menu = menu,
        .anchor = anchor,
        .last_x = app.current.x_root,
        .last_y = app.current.y_root,
    };
    if (menu.group.focus_index) |i| if (i < menu.group.children.items.len) {
        p.index[0] = i;
    };
    if (app.current.buttons == 0) p.opening = false;
    active = &p;
    const saved = app.beginGrab(menu.widget(), handle_);
    defer {
        active = null;
        p.closeFrom(0);
        const lost = app.modal() != menu.widget();
        app.endGrab(if (lost) null else saved);
    }
    try p.update();
    // The title in a bar looks pushed.
    if (p.inBar()) menu.widget().redraw();
    if (p.index[0]) |i| p.reveal(0, i);
    while (!p.finished) {
        try app.wait(null);
        if (app.modal() != menu.widget()) return null;
    }
    menu.widget().redraw();
    const chosen = p.chosen orelse return null;
    for (0..p.level + 1) |level| p.group(level).?.focus_index = p.index[level];
    return chosen;
}

fn inBar(p: *const Popup) bool {
    return p.menu.look == .bar;
}

/// The items that are shown at a level.
fn group(p: *const Popup, level: usize) ?*Group {
    var g = &p.menu.group;
    for (0..level) |l| g = asOpenable(childOf(g, p.index[l]) orelse return null) orelse return null;
    return g;
}

fn childOf(g: *Group, index: ?usize) ?*Widget {
    const i = index orelse return null;
    return if (i < g.children.items.len) g.children.items[i] else null;
}

fn child(p: *const Popup, level: usize, index: ?usize) ?*Widget {
    return childOf(p.group(level) orelse return null, index);
}

fn asOpenable(w: *Widget) ?*Group {
    const g = w.asGroup() orelse return null;
    return if (w.takesEvents() and 0 < g.children.items.len) g else null;
}

/// Opens and closes windows so that they match the selection.
fn update(p: *Popup) Error!void {
    var level: usize = 0;
    while (level < max_levels) : (level += 1) {
        const g = p.group(level) orelse break;
        if (level == 0 and p.inBar()) continue;
        if (p.panels[level]) |panel| {
            if (panel.items == g and panel.rows.len == g.children.items.len) continue;
        }
        p.closeFrom(level);
        p.panels[level] = try .create(p, level, g);
    }
    p.closeFrom(level);
    p.count = level;
}

fn closeFrom(p: *Popup, level: usize) void {
    var i: usize = max_levels;
    while (level < i) {
        i -= 1;
        if (p.panels[i]) |panel| panel.window.widget().destroy();
        p.panels[i] = null;
    }
}

fn select(p: *Popup, level: usize, index: ?usize) void {
    if (p.level == level and p.index[level] == index) return;
    p.index[level] = index;
    @memset(p.index[level + 1 ..], null);
    p.level = level;
    if (p.inBar()) p.menu.widget().redraw();
    for (p.panels) |panel| if (panel) |v| v.window.widget().redraw();
    p.update() catch |err| p.fail(err);
    if (index) |i| p.reveal(level, i);
}

/// Closes the menu without choosing anything.
pub fn cancel(p: *Popup) void {
    p.finished = true;
    p.chosen = null;
}

fn fail(p: *Popup, err: Error) void {
    app.fail(err);
    p.finished = true;
}

/// Moves a menu that is larger than the screen.
fn reveal(p: *Popup, level: usize, index: usize) void {
    const panel = p.panels[level] orelse return;
    const w = panel.window.widget();
    const screen = app.screen(p.anchor.x, p.anchor.y);
    const row = panel.rows[index].moved(w.rect.x, w.rect.y);
    const dy = if (row.y < screen.y) screen.y - row.y else @min(0, screen.bottom() - row.bottom());
    if (dy != 0) w.resize(w.rect.moved(0, dy));
}

/// Selects the next one that can be, in this direction.
fn step(p: *Popup, level: usize, forward: bool) bool {
    const g = p.group(level) orelse return false;
    const n = g.children.items.len;
    var i = p.index[level] orelse if (forward) n else return false;
    if (p.index[level] == null) i = std.math.maxInt(usize);
    while (true) {
        if (forward) i +%= 1 else if (i == 0) return false else i -= 1;
        if (n <= i) return false;
        if (g.children.items[i].takesEvents()) {
            p.select(level, i);
            return true;
        }
    }
}

const Hit = struct { level: usize, index: usize };

fn hit(p: *const Popup) ?Hit {
    const x = app.current.x_root;
    const y = app.current.y_root;
    var level = p.count;
    while (0 < level) {
        level -= 1;
        if (p.panels[level]) |panel| {
            const r = panel.window.widget().rect;
            for (panel.rows, 0..) |row, i| if (row.moved(r.x, r.y).contains(x, y)) return .{ .level = level, .index = i };
        } else if (p.menu.barItemAt(x - p.anchor.x, y - p.anchor.y)) |i| return .{ .level = level, .index = i };
    }
    return null;
}

/// Everything that happens while the menu is open.
pub fn handle(p: *Popup, e: event.Event) bool {
    switch (e) {
        .push => {
            p.opening = false;
            const at = p.hit() orelse {
                p.finished = true;
                return true;
            };
            // Clicking a title again closes its menu.
            if (p.inBar() and at.level == 0 and p.index[0] == at.index) p.finished = true;
            p.select(at.level, at.index);
        },
        .move, .enter, .drag => p.track(),
        .release => {
            const was_opening = p.opening;
            p.opening = false;
            // After a click the menu stays open.
            if (was_opening and app.current.is_click and (!p.inBar() or 1 < p.count)) return true;
            p.choose();
        },
        .key => p.handleKey(),
        .menu_key => p.cancel(),
        // So that menu_key follows.
        .key_up => return false,
        else => {},
    }
    return true;
}

fn track(p: *Popup) void {
    const x = app.current.x_root;
    const y = app.current.y_root;
    if (x == p.last_x and y == p.last_y) return;
    p.last_x = x;
    p.last_y = y;
    const at = p.hit() orelse {
        Tooltip.exit();
        return p.select(p.count - 1, null);
    };
    p.select(at.level, at.index);
    p.showHint(at);
    // At the edge of the screen this scrolls.
    const panel = p.panels[p.level] orelse return;
    const screen = app.screen(p.anchor.x, p.anchor.y);
    const r = panel.window.widget().rect;
    if (y <= screen.y and r.y < screen.y) _ = p.step(p.level, false);
    if (screen.bottom() - 1 <= y and screen.bottom() < r.bottom()) _ = p.step(p.level, true);
}

/// Titles in a bar have theirs only while the menu is closed.
fn showHint(p: *const Popup, at: Hit) void {
    const item = p.child(at.level, at.index) orelse return Tooltip.exit();
    const panel = p.panels[at.level] orelse return Tooltip.exit();
    if (item.tooltip.len == 0) return Tooltip.exit();
    Tooltip.enter(panel.window.widget(), panel.rows[at.index], item.tooltip);
}

/// Takes what is selected and closes the menu, or opens a submenu.
fn choose(p: *Popup) void {
    if (p.child(p.level, p.index[p.level])) |w| {
        if (asOpenable(w) != null) return;
        if (w.takesEvents()) p.chosen = w;
    }
    p.finished = true;
}

fn handleKey(p: *Popup) void {
    const bar = p.inBar();
    switch (app.readingKey()) {
        .escape => p.finished = true,
        .up => if (!(bar and p.level == 0) and !p.step(p.level, false) and bar) p.select(0, p.index[0]),
        .down => if (0 < p.level or !bar) {
            _ = p.step(p.level, true);
        } else if (1 < p.count) {
            _ = p.step(1, true);
        },
        .right => if (bar and (p.level == 0 or (p.level == 1 and p.count == 2))) {
            _ = p.step(0, true);
        } else if (p.level + 1 < p.count) {
            _ = p.step(p.level + 1, true);
        },
        .left => if (bar and p.level <= 1) {
            _ = p.step(0, false);
        } else if (0 < p.level) p.select(p.level - 1, p.index[p.level - 1]),
        .space, .enter, .keypad_enter => {
            const w = p.child(p.level, p.index[p.level]) orelse return p.choose();
            if (asOpenable(w) != null) _ = p.step(p.level + 1, true) else p.choose();
        },
        else => p.findLetter(),
    }
}

/// Selects what has this letter after an & in its label, or else at the start.
/// If there is only one it is chosen right away.
fn findLetter(p: *Popup) void {
    const letter = std.ascii.toLower(app.current.letter() orelse return);
    var level = p.count;
    while (0 < level) {
        level -= 1;
        const g = p.group(level) orelse continue;
        for ([_]bool{ true, false }) |marked| {
            var found: ?usize = null;
            var several = false;
            for (g.children.items, 0..) |w, i| {
                if (!w.takesEvents()) continue;
                const same = if (marked) w.testLabelShortcut() else 0 < w.label.len and std.ascii.toLower(w.label[0]) == letter;
                if (!same) continue;
                if (found) |f| {
                    several = true;
                    // The next one after the current.
                    const now = p.index[level] orelse continue;
                    if (now < i and f <= now) found = i;
                } else found = i;
            }
            const i = found orelse continue;
            p.select(level, i);
            if (!several) p.choose();
            return;
        }
    }
}

const Panel = struct {
    window: Window,
    popup: *Popup,
    level: usize,
    items: *Group,
    /// Relative to the window.
    rows: []Rectangle,
    /// Above the rows.
    title: Rectangle = .{},

    const vtable: Widget.VTable = .{ .draw = draw, .destroy = destroy, .handle = ignore };

    fn from(w: *Widget) *Panel {
        return @alignCast(@fieldParentPtr("window", w.asWindow().?));
    }

    fn create(p: *Popup, level: usize, g: *Group) Error!*Panel {
        const all = g.children.items;
        const style = p.menu.widget().style;
        const panel = try app.gpa.create(Panel);
        const rows = app.gpa.alloc(Rectangle, all.len) catch |err| {
            app.gpa.destroy(panel);
            return err;
        };
        panel.* = .{ .window = .init(&vtable, 1, 1, ""), .popup = p, .level = level, .items = g, .rows = rows };
        errdefer panel.window.widget().destroy();

        const probe: Rectangle = .sized(100, 100);
        const inside = box.inset(.{}, probe);
        var width: i32 = 0;
        var side: i32 = 0;
        var y = inside.y;
        const heading = panel.titleText();
        if (0 < heading.len) {
            const size = try label_text.measureWith(style.get(.label_font), style.get(.label_size), heading, 0, .{});
            panel.title = .init(inside.x, y, 0, size.h + 7);
            y += panel.title.h;
            width = size.w + 8;
        }
        for (all, rows) |w, *row| {
            const size: Symbol.Size = if (w.visible()) try items.measure(w, style) else .{ .w = 0, .h = 0 };
            row.* = .init(inside.x, y, 0, size.h);
            y += size.h;
            width = @max(width, size.w);
            if (!w.visible()) continue;
            if (asOpenable(w) != null) {
                side = @max(side, 16);
            } else if (0 < w.shortcuts.items.len) {
                var buffer: [64]u8 = undefined;
                const name = w.shortcuts.items[0].write(&buffer);
                const n = try app.fonts.width(style.get(.text_font), style.get(.text_size), name);
                side = @max(side, @as(i32, @intFromFloat(n + 14)));
            }
        }
        const minimum = if (level == 0) p.anchor.w else 0;
        const w = @max(width + side + 100 - inside.w, minimum);
        for (rows) |*row| row.w = w - (100 - inside.w);
        panel.title.w = w - (100 - inside.w);
        const h = y + 100 - inside.bottom();

        const r = panel.place(w, h);
        const base = panel.window.widget();
        base.rect = r;
        panel.window.group.original_size = .sized(w, h);
        panel.window.kind = .popup;
        panel.window.placed = true;
        // Some systems insist that menus depend on the one that opened them.
        const opener = if (0 < level) p.panels[level - 1] else null;
        panel.window.child_of = if (opener) |o| &o.window else p.menu.widget().topWindow();
        panel.window.limits = .{};
        try panel.window.show();
        return panel;
    }

    /// Menus that cannot be seen themselves have their label here.
    fn titleText(panel: *const Panel) []const u8 {
        const menu = panel.popup.menu;
        return if (panel.level == 0 and menu.look == .context) menu.widget().label else "";
    }

    fn place(panel: *const Panel, w: i32, h: i32) Rectangle {
        const p = panel.popup;
        const screen = app.screen(p.anchor.x, p.anchor.y);
        var x: i32 = undefined;
        var y: i32 = undefined;
        var other_side: ?i32 = null;
        const rtl = app.right_to_left;
        if (panel.level == 0) {
            // With the current item over the anchor, or else below it.
            x = if (rtl) p.anchor.right() - w else p.anchor.x;
            y = p.anchor.bottom();
            if (p.menu.drops_down) {
                if (screen.bottom() < y + h and screen.y <= p.anchor.y - h) y = p.anchor.y - h;
            } else if (p.index[0]) |i| {
                if (p.anchor.w == 0) x = p.anchor.x - @divTrunc(w, 2);
                y = p.anchor.centerY() - panel.rows[i].centerY();
            }
        } else if (panel.level == 1 and p.inBar()) {
            const title = p.menu.barItem(p.index[0].?);
            x = p.anchor.x + if (rtl) title.right() - w else title.x;
            y = p.anchor.y + title.bottom();
        } else {
            const parent = p.panels[panel.level - 1].?;
            const r = parent.window.widget().rect;
            x = if (rtl) r.x - w else r.right();
            y = r.y + parent.rows[p.index[panel.level - 1].?].y - panel.rows[0].y;
            other_side = if (rtl) r.right() else r.x - w;
        }
        if (if (rtl) x < screen.x else screen.right() < x + w) x = other_side orelse x;
        x = @min(x, screen.right() - w);
        // Those that do not fit are scrolled later.
        if (h <= screen.h or 0 < panel.level or p.index[0] == null) y = @max(screen.y, @min(y, screen.bottom() - h));
        return .init(@max(screen.x, x), y, w, h);
    }

    fn destroy(w: *Widget) void {
        const panel = from(w);
        app.gpa.free(panel.rows);
        panel.window.deinit();
        app.gpa.destroy(panel);
    }

    fn ignore(_: *Widget, _: event.Event) bool {
        return false;
    }

    fn draw(w: *Widget, c: *Canvas) Widget.Error!void {
        const panel = from(w);
        const style = panel.popup.menu.widget().style;
        const all: Rectangle = .sized(w.rect.w, w.rect.h);
        c.setStyle(style, .{});
        const color = c.color;
        c.color = c.background;
        c.fillRect(all);
        c.color = color;
        try box.draw(c, all);
        if (0 < panel.title.h) {
            const r = panel.title;
            c.setStyle(style, .{ .output = true });
            try style.get(.label_type).draw(c, panel.titleText(), .init(r.x, r.y, r.w, r.h - 4), .{});
            boxes.drawFrame(c, "HW", .init(r.x, r.bottom() - 4, r.w, 2));
        }
        const selected = panel.popup.index[panel.level];
        // Until the next update() these may not match.
        const n = @min(panel.rows.len, panel.items.children.items.len);
        for (panel.items.children.items[0..n], panel.rows[0..n], 0..) |item, r, i| {
            if (!item.visible()) continue;
            const is_selected = i == selected;
            try items.draw(item, c, r, style, .{ .selected = is_selected });
            const inactive = item.flags.inactive;
            c.setStyle(style, .{ .inactive_r = inactive });
            if (is_selected and item.takesEvents()) {
                const background = style.get(.selection_color);
                c.color = style.get(.selection_text_color).contrast(background);
            }
            if (asOpenable(item) != null) {
                try items.drawArrow(c, Widget.placedIn(.init(r.right() - 14, r.y, 12, r.h), r), if (app.right_to_left) .left else .right);
            } else if (0 < item.shortcuts.items.len) {
                var buffer: [64]u8 = undefined;
                const name = item.shortcuts.items[0].write(&buffer);
                const flags = Widget.onScreen(.{ .align_right = true, .raw_label = true });
                try style.get(.label_type).draw(c, name, Widget.placedIn(.init(r.x, r.y, r.w - 3, r.h), r), flags);
            }
        }
    }
};
