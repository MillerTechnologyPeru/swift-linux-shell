//
//  capture.c
//  swift-linux-shell
//
//  Pictures of windows and screens: for the dock's previews, a window's
//  frame scaled into pixels the dock gave, and for screenshots, a window
//  or a whole screen.
//
//  The window may be hidden, as a minimized one is, so it isn't drawn by
//  the renderer onto a screen and read back. Each buffer of the window's
//  tree is read where it is, a surface's from its texture and the title
//  bar's from its own pixels, and scaled down here by averaging. That's
//  slow next to the renderer, and fine for a picture taken now and then.
//
//  A screen is read back from the buffer of its next frame, as it's shown.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <drm_fourcc.h>
#include <math.h>
#include <pixman.h>
#include <stdlib.h>
#include <string.h>
#include <wlr/render/wlr_texture.h>
#include <wlr/types/wlr_buffer.h>
#include <wlr/types/wlr_compositor.h>
#include <wlr/types/wlr_output.h>
#include <wlr/types/wlr_scene.h>
#include <wlr/util/transform.h>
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

CWLPicture cwl_toplevel_picture(CWLToplevel *toplevel, float scale) {
    CWLPicture picture = { 0 };
    struct wlr_box frame;
    if (!(scale > 0) || !frame_box(toplevel, &frame)) {
        return picture;
    }
    int width = (int)fmax(1, lround(frame.width * scale));
    int height = (int)fmax(1, lround(frame.height * scale));
    size_t stride = (size_t)width * 4;
    uint8_t *pixels = malloc(stride * height);
    if (!pixels || !cwl_toplevel_capture(toplevel, pixels, width, height, stride)) {
        free(pixels);
        return picture;
    }
    return (CWLPicture){ pixels, width, height, (int32_t)stride };
}

// MARK: Screens

/// A picture of a screen, to take from its next frame.
struct screen_capture {
    CWLServer *server;
    struct wlr_output *output;
    bool with_pointer;
    CWLPictureTaken taken;
    void *context;
    /// Gives up on a screen that shows no frame, as one that's dark.
    struct wl_event_source *timeout;
    struct wl_listener commit;
    struct wl_listener destroy;
};

/// Where a pixel of the picture, as the screen is turned, is in the buffer:
/// as the renderer places it, by the inverse of the screen's transform.
static void buffer_point(enum wl_output_transform transform, int x, int y, int width, int height, int *bx, int *by) {
    switch (transform) {
    case WL_OUTPUT_TRANSFORM_90: *bx = height - y - 1; *by = x; break;
    case WL_OUTPUT_TRANSFORM_180: *bx = width - x - 1; *by = height - y - 1; break;
    case WL_OUTPUT_TRANSFORM_270: *bx = y; *by = width - x - 1; break;
    case WL_OUTPUT_TRANSFORM_FLIPPED: *bx = width - x - 1; *by = y; break;
    case WL_OUTPUT_TRANSFORM_FLIPPED_90: *bx = y; *by = x; break;
    case WL_OUTPUT_TRANSFORM_FLIPPED_180: *bx = x; *by = height - y - 1; break;
    case WL_OUTPUT_TRANSFORM_FLIPPED_270: *bx = height - y - 1; *by = width - x - 1; break;
    default: *bx = x; *by = y; break;
    }
}

/// A frame's buffer as a picture, turned as the screen is, every pixel
/// opaque.
static CWLPicture read_screen(CWLServer *server, struct wlr_output *output, struct wlr_buffer *buffer) {
    CWLPicture picture = { 0 };
    struct wlr_texture *texture = wlr_texture_from_buffer(server->renderer, buffer);
    if (!texture) {
        return picture;
    }
    int buffer_width = (int)texture->width;
    int buffer_height = (int)texture->height;
    size_t buffer_stride = (size_t)buffer_width * 4;
    uint8_t *read = malloc(buffer_stride * buffer_height);
    struct wlr_texture_read_pixels_options options = {
        .data = read,
        .format = DRM_FORMAT_ARGB8888,
        .stride = (uint32_t)buffer_stride,
    };
    bool isRead = read && wlr_texture_read_pixels(texture, &options);
    wlr_texture_destroy(texture);
    bool sideways = output->transform & WL_OUTPUT_TRANSFORM_90;
    int width = sideways ? buffer_height : buffer_width;
    int height = sideways ? buffer_width : buffer_height;
    size_t stride = (size_t)width * 4;
    uint8_t *pixels = isRead ? malloc(stride * height) : NULL;
    if (!pixels) {
        free(read);
        return picture;
    }
    enum wl_output_transform transform = wlr_output_transform_invert(output->transform);
    for (int y = 0; y < height; y++) {
        uint8_t *out = pixels + y * stride;
        for (int x = 0; x < width; x++, out += 4) {
            int bx, by;
            buffer_point(transform, x, y, width, height, &bx, &by);
            const uint8_t *in = read + by * buffer_stride + (size_t)bx * 4;
            out[0] = in[0];
            out[1] = in[1];
            out[2] = in[2];
            out[3] = 255;
        }
    }
    free(read);
    return (CWLPicture){ pixels, width, height, (int32_t)stride };
}

