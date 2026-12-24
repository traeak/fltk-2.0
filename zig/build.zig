// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

const std = @import("std");

const Backend = enum {
    x11,
    sdl3,
    /// Programs have to pass one to fltk.init.
    none,
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const backend = b.option(Backend, "backend", "What shows the windows (default: x11 on Linux and BSD, or else none)") orelse
        switch (target.result.os.tag) {
            .linux, .freebsd, .openbsd, .netbsd, .dragonfly, .illumos => Backend.x11,
            else => .none,
        };
    const options = b.addOptions();
    options.addOption(Backend, "backend", backend);
    const fltk = b.addModule("fltk", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = if (backend != .none) true else null,
    });
    fltk.addOptions("build_options", options);
    switch (backend) {
        .x11 => fltk.linkSystemLibrary("X11", .{ .use_pkg_config = .no }),
        .sdl3 => fltk.linkSystemLibrary("SDL3", .{
            .use_pkg_config = if (target.result.os.tag == .linux) .no else .yes,
        }),
        .none => {},
    }

    for ([_][]const u8{ "hello", "button", "nine_patch", "theme", "widgets", "controls", "browser", "table", "tiles", "choosers", "bars", "editor", "dials", "help", "terminal", "shape", "window", "settings", "loop", "pictures", "moving", "drop", "right_to_left", "gpu" }) |name| {
        const exe = b.addExecutable(.{
            .name = name,
            .root_module = b.createModule(.{
                .root_source_file = b.path(b.fmt("examples/{s}.zig", .{name})),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "fltk", .module = fltk }},
            }),
        });
        b.installArtifact(exe);
        const run = b.addRunArtifact(exe);
        run.addPassthruArgs();
        b.step(b.fmt("run-{s}", .{name}), b.fmt("Run the {s} example", .{name})).dependOn(&run.step);
    }

    // Needs headers that the others do not, so it is only built when asked for.
    if (backend != .none) {
        const headers = b.addTranslateC(.{
            .root_source_file = b.path(if (backend == .x11) "examples/cube/vulkan.h" else "examples/cube/sdl.h"),
            .target = target,
            .optimize = optimize,
        });
        headers.linkSystemLibrary(if (backend == .x11) "vulkan" else "SDL3", .{
            .use_pkg_config = if (target.result.os.tag == .linux) .no else .yes,
        });
        const cube = b.addExecutable(.{
            .name = "cube",
            .root_module = b.createModule(.{
                .root_source_file = b.path("examples/cube.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{ .{ .name = "fltk", .module = fltk }, .{ .name = "c", .module = headers.createModule() } },
            }),
        });
        b.step("cube", "Build the cube example, which needs the headers of Vulkan or SDL 3").dependOn(&b.addInstallArtifact(cube, .{}).step);
        const run = b.addRunArtifact(cube);
        run.addPassthruArgs();
        b.step("run-cube", "Run the cube example").dependOn(&run.step);
    }

    const tests = b.addTest(.{ .root_module = fltk });
    b.step("test", "Run the tests; they need no display").dependOn(&b.addRunArtifact(tests).step);
}
