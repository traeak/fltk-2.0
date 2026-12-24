// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! FLTK 2 in Zig. See README.md.

pub const app = @import("app.zig");
pub const init = app.init;
pub const deinit = app.deinit;
pub const run = app.run;
/// What was chosen with -Dbackend.
pub const backend = @import("build_options").backend;

pub const Widget = @import("Widget.zig");
pub const Group = @import("Group.zig");
pub const Window = @import("Window.zig");
pub const Button = @import("Button.zig");
pub const Input = @import("Input.zig");
pub const Valuator = @import("Valuator.zig");
pub const Slider = @import("Slider.zig");
pub const Scrollbar = @import("Scrollbar.zig");
pub const ScrollGroup = @import("ScrollGroup.zig");
pub const ScrollArea = @import("ScrollArea.zig");
pub const TabGroup = @import("TabGroup.zig");
pub const TiledGroup = @import("TiledGroup.zig");
pub const ColorChooser = @import("ColorChooser.zig");
pub const ColorMap = @import("ColorMap.zig");
pub const Label = @import("Label.zig");
pub const ComboBox = @import("ComboBox.zig");
pub const PackedGroup = @import("PackedGroup.zig");
pub const BarGroup = @import("BarGroup.zig");
pub const StatusBar = @import("StatusBar.zig");
pub const TextBuffer = @import("TextBuffer.zig");
/// Also the text editor, see its createEditor().
pub const TextDisplay = @import("TextDisplay.zig");
pub const FileChooser = @import("FileChooser.zig");
pub const FileIcon = @import("FileIcon.zig");
pub const FilePreview = @import("FilePreview.zig");
pub const PathBar = @import("PathBar.zig");
pub const FileInput = @import("FileInput.zig");
pub const AnsiWidget = @import("AnsiWidget.zig");
pub const HelpView = @import("HelpView.zig");
pub const HelpDialog = @import("HelpDialog.zig");
/// Messages and questions.
pub const dialog = @import("dialog.zig");
pub const files = @import("files.zig");
pub const Preferences = @import("Preferences.zig");
pub const Browser = @import("Browser.zig");
pub const Table = @import("Table.zig");
pub const walk = @import("walk.zig");
pub const ProgressBar = @import("ProgressBar.zig");
pub const ValueInput = @import("ValueInput.zig");
pub const ValueOutput = @import("ValueOutput.zig");
pub const ValueSlider = @import("ValueSlider.zig");
pub const Dial = @import("Dial.zig");
pub const ThumbWheel = @import("ThumbWheel.zig");
pub const Clock = @import("Clock.zig");
pub const MovingImage = @import("MovingImage.zig");
/// Also moving ones.
pub const Picture = @import("Picture.zig");
pub const WizardGroup = @import("WizardGroup.zig");
/// For drawing with Vulkan and the like.
pub const GpuView = @import("GpuView.zig");
/// Rows and columns, see Group.setLayout.
pub const layout = @import("Layout.zig");
pub const Menu = @import("Menu.zig");
pub const Popup = @import("Popup.zig");
pub const Tooltip = @import("Tooltip.zig");
pub const Item = @import("items.zig").Item;
pub const Submenu = @import("items.zig").Submenu;
pub const Divider = @import("items.zig").Divider;

pub const Style = @import("Style.zig");
pub const Theme = @import("Theme.zig");
pub const Symbol = @import("Symbol.zig");
pub const boxes = @import("boxes.zig");
pub const NinePatch = @import("nine_patch.zig").NinePatch;
pub const NinePatchBox = @import("nine_patch.zig").NinePatchBox;
pub const ImageSymbol = @import("ImageSymbol.zig");
/// Pictures by name, each of them read only once.
pub const SharedImage = @import("SharedImage.zig");
pub const StateImage = @import("StateImage.zig");
pub const TiledImage = @import("TiledImage.zig");
pub const bidi = @import("bidi.zig");
pub const label = @import("label.zig");
pub const LabelType = label.LabelType;

pub const Rectangle = @import("geometry.zig").Rectangle;
pub const Insets = @import("geometry.zig").Insets;
pub const Color = @import("color.zig").Color;
pub const setBackground = @import("color.zig").setBackground;
pub const Flags = @import("flags.zig").Flags;
pub const Font = @import("fonts.zig").Font;
pub const Canvas = @import("Canvas.zig");
pub const Surface = @import("Surface.zig");
pub const png = @import("png.zig");
/// For the frames of a GIF.
pub const gif = @import("gif.zig");
/// Reads PNG, GIF and JPEG.
pub const image = @import("image.zig");

pub const event = @import("event.zig");
pub const Event = event.Event;
pub const platform = @import("platform.zig");
pub const Cursor = platform.Cursor;
/// For a mouse pointer of the program's own.
pub const CursorPicture = platform.CursorPicture;
pub const Headless = @import("Headless.zig");

test {
    @import("std").testing.refAllDecls(@This());
    _ = @import("color.zig");
    _ = @import("fonts.zig");
    _ = @import("digits.zig");
    _ = @import("html.zig");
    _ = @import("line_break.zig");
    _ = bidi;
    _ = @import("shape.zig");
    _ = @import("complex.zig");
    _ = @import("OpenType.zig");
    _ = @import("gif.zig");
    _ = @import("jpeg.zig");
    _ = @import("nine_patch.zig");
    _ = @import("nine_patch_scale.zig");
    // Only what needs no SDL or Xlib.
    _ = @import("Sdl3.zig");
    _ = @import("X11.zig");
    _ = @import("tests.zig");
}
