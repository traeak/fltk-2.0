// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! A help window. Shows the file that is given, or else a page of its own.

const std = @import("std");
const fltk = @import("fltk");
const common = @import("common.zig");

const page =
    \\<html><head><title>What HelpView can show</title></head>
    \\<body bgcolor="#fffff4">
    \\<h1 align=center>What HelpView can show</h1>
    \\<p>Text with <b>bold</b>, <i>italic</i>, <u>underlined</u> and <tt>fixed</tt> parts, in
    \\<font color=maroon>other</font> <font color=green>colors</font>, <font size=5>sizes</font> and
    \\<font face=helvetica>fonts</font>. Lines are broken where the window ends. There are links to
    \\<a href="#tables">places in the page</a> and to <a href="missing.html">other files</a>,
    \\characters such as &copy;, &eacute;, &frac12; and &#8364;, and a<br>line break.</p>
    \\<h2>Lists</h2>
    \\<ul><li>One<li>Two, which is long enough that it goes on in the next line if the window is
    \\as wide as it is in the beginning<ol><li>First<li>Second</ol><li>Three</ul>
    \\<dl><dt>Term<dd>What it means</dl>
    \\<hr>
    \\<h2><a name=tables>Tables</a></h2>
    \\<center><table border=1 cellpadding=5>
    \\<tr bgcolor=#d8e4f0><th>Key<th>What it does<th>Since
    \\<tr><td><tt>Space</tt><td>Scrolls by a page<td align=right>1.0
    \\<tr><td><tt>Home</tt><td>Goes to the top, however long the page is, and stays there<td align=right>2.0
    \\<tr><td colspan=3 align=center bgcolor=silver>A cell in all columns
    \\</table></center>
    \\<h3>Text as it is</h3>
    \\<pre>
    \\for (pages) |p| {
    \\    show(p);
    \\}
    \\</pre>
    \\<p align=right>An image that is not there: <img src=no.png alt="a picture"></p>
    \\</body></html>
;

pub fn main(process: std.process.Init) !void {
    try common.init(process);
    defer fltk.deinit();
    const args = try process.minimal.args.toSlice(process.arena.allocator());
    const help: *fltk.HelpDialog = try .create();
    defer help.destroy();
    if (args.len > 1 and args[1][0] != '-') {
        try help.load(args[1]);
    } else {
        try help.setText(page);
    }
    help.view.rows = 34;
    try common.run(help.window);
}
