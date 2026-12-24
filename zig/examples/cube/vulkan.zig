// Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
// Copyright 1998-2011 by Bill Spitzak and others.
// Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
// see COPYING at the top of the repository.

//! Draws the cube with Vulkan, on the window that a GpuView has with the X11 backend. All of it is made again when
//! that window is.

const std = @import("std");
const fltk = @import("fltk");
const c = @import("c");
const Renderer = @This();

pub const shader_formats = 0;

const Error = fltk.app.Error;
const most_images = 16;
/// In seconds.
const retry = 0.005;

instance: c.VkInstance = null,
surface: c.VkSurfaceKHR = null,
gpu: c.VkPhysicalDevice = null,
family: u32 = 0,
device: c.VkDevice = null,
queue: c.VkQueue = null,
format: c.VkSurfaceFormatKHR = .{},
mode: c.VkPresentModeKHR = c.VK_PRESENT_MODE_FIFO_KHR,
pass: c.VkRenderPass = null,
layout: c.VkPipelineLayout = null,
pipeline: c.VkPipeline = null,
pool: c.VkCommandPool = null,
commands: c.VkCommandBuffer = null,
/// The last picture has been drawn.
done: c.VkFence = null,
acquired: c.VkSemaphore = null,

swapchain: c.VkSwapchainKHR = null,
size: c.VkExtent2D = .{},
/// What the view had then.
wanted: [2]u32 = .{ 0, 0 },
views: [most_images]c.VkImageView = @splat(null),
frames: [most_images]c.VkFramebuffer = @splat(null),
/// One for each image, as nothing else tells when it has been shown.
drawn: [most_images]c.VkSemaphore = @splat(null),

/// Never waits for the screen: if the last picture is not done or no image is free it tries again soon.
pub fn draw(r: *Renderer, view: *fltk.GpuView, target: fltk.GpuView.Target, turned: [4]f32) Error!void {
    const w = switch (target.on) {
        .texture => return,
        .window => |w| w,
    };
    if (r.pipeline == null) try r.start(w);
    const last = c.vkGetFenceStatus(r.device, r.done);
    if (last == c.VK_NOT_READY) return view.redrawAfter(retry);
    try check(last);
    if (r.swapchain == null or r.wanted[0] != target.width or r.wanted[1] != target.height) try r.resize(target);
    var image: u32 = 0;
    for (0..2) |_| {
        const result = c.vkAcquireNextImageKHR(r.device, r.swapchain, 0, r.acquired, null, &image);
        if (result == c.VK_ERROR_OUT_OF_DATE_KHR) {
            try r.resize(target);
            continue;
        }
        if (result == c.VK_TIMEOUT or result == c.VK_NOT_READY) return view.redrawAfter(retry);
        if (result != c.VK_SUBOPTIMAL_KHR) try check(result);
        break;
    } else return view.redrawAfter(retry);

    try check(c.vkResetFences(r.device, 1, &r.done));
    try check(c.vkBeginCommandBuffer(r.commands, &.{
        .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
        .flags = c.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,
    }));
    const background: c.VkClearValue = .{ .color = .{ .float32 = .{ 0.12, 0.13, 0.16, 1 } } };
    c.vkCmdBeginRenderPass(r.commands, &.{
        .sType = c.VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO,
        .renderPass = r.pass,
        .framebuffer = r.frames[image],
        .renderArea = .{ .extent = r.size },
        .clearValueCount = 1,
        .pClearValues = &background,
    }, c.VK_SUBPASS_CONTENTS_INLINE);
    const height: f32 = @floatFromInt(r.size.height);
    // Upside down, so that y goes up as with SDL.
    c.vkCmdSetViewport(r.commands, 0, 1, &.{ .y = height, .width = @floatFromInt(r.size.width), .height = -height, .maxDepth = 1 });
    c.vkCmdSetScissor(r.commands, 0, 1, &.{ .extent = r.size });
    c.vkCmdBindPipeline(r.commands, c.VK_PIPELINE_BIND_POINT_GRAPHICS, r.pipeline);
    c.vkCmdPushConstants(r.commands, r.layout, c.VK_SHADER_STAGE_VERTEX_BIT, 0, @sizeOf([4]f32), &turned);
    c.vkCmdDraw(r.commands, 36, 1, 0, 0);
    c.vkCmdEndRenderPass(r.commands);
    try check(c.vkEndCommandBuffer(r.commands));

    const waits_at: c.VkPipelineStageFlags = c.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    try check(c.vkQueueSubmit(r.queue, 1, &.{
        .sType = c.VK_STRUCTURE_TYPE_SUBMIT_INFO,
        .waitSemaphoreCount = 1,
        .pWaitSemaphores = &r.acquired,
        .pWaitDstStageMask = &waits_at,
        .commandBufferCount = 1,
        .pCommandBuffers = &r.commands,
        .signalSemaphoreCount = 1,
        .pSignalSemaphores = &r.drawn[image],
    }, r.done));
    const shown = c.vkQueuePresentKHR(r.queue, &.{
        .sType = c.VK_STRUCTURE_TYPE_PRESENT_INFO_KHR,
        .waitSemaphoreCount = 1,
        .pWaitSemaphores = &r.drawn[image],
        .swapchainCount = 1,
        .pSwapchains = &r.swapchain,
        .pImageIndices = &image,
    });
    if (shown == c.VK_ERROR_OUT_OF_DATE_KHR) {
        r.wanted = .{ 0, 0 };
        try view.redrawAfter(retry);
    } else if (shown != c.VK_SUBOPTIMAL_KHR) try check(shown);
}

