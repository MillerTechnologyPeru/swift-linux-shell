//
//  capture.c
//  swift-linux-shell
//
//  A picture of a window, for the dock's previews: the window's frame
//  scaled into pixels the dock gave.
//
//  The window may be hidden, as a minimized one is, so it isn't drawn by
//  the renderer onto a screen and read back. Each buffer of the window's
//  tree is read where it is, a surface's from its texture and the title
//  bar's from its own pixels, and scaled down here by averaging. That's
//  slow next to the renderer, and fine for a picture taken now and then.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <drm_fourcc.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <wlr/render/wlr_texture.h>
#include <wlr/types/wlr_buffer.h>
#include <wlr/types/wlr_compositor.h>
#include "server.h"

/// The window's frame in its tree's coordinates: the title bar, if the
/// compositor draws one, and the content.
static bool frame_box(CWLToplevel *toplevel, struct wlr_box *frame) {
    struct wlr_box geometry;
    cwl_toplevel_content_box(toplevel, &geometry);
    int height = geometry.height + (toplevel->title_bar ? toplevel->title_bar_height : 0);
    if (!toplevel->mapped || geometry.width <= 0 || height <= 0) {
        return false;
    }
    *frame = (struct wlr_box){ geometry.x, geometry.y, geometry.width, height };
    return true;
}

bool cwl_toplevel_capture_size(CWLToplevel *toplevel, int max_width, int max_height, int *width, int *height) {
    struct wlr_box frame;
    if (max_width <= 0 || max_height <= 0 || !frame_box(toplevel, &frame)) {
        return false;
    }
    double scale = fmin(fmin((double)max_width / frame.width, (double)max_height / frame.height), 1);
    *width = (int)fmax(1, lround(frame.width * scale));
    *height = (int)fmax(1, lround(frame.height * scale));
    return true;
}

/// What's being drawn into.
struct capture {
    uint8_t *pixels;
    int width, height;
    size_t stride;
    /// From the frame's points to pixels.
    double scale_x, scale_y;
};

/// A buffer's pixels as they're read: four bytes each, blue first.
struct source {
    const uint8_t *pixels;
    int width, height;
    size_t stride;
    /// Whether the fourth byte is alpha, or nothing.
    bool has_alpha;
    /// Whether red is first and blue third.
    bool red_first;
};

/// Draws a source, placed at a rectangle of the frame, over what's there.
static void draw_source(struct capture *capture, struct source *source, struct wlr_fbox from,
                        double x, double y, double width, double height) {
    if (width <= 0 || height <= 0 || from.width <= 0 || from.height <= 0) {
        return;
    }
    int left = (int)fmax(0, floor(x * capture->scale_x));
    int top = (int)fmax(0, floor(y * capture->scale_y));
    int right = (int)fmin(capture->width, ceil((x + width) * capture->scale_x));
    int bottom = (int)fmin(capture->height, ceil((y + height) * capture->scale_y));
    // From pixels of the picture to pixels of the source.
    double step_x = from.width / (width * capture->scale_x);
    double step_y = from.height / (height * capture->scale_y);
    for (int py = top; py < bottom; py++) {
        int sy0 = (int)floor(from.y + (py - y * capture->scale_y) * step_y);
        int sy1 = (int)ceil(from.y + (py + 1 - y * capture->scale_y) * step_y);
        sy0 = sy0 < 0 ? 0 : sy0;
        sy1 = sy1 > source->height ? source->height : sy1;
        if (sy1 <= sy0) {
            continue;
        }
        uint8_t *row = capture->pixels + py * capture->stride;
        for (int px = left; px < right; px++) {
            int sx0 = (int)floor(from.x + (px - x * capture->scale_x) * step_x);
            int sx1 = (int)ceil(from.x + (px + 1 - x * capture->scale_x) * step_x);
            sx0 = sx0 < 0 ? 0 : sx0;
            sx1 = sx1 > source->width ? source->width : sx1;
            if (sx1 <= sx0) {
                continue;
            }
            // The average of the source's pixels this one covers.
            uint32_t sum[4] = { 0 };
            for (int sy = sy0; sy < sy1; sy++) {
                const uint8_t *pixel = source->pixels + sy * source->stride + (size_t)sx0 * 4;
                for (int sx = sx0; sx < sx1; sx++, pixel += 4) {
                    sum[0] += pixel[0];
                    sum[1] += pixel[1];
                    sum[2] += pixel[2];
                    sum[3] += source->has_alpha ? pixel[3] : 255;
                }
            }
            uint32_t count = (uint32_t)((sx1 - sx0) * (sy1 - sy0));
            uint32_t blue = sum[source->red_first ? 2 : 0] / count;
            uint32_t green = sum[1] / count;
            uint32_t red = sum[source->red_first ? 0 : 2] / count;
            uint32_t alpha = sum[3] / count;
            // Over what's there, both premultiplied.
            uint8_t *out = row + (size_t)px * 4;
            uint32_t rest = 255 - alpha;
            out[0] = (uint8_t)fmin(255, blue + out[0] * rest / 255);
            out[1] = (uint8_t)fmin(255, green + out[1] * rest / 255);
            out[2] = (uint8_t)fmin(255, red + out[2] * rest / 255);
            out[3] = (uint8_t)fmin(255, alpha + out[3] * rest / 255);
        }
    }
}

