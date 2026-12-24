// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Runs widgets without a display.

const std = @import("std");
const fltk = @import("root.zig");
const app = fltk.app;
const testing = std.testing;
const expect = testing.expect;
const expectEqual = testing.expectEqual;

const Setup = struct {
    headless: fltk.Headless,

    fn start(s: *Setup) !void {
        s.headless = .init(testing.allocator, testing.io);
        fltk.init(testing.allocator, testing.io, .{ .backend = s.headless.backend() }) catch |err| switch (err) {
            error.NoFontFound => return error.SkipZigTest,
            else => return err,
        };
        // Not what the environment says.
        app.forced_scale = null;
    }
};

var calls: u32 = 0;
fn countCall(_: *fltk.Widget, _: ?*anyopaque) void {
    calls += 1;
}

test "a click calls back, and only the button is shown again" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const button: *fltk.Button = try .create(&window.group, .init(10, 10, 80, 25), "&Push");
    button.widget.setCallback(countCall, null);
    calls = 0;
    try window.show();
    try app.check();
    try expect(s.headless.presented.eql(.init(0, 0, 200, 100)));
    try expectEqual(0xe0e0e0, window.surface.at(150, 50));
    const at_rest = window.surface.at(10, 10);

    try s.headless.post(window, .{ .button = .{ .at = .{ .x = 20, .y = 20 }, .button = .left, .down = true, .time_ms = 0 } });
    try app.check();
    try expect(button.widget.flags.pushed);
    try expect(s.headless.presented.eql(.init(10, 10, 80, 25)));
    try expect(window.surface.at(10, 10) != at_rest);
    try expectEqual(0, calls);
    try s.headless.post(window, .{ .button = .{ .at = .{ .x = 20, .y = 20 }, .button = .left, .down = false, .time_ms = 9 } });
    try app.check();
    try expectEqual(1, calls);
    try expectEqual(at_rest, window.surface.at(10, 10));

    // Released elsewhere.
    try s.headless.post(window, .{ .button = .{ .at = .{ .x = 20, .y = 20 }, .button = .left, .down = true, .time_ms = 0 } });
    try s.headless.post(window, .{ .button = .{ .at = .{ .x = 150, .y = 80 }, .button = .left, .down = false, .time_ms = 0 } });
    try s.headless.post(window, .{ .pointer_move = .{ .x = 150, .y = 80 } });
    try app.check();
    try expectEqual(2, calls); // Without a drag in between it still counts.
    try s.headless.post(window, .{ .button = .{ .at = .{ .x = 20, .y = 20 }, .button = .left, .down = true, .time_ms = 0 } });
    try s.headless.post(window, .{ .pointer_move = .{ .x = 150, .y = 80 } });
    try s.headless.post(window, .{ .button = .{ .at = .{ .x = 150, .y = 80 }, .button = .left, .down = false, .time_ms = 0 } });
    try app.check();
    try expectEqual(2, calls);
}

test "keys: shortcut letters, tab, space and escape" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const a: *fltk.Button = try .create(&window.group, .init(10, 10, 80, 25), "&Apple");
    const b: *fltk.Button = try .create(&window.group, .init(10, 40, 80, 25), "&Bear");
    a.widget.setCallback(countCall, null);
    b.widget.type = .toggle;
    calls = 0;
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    try expect(a.widget.isFocused());
    try s.headless.post(window, .{ .key = .{ .key = .char('a'), .down = true, .text = "a" } });
    try app.check();
    try expectEqual(1, calls);
    try s.headless.post(window, .{ .key = .{ .key = .tab, .down = true, .text = "\t" } });
    try app.check();
    try expect(b.widget.isFocused());
    try expect(window.widget().flags.focused);
    try s.headless.post(window, .{ .key = .{ .key = .space, .down = true, .text = " " } });
    try app.check();
    try expect(b.value());
    try s.headless.post(window, .{ .key = .{ .key = .escape, .down = true, .text = "\x1b" } });
    try app.check();
    try expect(!window.isShown());
    try expectEqual(null, app.focus());
    try fltk.run(); // There is nothing left to wait for.
}

fn destroyIt(w: *fltk.Widget, _: ?*anyopaque) void {
    calls += 1;
    w.destroy();
}

test "a callback may destroy its button" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    calls = 0;
    for (0..3) |i| {
        const b: *fltk.Button = try .create(&window.group, .init(10, 10, 80, 25), "x");
        b.widget.type = @fromBackingInt(@intCast(i));
        b.widget.setCallback(destroyIt, null);
    }
    try window.show();
    for (0..3) |_| try s.headless.click(window, 20, 20);
    try app.check();
    try expectEqual(3, calls);
    try expectEqual(0, window.group.children.items.len);
}

test "radio buttons" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 100, "test");
    defer window.destroy();
    var b: [3]*fltk.Button = undefined;
    for (&b, 0..) |*v, i| {
        v.* = try .create(&window.group, .init(@intCast(i * 100), 0, 90, 25), "x");
        v.*.widget.type = .radio;
    }
    try window.show();
    try s.headless.click(window, 10, 10);
    try s.headless.click(window, 210, 10);
    try app.check();
    try expect(!b[0].value() and !b[1].value() and b[2].value());
}

test "resizing moves the children, and back again" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const left: *fltk.Button = try .create(&window.group, .init(10, 10, 50, 25), "a");
    const middle: *fltk.Button = try .create(&window.group, .init(70, 10, 60, 80), "b");
    const right: *fltk.Button = try .create(&window.group, .init(140, 70, 50, 25), "c");
    window.group.resizable = .{ .child = &middle.widget };
    try window.show();
    try app.check();
    for ([_]i32{ 317, 80, 200 }) |w| {
        try s.headless.post(window, .{ .rect = .init(5, 5, w, 100) });
        try app.check();
        try expect(left.widget.rect.eql(.init(10, 10, 50, 25)));
        try expect(middle.widget.rect.eql(.init(70, 10, w - 140, 80)));
        try expect(right.widget.rect.eql(.init(w - 60, 70, 50, 25)));
        try expectEqual(@as(u32, @intCast(w)), window.surface.width);
    }
}

test "hidden and inactive widgets get no clicks" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const g: *fltk.Group = try .create(&window.group, .init(10, 10, 100, 50), "");
    const b: *fltk.Button = try .create(g, .init(5, 5, 50, 25), "x");
    b.widget.setCallback(countCall, null);
    calls = 0;
    try window.show();
    g.widget.deactivate();
    try expect(!b.widget.reallyActive());
    try s.headless.click(window, 20, 20);
    try app.check();
    g.widget.activate();
    b.widget.hide();
    try s.headless.click(window, 20, 20);
    try app.check();
    try expectEqual(0, calls);
    try expectEqual(0xe0e0e0, window.surface.at(16, 16));
    b.widget.show();
    try s.headless.click(window, 20, 20);
    try app.check();
    try expectEqual(1, calls);
}

var ticks: u32 = 0;
fn tick(_: ?*anyopaque) void {
    ticks += 1;
    if (ticks < 3) app.repeatTimeout(0.002, .{ .function = tick }) catch unreachable;
}

test "timeouts and awake" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    ticks = 0;
    try app.addTimeout(100, .{ .function = tick, .data = &s });
    try app.addTimeout(0.001, .{ .function = tick });
    while (ticks < 3) try app.wait(null);
    try expect(app.hasTimeout(.{ .function = tick, .data = &s }));
    app.removeTimeout(.{ .function = tick, .data = &s });
    const thread = try std.Thread.spawn(.{}, app.awake, .{});
    thread.join();
    try app.wait(null);
    try testing.expectError(error.BackendFailed, app.wait(null));
}

test "label layout" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var surface: fltk.Surface = .{};
    defer surface.deinit(testing.allocator);
    try surface.resize(testing.allocator, 100, 100);
    var c: fltk.Canvas = .init(testing.allocator, &surface, &app.fonts);
    defer c.deinit();

    const measure = fltk.label.measure;
    const one = try measure(&c, "word", 100, .{});
    try expectEqual(14, one.h);
    try expectEqual(28, (try measure(&c, "word\nword", 100, .{})).h);
    try expectEqual(one.w, (try measure(&c, "word\nword", 100, .{})).w);
    try expectEqual(one.w, (try measure(&c, "wo&rd", 100, .{})).w);
    try expectEqual(one.w, (try measure(&c, "@Cred;word", 100, .{})).w);
    try expect((try measure(&c, "@s24;word", 100, .{})).h == 26);
    try expect(one.w < (try measure(&c, "@@word", 100, .{})).w);
    try expect(one.w < (try measure(&c, "@Cred;word", 100, .{ .raw_label = true })).w);
    // Wraps between words, and does not hang on words that are too long.
    const wrap: fltk.Flags = .{ .align_wrap = true };
    try expectEqual(42, (try measure(&c, "word word word", one.w + 5, wrap)).h);
    try expectEqual(42, (try measure(&c, "word @b;word word", one.w + 6, wrap)).h);
    try expectEqual(28, (try measure(&c, "wordwordword word", 10, wrap)).h);
    try expectEqual(14, (try measure(&c, "word word", 200, wrap)).h);
    // Odd input.
    for ([_][]const u8{ "@", "&", "@;", "@@", "&&", "@ ", "@s", "@snan;x", "@99999>", "\t\n\t", "\xff&\xe2", "a@;b", "@b" }) |text| {
        _ = try measure(&c, text, 10, wrap);
        try fltk.label.drawText(&c, text, .init(0, 0, 100, 100), .{});
    }
}

fn testPatch(edge: [4]u8, middle: [4]u8) [7 * 7 * 4]u8 {
    var out: [7 * 7 * 4]u8 = undefined;
    for (0..7) |y| {
        for (0..7) |x| {
            const on_border = x == 0 or y == 0 or x == 6 or y == 6;
            const at = if (y == 0) x else y;
            out[(y * 7 + x) * 4 ..][0..4].* = if (x == 6)
                .{ 0, 0, 0, 255 }
            else if (on_border)
                (if (at <= 2 or 5 <= at) .{ 255, 0, 0, 255 } else .{ 0, 255, 0, 255 })
            else if (x == 1 or y == 1 or x == 5 or y == 5) edge else middle;
        }
    }
    return out;
}

test "nine patch box" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const gpa = testing.allocator;
    var normal: fltk.NinePatch = try .init(gpa, &testPatch(.{ 1, 2, 3, 255 }, .{ 100, 110, 120, 255 }), 7, 7);
    defer normal.deinit();
    var pushed: fltk.NinePatch = try .init(gpa, &testPatch(.{ 4, 5, 6, 255 }, .{ 0, 0, 0, 0 }), 7, 7);
    defer pushed.deinit();
    try expectEqual(fltk.Insets{ .left = 2, .top = 2, .right = 1, .bottom = 1 }, normal.insets);
    try expect(normal.is_opaque and !pushed.is_opaque);
    const box: fltk.NinePatchBox = .init(.{ .normal = &normal, .pushed = &pushed });
    try expect(!box.symbol.fills_rectangle);

    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const b: *fltk.Button = try .create(&window.group, .init(10, 10, 80, 25), "");
    try b.widget.setStyle(.button_box, &box.symbol);
    try window.show();
    try app.check();
    const px = &window.surface;
    // The edges stay one pixel wide.
    try expectEqual(0x010203, px.at(10, 20));
    try expectEqual(0x646e78, px.at(11, 20));
    try expectEqual(0x646e78, px.at(88, 33));
    try expectEqual(0x010203, px.at(89, 34));
    try expectEqual(0xe0e0e0, px.at(90, 20));
    // Transparent parts show the window, not the previous state.
    try s.headless.post(window, .{ .button = .{ .at = .{ .x = 20, .y = 20 }, .button = .left, .down = true, .time_ms = 0 } });
    try app.check();
    try expectEqual(0x040506, px.at(10, 20));
    try expectEqual(0xe0e0e0, px.at(50, 20));

    // Smaller than the image, down to nothing.
    for ([_]i32{ 40, 5, 4, 1, 0 }) |size| {
        b.widget.resize(.init(10, 10, size, size));
        try app.check();
    }
    try testing.expectError(error.InvalidNinePatch, fltk.NinePatch.init(gpa, &@as([16]u8, @splat(0)), 2, 2));
}

test "every box in every state and size stays inside its rectangle" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var surface: fltk.Surface = .{};
    defer surface.deinit(testing.allocator);
    try surface.resize(testing.allocator, 60, 60);
    var c: fltk.Canvas = .init(testing.allocator, &surface, &app.fonts);
    defer c.deinit();
    inline for (.{ "none", "flat", "border_frame", "down", "up", "thin_down", "thin_up", "engraved", "embossed", "border", "highlight_up", "highlight_down", "round_down", "round_up", "plastic_down", "plastic_up" }) |name| {
        const symbol = &@field(fltk.boxes, name).symbol;
        for ([_]fltk.Flags{ .{}, .{ .pushed = true }, .{ .inactive_r = true }, .{ .invisible = true }, .{ .highlight = true } }) |flags| {
            for ([_]i32{ 0, 1, 2, 3, 7, 40 }) |w| for ([_]i32{ 0, 1, 2, 3, 16, 40 }) |h| {
                @memset(surface.pixels, 0x123456);
                c.setStyle(&fltk.Style.default, flags);
                const r: fltk.Rectangle = .init(10, 10, w, h);
                try symbol.draw(&c, r);
                for (0..60) |y| for (0..60) |x| {
                    const inside = r.contains(@intCast(x), @intCast(y));
                    const pixel = surface.at(@intCast(x), @intCast(y));
                    if (!inside and pixel != 0x123456) {
                        std.debug.print("{s} {d}x{d} painted {d},{d}\n", .{ name, w, h, x, y });
                        return error.PaintedOutside;
                    }
                    if (inside and symbol.fills_rectangle and !flags.invisible) try expect(pixel != 0x123456);
                };
            };
        }
    }
}

test "an image next to a label" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const gpa = testing.allocator;
    var source: fltk.Surface = .{};
    defer source.deinit(gpa);
    try source.resize(gpa, 16, 12);
    @memset(source.pixels, 0x00ff00);
    const bytes = try fltk.png.encode(gpa, &source);
    defer gpa.free(bytes);
    var image: fltk.ImageSymbol = try .initPng(gpa, bytes);
    defer image.deinit(gpa);

    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const alone: *fltk.Button = try .create(&window.group, .init(0, 0, 60, 40), "");
    alone.widget.image = &image.symbol;
    const above: *fltk.Button = try .create(&window.group, .init(100, 0, 80, 60), "Text");
    above.widget.image = &image.symbol;
    try window.show();
    try app.check();
    var counts: [2]u32 = .{ 0, 0 };
    var lowest: u32 = 0;
    for (0..100) |y| for (0..200) |x| if (window.surface.at(@intCast(x), @intCast(y)) == 0x00ff00) {
        counts[x / 100] += 1;
        if (100 <= x) lowest = @intCast(y);
    };
    try expectEqual([2]u32{ 16 * 12, 16 * 12 }, counts);
    // The label is below the image.
    var dark = false;
    for (lowest + 1..55) |y| for (110..170) |x| {
        if (window.surface.at(@intCast(x), @intCast(y)) & 0xff < 0x60) dark = true;
    };
    try expect(dark);
}

test "a window inside of a window clips and gets events" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const inner: *fltk.Window = try .createInside(&window.group, .init(50, 20, 60, 50), "");
    try inner.widget().setStyle(.color, .red);
    // Sticks out on the right and at the bottom.
    const b: *fltk.Button = try .create(&inner.group, .init(30, 30, 100, 100), "");
    b.widget.setCallback(countCall, null);
    calls = 0;
    try window.show();
    try app.check();
    try expectEqual(0xff0000, window.surface.at(50, 20));
    try expect(window.surface.at(100, 60) != 0xff0000);
    try expectEqual(0xe0e0e0, window.surface.at(110, 60));
    try expectEqual(0xe0e0e0, window.surface.at(100, 70));
    try s.headless.click(window, 100, 60);
    try s.headless.click(window, 115, 60);
    try s.headless.click(window, 60, 30);
    try app.check();
    try expectEqual(1, calls);
}

var modal_setup: struct { headless: *fltk.Headless, main: *fltk.Window, dialog: *fltk.Window } = undefined;
fn useDialog(_: ?*anyopaque) void {
    const m = modal_setup;
    // Blocked, then the dialog closes.
    m.headless.click(m.main, 20, 20) catch unreachable;
    m.headless.post(m.main, .close) catch unreachable;
    m.headless.post(m.dialog, .close) catch unreachable;
}

test "exec blocks other windows" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const b: *fltk.Button = try .create(&window.group, .init(10, 10, 80, 25), "x");
    b.widget.setCallback(countCall, null);
    const dialog: *fltk.Window = try .create(100, 50, "dialog");
    defer dialog.destroy();
    calls = 0;
    try window.show();
    modal_setup = .{ .headless = &s.headless, .main = window, .dialog = dialog };
    try app.addTimeout(0, .{ .function = useDialog });
    try dialog.exec();
    try expect(!dialog.isShown() and window.isShown());
    try expectEqual(0, calls);
    try expectEqual(null, app.modal());
    try s.headless.click(window, 20, 20);
    try app.check();
    try expectEqual(1, calls);
}

const layout = fltk.layout;
const fixed = layout.fixed;
const grow = layout.grow;

test "layout: rows, columns, stacks and what grows" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const g = &window.group;
    const a: *fltk.Button = try .create(g, .{}, "A");
    const b: *fltk.Button = try .create(g, .{}, "Longer");
    const c: *fltk.Button = try .create(g, .{}, "C");
    const page1: *fltk.Button = try .create(g, .{}, "1");
    const page2: *fltk.Button = try .create(g, .{}, "Page 2");
    page2.widget.hide();
    try g.setLayout(layout.column(&.{
        fixed(layout.row(&.{ fixed(c), grow(layout.space), fixed(a), fixed(b) })),
        grow(layout.stack(&.{ fixed(page1), fixed(page2) })),
    }), .{});
    // The tab key follows the layout.
    try expectEqual(&c.widget, g.children.items[0]);
    try expectEqual(&page2.widget, g.children.items[4]);

    try window.show();
    try app.check();
    const small = window.widget().rect;
    const size_a = try a.widget.measure();
    const size_b = try b.widget.measure();
    try expect(size_a.w < size_b.w);
    // Spacing 5 four times in the row, around the gap, and the border.
    const size_c = try c.widget.measure();
    try expectEqual(size_c.w + size_a.w + size_b.w + 15 + 10, small.w);
    try expectEqual(2 * size_a.h + 5 + 10, small.h);
    try expectEqual(small.w, window.known_limits.min_w);
    try expect(c.widget.rect.eql(.init(5, 5, size_c.w, size_a.h)));
    try expectEqual(small.w - 5, b.widget.rect.right());
    try expect(page1.widget.rect.eql(page2.widget.rect));

    try s.headless.post(window, .{ .rect = .init(0, 0, small.w + 50, small.h + 30) });
    try app.check();
    try expectEqual(5, c.widget.rect.x);
    try expectEqual(small.w + 45, b.widget.rect.right());
    try expectEqual(size_b.w, b.widget.rect.w);
    try expectEqual(size_a.h + 30, page1.widget.rect.h);

    // Hidden ones leave no gap, and longer labels get room at once.
    a.widget.hide();
    try app.check();
    c.widget.setLabel("CCCC");
    try app.check();
    try expectEqual((try c.widget.measure()).w, c.widget.rect.w);
    try expect(size_a.w < c.widget.rect.w);
    try expectEqual(small.w + 45, b.widget.rect.right());
    // The window grows if it has to.
    c.widget.setLabel("Much much much much much longer than all of the window before");
    try app.check();
    try expect(small.w + 50 < window.widget().rect.w);
    try expect(c.widget.rect.right() + 5 <= b.widget.rect.x);

    a.widget.destroy();
    window.widget().relayout();
    try app.check();
    g.showOnly(&page2.widget);
    try expect(page2.widget.visible() and !page1.widget.visible());
}

test "layout: odd pixels, and nothing that grows" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(100, 20, "test");
    defer window.destroy();
    var b: [3]*fltk.Button = undefined;
    for (&b) |*v| {
        v.* = try .create(&window.group, .{}, "");
        v.*.widget.wanted = .{ .w = 10, .h = 20 };
    }
    const none: layout.Options = .{ .spacing = 0, .border = 0 };
    try window.group.setLayout(layout.row(&.{ grow(b[0]), grow(b[1]), grow(b[2]) }), none);
    try window.show();
    try app.check();
    try expect(b[0].widget.rect.eql(.init(0, 0, 34, 20)));
    try expect(b[1].widget.rect.eql(.init(34, 0, 33, 20)));
    try expect(b[2].widget.rect.eql(.init(67, 0, 33, 20)));
    try window.group.setLayout(layout.row(&.{ fixed(b[0]), fixed(b[1]), fixed(b[2]) }), none);
    try app.check();
    try expectEqual([3]i32{ 0, 45, 90 }, [3]i32{ b[0].widget.rect.x, b[1].widget.rect.x, b[2].widget.rect.x });
    try layout.sameWidth(&.{ &b[0].widget, &b[1].widget });
}

test "layout: labels to the left line up, nested groups are measured" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const frame: *fltk.Group = try .create(&window.group, .{}, "");
    try frame.widget.setStyle(.box, &fltk.boxes.engraved.symbol);
    const x: *fltk.Input = try .create(frame, .{}, "X");
    const name: *fltk.Input = try .create(frame, .{}, "A longer name");
    const plain: *fltk.Button = try .create(frame, .{}, "Button");
    try frame.setLayout(layout.column(&.{ fixed(x), fixed(name), fixed(plain) }), .{});
    try window.group.setLayout(layout.column(&.{grow(frame)}), .{ .border = 10 });
    try window.show();
    try app.check();
    const margin = (try name.widget.labelMargins()).left;
    try expect(40 < margin);
    try expectEqual(2 + 5 + margin, x.widget.rect.x);
    try expectEqual(x.widget.rect.x, name.widget.rect.x);
    try expectEqual(7, plain.widget.rect.x);
    const size = try frame.widget.measure();
    try expect(frame.widget.rect.eql(.init(10, 10, size.w, size.h)));
    try expectEqual(size.w + 20, window.widget().rect.w);
}

const Typist = struct {
    s: *Setup,
    window: *fltk.Window,

    fn text(t: Typist, string: []const u8) !void {
        for (string) |*c| {
            try t.s.headless.post(t.window, .{ .key = .{ .key = .char(c.*), .down = true, .text = c[0..1] } });
            try app.check();
        }
    }
    fn key(t: Typist, k: fltk.event.Key, modifiers: fltk.event.Modifiers) !void {
        try t.s.headless.post(t.window, .{ .key = .{ .key = k, .down = true, .modifiers = modifiers } });
        try app.check();
    }
};
const ctrl: fltk.event.Modifiers = .{ .ctrl = true };
const shift: fltk.event.Modifiers = .{ .shift = true };

test "typing, undo, copy and paste" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 100, "test");
    defer window.destroy();
    const other: *fltk.Button = try .create(&window.group, .init(200, 10, 80, 25), "&hello");
    other.widget.setCallback(countCall, null);
    const input: *fltk.Input = try .create(&window.group, .init(50, 10, 120, 25), "Text");
    input.widget.setCallback(countCall, null);
    calls = 0;
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    // Fields are preferred, and letters go there instead of to the button.
    try expect(input.widget.isFocused());
    const t: Typist = .{ .s = &s, .window = window };
    const same = testing.expectEqualStrings;
    try t.text("hello world");
    try same("hello world", input.text());
    try expectEqual(0, calls);

    try t.key(.left, .{ .ctrl = true, .shift = true });
    try same("world", input.selected());
    try t.key(.char('x'), ctrl);
    try same("hello ", input.text());
    try t.key(.char('v'), ctrl);
    try t.key(.char('v'), ctrl);
    try same("hello worldworld", input.text());
    // Changes that touch are undone together, as in the C++ version.
    try t.key(.char('z'), ctrl);
    try same("", input.text());
    try t.key(.char('y'), ctrl);
    try same("hello worldworld", input.text());
    try t.key(.home, .{});
    try t.text("X");
    try t.key(.char('z'), ctrl);
    try same("hello worldworld", input.text());
    try t.key(.char('z'), .{ .ctrl = true, .shift = true });
    try same("Xhello worldworld", input.text());

    try input.setText("a\u{e9}\u{20ac}b");
    try t.key(.left, .{});
    try t.key(.backspace, .{});
    try same("a\u{e9}b", input.text());
    try t.key(.backspace, .{});
    try t.key(.delete, .{});
    try t.key(.delete, .{});
    try same("a", input.text());
    try t.key(.home, .{});
    try t.key(.left, .{});
    try t.key(.backspace, .{});
    try t.key(.end, shift);
    try same("a", input.selected());

    // Also when the system sends text by itself.
    try s.headless.post(window, .{ .text = "\u{fc}" });
    try app.check();
    try same("\u{fc}", input.text());

    // Calls back when the focus leaves, once.
    try expectEqual(0, calls);
    try t.key(.tab, .{});
    try expect(other.widget.isFocused());
    try expectEqual(1, calls);
    try t.key(.tab, shift);
    try same("\u{fc}", input.selected());
    try expectEqual(1, calls);

    input.kind = .secret;
    try t.key(.char('c'), ctrl);
    try same("world", s.headless.clipboards.get(.clipboard).items);
    input.kind = .normal;

    // The mouse: a double click takes the word, and copies it for the middle button.
    try input.setText("one two");
    try s.headless.click(window, 57, 20);
    try s.headless.click(window, 57, 20);
    try app.check();
    try same("one", input.selected());
    try same("one", s.headless.clipboards.get(.primary).items);
}

test "several lines" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const input: *fltk.Input = try .create(&window.group, .init(10, 10, 100, 60), "");
    input.kind = .multiline;
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    const t: Typist = .{ .s = &s, .window = window };
    try t.text("first");
    try t.key(.enter, .{});
    try t.text("ab");
    try t.key(.enter, .{});
    try t.text("third line");
    try testing.expectEqualStrings("first\nab\nthird line", input.text());
    try t.key(.home, .{});
    try expectEqual(9, input.cursor);
    try t.key(.end, .{});
    try t.key(.up, .{});
    try expectEqual(8, input.cursor);
    // Remembers where it was.
    try t.key(.up, .{});
    try expectEqual(5, input.cursor);
    try t.key(.home, ctrl);
    try t.key(.down, shift);
    try testing.expectEqualStrings("first\n", input.selected());
    for ([_]fltk.event.Key{ .page_down, .page_down, .page_up, .page_up, .up, .down }) |k| try t.key(k, .{});

    input.kind = .word_wrap;
    try input.setText("some words that do not fit into one line at all, nor into the few that can be seen at once");
    try app.check();
    try expect(10 < try countDark(window, .init(12, 40, 90, 14)));
    try t.key(.end, .{});
    try expect(5 < input.cursor and input.cursor < 25);
    try t.key(.down, .{});
    try expect(20 < input.cursor);
    try t.key(.end, ctrl);
    try app.check();
    try expect(0 < input.scroll_y);
}

fn countDark(window: *fltk.Window, r: fltk.Rectangle) !u32 {
    var n: u32 = 0;
    for (0..@intCast(r.h)) |y| for (0..@intCast(r.w)) |x| {
        const p = window.surface.at(@intCast(r.x + @as(i32, @intCast(x))), @intCast(r.y + @as(i32, @intCast(y))));
        n += @intFromBool(p & 0xff < 0x60);
    };
    return n;
}

const MenuTest = struct {
    s: Setup,
    window: *fltk.Window,
    menu: *fltk.Menu,
    open: *fltk.Widget,
    wrap: *fltk.Widget,
    deep: *fltk.Widget,

    fn start(m: *MenuTest, look: fltk.Menu.Look) !void {
        try m.s.start();
        m.window = try .create(300, 200, "test");
        m.menu = try .create(look, &m.window.group, .init(0, 0, if (look == .context) 300 else 150, if (look == .context) 200 else 24), "");
        const callback: fltk.Widget.Callback = .{ .function = countCall };
        m.open = try m.menu.add("&File/&Open", .{ .key = .char('o'), .ctrl = true }, callback);
        _ = try m.menu.add("File/&Close", null, null);
        _ = try m.menu.add("&Edit/&Undo", null, null);
        m.wrap = try m.menu.add("Edit/&Wrap", null, callback);
        m.wrap.type = .toggle;
        m.deep = try m.menu.add("Edit/More/&Deep", null, callback);
        calls = 0;
        try m.window.show();
        try m.s.headless.post(m.window, .focus_in);
        try app.check();
    }
    fn end(m: *MenuTest) void {
        m.window.destroy();
        fltk.deinit();
    }
    fn post(m: *MenuTest, incoming: fltk.platform.Incoming) !void {
        try m.s.headless.post(m.window, incoming);
    }
    fn mouse(m: *MenuTest, x: i32, y: i32, down: ?bool) !void {
        const at: fltk.platform.Incoming.Pointer = .{ .x = x, .y = y };
        try m.post(.{ .pointer_move = at });
        if (down) |d| try m.post(.{ .button = .{ .at = at, .button = .left, .down = d, .time_ms = 0 } });
    }
    fn key(m: *MenuTest, k: fltk.event.Key, modifiers: fltk.event.Modifiers) !void {
        try m.post(.{ .key = .{ .key = k, .down = true, .modifiers = modifiers } });
    }
};

test "menu bar" {
    var m: MenuTest = undefined;
    try m.start(.bar);
    defer m.end();
    try expectEqual(2, m.menu.group.children.items.len);
    const file = m.menu.barItem(0);
    const edit = m.menu.barItem(1);
    try expect(edit.x == file.right());
    const inside_edit = edit.x + 10;

    // Hold the button down all the way.
    try m.mouse(file.x + 5, 10, true);
    try m.mouse(inside_edit, 10, null);
    try m.mouse(inside_edit, 24 + 24, false);
    try app.check();
    try expectEqual(1, calls);
    try expect(m.wrap.flags.state);
    try expectEqual(m.wrap, m.menu.current().?);
    // Everything is as before.
    try expectEqual(1, app.windows.items.len);
    try expectEqual(null, app.modal());
    try expect(!m.s.headless.grabbed);

    // One click opens, another chooses.
    try m.s.headless.click(m.window, file.x + 5, 10);
    try m.s.headless.click(m.window, file.x + 10, 24 + 8);
    try app.check();
    try expectEqual(2, calls);
    // Clicking the title twice, or elsewhere, chooses nothing.
    for ([_][2]i32{ .{ file.x + 5, 10 }, .{ 200, 150 } }) |at| {
        try m.s.headless.click(m.window, file.x + 5, 10);
        try m.s.headless.click(m.window, at[0], at[1]);
        try app.check();
        try expectEqual(1, app.windows.items.len);
    }
    try expectEqual(2, calls);

    // Keys: ctrl+O, and alt+E down down down right enter.
    try m.key(.char('o'), ctrl);
    try app.check();
    try expectEqual(3, calls);
    try m.key(.char('e'), .{ .alt = true });
    for ([_]fltk.event.Key{ .down, .down, .down, .right, .enter }) |k| try m.key(k, .{});
    try app.check();
    try expectEqual(4, calls);
    try expectEqual(m.deep, m.menu.current().?);
    // Letters.
    try m.key(.char('e'), .{ .alt = true });
    try m.post(.{ .key = .{ .key = .char('w'), .down = true, .text = "w" } });
    try app.check();
    try expectEqual(5, calls);
    try expect(!m.wrap.flags.state);
    try m.key(.char('f'), .{ .alt = true });
    try m.key(.escape, .{});
    try app.check();
    try expect(m.window.isShown());
}

test "a menu closes when the grab is lost" {
    var m: MenuTest = undefined;
    try m.start(.bar);
    defer m.end();
    try m.key(.char('e'), .{ .alt = true });
    try m.key(.down, .{});
    try m.post(.focus_out);
    try m.post(.grab_lost);
    try app.check();
    try expectEqual(1, app.windows.items.len);
    try expect(!m.s.headless.grabbed);
    try expectEqual(0, calls);
    // Means nothing without a menu.
    try m.post(.grab_lost);
    try app.check();
    try expect(m.window.isShown());
}

test "choice" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 200, "test");
    defer window.destroy();
    const choice: *fltk.Menu = try .create(.choice, &window.group, .init(100, 100, 100, 24), "Pick");
    choice.widget().setCallback(countCall, null);
    for ([_][]const u8{ "One", "Two", "Three" }) |name| _ = try choice.add(name, null, null);
    try expectEqual(0, choice.value().?);
    calls = 0;
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    const t: Typist = .{ .s = &s, .window = window };
    try t.key(.down, .{});
    try expectEqual(1, choice.value().?);
    try expectEqual(1, calls);
    // The current item is over the choice, so the next is below it.
    try s.headless.click(window, 110, 112);
    try s.headless.click(window, 110, 112 + 18);
    try app.check();
    try expectEqual(2, choice.value().?);
    try expectEqual(2, calls);
    try s.headless.click(window, 110, 112);
    try s.headless.post(window, .{ .key = .{ .key = .escape, .down = true } });
    try app.check();
    try expectEqual(2, choice.value().?);
    try expectEqual(2, calls);
}

fn closeAll(w: *fltk.Widget, _: ?*anyopaque) void {
    calls += 1;
    w.topWindow().?.group.clear();
}

test "context menu, and a callback that destroys the menu" {
    var m: MenuTest = undefined;
    try m.start(.context);
    defer m.end();
    m.open.callback.function = closeAll;
    // The left button is for others.
    try m.s.headless.click(m.window, 100, 100);
    try app.check();
    try expectEqual(1, app.windows.items.len);
    const at: fltk.platform.Incoming.Pointer = .{ .x = 100, .y = 100 };
    for ([_]bool{ true, false }) |down| try m.post(.{ .button = .{ .at = at, .button = .right, .down = down, .time_ms = 0 } });
    for ([_]fltk.event.Key{ .down, .right, .enter }) |k| try m.key(k, .{});
    try app.check();
    try expectEqual(1, calls);
    try expectEqual(0, m.window.group.children.items.len);
}

fn destroyData(data: ?*anyopaque) void {
    const w: *fltk.Widget = @ptrCast(@alignCast(data.?));
    w.destroy();
}

test "a menu that disappears while it is open" {
    var m: MenuTest = undefined;
    try m.start(.bar);
    defer m.end();
    try app.addTimeout(0, .{ .function = destroyData, .data = m.menu.widget() });
    try m.key(.char('f'), .{ .alt = true });
    try app.check();
    try expectEqual(1, app.windows.items.len);
    try expectEqual(null, app.modal());
    try expect(!m.s.headless.grabbed);
}

var tall: struct { s: *Setup, window: *fltk.Window, top: i32, last: i32 } = undefined;
fn lookAtTall(_: ?*anyopaque) void {
    tall.top = app.windows.items[0].widget().rect.y;
    tall.s.headless.post(tall.window, .{ .key = .{ .key = .char('z'), .down = true, .text = "z" } }) catch unreachable;
    app.addTimeout(0, .{ .function = lookAgain }) catch unreachable;
}
fn lookAgain(_: ?*anyopaque) void {
    tall.last = app.windows.items[0].widget().rect.bottom();
    // At the top edge of the screen it scrolls back.
    for (0..3) |i| tall.s.headless.post(tall.window, .{ .pointer_move = .{ .x = 20 + @as(i32, @intCast(i)), .y = 0 } }) catch unreachable;
    tall.s.headless.post(tall.window, .{ .key = .{ .key = .enter, .down = true } }) catch unreachable;
}

test "a menu that is taller than the screen scrolls" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    s.headless.screen_rect = .sized(300, 200);
    const window: *fltk.Window = try .create(300, 200, "test");
    defer window.destroy();
    const m: *fltk.Menu = try .create(.button, &window.group, .init(10, 10, 100, 24), "&Menu");
    m.widget().setCallback(countCall, null);
    for (0..30) |_| _ = try m.add("item", null, null);
    // Two of them, so that the letter only selects.
    _ = try m.add("z1", null, null);
    _ = try m.add("z2", null, null);
    calls = 0;
    try window.show();
    try app.check();
    tall = .{ .s = &s, .window = window, .top = -1, .last = -1 };
    try app.addTimeout(0, .{ .function = lookAtTall });
    try s.headless.post(window, .{ .key = .{ .key = .char('m'), .down = true, .text = "m" } });
    try app.check();
    try expectEqual(0, tall.top);
    try expect(200 <= tall.last and tall.last < 240);
    try expectEqual(1, calls);
    try expect(m.value().? < 30);
}

fn mouse(s: *Setup, window: *fltk.Window, x: i32, y: i32, down: bool) !void {
    try s.headless.post(window, .{ .button = .{ .at = .{ .x = x, .y = y }, .button = .left, .down = down, .time_ms = 0 } });
    try app.check();
}
fn moveTo(s: *Setup, window: *fltk.Window, x: i32, y: i32) !void {
    try s.headless.post(window, .{ .pointer_move = .{ .x = x, .y = y } });
    try app.check();
}
fn press(s: *Setup, window: *fltk.Window, key: fltk.event.Key, text: []const u8) !void {
    try s.headless.post(window, .{ .key = .{ .key = key, .down = true, .text = text } });
    try app.check();
}
fn wheel(s: *Setup, window: *fltk.Window, x: i32, y: i32, dy: f32) !void {
    try s.headless.post(window, .{ .wheel = .{ .at = .{ .x = x, .y = y }, .dx = 0, .dy = dy } });
    try app.check();
}

test "check, radio and return buttons" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 200, "test");
    defer window.destroy();
    const g = &window.group;
    const check: *fltk.Button = try .createCheck(g, .init(10, 10, 100, 20), "Check");
    const a: *fltk.Button = try .createRadio(g, .init(10, 40, 100, 20), "A");
    const b: *fltk.Button = try .createRadio(g, .init(10, 60, 100, 20), "B");
    const ok: *fltk.Button = try .createReturn(g, .init(10, 100, 100, 25), "OK");
    ok.widget.setCallback(countCall, null);
    calls = 0;
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    try expectEqual(0xffffff, window.surface.at(20, 20));
    try s.headless.click(window, 90, 20);
    try s.headless.click(window, 20, 50);
    try s.headless.click(window, 20, 70);
    try app.check();
    try expect(check.value() and !a.value() and b.value());
    var black = false;
    for (14..26) |x| black = black or window.surface.at(@intCast(x), 20) == 0;
    try expect(black);
    // There is no default button if the focus wants the key, as for any button.
    try expect(ok.widget.isFocused());
    try press(&s, window, .enter, "\r");
    try expectEqual(1, calls);
    ok.widget.setLabel("&OK");
    try expect(check.widget.takeFocus());
    try press(&s, window, .char('o'), "o");
    try expectEqual(2, calls);
    ok.widget.setLabel("OK");
    // Room for the mark and the label.
    const plain: *fltk.Button = try .create(g, .{}, "OK");
    try expectEqual((try plain.widget.measure()).w + 27, (try ok.widget.measure()).w);
    try expect(14 + 30 < (try check.widget.measure()).w);
}

test "slider: the mouse, keys and the scale" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 200, "test");
    defer window.destroy();
    // The knob has 100 pixels to move.
    const h: *fltk.Slider = try .create(.horizontal, &window.group, .init(10, 10, 112, 20), "");
    const v: *fltk.Slider = try .create(.vertical, &window.group, .init(150, 10, 20, 112), "");
    h.widget.setCallback(countCall, null);
    calls = 0;
    try window.show();
    try s.headless.post(window, .focus_in);
    h.setRange(0, 100, 1);
    v.setRange(0, 100, 1);
    try app.check();
    try expectEqual(0, calls);

    // Holding the knob does not move it, dragging moves it along.
    try mouse(&s, window, 13, 15, true);
    try expectEqual(0, h.value());
    try moveTo(&s, window, 43, 15);
    try expectEqual(30, h.value());
    try expectEqual(1, calls);
    try moveTo(&s, window, 500, 15);
    try expectEqual(100, h.value());
    try moveTo(&s, window, -500, 15);
    try expectEqual(0, h.value());
    try mouse(&s, window, -500, 15, false);
    // Beside the knob it comes to the mouse.
    try mouse(&s, window, 66, 15, true);
    try expectEqual(50, h.value());
    try mouse(&s, window, 66, 15, false);
    // At the top is the maximum.
    try mouse(&s, window, 160, 16, true);
    try expectEqual(100, v.value());
    try mouse(&s, window, 160, 16, false);

    h.widget.when = .{ .release = true };
    calls = 0;
    try mouse(&s, window, 100, 15, true);
    try expectEqual(0, calls);
    try mouse(&s, window, 100, 15, false);
    try expectEqual(1, calls);

    h.widget.when = .{ .changed = true };
    h.setValue(50);
    try expect(h.widget.takeFocus());
    try press(&s, window, .right, "");
    try expectEqual(51, h.value());
    try press(&s, window, .home, "");
    try expectEqual(0, h.value());
    h.setRange(100, 0, 1);
    try press(&s, window, .right, "");
    try expectEqual(0, h.value()); // To the right are smaller values now.
    try press(&s, window, .left, "");
    try expectEqual(1, h.value());

    // Every kind of scale can go to every place and back.
    const ranges = [_][2]f64{ .{ 0, 1 }, .{ 1, 1000 }, .{ -5, 5 }, .{ -10, -1 }, .{ 1, 0 }, .{ -3, 0 }, .{ 2, 2 } };
    for (ranges) |range| for ([_]bool{ false, true }) |logarithmic| for ([_]*fltk.Slider{ h, v }) |slider| {
        slider.setRange(range[0], range[1], 0);
        slider.logarithmic = logarithmic;
        slider.ticks = .{ .above = true, .below = true };
        slider.setValue(range[0]);
        const start = if (slider == h) fltk.Rectangle.init(10, 15, 0, 0) else fltk.Rectangle.init(160, 10, 0, 0);
        var before: ?f64 = null;
        for (0..11) |i| {
            const d: i32 = @intCast(i * 10 + 6);
            const x = if (slider == h) start.x + d else start.x;
            const y = if (slider == h) start.y else start.y + d;
            try mouse(&s, window, x, y, true);
            const now = slider.value();
            try expect(@min(range[0], range[1]) <= now and now <= @max(range[0], range[1]));
            // As far along as the mouse, to a pixel.
            if (range[0] != range[1]) try expect(@abs(slider.position(now, 112) - (d - 6)) <= 1);
            if (before) |b| try expect(b != now or range[0] == range[1]);
            before = now;
            try mouse(&s, window, x, y, false);
        }
    };
}

test "a callback at the release may destroy a slider" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 200, "test");
    defer window.destroy();
    calls = 0;
    const slider: *fltk.Slider = try .create(.horizontal, &window.group, .init(10, 10, 112, 20), "");
    slider.widget.setCallback(destroyIt, null);
    const bar: *fltk.Scrollbar = try .create(.vertical, &window.group, .init(150, 0, 15, 200));
    bar.set(0, 10, 100);
    bar.slider.widget.setCallback(destroyIt, null);
    const number: *fltk.ValueInput = try .create(&window.group, .init(10, 100, 100, 24), "");
    number.group.widget.setCallback(destroyIt, null);
    for ([_]*fltk.Widget{ &slider.widget, &bar.slider.widget, &number.group.widget }) |w| w.when = .{ .release = true };
    try window.show();
    for ([_][2]i32{ .{ 90, 20 }, .{ 157, 195 }, .{ 105, 104 } }) |at| {
        try s.headless.click(window, at[0], at[1]);
        try app.check();
    }
    try expectEqual(3, calls);
    try expectEqual(0, window.group.children.items.len);
}

test "scrollbar" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(100, 200, "test");
    defer window.destroy();
    const bar: *fltk.Scrollbar = try .create(.vertical, &window.group, .init(0, 0, 15, 200));
    bar.slider.widget.setCallback(countCall, null);
    bar.slider.number.line_size = 10;
    bar.set(0, 200, 1000);
    calls = 0;
    try window.show();
    try app.check();
    try expectEqual(34, bar.slider.knob);
    try s.headless.click(window, 7, 195);
    try app.check();
    try expectEqual(10, bar.value());
    try expectEqual(1, calls);
    try s.headless.click(window, 7, 180); // Below the knob, a page.
    try app.check();
    try expectEqual(200, bar.value());
    try s.headless.click(window, 7, 5);
    try app.check();
    try expectEqual(190, bar.value());
    try wheel(&s, window, 7, 100, 1);
    try expectEqual(220, bar.value());
    try wheel(&s, window, 7, 100, -100);
    try expectEqual(30, bar.value()); // At most a page.

    // Holding an arrow goes on, until the mouse leaves it.
    bar.set(0, 200, 1000);
    try moveTo(&s, window, 7, 195);
    try mouse(&s, window, 7, 195, true);
    const w = &bar.slider.widget;
    try expectEqual(10, bar.value());
    _ = w.handle(.timeout);
    try expectEqual(20, bar.value());
    try moveTo(&s, window, 7, 100);
    _ = w.handle(.timeout);
    try expectEqual(20, bar.value());
    try mouse(&s, window, 7, 100, false);
    // A knob can be dragged to the end.
    try mouse(&s, window, 7, 25, true);
    try moveTo(&s, window, 7, 400);
    try expectEqual(800, bar.value());
    try mouse(&s, window, 7, 400, false);
    // Something that fits.
    bar.set(0, 200, 50);
    try expectEqual(170, bar.slider.knob);
    try s.headless.click(window, 7, 195);
    try app.check();
    try expectEqual(0, bar.value());
}

test "a number that is typed or changed with the buttons" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const n: *fltk.ValueInput = try .create(&window.group, .init(50, 10, 100, 24), "N:");
    const w = &n.group.widget;
    w.setCallback(countCall, null);
    try n.setRange(0, 10, 0.5);
    calls = 0;
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    try std.testing.expectEqualStrings("0.0", n.input.text());
    try expect(n.input.widget.isFocused());

    n.input.select(0, 99);
    for ("2x.5") |c| try press(&s, window, .char(c), &.{c});
    try std.testing.expectEqualStrings("2.5", n.input.text()); // Not the x.
    try expectEqual(2.5, n.value());
    try expectEqual(2, calls); // "2." is the same as "2".
    try press(&s, window, .up, "");
    try expectEqual(3, n.value());
    try std.testing.expectEqualStrings("3.0", n.input.text());
    try s.headless.click(window, 145, 14);
    try app.check();
    try expectEqual(3.5, n.value());
    try s.headless.click(window, 145, 30);
    try s.headless.click(window, 145, 30);
    try app.check();
    try expectEqual(2.5, n.value());
    // Typing may leave the range, the buttons may not.
    n.input.select(0, 99);
    for ("9.8") |c| try press(&s, window, .char(c), &.{c});
    try press(&s, window, .up, "");
    try expectEqual(10, n.value());

    // Only when done.
    w.when = .{ .release = true };
    const other: *fltk.Input = try .create(&window.group, .init(50, 50, 100, 24), "");
    calls = 0;
    n.input.select(0, 99);
    for ("42") |c| try press(&s, window, .char(c), &.{c});
    try expectEqual(0, calls);
    try expect(other.widget.takeFocus());
    try app.check();
    try expectEqual(1, calls);
    try expectEqual(42, n.value());
    w.when = .{ .enter_key = true };
    try expect(n.input.widget.takeFocus());
    n.input.select(0, 99);
    try press(&s, window, .char('5'), "5");
    try expectEqual(1, calls);
    try press(&s, window, .enter, "\r");
    try expectEqual(2, calls);
    try expect(other.widget.takeFocus());
    try app.check();
    try expectEqual(2, calls);
    try n.setValue(42);
    // Without the focus the wheel does nothing.
    try wheel(&s, window, 70, 20, 1);
    try expectEqual(42, n.value());
    // Buttons begin from text that did not call back yet.
    try expect(n.input.widget.takeFocus());
    try n.setRange(0, 100, 1);
    n.input.select(0, 99);
    try press(&s, window, .char('7'), "7");
    try s.headless.click(window, 145, 14);
    try app.check();
    try expectEqual(8, n.value());
}

test "scroll group" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const scroll: *fltk.ScrollGroup = try .create(&window.group, .init(0, 0, 200, 100), "");
    const top: *fltk.Button = try .create(scroll.content, .init(0, 0, 50, 20), "top");
    const low: *fltk.Button = try .create(scroll.content, .init(0, 280, 50, 20), "low");
    top.widget.setCallback(countCall, null);
    calls = 0;
    try window.show();
    try app.check();
    const down = &scroll.area.vertical_bar.slider.widget;
    const across = &scroll.area.horizontal_bar.slider.widget;
    try expect(down.visible() and !across.visible());
    try expect(down.rect.eql(.init(185, 0, 15, 100)));
    try s.headless.click(window, 10, 10);
    try app.check();
    try expectEqual(1, calls);

    try wheel(&s, window, 100, 50, 1);
    try expectEqual(48, scroll.area.y);
    try expectEqual(-48, scroll.content.widget.rect.y);
    // It is out of sight.
    try s.headless.click(window, 10, 10);
    try app.check();
    try expectEqual(1, calls);
    try scroll.reveal(&low.widget);
    try app.check();
    try expectEqual(200, scroll.area.y);
    try expectEqual(200, scroll.area.vertical_bar.value());
    const corner = window.surface.at(0, 80);
    try expect(corner != window.surface.at(100, 90));
    try wheel(&s, window, 100, 50, 1);
    try expectEqual(200, scroll.area.y);

    // The other bar is needed when it takes away room.
    low.widget.resize(.init(0, 280, 190, 20));
    scroll.content.forgetSizes();
    try app.check();
    try expect(across.visible());
    try expect(scroll.area.view.eql(.init(0, 0, 185, 85)));
    // Then neither.
    low.widget.hide();
    try app.check();
    try expect(!down.visible() and !across.visible());
    try expectEqual(0, scroll.area.y);
    try expect(scroll.area.view.eql(.init(0, 0, 200, 100)));
}

test "scroll group with a layout" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const scroll: *fltk.ScrollGroup = try .create(&window.group, .{}, "");
    scroll.area.horizontal = .never;
    var cells: [40]fltk.layout.Cell = undefined;
    for (&cells) |*c| c.* = .{ .layout = .{ .widget = &(try fltk.Button.create(scroll.content, .{}, "Button")).widget }, .grows = false };
    try scroll.content.setLayout(fltk.layout.column(&cells), .{});
    try window.group.setLayout(fltk.layout.column(&.{fltk.layout.grow(scroll)}), .{ .border = 0 });
    try window.show();
    try app.check();
    // Not as high as everything in it.
    try expectEqual(150, window.widget().rect.h);
    const first = scroll.content.children.items[0];
    const wide = first.rect.w;
    try expectEqual(scroll.area.view.w - 10, wide);
    try s.headless.post(window, .{ .rect = .init(0, 0, window.widget().rect.w + 60, 150) });
    try app.check();
    try expectEqual(wide + 60, first.rect.w);
}

test "progress bar" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(120, 40, "test");
    defer window.destroy();
    const p: *fltk.ProgressBar = try .create(.horizontal, &window.group, .init(0, 0, 104, 20), "");
    p.shows_percent = false;
    try window.show();
    p.setValue(50);
    try app.check();
    const blue = fltk.Color.blue.pixel();
    try expectEqual(blue, window.surface.at(51, 10));
    try expectEqual(0xffffff, window.surface.at(53, 10));
    p.setValue(500);
    try app.check();
    try expectEqual(1, p.done());
}

test "layout: every kind of widget gets the size it measures" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    testing.allocator.free(try checkEveryWidget(null));
}

/// Returns the pixels. A theme is used while the window is open, and taken away again if `stays` is false.
fn checkEveryWidget(change: ?struct { theme: *fltk.Theme, stays: bool }) ![]u32 {
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const g = &window.group;
    const down: *fltk.Scrollbar = try .create(.vertical, g, .{});
    const across: *fltk.Scrollbar = try .create(.horizontal, g, .{});
    const slider: *fltk.Slider = try .create(.horizontal, g, .{}, "");
    const upright: *fltk.Slider = try .create(.vertical, g, .{}, "");
    const bar: *fltk.ProgressBar = try .create(.horizontal, g, .{}, "");
    const number: *fltk.ValueInput = try .create(g, .{}, "");
    const scroll: *fltk.ScrollGroup = try .create(g, .{}, "");
    _ = try fltk.Button.create(scroll.content, .init(0, 0, 80, 500), "tall");
    const check: *fltk.Button = try .createCheck(g, .{}, "Check");
    const radio: *fltk.Button = try .createRadio(g, .{}, "Radio");
    const ok: *fltk.Button = try .createReturn(g, .{}, "OK");
    const combo: *fltk.ComboBox = try .create(g, .{}, "");
    try combo.add("something long to choose from the list");
    const around: *fltk.PackedGroup = try .create(g, .{});
    try around.pack(.left, try fltk.Button.create(&around.group, .{}, "Left"));
    try around.fill(try fltk.Input.create(&around.group, .{}, "Name:"));
    const closing: *fltk.BarGroup = try .create(g, .init(0, 0, 90, 30), "Bar");
    const status: *fltk.StatusBar = try .create(g, .{});
    const shown: *fltk.TextDisplay = try .create(g, .{}, "");
    shown.rows = 4;
    const edited: *fltk.TextDisplay = try .createEditor(g, .{}, "");
    edited.rows = 4;
    edited.showLineNumbers(true);
    const dial: *fltk.Dial = try .create(.knob, g, .{}, "Dial");
    const roller: *fltk.ThumbWheel = try .create(.vertical, g, .{}, "");
    const flat_roller: *fltk.ThumbWheel = try .create(.horizontal, g, .{}, "");
    const plain_number: *fltk.ValueOutput = try .create(g, .{}, "Number:");
    const both: *fltk.ValueSlider = try .create(.horizontal, g, .{}, "Both:");
    const both_upright: *fltk.ValueSlider = try .create(.vertical, g, .{}, "");
    const clock: *fltk.Clock = try .create(g, .{}, "");
    const gpu: *fltk.GpuView = try .create(g, .{}, "Nothing");
    const picture: *fltk.Picture = try .create(g, .{});
    try picture.setBytes(@embedFile("testdata/moving.gif"));
    // This compares what it draws at different times.
    picture.pause();
    const light: *fltk.Button = try .createLight(g, .{}, "Light");
    const flat: *fltk.Button = try .createHighlight(g, .{}, "Flat");
    const again: *fltk.Button = try .createRepeat(g, .{}, "Again");
    const cycle: *fltk.Menu = try .create(.cycle, g, .{}, "Cycle:");
    _ = try cycle.add("something", null, null);
    const wizard: *fltk.WizardGroup = try .create(g, .{});
    _ = try fltk.Button.create(&wizard.group, .{}, "Page");
    const digits: *fltk.Input = try .createNumeric(g, .{}, "Digits:");
    const file: *fltk.FileInput = try .create(g, .{}, "File:");
    const terminal: *fltk.AnsiWidget = try .create(g, .{}, "");
    terminal.rows = 3;
    const help: *fltk.HelpView = try .create(g, .{}, "");
    help.rows = 4;
    const colors: *fltk.ColorMap = try .create(g, .{}, "");
    const table: *fltk.Table = try .create(g, .{}, "");
    try table.setColumns(&.{ .{ .label = "One", .width = 50 }, .{ .label = "Two", .width = 60 } });
    table.rows = 3;
    var orders: Orders = .{};
    defer orders.list.deinit(testing.allocator);
    try orders.start(g, .{}, 5);
    orders.table.rows = 2;
    const belongs: *fltk.Label = try .create(g, "Belongs to it", &check.widget);
    const leads: *fltk.Label = try .createLeading(g, "In front:", &check.widget);
    const cells = [_]fltk.layout.Cell{
        fixed(colors),
        fixed(table),
        fixed(orders.table),
        fixed(belongs),
        fixed(leads),
        fixed(help),
        fixed(digits),
        fixed(file),
        fixed(terminal),
        fixed(dial),
        fixed(roller),
        fixed(flat_roller),
        fixed(plain_number),
        fixed(both),
        fixed(both_upright),
        fixed(clock),
        fixed(gpu),
        fixed(picture),
        fixed(light),
        fixed(flat),
        fixed(again),
        fixed(cycle),
        fixed(wizard),
        fixed(shown),
        fixed(edited),
        fixed(combo),
        fixed(around),
        fixed(closing),
        fixed(status),
        fixed(down),
        fixed(across),
        fixed(slider),
        fixed(upright),
        fixed(bar),
        fixed(number),
        fixed(scroll),
        fixed(check),
        fixed(radio),
        fixed(ok),
    };
    try g.setLayout(fltk.layout.column(&cells), .{});
    try window.show();
    // Without a cursor that blinks.
    _ = ok.widget.takeFocus();
    try app.check();
    if (change) |c| {
        c.theme.apply();
        try app.check();
        if (!c.stays) {
            c.theme.remove();
            try app.check();
        }
        // It does not become smaller by itself.
        const least = try window.widget().measure();
        window.widget().resize(.sized(least.w, least.h));
        try app.check();
    }
    var y: i32 = 5;
    for (cells) |cell| {
        const w = cell.layout.widget;
        const size = try w.measure();
        try expect(0 < size.w and 0 < size.h);
        try expectEqual(y, w.rect.y);
        try expectEqual(size.h, w.rect.h);
        try expect(size.w <= w.rect.w);
        y += size.h + 5 + (try w.labelMargins()).bottom;
    }
    try expectEqual(y, window.widget().rect.h);
    try expectEqual(fltk.Scrollbar.thickness, (try across.slider.widget.measure()).h);
    // It shows what time it is.
    const row: usize = @intCast(window.surface.width);
    const top: usize = @intCast(clock.widget.rect.y);
    @memset(window.surface.pixels[top * row ..][0 .. row * @as(usize, @intCast(clock.widget.rect.h))], 0);
    return testing.allocator.dupe(u32, window.surface.pixels);
}

const Scene = struct {
    drawn: u32 = 0,
    closed: u32 = 0,
    pushed: u32 = 0,
    last: ?fltk.GpuView.Target = null,
    fails: bool = false,
    /// So often it has to try again.
    retries: u32 = 0,
    /// It must still be there when close() is called.
    headless: *fltk.Headless,

    fn draw(context: *anyopaque, view: *fltk.GpuView, target: fltk.GpuView.Target) app.Error!void {
        const s: *Scene = @ptrCast(@alignCast(context));
        if (0 < s.retries) {
            s.retries -= 1;
            try view.redrawAfter(0.001);
        }
        s.drawn += 1;
        s.last = target;
        if (s.fails) return error.BackendFailed;
    }
    fn close(context: *anyopaque, _: *fltk.GpuView) void {
        const s: *Scene = @ptrCast(@alignCast(context));
        s.closed += 1;
        std.debug.assert(0 < s.headless.gpu_open);
    }
    fn handle(context: *anyopaque, _: *fltk.GpuView, e: fltk.event.Event) bool {
        const s: *Scene = @ptrCast(@alignCast(context));
        if (e != .push) return false;
        s.pushed += 1;
        return true;
    }
    fn program(s: *Scene) fltk.GpuView.Program {
        return .{ .context = s, .draw = draw, .close = close, .handle = handle };
    }
};

test "a view whose picture comes from the graphics card" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    s.headless.gpu = .textures;
    s.headless.gpu_color = 0x123456;
    const window: *fltk.Window = try .create(200, 200, "test");
    defer window.destroy();
    const scroll: *fltk.ScrollGroup = try .create(&window.group, .init(0, 0, 100, 100), "");
    const v: *fltk.GpuView = try .create(scroll.content, .init(0, 0, 60, 150), "");
    var scene: Scene = .{ .headless = &s.headless };
    v.setProgram(scene.program());
    try window.show();
    try app.check();
    try expectEqual(1, scene.drawn);
    try expectEqual(60, scene.last.?.width);
    try expectEqual(150, scene.last.?.height);
    try expectEqual(0x123456, window.surface.at(30, 50));
    // What is beside it stays as it is, and scrolling does not draw the picture again.
    try expect(window.surface.at(30, 150) != 0x123456);
    scroll.area.scrollTo(0, 40);
    try app.check();
    try expectEqual(1, scene.drawn);
    try expectEqual(0x123456, window.surface.at(30, 95));
    s.headless.gpu_color = 0x654321;
    v.redraw();
    try app.check();
    try expectEqual(2, scene.drawn);
    try expectEqual(0x654321, window.surface.at(30, 50));
    try mouse(&s, window, 30, 50, true);
    try mouse(&s, window, 30, 50, false);
    try expectEqual(1, scene.pushed);
    // Only the size of the picture changes, so the program keeps what it has.
    v.widget.resize(.init(0, 0, 50, 150));
    try app.check();
    try expectEqual(3, scene.drawn);
    try expectEqual(50, scene.last.?.width);
    try expectEqual(0, scene.closed);
    try expectEqual(1, s.headless.gpu_open);
    // More pixels.
    s.headless.scale = 2;
    window.widget().redraw();
    try app.check();
    try expectEqual(100, scene.last.?.width);
    try expectEqual(0x654321, window.surface.at(60, 100));
    // One to one, not made larger.
    try expectEqual(2, v.opened.?.on.texture.pixels.scale);
    // By itself, while it is seen.
    v.every = 0.01;
    v.redraw();
    const before = scene.drawn;
    for (0..200) |_| {
        if (before + 3 <= scene.drawn) break;
        try app.wait(0.02);
    } else return error.TestUnexpectedResult;
    // Once more a bit later, without "every" or before that time is over.
    for ([_]?f64{ null, 1000 }) |every| {
        v.every = every;
        scene.retries = 2;
        const drawn = scene.drawn;
        v.redraw();
        for (0..200) |_| {
            if (drawn + 3 <= scene.drawn) break;
            try app.wait(0.02);
        } else return error.TestUnexpectedResult;
        try app.wait(0.02);
        try app.check();
        try expectEqual(drawn + 3, scene.drawn);
    }
    v.every = 0.01;
    v.redraw();
    try app.check();
    v.every = null;
    v.widget.hide();
    try app.check();
    const hidden = scene.drawn;
    try app.wait(0.03);
    try app.check();
    try expectEqual(hidden, scene.drawn);
    v.widget.show();
    // With the window the graphics card is given back, and comes again.
    window.hide();
    try expectEqual(1, scene.closed);
    try expectEqual(0, s.headless.gpu_open);
    try window.show();
    try app.check();
    try expectEqual(1, s.headless.gpu_open);
    try expect(hidden < scene.drawn);
    // The program's own mistakes come out of wait().
    scene.fails = true;
    v.redraw();
    try testing.expectError(error.BackendFailed, app.check());
    v.widget.destroy();
    try expectEqual(2, scene.closed);
    try expectEqual(0, s.headless.gpu_open);
}

test "a view with a window of its own" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    s.headless.gpu = .windows;
    const window: *fltk.Window = try .create(200, 200, "test");
    defer window.destroy();
    const tabs: *fltk.TabGroup = try .create(&window.group, .init(10, 0, 180, 190));
    const page: *fltk.Group = try .create(&tabs.group, .init(0, 30, 180, 160), "One");
    const other: *fltk.Group = try .create(&tabs.group, .init(0, 30, 180, 160), "Two");
    const scroll: *fltk.ScrollGroup = try .create(page, .init(20, 10, 100, 100), "");
    const v: *fltk.GpuView = try .create(scroll.content, .init(5, 0, 60, 150), "");
    var scene: Scene = .{ .headless = &s.headless };
    v.setProgram(scene.program());
    try window.show();
    try app.check();
    const h = &s.headless;
    const top = page.widget.rect.y + 10 + scroll.area.view.y;
    const left = 10 + page.widget.rect.x + 20 + scroll.area.view.x + 5;
    try expectEqual(fltk.Rectangle.init(left, top, 60, 150), h.gpu_whole);
    try expectEqual(fltk.Rectangle.init(left, top, 60, scroll.area.view.h), h.gpu_seen);
    try expectEqual(1, scene.drawn);
    // It is cut off at the top. The system still has what was drawn, or asks for it.
    scroll.area.scrollTo(0, 40);
    try app.check();
    try expectEqual(top - 40, h.gpu_whole.y);
    try expectEqual(top, h.gpu_seen.y);
    try expectEqual(1, scene.drawn);
    v.widget.resize(.init(5, 0, 50, 150));
    try app.check();
    try expectEqual(2, scene.drawn);
    try expectEqual(50, scene.last.?.width);
    // Not over the scrollbar.
    v.widget.resize(.init(5, 0, 300, 150));
    try app.check();
    try expect(scroll.area.view.w < 100);
    try expectEqual(scroll.area.view.w - 5, h.gpu_seen.w);
    try expectEqual(300, h.gpu_whole.w);
    try expectEqual(3, scene.drawn);
    // Hidden with its page, but the program keeps it.
    tabs.setCurrent(&other.widget);
    try app.check();
    try expect(!page.widget.visible() and other.widget.visible());
    try expect(h.gpu_seen.isEmpty());
    v.redraw();
    try app.check();
    try expectEqual(3, scene.drawn);
    try expectEqual(0, scene.closed);
    // Also closed with the window if it cannot be seen.
    window.hide();
    try expectEqual(1, scene.closed);
    try expectEqual(0, h.gpu_open);
    try window.show();
    try app.check();
    try expectEqual(0, h.gpu_open);
    tabs.setCurrent(&page.widget);
    try app.check();
    try expectEqual(1, h.gpu_open);
    try expectEqual(4, scene.drawn);
    // Taken out without being destroyed.
    scroll.content.remove(&v.widget);
    window.widget().redraw();
    try app.check();
    try expectEqual(2, scene.closed);
    try expectEqual(0, h.gpu_open);
    v.widget.destroy();
}

test "a view without a graphics card shows its label" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const v: *fltk.GpuView = try .create(&window.group, .init(0, 0, 200, 100), "Nothing");
    var scene: Scene = .{ .headless = &s.headless };
    v.setProgram(scene.program());
    try window.show();
    try app.check();
    try expect(v.is_unavailable);
    try expectEqual(0, scene.drawn + scene.closed);
    // White on black, with smooth edges.
    var lightest: u32 = 0;
    for (window.surface.pixels) |p| lightest = @max(lightest, p & 0xff);
    try expect(150 < lightest);
    // As large as it says, with the box.
    v.natural = .{ .w = 90, .h = 70 };
    const size = try v.widget.measure();
    try expectEqual(90, size.w);
    try expectEqual(70, size.h);
    // Tried again for another program.
    s.headless.gpu = .textures;
    v.setProgram(scene.program());
    try app.check();
    try expectEqual(1, scene.drawn);
}

test "a smooth wheel gets as far as one with steps" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 100, "test");
    defer window.destroy();
    const scroll: *fltk.ScrollGroup = try .create(&window.group, .init(0, 0, 100, 100), "");
    _ = try fltk.Button.create(scroll.content, .init(0, 0, 50, 1000), "");
    const bar: *fltk.Scrollbar = try .create(.vertical, &window.group, .init(100, 0, 15, 100));
    bar.set(0, 100, 1000);
    const slider: *fltk.Slider = try .create(.horizontal, &window.group, .init(150, 0, 100, 20), "");
    slider.setRange(0, 100, 1);
    slider.setValue(50);
    try window.show();
    try app.check();
    // Exact in binary, so that the sums are, too.
    for ([_]f32{ 0.03125, -0.03125 }, [_]i32{ 96, 0 }, [_]f64{ 6, 0 }, [_]f64{ 48, 50 }) |by, y, first, value| {
        for (0..64) |_| {
            try wheel(&s, window, 50, 50, by);
            try wheel(&s, window, 107, 50, by);
            try wheel(&s, window, 200, 10, by);
        }
        try expectEqual(y, scroll.area.y);
        try expectEqual(first, bar.value());
        try expectEqual(value, slider.value());
    }
}

test "typing a number and then using its buttons calls back once" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const n: *fltk.ValueInput = try .create(&window.group, .init(50, 10, 100, 24), "");
    const other: *fltk.Input = try .create(&window.group, .init(50, 50, 100, 24), "");
    n.group.widget.setCallback(countCall, null);
    n.group.widget.when = .{ .release = true };
    try n.setRange(0, 100, 1);
    calls = 0;
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    n.input.select(0, 99);
    try press(&s, window, .char('7'), "7");
    try s.headless.click(window, 145, 14);
    try app.check();
    try expect(other.widget.takeFocus());
    try app.check();
    try expectEqual(8, n.value());
    try expectEqual(1, calls);
}

fn hold(s: *Setup, window: *fltk.Window, key: fltk.event.Key, modifiers: fltk.event.Modifiers) !void {
    try s.headless.post(window, .{ .key = .{ .key = key, .down = true, .modifiers = modifiers, .text = "" } });
    try app.check();
}

/// A click that is no double click, whatever came before it.
fn single(s: *Setup, window: *fltk.Window, x: i32, y: i32, modifiers: fltk.event.Modifiers) !void {
    try moveTo(s, window, 0, 0);
    app.current.is_click = false;
    for ([_]bool{ true, false }) |down| try s.headless.post(window, .{ .button = .{
        .at = .{ .x = x, .y = y, .modifiers = modifiers },
        .button = .left,
        .down = down,
        .time_ms = 0,
    } });
    try app.check();
}

fn currentLabel(b: *fltk.Browser) ![]const u8 {
    return if (try b.currentItem()) |w| w.label else "";
}

const expectText = std.testing.expectEqualStrings;
const expectEqualSlices = std.testing.expectEqualSlices;

test "a tree in a browser" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 124, "test");
    defer window.destroy();
    const b: *fltk.Browser = try .create(&window.group, .init(0, 0, 200, 124), "");
    b.row_height = 20;
    b.group.widget.setCallback(countCall, null);
    for ([_][]const u8{ "a/1", "a/2/x", "a/2/y", "b", "c", "d", "e", "f", "g" }) |path| _ = try b.add(path);
    calls = 0;
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    try expectEqual(7 * 20, b.extent.h);
    try expect(b.area.vertical_bar.slider.widget.visible());

    // The box of "a" is before it, in the first row.
    try s.headless.click(window, 2 + 6, 2 + 9);
    try app.check();
    try expectEqual(9 * 20, b.extent.h);
    try expectEqual(.opened, b.reason);
    try expectEqualSlices(u32, &.{0}, b.toggled.path());
    try expectEqual(null, b.current); // It did not select the row.
    try expectEqual(1, calls);
    try single(&s, window, 100, 12, .{});
    try expectText("a", try currentLabel(b));
    try expectEqual(.selected, b.reason);
    try single(&s, window, 100, 52, .{});
    try expectText("2", try currentLabel(b));
    calls = 0;
    try press(&s, window, .right, "");
    try expectEqual(1, calls);
    try press(&s, window, .right, "");
    try press(&s, window, .down, "");
    try expectText("y", try currentLabel(b));
    try press(&s, window, .down, "");
    try expectText("b", try currentLabel(b));
    // It scrolled that far.
    try expectEqual(5 * 20 + 20 - 120, b.area.y);
    try press(&s, window, .down, "");
    try expectEqual(20, b.area.y);
    try press(&s, window, .end, "");
    try expectText("g", try currentLabel(b));
    try press(&s, window, .page_up, "");
    try expectText("b", try currentLabel(b));
    try press(&s, window, .home, "");
    try expectText("a", try currentLabel(b));
    try press(&s, window, .up, "");
    try expectText("a", try currentLabel(b));

    // A program can go to a hidden row.
    const y = b.items.children.items[0].asGroup().?.children.items[1].asGroup().?.children.items[1];
    const mark = b.find(y).?;
    try expect(try b.setOpen(.init(&.{0}), false));
    try expect(try b.selectOnly(mark));
    try b.reveal(mark);
    try app.check();
    try expectText("y", try currentLabel(b));
    try press(&s, window, .left, "");
    try expectText("2", try currentLabel(b));
    // Closing takes the focus out.
    try b.reveal(mark);
    _ = try b.selectOnly(mark);
    _ = try b.setOpen(.init(&.{0}), false);
    try app.check();
    try expectText("a", try currentLabel(b));

    // Rows may change at any time.
    b.items.children.items[0].destroy();
    b.items.children.items[1].hide();
    try app.check();
    try expectEqual(5 * 20, b.extent.h);
    try expect(!b.area.vertical_bar.slider.widget.visible());
    b.items.clear();
    try app.check();
    try expectEqual(null, try b.currentItem());
    try press(&s, window, .down, "");
    try single(&s, window, 50, 50, .{});
}

test "double clicks in a browser, and callbacks at the release" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 124, "test");
    defer window.destroy();
    const b: *fltk.Browser = try .create(&window.group, .init(0, 0, 200, 124), "");
    b.row_height = 20;
    for ([_][]const u8{ "a", "b", "c" }) |path| _ = try b.add(path);
    b.group.widget.setCallback(countCall, null);
    calls = 0;
    try window.show();
    try app.check();
    try single(&s, window, 100, 30, .{});
    try expectEqual(1, calls);
    try s.headless.click(window, 100, 30);
    try app.check();
    try expectEqual(2, calls);
    try expectEqual(.activated, b.reason);
    b.group.widget.when = .{ .release = true };
    try mouse(&s, window, 100, 50, true);
    try moveTo(&s, window, 100, 10);
    try expectText("a", try currentLabel(b));
    try expectEqual(2, calls);
    try mouse(&s, window, 100, 10, false);
    try expectEqual(3, calls);
    // Below the last one.
    try single(&s, window, 100, 100, .{});
    try expectEqual(4, calls);
    try expectEqual(null, b.current);
    b.group.widget.setCallback(destroyIt, null);
    try single(&s, window, 100, 30, .{});
    try expectEqual(0, window.group.children.items.len);
}

test "selecting several rows" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 204, "test");
    defer window.destroy();
    const b: *fltk.Browser = try .create(&window.group, .init(0, 0, 200, 204), "");
    b.row_height = 20;
    b.multiple = true;
    for (0..9) |_| _ = try b.add("row");
    b.group.widget.setCallback(countCall, null);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    const check = struct {
        fn check(browser: *fltk.Browser, wanted: []const u8) !void {
            var got: [9]u8 = undefined;
            for (browser.items.children.items, &got) |w, *c| c.* = if (w.flags.selected) 'x' else '.';
            try expectText(wanted, &got);
        }
    }.check;
    try single(&s, window, 100, 30, .{});
    try check(b, ".x.......");
    try single(&s, window, 100, 90, .{ .shift = true });
    try check(b, ".xxxx....");
    try single(&s, window, 100, 50, .{ .ctrl = true });
    try check(b, ".x.xx....");
    calls = 0;
    try single(&s, window, 100, 10, .{});
    try check(b, "x........");
    try expectEqual(1, calls); // Once, not for each row.
    try hold(&s, window, .down, .{ .shift = true });
    try hold(&s, window, .down, .{ .ctrl = true });
    try check(b, "xx.......");
    try press(&s, window, .space, " ");
    try check(b, "xxx......");
    try hold(&s, window, .char('a'), .{ .ctrl = true });
    try check(b, "xxxxxxxxx");
    try hold(&s, window, .char('a'), .{ .ctrl = true, .shift = true });
    try check(b, ".........");
    // Dragging, also back up.
    try mouse(&s, window, 100, 70, true);
    try moveTo(&s, window, 100, 110);
    try mouse(&s, window, 100, 110, false);
    try check(b, "...xxx...");
}

const Endless = struct {
    item: *fltk.Widget,
    asked: usize = 0,
    counted: usize = 0,
    selected: ?u32 = null,

    const count = 50_000_000;
    fn children(context: *anyopaque, path: []const u32) ?usize {
        const e: *Endless = @ptrCast(@alignCast(context));
        e.counted += 1;
        return if (path.len == 0) count else null;
    }
    fn get(context: *anyopaque, path: []const u32) error{OutOfMemory}!*fltk.Widget {
        const e: *Endless = @ptrCast(@alignCast(context));
        e.asked += 1;
        e.item.flags.selected = e.selected == path[0];
        return e.item;
    }
    fn flagsChanged(context: *anyopaque, path: []const u32, w: *fltk.Widget) void {
        const e: *Endless = @ptrCast(@alignCast(context));
        e.selected = if (w.flags.selected) path[0] else null;
    }
    fn deselectAll(context: *anyopaque) bool {
        const e: *Endless = @ptrCast(@alignCast(context));
        defer e.selected = null;
        return e.selected != null;
    }
};

test "a browser only asks for rows that can be seen" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 204, "test");
    defer window.destroy();
    const stamp: *fltk.Item = try .create(&window.group, "row", null);
    defer stamp.widget.destroy();
    window.group.remove(&stamp.widget);
    var rows: Endless = .{ .item = &stamp.widget };
    const b: *fltk.Browser = try .create(&window.group, .init(0, 0, 200, 204), "");
    b.source = .{ .context = &rows, .flat = true, .vtable = &.{
        .children = Endless.children,
        .item = Endless.get,
        .flagsChanged = Endless.flagsChanged,
        .deselectAll = Endless.deselectAll,
    } };
    b.row_height = 20;
    b.multiple = true;
    _ = try b.group.widget.measure();
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    // A few times for each of the ten rows.
    try expect(0 < rows.asked and rows.asked < 80);
    try expect(rows.counted < 300);
    rows.counted = 0;
    b.rowsChanged();
    try app.check();
    try expect(rows.counted < 300);
    for ([_]fltk.event.Key{ .end, .page_up, .home, .down }) |key| {
        rows.asked = 0;
        try press(&s, window, key, "");
        try expect(rows.asked < 100);
        if (key == .end) try expectEqual(Endless.count - 1, rows.selected);
    }
    try expectEqual(1, rows.selected);
    // Nor with columns.
    try b.setColumns(&.{ .{ .label = "A", .width = 50 }, .{ .label = "B", .grow = 1 } });
    rows.asked = 0;
    rows.counted = 0;
    try app.check();
    try expect(0 < rows.asked and rows.asked < 80 and rows.counted < 300);
}

test "tabs" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const t: *fltk.TabGroup = try .create(&window.group, .{});
    var cards: [3]*fltk.Group = undefined;
    var buttons: [3]*fltk.Button = undefined;
    for (&cards, &buttons, [_][]const u8{ "&One", "&Two", "T&hree" }) |*card, *b, label| {
        card.* = try .create(&t.group, .{}, label);
        b.* = try .create(card.*, .{}, "&Go");
        b.*.widget.setCallback(countCall, null);
        try card.*.setLayout(fltk.layout.column(&.{fixed(b.*)}), .{});
    }
    cards[1].widget.wanted = .{ .w = 250, .h = 90 };
    try window.group.setLayout(fltk.layout.column(&.{fltk.layout.grow(t)}), .{ .border = 0 });
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    // Big enough for each of them, and only one is shown.
    try expect(250 <= window.widget().rect.w and 90 + 20 < window.widget().rect.h);
    try expectEqual(0, t.value());
    try expect(cards[0].widget.visible() and !cards[1].widget.visible() and !cards[2].widget.visible());
    try expect(cards[2].widget.rect.eql(cards[0].widget.rect));

    calls = 0;
    t.group.widget.setCallback(countCall, null);
    var x: i32 = 0;
    while (t.value() != 1 and x < 200) : (x += 10) {
        try s.headless.click(window, x, 12);
        try app.check();
    }
    try expectEqual(1, t.value());
    try expectEqual(1, calls);
    // Hidden cards still count.
    const size = try t.group.widget.measure();
    try expect(250 <= size.w and 90 + 20 < size.h);
    t.setCurrent(&cards[0].widget);
    try std.testing.expectEqual(size, try t.group.widget.measure());
    t.setCurrent(&cards[1].widget);
    // The focus went along.
    try expect(buttons[1].widget.isFocused());
    // Letters are only for the card in front, and for tabs.
    try press(&s, window, .char('g'), "g");
    try expectEqual(2, calls);
    try press(&s, window, .char('h'), "h");
    try expectEqual(2, t.value());
    try hold(&s, window, .tab, .{ .ctrl = true });
    try expectEqual(0, t.value());
    try hold(&s, window, .tab, .{ .ctrl = true, .shift = true });
    try expectEqual(2, t.value());
    // From the button to the tabs and back.
    try hold(&s, window, .tab, .{ .shift = true });
    try expect(t.group.widget.isFocused());
    try press(&s, window, .left, "");
    try expectEqual(1, t.value());
    try expect(t.group.widget.isFocused());
    try press(&s, window, .tab, "\t");
    try expect(buttons[1].widget.isFocused());
    // Released elsewhere.
    calls = 0;
    try mouse(&s, window, 15, 12, true);
    try moveTo(&s, window, 100, 100);
    try mouse(&s, window, 100, 100, false);
    try expectEqual(0, calls);
    // One that is taken away is not in front any more.
    cards[1].widget.destroy();
    try app.check();
    try expectEqual(1, t.value());
    try expect(cards[2].widget.visible());
    t.at_bottom = true;
    t.group.widget.relayout();
    try app.check();
    try expect(cards[2].widget.rect.y < 5);
    t.group.clear();
    try app.check();
    try expectEqual(null, t.value());
}

test "output fields can be copied, but not changed" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const o: *fltk.Input = try .createOutput(&window.group, .init(10, 10, 100, 24), "");
    const b: *fltk.Button = try .create(&window.group, .init(10, 50, 100, 24), "&Go");
    b.widget.setCallback(countCall, null);
    calls = 0;
    try o.setText("text");
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    try expect(o.widget.takeFocus());
    o.select(0, 4);
    try press(&s, window, .char('g'), "g"); // It does not take the letter.
    try expectEqual(1, calls);
    try press(&s, window, .delete, "");
    try hold(&s, window, .char('v'), .{ .ctrl = true });
    try hold(&s, window, .char('x'), .{ .ctrl = true });
    try app.check();
    try expectText("text", o.text());
    try expectText("text", s.headless.clipboards.get(.clipboard).items);
}

test "a key in a browser may destroy it" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 124, "test");
    defer window.destroy();
    for ([_]fltk.event.Key{ .down, .right, .enter }) |key| {
        const b: *fltk.Browser = try .create(&window.group, .init(0, 0, 200, 124), "");
        _ = try b.add("a/b");
        b.group.widget.setCallback(destroyIt, null);
        b.group.widget.when = .{ .changed = true, .release = true, .enter_key = true };
        try window.show();
        try s.headless.post(window, .focus_in);
        try app.check();
        try expect(b.group.widget.takeFocus());
        if (key != .down) _ = try b.selectOnly(.init(&.{0}));
        try press(&s, window, key, "");
        try expectEqual(0, window.group.children.items.len);
    }
}

/// The first dark pixel of a part of a line, which is not part of a box.
fn firstInk(window: *fltk.Window, from: u32, to: u32, top: u32, bottom: u32) ?u32 {
    for (from..to) |x| for (top..bottom) |y| {
        if (window.surface.at(@intCast(x), @intCast(y)) & 0xff < 0x60) return @intCast(x);
    };
    return null;
}

test "columns are at the same place on all levels" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 200, "test");
    defer window.destroy();
    const b: *fltk.Browser = try .create(&window.group, .init(0, 0, 300, 200), "");
    b.row_height = 20;
    for ([_][]const u8{ "a/b/c\tHH\t@r;HH", "d\tHH\t@r;HH", "WWWWWWWWWWWWWWWWWWWWWWWWWWWW\tHH" }) |path| _ = try b.add(path);
    _ = try b.setOpen(.init(&.{0}), true);
    _ = try b.setOpen(.init(&.{ 0, 0 }), true);
    // Without labels there is no header.
    try b.setColumns(&.{ .{ .width = 100 }, .{ .width = 60 }, .{ .width = 60 } });
    try window.show();
    try app.check();
    try expectEqual(0, b.heads.strip.h);
    try expectEqual(null, b.header(0));
    const deep = firstInk(window, 102, 160, 42, 61).?;
    try expectEqual(deep, firstInk(window, 102, 160, 62, 81).?);
    // The long text ends where its column does.
    try expectEqual(deep, firstInk(window, 102, 160, 82, 101).?);
    try expect(102 + 3 <= deep and deep < 102 + 8);
    // At the right of its column.
    const right = firstInk(window, 163, 230, 42, 61).?;
    try expect(190 < right and right < 222);
    try expectEqual(right, firstInk(window, 163, 230, 62, 81).?);
}

test "the header of a browser" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const b: *fltk.Browser = try .create(&window.group, .{}, "");
    const plain = try b.group.widget.measure();
    for (0..4) |_| _ = try b.add("a\tb\tc");
    b.group.widget.setCallback(countCall, null);
    try b.setColumns(&.{ .{ .label = "One", .width = 100 }, .{ .label = "Two", .width = 60 }, .{ .label = "Three", .width = 80 } });
    const size = try b.group.widget.measure();
    try expect(plain.h + 10 < size.h and 240 <= size.w);
    try window.group.setLayout(fltk.layout.column(&.{fltk.layout.grow(b)}), .{ .border = 0 });
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    try expectEqual(b.area.view.y, b.heads.strip.bottom());
    try expect(!b.area.horizontal_bar.slider.widget.visible());
    const y = b.heads.strip.y + 5;
    const left = b.area.view.x;

    // Clicks, also when double, are only for the column.
    _ = try b.selectOnly(.init(&.{2}));
    calls = 0;
    try single(&s, window, left + 130, y, .{});
    try expectEqual(1, calls);
    try expectEqual(.column, b.reason);
    try expectEqual(1, b.chosen_column);
    try s.headless.click(window, left + 130, y);
    try app.check();
    try expectEqual(2, calls);
    try expectEqual(.column, b.reason);
    // Dragging an edge does not select anything or call back.
    try mouse(&s, window, left + 101, y, true);
    try moveTo(&s, window, left + 121, y + 60);
    try expectEqual(120, b.columnWidth(0));
    try expectEqual(60, b.columnWidth(1));
    try moveTo(&s, window, left - 50, y + 60);
    try expectEqual(4, b.columnWidth(0));
    try moveTo(&s, window, left + 301, y);
    try mouse(&s, window, left + 301, y, false);
    try expectEqual(300, b.columnWidth(0));
    try expectEqual(2, calls);
    try expectEqualSlices(u32, &.{2}, b.current.?.path());
    try expectEqual(size, try b.group.widget.measure());
    try expectEqual(size.w, window.widget().rect.w);
    // Now they do not fit, and the header scrolls along.
    try expect(b.area.horizontal_bar.slider.widget.visible());
    b.area.scrollTo(50, 0);
    try app.check();
    try expectEqual(left - 50, b.header(0).?.widget.rect.x);
    try expectEqual(left + 250, b.header(1).?.widget.rect.x);

    // Above the vertical bar there is nothing to click or drag.
    for (0..40) |_| _ = try b.add("a");
    try app.check();
    try expect(b.area.vertical_bar.slider.widget.visible());
    b.area.scrollTo(300 - b.area.view.w - 5, 0);
    try app.check();
    const corner = b.area.view.right() + 5;
    try expectEqual(corner, b.header(0).?.widget.rect.right());
    calls = 0;
    try mouse(&s, window, corner, y, true);
    try moveTo(&s, window, corner + 9, y);
    try mouse(&s, window, corner, y, false);
    try expectEqual(300, b.columnWidth(0));
    try expectEqual(0, calls);
    b.items.clear();

    // One that grows takes what is left.
    try b.setColumns(&.{ .{ .label = "One", .width = 20, .grow = 1 }, .{ .label = "Two", .width = 60 }, .{ .label = "Three", .width = 80 } });
    try app.check();
    try expect(!b.area.horizontal_bar.slider.widget.visible());
    const all = b.area.view.w;
    try expectEqual(all - 140, b.columnWidth(0));
    try mouse(&s, window, left + all - 140, y, true);
    try moveTo(&s, window, left + all - 120, y);
    try expectEqual(all - 120, b.columnWidth(0));
    try expectEqual(40, b.columnWidth(1));
    try moveTo(&s, window, left + all + 500, y);
    try expectEqual(4, b.columnWidth(1));
    try mouse(&s, window, left + all - 120, y, false);
    try expectEqual(80, b.columnWidth(2));
    try expectEqual(all, b.columnWidth(0) + b.columnWidth(1) + b.columnWidth(2));
    // It still grows and shrinks after that.
    const wide = window.widget().rect;
    window.widget().resize(.init(wide.x, wide.y, wide.w + 70, wide.h));
    try app.check();
    try expectEqual(all + 70, b.columnWidth(0) + b.columnWidth(1) + b.columnWidth(2));
    try expectEqual(80, b.columnWidth(2));

    try b.setColumns(&.{});
    try app.check();
    try expectEqual(0, b.heads.strip.h);
    // The callback may destroy the browser.
    try b.setColumns(&.{.{ .label = "One", .width = 100 }});
    b.group.widget.setCallback(destroyIt, null);
    try app.check();
    try single(&s, window, left + 40, y, .{});
    try expectEqual(0, window.group.children.items.len);
}

test "the mouse pointer" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 300, "test");
    defer window.destroy();
    const field: *fltk.Input = try .create(&window.group, .init(0, 0, 100, 20), "");
    const b: *fltk.Browser = try .create(&window.group, .init(0, 100, 300, 200), "");
    _ = try b.add("row");
    try b.setColumns(&.{ .{ .label = "A", .width = 100 }, .{ .label = "B", .width = 100 } });
    try window.show();
    try app.check();
    const cursor = &s.headless.cursor;
    try moveTo(&s, window, 200, 50);
    try expectEqual(.default, cursor.*);
    try moveTo(&s, window, 50, 10);
    try expectEqual(.insert, cursor.*);
    // It stays while the button is held.
    try mouse(&s, window, 50, 10, true);
    try moveTo(&s, window, 200, 50);
    try expectEqual(.insert, cursor.*);
    try mouse(&s, window, 200, 50, false);
    try moveTo(&s, window, 201, 50);
    try expectEqual(.default, cursor.*);
    field.widget.deactivate();
    try moveTo(&s, window, 50, 10);
    try expectEqual(.default, cursor.*);

    const y = b.group.widget.rect.y + b.heads.strip.y + 5;
    const edge = b.area.view.x + 100;
    try moveTo(&s, window, edge, y);
    try expectEqual(.we, cursor.*);
    try moveTo(&s, window, edge + 30, y);
    try expectEqual(.default, cursor.*);
    try moveTo(&s, window, edge, y);
    try mouse(&s, window, edge, y, true);
    try moveTo(&s, window, edge + 20, y + 80);
    try expectEqual(.we, cursor.*);
    try mouse(&s, window, edge + 20, y + 80, false);
    try expectEqual(.default, cursor.*);

    // Inherited, and set while nothing moves.
    window.widget().setCursor(.cross);
    try expectEqual(.cross, cursor.*);
    app.setCursor(.wait);
    try expectEqual(.wait, cursor.*);
    app.setCursor(null);
    try expectEqual(.cross, cursor.*);
    // The system may have shown another one outside.
    try s.headless.post(window, .pointer_leave);
    try app.check();
    cursor.* = .default;
    try moveTo(&s, window, 200, 50);
    try expectEqual(.cross, cursor.*);

    // One of the program's own, and then another one.
    var rgba: [16]u8 = @splat(255);
    const pictures: [2]fltk.CursorPicture = @splat(.{ .image = .{ .width = 2, .height = 2, .rgba = &rgba }, .x = 0, .y = 1 });
    for (&pictures) |*p| {
        window.widget().setCursor(.{ .picture = p });
        try expect(cursor.* == .picture and cursor.picture == p);
    }
    // Only told when it is another one.
    cursor.* = .wait;
    try moveTo(&s, window, 202, 50);
    try expectEqual(.wait, cursor.*);
    const empty: fltk.CursorPicture = .{ .image = .{ .width = 0, .height = 0, .rgba = &.{} }, .x = 0, .y = 0 };
    window.widget().setCursor(.{ .picture = &empty });
    try expectEqual(.default, cursor.*);
    window.widget().setCursor(.{ .picture = &pictures[0] });
    try expect(cursor.* == .picture);
    window.widget().setCursor(null);
    try expectEqual(.default, cursor.*);
}

test "sizes of a picture for the mouse pointer" {
    const gpa = testing.allocator;
    // Red, half of a green that cannot be seen, blue and white.
    var four = [_]u8{ 255, 0, 0, 255, 0, 255, 0, 0, 0, 0, 255, 255, 255, 255, 255, 255 };
    const p: fltk.CursorPicture = .{ .image = .{ .width = 2, .height = 2, .rgba = &four }, .x = 1, .y = 0 };
    const same = try p.scaled(gpa, 1);
    defer same.image.deinit(gpa);
    try testing.expectEqualSlices(u8, &four, same.image.rgba);
    try expect(same.x == 1 and same.y == 0);

    const twice = try p.scaled(gpa, 2);
    defer twice.image.deinit(gpa);
    try expect(twice.image.width == 4 and twice.image.height == 4);
    // The middle of the old pixel.
    try expect(twice.x == 3 and twice.y == 1);
    for (0..4) |y| for (0..4) |x| {
        const old = four[4 * (y / 2 * 2 + x / 2) ..][0..4];
        const new = twice.image.rgba[4 * (y * 4 + x) ..][0..4];
        try expectEqual(old[3], new[3]);
        if (old[3] != 0) try testing.expectEqualSlices(u8, old, new);
    };

    // The green does not shine through.
    const sharp: fltk.CursorPicture = .{ .image = p.image, .x = 1, .y = 1, .density = 2 };
    const half = try sharp.scaled(gpa, 1);
    defer half.image.deinit(gpa);
    try testing.expectEqualSlices(u8, &.{ 170, 85, 170, 191 }, half.image.rgba);
    try expect(half.x == 0 and half.y == 0);
    const middle = try sharp.scaled(gpa, 3);
    defer middle.image.deinit(gpa);
    try expectEqual(3, middle.image.width);
    try testing.expectEqualSlices(u8, four[0..4], middle.image.rgba[0..4]);
    try testing.expectEqualSlices(u8, four[12..16], middle.image.rgba[32..36]);
    try testing.expectEqualSlices(u8, &.{ 255, 0, 0 }, middle.image.rgba[4..7]);
    try expect(126 < middle.image.rgba[7] and middle.image.rgba[7] < 129);

    // Half of the pixel in the middle for each.
    var grays = [_]u8{ 0, 0, 0, 255, 90, 90, 90, 255, 255, 255, 255, 255 };
    const three: fltk.CursorPicture = .{ .image = .{ .width = 3, .height = 1, .rgba = &grays }, .x = 0, .y = 0, .density = 1.5 };
    const two = try three.scaled(gpa, 1);
    defer two.image.deinit(gpa);
    try testing.expectEqualSlices(u8, &.{ 30, 30, 30, 255, 200, 200, 200, 255 }, two.image.rgba);

    // Never too large, and the shape stays.
    const wide = try gpa.alloc(u8, 1000 * 100 * 4);
    defer gpa.free(wide);
    @memset(wide, 255);
    const large: fltk.CursorPicture = .{ .image = .{ .width = 1000, .height = 100, .rgba = wide }, .x = 999, .y = 5000 };
    const smaller = try large.scaled(gpa, 3);
    defer smaller.image.deinit(gpa);
    try expect(smaller.image.width == 256 and smaller.image.height == 26);
    try expect(smaller.x == 255 and smaller.y == 25);
    for (smaller.image.rgba) |v| try expectEqual(255, v);
}

fn tipText() ?[]const u8 {
    return if (fltk.Tooltip.shown()) |window| window.widget().label else null;
}

test "tooltips" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const saved = fltk.Tooltip.delay;
    defer fltk.Tooltip.delay = saved;
    fltk.Tooltip.delay = 0.15;
    const window: *fltk.Window = try .create(300, 300, "test");
    defer window.destroy();
    const g: *fltk.Group = try .create(&window.group, .init(0, 0, 200, 100), "");
    g.widget.tooltip = "group";
    const one: *fltk.Button = try .create(g, .init(0, 0, 100, 20), "one");
    one.widget.tooltip = "a@b;b";
    _ = try fltk.Button.create(g, .init(0, 40, 100, 20), "two");
    try window.show();
    try app.check();
    // Only after a while.
    try moveTo(&s, window, 10, 10);
    try expectEqual(null, fltk.Tooltip.shown());
    try app.wait(1);
    try expectText("a@b;b", tipText().?);
    const tip = fltk.Tooltip.shown().?;
    const r = tip.widget().rect;
    try expect(window.widget().rect.y + 20 <= r.y and 10 < r.w and r.w < 60);
    try expectEqual(0xffffe1, tip.surface.at(2, 2));
    // The next one at once. This has none, so that of the group is used.
    try moveTo(&s, window, 10, 50);
    try expectText("group", tipText().?);
    // A click hides it until the mouse is elsewhere.
    try mouse(&s, window, 10, 50, true);
    try expectEqual(null, fltk.Tooltip.shown());
    try mouse(&s, window, 10, 50, false);
    try moveTo(&s, window, 12, 50);
    try app.wait(0.25);
    try expectEqual(null, fltk.Tooltip.shown());
    try moveTo(&s, window, 250, 200);
    fltk.Tooltip.delay = 0;
    try moveTo(&s, window, 10, 10);
    try expect(fltk.Tooltip.shown() != null);
    // Long ones become several lines, and it stays on the screen.
    s.headless.screen_rect = .sized(320, 60);
    try moveTo(&s, window, 250, 200);
    try expectEqual(null, fltk.Tooltip.shown());
    one.widget.tooltip = "many words many words many words many words many words many words many words many words many words many words many words many words many words many words many words many words many words many words many words many words";
    s.headless.screen_rect = .sized(500, 400);
    try moveTo(&s, window, 99, 19);
    const long = fltk.Tooltip.shown().?.widget().rect;
    try expect(long.w <= 407 and 30 < long.h and long.right() <= 500);
    // Taking away the widget, or the window.
    one.widget.destroy();
    try expectEqual(null, fltk.Tooltip.shown());
    try moveTo(&s, window, 10, 50);
    try expect(fltk.Tooltip.shown() != null);
    window.hide();
    try expectEqual(null, fltk.Tooltip.shown());
    try expectEqual(0, app.windows.items.len);
}

test "tooltips of parts of widgets" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const saved = fltk.Tooltip.delay;
    defer fltk.Tooltip.delay = saved;
    fltk.Tooltip.delay = 0;
    const window: *fltk.Window = try .create(300, 300, "test");
    defer window.destroy();
    const bar: *fltk.Menu = try .create(.bar, &window.group, .init(0, 0, 300, 24), "");
    _ = try bar.add("File/Open", null, null);
    _ = try bar.add("Edit/Copy", null, null);
    bar.group.children.items[1].tooltip = "edit";
    const t: *fltk.TabGroup = try .create(&window.group, .init(0, 30, 300, 120));
    const card: *fltk.Group = try .create(&t.group, .{}, "Card");
    card.widget.tooltip = "card";
    const b: *fltk.Browser = try .create(&window.group, .init(0, 160, 300, 140), "");
    b.row_height = 20;
    b.group.widget.tooltip = "browser";
    (try b.add("a")).tooltip = "first";
    _ = try b.add("b");
    try b.setColumns(&.{.{ .label = "A", .width = 100 }});
    b.header(0).?.widget.tooltip = "header";
    try window.show();
    try app.check();
    const title = bar.barItem(1);
    try moveTo(&s, window, title.x + 5, 10);
    try expectText("edit", tipText().?);
    try moveTo(&s, window, bar.barItem(0).x + 5, 10);
    try expectEqual(null, fltk.Tooltip.shown());
    try moveTo(&s, window, 12, 42);
    try expectText("card", tipText().?);
    try moveTo(&s, window, 50, 160 + b.heads.strip.y + 5);
    try expectText("header", tipText().?);
    const top = 160 + b.area.view.y;
    try moveTo(&s, window, 50, top + 5);
    try expectText("first", tipText().?);
    try expect(window.widget().rect.y + top + 20 <= fltk.Tooltip.shown().?.widget().rect.y);
    try moveTo(&s, window, 50, top + 25);
    try expectText("browser", tipText().?);
    try press(&s, window, .escape, "");
    try expectEqual(null, fltk.Tooltip.shown());
}

fn plainTile(t: *fltk.TiledGroup, r: fltk.Rectangle) !*fltk.Widget {
    return .create(&t.group, r, "");
}

fn dragTo(s: *Setup, window: *fltk.Window, x: i32, y: i32, to_x: i32, to_y: i32) !void {
    try mouse(s, window, x, y, true);
    try moveTo(s, window, to_x, to_y);
    try mouse(s, window, to_x, to_y, false);
}

test "tiles with places" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 300, "test");
    defer window.destroy();
    window.group.resizable = .all;
    const t: *fltk.TiledGroup = try .create(&window.group, .sized(300, 300));
    t.group.widget.setCallback(countCall, null);
    const a = try plainTile(t, .init(0, 0, 150, 150));
    const b = try plainTile(t, .init(150, 0, 150, 150));
    const c = try plainTile(t, .init(0, 150, 70, 150));
    const d = try plainTile(t, .init(70, 150, 80, 150));
    const e = try plainTile(t, .init(150, 150, 150, 150));
    try window.show();
    try app.check();
    calls = 0;
    const cursor = &s.headless.cursor;
    try moveTo(&s, window, 148, 50);
    try expectEqual(.we, cursor.*);
    try moveTo(&s, window, 30, 152);
    try expectEqual(.ns, cursor.*);
    try moveTo(&s, window, 151, 149);
    try expectEqual(.move, cursor.*);
    // Not at the outside, and not where the edge does not go.
    try moveTo(&s, window, 299, 50);
    try expectEqual(.default, cursor.*);
    try moveTo(&s, window, 70, 50);
    try expectEqual(.default, cursor.*);

    // In a corner in both directions, for all that are in line.
    try dragTo(&s, window, 151, 149, 171, 99);
    try expect(a.rect.eql(.init(0, 0, 170, 100)));
    try expect(b.rect.eql(.init(170, 0, 130, 100)));
    try expect(d.rect.eql(.init(70, 100, 100, 200)));
    try expect(e.rect.eql(.init(170, 100, 130, 200)));
    try expectEqual(1, calls);
    // Only a click.
    try single(&s, window, 170, 50, .{});
    try expectEqual(1, calls);
    // It takes others along, but not out of the group.
    t.group.widget.when.changed = true;
    try dragTo(&s, window, 170, 50, -80, 50);
    try expectEqual(3, calls);
    try expectEqual(0, a.rect.w);
    try expectEqual(0, c.rect.w);
    try expectEqual(0, d.rect.w);
    try expect(b.rect.eql(.init(0, 0, 300, 100)));
    // They come out again, one after the other.
    try dragTo(&s, window, 2, 200, 42, 200);
    try expectEqual(40, c.rect.w);
    try expectEqual(0, d.rect.w);
    try expectEqual(40, a.rect.w);
    try dragTo(&s, window, 40, 50, 100, 50);
    try expectEqual(100, a.rect.w);

    t.reset();
    try app.check();
    try expect(d.rect.eql(.init(70, 150, 80, 150)));
    // The last ones take the change. The place that was dragged to is kept
    // when there is no room for it.
    try t.moveRight(a, 200);
    try t.moveBottom(b, 50);
    try t.moveRight(b, 10); // Cannot move.
    window.widget().resize(.init(0, 0, 400, 300));
    try app.check();
    try expect(b.rect.eql(.init(200, 0, 200, 50)));
    window.widget().resize(.init(0, 0, 100, 300));
    try app.check();
    try expectEqual(100, a.rect.w);
    try expectEqual(0, b.rect.w);
    window.widget().resize(.init(0, 0, 300, 300));
    try app.check();
    try expect(a.rect.eql(.init(0, 0, 200, 50)));

    // Less of them, and none.
    t.reset();
    try app.check();
    t.group.widget.setCallback(destroyIt, null);
    t.group.widget.when = .{ .release = true };
    c.destroy();
    try app.check();
    try dragTo(&s, window, 150, 50, 160, 50);
    try expectEqual(0, window.group.children.items.len);
    const empty: *fltk.TiledGroup = try .create(&window.group, .sized(300, 300));
    try app.check();
    try single(&s, window, 100, 100, .{});
    try expect(empty.group.widget.visible());
}

test "tiles from a layout" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const layout_ = fltk.layout;
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const t: *fltk.TiledGroup = try .create(&window.group, .{});
    var tiles: [3]*fltk.Widget = undefined;
    for (&tiles) |*w| {
        w.* = try plainTile(t, .{});
        w.*.wanted = .{ .w = 100, .h = 60 };
    }
    try t.setTiles(layout_.row(&.{ layout_.fixed(tiles[0]), layout_.grow(layout_.column(&.{ layout_.grow(tiles[1]), layout_.fixed(tiles[2]) })) }));
    try window.group.setLayout(layout_.column(&.{layout_.grow(t)}), .{ .border = 0 });
    const size = try t.group.widget.measure();
    try expectEqual(200, size.w);
    try expectEqual(120, size.h);
    try window.show();
    try app.check();
    try expect(tiles[0].rect.eql(.init(0, 0, 100, 120)));
    try expect(tiles[2].rect.eql(.init(100, 60, 100, 60)));
    try dragTo(&s, window, 100, 30, 60, 30);
    try dragTo(&s, window, 150, 60, 150, 90);
    try expect(tiles[0].rect.eql(.init(0, 0, 60, 120)));
    try expect(tiles[1].rect.eql(.init(60, 0, 140, 90)));
    // The window stays as it is, and what grows is as the layout says.
    try expectEqual(size, try t.group.widget.measure());
    try expectEqual(200, window.widget().rect.w);
    window.widget().resize(.init(0, 0, 300, 220));
    try app.check();
    try expect(tiles[0].rect.eql(.init(0, 0, 60, 220)));
    try expect(tiles[2].rect.eql(.init(60, 190, 240, 30)));
    // The others take the place of a hidden one.
    tiles[2].hide();
    try app.check();
    try expect(tiles[1].rect.eql(.init(60, 0, 240, 220)));
    try expectEqual(60, tiles[0].rect.w);
    tiles[2].show();
    try app.check();
    try expect(tiles[2].rect.eql(.init(60, 190, 240, 30)));
    tiles[0].hide();
    try app.check();
    try expect(tiles[1].rect.eql(.init(0, 0, 300, 190)));
    tiles[0].show();
    try app.check();
    try expect(tiles[0].rect.eql(.init(0, 0, 60, 220)));
    t.reset();
    try app.check();
    try expect(tiles[0].rect.eql(.init(0, 0, 100, 220)));
    try expectEqual(160, tiles[1].rect.h);
}

test "one tile grows" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 100, "test");
    defer window.destroy();
    window.group.resizable = .all;
    const t: *fltk.TiledGroup = try .create(&window.group, .sized(300, 100));
    var tiles: [3]*fltk.Widget = undefined;
    for (&tiles, 0..) |*w, i| w.* = try plainTile(t, .init(@intCast(100 * i), 0, 100, 100));
    t.group.resizable = .{ .child = tiles[1] };
    try window.show();
    try app.check();
    try dragTo(&s, window, 100, 50, 80, 50);
    window.widget().resize(.init(0, 0, 400, 100));
    try app.check();
    try expect(tiles[0].rect.eql(.init(0, 0, 80, 100)));
    try expect(tiles[1].rect.eql(.init(80, 0, 220, 100)));
    try expect(tiles[2].rect.eql(.init(300, 0, 100, 100)));
}

test "a tile does not draw over others" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 50, "test");
    defer window.destroy();
    const t: *fltk.TiledGroup = try .create(&window.group, .sized(200, 50));
    const g: *fltk.Group = try .create(&t.group, .init(0, 0, 100, 50), "");
    g.resizable = .none;
    const wide: *fltk.Widget = try .create(g, .init(0, 0, 100, 50), "");
    try wide.setStyle(.box, &fltk.boxes.flat.symbol);
    try wide.setStyle(.color, .red);
    _ = try plainTile(t, .init(100, 0, 100, 50));
    try window.show();
    try app.check();
    const other = window.surface.at(150, 25);
    try t.moveRight(&g.widget, 40);
    try app.check();
    try expectEqual(0xff0000, window.surface.at(39, 25));
    try expectEqual(other, window.surface.at(45, 25));
    // Also when only that one is drawn again.
    wide.redraw();
    try app.check();
    try expectEqual(other, window.surface.at(45, 25));
}

/// Uses the window that opened last.
const Answer = struct {
    s: *Setup,
    text: []const u8 = "",
    key: fltk.event.Key = .none,
    x: i32 = 0,
    seen: fltk.Widget.Size = .{ .w = 0, .h = 0 },

    fn later(a: *Answer) !void {
        try app.addTimeout(0, .{ .function = give, .data = a });
    }
    fn give(data: ?*anyopaque) void {
        const a: *Answer = @ptrCast(@alignCast(data.?));
        const window = app.windows.items[0];
        const r = window.widget().rect;
        a.seen = .{ .w = r.w, .h = r.h };
        a.s.headless.post(window, .focus_in) catch unreachable;
        app.check() catch unreachable;
        if (0 < a.text.len) press(a.s, window, .none, a.text) catch unreachable;
        if (a.key != .none) press(a.s, window, a.key, "") catch unreachable;
        if (a.x != 0) a.s.headless.click(window, if (a.x < 0) r.w + a.x else a.x, r.h - 20) catch unreachable;
    }
};

test "messages and questions" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const dialog = fltk.dialog;
    const window: *fltk.Window = try .create(100, 100, "test");
    defer window.destroy();
    try window.show();
    try app.check();

    var a: Answer = .{ .s = &s, .key = .enter };
    try a.later();
    try dialog.alert("{d} & @more", .{3});
    try expectEqual(1, app.windows.items.len);
    const small = a.seen;
    try a.later();
    try dialog.message("{s}", .{"A long line that has to be broken because it does not fit at all. And some more of it, and more still, until it is enough."});
    try expect(small.w < a.seen.w and a.seen.w < 520);
    // So long that it scrolls.
    var long: [4000]u8 = @splat('x');
    for (0..long.len / 5) |i| long[5 * i] = ' ';
    try a.later();
    try dialog.message("{s}", .{long});
    try expect(a.seen.h < 520 and 400 < a.seen.h);

    try a.later();
    try expect(try dialog.ask("Yes?", .{}));
    a.key = .escape;
    try a.later();
    try expect(!try dialog.ask("Yes?", .{}));
    try a.later();
    try expectEqual(null, try dialog.choice("Which?", .{ .buttons = &.{ "A", "B", "C" }, .default = 1 }));
    a.key = .enter;
    try a.later();
    try expectEqual(1, try dialog.choice("Which?", .{ .buttons = &.{ "A", "B", "C" }, .default = 1 }));
    a = .{ .s = &s, .x = -20 };
    try a.later();
    try expectEqual(2, try dialog.choice("Which?", .{ .buttons = &.{ "A", "B", "C" }, .default = 1 }));

    // The old text is selected.
    a = .{ .s = &s, .text = "n", .key = .enter };
    try a.later();
    const text = (try dialog.input("Name:", "old")).?;
    defer testing.allocator.free(text);
    try expectEqualSlices(u8, "n", text);
    a = .{ .s = &s, .key = .escape };
    try a.later();
    try expectEqual(null, try dialog.password("Password:"));

    dialog.timeout = 0.01;
    defer dialog.timeout = null;
    try expectEqual(null, try dialog.choice("Nobody is here", .{ .buttons = &.{"A"} }));
    try expectEqual(1, app.windows.items.len);
}

test "color chooser" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 155, "test");
    defer window.destroy();
    const k: *fltk.ColorChooser = try .create(&window.group, .sized(200, 155), "");
    k.group.widget.setCallback(countCall, null);
    try window.show();
    try app.check();
    calls = 0;
    try expect(k.setColor(.rgb(10, 20, 30)) and !k.setColor(.rgb(10, 20, 30)));
    for ([_]fltk.Color{ .rgb(1, 2, 3), .rgb(255, 0, 128), .rgb(7, 200, 7), .white, .black, .rgb(30, 30, 200) }) |c| {
        _ = k.setColor(c);
        try expectEqual(c.pixel(), k.color().?.pixel());
        try expectEqual(c.pixel(), k.hsv.rgb().color().pixel());
    }
    try expectEqual(0, calls);
    // Red at the top left, at full brightness.
    _ = k.setHsv(.{ .h = 1, .s = 0.5, .v = 1 });
    try single(&s, window, 2, 2, .{});
    try expectEqual(1, calls);
    try expectEqual(0xff0000, k.color().?.pixel());
    // The bar for the brightness, dragged past the end.
    try dragTo(&s, window, 190, 50, 190, 300);
    try expectEqual(0, k.color().?.pixel());
    try expectEqual(0, k.hsv.h);
    try expectEqual(1, k.hsv.s);
    // Only when the mouse button goes up.
    k.group.widget.when = .{ .release = true };
    calls = 0;
    try dragTo(&s, window, 190, 100, 190, 2);
    try expectEqual(1, calls);
    try expectEqual(0xff0000, k.color().?.pixel());
    // A cell, and putting a color there.
    const saved = fltk.ColorChooser.cells;
    defer fltk.ColorChooser.cells = saved;
    try single(&s, window, 200 * 4 / 16 + 5, 110, .{});
    try expectEqual(0x0000ff, k.color().?.pixel());
    for ([_]bool{ true, false }) |down|
        try s.headless.post(window, .{ .button = .{ .at = .{ .x = 20, .y = 150 }, .button = .right, .down = down, .time_ms = 0 } });
    try app.check();
    try expectEqual(0x0000ff, fltk.ColorChooser.cells[49].pixel());
    try expectEqual(null, if (k.setColor(null)) k.color() else .red);
    _ = k.setColor(.red);
    k.allows_none = true;
    try single(&s, window, 3, 110, .{});
    try expectEqual(null, k.color());
    // Of no size at all.
    k.showAlpha(true);
    window.widget().resize(.init(0, 0, 3, 3));
    try app.check();
    k.group.widget.resize(.sized(0, 0));
    try app.check();
}

test "color window" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const Chooser = fltk.ColorChooser;
    defer Chooser.mode = .rgb;
    var a: Answer = .{ .s = &s, .key = .escape };
    try a.later();
    try expectEqual(null, try Chooser.ask("Color", .{ .color = .red }, .{}));
    a.key = .enter;
    try a.later();
    const same = (try Chooser.ask("Color", .{ .color = null, .alpha = 0.5 }, .{ .none = true, .alpha = true })).?;
    try expectEqual(null, same.color);
    try expectEqual(0.5, same.alpha);

    var p: Chooser.Picker = undefined;
    try p.init("Color", .{ .color = .rgb(255, 128, 0) }, .{});
    defer p.deinit();
    try p.window.show();
    try app.check();
    try expectText("#ff8000", p.hex.text());
    try expectText("0.502", p.numbers[1].input.text());
    const modes = p.modes.widget();
    p.modes.setValue(1);
    modes.doCallback();
    try expectText("128", p.numbers[1].input.text());
    p.modes.setValue(2);
    modes.doCallback();
    try expectText("30", p.numbers[0].input.text());
    try p.hex.setText("#00ff00");
    p.hex.widget.doCallback();
    try expectText("120", p.numbers[0].input.text());
    // Not finished.
    try p.hex.setText("#00f");
    p.hex.widget.doCallback();
    try expectEqual(0x00ff00, p.chooser.color().?.pixel());
    try p.numbers[2].setValue(0.5);
    p.numbers[2].group.widget.doCallback();
    try expectText("#008000", p.hex.text());
}

/// A directory with some files in it.
const Fixture = struct {
    tmp: testing.TmpDir,
    path: [:0]u8,

    fn init() !Fixture {
        var tmp = testing.tmpDir(.{});
        errdefer tmp.cleanup();
        const io = testing.io;
        for ([_][]const u8{ "sub", "sub/deep", "other", ".hidden" }) |name| try tmp.dir.createDir(io, name, .default_dir);
        for ([_]struct { []const u8, usize }{
            .{ "a10.txt", 5 }, .{ "a2.txt", 3000 }, .{ "b & @c.zig", 10 }, .{ ".secret", 1 }, .{ "sub/in.txt", 1 }, .{ "x\u{fc}1", 1 }, .{ "x\u{f6}2", 1 },
        }) |v| {
            const data = try testing.allocator.alloc(u8, v[1]);
            defer testing.allocator.free(data);
            @memset(data, 'x');
            try tmp.dir.writeFile(io, .{ .sub_path = v[0], .data = data });
        }
        return .{ .tmp = tmp, .path = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator) };
    }
    fn deinit(f: *Fixture) void {
        testing.allocator.free(f.path);
        f.tmp.cleanup();
    }
};

fn expectRows(f: *const fltk.FileChooser, names: []const []const u8) !void {
    try expectEqual(names.len, f.rows.len);
    for (names, f.rows) |name, r| try expectText(name, r.entry.name);
}

fn chooserWindow(s: *Setup, options: fltk.FileChooser.Options) !struct { *fltk.Window, *fltk.FileChooser } {
    const window: *fltk.Window = try .create(0, 0, "test");
    errdefer window.destroy();
    const f: *fltk.FileChooser = try .create(&window.group, .{}, options);
    f.group.widget.setCallback(countCall, null);
    try window.group.setLayout(fltk.layout.column(&.{fltk.layout.grow(f)}), .{ .border = 0 });
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    calls = 0;
    try expect(f.name.widget.isFocused());
    return .{ window, f };
}

/// Where a row is in the window.
fn rowPlace(f: *const fltk.FileChooser, index: usize) struct { i32, i32 } {
    var x: i32 = 40;
    var y = f.list.area.view.y - f.list.area.y + f.list.row_height.? * @as(i32, @intCast(index)) + 5;
    var w: ?*const fltk.Widget = &f.list.group.widget;
    while (w) |v| : (w = if (v.parent) |g| &g.widget else null) if (v.parent != null) {
        x += v.rect.x;
        y += v.rect.y;
    };
    return .{ x, y };
}

fn clickRow(s: *Setup, window: *fltk.Window, f: *const fltk.FileChooser, index: usize, modifiers: fltk.event.Modifiers) !void {
    const x, const y = rowPlace(f, index);
    try single(s, window, x, y, modifiers);
}

fn selectedRows(f: *const fltk.FileChooser) usize {
    var n: usize = 0;
    for (f.rows) |r| n += @intFromBool(r.selected);
    return n;
}

fn typeText(s: *Setup, window: *fltk.Window, text: []const u8) !void {
    for (text, 0..) |_, i| try press(s, window, .none, text[i..][0..1]);
}

test "a new text is shown from its beginning" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(100, 40, "test");
    defer window.destroy();
    const i: *fltk.Input = try .create(&window.group, .init(0, 0, 100, 24), "&Name:");
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    _ = i.widget.takeFocus();
    try i.setText("a text that is a lot wider than the field");
    try app.check();
    try expect(0 < i.scroll_x);
    try i.setText("short");
    try app.check();
    try expectEqual(0, i.scroll_x);
}

test "choosing a file" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var x: Fixture = try .init();
    defer x.deinit();
    const window, const f = try chooserWindow(&s, .{ .directory = x.path, .filters = &.{.{ .label = "Text", .pattern = "*.txt" }}, .filter = 1 });
    defer window.destroy();
    const accept = &f.accept_button.widget;
    try expectRows(f, &.{ "other", "sub", "a2.txt", "a10.txt", "b & @c.zig", "x\u{f6}2", "x\u{fc}1" });
    try expectText(x.path, f.directory);
    try expect(accept.flags.inactive);
    // It is all there, and nothing is wider than the window.
    const size = try window.widget().measure();
    try expectEqual(size.w, window.widget().rect.w);

    try clickRow(&s, window, f, 2, .{});
    try expectText("a2.txt", f.name.text());
    try expect(!accept.flags.inactive);
    app.wait(0.2) catch unreachable;
    try expectEqual(3000, f.preview.text.len);
    try expectText("3.0 kB", f.preview.info);
    try press(&s, window, .enter, "");
    try expectEqual(1, calls);
    try expectEqual(.accepted, f.outcome);
    const chosen = try std.fs.path.join(testing.allocator, &.{ x.path, "a2.txt" });
    defer testing.allocator.free(chosen);
    try expectText(chosen, f.paths[0]);

    // Sorting, which keeps the current one.
    const header = &f.list.header(1).?.widget;
    f.list.chosen_column = 1;
    f.list.reason = .column;
    f.list.group.widget.doCallback();
    try expectText("a2.txt", f.rows[6].entry.name);
    try expectEqual(6, f.list.current.?.path()[0]);
    try expect(std.mem.endsWith(u8, header.label, "@2>"));
    f.list.group.widget.doCallback();
    try expectText("a2.txt", f.rows[2].entry.name);
    f.list.chosen_column = 2;
    f.list.group.widget.doCallback();
    f.list.chosen_column = 0;
    f.list.group.widget.doCallback();
    try expectText("other", f.rows[0].entry.name);
    try app.check();

    // The filter, hidden files, and a pattern.
    f.filter_menu.setValue(0);
    f.filter_menu.widget().doCallback();
    try expectRows(f, &.{ "other", "sub", "a2.txt", "a10.txt" });
    _ = f.show_hidden.widget.setState(true);
    f.show_hidden.widget.doCallback();
    try expectRows(f, &.{ ".hidden", "other", "sub", "a2.txt", "a10.txt" });
    try f.name.setText("*.zig");
    accept.doCallback();
    try expectRows(f, &.{ ".hidden", "other", "sub", "b & @c.zig" });
    try expectText("", f.name.text());
    f.filter_menu.setValue(1);
    f.filter_menu.widget().doCallback();
    try expectEqual(9, f.rows.len);
    try expectEqual(1, calls);
}

test "going to other directories" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var x: Fixture = try .init();
    defer x.deinit();
    const window, const f = try chooserWindow(&s, .{ .directory = x.path });
    defer window.destroy();
    // A double click.
    try clickRow(&s, window, f, 1, .{});
    try expectText("sub", f.name.text());
    const at_x, const at_y = rowPlace(f, 1);
    for ([_]bool{ true, false }) |down|
        try s.headless.post(window, .{ .button = .{ .at = .{ .x = at_x, .y = at_y }, .button = .left, .down = down, .time_ms = 0 } });
    try app.check();
    try expectRows(f, &.{ "deep", "in.txt" });
    try expectText("", f.name.text());
    // The bar with the path, second from the end.
    const parts = f.path_bar.parts;
    const part = parts[parts.len - 2];
    const bar = f.path_bar.widget.rect;
    try single(&s, window, f.group.widget.rect.x + bar.x + part.x + 4, f.group.widget.rect.y + bar.y + 8, .{});
    try expectText(x.path, f.directory);
    // Letters are no shortcuts here, wherever the focus is.
    const list = f.place_list.group.widget;
    _ = f.place_list.group.widget.takeFocus();
    try expect(list.parent != null and !f.name.widget.isFocused());
    try typeText(&s, window, "c");
    try expectText("c", f.name.text());
    try expect(f.name.widget.isFocused());
    try expectEqual(0, calls);
    try f.name.setText("");
    // A new directory.
    var named: Answer = .{ .s = &s, .text = "made", .key = .enter };
    try named.later();
    f.new_directory.widget.doCallback();
    try expect(std.mem.endsWith(u8, f.directory, "made"));
    try x.tmp.dir.access(testing.io, "made", .{});
    try f.go("..");
    try x.tmp.dir.deleteDir(testing.io, "made");
    f.reload();
    // Typed, with completion: only one begins with "s".
    _ = f.name.widget.takeFocus();
    try typeText(&s, window, "s");
    try expectText("sub", f.name.text());
    try expectText("ub", f.name.selected());
    // That can be deleted.
    try press(&s, window, .backspace, "");
    try expectText("s", f.name.text());
    try typeText(&s, window, "u");
    try expectText("sub", f.name.text());
    try press(&s, window, .end, "");
    try press(&s, window, .none, "/");
    try expect(std.mem.endsWith(u8, f.directory, "sub"));
    try expectText("", f.name.text());
    try typeText(&s, window, "../");
    try expectText(x.path, f.directory);
    // Not in the middle of a character, and not when deleting.
    try typeText(&s, window, "x");
    try expectText("x", f.name.text());
    try typeText(&s, window, "y");
    try press(&s, window, .backspace, "");
    try typeText(&s, window, "zz");
    try expectText("xzz", f.name.text());
    // Nothing like that, so there is a message.
    var a: Answer = .{ .s = &s, .key = .enter };
    try a.later();
    f.accept_button.widget.doCallback();
    try expect(0 < a.seen.w);
    try expectEqual(0, calls);
    try expectText(x.path, f.directory);
    // Typing in the list, and the keys for the name and for going up.
    try clickRow(&s, window, f, 2, .{});
    try expect(!f.name.widget.isFocused());
    try hold(&s, window, @fromBackingInt('n'), .{ .alt = true });
    try expect(f.name.widget.isFocused());
    try expectText("a2.txt", f.name.selected());
    try clickRow(&s, window, f, 2, .{});
    try typeText(&s, window, "p");
    try expect(f.show_preview.value());
    try expectText("p", f.name.text());
    try f.go("sub/deep");
    try hold(&s, window, .up, .{ .alt = true });
    try expect(std.mem.endsWith(u8, f.directory, "sub"));
    try hold(&s, window, .up, .{ .alt = true });
    try expectText(x.path, f.directory);
    // One that is gone, and one that is too narrow to show.
    try x.tmp.dir.deleteTree(testing.io, "other");
    try clickRow(&s, window, f, 0, .{});
    try a.later();
    try f.name.setText("other/");
    f.accept_button.widget.doCallback();
    try expectText(x.path, f.directory);
    window.widget().resize(.init(0, 0, 60, 60));
    try app.check();
}

test "several files, directories and saving" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var x: Fixture = try .init();
    defer x.deinit();
    const Chooser = fltk.FileChooser;
    {
        const window, const f = try chooserWindow(&s, .{ .kind = .open_many, .directory = x.path });
        defer window.destroy();
        try clickRow(&s, window, f, 1, .{});
        try clickRow(&s, window, f, 3, .{ .shift = true });
        try expectText("", f.name.text());
        try expectText("&Open (2)", f.accept_button.widget.label);
        try expect((try f.accept_button.widget.vtable.measure(&f.accept_button.widget)).w <= f.accept_button.widget.rect.w);
        f.accept_button.widget.doCallback();
        try expectEqual(2, f.paths.len);
        try expect(std.mem.endsWith(u8, f.paths[1], "a10.txt"));
        try clickRow(&s, window, f, 4, .{});
        try expectText("b & @c.zig", f.name.text());
        try expectText("&Open", f.accept_button.widget.label);
        // Typing something else deselects them.
        try f.name.setText("q");
        f.name.widget.doCallback();
        try expectEqual(0, selectedRows(f));
    }
    {
        const window, const f = try chooserWindow(&s, .{ .kind = .directory, .directory = x.path });
        defer window.destroy();
        try expectRows(f, &.{ "other", "sub" });
        f.accept_button.widget.doCallback();
        try expectText(x.path, f.paths[0]);
        try clickRow(&s, window, f, 1, .{});
        f.accept_button.widget.doCallback();
        try expect(std.mem.endsWith(u8, f.paths[0], "sub"));
    }
    {
        const window, const f = try chooserWindow(&s, .{ .kind = .save, .directory = x.path, .name = "new.tar" });
        defer window.destroy();
        try expectText("new", f.name.selected());
        // Going elsewhere keeps the name, and it is not completed.
        try f.go("sub");
        try expectText("new.tar", f.name.text());
        f.accept_button.widget.doCallback();
        try expect(std.mem.endsWith(u8, f.paths[0], "new.tar"));
        try expectEqual(1, calls);
        _ = f.name.widget.takeFocus();
        f.name.select(100, 0);
        try typeText(&s, window, "i");
        try expectText("i", f.name.text());
        // Not without asking.
        try f.name.setText("in.txt");
        var a: Answer = .{ .s = &s, .key = .escape };
        try a.later();
        f.accept_button.widget.doCallback();
        try expectEqual(1, calls);
        a.key = .enter;
        try a.later();
        f.accept_button.widget.doCallback();
        try expectEqual(2, calls);
        // In a directory that does not exist.
        try f.name.setText("no/such");
        try a.later();
        f.accept_button.widget.doCallback();
        try expectEqual(2, calls);
    }
    // The whole thing, beginning where the last one was.
    var a: Answer = .{ .s = &s, .text = "in.txt", .key = .enter };
    try a.later();
    const result = (try Chooser.ask("Open", .{})).?;
    defer result.deinit();
    try expect(std.mem.endsWith(u8, result.path(), "in.txt"));
    a = .{ .s = &s, .key = .escape };
    try a.later();
    try expectEqual(null, try Chooser.ask("Open", .{ .directory = "/no/such/directory" }));
    try expectEqual(0, app.windows.items.len);
}

test "places and pictures in the file chooser" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var x: Fixture = try .init();
    defer x.deinit();
    const sub = try std.fs.path.join(testing.allocator, &.{ x.path, "sub" });
    defer testing.allocator.free(sub);
    fltk.FileChooser.places = &.{.{ .label = "My @work", .path = sub }};
    defer fltk.FileChooser.places = &.{};
    const window, const f = try chooserWindow(&s, .{ .directory = x.path });
    defer window.destroy();
    const last: u32 = @intCast(f.place_list.items.children.items.len - 1);
    _ = try f.place_list.selectOnly(.init(&.{last}));
    f.place_list.group.widget.doCallback();
    try expectText(sub, f.directory);

    const bytes = try fltk.png.encode(testing.allocator, &window.surface);
    defer testing.allocator.free(bytes);
    try x.tmp.dir.writeFile(testing.io, .{ .sub_path = "p.png", .data = bytes });
    const picture = try std.fs.path.join(testing.allocator, &.{ x.path, "p.png" });
    defer testing.allocator.free(picture);
    try f.preview.setFile(picture);
    try expect(f.preview.picture.image() != null);
    try app.check();
    // Broken, or not a file.
    try x.tmp.dir.writeFile(testing.io, .{ .sub_path = "p.png", .data = bytes[0..200] });
    try f.preview.setFile(picture);
    try expectEqual(null, f.preview.picture.image());
    try f.preview.setFile(sub);
    try expectText("", f.preview.info);
    try app.check();
    // Files are taken everywhere, but what is in the preview is no way into a directory.
    var r = f.preview.widget.rect;
    var up = f.preview.widget.parentWidget();
    while (up) |w| : (up = w.parentWidget()) if (w.asWindow() == null) {
        r.x += w.rect.x;
        r.y += w.rect.y;
    };
    const before = try testing.allocator.dupe(u8, f.directory);
    defer testing.allocator.free(before);
    try f.preview.setFile(x.path);
    const at = [2]i32{ r.x + 20, r.y + 20 };
    try expect(app.dragOver(window, at[0], at[1], .files));
    app.dragLeave();
    try carry(&s, window, at, .{ at[0] + 30, at[1] + 30 }, .{});
    try expectText(before, f.directory);
    try f.preview.setFile(sub);
    _ = f.show_preview.widget.setState(false);
    f.show_preview.widget.doCallback();
    try app.check();
    try expect(!f.preview.widget.visible());
}

fn comboWindow(s: *Setup, y: i32) !struct { *fltk.Window, *fltk.ComboBox } {
    const window: *fltk.Window = try .create(300, 300, "test");
    errdefer window.destroy();
    const b: *fltk.ComboBox = try .create(&window.group, .init(100, y, 120, 24), "&Size:");
    for ([_][]const u8{ "One", "T&wo @x", "Three" }) |name| try b.add(name);
    b.group.widget.setCallback(countCall, null);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    calls = 0;
    return .{ window, b };
}

test "combo box" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const b = try comboWindow(&s, 100);
    defer window.destroy();
    const t: Typist = .{ .s = &s, .window = window };
    try expect(b.input.widget.isFocused());
    try expectEqual(null, b.value());
    // The first one is below the field, although nothing is over it.
    try s.headless.click(window, 210, 112);
    try s.headless.click(window, 110, 124 + 20 + 9);
    try app.check();
    try expectText("T&wo @x", b.text());
    try expectEqual(1, b.value().?);
    try expectEqual(1, calls);
    try expect(b.group.widget.flags.changed);
    try expect(b.input.widget.isFocused());
    try expectText("T&wo @x", b.input.selected());
    // Typing replaces it, and is told about when the user is done.
    try typeText(&s, window, "One");
    try expectEqual(0, b.value().?);
    try typeText(&s, window, "x");
    try expectEqual(null, b.value());
    try expectEqual(1, calls);
    app.setFocus(null);
    try expectEqual(2, calls);
    _ = b.group.widget.takeFocus();
    // With the keys: down opens at the first, up at the last.
    try s.headless.post(window, .{ .key = .{ .key = .down, .down = true } });
    try t.key(.enter, .{});
    try expectText("One", b.text());
    try expectEqual(3, calls);
    try b.setText("other");
    try s.headless.post(window, .{ .key = .{ .key = .up, .down = true } });
    try t.key(.enter, .{});
    try expectText("Three", b.text());
    // Starts where it is, and escape leaves it.
    try s.headless.post(window, .{ .key = .{ .key = .up, .down = true } });
    try s.headless.post(window, .{ .key = .{ .key = .up, .down = true } });
    try t.key(.enter, .{});
    try expectEqual(1, b.value().?);
    try expectEqual(5, calls);
    try s.headless.post(window, .{ .key = .{ .key = .up, .down = true } });
    try t.key(.escape, .{});
    try expectEqual(5, calls);
    // The letter of the label.
    app.setFocus(null);
    try hold(&s, window, .char('s'), .{ .alt = true });
    try expect(b.input.widget.isFocused());
    try b.setValue(null);
    try expectText("", b.text());
    try b.setValue(7);
    try expectText("", b.text());
    // An item may go away with the whole window.
    b.clear();
    try t.key(.down, .{});
    try b.add("last");
    b.group.widget.callback = .{ .function = closeAll };
    try s.headless.post(window, .{ .key = .{ .key = .down, .down = true } });
    try t.key(.enter, .{});
    try expectEqual(0, window.group.children.items.len);
}

var popup_y: i32 = 0;
fn lookAtPopup(_: ?*anyopaque) void {
    for (app.windows.items) |w| if (w.kind == .popup) {
        popup_y = w.widget().rect.bottom();
    };
    fltk.app.modal().?.topWindow().?.group.clear();
}

test "a combo box at the bottom of the screen opens above" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const b = try comboWindow(&s, 100);
    defer window.destroy();
    const screen = app.screen(0, 0);
    window.widget().resize(.init(0, screen.bottom() - 130, 300, 130));
    b.group.widget.resize(.init(100, 100, 120, 24));
    try app.check();
    try app.addTimeout(0, .{ .function = lookAtPopup, .data = null });
    const y = window.widget().rect.y + b.group.widget.rect.y;
    try s.headless.click(window, 210, b.group.widget.rect.y + 12);
    try app.check();
    try expectEqual(y, popup_y);
}

fn expectRect(x: i32, y: i32, w: i32, h: i32, widget: *const fltk.Widget) !void {
    const r = widget.rect;
    try testing.expectEqualSlices(i32, &.{ x, y, w, h }, &.{ r.x, r.y, r.w, r.h });
}

fn sizedWidget(g: *fltk.Group, w: i32, h: i32) !*fltk.Widget {
    const new: *fltk.Widget = try .create(g, .{}, "");
    new.wanted = .{ .w = w, .h = h };
    return new;
}

test "packed group" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const p: *fltk.PackedGroup = try .create(&window.group, .{});
    const g = &p.group;
    const top = try sizedWidget(g, 50, 20);
    const center = try sizedWidget(g, 100, 60);
    const left = try sizedWidget(g, 30, 10);
    const bottom = try sizedWidget(g, 200, 10);
    const right = try sizedWidget(g, 5, 70);
    try p.pack(.left, left);
    try p.pack(.bottom, bottom);
    try p.pack(.right, right);
    try p.fill(center);
    p.spacing = 2;
    p.border = .{ .left = 1, .top = 2, .right = 3, .bottom = 4 };
    try window.group.setLayout(layout.column(&.{grow(p)}), .{ .border = 0 });
    try window.show();
    try app.check();
    // 30 + 200 wide, and the right one decides the height.
    try expectRect(0, 0, 4 + 30 + 2 + 200, 6 + 20 + 2 + 10 + 2 + 70, window.widget());
    try expectRect(1, 2, 232, 20, top);
    try expectRect(1, 24, 30, 82, left);
    try expectRect(33, 96, 200, 10, bottom);
    try expectRect(228, 24, 5, 70, right);
    try expectRect(33, 24, 193, 70, center);
    // The middle takes what a hidden one leaves, and all of the change.
    top.hide();
    try app.check();
    try expectRect(33, 2, 193, 92, center);
    window.widget().resize(.init(0, 0, 336, 210));
    try app.check();
    try expectRect(33, 2, 293, 192, center);
    // Too small for all of them.
    window.widget().resize(.init(0, 0, 20, 5));
    try app.check();
    for (g.children.items) |w| try expect(0 <= w.rect.w and 0 <= w.rect.h);
    center.destroy();
    try app.check();
    try expectEqual(6 + 70 + 2 + 10, (try g.widget.measure()).h);
}

test "bars that close" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const p: *fltk.PackedGroup = try .create(&window.group, .{});
    const top: *fltk.BarGroup = try .create(&p.group, .{}, "Top");
    const field: *fltk.Input = try .create(&top.group, .{}, "&Name:");
    try top.group.setLayout(layout.row(&.{grow(field)}), .{ .border = 1 });
    const side: *fltk.BarGroup = try .create(&p.group, .{}, "Side");
    const button: *fltk.Button = try .create(&side.group, .{}, "&Go");
    button.widget.setCallback(countCall, null);
    try p.pack(.left, side);
    try side.group.setLayout(layout.column(&.{grow(button)}), .{ .border = 1 });
    const center = try sizedWidget(&p.group, 100, 60);
    try p.fill(center);
    // One beside it in a layout.
    const other: *fltk.BarGroup = try .create(&window.group, .{}, "Other");
    _ = try sizedWidget(&other.group, 20, 20);
    try other.group.setLayout(layout.row(&.{grow(other.group.children.items[0])}), .{ .border = 0 });
    try window.group.setLayout(layout.column(&.{ grow(p), fixed(other) }), .{ .border = 0, .spacing = 0 });
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    calls = 0;
    const open_size = (try top.group.widget.measure()).h;
    try expectEqual(open_size, top.group.widget.rect.h);
    try expect(20 < open_size);
    try expectEqual(1 + top.strip + 1 + (try field.widget.labelMargins()).left, field.widget.rect.x);
    const center_h = center.rect.h;
    _ = field.widget.takeFocus();

    // A click on the strip closes it, and nothing in it has the focus then.
    try single(&s, window, 5, 10, .{});
    try expect(!top.is_open);
    try expect(!top.group.widget.containsOptional(app.focus()));
    try expectEqual(top.strip, top.group.widget.rect.h);
    try expectEqual(center_h + open_size - top.strip, center.rect.h);
    // The tab key does not go there.
    for (0..4) |_| {
        try press(&s, window, .tab, "");
        try expect(!top.group.widget.containsOptional(app.focus()));
    }
    // A shortcut for a button works while its bar is closed.
    try expect(side.setOpen(false));
    try expect(!side.setOpen(false));
    try app.check();
    try expectEqual(side.strip, side.group.widget.rect.w);
    try hold(&s, window, .char('g'), .{ .alt = true });
    try expectEqual(1, calls);
    try expect(!side.is_open);
    // One for a field has to show it.
    try hold(&s, window, .char('n'), .{ .alt = true });
    try expect(top.is_open and field.widget.isFocused());
    try expectEqual(open_size, top.group.widget.rect.h);
    // Leaving the strip before the release does nothing.
    try mouse(&s, window, 5, 10, true);
    try moveTo(&s, window, 60, 60);
    try mouse(&s, window, 60, 60, false);
    try expect(top.is_open);
    // Anywhere on the closed bar opens it.
    try expect(top.setOpen(false));
    try app.check();
    try single(&s, window, 60, 5, .{});
    try expect(top.is_open);

    const other_y = other.group.widget.rect.y;
    try expect(other.setOpen(false));
    try app.check();
    try expectEqual(other.strip, other.group.widget.rect.h);
    try expect(other_y < other.group.widget.rect.y);
    try expect(other.setOpen(true));
    try app.check();
    try expectEqual(other_y, other.group.widget.rect.y);
    top.group.widget.callback = .{ .function = destroyIt };
    try single(&s, window, 5, 10, .{});
    try expectEqual(1, p.group.children.items.len - 1);
}

test "a bar that is placed by coordinates" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    window.group.resizable = .all;
    const b: *fltk.BarGroup = try .create(&window.group, .init(0, 0, 200, 30), "Bar");
    const inside: *fltk.Widget = try .create(&b.group, .init(20, 5, 50, 20), "");
    try window.show();
    try app.check();
    try expectEqual(30, (try b.group.widget.measure()).h);
    try expect(b.setOpen(false));
    try app.check();
    try expectEqual(b.strip, b.group.widget.rect.h);
    // It must not grow back with the window.
    window.widget().resize(.init(0, 0, 300, 100));
    try app.check();
    try expectRect(0, 0, 300, b.strip, &b.group.widget);
    try expectRect(20, 5, 50, 20, inside);
    try expect(b.setOpen(true));
    try app.check();
    try expectRect(0, 0, 300, 30, &b.group.widget);
    try expectRect(20, 5, 50, 20, inside);
    try expectEqual(30, (try b.group.widget.measure()).h);
}

test "a bar with coordinates keeps the size it was made for" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const p: *fltk.PackedGroup = try .create(&window.group, .{});
    const packed_bar: *fltk.BarGroup = try .create(&p.group, .init(0, 0, 200, 30), "One");
    const upright: *fltk.BarGroup = try .create(&p.group, .init(0, 0, 40, 50), "Two");
    try p.pack(.left, upright);
    const below: *fltk.BarGroup = try .create(&window.group, .init(0, 0, 150, 26), "Three");
    try window.group.setLayout(layout.column(&.{ grow(p), fixed(below) }), .{ .border = 0, .spacing = 0 });
    try window.show();
    try app.check();
    const before = try window.widget().measure();
    try expectEqual(200, before.w);
    window.widget().resize(.init(0, 0, 500, 300));
    try app.check();
    for ([_]*fltk.BarGroup{ packed_bar, upright, below }) |b| {
        const size = try b.group.widget.measure();
        try expect(b.setOpen(false));
        try app.check();
        try expect(b.setOpen(true));
        try app.check();
        const after = try b.group.widget.measure();
        try expectEqual(size.w, after.w);
        try expectEqual(size.h, after.h);
    }
    const after = try window.widget().measure();
    try expectEqual(before.w, after.w);
    try expectEqual(before.h, after.h);
    window.widget().resize(.init(0, 0, 210, 120));
    try app.check();
    try expectRect(0, 0, 210, 30, &packed_bar.group.widget);
    try expectRect(0, 30, 40, 64, &upright.group.widget);
    // The label is a tooltip while there is no room for it.
    _ = upright.setOpen(false);
    try expectText("Two", upright.group.widget.tooltip);
    _ = upright.setOpen(true);
    try expectText("", upright.group.widget.tooltip);
}

test "status bar" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const bar: *fltk.StatusBar = try .create(&window.group, .{});
    try window.group.setLayout(layout.column(&.{fixed(bar)}), .{ .border = 0 });
    try window.show();
    try app.check();
    const size = window.widget().rect;
    const h: u32 = @intCast(size.h);
    const w: u32 = @intCast(size.w);
    try expectEqual(null, firstInk(window, 2, w - 2, 3, h - 3));
    try bar.set(.right, "{d}%", .{50});
    try app.check();
    try expectText("50%", bar.text(.right));
    try expect(w / 2 < firstInk(window, 2, w - 2, 3, h - 3).?);
    // It keeps its size with a text that is too long, and shows the right one.
    try bar.set(.left, "a text that is a lot longer than there is room for it", .{});
    try app.check();
    try expect(size.eql(window.widget().rect));
    try expect(firstInk(window, 2, w - 2, 3, h - 3).? < 12);
    try bar.set(.left, "", .{});
    try bar.set(.right, "", .{});
    try bar.set(.center, "x", .{});
    try app.check();
    try expect(@abs(@as(i32, @intCast(firstInk(window, 2, w - 2, 3, h - 3).?)) - @divTrunc(size.w, 2)) < 6);
}

fn textWindow(s: *Setup, w: i32, h: i32) !struct { *fltk.Window, *fltk.TextDisplay } {
    const window: *fltk.Window = try .create(w, h, "test");
    errdefer window.destroy();
    const d: *fltk.TextDisplay = try .createEditor(&window.group, .init(0, 0, w, h), "");
    d.group.widget.setCallback(countCall, null);
    d.group.widget.when = .{ .changed = true };
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    calls = 0;
    return .{ window, d };
}

test "editing in a text editor" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const d = try textWindow(&s, 300, 200);
    defer window.destroy();
    try expect(d.group.widget.isFocused());
    try typeText(&s, window, "one two");
    try press(&s, window, .enter, "");
    try press(&s, window, .tab, "");
    try typeText(&s, window, "three");
    try expectText("one two\n\tthree", d.text());
    try expectEqual(14, calls);
    try hold(&s, window, .left, ctrl);
    try expectEqual(9, d.cursor);
    try hold(&s, window, .left, .{ .ctrl = true, .shift = true });
    try expectText("two\n\t", d.selected());
    try hold(&s, window, .char('x'), ctrl);
    try expectText("one three", d.text());
    try hold(&s, window, .char('v'), ctrl);
    try hold(&s, window, .char('v'), ctrl);
    try expectText("one two\n\ttwo\n\tthree", d.text());
    for (0..2) |_| try hold(&s, window, .char('z'), ctrl);
    try expectText("one three", d.text());
    try hold(&s, window, .char('y'), ctrl);
    try expectText("one two\n\tthree", d.text());
    while (0 < d.buffer.done) try hold(&s, window, .char('z'), ctrl);
    try expectText("", d.text());
    try hold(&s, window, .char('z'), ctrl);

    try d.setText("a\u{e9}c\nxy");
    try hold(&s, window, .home, ctrl);
    try press(&s, window, .right, "");
    try press(&s, window, .delete, "");
    try expectText("ac\nxy", d.text());
    // Replacing what is there, but not the end of the line.
    try press(&s, window, .insert, "");
    try typeText(&s, window, "123");
    try expectText("a123\nxy", d.text());
    try press(&s, window, .insert, "");
    try press(&s, window, .down, "");
    try expectEqual(d.buffer.len(), d.cursor);
    // Going back up it stays in the same column.
    try press(&s, window, .up, "");
    try expectEqual(4, d.cursor);
    try hold(&s, window, .char('a'), ctrl);
    try expectText(d.text(), d.selected());
    try press(&s, window, .backspace, "");
    try expectText("", d.text());
    // Only to be read.
    const count = calls;
    d.editable = false;
    try d.setText("fixed");
    try typeText(&s, window, "x");
    try press(&s, window, .enter, "");
    try press(&s, window, .delete, "");
    try hold(&s, window, .char('v'), ctrl);
    try expectText("fixed", d.text());
    try expectEqual(count, calls);
    // The callback may destroy it.
    d.editable = true;
    d.cursor_callback = null;
    d.group.widget.callback = .{ .function = destroyIt };
    try typeText(&s, window, "x");
    try expectEqual(0, window.group.children.items.len);
}

test "the mouse in a text" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const d = try textWindow(&s, 300, 100);
    defer window.destroy();
    try d.setText("some words here\nand (more) here\nlast\n" ++ "a\nb\nc\nd\ne\nf\ng\nh\ni\nj\nk\nl\nm\nn\no\n");
    try app.check();
    const letter = d.looks[0].ascii['a'];
    const x0 = d.area.view.x + 3;
    const y0 = d.area.view.y + 5;
    const at = struct {
        fn f(x: i32, w: f32, column: f32) i32 {
            return x + @as(i32, @intFromFloat(w * column));
        }
    }.f;
    try single(&s, window, at(x0, letter, 5.2), y0, .{});
    try expectEqual(5, d.cursor);
    // The second and third click select words and lines.
    for ([_][]const u8{ "words", "some words here\n" }) |wanted| {
        for ([_]bool{ true, false }) |down| try mouse(&s, window, at(x0, letter, 5.2), y0, down);
        try expectText(wanted, d.selected());
    }
    try single(&s, window, at(x0, letter, 2.1), y0, .{});
    try single(&s, window, at(x0, letter, 3.1), y0 + d.line_height, shift);
    try expectText("me words here\nand", d.selected());
    try expectText("me words here\nand", s.headless.clipboards.get(.primary).items);
    // The middle button puts it somewhere else.
    try moveTo(&s, window, x0, y0 + 2 * d.line_height);
    for ([_]bool{ true, false }) |down| try s.headless.post(window, .{ .button = .{ .at = .{ .x = x0, .y = y0 + 2 * d.line_height }, .button = .middle, .down = down, .time_ms = 9000 } });
    try app.check();
    try expectText("me words here", d.buffer.lineText(2));
    try expectText("andlast", d.buffer.lineText(3));
    // Below the edge it goes on scrolling.
    try expectEqual(0, d.area.y);
    try hold(&s, window, .home, ctrl);
    try single(&s, window, x0, y0, .{});
    try mouse(&s, window, x0, y0, true);
    try moveTo(&s, window, x0, 130);
    const first = d.area.y;
    for (0..5) |_| try app.wait(0.06);
    try expect(first < d.area.y);
    try expect(d.mark < d.cursor);
    try mouse(&s, window, x0, 130, false);
    const stopped = d.area.y;
    try app.wait(0.06);
    try expectEqual(stopped, d.area.y);
    // The wheel, and a key brings the cursor back.
    try wheel(&s, window, 50, 50, -100);
    try expectEqual(0, d.area.y);
    try hold(&s, window, .end, ctrl);
    try expect(0 < d.area.y);
    try expectEqual(d.area.content.h - d.area.view.h, d.area.y);
}

/// Everything after a "<" is in a comment, until a ">" on any line.
fn comments(_: ?*anyopaque, state: u32, line: []const u8, styles: []u8) u32 {
    var inside = state;
    for (line, styles) |c, *style| {
        styled += 1;
        if (c == '<') inside = 1;
        style.* = @intCast(inside);
        if (c == '>') inside = 0;
    }
    return inside;
}
var styled: usize = 0;

test "two displays of a text that changes at random" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var buffer: fltk.TextBuffer = .init(testing.allocator);
    defer buffer.deinit();
    const window: *fltk.Window = try .create(400, 150, "test");
    defer window.destroy();
    const styles = [_]fltk.TextDisplay.TextStyle{.{ .color = .red, .font = .courier_bold }};
    const wide = [_]fltk.TextDisplay.TextStyle{.{ .size = 17, .font = .helvetica_bold, .underline = true }};
    var all: [3]*fltk.TextDisplay = undefined;
    for (&all, 0..) |*d, i| {
        d.* = try .createEditor(&window.group, .init(@intCast(130 * i), 0, 130, 150), "");
        try d.*.setBuffer(&buffer);
    }
    all[1].setWrap(true, 0);
    all[1].setHighlighter(.{ .function = comments }, &styles);
    all[2].setWrap(true, 9);
    all[2].setHighlighter(.{ .function = comments }, &wide);
    try window.show();
    var prng: std.Random.DefaultPrng = .init(3);
    const random = prng.random();
    for (0..700) |round| {
        const d = all[random.uintLessThan(usize, 3)];
        const start = random.uintAtMost(usize, buffer.len());
        const end = @min(buffer.len(), start + random.uintLessThan(usize, if (2000 < buffer.len()) 300 else 20));
        var new: [30]u8 = undefined;
        const n = random.uintLessThan(usize, new.len);
        for (new[0..n]) |*c| c.* = "abcdef  \n\t<>\x01"[random.uintLessThan(usize, 13)];
        // Also pieces of characters.
        if (8 < n and round % 4 == 0) new[1..8].* = "\u{e9}\u{20ac}\xff\xe2".*;
        switch (random.uintLessThan(u8, 10)) {
            0 => _ = try buffer.undo(),
            1 => _ = try buffer.redo(),
            2 => try d.append(new[0..n]),
            3, 4 => try buffer.replace(start, end, new[0..n]),
            else => try d.replace(start, end, new[0..n]),
        }
        // Several changes at once, too.
        if (round % 3 == 0) continue;
        if (round % 40 == 1) window.widget().resize(.init(0, 0, random.intRangeLessThan(i32, 300, 500), 150));
        try app.check();
        for (all) |v| {
            try expect(v.cursor <= buffer.len() and v.mark <= buffer.len());
            try v.expectConsistent(random);
        }
    }
}

test "a text of many lines" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const d = try textWindow(&s, 400, 200);
    defer window.destroy();
    const styles = [_]fltk.TextDisplay.TextStyle{.{ .color = .red }};
    d.setHighlighter(.{ .function = comments }, &styles);
    var long: std.ArrayList(u8) = .empty;
    defer long.deinit(testing.allocator);
    const lines = 100_000;
    for (0..lines) |i| try long.print(testing.allocator, "This is line {d}.\n", .{i});
    styled = 0;
    try d.setText(long.items);
    try app.check();
    // Only a few of the lines were looked at.
    try expect(styled < 10_000);
    try expectEqual(lines + 1, d.rowCount());
    try hold(&s, window, .end, ctrl);
    try expectEqual(d.area.content.h - d.area.view.h, d.area.y);
    try expect(long.items.len / 2 < styled);
    // Now it is known for all of them, and stays so.
    styled = 0;
    try typeText(&s, window, "x");
    try d.buffer.insert(0, "first\n");
    try app.check();
    try expect(styled < 10_000);
    // The part that is seen stays the same.
    try expectEqual(d.area.content.h - d.area.view.h, d.area.y);
    // A comment that changes all of them.
    try d.buffer.insert(0, "<");
    try app.check();
    try expect(long.items.len / 2 < styled);
    // Without wrapping every line it is still known how many rows there are.
    d.setHighlighter(null, &.{});
    d.setWrap(true, 12);
    try app.check();
    try expectEqual(2 * lines + 2, d.rowCount());
    try d.insert("y");
    try app.check();
    try expectEqual(2 * lines + 2, d.rowCount());
}

test "a change above does not move what is seen" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const d = try textWindow(&s, 300, 100);
    defer window.destroy();
    for (0..50) |i| try d.buffer.insert(d.buffer.len(), if (i % 2 == 0) "even\n" else "a line that is a bit longer than the others, and wraps\n");
    for ([_]bool{ false, true }) |wraps| {
        d.setWrap(wraps, 0);
        try app.check();
        d.area.scrollTo(0, 20 * d.line_height + 5);
        try app.check();
        const at = d.lineOfRow(20);
        const start = d.buffer.lineStart(at.line);
        try d.buffer.insert(0, "one\ntwo\n");
        try app.check();
        const now = d.lineOfRow(@intCast(@divTrunc(d.area.y, d.line_height)));
        try expectEqual(start + 8, d.buffer.lineStart(now.line));
        try expectEqual(@as(i32, 5), @mod(d.area.y, d.line_height));
        // Another width.
        window.widget().resize(.init(0, 0, 300, 100));
        d.group.widget.resize(.init(0, 0, 200, 100));
        try app.check();
        try expectEqual(now.line, d.lineOfRow(@intCast(@divTrunc(d.area.y, d.line_height))).line);
        d.group.widget.resize(.init(0, 0, 300, 100));
    }
}

test "a log stays at its end" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const d: *fltk.TextDisplay = try .create(&window.group, .{}, "");
    d.rows = 5;
    d.columns = 20;
    d.showLineNumbers(true);
    try window.group.setLayout(layout.column(&.{grow(d)}), .{ .border = 0 });
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    const size = window.widget().rect;
    try expectEqual((try d.group.widget.measure()).h, size.h);
    for (0..1200) |_| try d.append("message\n");
    try app.check();
    try expectEqual(d.area.content.h - d.area.view.h, d.area.y);
    // It does not grow with the text.
    try expect(size.eql(window.widget().rect));
    try expectEqual(size.w, (try window.widget().measure()).w);
    try d.append("message\n");
    try app.check();
    try expectEqual(d.area.content.h - d.area.view.h, d.area.y);
    // Not if the user looks at something else. The keys scroll.
    try expect(d.group.widget.takeFocus());
    try press(&s, window, .home, "");
    try expectEqual(0, d.area.y);
    try press(&s, window, .down, "");
    try expectEqual(d.line_height, d.area.y);
    try d.append("message\n");
    try app.check();
    try expectEqual(d.line_height, d.area.y);
    // Finding, which selects.
    try expect(d.findNext("SAGE", .{}));
    try expectEqual(3, d.mark);
    try expect(d.findNext("SAGE", .{ .backwards = true }) == false);
    try d.append("a line that is wider than the display is\n");
    try expect(d.findNext("display", .{}));
    try app.check();
    try expect(0 < d.area.x);
    try expect(d.area.horizontal_bar.slider.widget.visible());
}

test "the keys and the mouse in wrapped lines" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const d = try textWindow(&s, 300, 100);
    defer window.destroy();
    try d.setText("aaaa bbbb cccc\nd");
    d.setWrap(true, 6);
    try app.check();
    try expectEqual(4, d.rowCount());
    // Right of the first row, which is not the start of the second one.
    try single(&s, window, 200, d.area.view.y + 5, .{});
    try expectEqual(4, d.cursor);
    try expectEqual(0, (try d.placeOf(d.cursor)).row);
    try press(&s, window, .down, "");
    try expectEqual(9, d.cursor);
    try press(&s, window, .down, "");
    try expectEqual(14, d.cursor);
    try press(&s, window, .down, "");
    try expectEqual(16, d.cursor);
    try press(&s, window, .up, "");
    try expectEqual(14, d.cursor);
    try press(&s, window, .home, "");
    try expectEqual(0, d.cursor);
    // A word that is too long is broken anywhere.
    try d.setText("abcdefghijklmnop");
    try app.check();
    try expectEqual(3, d.rowCount());
}

test "a text before it is laid out" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const d = try textWindow(&s, 300, 100);
    defer window.destroy();
    // Nothing was measured for this one.
    const other: *fltk.TextDisplay = try .create(&window.group, .{}, "");
    try other.setText("one two three\nfour");
    other.setWrap(true, 5);
    try expectEqual(3, (try other.placeOf(16)).row);
    try expectEqual(16, try other.placeIn(3, (try other.placeOf(16)).x));
    other.group.widget.destroy();

    try d.setText("one two three\n\nx\ny\nz");
    d.setWrap(true, 5);
    try app.check();
    const styles = [_]fltk.TextDisplay.TextStyle{.{ .color = .red }};
    d.setHighlighter(.{ .function = comments }, &styles);
    try press(&s, window, .down, "");
    try expectEqual(4, d.cursor);
    d.setHighlighter(null, &.{});
    d.setWrap(true, 0);
    try single(&s, window, 200, d.area.view.y + 5, .{});
    try expectEqual(13, d.cursor);
    // Several events before the next layout.
    try hold(&s, window, .end, ctrl);
    try d.replace(1, d.buffer.len(), "");
    for (0..2) |_| try s.headless.post(window, .{ .key = .{ .key = .up, .text = "", .down = true } });
    try app.check();
    try expectEqual(0, d.cursor);
    // A piece of a character at the end of a line.
    try d.setText("ab\xe2\x82\nc\xff");
    try app.check();
    try hold(&s, window, .end, ctrl);
    try expectEqual(d.buffer.len(), d.cursor);
    // One step for each broken byte.
    for (0..5) |_| try press(&s, window, .left, "");
    try expectEqual(2, d.cursor);
}

fn swallowUp(_: *fltk.TextDisplay, data: ?*anyopaque) bool {
    const count: *u32 = @ptrCast(@alignCast(data));
    count.* += 1;
    return app.current.key == .up;
}

test "hooks of a text editor" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const d = try textWindow(&s, 300, 100);
    defer window.destroy();
    try d.setText("a\nb");
    try app.check();
    var count: u32 = 0;
    d.key_hook = swallowUp;
    d.key_hook_data = &count;
    try hold(&s, window, .end, ctrl);
    try press(&s, window, .up, "");
    try expectEqual(3, d.cursor);
    try expectEqual(2, count);
    d.key_hook = null;
    // Told when it moves, but not if it stays.
    calls = 0;
    d.cursor_callback = .{ .function = countCall };
    try press(&s, window, .up, "");
    try expectEqual(1, calls);
    try hold(&s, window, .home, ctrl);
    try hold(&s, window, .home, ctrl);
    try expect(calls <= 2);
    d.cursor_callback = null;
    // What is marked moves with the text.
    d.highlight(2, 3);
    try d.buffer.insert(0, "xx");
    try expectEqual([2]usize{ 4, 5 }, d.highlighted);
    // Its callback may destroy it when something is pasted.
    d.select(0, 2);
    try hold(&s, window, .char('c'), ctrl);
    d.group.widget.callback = .{ .function = destroyIt };
    try hold(&s, window, .char('v'), ctrl);
    try expectEqual(0, window.group.children.items.len);
}

fn dialWindow(s: *Setup, look: fltk.Dial.Look) !struct { *fltk.Window, *fltk.Dial } {
    const window: *fltk.Window = try .create(200, 120, "test");
    errdefer window.destroy();
    const d: *fltk.Dial = try .create(look, &window.group, .init(0, 0, 101, 101), "");
    d.setRange(0, 100, 0);
    d.widget.setCallback(countCall, null);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    calls = 0;
    return .{ window, d };
}

test "dial" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const d = try dialWindow(&s, .knob);
    defer window.destroy();
    const near = std.testing.expectApproxEqAbs;
    // Lower left, left, top, right and lower right, also from the other end.
    const places = [_]struct { i32, i32, f64 }{
        .{ 20, 80, 0 }, .{ 10, 50, 100.0 / 6.0 }, .{ 50, 10, 50 }, .{ 90, 50, 500.0 / 6.0 }, .{ 80, 80, 100 }, .{ 20, 80, 0 }, .{ 80, 80, 100 },
        // Between the ends.
        .{ 45, 90, 0 }, .{ 55, 90, 100 },
    };
    for (places) |p| {
        try single(&s, window, p[0], p[1], .{});
        try near(p[2], d.value(), 0.01);
    }
    // The first one was there already.
    try expectEqual(places.len - 1, calls);
    // Dragging on past an end stays there.
    try single(&s, window, 20, 80, .{});
    try mouse(&s, window, 20, 80, true);
    for ([_][2]i32{ .{ 45, 90 }, .{ 55, 90 }, .{ 78, 80 } }) |to| {
        try moveTo(&s, window, to[0], to[1]);
        try expectEqual(0, d.value());
    }
    try moveTo(&s, window, 10, 50);
    try near(100.0 / 6.0, d.value(), 0.01);
    // The center says nothing.
    try moveTo(&s, window, 50, 50);
    try near(100.0 / 6.0, d.value(), 0.01);
    try mouse(&s, window, 50, 50, false);
    // The other way around.
    d.first_angle = 315;
    d.last_angle = 45;
    try single(&s, window, 80, 80, .{});
    try near(0, d.value(), 0.01);
    try single(&s, window, 10, 50, .{});
    try near(500.0 / 6.0, d.value(), 0.01);
    d.first_angle = 45;
    d.last_angle = 315;
    // Keys and the wheel.
    d.setRange(0, 100, 1);
    d.setValue(50);
    try expect(d.widget.takeFocus());
    try press(&s, window, .up, "");
    try expectEqual(51, d.value());
    try press(&s, window, .home, "");
    try expectEqual(0, d.value());
    try wheel(&s, window, 50, 20, -1);
    try expectEqual(1, d.value());
    // A range that is empty, or has no end.
    d.setRange(5, 5, 0);
    d.setValue(5);
    try single(&s, window, 90, 50, .{});
    try expectEqual(5, d.value());
    d.setRange(0, std.math.inf(f64), 1);
    try press(&s, window, .end, "");
    try expectEqual(5, d.value());
    try app.check();
}

test "a dial points to its value" {
    for ([_]fltk.Dial.Look{ .knob, .line, .fill }) |look| {
        var s: Setup = undefined;
        try s.start();
        defer fltk.deinit();
        const window, const d = try dialWindow(&s, look);
        defer window.destroy();
        try d.widget.setStyle(.selection_color, .black);
        // Ink at the left, the top and the right, without the edge.
        const parts = [_]fltk.Rectangle{ .init(12, 42, 25, 17), .init(42, 12, 17, 25), .init(64, 42, 25, 17) };
        for ([_]f64{ 100.0 / 6.0, 50, 500.0 / 6.0 }, 0..) |v, i| {
            d.setValue(v);
            try app.check();
            for (parts, 0..) |part, k| {
                const ink = try countDark(window, part);
                // The pie has all up to the value, and half of the last part.
                const wanted = if (look == .fill) k <= i else k == i;
                try expectEqual(wanted, 15 < ink);
            }
        }
    }
}

test "dials and clocks stay round" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 200, "test");
    defer window.destroy();
    const d: *fltk.Dial = try .create(.knob, &window.group, .init(0, 0, 200, 50), "");
    const k: *fltk.Clock = try .create(&window.group, .init(0, 100, 50, 100), "");
    k.setTime(.{});
    try window.show();
    try app.check();
    // The edges are at the sides of a square in the middle.
    const edge = firstInk(window, 0, 200, 24, 26).?;
    try expect(75 <= edge and edge <= 77);
    try expect(try countDark(window, .init(0, 100, 50, 25)) == 0);
    try expect(0 < try countDark(window, .init(0, 125, 50, 50)));
    // The mouse goes by the same center.
    try single(&s, window, 100, 3, .{});
    try std.testing.expectApproxEqAbs(0.5, d.value(), 0.01);
}

test "thumb wheel" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 200, "test");
    defer window.destroy();
    const inf = std.math.inf(f64);
    const across: *fltk.ThumbWheel = try .create(.horizontal, &window.group, .init(0, 0, 100, 20), "");
    const upright: *fltk.ThumbWheel = try .create(.vertical, &window.group, .init(0, 50, 20, 100), "");
    across.setRange(-inf, inf, 0.5);
    upright.setRange(-inf, inf, 1);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    // It has no place for a value, so a click changes nothing.
    try single(&s, window, 70, 10, .{});
    try expectEqual(0, across.value());
    try dragTo(&s, window, 50, 10, 60, 10);
    try expectEqual(5, across.value());
    // From there on, and past the edge.
    try dragTo(&s, window, 50, 10, 190, 10);
    try expectEqual(75, across.value());
    try dragTo(&s, window, 10, 100, 10, 90);
    try expectEqual(10, upright.value());
    try expect(upright.widget.takeFocus());
    try press(&s, window, .up, "");
    try expectEqual(11, upright.value());
    try press(&s, window, .home, "");
    try expectEqual(11, upright.value());
    // A long one does not show the back of the wheel.
    window.widget().resize(.init(0, 0, 1600, 200));
    across.widget.resize(.init(0, 0, 1500, 20));
    for (0..24) |i| {
        across.setValue(@as(f64, @floatFromInt(i)) * 7);
        try app.check();
        var ridges: u32 = 0;
        for (4..1496) |x| ridges += @intFromBool(window.surface.at(@intCast(x), 10) == fltk.Color.gray33.pixel() and window.surface.at(@intCast(x - 1), 10) != fltk.Color.gray33.pixel());
        try expect(12 <= ridges and ridges <= 18);
    }
    // Any value can be drawn.
    for ([_]f64{ -1e300, 1e300, -3, inf, std.math.nan(f64) }) |v| {
        across.setValue(v);
        try app.check();
    }
}

test "a slider with a field" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 200, "test");
    defer window.destroy();
    const v: *fltk.ValueSlider = try .create(.horizontal, &window.group, .init(50, 0, 250, 24), "&Size:");
    try v.setRange(0, 100, 1);
    v.group.widget.setCallback(countCall, null);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    calls = 0;
    const r = v.slider.widget.rect;
    try expect(120 <= r.w);
    // Only the field gets the focus.
    try expect(v.input.widget.isFocused());
    try single(&s, window, 50 + r.right() - 2, 12, .{});
    try expectEqual(100, v.value());
    try expectText("100", v.input.text());
    try expectEqual(1, calls);
    try press(&s, window, .down, "");
    try expectText("99", v.input.text());
    try expectEqual(2, calls);
    try hold(&s, window, .char('a'), ctrl);
    try hold(&s, window, .home, .{ .shift = true });
    v.input.select(0, v.input.text().len);
    try typeText(&s, window, "7");
    try expectEqual(7, v.value());
    try expectEqual(3, calls);
    try typeText(&s, window, "5");
    try expectEqual(75, v.value());
    try expectEqual(4, calls);
    // Only at the end.
    v.group.widget.when = .{ .release = true };
    try mouse(&s, window, 50 + r.x + 60, 12, true);
    try moveTo(&s, window, 50 + r.x + 40, 12);
    try moveTo(&s, window, 50 + r.x + 30, 12);
    try expectEqual(4, calls);
    try mouse(&s, window, 50 + r.x + 30, 12, false);
    try expectEqual(5, calls);
    try press(&s, window, .up, "");
    try expectEqual(6, calls);
    // The one at the end may destroy it.
    v.group.widget.setCallback(destroyIt, null);
    try single(&s, window, 50 + r.right() - 2, 12, .{});
    try expectEqual(0, window.group.children.items.len);
}

test "a repeating button" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const b: *fltk.Button = try .createRepeat(&window.group, .init(0, 0, 50, 20), "&More");
    b.repeats = .{ .first = 0.03, .next = 0.01 };
    b.widget.setCallback(countCall, null);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    calls = 0;
    try mouse(&s, window, 10, 10, true);
    try expectEqual(1, calls);
    for (0..10) |_| try app.wait(0.02);
    try expect(3 < calls);
    // Not while the mouse is somewhere else.
    try moveTo(&s, window, 100, 50);
    var before = calls;
    for (0..3) |_| try app.wait(0.02);
    try expectEqual(before, calls);
    try moveTo(&s, window, 10, 10);
    try expect(before < calls);
    try mouse(&s, window, 10, 10, false);
    before = calls;
    for (0..3) |_| try app.wait(0.02);
    try expectEqual(before, calls);
    try hold(&s, window, .char('m'), .{ .alt = true });
    try expectEqual(before + 1, calls);
    // Hiding it stops it.
    try mouse(&s, window, 10, 10, true);
    b.widget.hide();
    before = calls;
    for (0..3) |_| try app.wait(0.02);
    try expectEqual(before, calls);
    try mouse(&s, window, 10, 10, false);
    b.widget.show();
    // The callback may destroy it when it repeats.
    try mouse(&s, window, 10, 10, true);
    b.widget.setCallback(destroyIt, null);
    for (0..5) |_| try app.wait(0.02);
    try expectEqual(0, window.group.children.items.len);
    try mouse(&s, window, 10, 10, false);
}

test "a button that goes through its items" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const m: *fltk.Menu = try .create(.cycle, &window.group, .init(50, 0, 80, 24), "C&ycle:");
    var all: [4]*fltk.Widget = undefined;
    for (&all, [_][]const u8{ "One", "Two", "Three", "Four" }) |*item, name| item.* = try m.add(name, null, null);
    all[1].deactivate();
    all[2].hide();
    m.widget().setCallback(countCall, null);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    calls = 0;
    try expectEqual(0, m.value());
    try single(&s, window, 60, 10, .{});
    try expectEqual(3, m.value());
    try expectEqual(1, calls);
    try single(&s, window, 60, 10, .{});
    try expectEqual(0, m.value());
    try single(&s, window, 60, 10, shift);
    try expectEqual(3, m.value());
    for ([_]bool{ true, false }) |down| try s.headless.post(window, .{ .button = .{ .at = .{ .x = 60, .y = 10 }, .button = .right, .down = down, .time_ms = 9000 } });
    try app.check();
    try expectEqual(0, m.value());
    try single(&s, window, 60, 10, shift);
    // Not if it is let go somewhere else.
    try dragTo(&s, window, 60, 10, 150, 50);
    try expectEqual(3, m.value());
    all[1].activate();
    try expect(m.widget().takeFocus());
    try press(&s, window, .up, "");
    try expectEqual(1, m.value());
    try hold(&s, window, .char('y'), .{ .alt = true });
    try expectEqual(3, m.value());
    try expectEqual(7, calls);
    // With nothing else to choose.
    for (all[0..3]) |item| item.hide();
    try single(&s, window, 60, 10, .{});
    try expectEqual(7, calls);
    all[0].show();
    m.widget().setCallback(destroyIt, null);
    try single(&s, window, 60, 10, .{});
    try expectEqual(0, window.group.children.items.len);
}

test "buttons with a light, and flat ones" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const light: *fltk.Button = try .createLight(&window.group, .init(0, 0, 80, 24), "Light");
    const flat: *fltk.Button = try .createHighlight(&window.group, .init(0, 50, 80, 24), "Flat");
    try window.show();
    try app.check();
    const yellow = fltk.Color.yellow.pixel();
    try expect(window.surface.at(11, 12) != yellow);
    try single(&s, window, 40, 12, .{});
    try expect(light.value());
    try expectEqual(yellow, window.surface.at(11, 12));
    try single(&s, window, 40, 12, .{});
    try expect(!light.value());
    // As radio buttons.
    var pair: [2]*fltk.Button = undefined;
    for (&pair, 0..) |*b, i| {
        b.* = try .createLight(&window.group, .init(100, @intCast(25 * i), 80, 24), "One");
        b.*.widget.type = .radio;
    }
    try single(&s, window, 140, 12, .{});
    try expect(pair[0].value());
    try single(&s, window, 140, 37, .{});
    try expect(pair[1].value() and !pair[0].value());
    for (pair) |b| b.widget.destroy();
    // The edge only appears below the mouse.
    try moveTo(&s, window, 190, 90);
    const behind = window.surface.at(100, 60);
    try expectEqual(behind, window.surface.at(0, 60));
    try moveTo(&s, window, 40, 60);
    try expect(flat.widget.flags.highlight);
    try expect(window.surface.at(0, 60) != behind);
}

test "clock" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(120, 120, "test");
    defer window.destroy();
    const k: *fltk.Clock = try .create(&window.group, .init(0, 0, 113, 113), "");
    try k.widget.setStyle(.selection_color, .black);
    k.setTime(.{ .hour = 15 });
    try window.show();
    try app.check();
    // Around the middle, up to the end of the short hand, and past that.
    const right: fltk.Rectangle = .init(62, 53, 16, 7);
    const left: fltk.Rectangle = .init(35, 53, 14, 7);
    const above: fltk.Rectangle = .init(54, 22, 6, 12);
    const below: fltk.Rectangle = .init(54, 80, 6, 12);
    const far_right: fltk.Rectangle = .init(86, 53, 7, 7);
    const ink = struct {
        fn f(window_: *fltk.Window, r: fltk.Rectangle) !bool {
            return 5 < try countDark(window_, r);
        }
    }.f;
    try expect(try ink(window, right) and try ink(window, above));
    try expect(!try ink(window, left) and !try ink(window, below) and !try ink(window, far_right));
    k.setTime(.{ .hour = 21, .minute = 30, .second = 30 });
    try app.check();
    try expect(try ink(window, left) and try ink(window, below));
    try expect(!try ink(window, right) and !try ink(window, above));
    // The time of the system goes on, but not if the window is hidden.
    k.run();
    try app.check();
    const first = k.time;
    const done = struct {
        fn f(data: ?*anyopaque) void {
            const flag: *bool = @ptrCast(@alignCast(data.?));
            flag.* = true;
        }
    }.f;
    var late = false;
    try app.addTimeout(1.3, .{ .function = done, .data = &late });
    while (!late) try app.wait(null);
    try expect(!std.meta.eql(first, k.time));
    try expect(k.time.hour < 24 and k.time.minute < 60 and k.time.second < 61);
}

test "one page at a time" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const z: *fltk.WizardGroup = try .create(&window.group, .{});
    try window.group.setLayout(layout.column(&.{grow(z)}), .{ .border = 0 });
    try expectEqual(null, z.value());
    z.next();
    var buttons: [3]*fltk.Button = undefined;
    var pages: [3]*fltk.Group = undefined;
    for (&pages, &buttons, [_][]const u8{ "A", "B is wider\nand higher", "C" }) |*page, *b, name| {
        page.* = try .create(&z.group, .{}, "");
        b.* = try .createReturn(page.*, .{}, name);
        b.*.widget.setCallback(countCall, null);
        try page.*.setLayout(layout.column(&.{fixed(b.*)}), .{});
    }
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    calls = 0;
    try expectEqual(0, z.value());
    const size = window.widget().rect;
    const largest = try pages[1].widget.measure();
    try expect(largest.w <= size.w and largest.h <= size.h);
    try expect(buttons[0].widget.takeFocus());
    z.previous();
    try expectEqual(0, z.value());
    z.next();
    try app.check();
    try expectEqual(1, z.value());
    // The focus went along.
    try expect(buttons[1].widget.isFocused());
    try expect(size.eql(window.widget().rect));
    // Only the button that can be seen gets the enter key.
    app.setFocus(null);
    buttons[1].widget.setCallback(destroyNothing, null);
    try press(&s, window, .enter, "");
    try expectEqual(0, calls);
    z.next();
    z.next();
    try expectEqual(2, z.value());
    try app.check();
    try press(&s, window, .enter, "");
    try expectEqual(1, calls);
}
fn destroyNothing(_: *fltk.Widget, _: ?*anyopaque) void {}

test "an upright slider with a field, and the enter key" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 200, "test");
    defer window.destroy();
    const v: *fltk.ValueSlider = try .create(.vertical, &window.group, .init(0, 0, 60, 180), "");
    try v.setRange(0, 10, 1);
    v.group.widget.setCallback(countCall, null);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    const r = v.slider.widget.rect;
    try expect(r.bottom() <= v.input.widget.rect.y);
    try dragTo(&s, window, 30, r.bottom() - 6, 30, r.y + 2);
    try expectEqual(10, v.value());
    try expectText("10", v.input.text());
    v.group.widget.when = .{ .enter_key = true };
    calls = 0;
    v.input.select(0, v.input.text().len);
    try typeText(&s, window, "4");
    try expectEqual(0, calls);
    try press(&s, window, .enter, "");
    try expectEqual(1, calls);
    try expectEqual(4, v.value());
}

fn inputWindow(s: *Setup) !struct { *fltk.Window, *fltk.Input } {
    const window: *fltk.Window = try .create(300, 100, "test");
    errdefer window.destroy();
    const i: *fltk.Input = try .createNumeric(&window.group, .init(0, 0, 200, 24), "");
    i.widget.setCallback(countCall, null);
    i.widget.when = .{ .changed = true };
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    calls = 0;
    return .{ window, i };
}

test "keys, the wheel and the mouse change digits" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const i = try inputWindow(&s);
    defer window.destroy();
    try i.setText("a 19.5 b");
    i.select(3, 3);
    try press(&s, window, .up, "");
    try expectText("a 20.5 b", i.text());
    try expectText("0", i.selected());
    try expectEqual(1, calls);
    // One undo takes it back, another one brings it again.
    try i.undo();
    try expectText("a 19.5 b", i.text());
    try i.undo();
    try expectText("a 20.5 b", i.text());
    i.select(3, 4);
    calls = 1;
    // The selected digit is the one that goes on.
    for (0..2) |_| try press(&s, window, .down, "");
    try expectText("a 18.5 b", i.text());
    try expectEqual(3, calls);
    // Changes to the same digits are one step, as with typing.
    try i.undo();
    try expectText("a 20.5 b", i.text());
    try i.setText("0.5");
    i.select(0, 0);
    calls = 0;
    try wheel(&s, window, 20, 10, -0.5);
    try expectEqual(0, calls);
    try wheel(&s, window, 20, 10, -0.5);
    try expectText("1.5", i.text());
    try expectEqual(1, calls);
    // The value is always the same as with the keys.
    try press(&s, window, .down, "");
    try press(&s, window, .down, "");
    try expectText("-1.5", i.text());

    // Dragging with alt: five pixels a step, one call for each event.
    try i.setText("10");
    calls = 0;
    const alt: fltk.event.Modifiers = .{ .alt = true };
    try s.headless.post(window, .{ .button = .{ .at = .{ .x = 5, .y = 10, .modifiers = alt }, .button = .left, .down = true, .time_ms = 0 } });
    try app.check();
    try expectText("", i.selected());
    i.select(1, 1);
    try s.headless.post(window, .{ .pointer_move = .{ .x = 5 + 17, .y = 10, .modifiers = alt } });
    try app.check();
    try expectText("13", i.text());
    try expectEqual(1, calls);
    try s.headless.post(window, .{ .button = .{ .at = .{ .x = 5, .y = 10, .modifiers = alt }, .button = .left, .down = false, .time_ms = 0 } });
    try app.check();

    i.accepts = .integer;
    try i.setText("7");
    i.select(1, 1);
    try press(&s, window, .up, "");
    try expectText("8", i.text());
    // Nothing to change, and nothing that may be changed.
    calls = 0;
    i.accepts = .anything;
    try i.setText("abc");
    try press(&s, window, .up, "");
    i.read_only = true;
    try i.setText("5");
    try press(&s, window, .up, "");
    try expectText("5", i.text());
    try expectEqual(0, calls);
    i.read_only = false;
    i.widget.when = .{ .enter_key = true };
    i.select(0, 0);
    try press(&s, window, .up, "");
    try expectEqual(1, calls);
    i.widget.setCallback(destroyIt, null);
    try press(&s, window, .up, "");
    try expectEqual(2, calls);
}

test "a field for a file" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDir(testing.io, "deep", .default_dir);
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(root);
    const window: *fltk.Window = try .create(900, 100, "test");
    defer window.destroy();
    const f: *fltk.FileInput = try .create(&window.group, .init(0, 0, 900, 50), "");
    f.group.widget.setCallback(countCall, null);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    calls = 0;
    try expect(f.input.widget.isFocused());
    try expectEqual(0, f.bar.parts.len);
    const name = try std.fs.path.join(testing.allocator, &.{ root, "deep", "x.txt" });
    defer testing.allocator.free(name);
    try f.setText(name);
    try app.check();
    try expectEqual(0, calls);
    const parts = f.bar.parts;
    try expectText("deep", parts[parts.len - 1].name);
    const parent = parts[parts.len - 2];
    try single(&s, window, parent.x + 5, 5, .{});
    const short = try std.fs.path.join(testing.allocator, &.{ root, "x.txt" });
    defer testing.allocator.free(short);
    try expectText(short, f.text());
    try expectEqual(1, calls);
    // The one that is there already.
    try app.check();
    try single(&s, window, f.bar.parts[f.bar.parts.len - 1].x + 5, 5, .{});
    try expectEqual(1, calls);
    // A directory is not kept.
    const deep = try std.fs.path.join(testing.allocator, &.{ root, "deep" });
    defer testing.allocator.free(deep);
    try f.setText(deep);
    try app.check();
    try single(&s, window, f.bar.parts[0].x + 5, 5, .{});
    try expectText("/", f.text());
    try expectEqual(2, calls);
    try typeText(&s, window, "ab/c");
    try expectEqual(6, calls);
    try expectText("ab", f.bar.parts[1].name);
    f.group.widget.when = .{ .enter_key = true };
    try typeText(&s, window, "d");
    try expectEqual(6, calls);
    try press(&s, window, .enter, "");
    try expectEqual(7, calls);
    f.group.widget.when = .{ .changed = true };
    f.group.widget.setCallback(destroyIt, null);
    try app.check();
    try single(&s, window, 5, 5, .{});
    try expectEqual(8, calls);
}

fn ansiWindow(w: i32, h: i32) !struct { *fltk.Window, *fltk.AnsiWidget } {
    const window: *fltk.Window = try .create(w, h, "test");
    errdefer window.destroy();
    window.group.resizable = .all;
    const a: *fltk.AnsiWidget = try .create(&window.group, .init(0, 0, w, h), "");
    try window.show();
    try app.check();
    return .{ window, a };
}

fn countPixels(a: *const fltk.AnsiWidget, color: fltk.Color, r: fltk.Rectangle) usize {
    var n: usize = 0;
    const v = r.intersect(a.picture.bounds());
    var y = v.y;
    while (y < v.bottom()) : (y += 1) for (@as(usize, @intCast(v.x))..@intCast(v.right())) |x| {
        if (a.picture.at(@intCast(x), @intCast(y)) == color.pixel()) n += 1;
    };
    return n;
}

test "text for a terminal in pieces looks as in one" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const a = try ansiWindow(300, 120);
    defer window.destroy();
    const other_window, const b = try ansiWindow(300, 120);
    defer other_window.destroy();
    const text = "plain \x1b[1;31mbold\x1b[0m \x1b[4mline\x1b[24m\x1b[3m slanted\x1b[m\ttab\r\n\u{e9}\u{20ac} \xe9 \xe2\x82x" ++
        "\x1b]0;a title\x07\x1b[38;5;208;48;2;1;2;3mmany\x1b[7m colors\x1b[0m\x1b[?25l\x1b(B\n" ++
        "100%\r50%\x1b[18 Cbig\x1b[0 C\x1b[2;5H*\x1b[K\x1b[s\x1b[5;1Hlast\x1b[u+" ++
        "\n1\n2\n3\n4 a line that is so long that it has to go on in the next one, and once more";
    try a.print(text);
    for (text) |byte| try b.print(&.{byte});
    try expectEqualSlices(u32, a.picture.pixels, b.picture.pixels);
    try expectEqual(a.x, b.x);
    try expectEqual(a.y, b.y);
    // Any bytes are harmless.
    var prng: std.Random.DefaultPrng = .init(3);
    const random = prng.random();
    const usual = "\x1b\x1b[[;;0123456789mKJHABCDGTsu \n\r\t\x0c\x08\xe2\x82\xf0Cab";
    for (0..60) |_| {
        var bytes: [400]u8 = undefined;
        for (&bytes) |*c| c.* = if (random.uintLessThan(u8, 8) == 0) random.int(u8) else usual[random.uintLessThan(usize, usual.len)];
        try a.print(&bytes);
        try expect(0 <= a.x and 0 <= a.y and a.y < 200);
    }
}

test "colors, places and scrolling in a terminal" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const a = try ansiWindow(300, 120);
    defer window.destroy();
    const all = a.picture.bounds();
    const line = try a.lineHeight();
    try a.print("\x1b[41m  ");
    const wide = a.x;
    const red = countPixels(a, fltk.AnsiWidget.palette[1], all);
    try expectEqual(@as(usize, @intFromFloat(@round(wide) - 2)) * @as(usize, @intCast(line)), red);
    // A line end of both kinds keeps the line.
    try a.print("\x1b[0m\r\nx");
    try expectEqual(red, countPixels(a, fltk.AnsiWidget.palette[1], all));
    // Writing over it does not.
    try a.print("\x1b[A\r.");
    try expectEqual(0, countPixels(a, fltk.AnsiWidget.palette[1], all));
    // Scrolls by whole lines, and the last one can always be seen.
    try a.clear();
    try a.print("\x1b[44m \x1b[0m");
    const rows: usize = @intCast(@divTrunc(a.widget.rect.h, line));
    for (0..rows - 2) |_| try a.print("\n");
    const blue = fltk.AnsiWidget.palette[4];
    try expect(0 < countPixels(a, blue, .init(0, 2, 300, line)));
    for (0..2) |_| try a.print("\n");
    try expectEqual(0, countPixels(a, blue, .init(0, 2, 300, line)));
    // It keeps what no longer fits.
    try a.clear();
    try a.print("\x1b[5;30H\x1b[45m \x1b[0m");
    const magenta = fltk.AnsiWidget.palette[5];
    const n = countPixels(a, magenta, all);
    try expect(0 < n);
    window.widget().resize(.init(0, 0, 100, 60));
    try app.check();
    window.widget().resize(.init(0, 0, 400, 200));
    try app.check();
    try expectEqual(n, countPixels(a, magenta, a.picture.bounds()));
    // The rest of a larger one is empty, not black.
    try expectEqual(0, countPixels(a, .black, .init(300, 0, 90, 190)));
    // Drawing on it.
    var c = try a.canvas();
    c.color = .rgb(1, 2, 3);
    c.fillRect(.init(10, 10, 20, 20));
    c.deinit();
    a.widget.redraw();
    try app.check();
    try expectEqual(0x010203, window.surface.at(20, 20));
}

test "a terminal without a size is as large as it wants to be" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const a: *fltk.AnsiWidget = try .create(&window.group, .{}, "");
    a.columns = 20;
    a.rows = 3;
    try a.print("0123456789012345678\x1b[42m \x1b[0m");
    try window.group.setLayout(fixed(a).layout, .{});
    try window.show();
    try app.check();
    try expectEqual(2, a.y);
    try expect(0 < countPixels(a, fltk.AnsiWidget.palette[2], a.picture.bounds()));
    try expectEqual((try a.widget.measure()).h, a.widget.rect.h);
}

fn helpWindow(s: *Setup, w: i32, h: i32) !struct { *fltk.Window, *fltk.HelpView } {
    const window: *fltk.Window = try .create(w, h, "test");
    errdefer window.destroy();
    window.group.resizable = .all;
    const v: *fltk.HelpView = try .create(&window.group, .init(0, 0, w, h), "");
    v.group.widget.setCallback(countCall, null);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    calls = 0;
    return .{ window, v };
}

/// In the window.
fn placeOfText(v: *const fltk.HelpView, text: []const u8) !struct { i32, i32 } {
    const at = std.mem.indexOf(u8, v.document.text, text) orelse return error.TestUnexpectedResult;
    for (v.lines.items) |l| for (v.pieces.items[l.first..l.last]) |p| if (p.start <= at and at < p.end) {
        return .{ @as(i32, @intFromFloat(p.x + 2)) + v.area.view.x + 6 - v.area.x, l.y + 5 + v.area.view.y + 6 - v.area.y };
    };
    return error.TestUnexpectedResult;
}

fn checkPage(v: *const fltk.HelpView) !void {
    var y: i32 = 0;
    var at: usize = 0;
    for (v.lines.items) |l| {
        try expect(0 < l.h and 0 <= l.y and l.y + l.h <= v.size.h);
        // In the order of the text, so that places can be found.
        try expect(at <= l.start);
        at = l.start;
        y = @max(y, l.y);
    }
    try expect(y <= v.size.h);
}

test "pages of the FLTK documentation, whole and cut off" {
    const io = testing.io;
    var directory = std.Io.Dir.cwd().openDir(io, "../documentation", .{ .iterate = true }) catch return error.SkipZigTest;
    defer directory.close(io);
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const v = try helpWindow(&s, 400, 300);
    defer window.destroy();
    var prng: std.Random.DefaultPrng = .init(4);
    const random = prng.random();
    var it = directory.iterate();
    var count: usize = 0;
    while (try it.next(io)) |entry| {
        if (!std.mem.endsWith(u8, entry.name, ".html")) continue;
        count += 1;
        const source = try directory.readFileAlloc(io, entry.name, testing.allocator, .unlimited);
        defer testing.allocator.free(source);
        for ([_]i32{ 400, 150, 900 }, 0..) |wide, i| {
            window.widget().resize(.init(0, 0, wide, 300));
            if (i == 0) try v.setText(source);
            try app.check();
            try checkPage(v);
            v.area.scrollTo(0, 1 << 20);
            try app.check();
        }
        for (0..4) |_| {
            try v.setText(source[0..random.uintLessThan(usize, source.len + 1)]);
            try app.check();
            try checkPage(v);
        }
    }
    try expect(5 < count);
}

test "random tags and widths in a help view" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const v = try helpWindow(&s, 300, 200);
    defer window.destroy();
    var prng: std.Random.DefaultPrng = .init(8);
    const random = prng.random();
    const parts = [_][]const u8{
        "<table border=2 width=90%>", "<table>", "</table>",   "<tr>", "<tr bgcolor=red>", "<td colspan=3>", "<td width=50>",                       "<th bgcolor=blue>", "<ul>",                    "</ul>", "<ol>", "<li>",              "<p align=right>", "<b>",  "</b>",
        "<pre>",                      "</pre>",  "<a href=x>", "</a>", "some words here",  " ",              "averyveryverylongwordthatdoesnotfit", "<img src=a>",       "<img src=\"\" alt=\"\">", "<hr>",  "<br>", "<h1 align=center>", "</h1>",           "<dd>", "<font size=7>",
    };
    for (0..400) |_| {
        var source: std.ArrayList(u8) = .empty;
        defer source.deinit(testing.allocator);
        for (0..random.uintLessThan(usize, 40)) |_| try source.appendSlice(testing.allocator, parts[random.uintLessThan(usize, parts.len)]);
        window.widget().resize(.init(0, 0, random.intRangeAtMost(i32, 1, 500), random.intRangeAtMost(i32, 1, 300)));
        try v.setText(source.items);
        try app.check();
        try checkPage(v);
        _ = v.find("words", 0);
        try v.group.widget.setStyle(.text_size, @floatFromInt(random.intRangeAtMost(u32, 5, 30)));
        v.group.widget.relayout();
        try app.check();
        try checkPage(v);
    }
}

test "lines, tables and places in a help view" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const v = try helpWindow(&s, 300, 200);
    defer window.destroy();
    // What fits needs no bars, and an image that cannot be read is no problem.
    try v.setText("<table border=1 width=100%><tr><td>one<td align=right>two</table><p align=right>right</p>");
    try app.check();
    try expect(!v.area.horizontal_bar.slider.widget.visible() and !v.area.vertical_bar.slider.widget.visible());
    const one = try placeOfText(v, "one");
    const two = try placeOfText(v, "two");
    try expectEqual(one[1], two[1]);
    try expect(200 < two[0]);
    // A word is only divided from the next at a space, whatever it looks like.
    try v.setText("aaaa bbbb cccc dddd eeee ffff gggg hhhh iiii jjjj <b>kk</b>k<i>k</i> llll mmmm nnnn");
    try app.check();
    try expect(1 < v.lines.items.len);
    for (v.lines.items) |l| try expect(l.start == 0 or v.document.text[l.start - 1] == ' ');
    for (v.pieces.items) |p| try expect(p.x + p.w <= @as(f32, @floatFromInt(v.area.view.w - 12)) or v.document.text[p.start] == ' ');

    // The place at the top stays when the window gets another size.
    var source: std.ArrayList(u8) = .empty;
    defer source.deinit(testing.allocator);
    for (0..100) |i| try source.print(testing.allocator, "<p id=p{d}>Number {d} and some more words that need several lines", .{ i, i });
    try v.setText(source.items);
    try app.check();
    try expect(v.showTarget("p50"));
    try app.check();
    const at = v.position();
    try expect(std.mem.startsWith(u8, v.document.text[at..], "Number 50 "));
    for ([_]i32{ 200, 500 }) |wide| {
        window.widget().resize(.init(0, 0, wide, 200));
        try app.check();
        try expect(std.mem.startsWith(u8, v.document.text[v.position()..], "Number 50 "));
    }
    const end = v.find("NUMBER 7", 0).?;
    try app.check();
    const seven = try placeOfText(v, "Number 7");
    try expect(0 < seven[1] and seven[1] < 200);
    try expect(std.mem.startsWith(u8, v.document.text[v.find("number 7", end).? - 1 ..], "70 "));
    try expectEqual(null, v.find("nothing", 0));
    try press(&s, window, .home, "");
    try expectEqual(0, v.position());
    try expectEqual(0, calls);
}

var follow_what: enum { file, nothing, other_page, destroyed } = .file;
var followed: [200]u8 = undefined;
var followed_len: usize = 0;
fn followLink(v: *fltk.HelpView, name: []const u8, _: ?*anyopaque) ?[]const u8 {
    followed_len = name.len;
    @memcpy(followed[0..name.len], name);
    switch (follow_what) {
        .file => return name,
        .nothing => {},
        .other_page => v.setText("other") catch {},
        .destroyed => v.group.widget.destroy(),
    }
    return null;
}

test "links in a help view, and going back" {
    const io = testing.io;
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDir(io, "sub", .default_dir);
    var long: std.ArrayList(u8) = .empty;
    defer long.deinit(testing.allocator);
    try long.appendSlice(testing.allocator, "<title>First &amp; page</title><a href='#end'>down</a> <a href='sub/b%20c.html#there'>other</a> <a href='http://example.com/'>far</a>");
    for (0..60) |_| try long.appendSlice(testing.allocator, "<p>text");
    try long.appendSlice(testing.allocator, "<p><a name=end>end</a> <a href='sub/b%20c.html'>again</a><p>x<p>x<p>x<p>x<p>x<p>x<p>x<p>x<p>x<p>x<p>x<p>x<p>x<p>x");
    try tmp.dir.writeFile(io, .{ .sub_path = "a.html", .data = long.items });
    try tmp.dir.writeFile(io, .{ .sub_path = "sub/b c.html", .data = "<p>second <a href=../a.html>back</a><p id=there>there" });
    const root = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(root);
    const first = try std.fs.path.join(testing.allocator, &.{ root, "a.html" });
    defer testing.allocator.free(first);

    const window, const v = try helpWindow(&s, 300, 200);
    defer window.destroy();
    v.follow = .{ .function = followLink };
    follow_what = .file;
    try v.load(first);
    try app.check();
    try expectEqual(1, calls);
    try expectText("First & page", v.title());
    const click = struct {
        fn click(setup: *Setup, w: *fltk.Window, view: *const fltk.HelpView, text: []const u8) !void {
            const p = try placeOfText(view, text);
            try single(setup, w, p[0], p[1], .{});
        }
    }.click;
    try click(&s, window, v, "down");
    try expectEqual(2, calls);
    try expect(std.mem.startsWith(u8, v.document.text[v.position()..], "end"));
    try expectEqual(0, v.previous_position);
    // Pressed on a link but released elsewhere.
    const link = try placeOfText(v, "again");
    try dragTo(&s, window, link[0], link[1], link[0], link[1] + 60);
    try expectEqual(2, calls);
    try click(&s, window, v, "again");
    try expect(std.mem.startsWith(u8, v.document.text, "second"));
    try expect(std.mem.endsWith(u8, followed[0..followed_len], "sub/b%20c.html"));
    try click(&s, window, v, "back");
    try expectText("First & page", v.title());
    // What cannot be shown says so.
    try click(&s, window, v, "far");
    try expect(std.mem.indexOf(u8, v.document.text, "http://example.com/") != null);
    try expectText("Error", v.title());
    try v.load("no <b>file");
    try expect(std.mem.indexOf(u8, v.document.text, "no <b>file") != null);

    try v.load(first);
    try app.check();
    calls = 0;
    follow_what = .nothing;
    try click(&s, window, v, "other");
    try expectText("First & page", v.title());
    follow_what = .other_page;
    try click(&s, window, v, "other");
    try expectText("other\n", v.document.text);
    try expectEqual(0, calls);
    follow_what = .file;
    try v.load(first);
    try app.check();
    follow_what = .destroyed;
    try click(&s, window, v, "other");
    try expectEqual(0, window.group.children.items.len);

    // The same in a dialog.
    follow_what = .file;
    const d: *fltk.HelpDialog = try .create();
    defer d.destroy();
    d.view.rows = 8;
    try d.load(first);
    try d.show();
    try app.check();
    try expectText("First & page", d.window.widget().label);
    try expect(!d.back.widget.reallyActive() and !d.forward.widget.reallyActive());
    const inside = struct {
        fn follow(setup: *Setup, dialog: *fltk.HelpDialog, text: []const u8) !void {
            const p = try placeOfText(dialog.view, text);
            const r = dialog.view.group.widget.rect;
            try single(setup, dialog.window, p[0] + r.x, p[1] + r.y, .{});
        }
        fn push(setup: *Setup, dialog: *fltk.HelpDialog, b: *fltk.Button) !void {
            try setup.headless.click(dialog.window, b.widget.rect.x + 5, b.widget.rect.y + 5);
            try app.check();
        }
    };
    try inside.follow(&s, d, "down");
    const at_end = d.view.position();
    try inside.follow(&s, d, "again");
    try expectEqual(3, d.visits.items.len);
    try inside.push(&s, d, d.back);
    try expectEqual(at_end, d.view.position());
    try inside.push(&s, d, d.larger);
    try expectEqual(at_end, d.view.position());
    try inside.push(&s, d, d.back);
    try expectEqual(0, d.view.position());
    try expect(!d.back.widget.reallyActive() and d.forward.widget.reallyActive());
    try inside.push(&s, d, d.forward);
    try inside.push(&s, d, d.forward);
    try expect(std.mem.startsWith(u8, d.view.document.text, "second"));
    try inside.push(&s, d, d.back);
    // Another way from here.
    try inside.follow(&s, d, "again");
    try expectEqual(3, d.visits.items.len);
    try d.field.setText("THERE");
    d.field.widget.doCallback();
    try expect(0 < d.found_end);
    // With a page of its own one can also go back to that.
    try d.setText("<title>Own</title><a href=\"nofile.html\">go</a>");
    try app.check();
    try inside.follow(&s, d, "go");
    try expectText("Error", d.window.widget().label);
    try inside.push(&s, d, d.back);
    try expectText("Own", d.window.widget().label);
    try expectEqual(2, d.visits.items.len);
}

fn drawHalf(c: *fltk.Canvas, r: fltk.Rectangle, _: ?*anyopaque) !void {
    calls += 1;
    c.fillRect(.init(0, 0, @divTrunc(r.w, 2), r.h));
}

test "a window with a shape" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(40, 20, "test");
    defer window.destroy();
    window.setShape(.{ .draw = drawHalf });
    calls = 0;
    try window.show();
    try app.check();
    const m = &s.headless.mask;
    try expectEqual(1, calls);
    try expectEqual(40 * 20 / 2, std.mem.count(bool, m.pixels, &.{true}));
    try expect(m.pixels[19] and !m.pixels[20]);
    // Only drawn again when it has to be.
    window.widget().redraw();
    try app.check();
    try expectEqual(1, calls);
    window.widget().resize(.init(0, 0, 60, 30));
    try app.check();
    try expectEqual(2, calls);
    try expectEqual(60, m.width);
    try expect(m.pixels[29] and !m.pixels[30]);
    var rgba: [2 * 1 * 4]u8 = .{ 9, 9, 9, 0, 9, 9, 9, 255 };
    const image: fltk.png.Image = .{ .width = 2, .height = 1, .rgba = &rgba };
    window.setShape(.fromImage(&image));
    try app.check();
    try expectEqual(1, std.mem.count(bool, m.pixels, &.{true}));
    try expect(m.pixels[1]);
}

test "images in a help view" {
    const io = testing.io;
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var picture: fltk.Surface = .{};
    defer picture.deinit(testing.allocator);
    try picture.resize(testing.allocator, 30, 50);
    @memset(picture.pixels, 0x12ab34);
    const bytes = try fltk.png.encode(testing.allocator, &picture);
    defer testing.allocator.free(bytes);
    try tmp.dir.createDir(io, "images", .default_dir);
    try tmp.dir.writeFile(io, .{ .sub_path = "images/a b.png", .data = bytes });
    try tmp.dir.writeFile(io, .{ .sub_path = "page.html", .data = "<p>text<p>x <a href='#end'><img src='images/a%20b.png' alt=no></a> y<p><a name=end>end</a>" });
    const root = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(root);
    const name = try std.fs.path.join(testing.allocator, &.{ root, "page.html" });
    defer testing.allocator.free(name);
    const window, const v = try helpWindow(&s, 300, 200);
    defer window.destroy();
    try v.load(name);
    try app.check();
    calls = 0;
    const line = v.lines.items[1];
    try expect(50 <= line.h);
    const piece = for (v.pieces.items[line.first..line.last]) |p| {
        if (v.document.runs[p.run].image != null) break p;
    } else return error.TestUnexpectedResult;
    try expectEqual(30, piece.w);
    // It stands on the baseline.
    const x = v.area.view.x + 6 + @as(i32, @intFromFloat(@round(piece.x)));
    const y = v.area.view.y + 6 + line.baseline - 50;
    for ([_][2]i32{ .{ 0, 0 }, .{ 29, 49 } }) |p| try expectEqual(0x12ab34, window.surface.at(@intCast(x + p[0]), @intCast(y + p[1])));
    for ([_][2]i32{ .{ -1, 5 }, .{ 30, 5 }, .{ 5, -1 } }) |p| try expect(window.surface.at(@intCast(x + p[0]), @intCast(y + p[1])) != 0x12ab34);
    try single(&s, window, x + 5, y + 5, .{});
    try expectEqual(1, calls);
}

test "large text in a terminal is not written over" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const a = try ansiWindow(300, 200);
    defer window.destroy();
    const small = try a.lineHeight();
    try a.print("\x1b[31m\x1b[40 Cgyp\x1b[0m");
    const red = fltk.AnsiWidget.palette[1];
    const before = countPixels(a, red, a.picture.bounds());
    try expect(0 < before);
    const top = a.y;
    try a.print("\nsmall text here");
    try expect(2 * small < a.y - top);
    try expectEqual(before, countPixels(a, red, a.picture.bounds()));
    // The next one is as high as usual.
    const second = a.y;
    try a.print("\nx");
    try expectEqual(small, a.y - second);
}

test "GIF and JPEG pictures in the widgets" {
    const io = testing.io;
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    // The names are wrong on purpose.
    try tmp.dir.writeFile(io, .{ .sub_path = "a.jpg", .data = @embedFile("testdata/plain.gif") });
    try tmp.dir.writeFile(io, .{ .sub_path = "b.gif", .data = @embedFile("testdata/progressive.jpg") });
    try tmp.dir.writeFile(io, .{ .sub_path = "page.html", .data = "<img src=a.jpg><img src=b.gif>" });
    const root = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(root);
    const window, const v = try helpWindow(&s, 300, 200);
    defer window.destroy();
    for ([_][]const u8{ "page.html", "a.jpg", "b.gif" }, 0..) |name, i| {
        const path = try std.fs.path.join(testing.allocator, &.{ root, name });
        defer testing.allocator.free(path);
        if (i == 0) {
            try v.load(path);
            for (v.pictures) |p| try expectEqual(61, p.image().?.width);
            continue;
        }
        const p: *fltk.FilePreview = try .create(&window.group, .init(0, 0, 100, 100));
        try p.setFile(path);
        try expect(std.mem.startsWith(u8, p.info, "61 x 43"));
        try expectEqual(43, p.picture.image().?.height);
    }
    var symbol: fltk.ImageSymbol = try .init(testing.allocator, @embedFile("testdata/420.jpg"));
    defer symbol.deinit(testing.allocator);
    try expectEqual(61, symbol.symbol.vtable.measure(&symbol.symbol, .{ .w = 0, .h = 0 }).w);
    try expectEqual(error.UnknownFormat, fltk.ImageSymbol.init(testing.allocator, "BM"));
}

test "a label that belongs to another widget" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 100, "test");
    defer window.destroy();
    const g = &window.group;
    const check: *fltk.Button = try .createCheck(g, .init(0, 0, 20, 20), "");
    check.widget.setCallback(countCall, null);
    check.widget.tooltip = "Says more";
    const input: *fltk.Input = try .create(g, .init(0, 30, 60, 20), "");
    const a: *fltk.Label = try .create(g, "&Agree", &check.widget);
    a.widget.rect = .init(100, 0, 100, 20);
    const b: *fltk.Label = try .createLeading(g, "&Name", &input.widget);
    b.widget.rect = .init(100, 30, 100, 20);
    calls = 0;
    try window.show();
    try s.headless.post(window, .focus_in);
    try s.headless.click(window, 150, 10);
    try app.check();
    try expectEqual(1, calls);
    try expect(check.value());
    try s.headless.click(window, 150, 40);
    try app.check();
    try expect(input.widget.isFocused());
    try expect(check.widget.takeFocus());
    try s.headless.post(window, .{ .key = .{ .key = .char('n'), .down = true, .modifiers = .{ .alt = true } } });
    try app.check();
    try expect(input.widget.isFocused());
    try s.headless.post(window, .{ .key = .{ .key = .char('a'), .down = true, .modifiers = .{ .alt = true } } });
    try app.check();
    try expectEqual(2, calls);
    try expect(!check.value());

    // Letting go somewhere else is no click.
    const inside: fltk.platform.Incoming.Pointer = .{ .x = 150, .y = 10 };
    const outside: fltk.platform.Incoming.Pointer = .{ .x = 250, .y = 90 };
    try s.headless.post(window, .{ .button = .{ .at = inside, .button = .left, .down = true, .time_ms = 0 } });
    try s.headless.post(window, .{ .button = .{ .at = outside, .button = .left, .down = false, .time_ms = 0 } });
    try app.check();
    try expectEqual(2, calls);

    // It gets gray together with the widget.
    const saved = fltk.Tooltip.delay;
    fltk.Tooltip.delay = 0;
    defer fltk.Tooltip.delay = saved;
    const dark = darkIn(window, a.widget.rect);
    check.widget.deactivate();
    try app.check();
    try expect(0 < dark and darkIn(window, a.widget.rect) == 0);
    try s.headless.click(window, 150, 10);
    try app.check();
    try expectEqual(2, calls);
    check.widget.activate();
    try app.check();
    try expectEqual(dark, darkIn(window, a.widget.rect));
    // The tooltip is that of the widget.
    const windows = app.windows.items.len;
    try s.headless.post(window, .{ .pointer_move = .{ .x = 150, .y = 90 } });
    try s.headless.post(window, .{ .pointer_move = .{ .x = 151, .y = 10 } });
    try app.check();
    try expectEqual(windows + 1, app.windows.items.len);

    check.widget.destroy();
    try expectEqual(null, a.target);
    try s.headless.click(window, 150, 10);
    try app.check();
    a.widget.destroy();
    try s.headless.click(window, 150, 40);
    try app.check();
    try expect(input.widget.isFocused());
}

fn darkIn(window: *const fltk.Window, r: fltk.Rectangle) usize {
    var n: usize = 0;
    var y = r.y;
    while (y < r.bottom()) : (y += 1) {
        var x = r.x;
        while (x < r.right()) : (x += 1) {
            if (window.surface.at(@intCast(x), @intCast(y)) & 0xff < 0x40) n += 1;
        }
    }
    return n;
}

test "color map" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const m: *fltk.ColorMap = try .create(&window.group, .{}, "");
    m.widget.setCallback(countCall, null);
    try window.group.setLayout(fltk.layout.column(&.{fixed(m)}), .{ .border = 0 });
    calls = 0;
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    try expectEqual(null, m.color());
    // The third in the second row. The border is one and three pixels.
    try s.headless.click(window, 4 + 2 * 14 + 7, 4 + 14 + 7);
    try app.check();
    try expectEqual(1, calls);
    try expectEqual(10, @backingInt(m.color().?));
    for ([_]fltk.event.Key{ .down, .right, .up, .left, .end, .right, .down, .home, .left }, [_]u32{ 18, 19, 11, 10, 255, 255, 255, 0, 0 }) |key, index| {
        try s.headless.post(window, .{ .key = .{ .key = key, .down = true } });
        try app.check();
        try expectEqual(index, @backingInt(m.color().?));
    }
    try expectEqual(7, calls);
    m.setColor(.red);
    try app.check();
    try expectEqual(.red, m.color().?);
    // The colors themselves can be seen.
    try expectEqual(fltk.Color.red.pixel(), window.surface.at(4 + 7, 4 + 11 * 14 + 7));
    m.setColor(.rgb(1, 2, 3));
    try expectEqual(null, m.color());
    try expectEqual(7, calls);
    // Any size works.
    for ([_][2]i32{ .{ 1, 1 }, .{ 9, 40 }, .{ 500, 300 } }) |size| {
        m.widget.resize(.init(0, 0, size[0], size[1]));
        try s.headless.click(window, 5, 5);
        try app.check();
    }
}

var asked: struct { s: *Setup, window: *fltk.Window, how: enum { click, escape, keys, close, outside }, seen: bool } = undefined;
fn answerColors(_: ?*anyopaque) void {
    const popup = app.windows.items[0];
    asked.seen = popup.kind == .popup and asked.s.headless.grabbed;
    const at: fltk.platform.Incoming.Pointer = .{ .x = 4 + 14 + 7, .y = 4 + 7 };
    const post = struct {
        fn post(w: *fltk.Window, incoming: fltk.platform.Incoming) void {
            asked.s.headless.post(w, incoming) catch unreachable;
        }
    }.post;
    switch (asked.how) {
        .click => {
            post(popup, .{ .pointer_move = at });
            for ([_]bool{ true, false }) |down| post(popup, .{ .button = .{ .at = at, .button = .left, .down = down, .time_ms = 0 } });
        },
        .outside => for ([_]bool{ true, false }) |down|
            post(asked.window, .{ .button = .{ .at = .{ .x = -500, .y = -500 }, .button = .left, .down = down, .time_ms = 0 } }),
        .escape, .keys => {
            post(asked.window, .{ .key = .{ .key = .right, .down = true } });
            post(asked.window, .{ .key = .{ .key = if (asked.how == .keys) .enter else .escape, .down = true } });
        },
        .close => asked.window.hide(),
    }
}

test "asking for a color of the color map" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const b: *fltk.Button = try .create(&window.group, .init(0, 0, 80, 25), "");
    asked = .{ .s = &s, .window = window, .how = .click, .seen = false };
    inline for (.{ .click, .escape, .keys, .outside, .close }) |how| {
        try window.show();
        try app.check();
        asked.how = how;
        asked.seen = false;
        try app.addTimeout(0, .{ .function = answerColors });
        const got = try fltk.ColorMap.ask(&b.widget, .red);
        try expect(asked.seen);
        const wanted: ?u32 = switch (@as(@TypeOf(asked.how), how)) {
            .click => 1,
            .keys => @backingInt(fltk.Color.red) + 1,
            else => null,
        };
        try expectEqual(wanted, if (got) |c| @backingInt(c) else null);
        try expect(!s.headless.grabbed);
        try expectEqual(null, app.modal());
        try expectEqual(@as(usize, if (how == .close) 0 else 1), app.windows.items.len);
    }
}

test "pictures that depend on the state, and tiles" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(120, 60, "test");
    defer window.destroy();
    var pixels: [3][4 * 4 * 4]u8 = undefined;
    for (&pixels, [_][3]u8{ .{ 255, 0, 0 }, .{ 0, 255, 0 }, .{ 0, 0, 255 } }) |*p, color|
        for (0..16) |i| {
            p[4 * i ..][0..4].* = color ++ [1]u8{255};
        };
    var images: [3]fltk.ImageSymbol = undefined;
    for (&images, &pixels) |*i, *p| i.* = .{ .image = .{ .width = 4, .height = 4, .rgba = p } };
    const picture: fltk.StateImage = .init(&images[0].symbol, &.{
        .{ .flags = .{ .state = true }, .symbol = &images[1].symbol },
        .{ .flags = .{ .inactive_r = true }, .symbol = &images[2].symbol },
    });
    try expect(picture.current(.{}) == &images[0].symbol);
    try expect(picture.current(.{ .state = true, .focused = true }) == &images[1].symbol);
    try expect(picture.current(.{ .state = true, .inactive_r = true }) == &images[2].symbol);
    try expectEqual(4, picture.symbol.measure(.{ .w = 0, .h = 0 }).w);

    const b: *fltk.Button = try .create(&window.group, .init(0, 0, 40, 40), "");
    b.widget.type = .toggle;
    b.widget.image = &picture.symbol;
    const tiles: fltk.TiledImage = .init(&images[0].symbol);
    const area: *fltk.Widget = try .create(&window.group, .init(50, 10, 30, 30), "");
    try area.setStyle(.box, &tiles.symbol);
    try window.show();
    try app.check();
    try expectEqual(0xff0000, window.surface.at(20, 20));
    _ = b.widget.setState(true);
    try app.check();
    try expectEqual(0x00ff00, window.surface.at(20, 20));
    b.widget.deactivate();
    try app.check();
    try expectEqual(0x0000ff, window.surface.at(20, 20));
    // Up to the edges, and not over them.
    for ([_][2]u32{ .{ 50, 10 }, .{ 79, 39 }, .{ 65, 25 } }) |p| try expectEqual(0xff0000, window.surface.at(p[0], p[1]));
    for ([_][2]u32{ .{ 49, 10 }, .{ 80, 39 }, .{ 65, 40 } }) |p| try expectEqual(0xe0e0e0, window.surface.at(p[0], p[1]));
}

test "shadow, round and diamond boxes" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(100, 60, "test");
    defer window.destroy();
    const w: *fltk.Widget = try .create(&window.group, .init(10, 10, 41, 41), "");
    try w.setStyle(.color, .yellow);
    try window.show();
    const Case = struct { box: *const fltk.Symbol, corner: bool, edge: bool };
    const boxes = fltk.boxes;
    for ([_]Case{
        .{ .box = &boxes.shadow.symbol, .corner = true, .edge = true },
        .{ .box = &boxes.rounded.symbol, .corner = false, .edge = true },
        .{ .box = &boxes.rounded_shadow.symbol, .corner = false, .edge = true },
        .{ .box = &boxes.rounded_flat.symbol, .corner = false, .edge = false },
        .{ .box = &boxes.diamond_up.symbol, .corner = false, .edge = true },
        .{ .box = &boxes.diamond_down.symbol, .corner = false, .edge = true },
        .{ .box = &boxes.oval.symbol, .corner = false, .edge = true },
    }, 0..) |case, number| {
        try w.setStyle(.box, case.box);
        w.redraw();
        for ([_]u32{ 41, 40, 9, 5, 2, 1 }) |size| {
            w.resize(.init(10, 10, @intCast(size), @intCast(size)));
            window.widget().redraw();
            try app.check();
            // Nothing outside.
            for (0..60) |y| for (0..60) |x| {
                if (10 <= x and 10 <= y and x < 10 + size and y < 10 + size) continue;
                if (window.surface.at(@intCast(x), @intCast(y)) == 0xe0e0e0) continue;
                std.debug.print("box {d} with size {d} draws at {d}, {d}\n", .{ number, size, x, y });
                return error.TestUnexpectedResult;
            };
        }
        w.resize(.init(10, 10, 41, 41));
        window.widget().redraw();
        try app.check();
        try expectEqual(fltk.Color.yellow.pixel(), window.surface.at(30, 30));
        try expectEqual(case.corner, window.surface.at(10, 10) != 0xe0e0e0);
        try expectEqual(case.edge, window.surface.at(30, 10) != fltk.Color.yellow.pixel());
    }
}

test "the title of a context menu" {
    var m: MenuTest = undefined;
    try m.start(.context);
    defer m.end();
    m.menu.widget().setLabel("Choose:");
    title_test = .{ .m = &m };
    try app.addTimeout(0, .{ .function = lookAtTitle });
    const at: fltk.platform.Incoming.Pointer = .{ .x = 100, .y = 100 };
    try m.post(.{ .button = .{ .at = at, .button = .right, .down = true, .time_ms = 0 } });
    try app.check();
    m.menu.widget().setLabel("");
    title_test.with = title_test.height;
    try app.addTimeout(0, .{ .function = lookAtTitle });
    try m.post(.{ .button = .{ .at = at, .button = .right, .down = true, .time_ms = 0 } });
    try app.check();
    try expect(title_test.height + 14 < title_test.with);
}

var title_test: struct { m: *MenuTest, height: i32 = 0, with: i32 = 0 } = undefined;
fn lookAtTitle(_: ?*anyopaque) void {
    title_test.height = app.windows.items[0].widget().rect.h;
    title_test.m.key(.escape, .{}) catch unreachable;
}

// Drag and drop

/// Where in the window a character of the field is.
fn dropPlace(window: *fltk.Window, i: *fltk.Input, index: usize) !i32 {
    defer app.dragLeave();
    const r = i.widget.rect;
    var first: ?i32 = null;
    var x = r.x;
    while (x < r.right()) : (x += 1) {
        try expect(app.dragOver(window, x, r.y + 12, .text));
        if (i.drop_at == index) {
            if (first == null) first = x;
        } else if (first) |f| return @divTrunc(f + x, 2);
    }
    return (first orelse return error.TestUnexpectedResult) + 3;
}

fn carry(s: *Setup, window: *fltk.Window, from: [2]i32, to: [2]i32, modifiers: fltk.event.Modifiers) !void {
    try mouse(s, window, from[0], from[1], true);
    try moveTo(s, window, from[0] + 9, from[1]);
    try s.headless.post(window, .{ .pointer_move = .{ .x = to[0], .y = to[1], .modifiers = modifiers } });
    try s.headless.post(window, .{ .button = .{
        .at = .{ .x = to[0], .y = to[1], .modifiers = modifiers },
        .button = .left,
        .down = false,
        .time_ms = 0,
    } });
    try app.check();
    // Such that the next push is no double click.
    app.current.is_click = false;
}

const DropTest = struct {
    s: Setup,
    window: *fltk.Window,
    a: *fltk.Input,
    b: *fltk.Input,

    /// "one two three", with "two" selected, above "abc".
    fn start(t: *DropTest) !void {
        try t.s.start();
        errdefer fltk.deinit();
        t.window = try .create(300, 100, "test");
        errdefer t.window.destroy();
        t.a = try .create(&t.window.group, .init(0, 0, 300, 24), "");
        t.b = try .create(&t.window.group, .init(0, 40, 300, 24), "");
        for ([_]*fltk.Input{ t.a, t.b }) |i| {
            i.widget.when = .{ .changed = true };
            i.widget.setCallback(countCall, null);
        }
        try t.window.show();
        try t.s.headless.post(t.window, .focus_in);
        try t.reset();
    }
    fn end(t: *DropTest) void {
        t.window.destroy();
        fltk.deinit();
    }
    fn reset(t: *DropTest) !void {
        try t.a.setText("one two three");
        try t.b.setText("abc");
        try app.check();
        try expect(t.a.widget.takeFocus());
        t.a.select(7, 4);
        try app.check();
        calls = 0;
    }
    fn dragToEnd(t: *DropTest, to: *fltk.Input, from: i32) !void {
        try carry(&t.s, t.window, .{ from, 12 }, .{ 290, to.widget.rect.y + 12 }, .{});
    }
    /// Drags from the middle of "two".
    fn drag(t: *DropTest, to: *fltk.Input, index: usize, modifiers: fltk.event.Modifiers) !void {
        const from = try dropPlace(t.window, t.a, 5);
        try carry(&t.s, t.window, .{ from, 12 }, .{ try dropPlace(t.window, to, index), to.widget.rect.y + 12 }, modifiers);
    }
};

test "dragging selected text within a field and to another" {
    var t: DropTest = undefined;
    try t.start();
    defer t.end();
    const a = t.a;
    const b = t.b;

    try t.drag(a, 0, .{});
    try testing.expectEqualStrings("twoone  three", a.text());
    try expectEqual(3, a.cursor);
    try expectEqual(1, calls);
    try a.undo();
    try testing.expectEqualStrings("one two three", a.text());
    try t.reset();
    try t.drag(a, 13, .{});
    try testing.expectEqualStrings("one  threetwo", a.text());
    try expectEqual(13, a.cursor);
    try a.undo();
    try testing.expectEqualStrings("one two three", a.text());

    try t.reset();
    try t.drag(a, 0, .{ .ctrl = true });
    try testing.expectEqualStrings("twoone two three", a.text());

    // On itself nothing happens, and it stays selected.
    try t.reset();
    try t.drag(a, 6, .{});
    try testing.expectEqualStrings("one two three", a.text());
    try testing.expectEqualStrings("two", a.selected());
    try expectEqual(0, calls);

    try t.drag(b, 1, .{});
    try testing.expectEqualStrings("one two three", a.text());
    try testing.expectEqualStrings("atwobc", b.text());
    try expect(b.widget.isFocused());
    try expectEqual(null, b.drop_at);
    try expectEqual(1, calls);

    // A click goes to where it is, and then dragging selects.
    try t.reset();
    const x = try dropPlace(t.window, a, 5);
    try mouse(&t.s, t.window, x, 12, true);
    try app.check();
    try testing.expectEqualStrings("two", a.selected());
    try mouse(&t.s, t.window, x, 12, false);
    try app.check();
    try expectEqual(5, a.cursor);
    try expectEqual(5, a.mark);
    app.current.is_click = false;
    try t.drag(a, 0, .{});
    try testing.expectEqualStrings("one t", a.selected());
}

test "what cannot be dragged or dropped on" {
    var t: DropTest = undefined;
    try t.start();
    defer t.end();
    const a = t.a;
    const b = t.b;

    b.read_only = true;
    const from = try dropPlace(t.window, a, 5);
    try mouse(&t.s, t.window, from, 12, true);
    try moveTo(&t.s, t.window, from + 9, 12);
    try app.check();
    try expectEqual(.hand, t.s.headless.cursor);
    try moveTo(&t.s, t.window, from, 52);
    try app.check();
    try expectEqual(.no, t.s.headless.cursor);
    try expectEqual(null, a.drop_at);
    try mouse(&t.s, t.window, from, 52, false);
    try app.check();
    try testing.expectEqualStrings("abc", b.text());
    b.read_only = false;

    // A field that is not active.
    b.widget.deactivate();
    try t.reset();
    try carry(&t.s, t.window, .{ from, 12 }, .{ from, 52 }, .{});
    try testing.expectEqualStrings("abc", b.text());
    b.widget.activate();

    // From one that is only for reading it can be copied.
    a.read_only = true;
    try t.reset();
    try carry(&t.s, t.window, .{ from, 12 }, .{ 2, 12 }, .{});
    try testing.expectEqualStrings("one two three", a.text());
    try t.dragToEnd(b, from);
    try testing.expectEqualStrings("abctwo", b.text());
    a.read_only = false;

    // Nobody should see what is in there.
    a.kind = .secret;
    try t.reset();
    try carry(&t.s, t.window, .{ from, 12 }, .{ 200, 52 }, .{});
    try testing.expectEqualStrings("abc", b.text());
    a.kind = .normal;

    // Only numbers.
    b.accepts = .integer;
    try t.reset();
    try t.dragToEnd(b, from);
    try testing.expectEqualStrings("abc", b.text());
}

test "a drag that is canceled, or loses its widgets" {
    var t: DropTest = undefined;
    try t.start();
    defer t.end();
    const from = try dropPlace(t.window, t.a, 5);
    try mouse(&t.s, t.window, from, 12, true);
    try moveTo(&t.s, t.window, from, 52);
    try app.check();
    try expect(t.b.drop_at != null);
    // Other keys do nothing.
    try press(&t.s, t.window, .none, "x");
    try app.check();
    try expect(t.b.drop_at != null);
    try press(&t.s, t.window, .escape, "\x1b");
    try app.check();
    try expect(t.window.isShown());
    try expectEqual(null, t.b.drop_at);
    try mouse(&t.s, t.window, from, 52, false);
    try app.check();
    try testing.expectEqualStrings("abc", t.b.text());
    try testing.expectEqualStrings("two", t.a.selected());

    // The source goes away: the text is still dropped.
    app.current.is_click = false;
    try mouse(&t.s, t.window, from, 12, true);
    try moveTo(&t.s, t.window, 200, 52);
    try app.check();
    t.a.widget.destroy();
    try mouse(&t.s, t.window, 200, 52, false);
    try app.check();
    try testing.expectEqualStrings("abctwo", t.b.text());

    // The target goes away.
    try expect(t.b.widget.takeFocus());
    t.b.select(6, 0);
    try app.check();
    app.current.is_click = false;
    const c: *fltk.Input = try .create(&t.window.group, .init(0, 70, 300, 24), "");
    try mouse(&t.s, t.window, 10, 52, true);
    try moveTo(&t.s, t.window, 100, 82);
    try app.check();
    try expectEqual(0, c.drop_at);
    c.widget.destroy();
    try mouse(&t.s, t.window, 100, 82, false);
    try app.check();
    try testing.expectEqualStrings("abctwo", t.b.text());

    // The window goes away.
    app.current.is_click = false;
    try mouse(&t.s, t.window, 10, 52, true);
    try moveTo(&t.s, t.window, 100, 82);
    try app.check();
    t.window.hide();
    try t.window.show();
    try app.check();
    try expect(!app.cancelPendingCallback(&t.b.widget));
    app.current.buttons = 0;
    try clickIn(&t, 10, 52);
    try expectEqual(t.b.cursor, t.b.mark);
}

fn clickIn(t: *DropTest, x: i32, y: i32) !void {
    try t.s.headless.click(t.window, x, y);
    try app.check();
}

const FileTarget = struct {
    widget: fltk.Widget,
    takes: bool = true,
    dragged: ?fltk.event.Dragged = null,
    left: usize = 0,
    count: usize = 0,
    last: [200]u8 = undefined,
    len: usize = 0,

    const vtable: fltk.Widget.VTable = .{ .handle = handle, .measure = measure, .destroy = fltk.Widget.deinit };
    fn measure(_: *const fltk.Widget) !fltk.Widget.Size {
        return .{ .w = 10, .h = 10 };
    }
    fn handle(w: *fltk.Widget, e: fltk.Event) bool {
        const t: *FileTarget = @fieldParentPtr("widget", w);
        switch (e) {
            .dnd_drag => {
                t.dragged = app.current.dragged;
                return t.takes;
            },
            .dnd_leave => t.left += 1,
            .dnd_drop => {
                t.count = app.current.files.len;
                if (t.count == 0) return true;
                const name = app.current.files[t.count - 1];
                t.len = name.len;
                @memcpy(t.last[0..t.len], name);
            },
            else => return false,
        }
        return true;
    }
};

test "dragging rows out of the file chooser" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var x: Fixture = try .init();
    defer x.deinit();
    for ([_]fltk.FileChooser.Kind{ .open, .open_many }) |kind| {
        const window: *fltk.Window = try .create(0, 0, "test");
        defer window.destroy();
        const f: *fltk.FileChooser = try .create(&window.group, .{}, .{ .kind = kind, .directory = x.path });
        f.group.widget.setCallback(countCall, null);
        var target: FileTarget = .{ .widget = .{ .vtable = &FileTarget.vtable, .rect = .{} } };
        try window.group.add(&target.widget);
        try window.group.setLayout(fltk.layout.column(&.{ grow(f), fixed(&target.widget) }), .{});
        try window.show();
        try s.headless.post(window, .focus_in);
        try app.check();
        calls = 0;
        const to = [2]i32{ target.widget.rect.x + 5, target.widget.rect.y + 5 };
        const a10 = try std.fs.path.join(testing.allocator, &.{ x.path, "a10.txt" });
        defer testing.allocator.free(a10);
        const third = rowPlace(f, 3);
        if (kind == .open) {
            // Dragging selects the row, and only this one goes along, also a directory.
            try carry(&s, window, third, to, .{});
            try expectEqual(1, target.count);
            try expectText(a10, target.last[0..target.len]);
            try expectText("a10.txt", f.name.text());
            try carry(&s, window, rowPlace(f, 0), to, .{});
            try expectEqual(1, target.count);
            try expect(std.mem.endsWith(u8, target.last[0..target.len], "other"));
        } else {
            // One that is not selected only selects, up to the last one there.
            try carry(&s, window, rowPlace(f, 2), third, .{});
            try expectEqual(2, selectedRows(f));
            try expectEqual(0, target.count);
            // Now both can be dragged, and stay selected.
            try carry(&s, window, third, to, .{});
            try expectEqual(2, target.count);
            try expectText(a10, target.last[0..target.len]);
            try expectEqual(2, selectedRows(f));
            // A click without moving is for this one alone.
            try clickRow(&s, window, f, 3, .{});
            try expectEqual(1, selectedRows(f));
            try expectText("a10.txt", f.name.text());
            // With ctrl it still selects.
            try carry(&s, window, rowPlace(f, 2), rowPlace(f, 2), .{});
            try single(&s, window, third[0], third[1], ctrl);
            try expectEqual(2, selectedRows(f));
        }
        // The chooser does not take its own files.
        target.dragged = null;
        const directory = try testing.allocator.dupe(u8, f.directory);
        defer testing.allocator.free(directory);
        try clickRow(&s, window, f, 0, .{});
        try carry(&s, window, rowPlace(f, 0), .{ third[0], third[1] + 60 }, .{});
        try expectText(directory, f.directory);
        try expectEqual(null, target.dragged);
        try expectEqual(0, calls);
        // A double click works as before.
        app.current.is_click = false;
        const first = rowPlace(f, 2);
        for (0..2) |_| try s.headless.click(window, first[0], first[1]);
        try app.check();
        try expectEqual(1, calls);
        try expectEqual(.accepted, f.outcome);
    }
}

test "a row that is dragged with a callback at the release" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 200, "test");
    defer window.destroy();
    const b: *fltk.Browser = try .create(&window.group, .init(0, 0, 200, 100), "");
    b.row_height = 20;
    for ([_][]const u8{ "a", "b", "c" }) |path| _ = try b.add(path);
    b.group.widget.when = .{ .release = true };
    b.group.widget.setCallback(countCall, null);
    const field: *fltk.Input = try .create(&window.group, .init(0, 120, 200, 24), "");
    const Own = struct {
        fn start(context: *anyopaque, from: *fltk.Browser) !bool {
            const has: *bool = @ptrCast(@alignCast(context));
            if (!has.*) return false;
            try app.startDrag(&from.group.widget, (try from.currentItem()).?.label);
            return true;
        }
    };
    var has = true;
    b.dragging = .{ .context = &has, .start = Own.start };
    try window.show();
    try app.check();
    calls = 0;
    try carry(&s, window, .{ 50, 30 }, .{ 50, 130 }, .{});
    try expectText("b", field.text());
    try expectEqual(1, calls);
    // With nothing to drag it goes on selecting.
    has = false;
    try carry(&s, window, .{ 50, 30 }, .{ 50, 50 }, .{});
    try expectText("c", try currentLabel(b));
    try expectText("b", field.text());
    try expectEqual(2, calls);
}

test "dragging files out of a widget" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    const base = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(base);
    try tmp.dir.writeFile(io, .{ .sub_path = "a b.txt", .data = "text" });
    const name = try std.fs.path.join(testing.allocator, &.{ base, "a b.txt" });
    defer testing.allocator.free(name);

    const window: *fltk.Window = try .create(300, 200, "test");
    defer window.destroy();
    const preview: *fltk.FilePreview = try .create(&window.group, .init(0, 0, 100, 100));
    const field: *fltk.Input = try .create(&window.group, .init(100, 0, 200, 24), "");
    const path: *fltk.FileInput = try .create(&window.group, .init(100, 30, 200, 40), "");
    var target: FileTarget = .{ .widget = .{ .vtable = &FileTarget.vtable, .rect = .init(100, 100, 100, 50) } };
    try window.group.add(&target.widget);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    const from = [2]i32{ 50, 50 };

    // Nothing to drag yet, and not one that is not there.
    try carry(&s, window, from, .{ 150, 120 }, .{});
    try preview.setFile("/does/not/exist");
    try carry(&s, window, from, .{ 150, 120 }, .{});
    if (@import("builtin").os.tag != .windows) {
        try preview.setFile("/dev/null");
        try carry(&s, window, from, .{ 150, 120 }, .{});
    }
    try expectEqual(null, target.dragged);

    try preview.setFile(name);
    try expect(preview.path.?.ptr != name.ptr);
    // Its own name may be given to it.
    try preview.setFile(preview.path);
    try carry(&s, window, from, .{ 150, 120 }, .{});
    try expectEqual(.files, target.dragged.?);
    try expectEqual(1, target.count);
    try testing.expectEqualStrings(name, target.last[0..target.len]);
    try carry(&s, window, from, .{ 250, 12 }, .{});
    try testing.expectEqualStrings(name, field.text());
    try carry(&s, window, from, .{ 250, 60 }, .{});
    try testing.expectEqualStrings(name, path.text());

    // It is not taken, or the user thinks better of it.
    target.count = 0;
    target.takes = false;
    try carry(&s, window, from, .{ 150, 120 }, .{});
    try expectEqual(0, target.count);
    target.takes = true;
    target.dragged = null;
    try mouse(&s, window, from[0], from[1], true);
    try moveTo(&s, window, 150, 120);
    try app.check();
    try expectEqual(.hand, s.headless.cursor);
    try expectEqual(.files, target.dragged.?);
    const left = target.left;
    try s.headless.post(window, .{ .key = .{ .key = .escape, .down = true } });
    try mouse(&s, window, 150, 120, false);
    try app.check();
    try expectEqual(left + 1, target.left);
    try expectEqual(0, target.count);

    // Relative ones become absolute. What was given is copied, and the source may go away.
    app.current.is_click = false;
    try mouse(&s, window, from[0], from[1], true);
    try app.check();
    var given = "x/y".*;
    try app.startDragFiles(&preview.widget, &.{});
    try app.startDragFiles(&preview.widget, &.{""});
    try app.startDragFiles(&preview.widget, &.{ name, "", &given });
    given = "???".*;
    preview.widget.destroy();
    try moveTo(&s, window, 150, 120);
    try mouse(&s, window, 150, 120, false);
    try app.check();
    try expectEqual(2, target.count);
    const last = target.last[0..target.len];
    try expect(std.fs.path.isAbsolute(last));
    try expect(std.mem.endsWith(u8, last, std.fs.path.sep_str ++ "x/y"));
}

test "dragging to another window, and with a dialog in front" {
    var t: DropTest = undefined;
    try t.start();
    defer t.end();
    const other: *fltk.Window = try .create(200, 50, "other");
    defer other.destroy();
    const c: *fltk.Input = try .create(&other.group, .init(0, 0, 200, 24), "");
    try other.show();
    try t.s.headless.post(other, .{ .rect = .init(1000, 500, 200, 50) });
    try app.check();
    const from = try dropPlace(t.window, t.a, 5);
    // The events come to the window where the button went down.
    try carry(&t.s, t.window, .{ from, 12 }, .{ 1100, 510 }, .{});
    try testing.expectEqualStrings("two", c.text());

    try t.reset();
    app.setModal(other.widget());
    try expect(!app.dragOver(t.window, from, 12, .text));
    try expect(!app.dropped(t.window, from, 12, .{ .text = "x" }));
    try expect(app.dragOver(other, 10, 10, .text));
    app.dragLeave();
    app.setModal(null);
    try expect(app.dropped(t.window, 290, 12, .{ .text = "x" }));
    try testing.expectEqualStrings("one two threex", t.a.text());
}

test "dropping on what is inside of groups" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 200, "test");
    defer window.destroy();
    const scroll: *fltk.ScrollGroup = try .create(&window.group, .init(0, 0, 150, 100), "");
    const first: *fltk.Input = try .create(scroll.content, .init(0, 0, 100, 24), "");
    const far: *fltk.Input = try .create(scroll.content, .init(0, 300, 100, 24), "");
    const tabs: *fltk.TabGroup = try .create(&window.group, .init(150, 0, 150, 100));
    const card: *fltk.Group = try .create(&tabs.group, .init(0, 20, 150, 80), "Card");
    const inside: *fltk.Input = try .create(card, .init(0, 0, 100, 24), "");
    const hidden: *fltk.Group = try .create(&tabs.group, .{}, "Other");
    _ = try fltk.Input.create(hidden, .init(0, 0, 100, 24), "");
    try window.show();
    try app.check();
    try expect(app.dragOver(window, 20, 12, .text));
    try expectEqual(0, first.drop_at);
    // Leaves the one, then enters the other.
    var place: ?[2]i32 = null;
    for (0..100) |y| if (app.dragOver(window, 170, @intCast(y), .unknown) and inside.drop_at != null) {
        place = .{ 170, @intCast(y) };
        break;
    };
    try expect(place != null);
    try expectEqual(null, first.drop_at);
    try expect(app.dropped(window, place.?[0], place.?[1], .{ .files = &.{ "/a b", "/c" } }));
    try testing.expectEqualStrings("/a b\n/c", inside.text());
    try expectEqual(0, app.current.files.len);
    try expect(!app.dragOver(window, 20, 150, .text));
    // Cut off.
    scroll.area.scrollTo(0, 280);
    try app.check();
    const y = 312 - scroll.area.y;
    try expect(24 < y and y < 100);
    try expect(app.dragOver(window, 20, y, .text));
    try expectEqual(0, far.drop_at);
    app.dragLeave();
    try expectEqual(null, far.drop_at);
}

test "dragging text in an editor" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window, const d = try textWindow(&s, 300, 120);
    defer window.destroy();
    d.editable = true;
    d.group.widget.when = .{ .changed = true };
    d.group.widget.setCallback(countCall, null);
    try d.setText("first\nsecond\nthird\n");
    d.select(13, 6);
    try app.check();
    calls = 0;
    const place = struct {
        fn of(e: *fltk.TextDisplay, at: usize) ![2]i32 {
            const p = try e.placeOf(at);
            const r = e.group.widget.rect;
            const v = e.area.view;
            const line = e.line_height;
            return .{
                r.x + v.x - e.area.x + 4 + @as(i32, @intFromFloat(p.x)),
                r.y + v.y - e.area.y + @as(i32, @intCast(p.row)) * line + @divTrunc(line, 2),
            };
        }
    };
    try carry(&s, window, try place.of(d, 8), try place.of(d, 0), .{});
    try testing.expectEqualStrings("second\nfirst\nthird\n", d.text());
    try expectEqual(7, d.cursor);
    try expectEqual(1, calls);
    try expectEqual(null, d.drop_at);
    try expect((try d.buffer.undo()) != null);
    try testing.expectEqualStrings("first\nsecond\nthird\n", d.text());
    d.select(0, 6);
    try app.check();
    try carry(&s, window, try place.of(d, 2), try place.of(d, 19), .{});
    try testing.expectEqualStrings("second\nthird\nfirst\n", d.text());
    d.select(0, 6);
    try app.check();
    try carry(&s, window, try place.of(d, 2), try place.of(d, 13), .{ .ctrl = true });
    try testing.expectEqualStrings("second\nthird\nsecondfirst\n", d.text());
    // A click.
    d.select(0, 6);
    try app.check();
    const at = try place.of(d, 3);
    try mouse(&s, window, at[0], at[1], true);
    try mouse(&s, window, at[0], at[1], false);
    try app.check();
    try expectEqual(3, d.cursor);
    try expectEqual(3, d.mark);
    d.editable = false;
    try expect(!app.dragOver(window, at[0], at[1], .text));
    d.editable = true;

    // Held at the edge it scrolls.
    const lines: [200][5]u8 = @splat("line\n".*);
    try d.setText(std.mem.asBytes(&lines));
    try app.check();
    try expect(app.dragOver(window, 50, 118, .text));
    const before = d.drop_at.?;
    for (0..8) |_| try app.wait(0.1);
    try expect(0 < d.area.y);
    try expect(before < d.drop_at.?);
    app.dragLeave();
    try app.check();
    const y = d.area.y;
    try app.wait(0.1);
    try expectEqual(y, d.area.y);
}

test "dropping files on fields and choosers" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    {
        const window: *fltk.Window = try .create(300, 60, "test");
        defer window.destroy();
        const f: *fltk.FileInput = try .create(&window.group, .init(0, 0, 300, 50), "");
        f.group.widget.setCallback(countCall, null);
        try f.setText("/old");
        try window.show();
        try app.check();
        calls = 0;
        try expect(app.dropped(window, 100, 40, .{ .files = &.{ "/new/name", "/b" } }));
        try testing.expectEqualStrings("/new/name", f.text());
        try expectEqual(1, calls);
        try expect(app.dropped(window, 299, 40, .{ .text = "s\n" }));
        try testing.expectEqualStrings("/new/names", f.text());
    }
    var fixture: Fixture = try .init();
    defer fixture.deinit();
    const window, const f = try chooserWindow(&s, .{ .directory = "/" });
    defer window.destroy();
    const sub = try std.fs.path.join(testing.allocator, &.{ fixture.path, "sub" });
    defer testing.allocator.free(sub);
    try expect(app.dropped(window, 100, 100, .{ .files = &.{sub} }));
    try testing.expectEqualStrings(sub, f.directory);
    const name = "a10.txt";
    const path = try std.fs.path.join(testing.allocator, &.{ fixture.path, name });
    defer testing.allocator.free(path);
    try expect(app.dropped(window, 100, 100, .{ .files = &.{path} }));
    try testing.expectEqualStrings(fixture.path, f.directory);
    try testing.expectEqualStrings(name, f.name.text());
    try expect(f.list.current != null);
}

test "a target that is hidden or deactivated, and focus after a drop" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 200, "test");
    defer window.destroy();
    const i: *fltk.Input = try .create(&window.group, .init(0, 0, 300, 24), "");
    const d: *fltk.TextDisplay = try .createEditor(&window.group, .init(0, 100, 300, 100), "");
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    try expect(app.dragOver(window, 10, 10, .text));
    i.widget.deactivate();
    try expectEqual(null, i.drop_at);
    i.widget.activate();
    try expect(app.dragOver(window, 10, 190, .text));
    try expect(d.drop_at != null and d.drop_scrolls);
    d.group.widget.hide();
    try expect(d.drop_at == null and !d.drop_scrolls);
    d.group.widget.show();
    try app.check();
    try expect(i.widget.takeFocus());
    try expect(app.dropped(window, 10, 110, .{ .text = "abc" }));
    try testing.expectEqualStrings("abc", d.text());
    try expect(d.group.widget.isFocused());
}

test "every group passes on what is dragged" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const g = &window.group;
    const tiled: *fltk.TiledGroup = try .create(g, .{});
    const in_tile: *fltk.Input = try .create(&tiled.group, .{}, "");
    try tiled.setTiles(fltk.layout.row(&.{fltk.layout.grow(in_tile)}));
    const bar: *fltk.BarGroup = try .create(g, .init(0, 0, 150, 50), "Bar");
    const in_bar: *fltk.Input = try .create(&bar.group, .init(0, 0, 100, 24), "");
    const wizard: *fltk.WizardGroup = try .create(g, .init(0, 0, 150, 40));
    const page: *fltk.Group = try .create(&wizard.group, .init(0, 0, 150, 40), "");
    const in_page: *fltk.Input = try .create(page, .init(0, 0, 100, 24), "");
    const pack: *fltk.PackedGroup = try .create(g, .init(0, 0, 100, 30));
    const in_pack: *fltk.Input = try .create(&pack.group, .init(0, 0, 100, 24), "");
    const value: *fltk.ValueInput = try .create(g, .{}, "");
    const combo: *fltk.ComboBox = try .create(g, .{}, "");
    try g.setLayout(fltk.layout.column(&.{
        fltk.layout.fixed(tiled), fltk.layout.fixed(bar),   fltk.layout.fixed(wizard),
        fltk.layout.fixed(pack),  fltk.layout.fixed(value), fltk.layout.fixed(combo),
    }), .{});
    try window.show();
    try app.check();
    for ([_]*fltk.Input{ in_tile, in_bar, in_page, in_pack, value.input, combo.input }, 0..) |input, n| {
        errdefer std.debug.print("group {d}\n", .{n});
        var x: i32 = 5;
        var y: i32 = 5;
        var w: ?*const fltk.Widget = &input.widget;
        while (w) |v| : (w = if (v.parent) |p| &p.widget else null) if (v.parent != null) {
            x += v.rect.x;
            y += v.rect.y;
        };
        errdefer std.debug.print("at {d} {d}, {any}\n", .{ x, y, input.widget.rect });
        try expect(app.dragOver(window, x, y, .text));
        try expectEqual(0, input.drop_at);
    }
    app.dragLeave();
}

test "tapping alt opens and closes the menu bar" {
    var m: MenuTest = undefined;
    try m.start(.bar);
    defer m.end();
    const input: *fltk.Input = try .create(&m.window.group, .init(0, 50, 100, 24), "");
    try app.check();
    try expect(input.widget.takeFocus());
    const alt: fltk.event.Modifiers = .{ .alt = true };
    const up: fltk.platform.Incoming = .{ .key = .{ .key = .left_alt, .down = false, .modifiers = alt } };
    // Something in between, so it is not a tap.
    const between = [_]fltk.platform.Incoming{
        .{ .key = .{ .key = .char('x'), .down = true, .modifiers = alt } },
        .{ .button = .{ .at = .{ .x = 200, .y = 150 }, .button = .left, .down = true, .time_ms = 0 } },
        .{ .wheel = .{ .at = .{ .x = 200, .y = 150 }, .dx = 0, .dy = 1 } },
        .pointer_leave,
        .focus_out,
    };
    for (between) |incoming| {
        try m.key(.left_alt, .{});
        try m.post(incoming);
        if (incoming == .button) try m.post(.{ .button = .{ .at = .{ .x = 200, .y = 150 }, .button = .left, .down = false, .time_ms = 0 } });
        try m.post(up);
        try app.check();
        try expectEqual(1, app.windows.items.len);
        try expect(!m.s.headless.grabbed);
    }
    try m.post(.focus_in);
    // With another modifier, and only released here.
    try m.key(.left_alt, ctrl);
    try m.post(up);
    try m.post(up);
    // Alt+E opens it, and that is all.
    try m.key(.left_alt, .{});
    try m.key(.char('e'), alt);
    try m.post(up);
    try m.key(.down, .{});
    try m.key(.down, .{});
    try m.key(.enter, .{});
    try app.check();
    try expectEqual(1, calls);
    try expect(m.wrap.flags.state);
    // A tap, then with the arrow keys.
    try m.key(.left_alt, .{});
    try m.post(up);
    try m.key(.down, .{});
    try m.key(.enter, .{});
    try app.check();
    try expectEqual(2, calls);
    try expectEqual(m.open, m.menu.current().?);
    try expectEqual(&input.widget, app.focus().?);
    // The second tap closes it, or nothing would end the menu here.
    for (0..2) |_| {
        try m.key(.left_alt, .{});
        try m.post(up);
    }
    try app.check();
    try expectEqual(2, calls);
    try expectEqual(1, app.windows.items.len);
}

/// Looks at the tooltip while a menu is open, and closes the menu.
const HintCheck = struct {
    m: *MenuTest,
    step: usize = 0,
    seen: [4]?[]const u8 = @splat(null),
    below: bool = false,
    failed: bool = false,

    fn run(data: ?*anyopaque) void {
        const h: *HintCheck = @ptrCast(@alignCast(data.?));
        h.next() catch {
            h.failed = true;
            fltk.Popup.active.?.cancel();
        };
    }
    fn next(h: *HintCheck) !void {
        if (0 < h.step) h.seen[h.step - 1] = tipText();
        if (h.step == 1) if (fltk.Tooltip.shown()) |tip| {
            h.below = h.m.window.widget().rect.y + 24 + 20 <= tip.widget().rect.y;
        };
        const x = h.m.menu.barItem(0).x + 10;
        switch (h.step) {
            0 => try h.m.mouse(x, 24 + 8, null),
            1 => try h.m.mouse(x, 24 + 30, null),
            2 => try h.m.mouse(x + 1, 24 + 8, null),
            3 => try h.m.mouse(250, 190, null),
            else => return h.m.key(.escape, .{}),
        }
        h.step += 1;
        try app.addTimeout(0.02, .{ .function = run, .data = h });
    }
};

test "tooltips in an open menu" {
    var m: MenuTest = undefined;
    try m.start(.bar);
    defer m.end();
    const saved = fltk.Tooltip.delay;
    defer fltk.Tooltip.delay = saved;
    fltk.Tooltip.delay = 0;
    m.open.tooltip = "opens a file";
    var h: HintCheck = .{ .m = &m };
    try app.addTimeout(0.01, .{ .function = HintCheck.run, .data = &h });
    try m.s.headless.click(m.window, m.menu.barItem(0).x + 5, 10);
    try app.check();
    while (app.modal() != null) try app.wait(0.05);
    try expect(!h.failed);
    try expectText("opens a file", h.seen[0].?);
    try expect(h.below);
    try expectEqual(null, h.seen[1]);
    try expect(h.seen[2] != null);
    try expectEqual(null, h.seen[3]);
    try expectEqual(null, fltk.Tooltip.shown());
    try expectEqual(1, app.windows.items.len);
}

test "dragging a scroll group with alt" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const outer: *fltk.ScrollGroup = try .create(&window.group, .init(0, 0, 200, 100), "");
    // This has nothing to scroll itself.
    const inner: *fltk.ScrollGroup = try .create(outer.content, .init(0, 0, 150, 300), "");
    const button: *fltk.Button = try .create(inner.content, .init(0, 0, 50, 20), "a");
    button.widget.setCallback(countCall, null);
    calls = 0;
    try window.show();
    try app.check();
    const Drag = struct {
        fn go(setup: *Setup, win: *fltk.Window, m: fltk.event.Modifiers, x: i32, y: i32, to_y: i32) !void {
            try setup.headless.post(win, .{ .button = .{ .at = .{ .x = x, .y = y, .modifiers = m }, .button = .left, .down = true, .time_ms = 0 } });
            try setup.headless.post(win, .{ .pointer_move = .{ .x = x, .y = to_y, .modifiers = m } });
            try app.check();
        }
        fn end(setup: *Setup, win: *fltk.Window, x: i32, y: i32) !void {
            try setup.headless.post(win, .{ .button = .{ .at = .{ .x = x, .y = y }, .button = .left, .down = false, .time_ms = 0 } });
            try app.check();
        }
    };
    const alt: fltk.event.Modifiers = .{ .alt = true };
    try Drag.go(&s, window, .{}, 100, 80, 50);
    try Drag.end(&s, window, 100, 50);
    try expectEqual(0, outer.area.y);
    try Drag.go(&s, window, alt, 100, 80, 50);
    try expectEqual(30, outer.area.y);
    try expectEqual(.move, outer.group.widget.cursor.?);
    // No further than there is something, and back to where it was held.
    try moveTo(&s, window, 100, -900);
    try expectEqual(200, outer.area.y);
    try moveTo(&s, window, 100, 70);
    try expectEqual(10, outer.area.y);
    try Drag.end(&s, window, 100, 70);
    try expectEqual(null, outer.group.widget.cursor);
    try moveTo(&s, window, 100, 20);
    try expectEqual(10, outer.area.y);
    // The button wants the click itself.
    try Drag.go(&s, window, alt, 10, 5, 6);
    try Drag.end(&s, window, 10, 6);
    try expectEqual(10, outer.area.y);
    try expectEqual(1, calls);
    // Hidden in the middle of it.
    try Drag.go(&s, window, alt, 100, 80, 60);
    try expectEqual(30, outer.area.y);
    outer.group.widget.hide();
    try expectEqual(null, outer.group.widget.cursor);
    outer.group.widget.show();
    try Drag.end(&s, window, 100, 60);
    outer.drag_scrolls = false;
    try Drag.go(&s, window, alt, 100, 80, 60);
    try expectEqual(30, outer.area.y);
}

test "icons for kinds of files" {
    const I = fltk.FileIcon;
    try expectEqual(&I.picture, I.find("Photo.JPG", false));
    try expectEqual(&I.archive, I.find("a.tar.gz", false));
    try expectEqual(&I.sound, I.find("a.ogg", false));
    try expectEqual(&I.film, I.find("a.webm", false));
    try expectEqual(&I.page, I.find("png", false));
    try expectEqual(&I.folder, I.find("pictures.png", true));
    defer I.own = &.{};
    I.own = &.{ .{ .pattern = "*.png", .symbol = &I.film }, .{ .pattern = ".git", .symbol = &I.archive, .directory = true } };
    try expectEqual(&I.film, I.find("a.png", false));
    try expectEqual(&I.picture, I.find("a.gif", false));
    try expectEqual(&I.archive, I.find(".git", true));
    try expectEqual(&I.page, I.find(".git", false));
    try expectEqual(14, I.film.measure(.{ .w = 0, .h = 0 }).w);
}

const scales = [_]f32{ 1, 1.1, 1.25, 4.0 / 3.0, 1.5, 1.75, 2, 2.6, 3 };

test "units and pixels: there and back" {
    for (scales) |scale| {
        const u: fltk.platform.Units = .{ .scale = scale };
        var v: i32 = -50;
        while (v < 3000) : (v += 1) {
            try expectEqual(v, u.placeBack(u.place(v)));
            if (v < 0) continue;
            // Otherwise windows would grow by themselves.
            try expectEqual(v, u.lengthBack(u.length(v)));
            if (v == 0) continue;
            // All pixels of a window are drawn, also if the user gave it any size.
            try expect(v <= fltk.Surface.count(u.lengthBack(v), scale));
            try expect(u.length(v) <= fltk.Surface.count(v, scale));
        }
        // A pixel is within the unit that is drawn there.
        for (0..200) |i| {
            const n: i32 = @intCast(i);
            try expectEqual(n, u.pointBack(@floatFromInt(u.place(n) + @intFromBool(@round(@as(f32, @floatFromInt(n)) * scale) < @as(f32, @floatFromInt(n)) * scale))));
        }
        const r = u.areaBack(.init(7, 8, 13, 1));
        try expect(u.place(r.x) <= 7 and u.place(r.y) <= 8 and 20 <= u.place(r.right()) and 9 <= u.place(r.bottom()));
    }
}

test "canvas: neighbors touch at every scale" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    for (scales) |scale| {
        var surface: fltk.Surface = .{ .scale = scale };
        defer surface.deinit(testing.allocator);
        try surface.resize(testing.allocator, fltk.Surface.count(60, scale), fltk.Surface.count(9, scale));
        try expectEqual(scale, surface.scale);
        @memset(surface.pixels, 0x123456);
        var c: fltk.Canvas = .init(testing.allocator, &surface, &app.fonts);
        defer c.deinit();
        // In steps, as nested widgets do.
        try c.pushMatrix();
        for (0..60) |i| {
            c.color = if (i % 2 == 0) .white else .black;
            c.fillRect(.init(0, 0, 1, 9));
            c.translate(1, 0);
        }
        c.popMatrix();
        for (surface.pixels) |p| try expect(p == 0 or p == 0xffffff);
        // The same places without the steps.
        const copy = try testing.allocator.dupe(u32, surface.pixels);
        defer testing.allocator.free(copy);
        for (0..60) |i| {
            c.color = if (i % 2 == 0) .white else .black;
            c.fillRect(.init(@intCast(i), 0, 1, 9));
        }
        try testing.expectEqualSlices(u32, copy, surface.pixels);
        // A line covers its last unit, and so does a frame.
        c.color = .red;
        c.drawLine(0, 8, 59, 8);
        try expectEqual(0xff0000, surface.at(0, surface.height - 1));
        try expectEqual(0xff0000, surface.at(surface.width - 1, surface.height - 1));
        // Images reach the edges, too.
        c.drawImage(&@as([8 * 4]u8, @splat(255)), 8, 52, 0);
        try expectEqual(0xffffff, surface.at(surface.width - 1, 0));
    }
}

test "images on a surface with a scale" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var surface: fltk.Surface = .{ .scale = 2 };
    defer surface.deinit(testing.allocator);
    try surface.resize(testing.allocator, 8, 8);
    @memset(surface.pixels, 0xffffff);
    var c: fltk.Canvas = .init(testing.allocator, &surface, &app.fonts);
    defer c.deinit();
    const red_and_clear = [_]u8{ 255, 0, 0, 255, 0, 255, 0, 0 };
    c.drawImage(&red_and_clear, 2, 0, 0);
    try expectEqual(0xff0000, surface.at(0, 0));
    try expectEqual(0xff0000, surface.at(0, 1));
    // Clear green leaves no green behind.
    try expectEqual(0xff, surface.at(1, 0) >> 16);
    try expectEqual(surface.at(1, 0) >> 8 & 0xff, surface.at(1, 0) & 0xff);
    try expectEqual(0xffffff, surface.at(3, 0));
    try expectEqual(0xffffff, surface.at(0, 2));
    // One with as many pixels as there are is copied.
    const four = [_]u8{ 1, 2, 3, 255, 4, 5, 6, 255, 7, 8, 9, 255, 10, 11, 12, 255 };
    c.drawImageIn(&four, 2, .init(1, 1, 1, 1));
    try expectEqual(0x010203, surface.at(2, 2));
    try expectEqual(0x0a0b0c, surface.at(3, 3));
    var symbol: fltk.ImageSymbol = .{ .image = .{ .width = 2, .height = 2, .rgba = @constCast(&four) }, .density = 2 };
    try expectEqual(1, symbol.symbol.measure(.{ .w = 0, .h = 0 }).w);
    try symbol.symbol.draw(&c, .init(2, 2, 1, 1));
    try expectEqual(0x040506, surface.at(5, 4));
    // A picture of the same scale is copied, another one stretched.
    var other: fltk.Surface = .{};
    defer other.deinit(testing.allocator);
    try other.resize(testing.allocator, 2, 2);
    @memset(other.pixels, 0x445566);
    c.drawSurface(&other, 2, 0);
    for ([_]u32{ 4, 7 }) |x| try expectEqual(0x445566, surface.at(x, 3));
    try expect(surface.at(4, 4) != 0x445566);
}

test "labels break where they were measured" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const text = "some words that need several lines, because there is little room for them";
    for (scales) |scale| for ([_]i32{ 50, 77, 100, 131 }) |width| {
        const flags: fltk.Flags = .{ .align_wrap = true, .align_left = true, .align_top = true, .align_inside = true };
        const size = try @import("label.zig").measureWith(.helvetica, 12, text, width, flags);
        var surface: fltk.Surface = .{ .scale = scale };
        defer surface.deinit(testing.allocator);
        try surface.resize(testing.allocator, fltk.Surface.count(width + 30, scale), fltk.Surface.count(size.h + 30, scale));
        @memset(surface.pixels, 0xffffff);
        var c: fltk.Canvas = .init(testing.allocator, &surface, &app.fonts);
        defer c.deinit();
        c.font = .helvetica;
        c.size = 12;
        c.color = .black;
        try @import("label.zig").drawText(&c, text, .init(0, 0, width, size.h), flags);
        // The last line is there, and nothing below it.
        const u: fltk.platform.Units = .{ .scale = scale };
        var last: u32 = 0;
        var right: usize = 0;
        for (surface.pixels, 0..) |p, i| if (p != 0xffffff) {
            last = @intCast(i / surface.width);
            right = @max(right, i % surface.width);
        };
        try expect(right <= u.place(width));
        try expect(last <= u.place(size.h));
        try expect(u.place(size.h - 14) < last);
    };
}

test "a window with a scale" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    s.headless.scale = 1.5;
    const window: *fltk.Window = try .create(101, 60, "test");
    defer window.destroy();
    const button: *fltk.Button = try .create(&window.group, .init(10, 10, 41, 25), "&Push");
    button.widget.setCallback(countCall, null);
    calls = 0;
    try window.show();
    try app.check();
    try expectEqual(152, window.surface.width);
    try expectEqual(90, window.surface.height);
    try expect(s.headless.presented.eql(.init(0, 0, 152, 90)));
    // Everything but the drawing is in units.
    try expect(window.widget().rect.eql(.init(window.widget().rect.x, window.widget().rect.y, 101, 60)));
    try s.headless.click(window, 50, 30);
    try app.check();
    try expectEqual(1, calls);
    try s.headless.click(window, 60, 40);
    try app.check();
    try expectEqual(1, calls);
    // Drawing only the button gives the same as drawing everything.
    button.widget.redraw();
    try app.check();
    const alone = try testing.allocator.dupe(u32, window.surface.pixels);
    defer testing.allocator.free(alone);
    window.widget().redraw();
    try app.check();
    try testing.expectEqualSlices(u32, alone, window.surface.pixels);
    // A part that was covered.
    try s.headless.post(window, .{ .expose = .init(1, 1, 1, 1) });
    try app.check();
    try expect(s.headless.presented.x <= 1 and 3 <= s.headless.presented.right() and s.headless.presented.w <= 3);
    // Another screen.
    const count = s.headless.present_count;
    s.headless.scale = 2;
    app.damaged = true;
    try app.check();
    try expectEqual(count + 1, s.headless.present_count);
    try expectEqual(202, window.surface.width);
    try expectEqual(101, window.widget().rect.w);
    // And then nothing more.
    app.damaged = true;
    try app.check();
    try expectEqual(count + 1, s.headless.present_count);
}

test "a shape and a terminal with a scale" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    s.headless.scale = 1.5;
    const window: *fltk.Window = try .create(100, 101, "test");
    defer window.destroy();
    const Half = struct {
        var drawn: u32 = 0;
        fn draw(c: *fltk.Canvas, size: fltk.Rectangle, _: ?*anyopaque) error{OutOfMemory}!void {
            drawn += 1;
            c.fillRect(.init(0, 0, @divTrunc(size.w, 2), size.h));
        }
    };
    Half.drawn = 0;
    window.setShape(.{ .draw = Half.draw });
    const a: *fltk.AnsiWidget = try .create(&window.group, .init(0, 0, 100, 101), "");
    // Before it is shown, in the final scale already.
    for (0..30) |_| try a.print("line\n");
    try window.show();
    try app.check();
    try app.check();
    try expectEqual(1, Half.drawn);
    const mask = s.headless.mask;
    try expectEqual(150, mask.width);
    try expectEqual(152, mask.height);
    try expect(mask.pixels[74] and !mask.pixels[75]);
    try expectEqual(1.5, a.picture.scale);
    // The size stays the same however often it is asked.
    const width = a.picture.width;
    const height = a.picture.height;
    for (0..5) |_| {
        try a.print("more\n");
        try app.check();
    }
    try expectEqual(width, a.picture.width);
    try expectEqual(height, a.picture.height);
    s.headless.scale = 2;
    app.damaged = true;
    try app.check();
    try expectEqual(2, a.picture.scale);
    try expectEqual(2, Half.drawn);
    var ink: usize = 0;
    for (a.picture.pixels) |p| ink += @intFromBool(p != a.widget.style.get(.color).pixel());
    try expect(100 < ink);
}

test "a nine patch with more pixels" {
    // Fixed 4, stretched 2, fixed 4, and the border.
    const n = 12;
    var rgba: [n * n * 4]u8 = @splat(255);
    for (0..n) |y| for (0..n) |x| {
        const on_border = x == 0 or y == 0 or x == n - 1 or y == n - 1;
        const fixed_x = x < 5 or 6 < x;
        const fixed_y = y < 5 or 6 < y;
        const value: u8 = if (!on_border) 200 else if ((x == 0 or x == n - 1) and !fixed_y or (y == 0 or y == n - 1) and !fixed_x) 100 else if (x == n - 1 and y == 0) 50 else 0;
        @memset(rgba[(y * n + x) * 4 ..][0..3], value);
    };
    var patch: fltk.NinePatch = try .init(testing.allocator, &rgba, n, n);
    defer patch.deinit();
    try expectEqual(4, patch.insets.left);
    patch.setDensity(2);
    try expectEqual(2, patch.insets.left);
    try expectEqual(2, patch.insets.bottom);
}

test "scrolling with a scale leaves the same as drawing everything" {
    for ([_]f32{ 1, 1.25, 1.5, 2 }) |scale| {
        var s: Setup = undefined;
        try s.start();
        defer fltk.deinit();
        s.headless.scale = scale;
        const window: *fltk.Window = try .create(401, 303, "test");
        defer window.destroy();
        const g = &window.group;
        const b: *fltk.Browser = try .create(g, .init(3, 3, 150, 101), "");
        var name: [40]u8 = undefined;
        for (0..60) |i| _ = try b.add(try std.fmt.bufPrint(&name, "row number {d}", .{i}));
        const e: *fltk.TextDisplay = try .createEditor(g, .init(157, 3, 201, 101), "");
        for (0..60) |i| try e.insert(try std.fmt.bufPrint(&name, "line {d} of this text, which is long\n", .{i}));
        const scroll: *fltk.ScrollGroup = try .create(g, .init(3, 111, 151, 99), "");
        for (0..20) |i| _ = try fltk.Button.create(scroll.content, .init(1, @intCast(i * 27), 101, 25), "Button");
        const h: *fltk.HelpView = try .create(g, .init(157, 111, 201, 99), "");
        const part = "<p>Some <b>words</b> in a page that is long enough to be scrolled.</p><hr>";
        const page: [12][part.len]u8 = @splat(part.*);
        try h.setText(std.mem.sliceAsBytes(&page));
        const in: *fltk.Input = try .create(g, .init(3, 217, 151, 25), "");
        try in.setText("illicit fluffy text that is wider than this field, WWWW");
        try window.show();
        try app.check();
        for ([_]f32{ 1, 1, 0.37, 0.4, -1, 2, 0.11, -0.7, 3 }) |by| {
            for ([_][2]i32{ .{ 50, 50 }, .{ 200, 50 }, .{ 50, 150 }, .{ 200, 150 } }) |p| try wheel(&s, window, p[0], p[1], by);
            try app.check();
            const alone = try testing.allocator.dupe(u32, window.surface.pixels);
            defer testing.allocator.free(alone);
            window.widget().redraw();
            try app.check();
            try testing.expectEqualSlices(u32, alone, window.surface.pixels);
        }
    }
}

test "old lines of a terminal stay where they belong at every scale" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    for (scales) |scale| {
        s.headless.scale = scale;
        const window: *fltk.Window = try .create(120, 203, "test");
        defer window.destroy();
        const a: *fltk.AnsiWidget = try .create(&window.group, .init(0, 0, 120, 203), "");
        try window.show();
        try app.check();
        const start = a.y;
        try a.print("\n");
        const height = a.y - start;
        for (0..101) |i| try a.print(if (i % 2 == 0) "\x1b[41m    \x1b[0m\n" else "\x1b[42m    \x1b[0m\n");
        // From below, the last one is red.
        var y = a.y - height;
        var red = true;
        const u: fltk.platform.Units = .{ .scale = scale };
        while (height < y) : (y -= height) {
            const p = a.picture.at(@intCast(u.place(start + 5)), @intCast(@divTrunc(u.place(y) + u.place(y + height), 2)));
            try expectEqual(red, 0 < p >> 16);
            // Also close to the edges.
            for ([_]i32{ u.place(y) + 1, u.place(y + height) - 2 }) |edge| {
                try expectEqual(p, a.picture.at(@intCast(u.place(start + 5)), @intCast(edge)));
            }
            try expect(p != 0xffffff);
            red = !red;
        }
    }
}

test "browser rows with widgets" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(420, 124, "test");
    defer window.destroy();
    const b: *fltk.Browser = try .create(&window.group, .init(10, 10, 400, 104), "");
    const plain = try b.add("text");
    const check: *fltk.Button = try .createCheck(b.items, .{}, "check");
    check.widget.setCallback(countCall, null);
    const line: *fltk.Group = try .create(b.items, .{}, "");
    const input: *fltk.Input = try .create(line, .{}, "Name:");
    const push: *fltk.Button = try .create(line, .{}, "Push");
    push.widget.setCallback(countCall, null);
    try line.setLayout(fltk.layout.row(&.{ fltk.layout.grow(input), fltk.layout.fixed(push) }), .{});
    const inner: *fltk.Submenu = try .create(b.items, "more");
    const deep: *fltk.Button = try .createCheck(&inner.group, .{}, "deep");
    for (0..20) |_| _ = try b.add("more text");
    calls = 0;
    try window.show();
    try app.check();
    // As high as they measure, and as wide as there is room.
    try expectEqual((try check.widget.measure()).h, check.widget.rect.h);
    try expectEqual((try line.widget.measure()).h, line.widget.rect.h);
    try expectEqual(b.area.view.w, b.area.content.w);
    try expectEqual(b.area.view.right(), check.widget.rect.right());
    try expect(push.widget.rect.right() <= line.widget.rect.w);
    // A group with a layout is no tree.
    try expect(!try b.setOpen(.init(&.{2}), true));

    const Place = struct {
        fn x(w: *const fltk.Widget) i32 {
            return w.rect.x + @divTrunc(w.rect.w, 2) + if (w.parent) |p| corner(&p.widget)[0] else 0;
        }
        fn y(w: *const fltk.Widget) i32 {
            return w.rect.y + @divTrunc(w.rect.h, 2) + if (w.parent) |p| corner(&p.widget)[1] else 0;
        }
        fn corner(start: *const fltk.Widget) [2]i32 {
            var at: [2]i32 = .{ 0, 0 };
            var w = start;
            while (w.parent) |p| : (w = &p.widget) {
                at[0] += w.rect.x;
                at[1] += w.rect.y;
            }
            return at;
        }
    };
    try s.headless.click(window, Place.x(&check.widget), Place.y(&check.widget));
    try app.check();
    try expectEqual(1, calls);
    try expect(check.widget.flags.state);
    try expect((try b.currentItem()).? == &check.widget);
    try s.headless.click(window, Place.x(&push.widget), Place.y(&push.widget));
    try app.check();
    try expectEqual(2, calls);
    try expect((try b.currentItem()).? == &line.widget);
    try expectEqual(2, b.find(&push.widget).?.indexes[0]);
    // Text goes where it was clicked.
    try s.headless.click(window, Place.x(&input.widget), Place.y(&input.widget));
    try s.headless.post(window, .{ .key = .{ .key = @fromBackingInt('a'), .down = true, .text = "a" } });
    try app.check();
    try expectText("a", input.text());
    // The arrow keys go to the next row and take the focus along.
    try s.headless.post(window, .{ .key = .{ .key = .up, .down = true } });
    try app.check();
    try expect((try b.currentItem()).? == &check.widget);
    try expect(app.focus() == &check.widget);
    try s.headless.post(window, .{ .key = .{ .key = .up, .down = true } });
    try app.check();
    try expect((try b.currentItem()).? == plain);
    try expect(app.focus() == &b.group.widget);
    // Text can be dropped there.
    try expect(app.dragOver(window, Place.x(&input.widget), Place.y(&input.widget), .text));
    app.dragLeave();

    // In a tree, and gone when that closes.
    _ = try b.setOpen(.init(&.{3}), true);
    try b.reveal(.init(&.{ 3, 0 }));
    try app.check();
    try s.headless.click(window, Place.x(&deep.widget), Place.y(&deep.widget));
    try app.check();
    try expect(deep.widget.flags.state);
    try expect(deep.widget.takeFocus());
    _ = try b.setOpen(.init(&.{3}), false);
    try expect(app.focus() == &b.group.widget);
    try app.check();

    // What was scrolled away gets no clicks.
    const old_x = Place.x(&check.widget);
    const old_y = Place.y(&check.widget);
    try wheel(&s, window, 50, 50, 5);
    try app.check();
    const before = calls;
    try s.headless.click(window, old_x, old_y);
    try app.check();
    try expectEqual(before, calls);
    try wheel(&s, window, 50, 50, -50);
    try app.check();

    // More room for all when one needs more.
    const y = inner.group.widget.parent.?.find(&inner.group.widget).?;
    try expectEqual(3, y);
    const height = line.widget.rect.h;
    try push.widget.setStyle(.label_size, 30);
    push.widget.relayout();
    try app.check();
    try expect(height < line.widget.rect.h);
    try expectEqual(line.widget.rect.h, (try line.widget.measure()).h);
    // Drawing one changes nothing else.
    push.widget.redraw();
    try app.check();
    const alone = try testing.allocator.dupe(u32, window.surface.pixels);
    defer testing.allocator.free(alone);
    window.widget().redraw();
    try app.check();
    try testing.expectEqualSlices(u32, alone, window.surface.pixels);
    // Up and down stay in the column, and begin at the first widget.
    const second: *fltk.Group = try .create(b.items, .{}, "");
    const second_input: *fltk.Input = try .create(second, .{}, "");
    const second_push: *fltk.Button = try .create(second, .{}, "Push");
    try second.setLayout(fltk.layout.row(&.{ fltk.layout.grow(second_input), fltk.layout.fixed(second_push) }), .{});
    b.items.remove(&second.widget);
    try b.items.insert(&second.widget, 3);
    try app.check();
    const up: fltk.platform.Incoming = .{ .key = .{ .key = .up, .down = true } };
    const down: fltk.platform.Incoming = .{ .key = .{ .key = .down, .down = true } };
    b.setCurrent(.init(&.{2}));
    try expect(push.widget.takeFocus());
    try s.headless.post(window, down);
    try app.check();
    try expect(app.focus() == &second_push.widget);
    try s.headless.post(window, up);
    try app.check();
    try expect(app.focus() == &push.widget);
    b.setCurrent(.init(&.{4}));
    try expect(b.group.widget.takeFocus());
    app.setFocus(&b.group.widget);
    try s.headless.post(window, up);
    try app.check();
    try expect(app.focus() == &second_input.widget);
    second.widget.destroy();
    try app.check();
    // Rows may go away while they have the focus.
    try expect(input.widget.takeFocus());
    line.widget.destroy();
    try app.check();
    try expect((try b.item(.init(&.{2}))) == &inner.group.widget);
}

test "the state and the icon of a window" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var rgba: [3 * 2 * 4]u8 = @splat(255);
    const picture: fltk.png.Image = .{ .width = 3, .height = 2, .rgba = &rgba };
    var big: [4 * 4 * 4]u8 = @splat(255);
    const other: fltk.png.Image = .{ .width = 4, .height = 4, .rgba = &big };
    fltk.Window.default_icon = &picture;
    defer fltk.Window.default_icon = null;
    const window: *fltk.Window = try .create(100, 50, "test");
    defer window.destroy();
    window.setState(.maximized);
    try window.show();
    try expectEqual(.maximized, s.headless.state);
    try expect(s.headless.icon_size.eql(.sized(3, 2)));
    try window.setIcon(&other);
    try expect(s.headless.icon_size.eql(.sized(4, 4)));
    // It is only true when the system says so.
    window.setState(.fullscreen);
    try expectEqual(.fullscreen, s.headless.state);
    try expectEqual(.maximized, window.state);
    try s.headless.post(window, .{ .state = .fullscreen });
    try s.headless.post(window, .{ .rect = .init(0, 0, 640, 480) });
    try app.check();
    try expectEqual(.fullscreen, window.state);
    try expectEqual(640, window.surface.width);
    // One inside of another has none.
    const inside: *fltk.Window = try .createInside(&window.group, .init(0, 0, 20, 20), "");
    inside.setState(.minimized);
    try expectEqual(.normal, inside.state);
}

test "preferences: what is saved comes back" {
    const io = testing.io;
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const base = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(base);
    const path = try std.fs.path.join(gpa, &.{ base, "new/dir/app.prefs" });
    defer gpa.free(path);
    const Mode = enum { slow, fast };
    var every: [256]u8 = undefined;
    for (&every, 0..) |*c, i| c.* = @intCast(i);
    const long = "a line that is so long that it has to be written in several pieces, \\ and \r\n with \xc3\xa4\xc3\xb6\xc3\xbc\x01\x7f in it, and more of it, and more of it, and even more of it, until the end";
    {
        var p: fltk.Preferences = try .openFile(gpa, io, path, "example.org", "app");
        defer p.deinit();
        try p.root.set("count", 42);
        try p.root.set("size", @as(f64, 0.1));
        try p.root.set("large", @as(f64, 1.5e300));
        try p.root.set("on", true);
        const inner = try p.root.group("tools/brush");
        try expect(inner == p.root.findGroup("tools").?.findGroup("brush").?);
        try inner.set("mode", Mode.fast);
        try inner.setText("text", long);
        try inner.setText("empty", "");
        try inner.setText("every", &every);
        try inner.setText("colon", ":a:b [c] +d");
        try inner.setData("data", &every);
        for ([_][]const u8{ "", "a:b", "a\nb", "+a", ";a", "[a" }) |bad| try testing.expectError(error.InvalidName, inner.setText(bad, "x"));
        for ([_][]const u8{ "", "a//b", "a]", "/a", "../a/" }) |bad| try testing.expectError(error.InvalidName, inner.group(bad));
        try expectEqual(0, inner.groups.items.len);
        try p.save();
        try expect(!p.root.changed);
        // Too long for FLTK 2, but only all together.
        const deep = try p.root.group(&@as([60]u8, @splat('a')));
        try testing.expectError(error.InvalidName, deep.group(&@as([65]u8, @splat('b'))));
        _ = try deep.group(&@as([64]u8, @splat('b')));
        try expect(p.root.removeGroup(deep.name));
        p.root.changed = false;
        // The same again is no change.
        try p.root.set("count", 42);
        try expect(!p.root.changed);
        const more = try p.dataDirectory(gpa);
        defer gpa.free(more);
        try expectText("app", std.fs.path.basename(more));
        try tmp.dir.access(io, "new/dir/app", .{});
    }
    {
        var p: fltk.Preferences = try .openFile(gpa, io, path, "example.org", "app");
        defer p.deinit();
        try expect(!p.root.changed);
        try expectEqual(42, p.root.get(i32, "count"));
        try expectEqual(42, p.root.get(u8, "count"));
        try expectEqual(0.1, p.root.get(f64, "size"));
        try expectEqual(1.5e300, p.root.get(f64, "large"));
        try expectEqual(true, p.root.get(bool, "on"));
        const inner = p.root.findGroup("tools/brush").?;
        try expectEqual(Mode.fast, inner.get(Mode, "mode"));
        try expectEqual(@as(?i32, null), inner.get(i32, "mode"));
        try expectEqual(@as(?i32, null), inner.get(i32, "no"));
        try expectText(long, inner.text("text").?);
        try expectText("", inner.text("empty").?);
        try testing.expectEqualSlices(u8, &every, inner.text("every").?);
        try expectText(":a:b [c] +d", inner.text("colon").?);
        const data = (try inner.data(gpa, "data")).?;
        defer gpa.free(data);
        try testing.expectEqualSlices(u8, &every, data);
        try expectEqual(@as(?[]u8, null), try inner.data(gpa, "text"));
        try expect(inner.remove("text") and !inner.remove("text"));
        try expect(p.root.removeGroup("tools") and !p.root.removeGroup("tools"));
        try expect(p.root.changed);
    }
    // It is not saved by itself.
    var p: fltk.Preferences = try .openFile(gpa, io, path, "example.org", "app");
    defer p.deinit();
    try expect(p.root.findGroup("tools/brush") != null);
}

test "preferences: files of FLTK 2, and broken ones" {
    const io = testing.io;
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const base = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(base);
    const path = try std.fs.path.join(gpa, &.{ base, "a.prefs" });
    defer gpa.free(path);
    try tmp.dir.writeFile(io, .{ .sub_path = "a.prefs", .data = "; FLTK preferences file format 1.0\n; vendor: v\n; application: a\n" ++
        "\n[.]\n\n; a remark\nn:3\nname:M\\303\\274ller\\nx\\\\y\nlong:ab\\1\n+01cd\n+ef\nalone\n" ++
        "\n[./a/b]\n\nx: 7\r\n\n[./a]\n\ny:8\n[else]\nlost:1\n[./bad//name]\nlost:2\n[.]\nn:4\nend:\\" });
    var p: fltk.Preferences = try .openFile(gpa, io, path, "v", "a");
    defer p.deinit();
    try expectEqual(4, p.root.get(i32, "n"));
    try expectText("M\xc3\xbcller\nx\\y", p.root.text("name").?);
    try expectText("abAcdef", p.root.text("long").?);
    try expectText("", p.root.text("alone").?);
    try expectText("\\", p.root.text("end").?);
    try expectEqual(7, p.root.findGroup("a/b").?.get(i32, "x"));
    try expectEqual(8, p.root.findGroup("a").?.get(i32, "y"));
    try expect(p.root.text("lost") == null);
    // Remarks stay.
    try p.root.set("n", 5);
    const can_set = std.Io.File.Permissions.has_executable_bit;
    if (can_set) try tmp.dir.setFilePermissions(io, "a.prefs", .fromMode(0o600), .{});
    try p.save();
    if (can_set) try expectEqual(0o600, (try tmp.dir.statFile(io, "a.prefs", .{})).permissions.toMode() & 0o777);
    const now = try tmp.dir.readFileAlloc(io, "a.prefs", gpa, .unlimited);
    defer gpa.free(now);
    try expect(std.mem.indexOf(u8, now, "\n; a remark\nn:5\n") != null);
    var random: std.Random.DefaultPrng = .init(1);
    for (0..300) |_| {
        const noise = try gpa.dupe(u8, now);
        defer gpa.free(noise);
        for (0..8) |_| noise[random.random().uintLessThan(usize, noise.len)] = "[]:+;\\\n/.\x001"[random.random().uintLessThan(usize, 11)];
        try tmp.dir.writeFile(io, .{ .sub_path = "b.prefs", .data = noise });
        const other = try std.fs.path.join(gpa, &.{ base, "b.prefs" });
        defer gpa.free(other);
        var q: fltk.Preferences = try .openFile(gpa, io, other, "v", "a");
        q.deinit();
    }
}

test "idle callbacks take turns" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const Counter = struct {
        var order: [8]u8 = undefined;
        var n: usize = 0;
        fn call(data: ?*anyopaque) void {
            const which: *const u8 = @ptrCast(data.?);
            order[n] = which.*;
            n += 1;
            // Does not call them again from here.
            app.check() catch unreachable;
            if (n == 5) app.removeIdle(.{ .function = call, .data = data });
        }
    };
    Counter.n = 0;
    const a: u8 = 'a';
    const b: u8 = 'b';
    try app.addIdle(.{ .function = Counter.call, .data = @constCast(&a) });
    try app.addIdle(.{ .function = Counter.call, .data = @constCast(&b) });
    // Would fail if it waited, as nothing ends that.
    for (0..7) |_| try app.wait(null);
    try expectText("ababa" ++ "bb", Counter.order[0..Counter.n]);
    try expect(!app.hasIdle(.{ .function = Counter.call, .data = @constCast(&a) }));
    app.removeIdle(.{ .function = Counter.call, .data = @constCast(&b) });
}

test "watching files" {
    if (!app.can_watch_files or !@import("builtin").link_libc) return error.SkipZigTest;
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var pipe: [2]std.c.fd_t = undefined;
    try expectEqual(0, std.c.pipe(&pipe));
    defer _ = std.c.close(pipe[0]);
    const Reader = struct {
        var got: [10]u8 = undefined;
        var length: usize = 0;
        var ended = false;
        var writes: usize = 0;
        fn read(file: std.c.fd_t, _: ?*anyopaque) void {
            const n = std.c.read(file, got[length..].ptr, 10 - length);
            if (0 < n) length += @intCast(n) else {
                ended = true;
                app.removeFile(file, .{ .read = true });
            }
        }
        fn write(file: std.c.fd_t, _: ?*anyopaque) void {
            writes += 1;
            app.removeFile(file, .{ .write = true });
        }
    };
    Reader.length = 0;
    Reader.ended = false;
    Reader.writes = 0;
    try app.addFile(pipe[0], .{ .read = true }, .{ .function = Reader.read });
    try app.addFile(pipe[1], .{ .write = true }, .{ .function = Reader.write });
    try app.wait(0.001);
    try app.wait(0.001);
    try expectEqual(1, Reader.writes);
    try expectEqual(0, Reader.length);
    try expectEqual(3, std.c.write(pipe[1], "abc", 3));
    try app.wait(null);
    try expectText("abc", Reader.got[0..Reader.length]);
    _ = std.c.close(pipe[1]);
    try app.wait(null);
    try expect(Reader.ended);
}

test "favorites in the file chooser" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var x: Fixture = try .init();
    defer x.deinit();
    const gpa = testing.allocator;
    const sub = try std.fs.path.join(gpa, &.{ x.path, "sub" });
    defer gpa.free(sub);
    const path = try std.fs.path.join(gpa, &.{ x.path, "f.prefs" });
    defer gpa.free(path);
    var prefs: fltk.Preferences = try .openFile(gpa, testing.io, path, "fltk.org", "filechooser");
    defer prefs.deinit();
    try prefs.root.setText("favorite00", "/no/such/place");
    try prefs.root.setText("favorite01", "relative");
    fltk.FileChooser.favorites = &prefs;
    defer fltk.FileChooser.favorites = null;
    {
        const window, const f = try chooserWindow(&s, .{ .directory = sub });
        defer window.destroy();
        const items = &f.place_list.items.children;
        const before = items.items.len;
        try expectEqual(f.fixed_places + 1, before);
        const check = f.favorite.?;
        try expect(!check.value());
        var x_at: i32 = 8;
        var y_at: i32 = 8;
        var w: *fltk.Widget = &check.widget;
        while (w.parent) |p| : (w = &p.widget) {
            x_at += w.rect.x;
            y_at += w.rect.y;
        }
        try s.headless.click(window, x_at, y_at);
        try app.check();
        try expect(check.value());
        try expectEqual(before + 1, items.items.len);
        try expectText(sub, prefs.root.text("favorite01").?);
        // It was saved.
        var other: fltk.Preferences = try .openFile(gpa, testing.io, path, "fltk.org", "filechooser");
        defer other.deinit();
        try expectText(sub, other.root.text("favorite01").?);
        try f.go(x.path);
        try expect(!check.value());
        try f.go(sub);
        try expect(check.value());
        try app.check();
    }
    const window, const f = try chooserWindow(&s, .{ .directory = x.path });
    defer window.destroy();
    // Shows it, and takes it away.
    _ = try f.place_list.selectOnly(.init(&.{@intCast(f.place_list.items.children.items.len - 1)}));
    f.place_list.group.widget.doCallback();
    try expectText(sub, f.directory);
    try expect(f.favorite.?.value());
    _ = f.favorite.?.widget.setState(false);
    f.favorite.?.widget.doCallback();
    try expectEqual(f.fixed_places + 1, f.place_list.items.children.items.len);
    try expect(prefs.root.text("favorite01") == null);
    try expectText("/no/such/place", prefs.root.text("favorite00").?);
    try app.check();
}

test "where the text cursor is" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 200, "test");
    defer window.destroy();
    const inner: *fltk.Group = try .create(&window.group, .init(20, 30, 260, 160), "");
    const input: *fltk.Input = try .create(inner, .init(10, 5, 200, 24), "");
    const editor: *fltk.TextDisplay = try .createEditor(inner, .init(0, 40, 260, 120), "");
    try input.setText("abc");
    try editor.setText("one\ntwo\nthree");
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    _ = input.widget.takeFocus();
    input.select(0, 0);
    try app.check();
    const first = s.headless.text_spot;
    try expect(30 <= first.x and first.x < 36 and 35 <= first.y and first.bottom() <= 59);
    // Also with a selection, as it will be replaced.
    input.select(3, 0);
    try app.check();
    try expect(first.x + 10 < s.headless.text_spot.x);
    _ = editor.group.widget.takeFocus();
    try app.check();
    const top = s.headless.text_spot;
    try expect(20 <= top.x and top.x < 40 and 70 <= top.y and top.y < 80);
    try s.headless.post(window, .{ .key = .{ .key = .down, .down = true } });
    try app.check();
    try expectEqual(top.y + editor.line_height, s.headless.text_spot.y);
    // It moves with the widgets around it.
    inner.widget.resize(.init(25, 30, 260, 160));
    try app.check();
    try expectEqual(top.x + 5, s.headless.text_spot.x);
    // Nobody else can say where it is.
    app.setTextSpot(&input.widget, .init(1, 2, 3, 4));
    window.widget().redraw();
    try app.check();
    try expectEqual(top.x + 5, s.headless.text_spot.x);
}

fn composeText(s: *Setup, window: *fltk.Window, text: []const u8, caret: usize, chosen: [2]usize) !void {
    try s.headless.post(window, .{ .composing = .{ .text = text, .caret = caret, .chosen = chosen } });
    try app.check();
}

/// What comes next is typed where it was composed, and the difference is only the line below it.
fn expectLikeTyped(s: *Setup, window: *fltk.Window, y: i32, text: []const u8) !void {
    try composeText(s, window, text, text.len, .{ 0, 0 });
    const shown = try fieldPixels(window, y);
    defer testing.allocator.free(shown);
    try s.headless.post(window, .{ .composing = .{} });
    try s.headless.post(window, .{ .text = text });
    try app.check();
    try expectEqual(1, try differentRows(window, y, shown));
}

/// Of a field that is 200 by 24.
fn fieldPixels(window: *fltk.Window, y: i32) ![]u32 {
    var all: std.ArrayList(u32) = .empty;
    errdefer all.deinit(testing.allocator);
    for (0..24) |row| try all.appendSlice(testing.allocator, window.surface.row(10, y + @as(i32, @intCast(row)), 200));
    return all.toOwnedSlice(testing.allocator);
}

fn differentRows(window: *fltk.Window, y: i32, other: []const u32) !usize {
    const now = try fieldPixels(window, y);
    defer testing.allocator.free(now);
    var count: usize = 0;
    for (0..24) |row| count += @intFromBool(!std.mem.eql(u32, now[row * 200 ..][0..200], other[row * 200 ..][0..200]));
    return count;
}

test "composed text is shown in a field, but not a part of it" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 200, "test");
    defer window.destroy();
    const input: *fltk.Input = try .create(&window.group, .init(10, 5, 200, 24), "");
    const other: *fltk.Input = try .create(&window.group, .init(10, 40, 200, 24), "");
    const output: *fltk.Input = try .createOutput(&window.group, .init(10, 75, 200, 24), "");
    for ([_]*fltk.Input{ input, other }) |i| {
        i.widget.when = .{ .changed = true };
        i.widget.callback = .{ .function = countCall };
    }
    try input.setText("abcd");
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    _ = input.widget.takeFocus();
    input.select(2, 2);
    try app.check();
    calls = 0;
    const spot = s.headless.text_spot;
    const before = try fieldPixels(window, 5);
    defer testing.allocator.free(before);
    // The text after it moves, and the input method hears where it begins.
    try composeText(&s, window, "xyz", 3, .{ 0, 0 });
    try expectText("abcd", input.text());
    try expectEqual(spot, s.headless.text_spot);
    try expect(2 < try differentRows(window, 5, before));
    // As if it was typed, except for the line below it.
    {
        const same: *fltk.Input = try .create(&window.group, .init(10, 110, 200, 24), "");
        defer same.widget.destroy();
        try same.setText("abxyzcd");
        try composeText(&s, window, "", 0, .{ 0, 0 });
        _ = same.widget.takeFocus();
        same.select(5, 5);
        try app.check();
        const typed = try fieldPixels(window, 110);
        defer testing.allocator.free(typed);
        _ = input.widget.takeFocus();
        input.select(2, 2);
        try composeText(&s, window, "xyz", 3, .{ 0, 0 });
        try expectEqual(1, try differentRows(window, 5, typed));
        // A thicker one below the chosen part.
        try composeText(&s, window, "xyz", 3, .{ 1, 3 });
        try expectEqual(2, try differentRows(window, 5, typed));
        try expect(spot.x < s.headless.text_spot.x);
    }
    try expectEqual(0, calls);
    // It takes the place of the selection, which is back if nothing comes of it.
    input.select(1, 3);
    try composeText(&s, window, "xyz", 0, .{ 0, 0 });
    try expectText("bc", input.selected());
    try composeText(&s, window, "", 0, .{ 0, 0 });
    try expectText("bc", input.selected());
    try composeText(&s, window, "xyz", 0, .{ 0, 0 });
    try s.headless.post(window, .{ .composing = .{} });
    try s.headless.post(window, .{ .text = "XYZ" });
    try app.check();
    try expectText("aXYZd", input.text());
    try expectEqual(1, calls);
    try expect(app.composedIn(&input.widget) == null);
    try input.undo();
    try expectText("abcd", input.text());

    // Where the direction changes the cursor is beside it.
    input.select(2, 2);
    try expectLikeTyped(&s, window, 5, "\u{5d0}\u{5d1}");
    try input.setText("abcd");

    // Another widget with the focus ends it. What the input method keeps goes where it was.
    calls = 0;
    input.select(4, 4);
    s.headless.composed_kept = "kept";
    s.headless.composing_ended = 0;
    try composeText(&s, window, "xyz", 0, .{ 0, 0 });
    _ = other.widget.takeFocus();
    try expectEqual(1, s.headless.composing_ended);
    try expectText("abcdkept", input.text());
    try expectText("", other.text());
    try expectEqual(1, calls);
    try expect(app.composedIn(&other.widget) == null);
    // So does a click, and that the window loses the keyboard.
    try composeText(&s, window, "xyz", 0, .{ 0, 0 });
    try s.headless.click(window, 200, 50);
    try app.check();
    try expectEqual(2, s.headless.composing_ended);
    try expectText("kept", other.text());
    try expectEqual(4, other.cursor);
    try composeText(&s, window, "xyz", 0, .{ 0, 0 });
    try s.headless.post(window, .focus_out);
    try app.check();
    try expectEqual(3, s.headless.composing_ended);
    try expectText("keptkept", other.text());
    try composeText(&s, window, "xyz", 0, .{ 0, 0 });
    try expectEqual(3, s.headless.composing_ended);
    try s.headless.post(window, .focus_in);
    // Not if it comes to another window, or while a menu has the keys.
    const second: *fltk.Window = try .create(100, 100, "second");
    try second.show();
    try composeText(&s, second, "xyz", 0, .{ 0, 0 });
    try expect(app.composedIn(&other.widget) == null);
    second.destroy();
    const saved = app.beginGrab(window.widget(), window.handle.?);
    try composeText(&s, window, "xyz", 0, .{ 0, 0 });
    try expect(app.composedIn(&other.widget) == null);
    app.endGrab(saved);
    _ = other.widget.takeFocus();
    // Not in what only shows text.
    _ = output.widget.takeFocus();
    try composeText(&s, window, "xyz", 0, .{ 0, 0 });
    try expect(app.composedIn(&output.widget) == null);
    // Nobody gets it if the widget goes away.
    const last: *fltk.Input = try .create(&window.group, .init(10, 110, 200, 24), "");
    try app.check();
    _ = last.widget.takeFocus();
    try composeText(&s, window, "xyz", 0, .{ 0, 0 });
    try expect(app.composedIn(&last.widget) != null);
    last.widget.destroy();
    try expectEqual(4, s.headless.composing_ended);
    try app.check();
}

test "what is composed gets into cells and numbers before they lose the focus" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const gpa = testing.allocator;
    var m: EditTable = .{};
    defer m.list.deinit(gpa);
    for (0..3) |i| try m.list.append(gpa, .{ .number = @intCast(2 * i) });
    const window: *fltk.Window = try .create(320, 240, "test");
    defer window.destroy();
    const t: *fltk.Table = try .create(&window.group, .init(10, 10, 300, 120), "");
    const other: *fltk.Input = try .create(&window.group, .init(100, 200, 100, 25), "");
    const number: *fltk.ValueInput = try .create(&window.group, .init(100, 160, 100, 25), "");
    m.table = t;
    try t.setColumns(&.{.{ .label = "Name", .width = 90, .editable = true }});
    try t.setSource(.{ .context = &m, .vtable = &.{ .rows = EditTable.rows, .cell = EditTable.cell, .edit = EditTable.edit } });
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    s.headless.composed_kept = "42";
    try expect(try t.startEdit(1, 0));
    try composeText(&s, window, "xyz", 0, .{ 0, 0 });
    try expect(app.composedIn(&t.editor.?.widget) != null);
    _ = other.widget.takeFocus();
    try expect(t.editing == null);
    try expectText("42", m.name(1));
    try expectEqual(1, m.edits);

    number.input.select(number.input.text().len, 0);
    _ = number.input.widget.takeFocus();
    try composeText(&s, window, "xyz", 0, .{ 0, 0 });
    _ = other.widget.takeFocus();
    try expectEqual(42, number.value());

    // The callback destroys what was going to get the focus.
    const last: *fltk.Input = try .create(&window.group, .init(210, 200, 100, 25), "");
    other.widget.when = .{ .changed = true };
    other.widget.callback = .{ .function = destroyOther, .data = &last.widget };
    try composeText(&s, window, "xyz", 0, .{ 0, 0 });
    app.setFocus(&last.widget);
    try expect(app.focus() == &other.widget);
    try expectText("42", other.text());
    try app.check();
}

fn destroyOther(_: *fltk.Widget, data: ?*anyopaque) void {
    const w: *fltk.Widget = @ptrCast(@alignCast(data.?));
    w.destroy();
}

fn destroyWindowOf(w: *fltk.Widget, _: ?*anyopaque) void {
    w.topWindow().?.destroy();
}

test "a window that goes away when composing ends" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 200, "test");
    const input: *fltk.Input = try .create(&window.group, .init(10, 5, 200, 24), "");
    input.widget.when = .{ .changed = true };
    input.widget.callback = .{ .function = destroyWindowOf };
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    _ = input.widget.takeFocus();
    s.headless.composed_kept = "kept";
    try composeText(&s, window, "xyz", 0, .{ 0, 0 });
    try s.headless.post(window, .{ .button = .{ .at = .{ .x = 100, .y = 100 }, .button = .left, .down = true, .time_ms = 0 } });
    try app.check();
    try expectEqual(0, app.windows.items.len);
}

test "composed text in an editor" {
    var prng: std.Random.DefaultPrng = .init(5);
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 400, "test");
    defer window.destroy();
    const editor: *fltk.TextDisplay = try .createEditor(&window.group, .init(0, 0, 200, 150), "");
    const other: *fltk.TextDisplay = try .createEditor(&window.group, .init(0, 200, 200, 150), "");
    editor.setWrap(true, 0);
    other.setWrap(true, 0);
    try editor.setText("one\ntwo words\nthree");
    try other.setBuffer(editor.buffer);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    _ = editor.group.widget.takeFocus();
    editor.select(7, 7);
    try app.check();
    calls = 0;
    editor.group.widget.when = .{ .changed = true };
    editor.group.widget.callback = .{ .function = countCall };
    const spot = s.headless.text_spot;
    const word = try editor.placeOf(8);
    try expectEqual(3, editor.rowCount());
    try composeText(&s, window, "xyz", 3, .{ 0, 0 });
    try expectText("one\ntwo words\nthree", editor.text());
    try expectEqual(spot, s.headless.text_spot);
    const moved = try editor.placeOf(8);
    try expect(word.x + 10 < moved.x and moved.row == word.row);
    try expectEqual(word.x, (try other.placeOf(8)).x);
    // The mouse finds what is around it.
    try expectEqual(8, try editor.placeIn(1, moved.x + 0.1));
    try expectEqual(6, try editor.placeIn(1, (try editor.placeOf(6)).x + 0.1));
    try expectEqual(7, try editor.placeIn(1, word.x + 0.1));
    // It takes more rows, and that is over afterwards.
    try composeText(&s, window, "long words that need much more than a line", 0, .{ 5, 10 });
    try expect(3 < editor.rowCount());
    try expectEqual(3, other.rowCount());
    try expect(spot.x < s.headless.text_spot.x);
    try editor.expectConsistent(prng.random());
    // Also when the lines before it change meanwhile.
    try editor.buffer.insert(0, "new\nlines\n");
    try app.check();
    try expect(5 < editor.rowCount());
    try editor.buffer.insert(0, "new\nlines\n");
    // Before the next layout.
    app.dispatch(window, .{ .composing = .{} });
    try app.check();
    try expectEqual(7, editor.rowCount());
    try expectEqual(0, calls);
    try editor.setText("one\ntwo words\nthree");
    // The selection goes at once.
    editor.select(1, 6);
    try composeText(&s, window, "x", 1, .{ 0, 0 });
    try expectText("oo words\nthree", editor.text());
    try expectEqual(1, calls);
    try s.headless.post(window, .{ .composing = .{} });
    try s.headless.post(window, .{ .text = "X" });
    try app.check();
    try expectText("oXo words\nthree", editor.text());
    // With a highlighter, and in Hebrew.
    try editor.setText("abcccd");
    editor.group.widget.resize(.init(10, 0, 200, 150));
    editor.setHighlighter(.{ .function = markC }, &.{.{ .background = .rgb(0, 255, 0) }});
    editor.select(1, 1);
    try expectLikeTyped(&s, window, 0, "xyz");
    try expectLikeTyped(&s, window, 0, "\u{5d0}\u{5d1}");
    try editor.setText("\u{5d0}\u{5d1} abc\nthree");
    editor.select(2, 2);
    try composeText(&s, window, "\u{5d2}\u{5d3}", 2, .{ 0, 2 });
    try app.check();
    try editor.expectConsistent(prng.random());
    editor.editable = false;
    try composeText(&s, window, "x", 1, .{ 0, 0 });
    try expect(app.composedIn(&editor.group.widget) == null);
}

fn markC(_: ?*anyopaque, _: u32, line: []const u8, styles: []u8) u32 {
    for (line, styles) |c, *style| style.* = @intFromBool(c == 'c');
    return 0;
}

const TrueType = @import("TrueType.zig");
const Raster = @import("Raster.zig");
const Fallback = @import("Fallback.zig");

test "PostScript outlines" {
    const gpa = testing.allocator;
    const Expected = struct { c: u21, box: [4]f32, area: f32 };
    // Measured with fontTools. Each letter draws in another way.
    const all = [_]Expected{
        .{ .c = 'A', .box = .{ 100, 0, 600, 600 }, .area = 300000 },
        .{ .c = 'B', .box = .{ 50, 0, 750, 400 }, .area = 280000 },
        .{ .c = 'C', .box = .{ 290, 0, 570, 460 }, .area = 93405 },
        .{ .c = 'D', .box = .{ 100, 100, 640, 430 }, .area = 69230 },
        .{ .c = 'E', .box = .{ 100, 0, 520, 330 }, .area = 69210 },
        .{ .c = 'F', .box = .{ 100, 0, 460, 330 }, .area = 60750 },
        .{ .c = 'G', .box = .{ 100, 0, 470, 330 }, .area = 62685 },
        .{ .c = 'H', .box = .{ 100, 0, 470, 335 }, .area = 63182 },
        .{ .c = 'I', .box = .{ 100, 100, 400, 300 }, .area = 30500 },
        .{ .c = 'J', .box = .{ 100, 100, 300, 300 }, .area = 26450 },
        .{ .c = 'K', .box = .{ 99.5, 0, 400, 400 }, .area = 60100 },
        .{ .c = 'L', .box = .{ 100, 0, 350, 350 }, .area = 87500 },
        .{ .c = 'M', .box = .{ 200, 0, 350, 250 }, .area = 37500 },
        .{ .c = 'N', .box = .{ 100, 0, 500, 300 }, .area = 75000 },
        .{ .c = 'O', .box = .{ 140, 0, 450, 260 }, .area = 58835 },
    };
    // Two fonts in one file, which only differ in the width.
    const collection = @embedFile("testdata/outline.ttc");
    for ([_]TrueType{ try .init(@embedFile("testdata/outline.otf"), 0), try .init(collection, 1), try .init(collection, 7) }, [_]f32{ 700, 900, 700 }) |f, width| {
        var raster: Raster = .{};
        defer raster.deinit(gpa);
        for (all) |e| {
            const glyph = f.glyphIndex(e.c);
            try expectEqual(width, f.advance(glyph));
            const box = (try f.bounds(glyph)).?;
            try testing.expectEqualDeep(TrueType.Box{ .x0 = e.box[0], .y0 = e.box[1], .x1 = e.box[2], .y1 = e.box[3] }, box);
            try raster.reset(gpa, 100, 100);
            try f.draw(glyph, .{ .xx = 0.125, .yy = -0.125, .dy = 90 }, &raster);
            var ink: f32 = 0;
            for (0..100) |y| {
                var line: [100]u8 = undefined;
                raster.coverage(y, &line);
                for (line) |v| ink += @as(f32, @floatFromInt(v)) / 255 * 64;
            }
            try testing.expectApproxEqRel(e.area, ink, 0.01);
        }
        try expectEqual(null, try f.bounds(f.glyphIndex('P')));
        try expectEqual(0, f.glyphIndex('Q'));
    }
}

test "broken PostScript outlines" {
    const gpa = testing.allocator;
    var random: std.Random.DefaultPrng = .init(1);
    const r = random.random();
    var raster: Raster = .{};
    defer raster.deinit(gpa);
    const good = @embedFile("testdata/outline.ttc");
    for (0..4000) |round| {
        var bytes = good.*;
        for (0..1 + round % 6) |_| bytes[r.uintLessThan(usize, bytes.len)] = r.int(u8);
        const f = TrueType.init(bytes[0 .. bytes.len - if (round % 5 == 0) r.uintLessThan(usize, 600) else 0], 1) catch continue;
        if (TrueType.coverage(gpa, f.cmap)) |list| gpa.free(list) else |err| if (err == error.OutOfMemory) return err;
        for (0..18) |glyph| {
            _ = f.bounds(@intCast(glyph)) catch continue;
            try raster.reset(gpa, 40, 40);
            f.draw(@intCast(glyph), .{ .xx = 0.05, .yy = -0.05, .dy = 30 }, &raster) catch {};
        }
    }
}

test "fonts for characters that others lack" {
    const io = testing.io;
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const base = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(base);
    const good = @embedFile("testdata/outline.otf");
    // The best names are broken, or no fonts at all.
    try tmp.dir.writeFile(io, .{ .sub_path = "NotoSansCJK-Regular.ttc", .data = "ttcf and nothing" });
    try tmp.dir.writeFile(io, .{ .sub_path = "SourceHanSans-Regular.otf", .data = good[0 .. good.len / 2] });
    try tmp.dir.writeFile(io, .{ .sub_path = "NotoSans-Bold.otf", .data = good });
    try tmp.dir.writeFile(io, .{ .sub_path = "zz.TTC", .data = @embedFile("testdata/outline.ttc") });
    try tmp.dir.writeFile(io, .{ .sub_path = "notes.txt", .data = good });
    var f: Fallback = .{ .gpa = gpa, .io = io };
    defer f.deinit();
    for ([_][]const u8{ "NotoSansCJK-Regular.ttc", "SourceHanSans-Regular.otf", "NotoSans-Bold.otf", "zz.TTC", "notes.txt", "gone.otf" }) |name| {
        const path = try std.fs.path.join(gpa, &.{ base, name });
        defer gpa.free(path);
        try f.add(path);
    }
    try expectEqual(5, f.sources.items.len);
    f.sort(.other);
    const found = (try f.find(0x10fff1)).?;
    // Not the bold one, even if its name is better otherwise.
    try expectText("zz.TTC", std.fs.path.basename(f.sources.items[f.found.get(0x10fff1).?.?].path));
    try expectEqual(280000 / 400, (try found.face.bounds(found.glyph)).?.x1 - (try found.face.bounds(found.glyph)).?.x0);
    try expectEqual(found.glyph, (try f.find(0x10fff1)).?.glyph);
    try expect((try f.find(0x4e00)) != null);
    // Blank, so it is not what was looked for.
    try expect((try f.find(0x10fff3)) == null);
    try expect((try f.find(0x10ffff)) == null);
    try expect((try f.find(0x10ffff)) == null);

    try expect(Fallback.languageOf("ja_JP.UTF-8") == .japanese and Fallback.languageOf("zh_CN") == .simplified and
        Fallback.languageOf("zh_TW.UTF-8") == .traditional and Fallback.languageOf("C") == .other);
    const rank = Fallback.rankOf;
    try expect(rank("/a/NotoSansTC-Regular.otf", .traditional) < rank("/a/NotoSansJP-Regular.otf", .traditional));
    try expect(rank("/a/NotoSansJP-Regular.otf", .japanese) < rank("/a/NotoSansTC-Regular.otf", .japanese));
    for ([_]Fallback.Language{ .japanese, .korean, .simplified, .traditional }, 0..) |language, i| {
        for ([_][4][]const u8{
            .{ "NotoSansCJKjp-Regular.otf", "NotoSansCJKkr-Regular.otf", "NotoSansCJKsc-Regular.otf", "NotoSansCJKtc-Regular.otf" },
            .{ "SourceHanSansJP-Regular.otf", "SourceHanSansKR-Regular.otf", "SourceHanSansCN-Regular.otf", "SourceHanSansTW-Regular.otf" },
        }) |names| for (names, 0..) |name, j| {
            if (i != j) try expect(rank(names[i], language) < rank(name, language));
        };
    }
    // The second font in a collection for all of them is the Korean one.
    try tmp.dir.writeFile(io, .{ .sub_path = "NotoSansCJK-Regular.ttc", .data = @embedFile("testdata/outline.ttc") });
    const all = try std.fs.path.join(gpa, &.{ base, "NotoSansCJK-Regular.ttc" });
    defer gpa.free(all);
    for ([_]Fallback.Language{ .japanese, .korean }, [_]f32{ 700, 900 }) |language, width| {
        var g: Fallback = .{ .gpa = gpa, .io = io };
        defer g.deinit();
        try g.add(all);
        g.sort(language);
        const one = (try g.find(0x4e00)).?;
        try expectEqual(width, one.face.advance(one.glyph));
    }
    try expect(rank("/a/Unknown.ttf", .other) < rank("/a/NotoSansCJK-Bold.ttc", .other));
}

test "characters that only change others" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const plain = try app.fonts.width(.helvetica, 14, "ab");
    try expectEqual(plain, try app.fonts.width(.helvetica, 14, "a\u{200d}\u{fe0f}\u{feff}b"));
    try expectEqual(0, (try app.fonts.glyphBitmap(.helvetica, 14, 0xfe0f, 0)).width);
}

test "wrapping Chinese and Japanese text" {
    // Also as if no font had the characters.
    for ([_]bool{ true, false }) |has_fonts| try wrapWithoutSpaces(has_fonts);
}

fn wrapWithoutSpaces(has_fonts: bool) !void {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    if (!has_fonts) {
        app.fonts.fallback.deinit();
        app.fonts.fallback = .{ .gpa = testing.allocator, .io = testing.io, .sorted = true };
    }
    const line_break = @import("line_break.zig");
    const sentence = "これは、とても長い文章です。「改行」が必要（ひつよう）です。これは、とても長い文章です。「改行」が必要（ひつよう）です。";
    const window: *fltk.Window = try .create(400, 500, "test");
    defer window.destroy();
    const d: *fltk.TextDisplay = try .createEditor(&window.group, .init(0, 0, 150, 150), "");
    d.setWrap(true, 0);
    try d.setText(sentence);
    const input: *fltk.Input = try .create(&window.group, .init(0, 160, 150, 150), "");
    input.kind = .word_wrap;
    try input.setText(sentence);
    const v: *fltk.HelpView = try .create(&window.group, .init(0, 320, 150, 150), "");
    try v.setText("<p>before<p>" ++ sentence ++ "<b>太字</b>");
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();

    // The text display: every row is as full as it can be, and begins well.
    try expect(2 < d.rowCount());
    for (1..d.rowCount()) |row| {
        const at = try d.placeIn(row, 0);
        try expect(line_break.allowed(sentence, at));
        try expectEqual(row, (try d.placeOf(at)).row);
    }
    // Clicking to the right of the first row stays there, although the next one starts there.
    const divided = try d.placeIn(1, 0);
    try single(&s, window, 130, d.area.view.y + 5, .{});
    try app.check();
    try expectEqual(divided, d.cursor);
    try expectEqual(d.area.view.y, s.headless.text_spot.y);
    try press(&s, window, .down, "");
    try press(&s, window, .up, "");
    try app.check();
    try expectEqual(divided, d.cursor);
    try expectEqual(d.area.view.y, s.headless.text_spot.y);
    try press(&s, window, .none, "x");
    try app.check();
    try expectEqual('x', d.buffer.byte(divided));
    try press(&s, window, .backspace, "");
    try hold(&s, window, .home, ctrl);
    var there: usize = 0;
    while (d.cursor < sentence.len) : (there += 1) try press(&s, window, .right, "");
    try expectEqual(try std.unicode.utf8CountCodepoints(sentence), there);

    // The input: the end of a line is the start of the next one, but the cursor knows which.
    try expect(input.widget.takeFocus());
    input.select(0, 0);
    try app.check();
    const height = s.headless.text_spot.h;
    const top = s.headless.text_spot.y;
    try press(&s, window, .end, "");
    try app.check();
    const first_end = input.cursor;
    try expectEqual(top, s.headless.text_spot.y);
    try expect(9 < first_end and first_end < sentence.len);
    try press(&s, window, .end, "");
    try expectEqual(first_end, input.cursor);
    try expect(line_break.allowed(sentence, first_end));
    const second = first_end;
    input.select(second, second);
    try app.check();
    try expectEqual(top + height, s.headless.text_spot.y);
    try press(&s, window, .home, "");
    try expectEqual(second, input.cursor);
    try press(&s, window, .up, "");
    try expectEqual(0, input.cursor);
    try press(&s, window, .down, "");
    try expectEqual(second, input.cursor);
    // Clicking to the right of the first line stays there.
    try s.headless.click(window, 146, input.widget.rect.y + 6);
    try app.check();
    try expectEqual(first_end, input.cursor);
    try expectEqual(top, s.headless.text_spot.y);
    try press(&s, window, .down, "");
    try press(&s, window, .up, "");
    try app.check();
    try expectEqual(first_end, input.cursor);
    try expectEqual(top, s.headless.text_spot.y);
    // Typing goes to the end, not in front of the last character.
    try press(&s, window, .none, "x");
    try expectEqual('x', input.text()[first_end]);
    try press(&s, window, .backspace, "");
    // The first line, with three clicks to the right of it, and the second one.
    for ([_]i32{ 0, 1 }, [_]usize{ 0, second }) |n, from_index| {
        try single(&s, window, 146, input.widget.rect.y + 6 + n * height, .{});
        for (0..2) |_| {
            // The second click takes all of it as a word, and a line in that would start over.
            input.select(0, 0);
            try s.headless.click(window, 146, input.widget.rect.y + 6 + n * height);
            try app.check();
        }
        try expectEqual(from_index, @min(input.cursor, input.mark));
        try expect(from_index < @max(input.cursor, input.mark));
        if (n == 0) try expectEqual(second, @max(input.cursor, input.mark));
        input.select(0, 0);
    }
    // Each character can be reached, one after the other.
    input.select(0, 0);
    var steps: usize = 0;
    var row = top;
    while (input.cursor < sentence.len) : (steps += 1) {
        try press(&s, window, .right, "");
        try app.check();
        try expect(s.headless.text_spot.y == row or s.headless.text_spot.y == row + height);
        row = s.headless.text_spot.y;
    }
    try expectEqual(try std.unicode.utf8CountCodepoints(sentence), steps);

    // The help view, where nothing sticks out.
    try expect(3 < v.lines.items.len);
    try expect(v.size.w <= 150);
    const text = v.document.text;
    const begin = std.mem.indexOf(u8, text, sentence).?;
    for (v.lines.items) |l| if (begin < l.start) try expect(line_break.allowed(text, l.start));

    // Labels. Two lines of about half the width.
    const one = try fltk.label.measureWith(.helvetica, 14, sentence, 10000, .{ .align_wrap = true });
    const two = try fltk.label.measureWith(.helvetica, 14, sentence, @divTrunc(one.w, 2) + 30, .{ .align_wrap = true });
    try expectEqual(2 * one.h, two.h);
    try expect(two.w <= @divTrunc(one.w, 2) + 30 and @divTrunc(one.w, 2) - 30 < two.w);
}

test "editing Hebrew and Arabic" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(400, 400, "test");
    defer window.destroy();
    const d: *fltk.TextDisplay = try .createEditor(&window.group, .init(0, 0, 400, 100), "");
    const input: *fltk.Input = try .create(&window.group, .init(0, 110, 400, 25), "");
    const text = "ab \u{5d0}\u{5d1}\u{5d2} 12 cd";
    try d.setText(text);
    try input.setText(text);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    for ([_]*fltk.Widget{ &d.group.widget, &input.widget }) |w| {
        try expect(w.takeFocus());
        const cursor = if (w == &input.widget) &input.cursor else &d.cursor;
        if (w == &input.widget) input.select(0, 0) else d.select(0, 0);
        try app.check();
        // The right key goes to the right on the screen, through both directions, and the left
        // key back. A click there finds the same place.
        var x = s.headless.text_spot.x;
        const start = x;
        for (0..12) |_| {
            try press(&s, window, .right, "");
            try app.check();
            try expect(x < s.headless.text_spot.x);
            x = s.headless.text_spot.x;
            const at = cursor.*;
            try single(&s, window, x + 1, w.rect.y + 8, .{});
            try app.check();
            try expect(@abs(s.headless.text_spot.x - x) <= 1);
            x = s.headless.text_spot.x;
            // The same, or the other side of where the direction changes.
            try expect(cursor.* == at or cursor.* == 3 or cursor.* == 9 or cursor.* == 10 or cursor.* == 12);
        }
        try expectEqual(text.len, cursor.*);
        for (0..12) |_| {
            try press(&s, window, .left, "");
            try app.check();
            try expect(s.headless.text_spot.x < x);
            x = s.headless.text_spot.x;
        }
        try expect(@abs(x - start) <= 1);
        // What is typed goes on to the left, and the cursor stays beside it.
        try press(&s, window, .end, "");
        try app.check();
        const end = s.headless.text_spot.x;
        try press(&s, window, .none, "\u{5d3}");
        try app.check();
        try expect(@abs(s.headless.text_spot.x - end) <= 1);
        try press(&s, window, .none, "\u{5d4}");
        try app.check();
        try expect(@abs(s.headless.text_spot.x - end) <= 1);
        // And then to the right.
        try press(&s, window, .none, "x");
        try app.check();
        try expect(end + 10 < s.headless.text_spot.x);
        for (0..3) |_| try press(&s, window, .backspace, "");
        try expectEqual(text.len, cursor.*);
    }
    try testing.expectEqualStrings(text, input.text());
    try testing.expectEqualStrings(text, d.text());

    // A line that begins with Hebrew: the left key goes on in the text.
    try input.setText("\u{5d0}\u{5d1} \u{5d2}");
    input.select(0, 0);
    for ([_]usize{ 2, 4, 5, 7, 7 }) |wanted| {
        try press(&s, window, .left, "");
        try expectEqual(wanted, input.cursor);
    }
    try press(&s, window, .home, "");
    try expectEqual(0, input.cursor);
    try hold(&s, window, .left, .{ .shift = true });
    try testing.expectEqualStrings("\u{5d0}", input.selected());
    try press(&s, window, .right, "");
    try expectEqual(0, input.cursor);
}

/// Uses the one with boxes, which is the same everywhere, as the first font.
fn useTestFont() !void {
    const f = &app.fonts;
    const bytes = try f.gpa.dupe(u8, @embedFile("testdata/shaping.ttf"));
    errdefer f.gpa.free(bytes);
    const face: @import("TrueType.zig") = try .init(bytes, 0);
    if (f.faces[0]) |old| f.gpa.free(old.bytes);
    f.faces[0] = .{ .bytes = bytes, .font = face };
}

test "drawing a part of letters that join" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    try useTestFont();
    const gpa = testing.allocator;
    // Seen, fatha, beh, lam, alef.
    const text = "\u{633}\u{64e}\u{628}\u{644}\u{627}";
    const size = 50;
    var pictures: [3]fltk.Surface = @splat(.{});
    for (&pictures) |*p| try p.resize(gpa, 200, 80);
    defer for (&pictures) |*p| p.deinit(gpa);
    const wide = try app.fonts.width(.helvetica, size, text);
    for (&pictures, 0..) |*p, i| {
        var c: fltk.Canvas = .init(gpa, p, &app.fonts);
        defer c.deinit();
        c.color = .white;
        c.fillRect(.init(0, 0, 200, 80));
        c.color = .black;
        c.font = .helvetica;
        c.size = size;
        switch (i) {
            0 => try c.drawTextLine(text, 20, 60),
            1 => try c.drawPart(text, 0, text.len, 20, 60, true),
            // The first letters are at the right.
            else => {
                var at: usize = 0;
                var right = 20 + wide;
                for ([_]usize{ 4, 6, text.len }) |end| {
                    const start = at;
                    var w: f32 = 0;
                    while (at < end) w += try app.fonts.widthAt(.helvetica, size, text, &at);
                    right -= w;
                    try c.drawPart(text, start, end, right, 60, true);
                }
                try testing.expectApproxEqAbs(20, right, 0.01);
            },
        }
    }
    try testing.expectEqualSlices(u32, pictures[0].pixels, pictures[1].pixels);
    try testing.expectEqualSlices(u32, pictures[0].pixels, pictures[2].pixels);
    // One for the letters that join, however often it is drawn.
    try expectEqual(1, app.fonts.looks.count());
}

test "editing Hindi and Thai" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    try useTestFont();
    // Ka, virama, ssa, i; ta, aa; ko kai, mai tho, sara am.
    const text = "\u{915}\u{94d}\u{937}\u{93f}\u{924}\u{93e}\u{e01}\u{e49}\u{e33}";
    const stops = [_]usize{ 0, 12, 18, text.len };
    var at: usize = 0;
    for (stops[1..]) |end| {
        try expect(0 < try app.fonts.widthAt(.helvetica, 14, text, &at));
        while (at < end) try expectEqual(0, try app.fonts.widthAt(.helvetica, 14, text, &at));
    }
    const window: *fltk.Window = try .create(400, 200, "test");
    defer window.destroy();
    const input: *fltk.Input = try .create(&window.group, .init(0, 0, 400, 30), "");
    const d: *fltk.TextDisplay = try .createEditor(&window.group, .init(0, 40, 400, 150), "");
    try input.setText(text);
    try d.setText(text);
    try window.show();
    try s.headless.post(window, .focus_in);

    // The cursor goes from syllable to syllable.
    try expect(input.widget.takeFocus());
    input.select(0, 0);
    for (stops[1..]) |stop| {
        try press(&s, window, .right, "");
        try expectEqual(stop, input.cursor);
    }
    try press(&s, window, .left, "");
    try expectEqual(stops[2], input.cursor);
    try expect(d.group.widget.takeFocus());
    try hold(&s, window, .home, ctrl);
    for (stops[1..]) |stop| {
        try press(&s, window, .right, "");
        try expectEqual(stop, d.cursor);
    }
    // But single characters can be removed, to correct them.
    try press(&s, window, .backspace, "");
    try testing.expectEqualStrings(text[0 .. text.len - 3], d.buffer.text());
}

test "editing Hebrew and Arabic at random" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 300, "test");
    defer window.destroy();
    const d: *fltk.TextDisplay = try .createEditor(&window.group, .init(0, 0, 200, 140), "");
    d.setWrap(true, 0);
    const input: *fltk.Input = try .create(&window.group, .init(0, 150, 200, 140), "");
    input.kind = .word_wrap;
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    const typed = [_][]const u8{ "a", "b ", " ", "1", "(", ")", "\t", "\u{5d0}", "\u{5d1}", "\u{5b8}", "\u{644}", "\u{627}", "\u{628}", "\u{64e}", "\u{202b}", "\u{2069}", "\n", "\u{915}", "\u{930}\u{94d}", "\u{93f}", "\u{200d}", "\u{e01}", "\u{e49}", "\u{e33}", "\u{6f22}", "\xd7" };
    const keys = [_]fltk.event.Key{ .left, .right, .up, .down, .home, .end, .backspace, .delete };
    var prng: std.Random.DefaultPrng = .init(11);
    const random = prng.random();
    for ([_]*fltk.Widget{ &d.group.widget, &input.widget }) |w| {
        try expect(w.takeFocus());
        for (0..1500) |_| {
            switch (random.uintLessThan(u8, 10)) {
                0...4 => if (w == &input.widget) try input.insert(typed[random.uintLessThan(usize, typed.len)]) else try d.insert(typed[random.uintLessThan(usize, typed.len)]),
                5 => try single(&s, window, random.uintLessThan(u8, 180), w.rect.y + random.uintLessThan(u8, 130), .{ .shift = random.boolean() }),
                else => try hold(&s, window, keys[random.uintLessThan(usize, keys.len)], .{ .shift = random.uintLessThan(u8, 4) == 0, .ctrl = random.uintLessThan(u8, 6) == 0 }),
            }
            try app.check();
        }
    }
    // To the end and back, by the arrow keys alone.
    for ([_]*fltk.Widget{ &d.group.widget, &input.widget }) |w| {
        const text = "abc \u{5d0}\u{5d1}\u{5d2} def\n\u{5d0}\u{5d1} abc \u{5d2}\u{5d3} \u{5d4}\u{5d5}\u{5d6}\u{5d7} \u{5d8}\u{5d9}\u{5da}\u{5db} \u{5dc}\u{5dd}\u{5de}\u{5df} \u{5e0}\u{5e1}\nx";
        try d.setText(text);
        try input.setText(text);
        input.select(0, 0);
        try expect(w.takeFocus());
        const cursor = if (w == &input.widget) &input.cursor else &d.cursor;
        // The middle line is written from right to left, so there the left key goes on.
        var steps: usize = 0;
        while (cursor.* < text.len) : (steps += 1) {
            try expect(steps < 200);
            const middle = std.mem.indexOfScalar(u8, text[0..cursor.*], '\n') != null and std.mem.indexOfScalarPos(u8, text, cursor.*, '\n') != null;
            try press(&s, window, if (middle) .left else .right, "");
        }
        steps = 0;
        while (0 < cursor.*) : (steps += 1) {
            try expect(steps < 200);
            const middle = std.mem.indexOfScalar(u8, text[0..cursor.*], '\n') != null and std.mem.indexOfScalarPos(u8, text, cursor.*, '\n') != null;
            try press(&s, window, if (middle) .right else .left, "");
        }
    }
}

test "labels and pages from right to left" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(400, 300, "test");
    defer window.destroy();
    const v: *fltk.HelpView = try .create(&window.group, .init(0, 0, 400, 300), "");
    try v.setText("<p>\u{5d0}\u{5d1} \u{5d2} ab cd<ul><li>\u{5d3}</ul><p dir=ltr>\u{5d0} x<p align=left>\u{5d0}<p dir=rtl>ab");
    try window.show();
    try app.check();
    const all = v.pieces.items;
    const line = all[v.lines.items[0].first..v.lines.items[0].last];
    // The first word is at the right edge, and those in English go from left to right.
    const edge = line[0].x + line[0].w;
    try expect(line[2].x < line[0].x and line[6].x < line[2].x and line[4].x < line[6].x);
    try expect(380 - 2 * 3 - 20 < edge);
    // The bullet is right of its text.
    const item = all[v.lines.items[1].first..v.lines.items[1].last];
    try expect(item[1].x + item[1].w < item[0].x);
    try expect(all[v.lines.items[2].first].x == 0);
    try expect(all[v.lines.items[3].first].x == 0);
    try expect(300 < all[v.lines.items[4].first].x);

    // As wide as in any other order, and commands do not disturb it.
    const flags: fltk.Flags = .{ .align_wrap = true };
    const a = try fltk.label.measureWith(.helvetica, 14, "\u{5d0}\u{5d1} ab @b;\u{5d2}@n; &cd", 1000, flags);
    const b = try fltk.label.measureWith(.helvetica, 14, "cd @b;\u{5d2}@n; ab \u{5d0}\u{5d1}", 1000, flags);
    try expect(@abs(a.w - b.w) <= 1 and a.h == b.h);
}

/// Cells are "row,column". Remembers which were asked for.
const TestTable = struct {
    count: usize,
    heights: ?[]const i32 = null,
    asked: usize = 0,
    last_row: usize = 0,
    last_column: usize = 0,
    text: [40]u8 = undefined,
    special: ?[2]usize = null,

    fn from(context: *anyopaque) *TestTable {
        return @ptrCast(@alignCast(context));
    }
    fn rows(context: *anyopaque) usize {
        return from(context).count;
    }
    fn cell(context: *anyopaque, row: usize, column: usize) error{OutOfMemory}!fltk.Table.Cell {
        const m = from(context);
        m.asked += 1;
        m.last_row = @max(m.last_row, row);
        m.last_column = @max(m.last_column, column);
        const text = std.fmt.bufPrint(&m.text, "{d},{d}", .{ row, column }) catch unreachable;
        if (m.special) |s| if (s[0] == row and s[1] == column) return .{ .text = "a\tb\n@c", .color = .rgb(1, 2, 3) };
        return .{ .text = text };
    }
    fn height(context: *anyopaque, row: usize) i32 {
        return from(context).heights.?[row];
    }
    fn source(m: *TestTable) fltk.Table.Source {
        const even: *const fltk.Table.Source.VTable = &.{ .rows = rows, .cell = cell };
        const uneven: *const fltk.Table.Source.VTable = &.{ .rows = rows, .cell = cell, .height = height };
        return .{ .context = m, .vtable = if (m.heights == null) even else uneven };
    }
};

fn rowsSelected(t: *const fltk.Table, buffer: []usize) []usize {
    var n: usize = 0;
    var it = t.nextSelected(0);
    while (it) |row| : (it = t.nextSelected(row + 1)) {
        buffer[n] = row;
        n += 1;
    }
    return buffer[0..n];
}

test "a table only asks for the cells that are seen" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 200, "test");
    defer window.destroy();
    var model: TestTable = .{ .count = 1_000_000 };
    const t: *fltk.Table = try .create(&window.group, .init(0, 0, 300, 200), "");
    t.row_height = 20;
    var columns: [100]fltk.Table.Column = @splat(.{ .width = 100 });
    try t.setColumns(&columns);
    try t.setSource(model.source());
    _ = try t.group.widget.measure();
    try expectEqual(0, model.asked);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    // Once for each cell.
    const most = 10 * 3;
    model.asked = 0;
    t.group.widget.redraw();
    try app.check();
    try expectEqual(most, model.asked);
    try expect(model.last_row < 10 and model.last_column < 3);
    // Anywhere in it.
    model.asked = 0;
    t.reveal(500_000);
    try app.check();
    try expect(model.asked <= most and 500_000 <= model.last_row and model.last_row < 500_010);
    t.area.scrollBy(1000, 0);
    try app.check();
    try expect(10 <= model.last_column and model.last_column < 14);
    // The keys, too.
    model.asked = 0;
    try hold(&s, window, .end, .{});
    try expectEqual(999_999, t.current.?);
    try hold(&s, window, .up, .{});
    try expectEqual(999_998, t.current.?);
    try expect(model.asked <= 2 * most);
    // More than there are pixels for does no harm.
    model.count = 60_000_000;
    try t.rowsChanged();
    try app.check();
    try expectEqual(999_998, t.current.?);
    try expect(1 << 29 < t.full_height and t.full_height <= 1 << 30);
    try hold(&s, window, .end, .{});
    try expectEqual(t.shown - 1, t.current.?);
    try expect(t.shown < 60_000_000);
    t.reveal(59_999_999);
    try app.check();
}

test "colors in a table" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 200, "test");
    defer window.destroy();
    var model: TestTable = .{ .count = 5, .special = .{ 1, 1 } };
    const t: *fltk.Table = try .create(&window.group, .init(0, 0, 300, 200), "");
    t.row_height = 20;
    t.stripe_color = .rgb(9, 9, 9);
    try t.setColumns(&.{ .{ .width = 100 }, .{ .width = 100, .color = .rgb(7, 7, 7) } });
    try t.setSource(model.source());
    _ = t.selectOnly(3);
    try window.show();
    try app.check();
    const v = t.area.view;
    // At the upper left corner of a cell there is no text.
    const Look = struct { row: i32, x: i32, color: fltk.Color };
    for ([_]Look{
        .{ .row = 0, .x = 1, .color = .white },
        .{ .row = 1, .x = 1, .color = .rgb(9, 9, 9) },
        .{ .row = 0, .x = 101, .color = .rgb(7, 7, 7) },
        // The cell goes before the column, and the selection before all.
        .{ .row = 1, .x = 101, .color = .rgb(1, 2, 3) },
        .{ .row = 3, .x = 1, .color = .windows_blue },
        .{ .row = 3, .x = 101, .color = .windows_blue },
        // Right of the columns and below the rows.
        .{ .row = 1, .x = 201, .color = .rgb(9, 9, 9) },
        .{ .row = 5, .x = 101, .color = .white },
    }) |look| {
        const pixel = window.surface.at(@intCast(v.x + look.x), @intCast(v.y + 20 * look.row + 1));
        try expectEqual(look.color.pixel(), pixel & 0xffffff);
    }
    t.setColumnColors(1, .rgb(5, 5, 5), null);
    try app.check();
    try expectEqual(0x050505, window.surface.at(@intCast(v.x + 101), @intCast(v.y + 1)) & 0xffffff);
}

test "selecting and copying rows of a table" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 200, "test");
    defer window.destroy();
    var model: TestTable = .{ .count = 100, .special = .{ 4, 0 } };
    const t: *fltk.Table = try .create(&window.group, .init(0, 0, 300, 200), "");
    t.row_height = 20;
    t.multiple = true;
    try t.setColumns(&.{ .{ .width = 100 }, .{ .width = 100 } });
    try t.setSource(model.source());
    t.group.widget.setCallback(countCall, null);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    const x = t.area.view.x + 110;
    const y = t.area.view.y + 10;
    var buffer: [100]usize = undefined;

    calls = 0;
    try single(&s, window, x, y + 40, .{});
    try expectEqual(1, calls);
    try expectEqual(.selected, t.reason);
    try expectEqual(1, t.chosen_column);
    try single(&s, window, x, y + 80, .{ .shift = true });
    try expectEqualSlices(usize, &.{ 2, 3, 4 }, rowsSelected(t, &buffer));
    try single(&s, window, x, y + 60, ctrl);
    try expectEqualSlices(usize, &.{ 2, 4 }, rowsSelected(t, &buffer));
    // Tabs and lines within a cell would make more cells of it.
    const text = try t.selectedText(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expectEqualStrings("2,0\t2,1\na b @c\t4,1\n", text);
    try hold(&s, window, .char('c'), ctrl);
    try testing.expectEqualStrings(text, s.headless.clipboards.get(.clipboard).items);

    // Rows come and go, and the same ones stay selected.
    model.count = 103;
    try t.rowsInserted(3, 3);
    try expectEqualSlices(usize, &.{ 2, 7 }, rowsSelected(t, &buffer));
    try expectEqual(6, t.current.?);
    model.count = 101;
    try t.rowsRemoved(0, 2);
    try expectEqualSlices(usize, &.{ 0, 5 }, rowsSelected(t, &buffer));
    model.count = 98;
    try t.rowsRemoved(3, 3);
    try expectEqualSlices(usize, &.{0}, rowsSelected(t, &buffer));
    try expectEqual(3, t.current.?);
    model.count = 1;
    try t.rowsChanged();
    try expectEqual(null, t.current);

    model.count = 100;
    try t.rowsChanged();
    _ = t.selectOnly(null);
    calls = 0;
    try hold(&s, window, .char('a'), ctrl);
    try expectEqual(100, rowsSelected(t, &buffer).len);
    try expectEqual(1, calls);
    try hold(&s, window, .char('a'), .{ .ctrl = true, .shift = true });
    try expectEqual(0, rowsSelected(t, &buffer).len);
    try hold(&s, window, .home, .{});
    try hold(&s, window, .down, .{ .shift = true });
    try hold(&s, window, .down, ctrl);
    try expectEqualSlices(usize, &.{ 0, 1 }, rowsSelected(t, &buffer));
    try hold(&s, window, .char(' '), .{});
    try expectEqualSlices(usize, &.{ 0, 1, 2 }, rowsSelected(t, &buffer));
    try hold(&s, window, .page_down, .{});
    try expect(8 < t.current.? and 0 < t.area.y);

    // A double click, after which the table may be gone.
    try app.check();
    t.multiple = false;
    _ = t.selectOnly(null);
    t.area.scrollTo(0, 0);
    try app.check();
    t.group.widget.when = .{ .not_changed = true };
    t.group.widget.setCallback(destroyIt, null);
    try s.headless.click(window, x, y);
    try app.check();
    try s.headless.click(window, x, y);
    try app.check();
    try expectEqual(0, window.group.children.items.len);
}

test "dragging the rows of a table" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(440, 260, "test");
    defer window.destroy();
    var orders: Orders = .{};
    defer orders.list.deinit(testing.allocator);
    try orders.start(&window.group, .init(0, 0, 440, 200), 5);
    const t = orders.table;
    for (orders.list.items, "abcde") |*order, name| order.name = name;
    t.row_height = 24;
    const field: *fltk.Input = try .create(&window.group, .init(0, 210, 440, 40), "");
    field.kind = .multiline;
    t.group.widget.setCallback(countCall, null);
    const Own = struct {
        has: bool = true,
        count: usize = 0,
        fn start(context: *anyopaque, from: *fltk.Table) !bool {
            const own: *@This() = @ptrCast(@alignCast(context));
            own.count += 1;
            if (!own.has) return false;
            var text: [10]u8 = undefined;
            var len: usize = 0;
            var it = from.nextSelected(0);
            while (it) |i| : (it = from.nextSelected(i + 1)) {
                text[len] = Orders.from(from.source.?.context).list.items[i].name;
                len += 1;
            }
            try app.startDrag(&from.group.widget, text[0..len]);
            return true;
        }
    };
    var own: Own = .{};
    t.dragging = .{ .context = &own, .start = Own.start };
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    const x = t.area.view.x + 8;
    const y = t.area.view.y + 12;
    const to = [2]i32{ 100, 230 };

    // One: it is selected, and goes along.
    calls = 0;
    try carry(&s, window, .{ x, y + 24 }, to, .{});
    try expectText("b", field.text());
    try expectEqual(1, t.current.?);
    try expectEqual(1, calls);
    // The program has nothing to drag, so it goes on selecting.
    own.has = false;
    try carry(&s, window, .{ x, y + 24 }, .{ x + 9, y + 72 }, .{});
    try expectEqual(3, t.current.?);
    try expectEqual(2, own.count);
    own.has = true;

    // Several: at first the mouse selects them.
    t.multiple = true;
    try t.rowsChanged();
    try app.check();
    _ = t.selectOnly(null);
    try field.setText("");
    try carry(&s, window, .{ x, y }, .{ x + 9, y + 48 }, .{});
    try expectEqual(2, own.count);
    try expect(t.isSelected(0) and t.isSelected(1) and t.isSelected(2) and !t.isSelected(3));
    try carry(&s, window, .{ x, y + 24 }, to, .{});
    try expectText("abc", field.text());
    try expect(t.isSelected(0) and t.isSelected(2));
    // A click alone leaves only this one, with one callback.
    calls = 0;
    try single(&s, window, x, y + 24, .{});
    try expect(!t.isSelected(0) and t.isSelected(1) and !t.isSelected(2));
    try expectEqual(1, calls);
    // The same at the release, also when a drag has changed the row.
    t.group.widget.when = .{ .release = true };
    t.multiple = false;
    calls = 0;
    try field.setText("");
    try carry(&s, window, .{ x, y + 72 }, to, .{});
    try expectText("d", field.text());
    try expectEqual(1, calls);
    // The edges in the header still move, and a double click still edits.
    const dragged = own.count;
    try carry(&s, window, .{ t.area.view.x + t.columnWidth(0), t.heads.strip.y + 5 }, .{ t.area.view.x + 70, t.heads.strip.y + 5 }, .{});
    try expectEqual(dragged, own.count);
    try expectEqual(70, t.columnWidth(0));
    for (0..2) |_| try s.headless.click(window, x, y + 72);
    try app.check();
    try expectEqual(fltk.Table.Place{ .row = 3, .column = 0 }, t.editing.?);
}

/// Holds the button at one place and goes to another one, without releasing it.
fn holdTo(s: *Setup, window: *fltk.Window, from: [2]i32, to: [2]i32) !void {
    app.current.is_click = false;
    try mouse(s, window, from[0], from[1], true);
    try moveTo(s, window, from[0] + 9, from[1]);
    try moveTo(s, window, to[0], to[1]);
}

fn labelsOf(b: *fltk.Browser, buffer: []u8) ![]const u8 {
    var n: usize = 0;
    var it = try b.first();
    while (it) |m| : (it = try b.next(m)) {
        const text = std.fmt.bufPrint(buffer[n..], "{d}{s} ", .{ m.level, (try b.item(m)).label }) catch unreachable;
        n += text.len;
    }
    return buffer[0..n];
}

test "putting the rows of a tree elsewhere" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 300, "test");
    defer window.destroy();
    const b: *fltk.Browser = try .create(&window.group, .init(0, 0, 200, 300), "");
    b.row_height = 20;
    for ([_][]const u8{ "p/a", "p/b", "q/c", "d", "e" }) |path| _ = try b.add(path);
    b.moving = .own_rows;
    b.group.widget.when = .{ .release = true };
    b.group.widget.setCallback(countCall, null);
    _ = try b.setOpen(.init(&.{0}), true);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    var buffer: [200]u8 = undefined;
    try expectText("0p 1a 1b 0q 0d 0e ", try labelsOf(b, &buffer));
    const x = 100;
    const top = b.area.view.y;

    // "e" in front of "p".
    calls = 0;
    try holdTo(&s, window, .{ x, top + 110 }, .{ x, top + 2 });
    try expect(b.landing != null and b.landing.?.h == 0 and b.landing.?.y == 0);
    // There is a line.
    const ink = fltk.Browser.default_style.get(.selection_color).pixel();
    try expectEqual(ink, window.surface.at(150, @intCast(top)));
    try mouse(&s, window, x, top + 2, false);
    try expect(b.landing == null);
    try expectText("0e 0p 1a 1b 0q 0d ", try labelsOf(b, &buffer));
    try expectText("e", try currentLabel(b));
    try expectEqual(1, calls);
    // Now "d" into "q", which was closed, and "a" after it in there.
    try holdTo(&s, window, .{ x, top + 110 }, .{ x, top + 90 });
    try expectEqual(20, b.landing.?.h);
    try expectEqual(ink, window.surface.at(150, @intCast(top + 80)));
    try mouse(&s, window, x, top + 90, false);
    try expectText("0e 0p 1a 1b 0q 1c 1d ", try labelsOf(b, &buffer));
    try expectText("d", try currentLabel(b));
    try carry(&s, window, .{ x, top + 50 }, .{ x, top + 138 }, .{});
    try expectText("0e 0p 1b 0q 1c 1d 1a ", try labelsOf(b, &buffer));
    // Farther out it is after the parent.
    try carry(&s, window, .{ x, top + 130 }, .{ b.area.view.x + 5, top + 138 }, .{});
    try expectText("0e 0p 1b 0q 1c 1d 0a ", try labelsOf(b, &buffer));
    // Below all rows, and with all that is in it.
    try carry(&s, window, .{ x, top + 30 }, .{ x, top + 220 }, .{});
    try expectText("0e 0q 1c 1d 0a 0p 1b ", try labelsOf(b, &buffer));

    // Not into itself, not where it is, and not beside the browser.
    const before = try testing.allocator.dupe(u8, try labelsOf(b, &buffer));
    defer testing.allocator.free(before);
    for ([_][2]i32{ .{ x, top + 30 }, .{ x, top + 45 }, .{ x, top + 22 }, .{ x, top + 2 + 60 }, .{ 250, top + 2 } }) |to| {
        try holdTo(&s, window, .{ x, top + 30 }, to);
        if (b.landing) |l| std.debug.print("{any} {any}\n", .{ to, l.to.path() });
        try expect(b.landing == null);
        try mouse(&s, window, to[0], to[1], false);
    }
    try expectText(before, try labelsOf(b, &buffer));
    // The escape key ends it, and then moving on does nothing.
    try holdTo(&s, window, .{ x, top + 10 }, .{ x, top + 220 });
    try expect(b.landing != null);
    try press(&s, window, .escape, "");
    try expect(b.landing == null);
    try moveTo(&s, window, x, top + 200);
    try expect(b.landing == null);
    try mouse(&s, window, x, top + 200, false);
    try expectText(before, try labelsOf(b, &buffer));
    try expectText("e", try currentLabel(b));

    // Several, some of them inside of others. They go in the order in which they are.
    b.multiple = true;
    _ = try b.selectOnly(null);
    for ([_]fltk.Browser.Mark{ .init(&.{0}), .init(&.{1}), .init(&.{ 1, 1 }), .init(&.{ 3, 0 }) }) |m| _ = try b.setSelected(m, true);
    try carry(&s, window, .{ x, top + 10 }, .{ x, top + 98 }, .{});
    try expectText("0a 0e 0q 1c 1d 0b 0p ", try labelsOf(b, &buffer));
    try expectText("e", try currentLabel(b));
    try expect(try b.isSelected(.init(&.{3})) and !try b.isSelected(.init(&.{0})));
    // What the program does not accept.
    const Own = struct {
        fn move(_: ?*anyopaque, browser: *fltk.Browser, to: fltk.Browser.Mark) !void {
            try browser.moveSelected(to);
        }
        fn accepts(_: ?*anyopaque, _: *fltk.Browser, to: fltk.Browser.Mark) bool {
            return to.level == 0;
        }
    };
    b.multiple = false;
    b.moving = .{ .move = Own.move, .accepts = Own.accepts };
    b.setCurrent(null);
    try holdTo(&s, window, .{ x, top + 10 }, .{ x, top + 50 });
    try expect(b.landing == null);
    try moveTo(&s, window, x, top + 42);
    try expect(b.landing != null);
    try mouse(&s, window, x, top + 42, false);
    try expectText("0e 0a 0q 1c 1d 0b 0p ", try labelsOf(b, &buffer));
}

test "moving rows with the keyboard" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(440, 300, "test");
    defer window.destroy();
    const b: *fltk.Browser = try .create(&window.group, .init(0, 0, 200, 90), "");
    b.row_height = 20;
    for ([_][]const u8{ "p/a", "p/b", "c", "d", "e" }) |path| _ = try b.add(path);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    try expect(b.group.widget.takeFocus());
    const alt: fltk.event.Modifiers = .{ .alt = true };
    var buffer: [200]u8 = undefined;
    _ = try b.selectOnly(.init(&.{3}));
    // Only if the program wants it.
    try hold(&s, window, .up, alt);
    try expectText("0p 0c 0d 0e ", try labelsOf(b, &buffer));
    b.moving = .own_rows;
    const Step = struct { fltk.event.Key, []const u8 };
    for ([_]Step{
        .{ .up, "0p 0c 0e 0d " },
        .{ .up, "0p 0e 0c 0d " },
        // Into the one before it, which opens.
        .{ .right, "0p 1a 1b 1e 0c 0d " },
        .{ .right, "0p 1a 1b 1e 0c 0d " },
        .{ .up, "0p 1a 1e 1b 0c 0d " },
        .{ .up, "0p 1e 1a 1b 0c 0d " },
        .{ .up, "0p 1e 1a 1b 0c 0d " },
        .{ .down, "0p 1a 1e 1b 0c 0d " },
        .{ .left, "0p 1a 1b 0e 0c 0d " },
        .{ .left, "0p 1a 1b 0e 0c 0d " },
        .{ .down, "0p 1a 1b 0c 0e 0d " },
        .{ .down, "0p 1a 1b 0c 0d 0e " },
        .{ .down, "0p 1a 1b 0c 0d 0e " },
    }, 0..) |step, i| {
        errdefer std.debug.print("step {d}\n", .{i});
        if (i == 0) _ = b.setCurrent(.init(&.{3}));
        try hold(&s, window, step[0], alt);
        try expectText(step[1], try labelsOf(b, &buffer));
        try expectText("e", try currentLabel(b));
        try expect(b.group.widget.isFocused());
    }
    // It can be seen.
    try expect(100 + 20 - b.area.view.h <= b.area.y);
    // From right to left the other key goes in.
    app.setRightToLeft(true);
    for (0..2) |_| try hold(&s, window, .up, alt);
    try hold(&s, window, .left, alt);
    try expectText("0p 1a 1b 1e 0c 0d ", try labelsOf(b, &buffer));
    app.setRightToLeft(false);
    // Several are brought together.
    b.multiple = true;
    _ = try b.selectOnly(.init(&.{ 0, 1 }));
    _ = try b.setSelected(.init(&.{2}), true);
    try hold(&s, window, .up, alt);
    try expectText("0p 1b 1d 1a 1e 0c ", try labelsOf(b, &buffer));

    // Also what a program moves by itself comes into view.
    const Far = struct {
        fn move(_: ?*anyopaque, browser: *fltk.Browser, _: fltk.Browser.Mark) !void {
            browser.setCurrent(.init(&.{1}));
        }
    };
    b.multiple = false;
    _ = try b.selectOnly(.init(&.{ 0, 1 }));
    b.moving = .{ .move = Far.move };
    b.area.scrollTo(0, 0);
    try app.check();
    try expectEqual(0, b.area.y);
    try hold(&s, window, .up, alt);
    try expectEqual(120 - b.area.view.h, b.area.y);

    var orders: Orders = .{};
    defer orders.list.deinit(testing.allocator);
    try orders.start(&window.group, .init(0, 100, 440, 100), 20);
    const t = orders.table;
    t.row_height = 24;
    const Own = struct {
        fn move(context: *anyopaque, table: *fltk.Table, to: usize) !void {
            try table.moveSelected(Orders.Order, Orders.from(context).list.items, to);
        }
    };
    try app.check();
    try expect(t.group.widget.takeFocus());
    _ = t.selectOnly(1);
    try hold(&s, window, .down, alt);
    try expectEqual(1, orders.list.items[1].number);
    t.moving = .{ .context = &orders, .move = Own.move };
    try hold(&s, window, .down, alt);
    try expectEqual(1, orders.list.items[2].number);
    for (0..3) |_| try hold(&s, window, .up, alt);
    try expectEqual(1, orders.list.items[0].number);
    try expectEqual(0, orders.list.items[1].number);
    for (0..25) |_| try hold(&s, window, .down, alt);
    // The table keeps the key at the end, so that nothing else gets it.
    app.current.key = .down;
    app.current.modifiers = alt;
    try expect(t.group.widget.handle(.key));
    try expectEqual(1, orders.list.items[19].number);
    try expectEqual(19, t.current.?);
    try expectEqual(t.area.content.h - t.area.view.h, t.area.y);
    // Alone these keys still only go from row to row.
    try hold(&s, window, .up, .{});
    try expectEqual(18, t.current.?);
    try expectEqual(1, orders.list.items[19].number);
    t.setSorted(.{ .column = 0 });
    try app.check();
    const number = orders.list.items[5].number;
    _ = t.selectOnly(5);
    try hold(&s, window, .down, alt);
    try expectEqual(number, orders.list.items[5].number);
    t.setSorted(null);
    t.multiple = true;
    try t.rowsChanged();
    try app.check();
    _ = t.selectOnly(3);
    _ = t.setSelected(5, true);
    const numbers = [_]u32{ orders.list.items[3].number, orders.list.items[5].number };
    try hold(&s, window, .down, alt);
    try expect(t.isSelected(5) and t.isSelected(6) and !t.isSelected(3));
    for (numbers, orders.list.items[5..7]) |wanted, order| try expectEqual(wanted, order.number);
}

test "putting the rows of a table elsewhere" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(440, 300, "test");
    defer window.destroy();
    var orders: Orders = .{};
    defer orders.list.deinit(testing.allocator);
    try orders.start(&window.group, .init(0, 0, 440, 200), 40);
    const t = orders.table;
    t.row_height = 24;
    try t.rowsChanged();
    const field: *fltk.Input = try .create(&window.group, .init(0, 210, 440, 24), "");
    const Own = struct {
        fn move(context: *anyopaque, table: *fltk.Table, to: usize) !void {
            try table.moveSelected(Orders.Order, Orders.from(context).list.items, to);
        }
        fn drag(_: *anyopaque, table: *fltk.Table) !bool {
            try app.startDrag(&table.group.widget, "dragged");
            return true;
        }
        fn expectOrder(o: *const Orders, wanted: []const u32) !void {
            for (wanted, o.list.items[0..wanted.len]) |number, order| try expectEqual(number, order.number);
        }
    };
    t.moving = .{ .context = &orders, .move = Own.move };
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    const x = t.area.view.x + 8;
    const y = t.area.view.y + 12;

    // Down, up, and to where it was.
    try holdTo(&s, window, .{ x, y }, .{ x, y + 48 + 5 });
    try expectEqual(3, t.landing.?.to);
    const ink = fltk.Table.default_style.get(.selection_color).pixel();
    try expectEqual(ink, window.surface.at(300, @intCast(t.area.view.y + 72)));
    try mouse(&s, window, x, y + 53, false);
    try Own.expectOrder(&orders, &.{ 1, 2, 0, 3 });
    try expectEqual(2, t.current.?);
    try carry(&s, window, .{ x, y + 72 }, .{ x, y - 5 }, .{});
    try Own.expectOrder(&orders, &.{ 3, 1, 2, 0, 4 });
    for ([_]i32{ 19, 5, -5, 24 - 5 }) |by| {
        try holdTo(&s, window, .{ x, y }, .{ x, y + by });
        try expect(t.landing == null);
        try mouse(&s, window, x, y + by, false);
    }
    try Own.expectOrder(&orders, &.{ 3, 1, 2, 0, 4 });

    // Several that are not together, with their widgets.
    t.multiple = true;
    try t.rowsChanged();
    _ = t.selectOnly(1);
    _ = t.setSelected(3, true);
    t.setCurrent(3);
    try app.check();
    const part = orders.part(1, 1).?;
    try expect(part.takeFocus());
    try carry(&s, window, .{ x, y + 24 }, .{ x, y + 96 + 5 }, .{});
    try Own.expectOrder(&orders, &.{ 3, 2, 4, 1, 0, 5 });
    try expect(t.isSelected(3) and t.isSelected(4) and !t.isSelected(1));
    try expectEqual(3, t.current.?);
    try app.check();
    try expectEqual(3, t.placeOf(orders.part(1, 1).?).?.row);

    // The one that has the focus goes along with its row.
    const busy = orders.part(1, 1).?;
    try expect(busy.takeFocus());
    try t.moveSelected(Orders.Order, orders.list.items, 2);
    try expectEqual(2, t.placeOf(busy).?.row);
    try app.check();
    try expectEqual(busy, orders.part(1, 1).?);
    try expect(busy.containsOptional(app.focus()));
    try Own.expectOrder(&orders, &.{ 3, 2, 1, 0, 4, 5 });
    try t.moveSelected(Orders.Order, orders.list.items, 5);
    try app.check();
    try Own.expectOrder(&orders, &.{ 3, 2, 4, 1, 0, 5 });

    // It scrolls near the edge, down to the end, also without moving.
    try holdTo(&s, window, .{ x, y + 72 }, .{ x, t.area.view.bottom() - 3 });
    for (0..400) |_| {
        if (t.area.y == t.area.content.h - t.area.view.h) break;
        try app.wait(0.06);
    } else return error.TestUnexpectedResult;
    try app.check();
    try expectEqual(40, t.landing.?.to);
    try mouse(&s, window, x, t.area.view.bottom() - 3, false);
    try expectEqual(1, orders.list.items[38].number);
    try expectEqual(0, orders.list.items[39].number);
    try expect(t.isSelected(38) and t.isSelected(39));

    // Leaving the table drags, and the escape key ends both.
    t.dragging = .{ .context = &orders, .start = Own.drag };
    t.area.scrollTo(0, 0);
    try app.check();
    _ = t.selectOnly(0);
    try carry(&s, window, .{ x, y }, .{ 100, 220 }, .{});
    try expectText("dragged", field.text());
    try expect(t.landing == null);
    try Own.expectOrder(&orders, &.{ 3, 2, 4 });
    try expect(t.group.widget.takeFocus());
    try holdTo(&s, window, .{ x, y }, .{ x, y + 53 });
    try expect(t.landing != null);
    try press(&s, window, .escape, "");
    try mouse(&s, window, x, y + 53, false);
    try Own.expectOrder(&orders, &.{ 3, 2, 4 });
    // Not while it is sorted.
    t.dragging = null;
    t.multiple = false;
    t.setSorted(.{ .column = 0 });
    try app.check();
    try holdTo(&s, window, .{ x, y }, .{ x, y + 53 });
    try expect(t.landing == null);
    try mouse(&s, window, x, y + 53, false);
    try Own.expectOrder(&orders, &.{ 3, 2, 4 });
}

test "rows of a table with different heights" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 120, "test");
    defer window.destroy();
    var heights: [50]i32 = undefined;
    for (&heights, 0..) |*h, i| h.* = if (i % 5 == 1 or i == 0) 0 else 10 + @as(i32, @intCast(i));
    var model: TestTable = .{ .count = heights.len, .heights = &heights };
    const t: *fltk.Table = try .create(&window.group, .init(0, 0, 300, 120), "");
    t.multiple = true;
    try t.setColumns(&.{.{ .width = 100 }});
    try t.setSource(model.source());
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    var sum: i32 = 0;
    for (heights) |h| sum += h;
    try expectEqual(sum, t.full_height);
    // Hidden ones are skipped by the keys and the mouse, and cannot be selected with others.
    try single(&s, window, t.area.view.x + 5, t.area.view.y + 2, .{});
    try expectEqual(2, t.current.?);
    for (0..3) |_| try hold(&s, window, .down, .{});
    try expectEqual(5, t.current.?);
    try hold(&s, window, .down, .{ .shift = true });
    var buffer: [50]usize = undefined;
    try expectEqualSlices(usize, &.{ 5, 7 }, rowsSelected(t, &buffer));
    // A row far away is completely seen after this, and nothing below it.
    t.reveal(40);
    try app.check();
    var y: i32 = 0;
    for (heights[0..41]) |h| y += h;
    try expectEqual(y, t.area.y + t.area.view.h);
    try hold(&s, window, .end, .{});
    try expectEqual(49, t.current.?);
    try hold(&s, window, .page_up, .{});
    try expect(t.current.? < 49 and 0 < heights[t.current.?]);
}

test "sorting and resizing the columns of a table" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    var model: TestTable = .{ .count = 100 };
    const t: *fltk.Table = try .create(&window.group, .{}, "");
    try t.setColumns(&.{ .{ .label = "One", .width = 100 }, .{ .label = "Two", .width = 60 } });
    try t.setSource(model.source());
    t.sorts = true;
    t.group.widget.setCallback(countCall, null);
    const size = try t.group.widget.measure();
    try window.group.setLayout(fltk.layout.column(&.{fltk.layout.grow(t)}), .{ .border = 0 });
    try window.show();
    try app.check();
    // It has exactly the room that it wants.
    try expect(!t.area.horizontal_bar.slider.widget.visible());
    try expectEqual(16 * 10, t.area.view.h);
    const x = t.area.view.x;
    const y = t.heads.strip.y + 5;
    calls = 0;
    try single(&s, window, x + 120, y, .{});
    try expectEqual(.column, t.reason);
    try expectEqual(fltk.Table.Sorted{ .column = 1 }, t.sorted.?);
    try single(&s, window, x + 120, y, .{});
    try expectEqual(fltk.Table.Sorted{ .column = 1, .descending = true }, t.sorted.?);
    try single(&s, window, x + 20, y, .{});
    try expectEqual(fltk.Table.Sorted{ .column = 0 }, t.sorted.?);
    try expectEqual(3, calls);
    try expectEqual(null, t.current);
    // Dragging the edge.
    try mouse(&s, window, x + 100, y, true);
    try moveTo(&s, window, x + 80, y);
    try mouse(&s, window, x + 80, y, false);
    try expectEqual(80, t.columnWidth(0));
    try expectEqual(3, calls);
    try expectEqual(size, try t.group.widget.measure());
}

test "rows of a table come and go at random" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const gpa = testing.allocator;
    // What is selected, by row.
    var wanted: std.ArrayList(bool) = .empty;
    defer wanted.deinit(gpa);
    var model: TestTable = .{ .count = 0 };
    const t: *fltk.Table = try .create(&window.group, .init(0, 0, 200, 100), "");
    t.multiple = true;
    try t.setColumns(&.{.{ .width = 50 }});
    try t.setSource(model.source());
    try window.show();
    var prng: std.Random.DefaultPrng = .init(4);
    const random = prng.random();
    for (0..2000) |_| {
        const at = random.uintAtMost(usize, wanted.items.len);
        switch (random.uintLessThan(u8, 4)) {
            0 => {
                const n = random.uintLessThan(usize, 90);
                for (0..n) |_| try wanted.insert(gpa, at, false);
                model.count = wanted.items.len;
                try t.rowsInserted(at, n);
            },
            1 => {
                const n = random.uintAtMost(usize, @min(80, wanted.items.len - at));
                for (0..n) |_| _ = wanted.orderedRemove(at);
                model.count = wanted.items.len;
                try t.rowsRemoved(at, n);
            },
            2 => if (at < wanted.items.len) {
                wanted.items[at] = !wanted.items[at];
                try expect(t.setSelected(at, wanted.items[at]));
                t.setCurrent(at);
            },
            else => try app.check(),
        }
        try expectEqual(wanted.items.len, t.count);
        for (wanted.items, 0..) |on, row| try expectEqual(on, t.isSelected(row));
        var it = t.nextSelected(0);
        for (wanted.items, 0..) |on, row| if (on) {
            try expectEqual(row, it.?);
            it = t.nextSelected(row + 1);
        };
        try expectEqual(null, it);
        if (t.current) |row| try expect(row < t.count);
    }
}

test "text that is too wide for its column in a table" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 100, "test");
    defer window.destroy();
    const Model = struct {
        fn rows(_: *anyopaque) usize {
            return 5;
        }
        fn cell(_: *anyopaque, row: usize, _: usize) error{OutOfMemory}!fltk.Table.Cell {
            return .{
                .text = switch (row) {
                    0 => "1000000",
                    1 => "1000000000000",
                    2 => "\u{5d0}\u{5d1}\u{5d2}\u{5d3}\u{5d4}\u{5d5}\u{5d6}\u{5d7}\u{5d8}\u{5d9}\u{5da}\u{5db}\u{5dc}",
                    // These are only text here.
                    3 => "@B1;&",
                    else => "",
                },
            };
        }
    };
    const t: *fltk.Table = try .create(&window.group, .init(0, 0, 300, 100), "");
    t.row_height = 20;
    try t.setColumns(&.{.{ .width = 60, .alignment = .right }});
    try t.setSource(.{ .context = t, .vtable = &.{ .rows = Model.rows, .cell = Model.cell } });
    try window.show();
    try app.check();
    const x: u32 = @intCast(t.area.view.x);
    const y: u32 = @intCast(t.area.view.y);
    // The one that fits is at the right. The other one starts at the left, with the 1.
    try expect(x + 8 < firstInk(window, x, x + 60, y, y + 19).?);
    const start = firstInk(window, x, x + 60, y + 20, y + 39).?;
    try expect(x + 3 <= start and start < x + 8);
    // Only dots at the end, which are low.
    try expectEqual(null, firstInk(window, x + 48, x + 60, y + 20, y + 30));
    try expect(firstInk(window, x + 48, x + 60, y + 30, y + 39) != null);
    // Hebrew has the dots at the left.
    try expectEqual(null, firstInk(window, x, x + 12, y + 40, y + 50));
    try expect(firstInk(window, x, x + 12, y + 50, y + 59) != null);
    // As wide as in the text field, which has no codes either.
    const literal: i32 = @intFromFloat(try app.fonts.width(.helvetica, 12, "@B1;&"));
    const at: i32 = @intCast(firstInk(window, x, x + 60, y + 60, y + 79).?);
    try expect(@abs(@as(i32, @intCast(x)) + 57 - literal - at) <= 2);
    try expectEqual(null, firstInk(window, x, x + 60, y + 81, y + 90));
    // Without room for anything.
    try t.setColumns(&.{.{ .width = 0, .alignment = .right }});
    try app.check();
}

test "kerning and ligatures" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    try useTestFont();
    // The units of the font.
    const Case = struct { []const u8, f32 };
    for ([_]Case{
        .{ "AV", 960 + 970 - 80 },
        .{ "VAV", 970 + 960 + 970 - 90 - 80 },
        .{ "A V", 960 + 410 + 970 },
        .{ "fi", 990 },
        .{ "ff", 2 * 940 },
        // There is no ligature of the first two alone.
        .{ "ffi", 1000 },
        .{ "fffi", 940 + 1000 },
        // Next to a ligature its own distances count.
        .{ "Vf", 970 + 940 - 20 },
        .{ "VfiA", 970 + 990 + 960 - 50 },
        .{ "VffiA", 970 + 1000 + 960 - 60 },
        // Numbers do not change their width.
        .{ "11", 2 * 980 },
    }) |case| {
        const text, const wanted = case;
        try testing.expectApproxEqAbs(wanted, try app.fonts.width(.helvetica, 1000, text), 0.01);
        // Again, as the second time takes a shorter way. From the end, too.
        try testing.expectApproxEqAbs(wanted, try app.fonts.width(.helvetica, 1000, text), 0.01);
        var total: f32 = 0;
        var i = text.len;
        while (0 < i) {
            i -= 1;
            var at = i;
            const w = try app.fonts.widthAt(.helvetica, 1000, text, &at);
            try expectEqual(i + 1, at);
            try expect(0 < w);
            total += w;
        }
        try testing.expectApproxEqAbs(wanted, total, 0.01);
    }
    // The cursor can go between the letters.
    var at: usize = 1;
    try testing.expectApproxEqAbs(495, try app.fonts.widthAt(.helvetica, 1000, "fi", &at), 0.01);
    // Columns stay where they are.
    const wide = try app.fonts.width(.courier, 100, "f");
    try testing.expectApproxEqAbs(3 * wide, try app.fonts.width(.courier, 100, "ffi"), 0.01);
}

test "drawing Latin text in parts" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    try useTestFont();
    const gpa = testing.allocator;
    const text = "AVffiVfiAff";
    const size = 37;
    var whole: fltk.Surface = .{};
    defer whole.deinit(gpa);
    for (0..text.len + 1) |cut| {
        var p: fltk.Surface = .{};
        defer p.deinit(gpa);
        try p.resize(gpa, 420, 60);
        var c: fltk.Canvas = .init(gpa, &p, &app.fonts);
        defer c.deinit();
        c.color = .white;
        c.fillRect(.init(0, 0, 420, 60));
        c.color = .black;
        c.font = .helvetica;
        c.size = size;
        var x: f32 = 10;
        try c.drawPart(text, 0, cut, x, 45, false);
        var at: usize = 0;
        while (at < cut) x += try app.fonts.widthAt(.helvetica, size, text, &at);
        try c.drawPart(text, cut, text.len, x, 45, false);
        if (cut == 0) {
            try whole.resize(gpa, 420, 60);
            @memcpy(whole.pixels, p.pixels);
        } else try testing.expectEqualSlices(u32, whole.pixels, p.pixels);
    }
}

test "selecting does not move letters" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    try useTestFont();
    const gpa = testing.allocator;
    const text = "AVffi VfiA";
    // What is selected looks the same here.
    const style: fltk.Style = .{ .parent = &fltk.Style.default, .text_size = 24, .selection_color = .white, .selection_text_color = .black };
    const window: *fltk.Window = try .create(400, 120, "test");
    defer window.destroy();
    const input: *fltk.Input = try .create(&window.group, .init(0, 0, 400, 40), "");
    const d: *fltk.TextDisplay = try .createEditor(&window.group, .init(0, 50, 400, 60), "");
    input.widget.style = &style;
    d.group.widget.style = &style;
    try input.setText(text);
    try d.buffer.setText(text);
    try window.show();
    try app.check();
    const first = try gpa.alloc(u32, window.surface.pixels.len);
    defer gpa.free(first);
    for ([_]*fltk.Widget{ &input.widget, &d.group.widget }) |w| {
        _ = w.takeFocus();
        for (1..text.len + 1) |n| {
            if (w == &input.widget) {
                input.mark = 0;
                input.cursor = n;
            } else {
                // It shows its cursor all the time, so that one stays.
                d.mark = n;
                d.cursor = 0;
            }
            w.redraw();
            try app.check();
            if (n == 1) @memcpy(first, window.surface.pixels) else try testing.expectEqualSlices(u32, first, window.surface.pixels);
        }
    }
    // The cursor at the end is where the text ends.
    const wide = try app.fonts.width(.helvetica, 24, text);
    var places: [2]u32 = undefined;
    _ = input.widget.takeFocus();
    for (&places, [_]usize{ 0, text.len }) |*place, n| {
        input.cursor = n;
        input.mark = n;
        input.widget.redraw();
        try app.check();
        // Above the letters, which are low.
        place.* = firstInk(window, 4, 390, 8, 13).?;
    }
    try expectEqual(@as(u32, @intFromFloat(@round(wide))), places[1] - places[0]);
}

test "the terminal does not kern" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    try useTestFont();
    const window, const a = try ansiWindow(300, 100);
    defer window.destroy();
    const style: fltk.Style = .{ .parent = a.widget.style, .text_font = .helvetica, .text_size = 100 };
    a.widget.style = &style;
    try testing.expectApproxEqAbs(96 + 97, try a.textWidth("AV"), 0.01);
}

/// A nine-patch with edges of this many pixels, in one color.
fn flatPatch(gpa: std.mem.Allocator, edge: u32, color: [3]u8) ![]u8 {
    var s: fltk.Surface = .{};
    defer s.deinit(gpa);
    const side = 2 * edge + 4;
    try s.resize(gpa, side, side);
    for (0..side) |y| for (0..side) |x| {
        const along = if (y == 0) x else y;
        const on_border = x == 0 or y == 0 or x == side - 1 or y == side - 1;
        const c: [3]u8 = if (!on_border)
            color
        else if (x == side - 1 and y == 0)
            .{ 0, 0, 0 }
        else if (along <= edge or edge + 2 < along)
            .{ 255, 0, 0 }
        else
            .{ 0, 255, 0 };
        s.pixels[y * side + x] = @as(u32, c[0]) << 16 | @as(u32, c[1]) << 8 | c[2];
    };
    return fltk.png.encode(gpa, &s);
}

/// All that a theme can change.
fn stylesNow(out: *[fltk.Theme.styles.len]fltk.Style) @TypeOf(.{ fltk.Popup.box, fltk.Color.gray75.pixel(), fltk.Style.draw_boxes_inactive }) {
    for (fltk.Theme.styles, out) |s, *o| o.* = s.style.*;
    return .{ fltk.Popup.box, fltk.Color.gray75.pixel(), fltk.Style.draw_boxes_inactive };
}

const theme_text =
    \\# A comment.
    \\background = #406080
    \\fade_inactive = no
    \\
    \\[default]
    \\button_box = button.png
    \\box = field.PNG
    \\text_size = 15
    \\label_font = helvetica_bold
    \\highlight_color = none
    \\[Button.check]
    \\button_box = thin_up
    \\  [ Group ]
    \\box=none
    \\color = gray75
    \\[default]
    \\leading = -1
    \\label_type = engraved
    \\[Popup]
    \\box = button.png
    \\
;

test "a theme changes widgets that are there, and can be taken away again" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const gpa = testing.allocator;
    const normal = try flatPatch(gpa, 9, .{ 10, 200, 30 });
    defer gpa.free(normal);
    const pushed = try flatPatch(gpa, 9, .{ 200, 10, 30 });
    defer gpa.free(pushed);
    const files = [_]fltk.Theme.File{ .{ .name = "button.png", .bytes = normal }, .{ .name = "button-pushed.png", .bytes = pushed }, .{ .name = "field.PNG", .bytes = normal } };

    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const hidden: *fltk.Window = try .create(0, 0, "test");
    defer hidden.destroy();
    var buttons: [2]*fltk.Button = undefined;
    for ([_]*fltk.Window{ window, hidden }, &buttons) |w, *b| {
        b.* = try .create(&w.group, .{}, "Push");
        try w.group.setLayout(fltk.layout.column(&.{fixed(b.*)}), .{});
        try w.show();
    }
    hidden.hide();
    try app.check();
    var before: [fltk.Theme.styles.len]fltk.Style = undefined;
    const others = stylesNow(&before);
    const old_size = buttons[0].widget.rect;
    const first = try gpa.dupe(u32, window.surface.pixels);
    defer gpa.free(first);

    const theme: *fltk.Theme = try .parse(theme_text, &files, null);
    var is_there = true;
    defer if (is_there) theme.deinit();
    // Nothing has changed yet.
    var after: [fltk.Theme.styles.len]fltk.Style = undefined;
    try testing.expectEqual(others, stylesNow(&after));
    try testing.expectEqualSlices(fltk.Style, &before, &after);

    theme.apply();
    try expectEqual(theme, fltk.Theme.current.?);
    try app.check();
    const button = buttons[0];
    try expect(2 * 9 + 13 <= button.widget.rect.h);
    try expectEqual(0x0ac81e, window.surface.at(@intCast(button.widget.rect.x + 2), @intCast(button.widget.rect.y + 2)));
    _ = button.widget.setState(true);
    try app.check();
    try expectEqual(0xc80a1e, window.surface.at(@intCast(button.widget.rect.x + 2), @intCast(button.widget.rect.y + 2)));
    _ = button.widget.setState(false);
    // Sections that come twice are one.
    try expectEqual(15, fltk.Input.default_style.get(.text_size));
    try expectEqual(-1, fltk.Style.default.get(.leading));
    try expectEqual(.engraved, fltk.Style.default.get(.label_type));
    try expectEqual(&fltk.boxes.thin_up.symbol, fltk.Button.check_style.button_box.?);
    try expectEqual(&fltk.boxes.none.symbol, fltk.Group.default_style.box.?);
    try expectEqual(fltk.Style.default.button_box.?, fltk.Popup.box);
    try expectEqual(0x406080, fltk.Color.gray75.pixel());
    try expect(!fltk.Style.draw_boxes_inactive);
    // One that was not shown meanwhile.
    try hidden.show();
    try app.check();
    try expectEqual(button.widget.rect, buttons[1].widget.rect);

    // Another one takes its place, and leaves nothing of it.
    const other: *fltk.Theme = try .parse("[Input]\ncolor = #123456\n", &.{}, null);
    var other_is_there = true;
    defer if (other_is_there) other.deinit();
    other.apply();
    try expectEqual(&fltk.boxes.up.symbol, fltk.Popup.box);
    try expectEqual(12, fltk.Style.default.get(.text_size));
    theme.remove(); // It is not in use.
    try expectEqual(other, fltk.Theme.current.?);
    is_there = false;
    theme.deinit();
    other_is_there = false;
    other.deinit();
    try expectEqual(null, fltk.Theme.current);
    try testing.expectEqual(others, stylesNow(&after));
    try testing.expectEqualSlices(fltk.Style, &before, &after);
    // And it looks as before if the window has its old size.
    window.widget().resize(.init(0, 0, old_size.w + 2 * old_size.x, old_size.h + 2 * old_size.y));
    try app.check();
    try expectEqual(old_size, button.widget.rect);
    try testing.expectEqualSlices(u32, first, window.surface.pixels);
}

test "layout: every kind of widget gets the size it measures in a theme" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const gpa = testing.allocator;
    const patch = try flatPatch(gpa, 7, .{ 200, 200, 200 });
    defer gpa.free(patch);
    // Everywhere where there is a box.
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    try text.appendSlice(gpa, "[default]\ntext_size = 17\nlabel_size = 15\nleading = 5\ntext_font = times\n");
    for (fltk.Theme.styles) |named| {
        // The test knows where the first widget begins.
        if (std.mem.eql(u8, named.name, "Window")) continue;
        try text.print(gpa, "[{s}]\n", .{named.name});
        if (named.style.box) |b| if (b != &fltk.boxes.none.symbol) try text.appendSlice(gpa, "box = a.png\n");
        if (named.style.button_box) |b| if (b != &fltk.boxes.none.symbol) try text.appendSlice(gpa, "button_box = a.png\n");
    }
    const theme: *fltk.Theme = try .parse(text.items, &.{.{ .name = "a.png", .bytes = patch }}, null);
    defer theme.deinit();
    const plain = try checkEveryWidget(null);
    defer gpa.free(plain);
    const back = try checkEveryWidget(.{ .theme = theme, .stays = false });
    defer gpa.free(back);
    try testing.expectEqualSlices(u32, plain, back);
    // One that was there before looks like one that was made with it.
    const changed = try checkEveryWidget(.{ .theme = theme, .stays = true });
    defer gpa.free(changed);
    const made = try checkEveryWidget(null);
    defer gpa.free(made);
    try expect(plain.len < made.len);
    try testing.expectEqualSlices(u32, made, changed);
}

/// Widgets with places of their own, that nothing but the theme makes to look for theirs again.
fn drawFixedWidgets(change: ?struct { theme: *fltk.Theme, stays: bool }) ![]u32 {
    const window: *fltk.Window = try .create(620, 420, "test");
    defer window.destroy();
    const g = &window.group;
    const inner: *fltk.Group = try .create(g, .init(0, 0, 620, 420), "");
    const list: *fltk.Browser = try .create(inner, .init(10, 10, 140, 120), "");
    for (0..12) |i| _ = try list.add(if (i % 2 == 0) "Even" else "Odd and longer than others");
    const text: *fltk.TextDisplay = try .createEditor(inner, .init(160, 10, 140, 120), "");
    text.showLineNumbers(true);
    try text.buffer.setText("some words to wrap\nand\nmore\nlines\nthan\nfit\nin\nhere\n");
    const table: *fltk.Table = try .create(inner, .init(310, 10, 140, 120), "");
    try table.setColumns(&.{ .{ .label = "One", .width = 50 }, .{ .label = "Two", .width = 90 } });
    const tabs: *fltk.TabGroup = try .create(inner, .init(460, 10, 150, 120));
    const card: *fltk.Group = try .create(&tabs.group, .{}, "Card");
    _ = try fltk.Button.create(card, .init(5, 5, 60, 25), "On it");
    const scroll: *fltk.ScrollGroup = try .create(inner, .init(10, 140, 140, 120), "");
    _ = try fltk.Button.create(scroll.content, .init(0, 0, 100, 300), "tall");
    const combo: *fltk.ComboBox = try .create(inner, .init(160, 140, 140, 30), "");
    try combo.add("One");
    const number: *fltk.ValueInput = try .create(inner, .init(160, 180, 140, 30), "");
    try number.setValue(12);
    const both: *fltk.ValueSlider = try .create(.horizontal, inner, .init(160, 220, 140, 30), "");
    both.slider.setValue(0.5);
    const notes: *fltk.Input = try .create(inner, .init(310, 140, 140, 120), "");
    notes.kind = .word_wrap;
    try notes.setText("Some words that take more than one line of this field.");
    const file: *fltk.FileInput = try .create(inner, .init(460, 140, 150, 45), "");
    try file.input.setText("/a/b/c.txt");
    const help: *fltk.HelpView = try .create(inner, .init(10, 270, 290, 140), "");
    try help.setText("<h1>Title</h1><p>Some words that have to be wrapped in here.<ul><li>One<li>Two</ul>");
    const terminal: *fltk.AnsiWidget = try .create(inner, .init(310, 270, 140, 140), "");
    try terminal.print("Some text\n");
    const ok: *fltk.Button = try .create(inner, .init(460, 270, 100, 30), "OK");
    try window.show();
    _ = ok.widget.takeFocus();
    try app.check();
    if (change) |c| {
        c.theme.apply();
        try app.check();
        if (!c.stays) {
            c.theme.remove();
            try app.check();
        }
    }
    // What has been printed stays as it is.
    const r = terminal.widget.rect;
    for (@intCast(r.y)..@intCast(r.bottom())) |y| @memset(window.surface.pixels[y * window.surface.width + @as(usize, @intCast(r.x)) ..][0..@intCast(r.w)], 0);
    return testing.allocator.dupe(u32, window.surface.pixels);
}

test "a theme reaches what is in widgets that keep their size" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const gpa = testing.allocator;
    const patch = try flatPatch(gpa, 7, .{ 200, 200, 200 });
    defer gpa.free(patch);
    const theme: *fltk.Theme = try .parse("[default]\ntext_size = 17\nlabel_size = 15\nleading = 5\nbox = a.png\n", &.{.{ .name = "a.png", .bytes = patch }}, null);
    defer theme.deinit();
    const plain = try drawFixedWidgets(null);
    defer gpa.free(plain);
    const back = try drawFixedWidgets(.{ .theme = theme, .stays = false });
    defer gpa.free(back);
    const changed = try drawFixedWidgets(.{ .theme = theme, .stays = true });
    defer gpa.free(changed);
    const made = try drawFixedWidgets(null);
    defer gpa.free(made);
    try expect(!std.mem.eql(u32, plain, made));
    try testing.expectEqualSlices(u32, made, changed);
    try testing.expectEqualSlices(u32, plain, back);
}

test "mistakes in themes" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const gpa = testing.allocator;
    const patch = try flatPatch(gpa, 3, .{ 1, 2, 3 });
    defer gpa.free(patch);
    var tiny: fltk.Surface = .{};
    defer tiny.deinit(gpa);
    try tiny.resize(gpa, 2, 2);
    @memset(tiny.pixels, 0);
    const small = try fltk.png.encode(gpa, &tiny);
    defer gpa.free(small);
    const files = [_]fltk.Theme.File{
        .{ .name = "good.png", .bytes = patch },                           .{ .name = "junk.png", .bytes = "junk" },
        .{ .name = "small.png", .bytes = small },                          .{ .name = "half.png", .bytes = patch },
        .{ .name = "half-focus.png", .bytes = patch[0 .. patch.len / 2] },
    };
    var before: [fltk.Theme.styles.len]fltk.Style = undefined;
    const others = stylesNow(&before);
    const Case = struct { []const u8, []const u8 };
    for ([_]Case{
        .{ "[default", "theme.txt:1: there is no ] after [default" },
        .{ "\n[Buton]", "theme.txt:2: there are no widgets called Buton" },
        .{ "[]", "theme.txt:1: there are no widgets called " },
        .{ "what", "theme.txt:1: neither a [name] nor name = value: what" },
        .{ "= 3", "theme.txt:1: there is no  here" },
        .{ "color = red", "theme.txt:1: there is no color here" },
        .{ "[default]\r\ncolor =\r\n", "theme.txt:2: color has no value" },
        .{ "[default]\ncolor = reddish", "theme.txt:2: there is no color reddish" },
        .{ "[default]\nparent = red", "theme.txt:2: there is no parent here" },
        .{ "[default]\ntext_size = big", "theme.txt:2: not a number: big" },
        .{ "[default]\ntext_size = nan", "theme.txt:2: nan is not from 1 to 200" },
        .{ "[default]\ntext_font = arial", "theme.txt:2: there is no font arial" },
        .{ "[default]\nbox = upp", "theme.txt:2: neither a box nor a .png file: upp" },
        .{ "[default]\nbox = missing.png", "theme.txt:2: there is no file missing.png" },
        .{ "[default]\nbox = junk.png", "theme.txt:2: junk.png is not a PNG file that can be read" },
        .{ "[default]\nbox = small.png", "theme.txt:2: small.png has no border that tells its parts" },
        .{ "[default]\nbox = half.png", "theme.txt:2: half-focus.png is not a PNG file that can be read" },
        .{ "[default]\nbox = ../good.png", "theme.txt:2: the picture has to be next to theme.txt: ../good.png" },
        .{ "[default]\nbox = /good.png", "theme.txt:2: the picture has to be next to theme.txt: /good.png" },
        .{ "[Popup]\ncolor = red", "theme.txt:2: there is no color here" },
        .{ "density = 0", "theme.txt:1: 0 is not from 0.25 to 16" },
        .{ "fade_inactive = maybe", "theme.txt:1: neither yes nor no: maybe" },
    }) |case| {
        var problem: fltk.Theme.Problem = .{};
        try testing.expectError(error.InvalidTheme, fltk.Theme.parse(case[0], &files, &problem));
        var buffer: [300]u8 = undefined;
        try testing.expectEqualStrings(case[1], try std.fmt.bufPrint(&buffer, "{f}", .{problem}));
    }
    // More than there is room for.
    const long: [500]u8 = @splat('x');
    var problem: fltk.Theme.Problem = .{};
    try testing.expectError(error.InvalidTheme, fltk.Theme.parse(&long, &.{}, &problem));
    try expect(100 < problem.text().len);
    // Cut off anywhere, and without memory at any time.
    const good = [_]fltk.Theme.File{ .{ .name = "button.png", .bytes = patch }, .{ .name = "field.PNG", .bytes = patch } };
    for (0..theme_text.len) |n| if (fltk.Theme.parse(theme_text[0..n], &good, null)) |t| t.deinit() else |_| {};
    app.gpa = gpa;
    for (0..1000) |n| {
        var failing: std.testing.FailingAllocator = .init(gpa, .{ .fail_index = n });
        app.gpa = failing.allocator();
        defer app.gpa = gpa;
        const t = fltk.Theme.parse(theme_text, &good, null) catch |err| {
            try expectEqual(error.OutOfMemory, err);
            continue;
        };
        t.deinit();
        break;
    } else return error.TestUnexpectedResult;
    var after: [fltk.Theme.styles.len]fltk.Style = undefined;
    try testing.expectEqual(others, stylesNow(&after));
    try testing.expectEqualSlices(fltk.Style, &before, &after);
}

test "a theme in a directory" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const patch = try flatPatch(gpa, 6, .{ 1, 2, 3 });
    defer gpa.free(patch);
    const path = ".zig-cache/tmp/" ++ tmp.sub_path;
    var problem: fltk.Theme.Problem = .{};
    try testing.expectError(error.InvalidTheme, fltk.Theme.load(path, &problem));
    try expect(std.mem.startsWith(u8, problem.text(), "there is no theme.txt in "));
    try testing.expectError(error.InvalidTheme, fltk.Theme.load(path ++ "/missing", &problem));
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "theme.txt", .data = "density = 2\n[default]\nbox = a.png\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "a.png", .data = patch });
    const theme: *fltk.Theme = try .load(path, &problem);
    defer theme.deinit();
    theme.apply();
    // Two pixels for each unit.
    try expectEqual(3, fltk.Style.default.get(.box).insets.left);
}

/// Many rows with a check button, a field and a button that removes the row.
const Tasks = struct {
    browser: *fltk.Browser = undefined,
    names: std.ArrayList(u32) = .empty,
    done: std.ArrayList(bool) = .empty,
    typed: std.AutoHashMapUnmanaged(u32, u8) = .empty,
    stamp: *fltk.Widget,
    made: u32 = 0,
    filled: u32 = 0,
    reports: u32 = 0,

    fn from(context: ?*anyopaque) *Tasks {
        return @ptrCast(@alignCast(context.?));
    }
    fn deinit(t: *Tasks) void {
        t.names.deinit(testing.allocator);
        t.done.deinit(testing.allocator);
        t.typed.deinit(testing.allocator);
    }
    fn children(context: *anyopaque, path: []const u32) ?usize {
        return if (path.len == 0) from(context).names.items.len else null;
    }
    fn get(context: *anyopaque, _: []const u32) error{OutOfMemory}!*fltk.Widget {
        return from(context).stamp;
    }
    fn create(context: *anyopaque, g: *fltk.Group) error{OutOfMemory}!*fltk.Widget {
        const t = from(context);
        t.made += 1;
        const line: *fltk.Group = try .create(g, .{}, "");
        const check: *fltk.Button = try .createCheck(line, .{}, "");
        check.widget.setCallback(checked, t);
        const input: *fltk.Input = try .create(line, .{}, "");
        input.widget.when = .{ .release = true };
        input.widget.setCallback(edited, t);
        const remove: *fltk.Button = try .create(line, .{}, "Remove");
        remove.widget.setCallback(removed, t);
        try line.setLayout(fltk.layout.row(&.{ fltk.layout.fixed(check), fltk.layout.grow(input), fltk.layout.fixed(remove) }), .{ .border = 0 });
        return &line.widget;
    }
    fn fill(context: *anyopaque, path: []const u32, w: *fltk.Widget) error{OutOfMemory}!void {
        const t = from(context);
        t.filled += 1;
        const parts = w.asGroup().?.children.items;
        _ = parts[0].setState(t.done.items[path[0]]);
        var buffer: [20]u8 = undefined;
        const name = t.names.items[path[0]];
        try parts[2].copyLabel(std.fmt.bufPrint(&buffer, "Remove {d}", .{name}) catch unreachable);
        const input: *fltk.Input = @alignCast(@fieldParentPtr("widget", parts[1]));
        const text: []const u8 = if (t.typed.getPtr(name)) |c| c[0..1] else "";
        if (!std.mem.eql(u8, text, input.text())) try input.setText(text);
    }
    fn row(t: *Tasks, w: *const fltk.Widget) u32 {
        return t.browser.find(w).?.path()[0];
    }
    fn checked(w: *fltk.Widget, data: ?*anyopaque) void {
        const t = from(data);
        t.done.items[t.row(w)] = w.flags.state;
    }
    fn edited(w: *fltk.Widget, data: ?*anyopaque) void {
        const t = from(data);
        t.reports += 1;
        const input: *fltk.Input = @alignCast(@fieldParentPtr("widget", w));
        t.typed.put(testing.allocator, t.names.items[t.row(w)], input.text()[0]) catch unreachable;
    }
    fn removed(w: *fltk.Widget, data: ?*anyopaque) void {
        const t = from(data);
        const i = t.row(w);
        _ = t.names.orderedRemove(i);
        _ = t.done.orderedRemove(i);
        t.browser.rowsChanged();
    }
    const vtable: fltk.Browser.Source.VTable = .{ .children = children, .item = get, .widgets = &.{ .create = create, .fill = fill } };

    /// The part of a row that is in sight.
    fn part(t: *Tasks, name: u32, i: usize) ?*fltk.Widget {
        for (t.browser.items.children.items) |line| {
            if (!line.visible()) continue;
            const mark = t.browser.find(line) orelse continue;
            if (t.names.items[mark.path()[0]] == name) return line.asGroup().?.children.items[i];
        }
        return null;
    }
    fn click(t: *Tasks, s: *Setup, name: u32, i: usize) !void {
        const w = t.part(name, i).?;
        const line = &w.parent.?.widget;
        try s.headless.click(t.browser.group.widget.topWindow().?, t.browser.group.widget.rect.x + line.rect.x + w.rect.x + @divTrunc(w.rect.w, 2), t.browser.group.widget.rect.y + line.rect.y + w.rect.y + @divTrunc(w.rect.h, 2));
        try app.check();
    }
};

test "rows of a source with widgets that work" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(320, 220, "test");
    defer window.destroy();
    const stamp: *fltk.Item = try .create(&window.group, "row", null);
    defer stamp.widget.destroy();
    window.group.remove(&stamp.widget);
    var t: Tasks = .{ .stamp = &stamp.widget };
    defer t.deinit();
    const count = 100_000;
    for (0..count) |i| {
        try t.names.append(testing.allocator, @intCast(i));
        try t.done.append(testing.allocator, false);
    }
    const b: *fltk.Browser = try .create(&window.group, .init(10, 10, 300, 200), "");
    t.browser = b;
    b.source = .{ .context = &t, .vtable = &Tasks.vtable, .flat = true };
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    // As high as they measure, and no more than can be seen.
    const line = &t.part(0, 0).?.parent.?.widget;
    const high = (try line.measure()).h;
    try expectEqual(high, line.rect.h);
    try expectEqual(high * count, b.area.content.h);
    try expectEqual(b.area.view.right(), line.rect.right());
    const shown: u32 = @intCast(@divTrunc(b.area.view.h, high) + 2);
    try expect(t.made <= shown);

    // Each row has its own state.
    try t.click(&s, 1, 0);
    try expect(t.done.items[1] and !t.done.items[0] and !t.done.items[2]);
    try expectEqual(1, b.current.?.path()[0]);
    try expect(t.part(1, 0).?.takeFocus());
    for ([_]fltk.event.Key{ .end, .page_up, .page_up, .home }) |key| try press(&s, window, key, "");
    try expect(t.part(1, 0).?.flags.state and !t.part(0, 0).?.flags.state);
    // One for a row that is busy, one that has just lost it.
    try expect(t.made <= shown + 2);
    const all_made = t.made;

    // A row may go away in its own callback.
    try t.click(&s, 1, 2);
    try expectEqual(count - 1, t.names.items.len);
    try expect(t.part(1, 0) == null);
    try expect(!t.part(2, 0).?.flags.state);
    try expectText("Remove 2", t.part(2, 2).?.label);

    // What is being typed stays in its row when that is scrolled away.
    try t.click(&s, 2, 1);
    const field = t.part(2, 1).?;
    try expect(app.focus() == field);
    try press(&s, window, @fromBackingInt('x'), "x");
    try expectEqual(0, t.reports);
    // Not even now is it lost.
    b.rowsChanged();
    try app.check();
    try wheel(&s, window, 50, 50, 100);
    try app.check();
    try expect(t.part(5, 1) == null);
    try expect(app.focus() == field);
    try expectEqual(2, t.names.items[b.find(field).?.path()[0]]);
    for (0..8) |i| if (t.part(@intCast(100 + i), 1)) |w| try expect(w != field);
    // Reported for the right row.
    app.setFocus(&b.group.widget);
    try expectEqual(1, t.reports);
    try expectEqual('x', t.typed.get(2).?);
    try app.check();
    for (0..count) |i| if (t.part(@intCast(i), 1)) |w| {
        if (400 < i) break;
        // Still in its row, out of sight.
        if (i == 2) continue;
        const input: *fltk.Input = @alignCast(@fieldParentPtr("widget", w));
        try expectText("", input.text());
    };
    try wheel(&s, window, 50, 50, -200);
    try app.check();
    const again: *fltk.Input = @alignCast(@fieldParentPtr("widget", t.part(2, 1).?));
    try expectText("x", again.text());

    // A button that is held stays with its row, and works on that one.
    const held = t.part(3, 2).?;
    const y = b.group.widget.rect.y + held.parent.?.widget.rect.y + held.rect.y + 5;
    const x = b.group.widget.rect.x + held.rect.x + 15;
    const before = t.names.items.len;
    try s.headless.post(window, .{ .pointer_move = .{ .x = x, .y = y } });
    try s.headless.post(window, .{ .button = .{ .at = .{ .x = x, .y = y }, .button = .left, .down = true, .time_ms = 0 } });
    try app.check();
    try expect(app.pushed() == held);
    b.area.scrollBy(0, 50 * high);
    try app.check();
    try expectEqual(3, t.names.items[b.find(held).?.path()[0]]);
    try s.headless.post(window, .{ .button = .{ .at = .{ .x = x, .y = y }, .button = .left, .down = false, .time_ms = 0 } });
    try app.check();
    try expectEqual(before - 1, t.names.items.len);
    try expect(std.mem.indexOfScalar(u32, t.names.items, 3) == null);
    try press(&s, window, .home, "");

    // The focus alone keeps a row, too.
    const only_focused = t.part(4, 0).?;
    try expect(only_focused.takeFocus());
    try wheel(&s, window, 50, 50, 100);
    try expect(app.focus() == only_focused and t.part(4, 0) == only_focused);
    try expect(only_focused.parent.?.widget.rect.bottom() <= 0);
    // But not when a button is clicked in another one.
    const far = t.names.items[b.first_visible.?.path()[0] + 1];
    const far_check = t.part(far, 0).?;
    try t.click(&s, far, 0);
    try expect(far_check.flags.state and app.focus() == &b.group.widget);
    try wheel(&s, window, 50, 50, -200);
    try expect(0 < t.part(4, 0).?.parent.?.widget.rect.y);

    // The arrow keys stay in the column, also where nothing was before.
    b.setCurrent(.init(&.{0}));
    try expect(t.part(0, 0).?.takeFocus());
    for (0..20) |_| try press(&s, window, .down, "");
    const now = b.current.?.path()[0];
    try expectEqual(20, now);
    try expect(app.focus() == t.part(t.names.items[now], 0).?);
    try press(&s, window, @fromBackingInt(' '), " ");
    try expect(t.done.items[now]);
    // Text can be dropped there.
    const target = t.part(t.names.items[now], 1).?;
    const row = &target.parent.?.widget;
    try expect(app.dragOver(window, 10 + row.rect.x + target.rect.x + 5, 10 + row.rect.y + target.rect.y + 5, .text));
    app.dragLeave();

    // Drawing one of them looks like drawing all.
    target.redraw();
    try app.check();
    const alone = try testing.allocator.dupe(u32, window.surface.pixels);
    defer testing.allocator.free(alone);
    window.widget().redraw();
    try app.check();
    try testing.expectEqualSlices(u32, alone, window.surface.pixels);

    // Other styles, as from a theme, give all rows another height.
    const old_size = fltk.Style.default.label_size;
    fltk.Style.default.label_size = 24;
    app.restyle();
    defer fltk.Style.default.label_size = old_size;
    try app.check();
    fltk.Style.default.label_size = old_size;
    const higher = @divExact(b.area.content.h, @as(i32, @intCast(t.names.items.len)));
    try expect(high < higher);
    app.restyle();
    try app.check();
    try expectEqual(high * @as(i32, @intCast(t.names.items.len)), b.area.content.h);

    // No rows, while one has the focus.
    try expect(app.focus() != &b.group.widget);
    t.names.clearRetainingCapacity();
    t.done.clearRetainingCapacity();
    b.rowsChanged();
    try app.check();
    try expect(app.focus() == &b.group.widget);
    try expect(t.made <= all_made + 2);
    // And without the source nothing is left of it.
    b.source = null;
    b.rowsChanged();
    try app.check();
    try expectEqual(0, b.items.children.items.len);
    _ = try b.add("text");
    try app.check();
    try expect((try b.first()) != null);
}

/// A tree whose leaves have a check button.
const Leaves = struct {
    folder: *fltk.Widget,
    open: [3]bool = @splat(false),
    on: [3][4]bool = @splat(@splat(false)),

    fn from(context: *anyopaque) *Leaves {
        return @ptrCast(@alignCast(context));
    }
    fn children(_: *anyopaque, path: []const u32) ?usize {
        return switch (path.len) {
            0 => 3,
            1 => 4,
            else => null,
        };
    }
    fn get(context: *anyopaque, path: []const u32) error{OutOfMemory}!*fltk.Widget {
        const l = from(context);
        l.folder.flags.state = path.len == 1 and l.open[path[0]];
        return l.folder;
    }
    fn flagsChanged(context: *anyopaque, path: []const u32, w: *fltk.Widget) void {
        if (path.len == 1) from(context).open[path[0]] = w.flags.state;
    }
    fn has(_: *anyopaque, path: []const u32) bool {
        return path.len == 2;
    }
    fn create(_: *anyopaque, g: *fltk.Group) error{OutOfMemory}!*fltk.Widget {
        return &(try fltk.Button.createCheck(g, .{}, "Leaf")).widget;
    }
    fn fill(context: *anyopaque, path: []const u32, w: *fltk.Widget) error{OutOfMemory}!void {
        _ = w.setState(from(context).on[path[0]][path[1]]);
    }
};

test "a tree from a source with widgets in some rows" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 300, "test");
    defer window.destroy();
    const stamp: *fltk.Item = try .create(&window.group, "Folder", null);
    defer stamp.widget.destroy();
    window.group.remove(&stamp.widget);
    var leaves: Leaves = .{ .folder = &stamp.widget };
    leaves.on[1][2] = true;
    const b: *fltk.Browser = try .create(&window.group, .init(0, 0, 200, 300), "");
    b.source = .{ .context = &leaves, .vtable = &.{
        .children = Leaves.children,
        .item = Leaves.get,
        .flagsChanged = Leaves.flagsChanged,
        .widgets = &.{ .create = Leaves.create, .fill = Leaves.fill, .has = Leaves.has },
    } };
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    try expectEqual(0, b.items.children.items.len);
    const closed = b.extent.h;
    try expect(try b.setOpen(.init(&.{1}), true));
    try app.check();
    try expectEqual(4, b.items.children.items.len);
    const high = b.items.children.items[0].rect.h;
    try expectEqual(closed + 4 * high, b.extent.h);
    for (b.items.children.items) |w| {
        const m = b.find(w).?;
        try expectEqual(m.path()[1] == 2, w.flags.state);
        // Next to the lines.
        try expect(b.area.view.x < w.rect.x);
    }
    // Closing takes the focus out.
    b.setCurrent(.init(&.{1}));
    try expect(b.group.widget.takeFocus());
    try press(&s, window, .down, "");
    try expect(b.items.widget.containsOptional(app.focus()));
    try expect(try b.setOpen(.init(&.{1}), false));
    try expect(app.focus() == &b.group.widget);
    try app.check();
    for (b.items.children.items) |w| try expect(!w.visible());
    try expectEqual(closed, b.extent.h);
}

test "the arrow keys keep what was chosen in a browser row" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 200, "test");
    defer window.destroy();
    const b: *fltk.Browser = try .create(&window.group, .init(0, 0, 200, 200), "");
    const check: *fltk.Button = try .createCheck(b.items, .{}, "Check");
    const choice: *fltk.Menu = try .create(.choice, b.items, .{}, "");
    for ([_][]const u8{ "One", "Two", "Three" }) |name| _ = try choice.add(name, null, null);
    choice.setValue(2);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    b.setCurrent(.init(&.{0}));
    try expect(check.widget.takeFocus());
    try press(&s, window, .down, "");
    try expect(app.focus() == choice.widget());
    try expectEqual(2, choice.value());
}

/// A table with a name that can be edited, a number that must be even, and one that cannot be edited.
const EditTable = struct {
    const Row = struct { name: [12]u8 = @splat(0), number: u32, is_fixed: bool = false };

    list: std.ArrayList(Row) = .empty,
    edits: u32 = 0,
    last: fltk.Table.Place = .{ .row = 0, .column = 0 },
    table: *fltk.Table = undefined,
    text: [40]u8 = undefined,
    then: enum { nothing, sort, remove } = .nothing,

    fn from(context: *anyopaque) *EditTable {
        return @ptrCast(@alignCast(context));
    }
    fn rows(context: *anyopaque) usize {
        return from(context).list.items.len;
    }
    fn cell(context: *anyopaque, row: usize, column: usize) error{OutOfMemory}!fltk.Table.Cell {
        const m = from(context);
        const r = &m.list.items[row];
        return switch (column) {
            0 => .{ .text = std.mem.sliceTo(&r.name, 0), .read_only = r.is_fixed },
            1 => .{ .text = "always" },
            else => .{
                .text = std.fmt.bufPrint(m.text[0..20], "{d} km", .{r.number}) catch unreachable,
                .edit_text = std.fmt.bufPrint(m.text[20..], "{d}", .{r.number}) catch unreachable,
            },
        };
    }
    fn edit(context: *anyopaque, row: usize, column: usize, text: []const u8) error{OutOfMemory}!bool {
        const m = from(context);
        m.edits += 1;
        m.last = .{ .row = row, .column = column };
        const r = &m.list.items[row];
        if (column == 0) {
            if (r.name.len < text.len) return false;
            r.name = @splat(0);
            @memcpy(r.name[0..text.len], text);
        } else {
            const number = std.fmt.parseInt(u32, text, 10) catch return false;
            if (number % 2 != 0) return false;
            r.number = number;
        }
        switch (m.then) {
            .nothing => {},
            .sort => {
                std.mem.reverse(Row, m.list.items);
                try m.table.rowsChanged();
            },
            .remove => {
                _ = m.list.orderedRemove(row);
                try m.table.rowsRemoved(row, 1);
            },
        }
        return true;
    }
    fn callback(_: *fltk.Widget, data: ?*anyopaque) void {
        const m = from(data.?);
        calls += 1;
        if (m.table.reason == .column) std.mem.reverse(Row, m.list.items);
    }
    fn name(m: *const EditTable, row: usize) []const u8 {
        return std.mem.sliceTo(&m.list.items[row].name, 0);
    }
};

test "editing the cells of a table" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const gpa = testing.allocator;
    var m: EditTable = .{};
    defer m.list.deinit(gpa);
    for (0..100) |i| {
        var r: EditTable.Row = .{ .number = @intCast(2 * i), .is_fixed = i == 3 };
        _ = std.fmt.bufPrint(&r.name, "row{d}", .{i}) catch unreachable;
        try m.list.append(gpa, r);
    }
    const window: *fltk.Window = try .create(320, 240, "test");
    defer window.destroy();
    const t: *fltk.Table = try .create(&window.group, .init(10, 10, 300, 180), "");
    const other: *fltk.Input = try .create(&window.group, .init(100, 200, 100, 25), "");
    m.table = t;
    t.row_height = 20;
    try t.setColumns(&.{
        .{ .label = "Name", .width = 90, .editable = true },
        .{ .label = "Fixed", .width = 60 },
        .{ .label = "Number", .width = 90, .editable = true, .accepts = .integer },
    });
    try t.setSource(.{ .context = &m, .vtable = &.{ .rows = EditTable.rows, .cell = EditTable.cell, .edit = EditTable.edit } });
    t.group.widget.setCallback(EditTable.callback, &m);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    const x = t.group.widget.rect.x + t.area.view.x + 20;
    const y = t.group.widget.rect.y + t.area.view.y + 10;
    const Do = struct {
        fn twice(setup: *Setup, w: *fltk.Window, at_x: i32, at_y: i32) !void {
            for (0..2) |_| {
                try setup.headless.click(w, at_x, at_y);
                try app.check();
            }
        }
        /// Over all that is there, as it is selected at first.
        fn typed(setup: *Setup, w: *fltk.Window, text: []const u8) !void {
            for (0..text.len) |i| try setup.headless.post(w, .{ .key = .{ .key = .char(text[i]), .down = true, .text = text[i .. i + 1] } });
            try app.check();
        }
    };

    // A double click opens the field where the cell is, and enter keeps the text.
    try Do.twice(&s, window, x, y + 20);
    try expectEqual(fltk.Table.Place{ .row = 1, .column = 0 }, t.editing.?);
    const field = &t.editor.?.widget;
    try expect(app.focus() == field);
    try expect(field.rect.eql(.init(t.area.view.x, t.area.view.y + 20, 90, 20)));
    try expectText("row1", t.editor.?.text());
    try Do.typed(&s, window, "new");
    // Drawing only the field looks like drawing all.
    const alone = try gpa.dupe(u32, window.surface.pixels);
    defer gpa.free(alone);
    window.widget().redraw();
    try app.check();
    try testing.expectEqualSlices(u32, alone, window.surface.pixels);
    try expectEqual(0, m.edits);
    try press(&s, window, .enter, "");
    try expectEqual(1, m.edits);
    try expectText("new", m.name(1));
    try expect(t.editing == null and !field.visible() and app.focus() == &t.group.widget);

    // Escape does not, nor does it close the window. Nothing is told if nothing has changed.
    try press(&s, window, .f2, "");
    try expectEqual(1, t.editing.?.row);
    try Do.typed(&s, window, "zzz");
    try press(&s, window, .escape, "");
    try expect(t.editing == null and window.handle != null);
    try expect(try t.startEdit(1, 0));
    try press(&s, window, .enter, "");
    try expectEqual(1, m.edits);
    try expectText("new", m.name(1));

    // Those that cannot be edited are activated instead.
    calls = 0;
    try Do.twice(&s, window, x + 90, y + 40);
    try expect(t.editing == null and t.reason == .activated);
    try Do.twice(&s, window, x, y + 60);
    try expect(t.editing == null);
    try expect(!try t.startEdit(3, 0) and !try t.startEdit(0, 1) and !try t.startEdit(0, 7) and !try t.startEdit(1000, 0));

    // Tab goes on to the next cell that can be edited, and shift with it back.
    try expect(try t.startEdit(2, 0));
    try Do.typed(&s, window, "two");
    try press(&s, window, .tab, "");
    try expectText("two", m.name(2));
    try expectEqual(fltk.Table.Place{ .row = 2, .column = 2 }, t.editing.?);
    // Without what is only there to be read.
    try expectText("4", t.editor.?.text());
    try press(&s, window, .tab, "");
    // Row 3 has a fixed name.
    try expectEqual(fltk.Table.Place{ .row = 3, .column = 2 }, t.editing.?);
    try expectEqual(3, t.current.?);
    try hold(&s, window, .tab, .{ .shift = true });
    try expectEqual(fltk.Table.Place{ .row = 2, .column = 2 }, t.editing.?);
    try press(&s, window, .down, "");
    try press(&s, window, .down, "");
    try expectEqual(fltk.Table.Place{ .row = 4, .column = 2 }, t.editing.?);

    // Only numbers can be typed, and the program may refuse one.
    const before = m.edits;
    try Do.typed(&s, window, "7x");
    try expectText("7", t.editor.?.text());
    for ([_]fltk.event.Key{ .enter, .tab, .down }) |key| {
        try press(&s, window, key, "");
        try expectEqual(4, t.editing.?.row);
        try expect(app.focus() == field);
    }
    try expectEqual(before + 3, m.edits);
    try Do.typed(&s, window, "70");
    // Another widget gets the focus, so this is done.
    try s.headless.click(window, other.widget.rect.x + 20, other.widget.rect.y + 10);
    try app.check();
    try expect(t.editing == null and app.focus() == &other.widget);
    try expectEqual(70, m.list.items[4].number);

    // While the window does not have the keyboard it waits.
    try expect(try t.startEdit(5, 0));
    try app.check();
    try Do.typed(&s, window, "wait");
    try s.headless.post(window, .focus_out);
    try app.check();
    try expect(t.editing != null and app.focus() == null);
    try s.headless.post(window, .focus_in);
    try app.check();
    try expect(app.focus() == field);
    try expectText("wait", t.editor.?.text());

    // It stays with its row, and scrolls with it.
    var added: EditTable.Row = .{ .number = 0 };
    added.name[0] = '+';
    try m.list.insertSlice(gpa, 2, &.{ added, added });
    try t.rowsInserted(2, 2);
    try app.check();
    try expectEqual(7, t.editing.?.row);
    try expectEqual(t.area.view.y + 7 * 20 - t.area.y, field.rect.y);
    _ = m.list.orderedRemove(0);
    try t.rowsRemoved(0, 1);
    try expectEqual(6, t.editing.?.row);
    try app.check();
    const old = field.rect;
    try wheel(&s, window, x, y, 10);
    try app.check();
    try expect(field.rect.bottom() < 0);
    // A click where it was selects what is there now, and keeps the text in its own row.
    try s.headless.click(window, 10 + old.x + 5, 10 + old.y + 5);
    try app.check();
    try expect(t.editing == null and 6 < t.current.?);
    try expectText("wait", m.name(6));
    // Typing scrolls back to it.
    try expect(try t.startEdit(6, 0));
    try app.check();
    try wheel(&s, window, x, y, 10);
    try Do.typed(&s, window, "back");
    try expect(t.area.view.y <= field.rect.y and field.rect.bottom() <= t.area.view.bottom());

    // A header sorts the rows. The text was for the row as it was before.
    try s.headless.click(window, x, 10 + 8);
    try app.check();
    try expect(t.editing == null);
    try expectText("back", m.name(m.list.items.len - 1 - 6));
    // The program may do it, too, or remove the row.
    t.area.scrollTo(0, 0);
    try expect(try t.startEdit(0, 0));
    m.then = .sort;
    try Do.typed(&s, window, "last");
    try press(&s, window, .enter, "");
    try expectText("last", m.name(m.list.items.len - 1));
    try expect(t.editing == null);
    m.then = .remove;
    const count = m.list.items.len;
    try expect(try t.startEdit(count - 1, 0));
    try Do.typed(&s, window, "gone");
    try press(&s, window, .tab, "");
    try expectEqual(count - 1, m.list.items.len);
    m.then = .nothing;
    _ = try t.stopEdit(false);

    // The row goes away while it is edited.
    try expect(try t.startEdit(1, 0));
    const now = m.edits;
    try Do.typed(&s, window, "x");
    _ = m.list.orderedRemove(1);
    try t.rowsRemoved(1, 1);
    try expect(t.editing == null and app.focus() == &t.group.widget);
    try expectEqual(now, m.edits);

    // Text can be dropped into it, and it is kept when the table is hidden.
    try expect(try t.startEdit(1, 0));
    try app.check();
    try expect(app.dragOver(window, 10 + field.rect.x + 5, 10 + field.rect.y + 5, .text));
    app.dragLeave();
    try Do.typed(&s, window, "kept");
    t.group.widget.hide();
    try expect(t.editing == null);
    try expectText("kept", m.name(1));
    t.group.widget.show();
    try app.check();
    // With several rows selected, those stay so.
    t.multiple = true;
    try t.rowsChanged();
    _ = t.setSelected(5, true);
    try expect(try t.startEdit(1, 0));
    try expect(t.isSelected(5) and !t.isSelected(1));
    try press(&s, window, .escape, "");
    // Enter ends it also if there are several lines.
    m.list.items[1].name = "a\nb".* ++ @as([9]u8, @splat(0));
    try expect(try t.startEdit(1, 0));
    t.editor.?.select(3, 3);
    try hold(&s, window, .enter, .{ .ctrl = true });
    try Do.typed(&s, window, "c");
    try press(&s, window, .enter, "");
    try expect(t.editing == null);
    try expectText("a\nb\nc", m.name(1));
    // It is fine to end with an open field.
    try expect(try t.startEdit(1, 0));
}

/// A table with an input field, a check, a choice, a bar and a button in each row.
const Orders = struct {
    const Order = struct { number: u32, text: u8 = 0, is_paid: bool = false, way: u8 = 0, name: u8 = 'n' };

    list: std.ArrayList(Order) = .empty,
    table: *fltk.Table = undefined,
    made: u32 = 0,
    filled: u32 = 0,
    reports: u32 = 0,
    replaces: bool = false,

    fn from(context: ?*anyopaque) *Orders {
        return @ptrCast(@alignCast(context.?));
    }
    fn rows(context: *anyopaque) usize {
        return from(context).list.items.len;
    }
    fn cell(context: *anyopaque, row: usize, column: usize) error{OutOfMemory}!fltk.Table.Cell {
        const order = &from(context).list.items[row];
        return switch (column) {
            0 => .{ .text = (&order.name)[0..1] },
            2 => .{ .text = if (order.is_paid) "paid" else "open", .color = .rgb(220, 240, 220) },
            else => .{ .text = "-" },
        };
    }
    fn edit(context: *anyopaque, row: usize, _: usize, text: []const u8) error{OutOfMemory}!bool {
        const o = from(context);
        o.list.items[row].name = if (text.len == 1) text[0] else return false;
        if (o.replaces) {
            std.mem.reverse(Order, o.list.items);
            try o.table.rowsChanged();
        }
        return true;
    }
    fn has(context: *anyopaque, row: usize, column: usize) bool {
        return column != 5 or from(context).list.items[row].number != 3;
    }
    fn create(context: *anyopaque, g: *fltk.Group, column: usize) error{OutOfMemory}!*fltk.Widget {
        from(context).made += 1;
        const w = switch (column) {
            1 => input: {
                const input: *fltk.Input = try .create(g, .{}, "");
                input.widget.when = .{ .release = true };
                break :input &input.widget;
            },
            2 => &(try fltk.Button.createCheck(g, .{}, "")).widget,
            3 => choice: {
                const menu: *fltk.Menu = try .create(.choice, g, .{}, "");
                for ([_][]const u8{ "train", "ship", "bicycle" }) |name| _ = try menu.add(name, null, null);
                break :choice &menu.group.widget;
            },
            4 => &(try fltk.ProgressBar.create(.horizontal, g, .{}, "")).widget,
            else => &(try fltk.Button.create(g, .{}, "Remove")).widget,
        };
        w.setCallback(used, context);
        return w;
    }
    fn fill(context: *anyopaque, row: usize, column: usize, w: *fltk.Widget) error{OutOfMemory}!void {
        const o = from(context);
        o.filled += 1;
        const order = &o.list.items[row];
        switch (column) {
            1 => {
                const input: *fltk.Input = @alignCast(@fieldParentPtr("widget", w));
                const text: []const u8 = if (order.text == 0) "" else (&order.text)[0..1];
                if (!std.mem.eql(u8, text, input.text())) try input.setText(text);
            },
            2 => _ = w.setState(order.is_paid),
            else => {},
        }
    }
    fn used(w: *fltk.Widget, data: ?*anyopaque) void {
        const o = from(data);
        const place = o.table.placeOf(w) orelse return;
        const order = &o.list.items[place.row];
        o.reports += 1;
        switch (place.column) {
            1 => {
                const input: *fltk.Input = @alignCast(@fieldParentPtr("widget", w));
                order.text = if (input.text().len == 0) 0 else input.text()[0];
            },
            2 => order.is_paid = w.flags.state,
            5 => {
                _ = o.list.orderedRemove(place.row);
                o.table.rowsRemoved(place.row, 1) catch unreachable;
            },
            else => {},
        }
    }
    const kit: fltk.Table.Source.Widgets = .{ .create = create, .fill = fill, .has = has };
    const vtable: fltk.Table.Source.VTable = .{ .rows = rows, .cell = cell, .edit = edit, .widgets = &kit };
    const columns = [_]fltk.Table.Column{
        .{ .label = "Name", .width = 40, .editable = true },
        .{ .label = "Note", .width = 60, .widgets = true },
        .{ .label = "Paid", .widgets = true, .alignment = .center },
        .{ .label = "By", .widgets = true },
        .{ .label = "Done", .width = 50, .widgets = true, .editable = true },
        .{ .widgets = true },
    };

    fn start(o: *Orders, parent: *fltk.Group, rect: fltk.Rectangle, count: usize) !void {
        for (0..count) |i| try o.list.append(testing.allocator, .{ .number = @intCast(i) });
        o.table = try .create(parent, rect, "");
        try o.table.setColumns(&columns);
        try o.table.setSource(.{ .context = o, .vtable = &vtable });
    }
    fn part(o: *Orders, number: u32, column: usize) ?*fltk.Widget {
        for (o.list.items, 0..) |order, row| if (order.number == number) return o.table.widgetAt(row, column);
        return null;
    }
    fn click(o: *Orders, s: *Setup, w: *const fltk.Widget) !void {
        const at = o.table.group.widget.rect;
        try s.headless.click(o.table.group.widget.topWindow().?, at.x + w.rect.x + @divTrunc(w.rect.w, 2), at.y + w.rect.y + @divTrunc(w.rect.h, 2));
        try app.check();
    }
};

test "a table with widgets in its cells" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(440, 220, "test");
    defer window.destroy();
    var o: Orders = .{};
    defer o.list.deinit(testing.allocator);
    const count = 100_000;
    try o.start(&window.group, .init(10, 10, 420, 200), count);
    const t = o.table;
    // It measures them even before it is shown.
    const size = try t.group.widget.measure();
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    try expectEqual(size, try t.group.widget.measure());

    // Rows are as high as the highest one, and columns without a width as wide as theirs.
    var high: i32 = 0;
    for (1..6) |column| high = @max(high, (try o.part(0, column).?.measure()).h);
    try expectEqual(high * count, t.area.content.h);
    try expectEqual((try o.part(0, 5).?.measure()).w, t.columnWidth(5));
    try expect((try o.part(0, 3).?.measure()).w <= t.columnWidth(3));
    // Only one that is not at the left keeps its own width.
    const check = o.part(0, 2).?;
    try expectEqual((try check.measure()).w, check.rect.w);
    try expect(@abs(check.rect.x + @divTrunc(check.rect.w, 2) - (t.area.view.x + 100 + @divTrunc(t.columnWidth(2), 2))) <= 1);
    try expectEqual(60, o.part(0, 1).?.rect.w);
    const shown: u32 = @intCast(@divTrunc(t.area.view.h, high) + 2);
    try expect(o.made <= 5 * shown);
    // One row has text there.
    try expect(o.part(3, 5) == null and o.part(3, 4) != null);

    // Each row has its own state, and the click selects the row.
    try o.click(&s, o.part(1, 2).?);
    try expect(o.list.items[1].is_paid and !o.list.items[0].is_paid and !o.list.items[2].is_paid);
    try expectEqual(1, t.current.?);
    try expect(o.part(1, 2).?.takeFocus());
    for ([_]fltk.event.Key{ .end, .page_up, .home }) |key| try press(&s, window, key, "");
    try expect(app.focus() == o.part(0, 2).?);
    try expect(o.part(1, 2).?.flags.state and !o.part(0, 2).?.flags.state);
    try expect(o.made <= 5 * (shown + 2));
    // What takes no clicks leaves them to the table. It is not edited.
    try o.click(&s, o.part(2, 4).?);
    try expectEqual(2, t.current.?);
    try o.click(&s, o.part(2, 4).?);
    try expect(t.editing == null and t.reason == .activated);
    try expect(!try t.startEdit(2, 4) and try t.startEdit(2, 0));
    // Tab goes over it to the next name.
    try press(&s, window, .tab, "");
    try expectEqual(fltk.Table.Place{ .row = 3, .column = 0 }, t.editing.?);
    try press(&s, window, .escape, "");
    try expectEqual(3, t.current.?);

    // The keys go from cell to cell, but not to a bar, and at the end to other widgets.
    t.chosen_column = 0;
    try press(&s, window, @fromBackingInt(' '), " ");
    try expect(app.focus() == o.part(3, 1).?);
    try expectText(" ", @as(*fltk.Input, @alignCast(@fieldParentPtr("widget", o.part(3, 1).?))).text());
    try press(&s, window, .backspace, "");
    try press(&s, window, .tab, "");
    try expect(app.focus() == o.part(3, 2).?);
    try press(&s, window, @fromBackingInt(' '), " ");
    try expect(o.list.items[3].is_paid);
    try press(&s, window, .down, "");
    try expect(app.focus() == o.part(4, 2).? and t.current.? == 4);
    try press(&s, window, .right, "");
    try expect(app.focus() == o.part(4, 3).?);
    try press(&s, window, .right, "");
    try expect(app.focus() == o.part(4, 5).?);
    try hold(&s, window, .tab, .{ .shift = true });
    try expect(app.focus() == o.part(4, 3).?);
    try press(&s, window, .escape, "");
    try expect(app.focus() == &t.group.widget and window.handle != null);
    // Where there is none in the next row the table gets the focus.
    try expect(o.part(4, 5).?.takeFocus());
    try press(&s, window, .up, "");
    try expect(app.focus() == &t.group.widget and t.current.? == 3);

    // What is typed stays in its row when that moves or is scrolled away.
    const field = o.part(2, 1).?;
    try o.click(&s, field);
    try expect(app.focus() == field);
    try press(&s, window, @fromBackingInt('x'), "x");
    const reports = o.reports;
    try o.list.insertSlice(testing.allocator, 0, &.{ .{ .number = 900_000 }, .{ .number = 900_001 } });
    try t.rowsInserted(0, 2);
    try expectEqual(fltk.Table.Place{ .row = 4, .column = 1 }, t.placeOf(field).?);
    try app.check();
    try expect(o.part(2, 1).? == field and field.rect.y == t.area.view.y + 4 * high - t.area.y);
    try wheel(&s, window, 50, 50, 100);
    try app.check();
    try expect(app.focus() == field and field.rect.bottom() <= 0);
    try expectEqual(4, t.placeOf(field).?.row);
    app.setFocus(&t.group.widget);
    try expectEqual(reports + 1, o.reports);
    try expectEqual('x', o.list.items[4].text);
    try wheel(&s, window, 50, 50, -200);
    try app.check();
    const others = @as(*fltk.Input, @alignCast(@fieldParentPtr("widget", o.part(1, 1).?)));
    try expectText("", others.text());
    try expectText("x", @as(*fltk.Input, @alignCast(@fieldParentPtr("widget", o.part(2, 1).?))).text());

    // A row may go away in its own callback.
    try o.click(&s, o.part(1, 5).?);
    try expectEqual(count + 1, o.list.items.len);
    try expect(o.part(1, 2) == null and o.part(2, 2) != null);
    try expect(!o.part(2, 2).?.flags.state and o.part(3, 2).?.flags.state);
    // With the focus in it, and by the program.
    try expect(o.part(0, 2).?.takeFocus());
    const row = t.placeOf(app.focus().?).?.row;
    _ = o.list.orderedRemove(row);
    try t.rowsRemoved(row, 1);
    try app.check();
    try expect(app.focus() == &t.group.widget);

    // The click ends editing, which sorts the rows. It is for the row that is there after that.
    o.replaces = true;
    try expect(try t.startEdit(0, 0));
    try app.check();
    try press(&s, window, @fromBackingInt('z'), "z");
    const place = o.part(2, 2).?.rect;
    const place_row = t.placeOf(o.part(2, 2).?).?.row;
    // It is not the same as the row that is there before.
    o.list.items[count - 1 - place_row].is_paid = !o.list.items[place_row].is_paid;
    const paid = o.list.items[count - 1 - place_row].is_paid;
    try s.headless.click(window, 10 + place.x + 6, 10 + place.y + 10);
    try app.check();
    o.replaces = false;
    try expectEqual('z', o.list.items[count - 1].name);
    try expectEqual(!paid, o.list.items[place_row].is_paid);

    // The focus does not stay in a row out of sight when a button is clicked elsewhere, and what
    // was typed there is kept.
    const left = t.widgetAt(1, 1).?;
    const left_number = o.list.items[1].number;
    try expect(left.takeFocus());
    try press(&s, window, @fromBackingInt('q'), "q");
    try wheel(&s, window, 50, 50, 30);
    try app.check();
    try expect(app.focus() == left);
    const seen = for (t.pool.items) |p| {
        if (p.column == 2 and p.widget.visible() and t.area.view.y + 2 < p.widget.rect.y) break p.widget;
    } else unreachable;
    const seen_row = t.placeOf(seen).?.row;
    const was_paid = o.list.items[seen_row].is_paid;
    try o.click(&s, seen);
    try expect(app.focus() == &t.group.widget);
    for (o.list.items) |order| if (order.number == left_number) try expectEqual('q', order.text);
    try press(&s, window, @fromBackingInt(' '), " ");
    try expect(app.focus() == seen);
    try expectEqual(was_paid, o.list.items[seen_row].is_paid);
    try press(&s, window, .home, "");
    app.setFocus(&t.group.widget);
    try app.check();
    // Text can be dropped there.
    const target = t.widgetAt(1, 1).?;
    try expect(app.dragOver(window, 10 + target.rect.x + 5, 10 + target.rect.y + 5, .text));
    app.dragLeave();
    // Drawing one of them looks like drawing all, also in a selected row.
    _ = t.selectOnly(1);
    try app.check();
    for (1..6) |column| {
        const w = t.widgetAt(1, column) orelse continue;
        w.redraw();
        try app.check();
    }
    const before = try testing.allocator.dupe(u32, window.surface.pixels);
    defer testing.allocator.free(before);
    const changing = t.widgetAt(1, 2).?;
    try expect(changing.setState(!changing.flags.state));
    try app.check();
    const alone = try testing.allocator.dupe(u32, window.surface.pixels);
    defer testing.allocator.free(alone);
    try expect(!std.mem.eql(u32, before, alone));
    window.widget().redraw();
    try app.check();
    try testing.expectEqualSlices(u32, alone, window.surface.pixels);
    // The program changes a row that is in sight.
    o.list.items[1].is_paid = !changing.flags.state;
    try t.rowsChanged();
    try app.check();
    try expectEqual(o.list.items[1].is_paid, t.widgetAt(1, 2).?.flags.state);
    // The text for copying comes from the source.
    const copied = try t.selectedText(testing.allocator);
    defer testing.allocator.free(copied);
    try expectText(if (o.list.items[1].is_paid) "n\t-\tpaid\t-\t-\t-\n" else "n\t-\topen\t-\t-\t-\n", copied);

    // Many selected rows stay so when a widget is used.
    t.multiple = true;
    try t.rowsChanged();
    _ = t.setSelected(4, true);
    try app.check();
    try o.click(&s, t.widgetAt(2, 2).?);
    try expect(t.isSelected(4) and !t.isSelected(2) and t.current.? == 2);

    // A theme with larger text makes the rows higher, and back.
    const old_size = fltk.Style.default.label_size;
    fltk.Style.default.label_size = 30;
    app.restyle();
    defer fltk.Style.default.label_size = old_size;
    try app.check();
    try expect(high * count < t.area.content.h);
    fltk.Style.default.label_size = old_size;
    app.restyle();
    try app.check();
    try expectEqual(high * count, t.area.content.h);

    // Other columns, from the callback of a widget in the old ones, and no rows, and no source.
    const Change = struct {
        fn columns(_: *fltk.Widget, data: ?*anyopaque) void {
            const table: *fltk.Table = @ptrCast(@alignCast(data.?));
            table.setColumns(Orders.columns[0..3]) catch unreachable;
        }
    };
    const last = t.widgetAt(0, 3).?;
    last.setCallback(Change.columns, t);
    try expect(last.takeFocus());
    last.doCallback();
    try expect(t.placeOf(last) == null and app.focus() == &t.group.widget);
    // It still calls back, so it is only destroyed after that.
    try expect(std.mem.indexOfScalar(*fltk.Widget, t.retired.items, last) != null);
    try app.check();
    try expect(t.widgetAt(0, 2) != null and t.pool.items.len <= 2 * (shown + 1));
    try expect(t.widgetAt(0, 2).?.takeFocus());
    o.list.clearRetainingCapacity();
    try t.rowsChanged();
    try app.check();
    try expect(app.focus() == &t.group.widget);
    try t.setSource(null);
    try app.check();
    try expectEqual(0, t.pool.items.len + t.retired.items.len);
}

/// Rows with a name and a number, and a third column that only the source can compare.
const SortTable = struct {
    const Row = struct { name: []const u8, amount: []const u8, rank: u8 };

    list: std.ArrayList(Row) = .empty,
    has_heights: bool = false,
    edited: ?usize = null,

    fn from(context: *anyopaque) *SortTable {
        return @ptrCast(@alignCast(context));
    }
    fn rows(context: *anyopaque) usize {
        return from(context).list.items.len;
    }
    fn cell(context: *anyopaque, row: usize, column: usize) error{OutOfMemory}!fltk.Table.Cell {
        const r = from(context).list.items[row];
        return switch (column) {
            0 => .{ .text = r.name },
            1 => .{ .text = r.amount },
            else => .{ .text = "?" },
        };
    }
    fn height(_: *anyopaque, row: usize) i32 {
        // The third one is hidden.
        return if (row == 2) 0 else 10 + 5 * @as(i32, @intCast(row));
    }
    fn compare(context: *anyopaque, a: usize, b: usize, _: usize) std.math.Order {
        const list = from(context).list.items;
        return std.math.order(list[a].rank, list[b].rank);
    }
    fn edit(context: *anyopaque, row: usize, _: usize, _: []const u8) error{OutOfMemory}!bool {
        from(context).edited = row;
        return true;
    }
    fn shown(t: *const fltk.Table, wanted: []const usize) !void {
        try expectEqual(wanted.len, t.count);
        for (wanted, 0..) |row, place| {
            errdefer std.debug.print("place {d}\n", .{place});
            try expectEqual(row, t.rowAt(place));
            try expectEqual(place, t.placeOfRow(row));
        }
    }
    const even: fltk.Table.Source.VTable = .{ .rows = rows, .cell = cell, .compare = compare, .edit = edit };
    const uneven: fltk.Table.Source.VTable = .{ .rows = rows, .cell = cell, .compare = compare, .edit = edit, .height = height };
};

test "a table that sorts its rows" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(320, 240, "test");
    defer window.destroy();
    var m: SortTable = .{};
    defer m.list.deinit(testing.allocator);
    try m.list.appendSlice(testing.allocator, &.{
        .{ .name = "b", .amount = "12 km", .rank = 2 },
        .{ .name = "a10", .amount = "none", .rank = 1 },
        .{ .name = "", .amount = "\u{2212}3.5 km", .rank = 2 },
        .{ .name = "A2", .amount = "12", .rank = 0 },
        .{ .name = "c", .amount = "$ 1.25", .rank = 9 },
    });
    const t: *fltk.Table = try .create(&window.group, .init(0, 0, 300, 200), "");
    try t.setColumns(&.{
        .{ .label = "Name", .width = 90, .sort = .text, .editable = true },
        .{ .label = "Amount", .width = 90, .sort = .number },
        .{ .label = "Rank", .width = 50, .sort = .compare },
        .{ .label = "Not", .width = 40 },
    });
    t.row_height = 20;
    t.multiple = true;
    try t.setSource(.{ .context = &m, .vtable = &SortTable.even });
    t.group.widget.setCallback(countCall, null);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    try SortTable.shown(t, &.{ 0, 1, 2, 3, 4 });
    const x = t.area.view.x;
    const top = t.area.view.y;
    const head = t.heads.strip.y + 5;

    // Empty ones and those without a number are always at the end.
    calls = 0;
    try single(&s, window, x + 20, head, .{});
    try app.check();
    try expectEqual(1, calls);
    try expect(t.reason == .column);
    try SortTable.shown(t, &.{ 3, 1, 0, 4, 2 });
    try single(&s, window, x + 20, head, .{});
    try app.check();
    try SortTable.shown(t, &.{ 4, 0, 1, 3, 2 });
    try single(&s, window, x + 100, head, .{});
    try app.check();
    // Equal ones stay as they were, also the other way round.
    try SortTable.shown(t, &.{ 2, 4, 0, 3, 1 });
    try single(&s, window, x + 100, head, .{});
    try app.check();
    try SortTable.shown(t, &.{ 0, 3, 4, 2, 1 });
    // One that does not sort changes nothing.
    try single(&s, window, x + 250, head, .{});
    try app.check();
    try expectEqual(fltk.Table.Sorted{ .column = 1, .descending = true }, t.sorted.?);
    t.setSorted(.{ .column = 2 });
    try app.check();
    try SortTable.shown(t, &.{ 3, 1, 0, 2, 4 });

    // Clicks and keys go by what is seen, and tell the numbers of the source.
    try single(&s, window, x + 5, top + 30, .{});
    try expectEqual(1, t.current.?);
    try single(&s, window, x + 5, top + 70, .{ .shift = true });
    var buffer: [8]usize = undefined;
    try testing.expectEqualSlices(usize, &.{ 0, 1, 2 }, rowsSelected(t, &buffer));
    // Copied as they are shown.
    const text = try t.selectedText(testing.allocator);
    defer testing.allocator.free(text);
    try expectText("a10\tnone\t?\t?\nb\t12 km\t?\t?\n\t\u{2212}3.5 km\t?\t?\n", text);
    try press(&s, window, .down, "");
    try expectEqual(4, t.current.?);
    try press(&s, window, .home, "");
    try expectEqual(3, t.current.?);
    try hold(&s, window, .char('a'), .{ .ctrl = true });
    try expectEqual(5, rowsSelected(t, &buffer).len);

    // The selected ones stay so in another order.
    _ = t.selectOnly(4);
    t.setSorted(.{ .column = 0, .descending = true });
    try app.check();
    try SortTable.shown(t, &.{ 4, 0, 1, 3, 2 });
    try expect(t.isSelected(4) and t.current.? == 4);
    try expectEqual(1, rowsSelected(t, &buffer).len);

    // Editing, and going on to the row that is seen below.
    try expect(try t.startEdit(0, 0));
    try app.check();
    try expectEqual(top + 20, t.editor.?.widget.rect.y);
    try press(&s, window, @fromBackingInt('z'), "z");
    try press(&s, window, .down, "");
    try expectEqual(0, m.edited.?);
    try expectEqual(fltk.Table.Place{ .row = 1, .column = 0 }, t.editing.?);
    try press(&s, window, .tab, "");
    try expectEqual(fltk.Table.Place{ .row = 3, .column = 0 }, t.editing.?);
    try press(&s, window, .escape, "");

    // Changes are only sorted in when the program says so.
    m.list.items[0].name = "zebra";
    try app.check();
    try SortTable.shown(t, &.{ 4, 0, 1, 3, 2 });
    try t.rowsChanged();
    try app.check();
    try SortTable.shown(t, &.{ 0, 4, 1, 3, 2 });
    try m.list.insert(testing.allocator, 1, .{ .name = "k", .amount = "", .rank = 5 });
    try t.rowsInserted(1, 1);
    try app.check();
    try SortTable.shown(t, &.{ 0, 1, 5, 2, 4, 3 });
    // The focus stays near to where the removed row was seen.
    _ = t.selectOnly(5);
    _ = m.list.orderedRemove(5);
    try t.rowsRemoved(5, 1);
    try app.check();
    try SortTable.shown(t, &.{ 0, 1, 2, 4, 3 });
    try expectEqual(2, t.current.?);
    _ = t.selectOnly(3);
    _ = m.list.orderedRemove(3);
    try t.rowsRemoved(3, 1);
    try app.check();
    try expectEqual(3, t.current.?);

    // Rows of different heights, one of them hidden.
    try t.setSource(.{ .context = &m, .vtable = &SortTable.uneven });
    try app.check();
    try SortTable.shown(t, &.{ 0, 1, 2, 3 });
    t.setSorted(.{ .column = 0 });
    try app.check();
    try SortTable.shown(t, &.{ 3, 2, 1, 0 });
    try single(&s, window, x + 5, top + 26, .{});
    try expectEqual(1, t.current.?);
    try single(&s, window, x + 5, top + 24, .{});
    try expectEqual(3, t.current.?);
    try press(&s, window, .end, "");
    try expectEqual(0, t.current.?);
    // And back to the order of the source, or no rows at all.
    t.setSorted(null);
    try app.check();
    try SortTable.shown(t, &.{ 0, 1, 2, 3 });
    t.setSorted(.{ .column = 1 });
    m.list.clearRetainingCapacity();
    try t.rowsChanged();
    try app.check();
    try expectEqual(0, t.count);
}

test "widgets in the cells of a sorted table" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(440, 220, "test");
    defer window.destroy();
    var o: Orders = .{};
    defer o.list.deinit(testing.allocator);
    try o.start(&window.group, .init(10, 10, 420, 200), 50);
    const t = o.table;
    for (0..50) |i| o.list.items[i].name = @intCast('A' + i);
    var columns = Orders.columns;
    columns[0].sort = .text;
    try t.setColumns(&columns);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    const field = o.part(1, 1).?;
    try expect(field.takeFocus());
    try press(&s, window, @fromBackingInt('x'), "x");
    t.setSorted(.{ .column = 0, .descending = true });
    try app.check();
    // It went along with its row, which is out of sight now.
    try expectEqual(1, t.placeOf(field).?.row);
    try expect(app.focus() == field and field.rect.bottom() <= 0);
    app.setFocus(&t.group.widget);
    try expectEqual('x', o.list.items[1].text);
    const first = t.rowAt(0);
    try expect(first != 0);
    try o.click(&s, t.widgetAt(first, 2).?);
    try expect(o.list.items[first].is_paid);
    try expectEqual(first, t.current.?);
}

test "a picture that moves" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "test");
    defer window.destroy();
    const p: *fltk.Picture = try .create(&window.group, .init(10, 10, 60, 40));
    const w = &p.widget;
    w.setCallback(countCall, null);
    const Do = struct {
        /// As when the time is over.
        fn tick(picture: *fltk.Picture) !void {
            picture.widget.removeTimeout();
            _ = picture.widget.handle(.timeout);
            try app.check();
        }
        fn index(picture: *fltk.Picture) usize {
            return picture.moving.content.moving.frames.index;
        }
    };
    try expectEqual(fltk.Widget.Size{ .w = 0, .h = 0 }, try w.measure());
    try p.setBytes(@embedFile("testdata/moving.gif"));
    try expectEqual(fltk.Widget.Size{ .w = 24, .h = 16 }, try w.measure());
    try expect(!p.is_waiting);
    calls = 0;
    try window.show();
    try app.check();
    // In the middle, in its own size.
    const row = window.surface.width;
    try expectEqual(0xdc1e1e, window.surface.pixels[22 * row + 28] & 0xffffff);
    try expectEqual(window.surface.pixels[21 * row + 28], window.surface.pixels[22 * row + 27]);
    try expect(p.is_waiting);
    // By itself, after about 50 ms.
    const start = app.now();
    while (Do.index(p) == 0) try app.wait(null);
    try expect(40 * std.time.ns_per_ms < app.now() - start);
    try expectEqual(1, Do.index(p));
    // Drawing it again does not make it wait longer.
    const due = p.moving.due.?;
    w.redraw();
    try app.check();
    if (Do.index(p) == 1 and p.is_waiting) try expectEqual(due, p.moving.due.?);

    // Nothing happens while it is hidden, or if it is outside of what is seen.
    try app.check();
    w.hide();
    try Do.tick(p);
    try expect(!p.is_waiting);
    const hidden_at = Do.index(p);
    w.show();
    try app.check();
    try expect(p.is_waiting and Do.index(p) == hidden_at);
    w.resize(.init(10, 500, 60, 40));
    w.redraw();
    try app.check();
    try Do.tick(p);
    try expect(!p.is_waiting);
    w.resize(.init(10, 10, 60, 40));
    w.redraw();
    try app.check();
    try expect(p.is_waiting);

    // It stays while it is paused, but can go by hand.
    p.pause();
    try app.check();
    const paused_at = Do.index(p);
    try Do.tick(p);
    try expect(Do.index(p) == paused_at and !p.is_waiting);
    try expect(try p.step());
    try app.check();
    try expect(Do.index(p) == paused_at + 1 and !p.is_waiting);
    try p.restart();
    try p.play();
    try app.check();
    // Three times, as the file says. The last frame stays.
    for (0..2) |_| {
        for (0..6) |i| {
            try expectEqual(i, Do.index(p));
            try Do.tick(p);
        }
    }
    for (0..6) |_| try Do.tick(p);
    try expectEqual(1, calls);
    try expect(p.moving.isAtEnd() and Do.index(p) == 5 and !p.is_waiting);
    w.redraw();
    try app.check();
    try expect(!p.is_waiting);
    // Again from the start.
    try p.play();
    try app.check();
    try expect(Do.index(p) == 0 and p.is_waiting);
    p.moving.repeats = .{ .times = 0 };
    for (0..6) |_| try Do.tick(p);
    try expect(p.moving.isAtEnd() and calls == 2);
    p.moving.repeats = .forever;
    try p.play();
    try app.check();
    for (0..6) |_| try Do.tick(p);
    try expect(!p.moving.isAtEnd() and p.is_waiting);

    // What is behind it is seen where a frame leaves it free, and no old frame.
    const moved = try testing.allocator.dupe(u32, window.surface.pixels);
    defer testing.allocator.free(moved);
    window.widget().redraw();
    try app.check();
    try testing.expectEqualSlices(u32, moved, window.surface.pixels);

    // A bad file changes nothing. One with a single frame does not move, and other files work, too.
    try testing.expectError(error.UnknownFormat, p.setBytes("nothing"));
    try testing.expectError(error.InvalidGif, p.setBytes("GIF89a"));
    try expectEqual(24, p.image().?.width);
    for ([_][]const u8{ @embedFile("testdata/plain.gif"), @embedFile("testdata/plain.png") }) |bytes| {
        try p.setBytes(bytes);
        try app.check();
        try expect(p.moving.content == .still and !p.is_waiting);
        try expect(!try p.step());
    }
    try p.setBytes(@embedFile("testdata/moving.gif"));
    try app.check();
    p.clear();
    try app.check();
    try expect(p.image() == null and !p.is_waiting);
    // It may be destroyed while it waits.
    try p.setBytes(@embedFile("testdata/moving.gif"));
    try app.check();
    try expect(p.is_waiting);
    w.destroy();
    try app.check();
}

test "pictures that move in a page and in a preview" {
    const io = testing.io;
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "moving.gif", .data = @embedFile("testdata/moving.gif") });
    try tmp.dir.writeFile(io, .{ .sub_path = "plain.png", .data = @embedFile("testdata/plain.png") });
    // The last one is far below.
    try tmp.dir.writeFile(io, .{
        .sub_path = "page.html",
        .data = "<body bgcolor=#ffeecc>Some text <img src=moving.gif> and <i>jfjf</i> <img src=plain.png><br>jgjg <img src=moving.gif> more<br>" ++
            "x<br><br><br><br><br><br><br><br><br><br><br><br><br><br><br><br><br><br><br><br><br><img src=moving.gif>",
    });
    const root = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(root);
    const window, const v = try helpWindow(&s, 300, 200);
    defer window.destroy();
    const page = try std.fs.path.join(testing.allocator, &.{ root, "page.html" });
    defer testing.allocator.free(page);
    try v.load(page);
    try app.check();
    try expectEqual(4, v.pictures.len);
    const Do = struct {
        fn index(view: *fltk.HelpView, i: usize) usize {
            return view.pictures[i].moving.content.moving.frames.index;
        }
        /// As when the time is over for these.
        fn tick(view: *fltk.HelpView, which: []const usize) !void {
            const now = app.now();
            for (view.pictures) |*p| if (p.moving.due) |*due| {
                due.* = now + std.time.ns_per_s;
            };
            for (which) |i| view.pictures[i].moving.due = now;
            _ = view.group.widget.handle(.timeout);
            try app.check();
        }
    };
    try expect(v.pictures[0].place != null and v.pictures[2].place != null and v.pictures[3].place == null);
    try expect(v.pictures[1].moving.content == .still);
    // By themselves.
    while (Do.index(v, 0) == 0) try app.wait(null);
    // Each has its own time.
    try v.pictures[0].moving.restart();
    try v.pictures[2].moving.restart();
    v.group.widget.redraw();
    try app.check();
    try Do.tick(v, &.{0});
    try expect(Do.index(v, 0) == 1 and Do.index(v, 2) == 0);
    for (0..4) |i| {
        try Do.tick(v, if (i % 2 == 0) &.{ 0, 2 } else &.{2});
        // Drawing only these looks like drawing all.
        const alone = try testing.allocator.dupe(u32, window.surface.pixels);
        defer testing.allocator.free(alone);
        window.widget().redraw();
        try app.check();
        try testing.expectEqualSlices(u32, alone, window.surface.pixels);
    }
    try expect(Do.index(v, 0) == 3 and Do.index(v, 2) == 4);
    // The one that cannot be seen waits until then, and then the others do.
    try expect(Do.index(v, 3) == 0 and v.pictures[3].moving.due == null);
    try press(&s, window, .end, "");
    try app.check();
    try expect(v.pictures[3].moving.due != null and v.pictures[0].place == null);
    try Do.tick(v, &.{ 0, 3 });
    try expect(Do.index(v, 0) == 3 and Do.index(v, 3) == 1);
    // Another page forgets about it.
    try v.setText("text");
    try app.check();
    try expectEqual(0, v.pictures.len);
    _ = v.group.widget.handle(.timeout);

    const p: *fltk.FilePreview = try .create(&window.group, .init(0, 0, 150, 150));
    const picture = try std.fs.path.join(testing.allocator, &.{ root, "moving.gif" });
    defer testing.allocator.free(picture);
    try p.setFile(picture);
    try app.check();
    try expect(p.is_waiting);
    while (p.picture.content.moving.frames.index == 0) try app.wait(null);
    try p.setFile(page);
    try expect(!p.is_waiting and p.picture.image() == null);
    try app.check();
    try p.setFile(picture);
    try app.check();
    p.widget.destroy();
    try app.check();
}

/// Rows with a field whose size the program knows.
const Notes = struct {
    stamp: *fltk.Widget,
    heights: [40]i32,

    fn from(context: *anyopaque) *Notes {
        return @ptrCast(@alignCast(context));
    }
    fn children(context: *anyopaque, path: []const u32) ?usize {
        return if (path.len == 0) from(context).heights.len else null;
    }
    fn get(context: *anyopaque, _: []const u32) error{OutOfMemory}!*fltk.Widget {
        return from(context).stamp;
    }
    fn create(_: *anyopaque, g: *fltk.Group) error{OutOfMemory}!*fltk.Widget {
        return &(try fltk.Input.create(g, .{}, "")).widget;
    }
    fn fill(_: *anyopaque, path: []const u32, w: *fltk.Widget) error{OutOfMemory}!void {
        var buffer: [10]u8 = undefined;
        const text = std.fmt.bufPrint(&buffer, "{d}", .{path[0]}) catch unreachable;
        const input: *fltk.Input = @alignCast(@fieldParentPtr("widget", w));
        if (!std.mem.eql(u8, text, input.text())) try input.setText(text);
    }
    fn height(context: *anyopaque, path: []const u32) i32 {
        return from(context).heights[path[0]];
    }
};

test "rows of a browser with widgets of different heights" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 200, "test");
    defer window.destroy();
    const stamp: *fltk.Item = try .create(&window.group, "row", null);
    defer stamp.widget.destroy();
    window.group.remove(&stamp.widget);
    var notes: Notes = .{ .stamp = &stamp.widget, .heights = undefined };
    var sum: i32 = 0;
    for (&notes.heights, 0..) |*h, i| {
        // The third one is hidden.
        h.* = if (i == 2) 0 else 20 + 10 * @as(i32, @intCast(i % 4));
        sum += h.*;
    }
    const b: *fltk.Browser = try .create(&window.group, .init(0, 0, 200, 200), "");
    b.source = .{ .context = &notes, .flat = true, .vtable = &.{
        .children = Notes.children,
        .item = Notes.get,
        .widgets = &.{ .create = Notes.create, .fill = Notes.fill, .height = Notes.height },
    } };
    // This is for rows without widgets.
    b.row_height = 16;
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    try expectEqual(sum, b.extent.h);
    const Check = struct {
        fn places(browser: *fltk.Browser, model: *const Notes) !void {
            var seen: usize = 0;
            for (browser.items.children.items) |w| {
                if (!w.visible() or w.rect.bottom() <= 0) continue;
                const row = browser.find(w).?.path()[0];
                var y: i32 = browser.area.view.y - browser.area.y;
                for (model.heights[0..row]) |h| y += h;
                try expectEqual(y, w.rect.y);
                try expectEqual(model.heights[row], w.rect.h);
                seen += 1;
            }
            try expect(4 <= seen);
        }
    };
    try Check.places(b, &notes);
    try single(&s, window, 50, b.area.view.y + 25, .{});
    try expectEqual(1, b.current.?.path()[0]);
    // Over the hidden one.
    try press(&s, window, .down, "");
    try expectEqual(3, b.current.?.path()[0]);
    try wheel(&s, window, 50, 50, 7);
    try app.check();
    try Check.places(b, &notes);
    // A field that has the focus uses these keys itself.
    app.setFocus(&b.group.widget);
    try press(&s, window, .end, "");
    try app.check();
    try expectEqual(39, b.current.?.path()[0]);
    try expectEqual(sum - b.area.view.h, b.area.y);
    try Check.places(b, &notes);
    // One becomes higher.
    app.setFocus(&b.group.widget);
    try press(&s, window, .home, "");
    notes.heights[0] = 77;
    b.rowsChanged();
    try app.check();
    try expectEqual(sum + 57, b.extent.h);
    try Check.places(b, &notes);
}

/// Fields with as many lines as the number of their row says.
const Lines = struct {
    lines: [60]u16,
    /// Of the table.
    count: usize = 60,
    stamp: *fltk.Widget = undefined,
    is_open: bool = true,
    filled: usize = 0,
    others_filled: usize = 0,

    fn from(context: *anyopaque) *Lines {
        return @ptrCast(@alignCast(context));
    }
    fn start() Lines {
        var l: Lines = .{ .lines = undefined };
        for (&l.lines, 0..) |*n, i| n.* = @intCast(1 + i % 5);
        return l;
    }
    fn heightOf(l: *const Lines, row: usize, least: i32) !i32 {
        const window: *fltk.Window = try .create(10, 10, "");
        defer window.destroy();
        const i: *fltk.Input = try .create(&window.group, .{}, "");
        i.rows = l.lines[row];
        return @max(least, (try i.widget.measure()).h);
    }
    fn fillInput(l: *Lines, row: usize, w: *fltk.Widget) void {
        l.filled += 1;
        const i: *fltk.Input = @alignCast(@fieldParentPtr("widget", w));
        i.rows = l.lines[row];
    }

    // In a browser there is a row 0 with rows 0 to 9 in it, and then the others.
    fn index(path: []const u32) usize {
        return if (path.len == 2) path[1] else 9 + path[0];
    }
    fn children(_: *anyopaque, path: []const u32) ?usize {
        return if (path.len == 0) 51 else if (path.len == 1 and path[0] == 0) 10 else null;
    }
    fn item(context: *anyopaque, path: []const u32) error{OutOfMemory}!*fltk.Widget {
        const l = from(context);
        l.stamp.flags.state = path.len == 1 and path[0] == 0 and l.is_open;
        return l.stamp;
    }
    fn flagsChanged(context: *anyopaque, path: []const u32, w: *fltk.Widget) void {
        if (path.len == 1 and path[0] == 0) from(context).is_open = w.flags.state;
    }
    fn has(_: *anyopaque, path: []const u32) bool {
        return path.len == 2 or path[0] != 0;
    }
    fn create(_: *anyopaque, g: *fltk.Group) error{OutOfMemory}!*fltk.Widget {
        return &(try fltk.Input.create(g, .{}, "")).widget;
    }
    fn fill(context: *anyopaque, path: []const u32, w: *fltk.Widget) error{OutOfMemory}!void {
        // The same one is used for all rows, and this may do that, too.
        _ = try item(context, &.{5});
        from(context).fillInput(index(path), w);
    }

    fn rows(context: *anyopaque) usize {
        return from(context).count;
    }
    fn cell(context: *anyopaque, row: usize, _: usize) error{OutOfMemory}!fltk.Table.Cell {
        return .{ .text = if (from(context).lines[row] == 1) "a" else "b" };
    }
    fn hasCell(context: *anyopaque, row: usize, column: usize) bool {
        return column != 2 or from(context).lines[row] == 2;
    }
    fn createCell(_: *anyopaque, g: *fltk.Group, _: usize) error{OutOfMemory}!*fltk.Widget {
        return &(try fltk.Input.create(g, .{}, "")).widget;
    }
    fn fillCell(context: *anyopaque, row: usize, column: usize, w: *fltk.Widget) error{OutOfMemory}!void {
        const l = from(context);
        if (column == 1) return l.fillInput(row, w);
        l.others_filled += 1;
        const i: *fltk.Input = @alignCast(@fieldParentPtr("widget", w));
        i.rows = 3;
    }
};

fn rowWidget(b: *fltk.Browser, path: []const u32) ?*fltk.Widget {
    for (b.items.children.items) |w| if (w.visible()) if (b.find(w)) |m| if (std.mem.eql(u32, m.path(), path)) return w;
    return null;
}

fn setRows(w: *fltk.Widget, n: u16) void {
    const i: *fltk.Input = @alignCast(@fieldParentPtr("widget", w));
    i.rows = n;
    w.relayout();
}

test "rows of a browser that are as high as their widgets" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 200, "test");
    defer window.destroy();
    const stamp: *fltk.Item = try .create(&window.group, "row", null);
    defer stamp.widget.destroy();
    window.group.remove(&stamp.widget);
    var l: Lines = .start();
    l.stamp = &stamp.widget;
    const b: *fltk.Browser = try .create(&window.group, .init(0, 0, 200, 200), "");
    b.source = .{ .context = &l, .vtable = &.{
        .children = Lines.children,
        .item = Lines.item,
        .flagsChanged = Lines.flagsChanged,
        .widgets = &.{ .create = Lines.create, .fill = Lines.fill, .has = Lines.has, .measures_each = true },
    } };
    b.row_height = 30;
    try window.show();
    try app.check();
    var sum: i32 = 30;
    for (0..60) |i| sum += try l.heightOf(i, 30);
    try expectEqual(sum, b.extent.h);
    // One for each row, and those in sight for a second time at most.
    try expect(60 <= l.filled and l.filled < 75);
    try expect(b.pool.items.len < 10);
    var seen: usize = 0;
    var y = b.area.view.y + 30;
    for (0..10) |i| {
        const h = try l.heightOf(i, 30);
        const p = rowWidget(b, &.{ 0, @intCast(i) }) orelse break;
        try expectEqual(y, p.rect.y);
        try expectEqual(h, p.rect.h);
        y += h;
        seen += 1;
    }
    try expect(3 <= seen);

    // Scrolling fills only what comes into sight.
    l.filled = 0;
    try wheel(&s, window, 50, 50, 3);
    try app.check();
    try expect(l.filled < 10);
    try expectEqual(sum, b.extent.h);
    try wheel(&s, window, 50, 50, -50);
    try app.check();

    // A widget changes while it is there.
    const before = try l.heightOf(1, 30);
    setRows(rowWidget(b, &.{ 0, 1 }).?, 9);
    l.filled = 0;
    try app.check();
    l.lines[1] = 9;
    sum += try l.heightOf(1, 30) - before;
    try expectEqual(sum, b.extent.h);
    try expectEqual(try l.heightOf(1, 30), rowWidget(b, &.{ 0, 1 }).?.rect.h);
    try expect(l.filled < 10);

    // It goes on to other rows, and comes back as the source says.
    setRows(rowWidget(b, &.{ 0, 1 }).?, 4);
    try app.check();
    try expectEqual(sum - try l.heightOf(1, 30) + try l.heightOf(3, 30), b.extent.h);
    b.area.scrollTo(0, 900);
    b.group.widget.relayout();
    try app.check();
    try expectEqual(null, rowWidget(b, &.{ 0, 1 }));
    b.area.scrollTo(0, 0);
    b.group.widget.relayout();
    try app.check();
    try expectEqual(sum, b.extent.h);
    try expectEqual(try l.heightOf(1, 30), rowWidget(b, &.{ 0, 1 }).?.rect.h);

    // Closing asks nothing again, and opening does not either.
    var inside: i32 = 0;
    for (0..10) |i| inside += try l.heightOf(i, 30);
    l.filled = 0;
    try expect(try b.setOpen(.init(&.{0}), false));
    try app.check();
    try expectEqual(sum - inside, b.extent.h);
    try expect(try b.setOpen(.init(&.{0}), true));
    try app.check();
    try expectEqual(sum, b.extent.h);
    try expect(l.filled < 25);

    // Another number of lines, and another size of the letters.
    l.lines[50] = 7;
    b.rowsChanged();
    try app.check();
    sum = 30;
    for (0..60) |i| sum += try l.heightOf(i, 30);
    try expectEqual(sum, b.extent.h);
    const old = fltk.Input.default_style;
    defer fltk.Input.default_style = old;
    fltk.Input.default_style.text_size = 24;
    app.restyle();
    try app.check();
    var larger: i32 = 30;
    for (0..60) |i| larger += try l.heightOf(i, 30);
    try expect(sum < larger);
    try expectEqual(larger, b.extent.h);
}

test "rows of a table that are as high as their widgets" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 200, "test");
    defer window.destroy();
    var l: Lines = .start();
    const t: *fltk.Table = try .create(&window.group, .init(0, 0, 300, 200), "");
    try t.setColumns(&.{ .{ .label = "Name", .width = 60, .sort = .text }, .{ .label = "Lines", .width = 100, .widgets = true }, .{ .label = "Some", .width = 100, .widgets = true } });
    try t.setSource(.{ .context = &l, .vtable = &.{
        .rows = Lines.rows,
        .cell = Lines.cell,
        .widgets = &.{ .create = Lines.createCell, .fill = Lines.fillCell, .has = Lines.hasCell, .measures_each = true },
    } });
    try window.show();
    try app.check();
    const Check = struct {
        fn all(table: *fltk.Table, lines: *Lines) !void {
            var three: Lines = .start();
            three.lines[0] = 3;
            const any = table.row_height orelse 0;
            const least = try three.heightOf(0, any);
            var y: i32 = 0;
            var seen: usize = 0;
            for (0..lines.count) |place| {
                const row = table.rowAt(place);
                const h = try lines.heightOf(row, if (lines.lines[row] == 2) least else any);
                if (table.widgetAt(row, 1)) |w| if (w.visible() and 0 < w.rect.bottom()) {
                    try expectEqual(table.area.view.y + y - table.area.y, w.rect.y);
                    try expectEqual(h, w.rect.h);
                    seen += 1;
                };
                y += h;
            }
            try expectEqual(y, table.full_height);
            try expect(3 <= seen);
        }
    };
    try Check.all(t, &l);
    try expect(60 <= l.filled and l.filled < 75);
    l.filled = 0;
    try wheel(&s, window, 50, 100, 4);
    try app.check();
    try Check.all(t, &l);
    try expect(l.filled < 10);
    // Sorting asks nothing again but what comes into sight.
    l.filled = 0;
    t.setSorted(.{ .column = 0, .descending = true });
    try app.check();
    try Check.all(t, &l);
    // A widget changes while it is there.
    const row = t.rowAt(t.first_visible.?.indexes[0]);
    setRows(t.widgetAt(row, 1).?, 8);
    try app.check();
    l.lines[row] = 8;
    try Check.all(t, &l);
    // The rows after the one that is gone keep theirs.
    t.setSorted(null);
    std.mem.copyForwards(u16, l.lines[4..59], l.lines[5..60]);
    // Only what is in sight and what is new gets filled.
    t.area.scrollTo(0, 0);
    try app.check();
    l.filled = 0;
    l.count = 59;
    try t.rowsRemoved(4, 1);
    try app.check();
    try Check.all(t, &l);
    try expect(l.filled < 20);
    std.mem.copyBackwards(u16, l.lines[31..60], l.lines[30..59]);
    l.lines[30] = 6;
    l.count = 60;
    l.filled = 0;
    try t.rowsInserted(30, 1);
    try app.check();
    try Check.all(t, &l);
    try expect(l.filled < 20);
    // Out of sight.
    std.mem.copyForwards(u16, l.lines[41..59], l.lines[42..60]);
    l.count = 59;
    try t.rowsRemoved(41, 1);
    try app.check();
    try Check.all(t, &l);
    // This is the least that a row has.
    t.row_height = 40;
    try t.rowsChanged();
    try app.check();
    try Check.all(t, &l);
    t.row_height = null;
    try t.rowsChanged();
    try app.check();
    // It goes on to other rows, and comes back as the source says.
    setRows(t.widgetAt(1, 1).?, 12);
    try app.check();
    t.area.scrollTo(0, 900);
    t.group.widget.relayout();
    try app.check();
    try expectEqual(null, t.widgetAt(1, 1));
    t.area.scrollTo(0, 0);
    t.group.widget.relayout();
    try app.check();
    try Check.all(t, &l);
    // One with the focus is kept when it is out of sight, but the rest of its row is not filled each time.
    try expectEqual(2, l.lines[1]);
    try expect(t.widgetAt(1, 1).?.takeFocus());
    t.area.scrollTo(0, 900);
    t.group.widget.relayout();
    try app.check();
    try expect(t.widgetAt(1, 1) != null);
    try expectEqual(null, t.widgetAt(1, 2));
    l.others_filled = 0;
    for (0..5) |_| {
        t.group.widget.relayout();
        try app.check();
    }
    try expectEqual(0, l.others_filled);
    const old = fltk.Input.default_style;
    defer fltk.Input.default_style = old;
    fltk.Input.default_style.text_size = 24;
    app.restyle();
    try app.check();
    try Check.all(t, &l);
}

/// Rows with a button that shows and hides a text below it.
const Folds = struct {
    browser: *fltk.Browser = undefined,
    stamp: *fltk.Widget = undefined,
    is_open: [30]bool = @splat(false),

    fn from(context: ?*anyopaque) *Folds {
        return @ptrCast(@alignCast(context.?));
    }
    fn children(context: *anyopaque, path: []const u32) ?usize {
        return if (path.len == 0) from(context).is_open.len else null;
    }
    fn item(context: *anyopaque, _: []const u32) error{OutOfMemory}!*fltk.Widget {
        return from(context).stamp;
    }
    fn create(context: *anyopaque, g: *fltk.Group) error{OutOfMemory}!*fltk.Widget {
        const card: *fltk.Group = try .create(g, .{}, "");
        const fold: *fltk.Button = try .createCheck(card, .{}, "More");
        fold.widget.setCallback(turned, context);
        const text: *fltk.Input = try .create(card, .{}, "");
        text.rows = 4;
        try card.setLayout(layout.column(&.{ layout.fixed(fold), layout.fixed(text) }), .{});
        return &card.widget;
    }
    fn fill(context: *anyopaque, path: []const u32, w: *fltk.Widget) error{OutOfMemory}!void {
        const parts = w.asGroup().?.children.items;
        const on = from(context).is_open[path[0]];
        _ = parts[0].setState(on);
        if (on) parts[1].show() else parts[1].hide();
    }
    fn turned(w: *fltk.Widget, data: ?*anyopaque) void {
        const f = from(data);
        f.is_open[f.browser.find(w).?.path()[0]] = w.flags.state;
        const text = w.parent.?.children.items[1];
        // Nothing else is needed for the row to become higher.
        if (w.flags.state) text.show() else text.hide();
    }
};

test "a row becomes higher when a part of it is shown" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 200, "test");
    defer window.destroy();
    const stamp: *fltk.Item = try .create(&window.group, "row", null);
    defer stamp.widget.destroy();
    window.group.remove(&stamp.widget);
    var f: Folds = .{ .stamp = &stamp.widget };
    f.is_open[20] = true;
    f.browser = try .create(&window.group, .init(0, 0, 200, 200), "");
    const b = f.browser;
    b.source = .{ .context = &f, .flat = true, .vtable = &.{
        .children = Folds.children,
        .item = Folds.item,
        .widgets = &.{ .create = Folds.create, .fill = Folds.fill, .measures_each = true },
    } };
    try window.show();
    try app.check();
    const low = rowWidget(b, &.{0}).?.rect.h;
    const high = b.extent.h - 29 * low;
    try expect(low + 30 < high);
    const fold = rowWidget(b, &.{1}).?.asGroup().?.children.items[0];
    try single(&s, window, 12, low + 10, .{});
    try app.check();
    try expect(f.is_open[1]);
    try expect(fold.flags.state);
    try expectEqual(28 * low + 2 * high, b.extent.h);
    try expectEqual(high, rowWidget(b, &.{1}).?.rect.h);
    const third = rowWidget(b, &.{2}).?;
    try expectEqual(b.area.view.y + low + high, third.rect.y);
    try expectEqual(low, third.rect.h);
    try single(&s, window, 12, low + 10, .{});
    try app.check();
    try expectEqual(29 * low + high, b.extent.h);
    // The one far down is found where it is, and is as high as its widget.
    try b.reveal(.init(&.{20}));
    try app.check();
    const far = rowWidget(b, &.{20}).?;
    try expectEqual(high, far.rect.h);
    try expect(far.rect.bottom() <= b.area.view.bottom());
}

const moving_gif = @embedFile("testdata/moving.gif");

/// Those in which something will be drawn again by itself.
fn windowsWaiting() usize {
    var n: usize = 0;
    for (app.windows.items) |w| n += @intFromBool(w.wakes_at != null);
    return n;
}

test "a symbol that moves, wherever it is shown" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var symbol: fltk.ImageSymbol = try .initMoving(moving_gif);
    defer symbol.deinit(testing.allocator);
    const m = symbol.moving.?;
    m.repeats = .forever;
    const other: *fltk.Window = try .create(60, 40, "other");
    defer other.destroy();
    const far: *fltk.Button = try .create(&other.group, .init(4, 4, 40, 30), "");
    far.widget.image = &symbol.symbol;
    const window: *fltk.Window = try .create(200, 200, "test");
    defer window.destroy();
    const button: *fltk.Button = try .create(&window.group, .init(0, 0, 40, 30), "");
    button.widget.image = &symbol.symbol;
    const tiled: fltk.TiledImage = .init(&symbol.symbol);
    const box: *fltk.Widget = try .create(&window.group, .init(50, 50, 72, 48), "");
    try box.setStyle(.box, &tiled.symbol);
    const states: fltk.StateImage = .init(&symbol.symbol, &.{});
    const browser: *fltk.Browser = try .create(&window.group, .init(0, 110, 200, 80), "");
    (try browser.add("row")).image = &states.symbol;
    try expectEqual(0, windowsWaiting());
    try window.show();
    try other.show();
    try app.check();
    const Do = struct {
        fn next(moving: *fltk.MovingImage) !void {
            const old = moving.content.moving.frames.index;
            while (moving.content.moving.frames.index == old) try app.wait(null);
            // The other window may be drawn a moment later.
            try app.check();
        }
        /// Everything looks as if it was all drawn just now.
        fn compare(w: *fltk.Window, picture: *fltk.MovingImage) !void {
            const at = picture.content.moving.frames.index;
            const pixels = try testing.allocator.dupe(u32, w.surface.pixels);
            defer testing.allocator.free(pixels);
            w.widget().redraw();
            try w.flush();
            // Or else it was too slow for this.
            if (picture.content.moving.frames.index != at) return;
            try testing.expectEqualSlices(u32, pixels, w.surface.pixels);
        }
    };
    const start = app.now();
    try Do.next(m);
    try expect(40 * std.time.ns_per_ms < app.now() - start);
    for (0..7) |_| {
        try Do.next(m);
        try Do.compare(window, m);
        try Do.compare(other, m);
    }
    // One timeout for each window, though there are several places.
    try app.check();
    try expectEqual(2, windowsWaiting());
    // If one is drawn for another reason just when the time is over, all others still follow.
    while (!m.isDue()) {}
    const due_at = m.content.moving.frames.index;
    button.widget.redraw();
    try window.flush();
    try expect(m.content.moving.frames.index != due_at);
    try app.check();
    try Do.compare(window, m);
    try Do.compare(other, m);
    // Only what moves is drawn again.
    window.surface.pixels[199 * window.surface.width + 45] = 0x123456;
    try Do.next(m);
    try expectEqual(0x123456, window.surface.pixels[199 * window.surface.width + 45]);

    // Nothing happens where it cannot be seen.
    other.hide();
    box.hide();
    browser.group.widget.hide();
    button.widget.resize(.init(0, 500, 40, 30));
    try app.check();
    while (0 < windowsWaiting()) try app.wait(null);
    const stays = m.content.moving.frames.index;
    window.widget().redraw();
    try app.check();
    try expectEqual(0, windowsWaiting());
    try expectEqual(stays, m.content.moving.frames.index);
    button.widget.resize(.init(0, 0, 40, 30));
    window.widget().redraw();
    try app.check();
    try expectEqual(1, windowsWaiting());
    try Do.next(m);

    // One that is destroyed while it waits.
    const short: *fltk.Window = try .create(60, 40, "short");
    const third = fltk.Button.create(&short.group, .init(4, 4, 40, 30), "") catch |err| {
        short.destroy();
        return err;
    };
    third.widget.image = &symbol.symbol;
    short.show() catch |err| {
        short.destroy();
        return err;
    };
    try app.check();
    try expectEqual(2, windowsWaiting());
    short.destroy();
    for (0..3) |_| try Do.next(m);

    // At the end it stays there.
    m.repeats = .{ .times = 0 };
    try m.restart();
    while (!m.isAtEnd()) try app.wait(null);
    try app.check();
    while (0 < windowsWaiting()) try app.wait(null);
    try expectEqual(5, m.content.moving.frames.index);

    // On something that is no window it only shows the frame.
    m.repeats = .forever;
    try m.restart();
    var surface: fltk.Surface = .{};
    defer surface.deinit(testing.allocator);
    try surface.resize(testing.allocator, 30, 30);
    var c: fltk.Canvas = .init(testing.allocator, &surface, &app.fonts);
    defer c.deinit();
    try symbol.symbol.draw(&c, .init(0, 0, 30, 30));
    try expect(m.due == null);
    // The windows may be destroyed while they wait.
    window.widget().redraw();
    try app.check();
    try expectEqual(1, windowsWaiting());
}

test "a part of a window is drawn again later" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    for ([_]f32{ 1, 1.5, 2 }) |scale| {
        var surface: fltk.Surface = .{ .scale = scale };
        defer surface.deinit(testing.allocator);
        try surface.resize(testing.allocator, fltk.Surface.count(100, scale), fltk.Surface.count(100, scale));
        var c: fltk.Canvas = .init(testing.allocator, &surface, &app.fonts);
        defer c.deinit();
        var later: std.ArrayList(fltk.Canvas.Later) = .empty;
        defer later.deinit(testing.allocator);
        try c.drawAgain(.init(0, 0, 9, 9), 5);
        c.later = &later;
        try c.pushClip(.init(0, 0, 50, 50));
        c.translate(10, 20);
        try c.drawAgain(.init(2, 4, 100, 6), 5);
        try expectEqual(1, later.items.len);
        try expectEqual(fltk.Rectangle.init(12, 24, 38, 6), later.items[0].area);
        try c.drawAgain(.init(60, 0, 9, 9), 5);
        try c.drawAgain(.init(1, 10, 2, 2), 5);
        try c.drawAgain(.init(1, 10, 2, 2), 6);
        try expectEqual(2, later.items.len);
        try expectEqual(fltk.Rectangle.init(11, 24, 39, 8), later.items[0].area);
        try expectEqual(6, later.items[1].at);
    }
}

test "pictures by name" {
    const Shared = fltk.SharedImage;
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const plain = @embedFile("testdata/plain.png");
    try tmp.dir.writeFile(io, .{ .sub_path = "a.png", .data = plain });
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.png", .data = "nothing" });
    const root = try std.fs.path.join(testing.allocator, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    defer testing.allocator.free(root);
    Shared.directory = root;

    const a: *Shared = try .get("a.png");
    const width = a.symbol.image.width;
    // The same file, also with another name for it and after it is gone.
    try tmp.dir.deleteFile(io, "a.png");
    try expectEqual(a, try Shared.get("./a.png"));
    try expectEqual(2, a.users);
    try testing.expectError(error.FileNotFound, a.reload());
    try expectEqual(width, a.symbol.image.width);
    try testing.expectError(error.FileNotFound, Shared.get("none.png"));
    // Is tried again.
    try testing.expectError(error.UnknownFormat, Shared.get("bad.png"));
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.png", .data = plain });
    (try Shared.get("bad.png")).release();

    // From the program. The bytes only matter the first time.
    const b: *Shared = try .getBytes("b", plain);
    try expectEqual(b, try Shared.getBytes("b", "nothing"));
    try expectEqual(b, try Shared.get("b"));
    try testing.expectError(error.UnknownFormat, Shared.getBytes("c", "nothing"));
    try b.reload();
    b.release();
    b.release();
    b.release();
    var buffer: [10]u8 = undefined;
    for (0..100) |i| _ = try Shared.getBytes(try std.fmt.bufPrint(&buffer, "n{d}", .{i}), plain);
    try expectEqual(a, try Shared.get("a.png"));

    // All who show it see another content.
    const window: *fltk.Window = try .create(100, 100, "test");
    defer window.destroy();
    const button: *fltk.Button = try .create(&window.group, .{}, "");
    button.widget.image = &a.symbol.symbol;
    try window.group.setLayout(layout.column(&.{layout.fixed(button)}), .{ .border = 0 });
    try window.show();
    try app.check();
    const before = button.widget.rect.h;
    a.symbol.moving.?.repeats = .forever;
    try tmp.dir.writeFile(io, .{ .sub_path = "a.png", .data = moving_gif });
    try a.reload();
    try app.check();
    try expectEqual(24, a.symbol.image.width);
    try expect(a.symbol.moving.?.repeats == .forever);
    try expect(button.widget.rect.h != before);
    try expectEqual(1, windowsWaiting());

    // With the same size only the picture is another one.
    const measured = app.restyled;
    try a.reload();
    try expectEqual(measured, app.restyled);
    try app.check();
    try tmp.dir.writeFile(io, .{ .sub_path = "a.png", .data = plain });
    try a.reload();
    try expect(measured != app.restyled);
    try app.check();
    try expectEqual(before, button.widget.rect.h);

    // Unused ones stay while there is room, and the one that was used last the longest.
    for ([_][]const u8{ "n0", "n1", "n2" }) |name| {
        const n: *Shared = try .getBytes(name, "nothing");
        n.release();
        n.release();
    }
    (try Shared.getBytes("n0", "nothing")).release();
    const n0: *Shared = try .getBytes("n0", "nothing");
    n0.release();
    Shared.freeUnused(n0.symbol.image.rgba.len + 200);
    try expectEqual(n0, try Shared.getBytes("n0", "nothing"));
    n0.release();
    try testing.expectError(error.UnknownFormat, Shared.getBytes("n1", "nothing"));
    try testing.expectError(error.UnknownFormat, Shared.getBytes("n2", "nothing"));
    try testing.expectError(error.UnknownFormat, Shared.getBytes("b", "nothing"));
    // Those in use stay in any case.
    Shared.freeUnused(0);
    try testing.expectError(error.UnknownFormat, Shared.getBytes("n0", "nothing"));
    try expectEqual(width, a.symbol.image.width);
    _ = try Shared.getBytes("n3", "nothing");
    // With no room at all they are gone at once.
    Shared.most_unused = 0;
    (try Shared.getBytes("last", plain)).release();
    try testing.expectError(error.UnknownFormat, Shared.getBytes("last", "nothing"));
}

// From right to left

const Seen = struct { widget: *fltk.Widget, rect: fltk.Rectangle };

/// All that can be seen in it, except where the children stay on their places.
fn seeAll(list: *std.ArrayList(Seen), g: *fltk.Group) !void {
    for (g.children.items) |w| {
        if (!w.visible()) continue;
        try list.append(testing.allocator, .{ .widget = w, .rect = w.rect });
        if (w.asGroup()) |inside| try seeAll(list, inside);
    }
}

/// The last column with something dark, as firstInk() finds the first one.
fn lastInk(window: *fltk.Window, from: u32, to: u32, top: u32, bottom: u32) ?u32 {
    var x = to;
    while (from < x) {
        x -= 1;
        if (firstInk(window, x, x + 1, top, bottom) != null) return x;
    }
    return null;
}

fn expectNear(wanted: i32, found: i32, reach: i32) !void {
    if (@abs(wanted - found) <= reach) return;
    std.debug.print("{d} is not near {d}\n", .{ found, wanted });
    return error.TestUnexpectedResult;
}

test "from right to left every widget fits, and is the mirror of what it was" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const gpa = testing.allocator;
    const plain = try checkEveryWidget(null);
    defer gpa.free(plain);
    app.setRightToLeft(true);
    const turned = try checkEveryWidget(null);
    defer gpa.free(turned);
    try expectEqual(plain.len, turned.len);
    try expect(!std.mem.eql(u32, plain, turned));
    app.setRightToLeft(false);
    const back = try checkEveryWidget(null);
    defer gpa.free(back);
    try expectEqualSlices(u32, plain, back);

    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const g = &window.group;
    const button: *fltk.Button = try .create(g, .{}, "One");
    const check: *fltk.Button = try .createCheck(g, .{}, "Two");
    const name: *fltk.Input = try .create(g, .{}, "A name:");
    const number: *fltk.ValueInput = try .create(g, .{}, "No:");
    const combo: *fltk.ComboBox = try .create(g, .{}, "");
    const both: *fltk.ValueSlider = try .create(.horizontal, g, .{}, "Both:");
    const packed_group: *fltk.PackedGroup = try .create(g, .{});
    try packed_group.pack(.left, try fltk.Button.create(&packed_group.group, .{}, "Left"));
    try packed_group.pack(.right, try fltk.Button.create(&packed_group.group, .{}, "To the right"));
    try packed_group.fill(try fltk.Button.create(&packed_group.group, .{}, ""));
    const tabs: *fltk.TabGroup = try .create(g, .{});
    const card: *fltk.Group = try .create(&tabs.group, .{}, "Card");
    try card.setLayout(fltk.layout.row(&.{ fixed(try fltk.Button.create(card, .{}, "In")), grow(fltk.layout.space), fixed(try fltk.Button.create(card, .{}, "it")) }), .{});
    const bar: *fltk.BarGroup = try .create(g, .{}, "Bar");
    try bar.group.setLayout(fltk.layout.row(&.{ fixed(try fltk.Button.create(&bar.group, .{}, "Here")), grow(fltk.layout.space) }), .{});
    try g.setLayout(fltk.layout.column(&.{
        fixed(fltk.layout.row(&.{ fixed(button), grow(check), fixed(fltk.layout.gap(30, 0)) })),
        fixed(name),
        fixed(number),
        fixed(combo),
        fixed(both),
        fixed(packed_group),
        fixed(tabs),
        fixed(bar),
    }), .{});
    try window.show();
    try app.check();
    var seen: std.ArrayList(Seen) = .empty;
    defer seen.deinit(gpa);
    try seeAll(&seen, g);
    try expect(15 < seen.items.len);
    const size = window.widget().rect;
    app.setRightToLeft(true);
    try app.check();
    try expect(size.eql(window.widget().rect));
    var moved: usize = 0;
    for (seen.items) |v| {
        const inside: fltk.Rectangle = .sized(v.widget.parent.?.widget.rect.w, 0);
        try expect(v.rect.mirroredIn(inside).eql(v.widget.rect));
        moved += @intFromBool(!v.rect.eql(v.widget.rect));
    }
    try expect(10 < moved);
    // The label is in front of the field, and both labels end at the same place.
    const at = name.widget.rect;
    const label = firstInk(window, @intCast(at.right() + 1), @intCast(size.w), @intCast(at.y), @intCast(at.bottom())).?;
    try expectNear(at.right() + 4, @intCast(label), 3);
    try expectEqual(at.right(), number.group.widget.rect.right());
    // The box of a check button, too.
    const c = check.widget.rect;
    const lit = try testing.allocator.dupe(u32, window.surface.pixels);
    defer testing.allocator.free(lit);
    _ = check.widget.setState(true);
    try app.check();
    var first: ?i32 = null;
    for (lit, window.surface.pixels, 0..) |a, b, i| if (a != b) {
        const x: i32 = @intCast(i % @as(usize, @intCast(window.surface.width)));
        first = @min(first orelse x, x);
    };
    try expect(c.right() - 25 < first.? and first.? < c.right());
}

test "keys from right to left" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const g = &window.group;
    var all: [3]*fltk.Button = undefined;
    for (&all) |*b| b.* = try .create(g, .{}, "Button");
    const tabs: *fltk.TabGroup = try .create(g, .{});
    for ([_][]const u8{ "One", "Two", "Three" }) |label| _ = try fltk.Group.create(&tabs.group, .{}, label);
    try g.setLayout(fltk.layout.column(&.{ fixed(fltk.layout.row(&.{ fixed(all[0]), fixed(all[1]), fixed(all[2]) })), fixed(tabs) }), .{});
    app.setRightToLeft(true);
    try window.show();
    try s.headless.post(window, .focus_in);
    _ = all[0].widget.takeFocus();
    try app.check();
    try expect(all[1].widget.rect.x < all[0].widget.rect.x);
    try press(&s, window, .left, "");
    try expect(all[1].widget.isFocused());
    try press(&s, window, .right, "");
    try expect(all[0].widget.isFocused());
    // This one is not a direction on the screen.
    try press(&s, window, .tab, "");
    try expect(all[1].widget.isFocused());
    try expect(tabs.group.widget.takeFocus());
    try app.check();
    try press(&s, window, .left, "");
    try expectEqual(1, tabs.value());
    try press(&s, window, .right, "");
    try expectEqual(0, tabs.value());
    // The first tab is at the right.
    const r = tabs.group.widget.rect;
    try s.headless.click(window, r.right() - 25, r.y + 10);
    try app.check();
    try expectEqual(0, tabs.value());
    try s.headless.click(window, r.right() - 75, r.y + 10);
    try app.check();
    try expectEqual(1, tabs.value());
}

/// If not all of it has the same color.
fn hasMark(window: *fltk.Window, left: u32, right: u32, top: u32, bottom: u32) bool {
    const plain = window.surface.at(@intCast(left), @intCast(top));
    for (left..right) |x| for (top..bottom) |y| if (window.surface.at(@intCast(x), @intCast(y)) != plain) return true;
    return false;
}

var turned_menu: struct { m: *MenuTest, tries: u32 = 0, panels: [3]fltk.Rectangle = @splat(.{}), arrows: [2]bool = @splat(false), points_left: bool = false } = undefined;
fn lookAtPanels(_: ?*anyopaque) void {
    const all = app.windows.items;
    // Until all of them have been drawn.
    if (all.len < 3 or all[0].surface.pixels.len == 0 or all[1].surface.pixels.len == 0) {
        turned_menu.tries += 1;
        if (turned_menu.tries < 100) return app.addTimeout(0.001, .{ .function = lookAtPanels }) catch unreachable;
        return turned_menu.m.key(.escape, .{}) catch unreachable;
    }
    for (all[0..3], &turned_menu.panels) |w, *to| to.* = w.widget().rect;
    // In "Edit" only the last of three rows has an arrow, at the left.
    const panel = all[1];
    const third: u32 = @intCast(@divTrunc(panel.widget().rect.h, 3));
    turned_menu.arrows = .{ hasMark(panel, 4, 16, 4, third - 2), hasMark(panel, 4, 16, 2 * third + 4, 3 * third - 4) };
    // It is higher at the end than at the point.
    const plain = panel.surface.at(4, @intCast(2 * third + 4));
    var heights: [2]usize = @splat(0);
    for (4..18) |x| {
        var n: usize = 0;
        for (2 * third + 4..3 * third - 4) |y| n += @intFromBool(panel.surface.at(@intCast(x), @intCast(y)) != plain);
        if (n == 0) continue;
        if (heights[0] == 0) heights[0] = n;
        heights[1] = n;
    }
    turned_menu.points_left = heights[0] < heights[1];
    turned_menu.m.key(.enter, .{}) catch unreachable;
}

test "menus from right to left" {
    var m: MenuTest = undefined;
    try m.start(.bar);
    defer m.end();
    try m.post(.{ .rect = .init(1000, 500, 300, 200) });
    try app.check();
    const file = m.menu.barItem(0);
    const edit = m.menu.barItem(1);
    app.setRightToLeft(true);
    try app.check();
    const all: fltk.Rectangle = .sized(150, 24);
    try expect(m.menu.barItem(0).eql(file.mirroredIn(all)));
    try expect(m.menu.barItem(1).eql(edit.mirroredIn(all)));
    try expectEqual(1, m.menu.barItemAt(149 - edit.x - 5, 10));

    // To "Edit", down to "More", and to the left into it.
    turned_menu = .{ .m = &m };
    try app.addTimeout(0, .{ .function = lookAtPanels });
    try m.s.headless.click(m.window, 150 - file.x - 5, 10);
    try m.key(.left, .{});
    for (0..3) |_| try m.key(.down, .{});
    try m.key(.left, .{});
    try app.check();
    try expectEqual(1, calls);
    try expectEqual(m.deep, m.menu.current().?);
    const deep, const panel, _ = turned_menu.panels;
    try expectEqual(1000 + 150 - edit.x, panel.right());
    try expectEqual(panel.x, deep.right());
    try expectEqual([2]bool{ false, true }, turned_menu.arrows);
    try expect(turned_menu.points_left);

    // Back out of it with the other arrow, and then to the bar.
    try m.s.headless.click(m.window, 150 - edit.x - 5, 10);
    for (0..3) |_| try m.key(.down, .{});
    try m.key(.left, .{});
    try m.key(.right, .{});
    try m.key(.up, .{});
    try m.key(.enter, .{});
    try app.check();
    try expect(m.wrap.flags.state);

    // There is no room at the left.
    try m.post(.{ .rect = .init(0, 500, 300, 200) });
    turned_menu = .{ .m = &m };
    try app.addTimeout(0, .{ .function = lookAtPanels });
    try m.s.headless.click(m.window, 150 - edit.x - 5, 10);
    for (0..3) |_| try m.key(.down, .{});
    try m.key(.left, .{});
    try app.check();
    try expectEqual(turned_menu.panels[1].right(), turned_menu.panels[0].x);
}

test "a context menu from right to left" {
    var m: MenuTest = undefined;
    try m.start(.context);
    defer m.end();
    app.setRightToLeft(true);
    m.open.callback.function = closeAll;
    const at: fltk.platform.Incoming.Pointer = .{ .x = 100, .y = 100 };
    for ([_]bool{ true, false }) |down| try m.post(.{ .button = .{ .at = at, .button = .right, .down = down, .time_ms = 0 } });
    for ([_]fltk.event.Key{ .down, .left, .enter }) |k| try m.key(k, .{});
    try app.check();
    try expectEqual(1, calls);
    try expectEqual(0, m.window.group.children.items.len);
}

test "tiles from right to left" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(0, 0, "test");
    defer window.destroy();
    const t: *fltk.TiledGroup = try .create(&window.group, .{});
    var tiles: [3]*fltk.Widget = undefined;
    for (&tiles, [_]i32{ 100, 60, 40 }) |*w, wide| {
        w.* = try plainTile(t, .{});
        w.*.wanted = .{ .w = wide, .h = 60 };
    }
    try t.setTiles(fltk.layout.row(&.{ fixed(tiles[0]), fixed(tiles[1]), grow(tiles[2]) }));
    try window.group.setLayout(fltk.layout.column(&.{grow(t)}), .{ .border = 0 });
    try window.show();
    try app.check();
    // 100 | 60 | 40 becomes 80 | 90 | 30.
    try dragTo(&s, window, 100, 30, 80, 30);
    try dragTo(&s, window, 160, 30, 170, 30);
    try expect(tiles[1].rect.eql(.init(80, 0, 90, 60)));
    app.setRightToLeft(true);
    try app.check();
    try expect(tiles[0].rect.eql(.init(120, 0, 80, 60)));
    try expect(tiles[1].rect.eql(.init(30, 0, 90, 60)));
    try expect(tiles[2].rect.eql(.init(0, 0, 30, 60)));
    // The edge goes with the mouse.
    try dragTo(&s, window, 120, 30, 140, 30);
    try expect(tiles[0].rect.eql(.init(140, 0, 60, 60)));
    try expect(tiles[1].rect.eql(.init(30, 0, 110, 60)));
    app.setRightToLeft(false);
    try app.check();
    try expect(tiles[0].rect.eql(.init(0, 0, 60, 60)));
    try expect(tiles[1].rect.eql(.init(60, 0, 110, 60)));
    try expect(tiles[2].rect.eql(.init(170, 0, 30, 60)));
}

test "the buttons of a number from right to left" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    app.setRightToLeft(true);
    const window: *fltk.Window = try .create(200, 40, "test");
    defer window.destroy();
    const n: *fltk.ValueInput = try .create(&window.group, .init(0, 0, 100, 30), "");
    try window.show();
    try app.check();
    const start = n.value();
    try s.headless.click(window, 5, 5);
    try app.check();
    try expect(start < n.value());
    try s.headless.click(window, 5, 25);
    try app.check();
    try expectEqual(start, n.value());
    try expect(window.surface.at(5, 5) != window.surface.at(50, 5));
}

test "arrow keys among widgets that were placed by coordinates" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    app.setRightToLeft(true);
    const window: *fltk.Window = try .create(200, 40, "test");
    defer window.destroy();
    const a: *fltk.Button = try .create(&window.group, .init(0, 0, 60, 30), "A");
    const b: *fltk.Button = try .create(&window.group, .init(70, 0, 60, 30), "B");
    // With two of them each is next to the other in both directions.
    _ = try fltk.Button.create(&window.group, .init(140, 0, 60, 30), "C");
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    _ = a.widget.takeFocus();
    try press(&s, window, .right, "");
    try expect(b.widget.isFocused());
    try press(&s, window, .left, "");
    try expect(a.widget.isFocused());
}

/// How many pixels are not the mirror image, where only it matters if there is something.
fn unlikeMirror(before: []const u32, window: *fltk.Window, r: fltk.Rectangle, background: u32) usize {
    const wide: i32 = @intCast(window.surface.width);
    var n: usize = 0;
    var y = r.y;
    while (y < r.bottom()) : (y += 1) {
        var x = r.x;
        while (x < r.right()) : (x += 1) {
            const old = before[@intCast(y * wide + r.x + r.right() - 1 - x)];
            n += @intFromBool((old == background) != (window.surface.at(@intCast(x), @intCast(y)) == background));
        }
    }
    return n;
}

test "what is only drawn is mirrored, too" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const gpa = testing.allocator;
    const window: *fltk.Window = try .create(300, 330, "test");
    defer window.destroy();
    // Lines and boxes of a tree, without any text.
    const b: *fltk.Browser = try .create(&window.group, .init(0, 0, 300, 124), "");
    b.row_height = 20;
    for ([_][]const u8{ "a/b/c", "a/d", "e/f" }) |path| _ = try b.add(path);
    _ = try b.setOpen(.init(&.{0}), true);
    _ = try b.setOpen(.init(&.{ 0, 0 }), true);
    try unlabel(b.items);
    const tabs: *fltk.TabGroup = try .create(&window.group, .init(0, 130, 300, 60));
    for (0..3) |_| _ = try fltk.Group.create(&tabs.group, .{}, "");
    const bar: *fltk.BarGroup = try .create(&window.group, .init(0, 200, 300, 40), "");
    const t: *fltk.Table = try .create(&window.group, .init(0, 250, 300, 80), "");
    try t.setColumns(&.{ .{ .label = " ", .width = 100, .sort = .text }, .{ .label = " ", .width = 60 } });
    t.setSorted(.{ .column = 0 });
    try window.show();
    try app.check();
    const before = try gpa.dupe(u32, window.surface.pixels);
    defer gpa.free(before);
    const view = b.area.view;
    const heads = t.heads.strip.moved(0, 250);
    app.setRightToLeft(true);
    try app.check();
    try expect(view.eql(b.area.view));
    try expectEqual(0, unlikeMirror(before, window, view, 0xffffff));
    const gray = fltk.Color.gray75.pixel();
    // The edges of a box are light at one side and dark at the other, and only one of the lines
    // that cross is on top.
    try expect(unlikeMirror(before, window, .init(0, 130, 300, 60), gray) < 10);
    try expect(unlikeMirror(before, window, bar.group.widget.rect, gray) < 25);
    try expect(0 < heads.h);
    try expect(unlikeMirror(before, window, heads, gray) <= @as(usize, @intCast(4 * heads.h)));
}

test "the arrows of a help window from right to left" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const d: *fltk.HelpDialog = try .create();
    defer d.destroy();
    try d.setText("text");
    try d.show();
    try app.check();
    const looks = struct {
        /// Without the box, whose edges differ in color.
        fn of(dialog: *fltk.HelpDialog, b: *fltk.Button) ![]u32 {
            const r = b.widget.rect;
            var list: std.ArrayList(u32) = .empty;
            errdefer list.deinit(testing.allocator);
            var y = r.y + 4;
            while (y < r.bottom() - 4) : (y += 1) {
                var x = r.x + 4;
                while (x < r.right() - 4) : (x += 1) try list.append(testing.allocator, dialog.window.surface.at(@intCast(x), @intCast(y)));
            }
            return list.toOwnedSlice(testing.allocator);
        }
    };
    const gpa = testing.allocator;
    const back = try looks.of(d, d.back);
    defer gpa.free(back);
    const forward = try looks.of(d, d.forward);
    defer gpa.free(forward);
    try expect(!std.mem.eql(u32, back, forward));
    // Also while it is open, and back again.
    for ([_]bool{ true, false }) |on| {
        app.setRightToLeft(on);
        try app.check();
        try expectEqual(on, d.forward.widget.rect.x < d.back.widget.rect.x);
        const now = try looks.of(d, d.back);
        defer gpa.free(now);
        try testing.expectEqualSlices(u32, if (on) forward else back, now);
        const other = try looks.of(d, d.forward);
        defer gpa.free(other);
        try testing.expectEqualSlices(u32, if (on) back else forward, other);
    }
}

test "signs in buttons and closed bars from right to left" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 330, "test");
    defer window.destroy();
    const g = &window.group;
    const ok: *fltk.Button = try .createReturn(g, .init(0, 0, 300, 30), "");
    const choice: *fltk.Menu = try .create(.choice, g, .init(0, 40, 300, 30), "");
    const button: *fltk.Menu = try .create(.button, g, .init(0, 80, 300, 30), "");
    const bar: *fltk.BarGroup = try .create(g, .init(0, 120, 300, 40), "");
    const d: *fltk.TextDisplay = try .createEditor(g, .init(0, 200, 300, 100), "");
    try d.setText("one two\n" ++ "x\n" ++ "x\n" ++ "x\n" ++ "x\n" ++ "x\n" ++ "x\n" ++ "x\n" ++ "x\n" ++ "x\n" ++ "x\n" ++ "end");
    try window.show();
    _ = bar.setOpen(false);
    try app.check();
    const at = [_]fltk.Rectangle{ ok.widget.rect, choice.group.widget.rect, button.group.widget.rect, bar.group.widget.rect };
    try expectEqual(at[3].h, bar.group.widget.rect.h);
    // Where each has its sign.
    var places: [4]fltk.Rectangle = undefined;
    for (at, &places) |r, *place| {
        var first: i32 = r.w;
        var last: i32 = 0;
        for (4..@intCast(r.w - 4)) |x| if (hasMark(window, @intCast(x), @intCast(x + 1), @intCast(r.y + 5), @intCast(r.bottom() - 5)) or
            window.surface.at(@intCast(x), @intCast(r.y + 5)) != window.surface.at(150, @intCast(r.y + 5)))
        {
            first = @min(first, @as(i32, @intCast(x)));
            last = @max(last, @as(i32, @intCast(x)));
        };
        try expect(first < last);
        place.* = .init(first, r.y + 5, last + 1 - first, r.h - 10);
    }
    const before = try testing.allocator.dupe(u32, window.surface.pixels);
    defer testing.allocator.free(before);
    app.setRightToLeft(true);
    try app.check();
    for (places, 0..) |old, i| {
        const now = old.mirroredIn(.sized(300, 0));
        try expect(hasMark(window, @intCast(now.x), @intCast(now.right()), @intCast(old.y), @intCast(old.bottom())));
        try expect(!hasMark(window, @intCast(old.x), @intCast(old.right()), @intCast(old.y), @intCast(old.bottom())));
        // The arrow of a closed bar points to the other side now.
        if (i == 3) try expect(unlikeMirror(before, window, .init(4, old.y, 292, old.h), before[@intCast(old.y * 300 + 150)]) <= 6);
    }
    // The scrollbar of a text is at the left, and clicks find the right letter.
    const down = &d.area.vertical_bar.slider.widget;
    try expect(down.visible() and down.rect.right() == d.area.view.x);
    try s.headless.click(window, d.area.view.x + 4, 200 + d.area.view.y + 6);
    try app.check();
    try expectEqual(0, d.cursor);
    try s.headless.click(window, d.area.view.right() - 5, 200 + d.area.view.y + 6);
    try app.check();
    try expectEqual(7, d.cursor);
}

fn unlabel(g: *fltk.Group) !void {
    for (g.children.items) |w| {
        try w.copyLabel("");
        if (w.asGroup()) |inside| try unlabel(inside);
    }
}

test "a tree and columns from right to left" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    app.setRightToLeft(true);
    const window: *fltk.Window = try .create(300, 124, "test");
    defer window.destroy();
    const b: *fltk.Browser = try .create(&window.group, .init(0, 0, 300, 124), "");
    b.row_height = 20;
    b.group.widget.setCallback(countCall, null);
    for ([_][]const u8{ "a/1", "a/2", "b\tHH\tHH", "WWWWWWWWWWWWWWWWWWWWWWWWWWWW\tHH", "d", "e", "f" }) |path| _ = try b.add(path);
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    const view = b.area.view;
    // The scrollbar is at the left, the box of "a" at the right.
    const down = &b.area.vertical_bar.slider.widget;
    try expect(down.visible());
    try expectEqual(view.x, down.rect.right());
    try expectEqual(298, view.right());
    try s.headless.click(window, 298 - 6, 2 + 9);
    try app.check();
    try expectEqualSlices(u32, &.{0}, b.toggled.path());
    try expect(b.items.children.items[0].flags.state);
    // One that is closed opens to the left.
    _ = try b.selectOnly(.init(&.{0}));
    try press(&s, window, .right, "");
    try expect(!b.items.children.items[0].flags.state);
    try press(&s, window, .left, "");
    try expect(b.items.children.items[0].flags.state);
    try press(&s, window, .left, "");
    try expectText("1", try currentLabel(b));
    try press(&s, window, .right, "");
    try expectText("a", try currentLabel(b));
    _ = try b.setOpen(.init(&.{0}), false);
    _ = try b.selectOnly(null);

    try b.setColumns(&.{ .{ .label = "One", .width = 100 }, .{ .label = "Two", .width = 60 }, .{ .label = "Three", .width = 60 } });
    try app.check();
    const top: u32 = @intCast(b.area.view.y);
    for ([_]i32{ 298, 198, 138 }, 0..) |right, i| try expectEqual(right, b.header(i).?.widget.rect.right());
    // The text of each column begins at its right, also that of the long one behind it.
    const text = lastInk(window, 140, 197, top + 20, top + 39).?;
    try expectNear(198 - 4, @intCast(text), 2);
    try expectEqual(text, lastInk(window, 140, 197, top + 40, top + 59).?);
    try expectNear(138 - 4, @intCast(lastInk(window, 80, 138, top + 20, top + 39).?), 2);
    // Dragging the edge where it ends.
    const y = b.heads.strip.y + 5;
    try mouse(&s, window, 198, y, true);
    try moveTo(&s, window, 178, y);
    try mouse(&s, window, 178, y, false);
    try expectEqual(120, b.columnWidth(0));
    try expectEqual(298, b.header(0).?.widget.rect.right());
    calls = 0;
    try single(&s, window, 150, y, .{});
    try expectEqual(1, b.chosen_column);

    // Too wide: it begins at the right, and stays there when the size changes.
    try b.setColumns(&.{ .{ .label = "One", .width = 200 }, .{ .label = "Two", .width = 300 } });
    try app.check();
    try expect(b.area.horizontal_bar.slider.widget.visible());
    try expectEqual(500 - b.area.view.w, b.area.x);
    try expectEqual(298, b.header(0).?.widget.rect.right());
    b.group.widget.resize(.init(0, 0, 250, 124));
    try app.check();
    try expectEqual(248, b.header(0).?.widget.rect.right());
    b.area.scrollBy(-30, 0);
    try app.check();
    try expectEqual(278, b.header(0).?.widget.rect.right());
    b.group.widget.resize(.init(0, 0, 300, 124));
    try app.check();
    try expectEqual(328, b.header(0).?.widget.rect.right());
    // And the other way round.
    app.setRightToLeft(false);
    try app.check();
    try expectEqual(2 - 30, b.header(0).?.widget.rect.x);
}

test "the file chooser from right to left" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    var x: Fixture = try .init();
    defer x.deinit();
    app.setRightToLeft(true);
    const window, const f = try chooserWindow(&s, .{ .directory = x.path });
    defer window.destroy();
    // The icon is at the right of the row, and the name does not run into it.
    var left: i32 = 0;
    var top: i32 = 0;
    var w: ?*fltk.Widget = &f.list.group.widget;
    while (w) |v| : (w = v.parentWidget()) if (v.parent != null) {
        left += v.rect.x;
        top += v.rect.y;
    };
    const view = f.list.area.view.moved(left, top);
    const y: u32 = @intCast(view.y + 1);
    const end: u32 = @intCast(view.right());
    const high: u32 = @intCast(f.list.row_height.?);
    const text_end = end - 3 - 16 - 3;
    const column: u32 = @intCast(f.list.columnWidth(0));
    try expectNear(@intCast(text_end - 3), @intCast(lastInk(window, end - column, text_end, y, y + high - 2).?), 6);
    try clickRow(&s, window, f, 0, .{});
    try expectEqual(0, f.list.current.?.path()[0]);
    // Neither do Hebrew names and long ones.
    for ([_][]const u8{ "\u{5e9}\u{5dc}\u{5d5}\u{5dd}", &@as([60]u8, @splat('W')), "\u{5e9}\u{5dc}\u{5d5}\u{5dd}" ++ "\u{5e9}\u{5dc}\u{5d5}\u{5dd}\u{5e9}\u{5dc}\u{5d5}\u{5dd}\u{5e9}\u{5dc}\u{5d5}\u{5dd}\u{5e9}\u{5dc}\u{5d5}\u{5dd}\u{5e9}\u{5dc}\u{5d5}\u{5dd}\u{5e9}\u{5dc}\u{5d5}\u{5dd}\u{5e9}\u{5dc}\u{5d5}\u{5dd}\u{5e9}\u{5dc}\u{5d5}\u{5dd}\u{5e9}\u{5dc}\u{5d5}\u{5dd}\u{5e9}\u{5dc}\u{5d5}\u{5dd}\u{5e9}\u{5dc}\u{5d5}\u{5dd}\u{5e9}\u{5dc}\u{5d5}\u{5dd}" }) |name| {
        const kept = f.rows[1].entry.name;
        defer f.rows[1].entry.name = kept;
        f.rows[1].entry.name = name;
        f.list.group.widget.redraw();
        try app.check();
        const at = y + high;
        try expectNear(@intCast(text_end - 3), @intCast(lastInk(window, end - column, end - 21, at, at + high - 2).?), 6);
        try expectEqual(null, firstInk(window, end - 22, end - 19, at, at + high - 2));
    }
    // The parts of the path begin at the right.
    const parts = f.path_bar.parts;
    try expect(1 < parts.len);
    for (parts[0 .. parts.len - 1], parts[1..]) |before, after| if (0 < before.w) try expectEqual(before.x, after.x + after.w);
    const seen = for (parts) |p| {
        if (0 < p.w) break p;
    } else unreachable;
    try expectEqual(f.path_bar.widget.rect.w, seen.x + seen.w);
}

test "status bar and tooltips from right to left" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    const saved = fltk.Tooltip.delay;
    defer fltk.Tooltip.delay = saved;
    fltk.Tooltip.delay = 0;
    const window: *fltk.Window = try .create(300, 100, "test");
    defer window.destroy();
    const button: *fltk.Button = try .create(&window.group, .init(100, 0, 100, 30), "");
    button.widget.tooltip = "a tip";
    const bar: *fltk.StatusBar = try .create(&window.group, .{});
    bar.widget.resize(.init(0, 60, 300, 30));
    try bar.set(.left, "ab", .{});
    app.setRightToLeft(true);
    try window.show();
    try s.headless.post(window, .{ .rect = .init(500, 500, 300, 100) });
    try app.check();
    try expect(270 < firstInk(window, 3, 297, 64, 86).?);
    try bar.set(.left, "", .{});
    try bar.set(.right, "ab", .{});
    try app.check();
    try expect(lastInk(window, 3, 297, 64, 86).? < 30);
    // It goes to the left from the mouse.
    try moveTo(&s, window, 150, 10);
    try expectEqual(650, fltk.Tooltip.shown().?.widget().rect.right());
}

test "a table from right to left" {
    var s: Setup = undefined;
    try s.start();
    defer fltk.deinit();
    app.setRightToLeft(true);
    const window: *fltk.Window = try .create(440, 220, "test");
    defer window.destroy();
    var orders: Orders = .{};
    defer orders.list.deinit(testing.allocator);
    try orders.start(&window.group, .init(0, 0, 440, 220), 5);
    const t = orders.table;
    try window.show();
    try s.headless.post(window, .focus_in);
    try app.check();
    // The columns follow each other to the left, with their widgets and headers.
    var right = t.area.view.right();
    for (t.heads.list, 0..) |c, i| {
        try expectEqual(right, c.button.?.widget.rect.right());
        if (t.widgetAt(1, i)) |w| {
            try expect(right - c.width <= w.rect.x and w.rect.right() <= right);
        }
        right -= c.width;
    }
    // The name of each is at the right of the first one.
    const top: u32 = @intCast(t.area.view.y);
    const end: u32 = @intCast(t.area.view.right());
    try expect(end - 8 < lastInk(window, end - 38, end, top + 2, top + 12).?);
    try orders.click(&s, t.widgetAt(2, 2).?);
    try expect(orders.list.items[2].is_paid);
    // Too narrow for all of them: it begins with the first ones, and shows a cell that is asked for.
    t.group.widget.resize(.init(0, 0, 120, 220));
    try app.check();
    try expectEqual(t.area.content.w - t.area.view.w, t.area.x);
    const seen = t.area.view;
    try expect(seen.x <= t.widgetAt(1, 1).?.rect.x and t.widgetAt(1, 1).?.rect.right() <= seen.right());
    try expect(t.widgetAt(1, 5).?.rect.right() <= seen.x);
    t.area.scrollTo(0, 0);
    try app.check();
    try expect(seen.right() <= t.widgetAt(1, 1).?.rect.x and seen.x <= t.widgetAt(1, 5).?.rect.x);
    // It shows a cell from where it begins, also if there is not enough room.
    t.group.widget.resize(.init(0, 0, 80, 220));
    try app.check();
    try expect(t.area.view.w < t.columnWidth(3));
    try expect(t.widgetAt(1, 2).?.takeFocus());
    try press(&s, window, .left, "");
    try app.check();
    const wide = t.widgetAt(1, 3).?;
    try expect(wide.containsOptional(app.focus()));
    try expectNear(t.area.view.right(), wide.rect.right(), 4);
    try expect(wide.rect.right() <= t.area.view.right());
    t.group.widget.resize(.init(0, 0, 440, 220));
    try app.check();
    // The keys go from one to the next.
    const paid = t.widgetAt(1, 2).?;
    try expect(paid.takeFocus());
    try press(&s, window, .left, "");
    try expect(t.widgetAt(1, 3).?.containsOptional(app.focus()));
    try expect(t.widgetAt(1, 3).?.rect.right() <= paid.rect.x);
    try expect(paid.takeFocus());
    try press(&s, window, .right, "");
    try expect(t.widgetAt(1, 1).?.containsOptional(app.focus()));
}