fn start(r: *Renderer, w: fltk.GpuView.NativeWindow) Error!void {
    // It may have failed half way the last time.
    r.close();
    const extensions = [_][*c]const u8{ "VK_KHR_surface", "VK_KHR_xlib_surface" };
    try check(c.vkCreateInstance(&.{
        .sType = c.VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
        // 1.1 allows a viewport that is upside down.
        .pApplicationInfo = &.{ .sType = c.VK_STRUCTURE_TYPE_APPLICATION_INFO, .apiVersion = 1 << 22 | 1 << 12 },
        .enabledExtensionCount = extensions.len,
        .ppEnabledExtensionNames = &extensions,
    }, null, &r.instance));
    try check(c.vkCreateXlibSurfaceKHR(r.instance, &.{
        .sType = c.VK_STRUCTURE_TYPE_XLIB_SURFACE_CREATE_INFO_KHR,
        .dpy = @ptrCast(@alignCast(w.display)),
        .window = w.id,
    }, null, &r.surface));
    try r.choose();
    const device_extensions = [_][*c]const u8{"VK_KHR_swapchain"};
    const priority: f32 = 1;
    try check(c.vkCreateDevice(r.gpu, &.{
        .sType = c.VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
        .queueCreateInfoCount = 1,
        .pQueueCreateInfos = &.{
            .sType = c.VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
            .queueFamilyIndex = r.family,
            .queueCount = 1,
            .pQueuePriorities = &priority,
        },
        .enabledExtensionCount = device_extensions.len,
        .ppEnabledExtensionNames = &device_extensions,
    }, null, &r.device));
    c.vkGetDeviceQueue(r.device, r.family, 0, &r.queue);
    try check(c.vkCreateCommandPool(r.device, &.{
        .sType = c.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
        .flags = c.VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT,
        .queueFamilyIndex = r.family,
    }, null, &r.pool));
    try check(c.vkAllocateCommandBuffers(r.device, &.{
        .sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
        .commandPool = r.pool,
        .commandBufferCount = 1,
    }, &r.commands));
    try check(c.vkCreateFence(r.device, &.{ .sType = c.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO, .flags = c.VK_FENCE_CREATE_SIGNALED_BIT }, null, &r.done));
    try check(c.vkCreateSemaphore(r.device, &.{ .sType = c.VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO }, null, &r.acquired));
    for (&r.drawn) |*s| try check(c.vkCreateSemaphore(r.device, &.{ .sType = c.VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO }, null, s));
    try r.makePipeline();
}