/// Draws one buffer of the tree, at a place in the frame.
static void draw_buffer(struct capture *capture, struct wlr_scene_buffer *scene_buffer, int x, int y) {
    if (!scene_buffer->buffer) {
        return;
    }
    int width = scene_buffer->dst_width > 0 ? scene_buffer->dst_width : scene_buffer->buffer->width;
    int height = scene_buffer->dst_height > 0 ? scene_buffer->dst_height : scene_buffer->buffer->height;
    struct wlr_fbox from = scene_buffer->src_box;

    // A surface's pixels are the renderer's: read back from its texture.
    struct wlr_scene_surface *scene_surface = wlr_scene_surface_try_from_buffer(scene_buffer);
    struct wlr_texture *texture = scene_surface ? wlr_surface_get_texture(scene_surface->surface) : NULL;
    if (texture) {
        size_t stride = (size_t)texture->width * 4;
        uint8_t *pixels = malloc(stride * texture->height);
        if (!pixels) {
            return;
        }
        struct wlr_texture_read_pixels_options options = {
            .data = pixels,
            .format = DRM_FORMAT_ARGB8888,
            .stride = (uint32_t)stride,
        };
        if (wlr_texture_read_pixels(texture, &options)) {
            struct source source = {
                .pixels = pixels,
                .width = (int)texture->width,
                .height = (int)texture->height,
                .stride = stride,
                .has_alpha = true,
            };
            if (from.width <= 0 || from.height <= 0) {
                from = (struct wlr_fbox){ 0, 0, source.width, source.height };
            }
            draw_source(capture, &source, from, x, y, width, height);
        }
        free(pixels);
        return;
    }

    // The compositor's own buffers, such as the title bar, are in memory.
    void *data;
    uint32_t format;
    size_t stride;
    if (!wlr_buffer_begin_data_ptr_access(scene_buffer->buffer, WLR_BUFFER_DATA_PTR_ACCESS_READ, &data, &format, &stride)) {
        return;
    }
    if (format == DRM_FORMAT_ARGB8888 || format == DRM_FORMAT_XRGB8888
        || format == DRM_FORMAT_ABGR8888 || format == DRM_FORMAT_XBGR8888) {
        struct source source = {
            .pixels = data,
            .width = scene_buffer->buffer->width,
            .height = scene_buffer->buffer->height,
            .stride = stride,
            .has_alpha = format == DRM_FORMAT_ARGB8888 || format == DRM_FORMAT_ABGR8888,
            .red_first = format == DRM_FORMAT_ABGR8888 || format == DRM_FORMAT_XBGR8888,
        };
        if (from.width <= 0 || from.height <= 0) {
            from = (struct wlr_fbox){ 0, 0, source.width, source.height };
        }
        draw_source(capture, &source, from, x, y, width, height);
    }
    wlr_buffer_end_data_ptr_access(scene_buffer->buffer);
}

/// Draws a tree's children, lowest first, with the tree at a place in the
/// frame.
static void draw_tree(struct capture *capture, CWLToplevel *toplevel, struct wlr_scene_tree *tree, int x, int y) {
    struct wlr_scene_node *node;
    wl_list_for_each(node, &tree->children, link) {
        if (!node->enabled || (toplevel->shadow && node == &toplevel->shadow->node)) {
            continue;
        }
        if (node->type == WLR_SCENE_NODE_TREE) {
            draw_tree(capture, toplevel, wlr_scene_tree_from_node(node), x + node->x, y + node->y);
        } else if (node->type == WLR_SCENE_NODE_BUFFER) {
            draw_buffer(capture, wlr_scene_buffer_from_node(node), x + node->x, y + node->y);
        }
    }
}

bool cwl_toplevel_capture(CWLToplevel *toplevel, uint8_t *pixels, int width, int height, size_t stride) {
    struct wlr_box frame;
    if (width <= 0 || height <= 0 || stride < (size_t)width * 4 || !frame_box(toplevel, &frame)) {
        return false;
    }
    for (int row = 0; row < height; row++) {
        memset(pixels + row * stride, 0, (size_t)width * 4);
    }
    struct capture capture = {
        .pixels = pixels,
        .width = width,
        .height = height,
        .stride = stride,
        .scale_x = (double)width / frame.width,
        .scale_y = (double)height / frame.height,
    };
    // The tree itself is hidden while the window is minimized: only what's
    // in it is asked whether it shows.
    draw_tree(&capture, toplevel, toplevel->scene_tree, -frame.x, -frame.y);
    return true;
}

#endif
