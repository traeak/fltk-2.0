// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Shows a part of something larger, with scrollbars. Put widgets into
//! "content", which may have a layout like any group.

const app = @import("app.zig");
const Event = @import("event.zig").Event;
const Canvas = @import("Canvas.zig");
const Group = @import("Group.zig");
const ScrollArea = @import("ScrollArea.zig");
const Scrollbar = @import("Scrollbar.zig");
const Widget = @import("Widget.zig");
const boxes = @import("boxes.zig");
const platform = @import("platform.zig");
const Rectangle = @import("geometry.zig").Rectangle;
const ScrollGroup = @This();

const Error = Widget.Error;

/// The part of the group that its content can be seen in. Null if the first is no ScrollGroup, or the other not its content.
pub fn viewOf(w: *Widget, child: *Widget) ?Rectangle {
    if (w.vtable != &vtable) return null;
    const s = from(w);
    return if (child == &s.content.widget) s.area.view else null;
}

/// As much of the content is shown if there is no reason for another size.
/// To change it for one group set "wanted" of its widget.
pub var default_view: Widget.Size = .{ .w = 300, .h = 150 };

group: Group,
content: *Group,
/// Has the scrollbars and the position. In a direction that is set to .never
/// the layout of the content gets just the room there is.
area: ScrollArea,
/// Holding alt and dragging moves the content, except on what uses that click itself.
drag_scrolls: bool = true,
dragged: ?Dragged = null,

const Dragged = struct { x: i32, y: i32, area_x: i32, area_y: i32, cursor: ?platform.Cursor };

const vtable: Widget.VTable = .{ .draw = draw, .handle = handle, .measure = measure, .layout = layout, .destroy = destroy };

pub fn create(parent: *Group, rect: Rectangle, label: []const u8) Error!*ScrollGroup {
    const s = try app.gpa.create(ScrollGroup);
    s.* = .{ .group = .init(&vtable, rect, label), .content = undefined, .area = undefined };
    errdefer s.group.widget.destroy();
    s.content = try .create(&s.group, .{}, "");
    s.content.resizable = .none;
    try s.area.init(&s.group);
    try parent.add(&s.group.widget);
    return s;
}

fn from(w: *Widget) *ScrollGroup {
    return @alignCast(@fieldParentPtr("group", w.asGroup().?));
}

fn destroy(w: *Widget) void {
    const s = from(w);
    s.group.deinit();
    app.gpa.destroy(s);
}

/// Scrolls no more than needed to show a widget that is in the content. This
/// does not happen by itself when the focus moves.
pub fn reveal(s: *ScrollGroup, w: *Widget) Error!void {
    // It may have been added just now.
    if (s.group.widget.layout_damage.any()) try s.group.widget.layout();
    var r = w.rect;
    var parent = w.parent;
    while (parent) |p| : (parent = p.widget.parent) {
        if (p == s.content) break;
        r = r.moved(p.widget.rect.x, p.widget.rect.y);
    } else return;
    s.area.reveal(r);
}

/// Without a layout, as large as it takes to show all the children.
fn contentSize(s: *const ScrollGroup) Error!Widget.Size {
    const g = s.content;
    if (g.kept_layout != null) return g.widget.measure();
    var size: Widget.Size = .{ .w = 0, .h = 0 };
    for (g.children.items) |child| if (child.visible()) {
        size.w = @max(size.w, child.rect.right());
        size.h = @max(size.h, child.rect.bottom());
    };
    return .{ .w = g.widget.wanted.w orelse size.w, .h = g.widget.wanted.h orelse size.h };
}

fn measure(w: *const Widget) Error!Widget.Size {
    const s = from(@constCast(w));
    const a = &s.area;
    const content = try s.contentSize();
    const inside = w.style.get(.box).inset(w.flags, .sized(1000, 1000));
    var out: Widget.Size = .{ .w = 1000 - inside.w, .h = 1000 - inside.h };
    out.w += if (a.horizontal == .never) content.w else @min(content.w, default_view.w);
    out.h += if (a.vertical == .never) content.h else @min(content.h, default_view.h);
    // Those that may be needed count, so that showing one takes no room away.
    if (a.vertical == .always or a.vertical == .automatic and default_view.h < content.h) out.w += Scrollbar.thickness;
    if (a.horizontal == .always or a.horizontal == .automatic and default_view.w < content.w) out.h += Scrollbar.thickness;
    return out;
}

