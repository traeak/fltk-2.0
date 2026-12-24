// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Draws the cube with SDL's GPU functions.

const std = @import("std");
const fltk = @import("fltk");
const c = @import("c");
const Renderer = @This();

/// Those that there are shaders for. On Windows this needs a driver for Vulkan, as Direct3D has other ones.
pub const shader_formats = c.SDL_GPU_SHADERFORMAT_SPIRV | c.SDL_GPU_SHADERFORMAT_MSL;

const Error = fltk.app.Error;

device: ?*c.SDL_GPUDevice = null,
pipeline: ?*c.SDL_GPUGraphicsPipeline = null,

pub fn draw(r: *Renderer, _: *fltk.GpuView, target: fltk.GpuView.Target, turned: [4]f32) Error!void {
    const t = switch (target.on) {
        .texture => |t| t,
        .window => return,
    };
    if (r.pipeline == null) try r.start(@ptrCast(t.device), t.format);
    const commands: *c.SDL_GPUCommandBuffer = @ptrCast(t.commands);
    c.SDL_PushGPUVertexUniformData(commands, 0, &turned, @sizeOf([4]f32));
    const color: c.SDL_GPUColorTargetInfo = .{
        .texture = @ptrCast(t.texture),
        .clear_color = .{ .r = 0.12, .g = 0.13, .b = 0.16, .a = 1 },
        .load_op = c.SDL_GPU_LOADOP_CLEAR,
        .store_op = c.SDL_GPU_STOREOP_STORE,
    };
    const pass = c.SDL_BeginGPURenderPass(commands, &color, 1, null) orelse return failed();
    c.SDL_BindGPUGraphicsPipeline(pass, r.pipeline);
    c.SDL_DrawGPUPrimitives(pass, 36, 1, 0, 0);
    c.SDL_EndGPURenderPass(pass);
}

fn start(r: *Renderer, device: *c.SDL_GPUDevice, format: c_uint) Error!void {
    const is_metal = c.SDL_GetGPUShaderFormats(device) & c.SDL_GPU_SHADERFORMAT_MSL != 0;
    const metal = @embedFile("cube.metal");
    const vertex = try shader(device, if (is_metal) metal else @embedFile("cube.vert.spv"), .{
        .entrypoint = if (is_metal) "corner_main" else "main",
        .format = if (is_metal) c.SDL_GPU_SHADERFORMAT_MSL else c.SDL_GPU_SHADERFORMAT_SPIRV,
        .stage = c.SDL_GPU_SHADERSTAGE_VERTEX,
        .num_uniform_buffers = 1,
    });
    // The pipeline keeps what it needs of them.
    defer c.SDL_ReleaseGPUShader(device, vertex);
    const fragment = try shader(device, if (is_metal) metal else @embedFile("cube.frag.spv"), .{
        .entrypoint = if (is_metal) "pixel_main" else "main",
        .format = if (is_metal) c.SDL_GPU_SHADERFORMAT_MSL else c.SDL_GPU_SHADERFORMAT_SPIRV,
        .stage = c.SDL_GPU_SHADERSTAGE_FRAGMENT,
    });
    defer c.SDL_ReleaseGPUShader(device, fragment);
    const color: c.SDL_GPUColorTargetDescription = .{ .format = format };
    r.pipeline = c.SDL_CreateGPUGraphicsPipeline(device, &.{
        .vertex_shader = vertex,
        .fragment_shader = fragment,
        .primitive_type = c.SDL_GPU_PRIMITIVETYPE_TRIANGLELIST,
        // Enough for a single cube: what is behind it cannot be seen anyway.
        .rasterizer_state = .{ .cull_mode = c.SDL_GPU_CULLMODE_BACK, .front_face = c.SDL_GPU_FRONTFACE_COUNTER_CLOCKWISE, .enable_depth_clip = true },
        .target_info = .{ .color_target_descriptions = &color, .num_color_targets = 1 },
    }) orelse return failed();
    r.device = device;
}

fn shader(device: *c.SDL_GPUDevice, code: []const u8, info: c.SDL_GPUShaderCreateInfo) Error!*c.SDL_GPUShader {
    var all = info;
    all.code = code.ptr;
    all.code_size = code.len;
    return c.SDL_CreateGPUShader(device, &all) orelse return failed();
}

fn failed() Error {
    std.debug.print("SDL: {s}\n", .{c.SDL_GetError()});
    return error.BackendFailed;
}

pub fn close(r: *Renderer) void {
    if (r.pipeline) |p| c.SDL_ReleaseGPUGraphicsPipeline(r.device, p);
    r.* = .{};
}
