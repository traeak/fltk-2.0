# FLTK 2 in Zig

A Zig library with the widget model and the look of FLTK 2. The C++ sources in
the rest of this repository are what it is ported from.

    zig build                 # examples, in zig-out/bin
    zig build run-hello       # also run-button, run-nine_patch, run-theme, run-widgets, run-controls, run-table
    zig build test            # needs no display

Windows are shown with Xlib on Linux and BSD, or with SDL 3 on any system:

    zig build -Dbackend=sdl3  # also for run-... and test

Needs Zig 0.17.1, and libX11 or SDL 3.2 or newer. At run time it needs the
Liberation or DejaVu fonts, see [Fonts](#fonts); `font_dirs` in the options of `fltk.init` adds
places to look for them. A smallest program:

```zig
const std = @import("std");
const fltk = @import("fltk");

pub fn main(process: std.process.Init) !void {
    try fltk.init(process.gpa, process.io, .{});
    defer fltk.deinit();
    const window: *fltk.Window = try .create(200, 100, "example");
    defer window.destroy();
    const button: *fltk.Button = try .create(&window.group, .init(20, 20, 100, 25), "&Close");
    button.widget.setCallback(close, null);
    try window.show();
    try fltk.run();
}

fn close(w: *fltk.Widget, _: ?*anyopaque) void {
    w.topWindow().?.hide();
}
```

## Differences from the C++ version

- A `Widget` has a `rect`; it is not one. `Group` embeds a `Widget`, and
  `Window` a `Group`. A custom widget embeds one of them and has a `VTable`.
- The parent is an argument of `create`; there is no begin() and end().
  Groups own their children.
- Styles have optional fields and a parent. `widget.setStyle(.color, .red)`
  changes one widget, `Button.default_style` all buttons.
- Drawing goes through a `Canvas` that is passed to `draw`. It renders into
  memory with its own rasterizer and TrueType reader, so that a window looks
  the same on every backend.

## Sizes and layouts

Every widget has `measure`, which tells how big it should be for its contents;
`fit` makes it that big, and `wanted` overrides it. Groups and windows can place
their children by that, with rows and columns in the manner of fltkl:

```zig
try window.group.setLayout(column(&.{
    fixed(name),
    grow(notes),
    fixed(row(&.{ grow(space), fixed(ok), fixed(cancel) })),
}), .{});
```

A window that is created with size 0, 0 gets the size of its contents, and cannot
be made smaller. The layout follows when labels change or widgets are hidden.
Labels to the left of the widgets in a column line up. Compared to fltkl:
`presize` is `measure` and `fit`, `GroupStack` is `stack`, `presizeToMaxWide` is
`sameWidth`, and brackets in a `LayoutAdder` are `grow`. See src/Layout.zig.

In a `TiledGroup` the user can drag the edges between the children. `setTiles`
takes the same rows and columns; what was dragged is kept when the window changes
size or a tile is hidden for a while. As in FLTK 2 it also works with rectangles
that cover the group. See examples/tiles.zig.

## Messages and choosers

```zig
if (!try fltk.dialog.ask("Delete {s}?", .{name})) return;

const result = try fltk.FileChooser.ask("Open", .{
    .kind = .open_many,
    .filters = &.{.{ .label = "Pictures", .pattern = "*.{png,jpg}" }},
}) orelse return; // canceled
defer result.deinit();
for (result.paths) |path| try open(path);

const choice = try fltk.ColorChooser.ask("Color", .{ .color = old }, .{ .alpha = true }) orelse return;
```

`dialog` has `message`, `alert`, `ask`, `choice`, `input` and `password`. All of
these wait for the user. `FileChooser` and `ColorChooser` are also widgets that can
be placed in any window.

The file chooser looks like the rest but works differently from the one in FLTK 2.
The directory is a row of buttons, and there is a list of places. The columns with
size and date sort the files. The name field completes names (except for saving),
and takes paths, `~` and patterns such as `*.zig`. Saving asks before it replaces a
file. Paths in the result are always absolute. See examples/choosers.zig.

With `FileChooser.favorites = &prefs` the user can add directories to the places, and
the Preferences (see below) remember them. Without that there is no check button for it.

`FileIcon` has the small pictures for kinds of files. They go by the name, and a program
can put its own first:

```zig
fltk.FileIcon.own = &.{.{ .pattern = "*.blend", .symbol = &cube.symbol }};
```

The icon files of the system, which FLTK 2 could load, are not used.

`ColorMap` shows the 256 colors that have an index, and `ColorMap.ask` opens them at the
mouse, as `show_colormap` did. The label of a context menu is a title above its items.

## Bars

```zig
const work: *fltk.PackedGroup = try .create(&window.group, .{});
try work.pack(.top, menu_bar);
try work.pack(.left, tools); // a BarGroup, which the user can close
try work.pack(.bottom, status);
try work.fill(text);
```

A `PackedGroup` puts its children against its sides in their order; `Widget.side`
says which one. In FLTK 2 that depended on the order around the resizable child.
Shortcuts for what is in a closed `BarGroup` still work. A `StatusBar` shows three
texts, and is placed like any other widget. `ComboBox` stands for the ComboBox and
the InputBrowser of FLTK 2; its list is a menu. See examples/bars.zig.

Pressing and releasing alt opens the first menu of a menu bar, and doing it again closes
it. FLTK 2 only selected the title. The items of an open menu show their `tooltip`.

Holding alt and dragging moves the content of a `ScrollGroup`, unless the click is on
something that uses it itself. Many window managers on X11 take alt and the mouse for
moving windows, so there it never gets to the program. `drag_scrolls` turns it off. As in
FLTK 2 a ScrollGroup does not follow the focus; `reveal` scrolls to a widget.

## Text display and editor

```zig
const editor: *fltk.TextDisplay = try .createEditor(&window.group, .{}, "");
try editor.setBuffer(&buffer); // optional, to share a TextBuffer
editor.setHighlighter(.{ .function = colorLine }, &styles);
editor.setWrap(true, 0);
```

`TextDisplay.create` makes one that only shows the text. Unless lines are wrapped only
those that can be seen are measured. The highlighter gets one line at a time and a
state from the line before. After a change it runs again until the states are the
same as before. `TextBuffer` has undo and redo, searching, loading and saving. A
`key_hook` stands for the key binding table of FLTK 2. Left out are rectangular and
secondary selections, several of the cursor shapes, and styles in a second
buffer. See examples/editor.zig.

## Dials, clocks and pages

`Dial` has three looks, and like `Clock` stays round if there is more room to one
side; in FLTK 2 they became ellipses. A `ThumbWheel` is for numbers without an end:
set its range to infinity. A `Clock` only wakes the program while it can be seen. On
Windows, and without a C library, it shows UTC for now. `WizardGroup` has room
for the largest of its pages. A CycleButton is a `Menu` with the look `.cycle`. See
examples/dials.zig.

`Label` is text that belongs to another widget, from fltkl: a click on it, or the letter
after its `&`, works like one on the button, or moves the focus there. It has the
tooltip of the widget and is gray while that is inactive. `createLeading` puts it at the
right of its room, for in front of a field.

There is no AlignGroup, as labels line up in a `column`; no InvisibleBox, as a plain
`Widget` or `layout.space` does the same; and no Adjuster, which FLTK 2 calls
deprecated.

## Nine patch images

`NinePatch.initPng` reads an image with a border of one pixel that marks which
parts are fixed, stretched or repeated, and `NinePatchBox` makes a box of up to
five of them (normal, pushed, highlight, inactive, focus). If the image is drawn for
a scale of 2, call `patch.setDensity(2)` before making the box. Such a box can be
used in any style, and `Popup.box` for menus. The scaling is
src/nine_patch_scale.zig, a copy from the zninepatch project with its own
license, plus repeating tiles. Border pixels with the color of the top left corner
mark fixed parts, those with the color of the top right corner one repeat of a
tile, and all others stretch. Tiles only repeat in directions where nothing
stretches.

## Themes

A `Theme` gives all widgets another look, made of nine-patch images, colors, fonts and sizes. It is a
directory with a file `theme.txt` and the images next to it:

    # Names and sizes are those of the fields of Style.
    background = #dde6f3
    density = 2

    [default]
    box = field.png
    button_box = button.png
    selection_color = #3f74c8

    [Button.check]
    button_box = none

    [Popup]
    box = menu.png

`Theme.load("path", &problem)` reads it, or `Theme.parse(text, files, &problem)` if text and images are
part of the program, as from `@embedFile`. `apply()` uses it, and can be called at any time to change
between themes: open windows are measured and drawn again. `remove()` and `deinit()` go back to the look
from before. A theme with a mistake changes nothing, and `problem` tells the line. Call `deinit()` before
`fltk.deinit()`.

- The sections are `default`, which is for everything that has nothing of its own, and the kinds of widgets:
  `Button` is `Button.default_style`, `Button.check` is `Button.check_style`, and `Item` is what is in
  menus. `Theme.styles` has all of them. Many kinds set a box or color of their own, which has to
  be changed in their section.
- A box is an image or the name of one in `boxes`, such as `flat` or `none`. For `button.png` the files
  `button-pushed.png`, `button-highlight.png`, `button-inactive.png` and `button-focus.png` are used, too, if
  they are there.
- A color is `#rgb`, `#rrggbb`, a name such as `navy`, a gray such as `gray75` that follows the background,
  or `none`.
- Before the first section: `background`, the `density` of the images (first, see `setDensity` above),
  and `fade_inactive = no` to draw the boxes of inactive widgets as usual.

A style that a program gives to one widget stays as it is, and so does text that an AnsiWidget has
already printed. Windows grow if the new look needs more room, but do not shrink. Themes do not change the marks of items in menus,
the samples in ColorChooser and the boxes of StatusBar. `run-theme` shows two
themes, which are in examples/themes; `zig build run-theme -- path` shows another one.

## Help

`HelpDialog` is a window with a `HelpView`, back and forward buttons, two for the size
of the text, and a field to find something:

```zig
const help: *fltk.HelpDialog = try .create();
defer help.destroy();
try help.load("doc/index.html#start"); // or help.setText(html)
try help.show();
```

HelpView shows simple HTML: headings, paragraphs, lists, tables, `pre`, fonts, colors,
links and images. It reads the page once into blocks and only breaks the lines again
when the width or the text size changes. There are no style sheets, no forms and no
`rowspan`, percentages only count for the width of tables, and images other than
PNG, GIF and JPEG are shown as a frame with their `alt` text or name. `follow` gets every page before it
is loaded, to fetch it from elsewhere or to open a web browser. See examples/help.zig.

## Terminal text, files and digits

`AnsiWidget.print` takes text with the escape sequences of terminals: colors (also 256
and all), bold, italic, underlined and inverse text, moving the cursor and erasing. A
sequence may be split between two calls. It keeps a picture and no text, so `canvas`
lets one draw on it, but nothing scrolls back. Unlike in FLTK 2, `\r` only erases the
line when something is written after it, so that lines may end with `\r\n`; `G` counts
characters, not pixels; and there is no beep.

`FileInput` has a button above the field for each directory in the name. A click goes
there and keeps the last part, unless that is a directory.

`Input.createNumeric` makes a field where the up and down keys, the wheel, or dragging
with alt change the digit at the cursor. The text may be more than a number. This user
interface is by Digital Domain, who allow it for GPL, LGPL and FLTK licensed code only;
so src/digits.zig must stay under this license. See examples/terminal.zig.

## Pictures

`fltk.image.decode` reads PNG, GIF and JPEG (baseline and progressive, also CMYK), as
do `ImageSymbol.init`, HelpView and the preview of the file chooser. What a file is
follows from its content and not from its name. Photos are turned upright as their Exif
data says. GIF and JPEG files that are damaged or cut off show as much as could be read.
Pictures with more than 40 million pixels are refused. Nine-patches are PNG only.

`Picture` is a widget that shows such a file, smaller if there is less room, and plays a GIF that moves:

```zig
const picture: *fltk.Picture = try .create(&window.group, .{});
try picture.setBytes(@embedFile("moving.gif"));
```

`pause`, `play`, `step` and `restart` control it, and `moving.repeats` says how often if not as the file does. It calls back
at the end. It reads one frame at a time, so long ones need no more memory, and it only wakes the program while it
can be seen. HelpView and the preview of the file chooser play them, too. For widgets of your own `fltk.MovingImage` knows the
frames and when they are due. See examples/moving.zig.

Any other widget can have a moving picture as its `image` or box. `ImageSymbol.init` stays at the first frame, and
`ImageSymbol.initMoving` moves, also inside of a `StateImage` or `TiledImage` and in the rows of a `Browser`. All places that
show the same symbol show the same frame. Symbols of your own that change with time call `Canvas.drawAgain` when they are drawn.

`SharedImage` has pictures by name, so that a file is read once however many widgets show it:

```zig
fltk.SharedImage.directory = "/usr/share/myprogram"; // For names that do not begin at the root.
const logo: *fltk.SharedImage = try .get("logo.png");
button.widget.image = &logo.symbol.symbol;
...
logo.release(); // After the button is gone.
```

`getBytes` gives a picture from `@embedFile` a name. `reload` reads a file again for all who show it. Those that nobody
uses are kept up to 32 MB (`most_unused`). Unlike in FLTK 2 a picture that is in use is never dropped to save memory.
HelpView and the choosers read their pictures by themselves.

The mouse pointer can be a picture, too. `x` and `y` are the pixel that points, and `density` is as in `ImageSymbol`:

```zig
const brush: fltk.CursorPicture = .{ .image = image, .x = 3, .y = 28 };
canvas.setCursor(.{ .picture = &brush });
```

The X11 backend needs libXcursor for that, and shows the default one without it. Pointers do not move by themselves.

`StateImage` (MultiImage in FLTK 2) shows another symbol while a widget is on, pushed,
inactive and so on, and `TiledImage` repeats one, as a background for example. Both take
any symbol, and can be used for `Widget.image` and as a box. See examples/pictures.zig.

## Drawing with the graphics card

A `GpuView` is a widget whose picture the program draws itself, for instance in 3D. It takes part in layouts like any
other, and `natural` is the size that it asks for:

```zig
const view: *fltk.GpuView = try .create(&window.group, .{}, "No graphics card");
view.setProgram(.{ .context = &scene, .draw = draw, .close = close });

fn draw(context: *anyopaque, _: *fltk.GpuView, target: fltk.GpuView.Target) fltk.app.Error!void {
    switch (target.on) {
        // SDL 3: SDL_BeginGPURenderPass(t.commands, ... t.texture ...) and so on.
        .texture => |t| ...,
        // X11: vkCreateXlibSurfaceKHR() with w.display and w.id the first time, or glXMakeCurrent().
        .window => |w| ...,
    }
}
```

- `draw` is called when the view is first seen, when its size changes and after `view.redraw()`. With `every` it is
  called again after so many seconds, but only while the view can be seen.
- `draw` should not wait for the screen, as the program does not react meanwhile. If there is no free image yet it calls
  `view.redrawAfter(0.005)` and returns. With Vulkan, the present mode MAILBOX is the best one for this.
- `close` has to release what was made with the target. After it the window is gone. `handle` gets the events.
- With SDL 3 the program uses SDL's GPU functions, which work with Vulkan, Direct3D 12 and Metal. The picture is
  copied into the window, as SDL can only show a whole window from the graphics card. That takes time for each picture, and
  the program waits until it is drawn. The view can be cut off and covered like any widget.
- With X11 the program gets a window of its own, without any copies. Other widgets cannot be on top of it, but
  menus and tooltips can. It is cut off by a `ScrollGroup`, but not by the header of a `Table` or `Browser` that it is in.
- The toolkit does not need Vulkan or OpenGL, and has no declarations for them. `fltk.backend` tells which backend was built.
- If there is nothing to draw with, `is_unavailable` is set and the view shows its label.

`zig build run-gpu` only fills the view with a color. `zig build run-cube` has a cube that spins and can be turned with the mouse:
examples/cube/sdl.zig draws it with SDL's GPU functions, and examples/cube/vulkan.zig with Vulkan on X11. It needs the headers of
SDL 3 or Vulkan, so it is not built with the others. Its shaders are for Vulkan and Metal; there are none for Direct3D, and
those for Metal have not been tried yet.

## Lists and trees

A `Browser` shows rows of text, also with columns and a header (`setColumns`), or
asks a `source` for them. Other widgets in its `items` work as they do elsewhere, and a
Group with a layout puts several of them into one row:

```zig
const line: *fltk.Group = try .create(browser.items, .{}, "");
const done: *fltk.Button = try .createCheck(line, .{}, "Water the plants");
const remove: *fltk.Button = try .create(line, .{}, "Remove");
try line.setLayout(row(&.{ grow(done), fixed(remove) }), .{});
```

The up and down keys go from row to row and stay with the same widget in it.
`browser.find(widget)` tells which row a widget is in. A callback must not destroy its own
row at once; see examples/browser.zig.

Rows from a source can have widgets, too. Set `widgets` in the `VTable` of the source to two functions: `create`
makes the widgets of a row, and `fill` sets them to what is in a certain row. The browser only makes
as many as can be seen, and fills them again for other rows when the user scrolls, so that 100000 rows need no more
than 10. What the user is busy with stays in its row until that is done:

```zig
fn create(_: *anyopaque, group: *fltk.Group) error{OutOfMemory}!*fltk.Widget {
    const done: *fltk.Button = try .createCheck(group, .{}, "");
    done.widget.setCallback(changed, null); // Uses browser.find(widget).
    return &done.widget;
}
fn fill(_: *anyopaque, path: []const u32, w: *fltk.Widget) error{OutOfMemory}!void {
    w.setLabel(tasks[path[0]].name);
    _ = w.setState(tasks[path[0]].done);
}
```

These rows all have the same height, unless there is a `height` that tells it for each. With `measures_each` every row is as
high as its own widget measures, and follows when that changes, such as when a part of it is shown or hidden. Then one
widget is filled for every row when the rows changed, so that is for thousands of rows, not for millions. A text that is
wrapped does not make its row higher by itself, as `measure` does not know the width.

`has` tells which rows have widgets if not all of them do. Here a callback may remove its own row and call `rowsChanged()`.

## Tables

A `Table` asks the program for the number of rows, and for the text and look of a
cell only when that has to be drawn, so a million rows cost no more to draw than those in view:

```zig
fn rows(context: *anyopaque) usize { ... }
fn cell(context: *anyopaque, row: usize, column: usize) error{OutOfMemory}!fltk.Table.Cell {
    return .{ .text = ..., .text_color = if (is_late) .red else null };
}
...
try table.setColumns(&.{
    .{ .label = "Name", .width = 90, .grow = 1 },
    .{ .label = "Price", .width = 70, .alignment = .right, .color = .rgb(230, 245, 230) },
});
try table.setSource(.{ .context = &data, .vtable = &.{ .rows = rows, .cell = cell } });
```

- A column can have its own text and background color. Those that the program gives for a cell go before
  them, and the colors of the table and its stripes (`stripe_color`) come last. Selected rows have the
  selection colors.
- All rows have one height, or the source has a `height` for each; 0 hides a row. Then the table asks for all
  heights when the rows changed. For rows with widgets see also `measures_each` below. It shows up to 2^30 pixels, which is 67 million rows of 16 pixels.
- The edges in the header can be dragged.
- A column with a `sort` is sorted by a click on its header, and the other way round by a second one: by `.text`, with
  "a2" before "a10", by the `.number` in it, such as 1.5 in "1.5 km", or with the `compare` of the source.
  `setSorted` does it from the program, and with null brings back the order of the source.
- The table sorts only what it shows. All rows keep their numbers, so `cell`, `edit` and the selection need not know
  about it. `rowAt` and `placeOfRow` tell where a row is. A change to a cell is only sorted in after `rowsChanged`.
- Sorting asks for one cell of every row. If the program can do better, such as with a database, set `sorts`:
  then a click only sets `sorted` and shows the arrow, and the program sorts its rows in the callback for
  the reason `.column`.
- One row can be selected, or several with `multiple`: with shift, ctrl, ctrl+A and the paging keys. Ctrl+C copies
  them, with tabs between the cells. `nextSelected` goes through them.
- With `dragging` the selected rows can be dragged to other widgets and programs, see [Drag and drop](#drag-and-drop).
- The table knows selected rows by their numbers. So call `rowsInserted` or `rowsRemoved` when some
  come or go, and `rowsChanged` for all else.
- Text that is too wide for its column is cut at the end, also if it is at the right, and has "…" there. Hebrew and Arabic are cut at the left.
- `measure` goes by the widths of the columns and `rows`, and asks for no cells.

Cells can be edited in place. Set `editable` for their columns, and give the source an `edit`, which keeps the
new text or returns false if it cannot be used:

```zig
fn edit(context: *anyopaque, row: usize, column: usize, text: []const u8) error{OutOfMemory}!bool {
    prices[row] = std.fmt.parseInt(u32, text, 10) catch return false;
    return true;
}
```

- A double click or F2 opens a field in the cell, and so does `startEdit`. Enter keeps the text and escape does not.
  Tab goes on to the next cell that can be edited, and the up and down keys to the next row.
- After a click somewhere else the text is kept, too, but is lost if `edit` returns false. If the user goes to another
  program the field stays open.
- `accepts` in the column only lets numbers be typed. In a cell, `edit_text` is what to edit if that is not
  the text that is shown, such as "15" for "15 km", and `read_only` makes an exception.
- A text with several lines is edited with all of them; there ctrl+enter makes a new line.
- `edit` may sort, add or remove rows.

Cells can also have widgets that work all the time, such as check buttons, choices and bars. Set `widgets` for their
columns and in the `VTable` of the source, where `create` makes the widget for a cell of a column, and `fill` sets it to
what is in a certain row. As in a `Browser` there are only as many as can be seen, and what the user is busy with
stays in its row:

```zig
fn create(_: *anyopaque, group: *fltk.Group, column: usize) error{OutOfMemory}!*fltk.Widget {
    const paid: *fltk.Button = try .createCheck(group, .{}, "");
    paid.widget.setCallback(changed, null); // Uses table.placeOf(widget).
    return &paid.widget;
}
fn fill(_: *anyopaque, row: usize, column: usize, w: *fltk.Widget) error{OutOfMemory}!void {
    _ = w.setState(orders[row].paid);
}
```

- A column without a `width` is as wide as its widget measures, and rows without a `row_height` are as high as the
  highest one. Both go by the first row. With `measures_each` each row is as high as its own widgets need, as in a `Browser`.
  After `rowsInserted` and `rowsRemoved` the others keep their heights.
- A widget fills its cell, unless the column has `.alignment` `.center` or `.right`. Then it keeps its own width.
- `has` tells which cells have a widget if not all of them do. The others show their text.
- `cell` is still asked for the color behind a widget, and for the text that ctrl+C copies.
- Space moves the focus into the current row. Then tab and the left and right keys go to the next widget there,
  the up and down keys to the same one in the next row, and escape goes back to the table. A choice uses the up and
  down keys for itself.
- A callback may add, remove and sort rows, also its own. Call `rowsChanged` when a widget has to show
  something else.

See examples/table.zig.

## Windows

`window.setState` makes a window minimized, maximized, fullscreen or normal again, and
`window.state` is what it is now, also if the user did that. `has_frame = false` leaves out the
title bar and the edges. `Window.default_icon` is the icon of all windows and `window.setIcon` that
of one. The `class` in the options of `fltk.init` should be the name of the program's
.desktop file, or else some desktops show another icon and do not group its windows. See
examples/window.zig.

## Preferences

What a program remembers from one time to the next:

```zig
var prefs: fltk.Preferences = try .openUser(gpa, io, "example.org", "painter");
defer prefs.deinit();
const brush = try prefs.root.group("tools/brush");
const size = brush.get(i32, "size") orelse 5;
try brush.set("size", size + 1);
try prefs.save();
```

There are `get` and `set` for numbers, bool and enums, `text` and `setText`, and `data` and
`setData` for bytes. The files have the place and the format of those of FLTK 2, and both can
read each other's. Different from there:

- It only saves when told to, not when it ends. A new file replaces the old one as a whole.
- `get` gives null if there is no such entry or if it is something else.
- Groups and entries keep their order, and so do lines that begin with `;` or `#`.
- If two programs have the same file open, the last one to save wins.

See examples/settings.zig.

## The event loop

Besides timeouts and checks there are:

- `app.addIdle` for work while nothing else is to be done, in small pieces.
- `app.addFile` for pipes, sockets and the like: it calls back when there is something to
  read, or room to write. With SDL 3 it looks every 10 ms, as SDL cannot wait for them;
  X11 waits for all of them at once. It does not exist on Windows.
- `app.awake` ends the waiting from another thread.

See examples/loop.zig.

## Fonts

Fonts are read without other libraries: TrueType and PostScript outlines (.ttf, .otf) and collections of
them (.ttc), as they are, without hinting. A variable font has its default look; those with
PostScript outlines (CFF2) are not read.

If a font lacks a character, it comes from another one: first DejaVu Sans, and then any other font
that is installed for the system or the user. Well known ones such as Noto and those of Windows
and macOS go first (src/Fallback.zig has the list). Chinese, Japanese and Korean share characters that look
a bit different in each; the language in LC_ALL, LC_CTYPE or LANG decides, except on Windows.
The files are only looked at when such a character is first needed. Those that are used are then
kept in memory, and the large ones have 10 to 20 MB.

Lines of Chinese and Japanese are divided between any two characters, but not before a full stop, a closing
bracket or a small kana, nor after an opening bracket. This is so in text fields, the text display, the help
view and labels. Korean is divided at spaces.

## Hebrew and Arabic

Text is stored in the order in which it is read, and shown with the Unicode bidirectional
algorithm (src/bidi.zig passes all of Unicode's own tests for it). This is so in labels, the help view,
text fields and the text display. Arabic letters join, and marks such as Hebrew points and Arabic vowels go
where the font wants them, see "Letters that change with their neighbors".

- The first letter of a paragraph decides its direction. In pages for the help view `dir="rtl"` and
  `dir="ltr"` do.
- Paragraphs from right to left are at the right in the help view, in text fields, and in a text display that
  wraps. Labels stay where their flags say.
- The left and right keys go to the left and right on the screen. With control they go by words.
- In a widget of your own, `Canvas.drawTextLine` draws such text in its order and `Canvas.textWidth`
  measures it. `Canvas.drawText` does not change the order.

## Widgets from right to left

`fltk.init(gpa, io, .{ .right_to_left = true })` or `fltk.app.setRightToLeft(true)` is for programs in Hebrew,
Arabic and other languages that are read that way. It is for the whole program and all its windows, and can be
changed at any time. The example `right_to_left` has a button for it, and all others take `--rtl`.

- "Left" in flags, alignments and the sides of a PackedGroup is then where things begin, which is at the right,
  and "right" is where they end. A program does not have to change anything else.
- What is placed by a layout, a PackedGroup or tiles is mirrored: rows begin at the right, and labels are at the
  right of their fields. Every widget measures the same as before. Children that are placed by coordinates stay there.
- Mirrored are also the marks of check and radio buttons, menus and their submenus, tabs, the columns of tables and
  browsers, trees, bars, the path above the files in a chooser, combo boxes, the buttons of a ValueInput, and tooltips.
  Vertical scrollbars are at the left. Tables, browsers and scroll groups with a layout begin at the right.
- The left and right arrow keys go where they point. In a tree and in a menu the left one opens.
- Tiles that the user moved stay with their neighbors when the direction changes.
- The direction of a text depends on its letters, see above, and not on this.
- Not mirrored are sliders, horizontal scrollbars, dials, thumb wheels, progress bars, pictures and symbols such as
  `@->` in labels, except for the arrows of a HelpDialog, and what is inside of a text display, a help view and AnsiWidget.
- Code that draws by itself can use `Widget.placed`, `Widget.placedIn` and `Widget.onScreen`, and
  `app.readingKey` for the arrow keys. The canvas knows nothing of all this. Flags for `label.drawText` are those of the screen,
  but `@l;`, `@r;` and columns in its text follow the direction.

## Letters that change with their neighbors

In some scripts letters join, change places or carry marks. What that looks like is in the tables GSUB, GPOS and
GDEF of a font, which src/OpenType.zig applies. src/complex.zig has the rules of the scripts: Arabic, N'Ko,
Hebrew, Thai, Lao, Devanagari, Bengali, Gurmukhi, Gujarati, Oriya, Tamil, Telugu, Kannada and Malayalam. This
needs no other library.

- The text is taken in small pieces: a syllable, a letter with its marks, or Arabic letters that join. All
  of a piece comes from one font. If the chosen one cannot do it then others are searched, as for
  single characters.
- The cursor goes from syllable to syllable. Backspace takes away one character of it, though.
- An Arabic font without these tables is used with the ready-made joined characters in U+FB50 to U+FEFF, if it
  has them, and its marks go to the middle of the letter.
- Pieces do not know of each other, so a font cannot change the distance between two syllables or words.

The results were compared with those of HarfBuzz for 7,000 to 53,000 words in each script, taken from the
translations of programs, in one to seven fonts; for N'Ko only with random letters. They only differ for
spellings that make no sense, and where a font puts several marks on a hamza that is a mark itself. src/testdata/shaping.py makes a small font with all kinds of
tables, for the tests.

Latin, Greek and Cyrillic letters are drawn closer together or farther apart where the font says so (kerning, from GPOS
or the older table "kern"), and as ligatures such as "fi" if it has them. Liberation, the usual
font, only has kerning. This needs nothing from a program, but:

- The width of a text can be less than that of its parts. `Canvas.drawPart` and
  `Fonts.widthAt` take the whole text, and a place in it, so that parts fit together.
- The cursor also goes between the letters of a ligature, and a selection can end there.
- The Courier fonts have neither, so that columns stay below each other, and neither has AnsiWidget.
- Digits keep their distance from each other, and from points, commas and signs, so that numbers do not move when they change.
- Nothing changes across spaces, between characters from different fonts, or because of accents that are characters of their own.

The widths of 84,000 words are the same as with HarfBuzz in Liberation and DejaVu Serif, apart from such
numbers. In fonts that treat alphabets differently a few that mix two alphabets are not, as
punctuation between them counts for the other one.

`src/unicode_tables.py` makes src/unicode_tables.zig from the files of the Unicode Character Database.

## Input methods

Accents with dead keys, the compose key and input methods such as ibus and fcitx work in all text
fields, with both backends. What is being composed is shown in the field, at the cursor and with a
line below it; the part that the user is choosing characters for has a thicker one. It is not a part of
the text of the widget until it is done, and `undo` and callbacks know nothing about it. But an editor removes what is
selected as soon as composing starts, and that is an ordinary change. A click, or
another widget that gets the keyboard, ends it, and the input method decides if it is typed or lost.

A widget of your own that takes text has to do two things. It calls `app.setTextSpot` when it draws its
cursor, so that the input method can show its window there. And it handles `Event.composing`: draw it again
with what `app.composedIn` returns, and return true. Without that nobody sees what is composed until it is typed.

What to know about the X11 backend:

- It uses the input method in XMODIFIERS. If that is not running there are still dead keys and the
  compose key, and it looks again each time a window gets the keyboard.
- They depend on the locale of the user. If there is none it takes C.UTF-8 or en_US.UTF-8.
  The locale of the program itself does not change.
- It tells the input method where the cursor is when typing pauses for 0.1 seconds, because
  Xlib mixes up the keys if that happens while they arrive.
- While a menu is open the keys go to the menu and not to the input method.
- What is composed is in a window next to the cursor, or wherever the input method likes, if that or an
  older Xlib cannot do it in the field, or if the locale of the user is not one with UTF-8.

With SDL3, what is being composed is lost with a click, whatever the input method wants. And if one that uses XIM
sends only the characters that are new, SDL 3.4 puts them in the wrong order until the text is typed.

## Windows with a shape

`window.setShape(.{ .draw = circle })` before `show` makes a window without a frame that
is only there where the function draws; `Shape.fromImage` takes the shape from the
transparency of a picture. It is drawn again when the size changes. The X11 backend
loads libXext when the first shape is needed; without it the window is a
rectangle. See examples/shape.zig.

## Drag and drop

Selected text can be dragged from an Input or a TextDisplay to others, and to and from
other programs. Within one widget it moves, or is copied while ctrl is held; everywhere
else it is copied. The escape key ends it. A FileInput and the file chooser take files
from a file manager, and other fields their names.

A widget takes things by returning true for `.dnd_drag`, which it gets each time the mouse
moves. After that comes either `.dnd_leave` or `.dnd_drop`, with the text in
`app.current.text` and the paths in `app.current.files`. There is no separate paste, as in
FLTK 2. To drag something else out, call `app.startDrag(widget, text)` for `.drag`; unlike
`fltk::dnd()` it returns at once. See examples/drop.zig.

`app.startDragFiles(widget, paths)` does the same for files and directories. Other programs
get their addresses, and are only asked to copy them; those that want text get the paths.
A `FilePreview` does this with its file, also the one in the file chooser, and so do the rows
of the chooser. Where several files can be selected, those are dragged together.

For the rows of a program's own `Browser` or `Table` set its `dragging`. The function in it calls one of the
two above for what is selected; a table has `selectedText` for that. With `multiple` a row must be selected before
it can be dragged, as dragging over others selects them.

### Rows in another order

The user can put rows elsewhere in a `Browser` or `Table` if its `moving` is set. A line shows where they
would go, the rows scroll near the edges, and the escape key ends it. This works with all backends:

```zig
browser.moving = .own_rows; // The rows in browser.items, also from one parent into another.

table.moving = .{ .context = &data, .move = move };
fn move(_: *anyopaque, table: *fltk.Table, to: usize) fltk.app.Error!void {
    try table.moveSelected(Order, orders.items, to);
}
```

- `moveSelected` changes the list and keeps the same rows selected. A program whose rows are not in a list puts them
  in front of the row `to` by itself, and then calls `table.rowsMoved(to)`.
- A browser with a source needs a `move` that does all of that. The mark has the path that the first row gets, as if
  the others were still there. Then call `rowsChanged` and `setCurrent`. `accepts` can refuse places in any browser.
- In a tree the middle of a parent puts rows into it, and a frame shows that. Below the last row of a parent, the mouse farther
  to the outside puts them after the parent.
- Alt with the up and down keys moves the selected rows, too. In a tree, alt with the left key takes them out of their parent,
  and with the right key puts them into the one before them.
- With `multiple` a row must be selected before it can be moved.
- Rows of a table stay where they are while `sorted` is set.
- With both `moving` and `dragging`, the rows are dragged when the mouse leaves the widget.

With SDL 3 nothing can be dragged out of the program, as SDL has no way to do that, and:

- What is dragged is only known when it is dropped, and other programs are told that it is
  taken even where it is not.
- Empty lines in dropped text get lost.
- Very large texts of other programs do not arrive (3 MB did not, 80 kB did).
- With Wayland, things can only be dragged within one window.

## High resolution screens

All places and sizes are in units, and a window has `scaleOf` pixels per unit. Programs
need nothing special: text and shapes are drawn with all pixels, also at scales
like 1.25. What comes in pixels is stretched, unless it says that it has more of them:

```zig
var symbol: fltk.ImageSymbol = .{ .image = image, .density = 2 }; // 64 pixels fill 32 units
patch.setDensity(2); // a NinePatch
```

The scale comes from the system: with X11 from the resource Xft.dpi, where 96 is 1,
in steps of a quarter; with SDL 3 from the display of each window, also when it
changes. `Options.scale` sets another one, and FLTK_SCALING_FACTOR in the environment
goes before both. It is never less than 1.

- The X11 backend reads the scale when it starts, and has one for all monitors.
- At scales between whole numbers, lines of one unit are not all equally thick.
- With Wayland and such a scale, a window whose size gives no whole number of pixels
  may look a bit soft, as the compositor stretches it.
- A Surface of your own needs the `scale` of the window, or it is stretched.

## Backends

src/platform.zig is all that a backend has to implement: fifteen functions, some optional
ones for the scale, shapes, states such as fullscreen, icons, input methods, dragging to other programs and the graphics card, plus a call to `app.dispatch` for each
event and to `app.dragOver`, `app.dragLeave` and `app.dropped` for what comes from them. There are X11 (src/X11.zig), SDL 3
(src/Sdl3.zig) and one without a screen (src/Headless.zig) for tests and
pictures. Others can be passed to `fltk.init` without changing the library. One that can wait for
files too sets `waits_for_files`, takes them from `app.listFiles` and calls `app.filesReady`.

`zig build -Dbackend=x11|sdl3|none` chooses. The default is x11 on Linux and BSD,
and none elsewhere. What to know about SDL 3:

- It was tested on Linux, with X11 and Wayland, but not yet on Windows and macOS.
- With Wayland, menus that are taller than the screen cannot be scrolled, and a
  click on the empty desktop may not close a menu.
- With SDL on X11, a window with a shape needs a compositor. Without one the rest of
  its rectangle is black. The X11 backend does not need one.
- A key that is held while the program starts counts as pressed.
- On X11 this turns off SDL's use of XInput2, which reported some clicks twice.
  Set SDL_VIDEO_X11_XINPUT2=1 in the environment to get it back.

The X11 backend knows separate monitors if libXinerama is there, and otherwise takes them as one.
It ignores X errors in the whole process, as they are normal when
other programs go away. Set your own handler after `fltk.init` to see them.

## Not there yet

- There are Widget, Group, ScrollGroup, TabGroup, TiledGroup,
  WizardGroup, Window, Button (also as a check, radio, light, highlight, repeat or
  return button), Input (also as an output field or for digits), ValueInput, ValueOutput,
  ValueSlider, Slider, Scrollbar, Dial, ThumbWheel, Clock, Picture, GpuView, ProgressBar, ComboBox,
  PackedGroup, BarGroup, StatusBar, Browser, Table, TextDisplay (also as an editor), Menu,
  which is a menu bar, a choice, a menu button, a cycle button or a context menu,
  HelpView, FileInput, AnsiWidget, ColorMap, Label, and the choosers above.
- Images other than PNG, GIF and JPEG, such as BMP and XPM.
- The choosers of the system, such as the one of Windows.
- With the X11 backend, copying or dragging more than the X server takes in one request (it depends on the server,
  often 16 MB) to other programs. Pasting and dropping has no such limit.
- Dragging pictures out that are not files, and dragging to windows
  that only have an XdndProxy, such as some desktops.
- Letters that change with their neighbors in the scripts that are not in the list above, such as Khmer, Burmese,
  Sinhala and Tibetan, whose characters are drawn one by one; forms that a font has for one language only;
  and in AnsiWidget, which draws every character by itself.
- AnsiWidget shows Hebrew and Arabic in the order in which they are stored.
- Dividing lines in Thai and other languages that have no spaces and need a dictionary for that, and hyphens.
  A double click on Chinese or Japanese text selects all of it up to the next space.
- Emoji in colors, and bold or italic letters from fallback fonts, which are always regular.

Left out on purpose: SystemMenuBar, which only does something on macOS and is
called a proof of concept in its own source; forms and GLUT compatibility, the OpenGL widgets (see
[GpuView](#drawing-with-the-graphics-card) instead), old X11 features,
plugins, and the themes of FLTK 2, which are compiled code or .scheme files; [Themes](#themes) are something else.