fn layout(w: *Widget) Error!void {
    const s = from(w);
    const a = &s.area;
    try Widget.layoutDefault(w);
    // Without a layout the children stay where the program put them.
    a.mirrors = s.content.kept_layout != null;
    a.arrange(w.style.get(.box).inset(w.flags, .sized(w.rect.w, w.rect.h)), try s.contentSize());
    const place: Rectangle = .init(a.view.x - a.x, a.view.y - a.y, a.content.w, a.content.h);
    if (!place.eql(s.content.widget.rect)) w.redraw();
    s.content.widget.resize(place);
    for (s.group.children.items) |child| {
        if (!child.layout_damage.any()) continue;
        try child.layout();
        child.layout_damage = .{};
    }
}

fn handle(w: *Widget, e: Event) bool {
    const s = from(w);
    const a = &s.area;
    switch (e) {
        .push, .enter, .move, .mouse_wheel => {
            // What is cut off cannot be clicked.
            if (if (Widget.eventInside(a.view)) s.content.widget.send(e) else a.send(e)) return true;
            if (e == .push and s.startDrag()) return true;
            if (e != .mouse_wheel) return Widget.handleDefault(w, e);
            return a.turn(app.current.dx, app.current.dy);
        },
        .drag => {
            const d = s.dragged orelse return false;
            const x: f64 = @floatFromInt(d.area_x + d.x - app.current.x - a.x);
            const y: f64 = @floatFromInt(d.area_y + d.y - app.current.y - a.y);
            a.scrollBy(x, y);
            return true;
        },
        .release => {
            if (s.dragged == null) return false;
            if (app.current.buttons == 0) s.endDrag();
            return true;
        },
        .hide, .deactivate => {
            s.endDrag();
            return Group.handleWidget(w, e);
        },
        .dnd_drag => return Widget.eventInside(a.view) and s.content.widget.send(e),
        .shortcut => {
            if (Group.handleWidget(w, e)) return true;
            if (!w.reallyVisible()) return false;
            const line = a.vertical_bar.slider.number.line();
            const m = app.current.modifiers;
            if (m.ctrl or m.alt or m.meta or m.shift) return false;
            const old = .{ a.x, a.y };
            switch (app.current.key) {
                .left => a.scrollBy(-line, 0),
                .right => a.scrollBy(line, 0),
                .up => a.scrollBy(0, -line),
                .down => a.scrollBy(0, line),
                .page_up => a.scrollBy(0, -a.vertical_bar.page()),
                .page_down => a.scrollBy(0, a.vertical_bar.page()),
                .home => a.scrollTo(a.x, 0),
                .end => a.scrollBy(0, a.vertical_bar.total),
                else => return false,
            }
            return a.x != old[0] or a.y != old[1];
        },
        else => return Group.handleWidget(w, e),
    }
}

fn startDrag(s: *ScrollGroup) bool {
    const a = &s.area;
    const m = app.current.modifiers;
    if (!s.drag_scrolls or !m.alt or m.ctrl or m.shift or m.meta) return false;
    // One around it may have something to scroll.
    if (a.content.w <= a.view.w and a.content.h <= a.view.h) return false;
    if (!Widget.eventInside(a.view)) return false;
    s.endDrag();
    const w = &s.group.widget;
    s.dragged = .{ .x = app.current.x, .y = app.current.y, .area_x = a.x, .area_y = a.y, .cursor = w.cursor };
    w.cursor = .move;
    return true;
}

fn endDrag(s: *ScrollGroup) void {
    const d = s.dragged orelse return;
    s.dragged = null;
    s.group.widget.cursor = d.cursor;
}

fn draw(w: *Widget, c: *Canvas) Error!void {
    const s = from(w);
    const own = w.damage.own();
    const content = &s.content.widget;
    w.flags.highlight = false;
    if (own) {
        if (w.style.get(.box) == &boxes.none.symbol) try w.drawBackground(c) else try w.drawBox(c);
        try w.drawLabel(c);
        content.damage = .{ .all = true, .expose = true };
    }
    if (content.damage.any()) {
        try c.pushClip(s.area.view);
        defer c.popClip();
        try Group.drawChild(content, c);
    }
    try s.area.draw(c, own);
}