static void screen_capture_end(struct screen_capture *capture, CWLPicture picture) {
    wl_list_remove(&capture->commit.link);
    wl_list_remove(&capture->destroy.link);
    wl_event_source_remove(capture->timeout);
    if (capture->with_pointer) {
        wlr_output_lock_software_cursors(capture->output, false);
    }
    capture->taken(capture->context, picture);
    free(capture);
}

static void screen_capture_commit(struct wl_listener *listener, void *data) {
    struct screen_capture *capture = wl_container_of(listener, capture, commit);
    const struct wlr_output_event_commit *event = data;
    if (!(event->state->committed & WLR_OUTPUT_STATE_BUFFER) || !event->state->buffer) {
        return;
    }
    screen_capture_end(capture, read_screen(capture->server, capture->output, event->state->buffer));
}

static void screen_capture_destroy(struct wl_listener *listener, void *data) {
    struct screen_capture *capture = wl_container_of(listener, capture, destroy);
    // Its cursors went with it.
    capture->with_pointer = false;
    screen_capture_end(capture, (CWLPicture){ 0 });
}

static int screen_capture_timeout(void *data) {
    screen_capture_end(data, (CWLPicture){ 0 });
    return 0;
}

bool cwl_server_capture_screen(CWLServer *server, const char *name, bool with_pointer,
                               CWLPictureTaken taken, void *context) {
    struct wlr_output *output = NULL;
    struct wl_list *lists[] = { &server->outputs, &server->mirrors };
    for (int i = 0; i < 2 && !output; i++) {
        struct cwl_output *candidate;
        wl_list_for_each(candidate, lists[i], link) {
            if (name && strcmp(candidate->wlr_output->name, name) == 0) {
                output = candidate->wlr_output;
                break;
            }
        }
    }
    if (!output || !output->enabled || !taken) {
        return false;
    }
    struct screen_capture *capture = calloc(1, sizeof(*capture));
    if (!capture) {
        return false;
    }
    capture->server = server;
    capture->output = output;
    capture->with_pointer = with_pointer;
    capture->taken = taken;
    capture->context = context;
    capture->commit.notify = screen_capture_commit;
    wl_signal_add(&output->events.commit, &capture->commit);
    capture->destroy.notify = screen_capture_destroy;
    wl_signal_add(&output->events.destroy, &capture->destroy);
    capture->timeout = wl_event_loop_add_timer(wl_display_get_event_loop(server->display),
        screen_capture_timeout, capture);
    wl_event_source_timer_update(capture->timeout, 2000);
    if (with_pointer) {
        // Drawn into the frame, where a hardware cursor isn't.
        wlr_output_lock_software_cursors(output, true);
    }
    // A frame drawn whole, which comes even when nothing changed, with the
    // pointer wherever it is.
    int width, height;
    wlr_output_transformed_resolution(output, &width, &height);
    pixman_region32_t whole;
    pixman_region32_init_rect(&whole, 0, 0, (unsigned)width, (unsigned)height);
    struct wlr_output_event_damage event = { .output = output, .damage = &whole };
    wl_signal_emit_mutable(&output->events.damage, &event);
    pixman_region32_fini(&whole);
    wlr_output_schedule_frame(output);
    return true;
}

#else

bool cwl_server_capture_screen(CWLServer *server, const char *name, bool with_pointer,
                               CWLPictureTaken taken, void *context) { return false; }
CWLPicture cwl_toplevel_picture(CWLToplevel *toplevel, float scale) { return (CWLPicture){ 0 }; }

#endif