/// The first one that can draw and show it here.
fn choose(r: *Renderer) Error!void {
    var gpus: [8]c.VkPhysicalDevice = @splat(null);
    var count: u32 = gpus.len;
    const listed = c.vkEnumeratePhysicalDevices(r.instance, &count, &gpus);
    if (listed != c.VK_INCOMPLETE) try check(listed);
    for (gpus[0..count]) |gpu| {
        var families: [16]c.VkQueueFamilyProperties = undefined;
        var n: u32 = families.len;
        c.vkGetPhysicalDeviceQueueFamilyProperties(gpu, &n, &families);
        for (families[0..n], 0..) |f, i| {
            var can_show: c.VkBool32 = c.VK_FALSE;
            _ = c.vkGetPhysicalDeviceSurfaceSupportKHR(gpu, @intCast(i), r.surface, &can_show);
            if (can_show == c.VK_FALSE or f.queueFlags & c.VK_QUEUE_GRAPHICS_BIT == 0) continue;
            var formats: [64]c.VkSurfaceFormatKHR = undefined;
            var m: u32 = formats.len;
            _ = c.vkGetPhysicalDeviceSurfaceFormatsKHR(gpu, r.surface, &m, &formats);
            if (m == 0) continue;
            r.format = for (formats[0..m]) |v| {
                // The colors of the shader are for this one.
                if (v.format == c.VK_FORMAT_B8G8R8A8_UNORM) break v;
            } else formats[0];
            var modes: [16]c.VkPresentModeKHR = undefined;
            var k: u32 = modes.len;
            _ = c.vkGetPhysicalDeviceSurfacePresentModesKHR(gpu, r.surface, &k, &modes);
            // A new picture replaces one that still waits for the screen, so that closing and resizing need not wait for
            // those. All systems have the other one.
            const best: c.VkPresentModeKHR = c.VK_PRESENT_MODE_MAILBOX_KHR;
            r.mode = if (std.mem.indexOfScalar(c.VkPresentModeKHR, modes[0..k], best) != null) best else c.VK_PRESENT_MODE_FIFO_KHR;
            r.gpu = gpu;
            r.family = @intCast(i);
            return;
        }
    }
    std.debug.print("Vulkan: nothing can draw on this window\n", .{});
    return error.BackendFailed;
}

fn makePipeline(r: *Renderer) Error!void {
    try check(c.vkCreateRenderPass(r.device, &.{
        .sType = c.VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO,
        .attachmentCount = 1,
        .pAttachments = &.{
            .format = r.format.format,
            .samples = c.VK_SAMPLE_COUNT_1_BIT,
            .loadOp = c.VK_ATTACHMENT_LOAD_OP_CLEAR,
            .storeOp = c.VK_ATTACHMENT_STORE_OP_STORE,
            .stencilLoadOp = c.VK_ATTACHMENT_LOAD_OP_DONT_CARE,
            .stencilStoreOp = c.VK_ATTACHMENT_STORE_OP_DONT_CARE,
            .initialLayout = c.VK_IMAGE_LAYOUT_UNDEFINED,
            .finalLayout = c.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR,
        },
        .subpassCount = 1,
        .pSubpasses = &.{
            .pipelineBindPoint = c.VK_PIPELINE_BIND_POINT_GRAPHICS,
            .colorAttachmentCount = 1,
            .pColorAttachments = &.{ .attachment = 0, .layout = c.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL },
        },
        .dependencyCount = 1,
        .pDependencies = &.{
            .srcSubpass = c.VK_SUBPASS_EXTERNAL,
            .dstSubpass = 0,
            .srcStageMask = c.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
            .dstStageMask = c.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
            .dstAccessMask = c.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
        },
    }, null, &r.pass));
    try check(c.vkCreatePipelineLayout(r.device, &.{
        .sType = c.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,
        .pushConstantRangeCount = 1,
        .pPushConstantRanges = &.{ .stageFlags = c.VK_SHADER_STAGE_VERTEX_BIT, .size = @sizeOf([4]f32) },
    }, null, &r.layout));
    const code = struct {
        const vertex align(4) = @embedFile("cube_push.vert.spv").*;
        const fragment align(4) = @embedFile("cube.frag.spv").*;
    };
    const vertex = try r.shader(&code.vertex);
    defer c.vkDestroyShaderModule(r.device, vertex, null);
    const fragment = try r.shader(&code.fragment);
    defer c.vkDestroyShaderModule(r.device, fragment, null);
    const stages = [_]c.VkPipelineShaderStageCreateInfo{
        .{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = c.VK_SHADER_STAGE_VERTEX_BIT, .module = vertex, .pName = "main" },
        .{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = c.VK_SHADER_STAGE_FRAGMENT_BIT, .module = fragment, .pName = "main" },
    };
    const dynamic = [_]c.VkDynamicState{ c.VK_DYNAMIC_STATE_VIEWPORT, c.VK_DYNAMIC_STATE_SCISSOR };
    try check(c.vkCreateGraphicsPipelines(r.device, null, 1, &.{
        .sType = c.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO,
        .stageCount = stages.len,
        .pStages = &stages,
        .pVertexInputState = &.{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO },
        .pInputAssemblyState = &.{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO,
            .topology = c.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST,
        },
        .pViewportState = &.{ .sType = c.VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO, .viewportCount = 1, .scissorCount = 1 },
        .pRasterizationState = &.{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
            .polygonMode = c.VK_POLYGON_MODE_FILL,
            // Enough for a single cube: what is behind it cannot be seen anyway.
            .cullMode = c.VK_CULL_MODE_BACK_BIT,
            .frontFace = c.VK_FRONT_FACE_COUNTER_CLOCKWISE,
            .lineWidth = 1,
        },
        .pMultisampleState = &.{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO,
            .rasterizationSamples = c.VK_SAMPLE_COUNT_1_BIT,
        },
        .pColorBlendState = &.{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO,
            .attachmentCount = 1,
            .pAttachments = &.{ .colorWriteMask = 15 },
        },
        .pDynamicState = &.{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO,
            .dynamicStateCount = dynamic.len,
            .pDynamicStates = &dynamic,
        },
        .layout = r.layout,
        .renderPass = r.pass,
    }, null, &r.pipeline));
}

