// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! The same as test/hello.cxx.

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const window: *fltk.Window = try .create(300, 180, "hello");
    defer window.destroy();
    const box: *fltk.Widget = try .create(&window.group, .init(20, 40, 260, 100), "Hello, World!");
    try box.setStyle(.box, &fltk.boxes.up.symbol);
    try box.setStyle(.label_font, .helvetica_bold_italic);
    try box.setStyle(.label_size, 36);
    try box.setStyle(.label_type, .shadow);
    try common.run(window);
}