fn shader(r: *Renderer, code: []align(4) const u8) Error!c.VkShaderModule {
    var module: c.VkShaderModule = null;
    try check(c.vkCreateShaderModule(r.device, &.{
        .sType = c.VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
        .codeSize = code.len,
        .pCode = @ptrCast(code.ptr),
    }, null, &module));
    return module;
}

fn resize(r: *Renderer, target: fltk.GpuView.Target) Error!void {
    try check(c.vkDeviceWaitIdle(r.device));
    var can: c.VkSurfaceCapabilitiesKHR = .{};
    try check(c.vkGetPhysicalDeviceSurfaceCapabilitiesKHR(r.gpu, r.surface, &can));
    const old = r.swapchain;
    r.forgetImages();
    r.swapchain = null;
    defer c.vkDestroySwapchainKHR(r.device, old, null);
    r.size = can.currentExtent;
    try check(c.vkCreateSwapchainKHR(r.device, &.{
        .sType = c.VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,
        .surface = r.surface,
        .minImageCount = can.minImageCount,
        .imageFormat = r.format.format,
        .imageColorSpace = r.format.colorSpace,
        .imageExtent = r.size,
        .imageArrayLayers = 1,
        .imageUsage = c.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT,
        .preTransform = can.currentTransform,
        .compositeAlpha = c.VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR,
        .presentMode = r.mode,
        .clipped = c.VK_TRUE,
        .oldSwapchain = old,
    }, null, &r.swapchain));
    var images: [most_images]c.VkImage = @splat(null);
    var count: u32 = images.len;
    try check(c.vkGetSwapchainImagesKHR(r.device, r.swapchain, &count, &images));
    for (images[0..count], r.views[0..count], r.frames[0..count]) |image, *view, *frame| {
        try check(c.vkCreateImageView(r.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
            .image = image,
            .viewType = c.VK_IMAGE_VIEW_TYPE_2D,
            .format = r.format.format,
            .subresourceRange = .{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .levelCount = 1, .layerCount = 1 },
        }, null, view));
        try check(c.vkCreateFramebuffer(r.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO,
            .renderPass = r.pass,
            .attachmentCount = 1,
            .pAttachments = view,
            .width = r.size.width,
            .height = r.size.height,
            .layers = 1,
        }, null, frame));
    }
    r.wanted = .{ target.width, target.height };
}

fn forgetImages(r: *Renderer) void {
    for (&r.frames) |*f| {
        c.vkDestroyFramebuffer(r.device, f.*, null);
        f.* = null;
    }
    for (&r.views) |*v| {
        c.vkDestroyImageView(r.device, v.*, null);
        v.* = null;
    }
}

/// The window goes away.
pub fn close(r: *Renderer) void {
    if (r.device != null) {
        _ = c.vkDeviceWaitIdle(r.device);
        r.forgetImages();
        c.vkDestroySwapchainKHR(r.device, r.swapchain, null);
        for (r.drawn) |s| c.vkDestroySemaphore(r.device, s, null);
        c.vkDestroySemaphore(r.device, r.acquired, null);
        c.vkDestroyFence(r.device, r.done, null);
        c.vkDestroyCommandPool(r.device, r.pool, null);
        c.vkDestroyPipeline(r.device, r.pipeline, null);
        c.vkDestroyPipelineLayout(r.device, r.layout, null);
        c.vkDestroyRenderPass(r.device, r.pass, null);
        c.vkDestroyDevice(r.device, null);
    }
    if (r.instance != null) {
        c.vkDestroySurfaceKHR(r.instance, r.surface, null);
        c.vkDestroyInstance(r.instance, null);
    }
    r.* = .{};
}

fn check(result: c.VkResult) Error!void {
    if (result == c.VK_SUCCESS) return;
    std.debug.print("Vulkan: error {d}\n", .{result});
    return error.BackendFailed;
}
