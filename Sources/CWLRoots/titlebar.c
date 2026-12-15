//
//  titlebar.c
//  swift-linux-shell
//
//  Title bars the compositor draws, for windows that ask for server-side
//  decorations, such as Mac apps on Perry, Qt apps and SDL games. Swift
//  draws the pixels; the shim shows them above the window's content, and
//  tells Swift about presses on them.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <drm_fourcc.h>
#include <stdlib.h>
#include <string.h>
#include <wlr/interfaces/wlr_buffer.h>
#include <wlr/types/wlr_xdg_decoration_v1.h>
#include "server.h"

// MARK: Pixels

/// A buffer of pixels in memory, for the scene to show.
struct cwl_pixel_buffer {
    struct wlr_buffer base;
    void *data;
    size_t stride;
};

static void pixel_buffer_destroy(struct wlr_buffer *wlr_buffer) {
    struct cwl_pixel_buffer *buffer = wl_container_of(wlr_buffer, buffer, base);
    free(buffer->data);
    free(buffer);
}

static bool pixel_buffer_begin_data_ptr_access(struct wlr_buffer *wlr_buffer, uint32_t flags,
                                               void **data, uint32_t *format, size_t *stride) {
    struct cwl_pixel_buffer *buffer = wl_container_of(wlr_buffer, buffer, base);
    if (flags & WLR_BUFFER_DATA_PTR_ACCESS_WRITE) {
        return false;
    }
    *data = buffer->data;
    // Premultiplied RGBA bytes, which DRM calls ABGR8888.
    *format = DRM_FORMAT_ABGR8888;
    *stride = buffer->stride;
    return true;
}

static void pixel_buffer_end_data_ptr_access(struct wlr_buffer *wlr_buffer) {
}

static const struct wlr_buffer_impl pixel_buffer_impl = {
    .destroy = pixel_buffer_destroy,
    .begin_data_ptr_access = pixel_buffer_begin_data_ptr_access,
    .end_data_ptr_access = pixel_buffer_end_data_ptr_access,
};

struct wlr_buffer *cwl_pixel_buffer_create(const void *pixels, int32_t width, int32_t height, int32_t bytes_per_row) {
    struct cwl_pixel_buffer *buffer = calloc(1, sizeof(*buffer));
    if (!buffer) {
        return NULL;
    }
    size_t size = (size_t)bytes_per_row * (size_t)height;
    buffer->data = malloc(size);
    if (!buffer->data) {
        free(buffer);
        return NULL;
    }
    memcpy(buffer->data, pixels, size);
    buffer->stride = (size_t)bytes_per_row;
    wlr_buffer_init(&buffer->base, &pixel_buffer_impl, width, height);
    return &buffer->base;
}

// MARK: Layout

void cwl_toplevel_content_offset(CWLToplevel *toplevel, int *x, int *y) {
    struct wlr_box geometry;
    cwl_toplevel_content_box(toplevel, &geometry);
    *x = geometry.x;
    *y = geometry.y + (toplevel->title_bar ? toplevel->title_bar_height : 0);
}

void cwl_toplevel_layout_frame(CWLToplevel *toplevel) {
    // The title bar sits where the content's visible top was, and the
    // content moves down below it.
    struct wlr_box geometry;
    cwl_toplevel_content_box(toplevel, &geometry);
    int bar = 0;
    if (toplevel->title_bar) {
        bar = toplevel->title_bar_height;
        wlr_scene_node_set_position(&toplevel->title_bar->node, geometry.x, geometry.y);
    }
    wlr_scene_node_set_position(&toplevel->content_tree->node, 0, bar);
    // The shadow follows the frame's height.
    cwl_toplevel_update_shadow(toplevel);
    cwl_toplevel_moved(toplevel);
}

bool cwl_toplevel_wants_title_bar(CWLToplevel *toplevel) {
#if CWL_XWAYLAND
    if (toplevel->xwayland_surface) {
        // An X11 window is framed by its window manager, unless it says it
        // frames itself, and not while it's full screen.
        return !toplevel->fullscreen &&
            toplevel->xwayland_surface->decorations == WLR_XWAYLAND_SURFACE_DECORATIONS_ALL;
    }
#endif
    // A status item's window hangs from the menu bar, with no bar of its own.
    struct wlr_surface *surface = cwl_toplevel_surface(toplevel);
    if (surface && cwl_status_window_for_surface(toplevel->server, surface)) {
        return false;
    }
    struct cwl_decoration *decoration = toplevel->decoration;
    return decoration && decoration->decoration->scheduled_mode == WLR_XDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE;
}

void cwl_toplevel_drop_title_bar_buffer(CWLToplevel *toplevel) {
    if (toplevel->title_bar_buffer) {
        wlr_buffer_unlock(toplevel->title_bar_buffer);
        toplevel->title_bar_buffer = NULL;
    }
}

void cwl_toplevel_set_title_bar(CWLToplevel *toplevel, const void *pixels, int32_t pixel_width, int32_t pixel_height, int32_t bytes_per_row, int32_t width, int32_t height) {
    if (!pixels || pixel_width <= 0 || pixel_height <= 0 || width <= 0 || height <= 0) {
        if (toplevel->title_bar) {
            wlr_scene_node_destroy(&toplevel->title_bar->node);
            toplevel->title_bar = NULL;
            cwl_toplevel_drop_title_bar_buffer(toplevel);
            toplevel->title_bar_height = 0;
            cwl_toplevel_layout_frame(toplevel);
        }
        return;
    }
    struct wlr_buffer *buffer = cwl_pixel_buffer_create(pixels, pixel_width, pixel_height, bytes_per_row);
    if (!buffer) {
        return;
    }
    if (toplevel->title_bar) {
        wlr_scene_buffer_set_buffer(toplevel->title_bar, buffer);
    } else {
        toplevel->title_bar = wlr_scene_buffer_create(toplevel->scene_tree, buffer);
    }
    cwl_toplevel_drop_title_bar_buffer(toplevel);
    toplevel->title_bar_buffer = wlr_buffer_lock(buffer);
    wlr_buffer_drop(buffer);
    if (!toplevel->title_bar) {
        return;
    }
    // Its size, given explicitly: the scene may let the pixels go once
    // they're uploaded, and scaling for animations and Exposé needs it.
    wlr_scene_buffer_set_dest_size(toplevel->title_bar, width, height);
    toplevel->title_bar_height = height;
    cwl_toplevel_layout_frame(toplevel);
    // A new title bar during an animation or Exposé is scaled with the rest.
    cwl_toplevel_animation_committed(toplevel);
    cwl_toplevel_preview_committed(toplevel);
}

void cwl_toplevel_title_bar_changed(CWLToplevel *toplevel) {
    CWLServer *server = toplevel->server;
    if (toplevel->mapped && server->callbacks.toplevel_title_bar_changed) {
        server->callbacks.toplevel_title_bar_changed(server->callbacks.context, toplevel);
    }
}

// MARK: Resizing

/// How far outside a frame the pointer resizes it, in pixels.
static const int resize_border = 8;

/// Whether a scene node is drawn below the windows: on the background or
/// bottom layer, such as the desktop.
static bool is_below_windows(CWLServer *server, struct wlr_scene_node *node) {
    while (node && node->parent && node->parent != &server->scene->tree) {
        node = &node->parent->node;
    }
    return node == &server->layers[ZWLR_LAYER_SHELL_V1_LAYER_BACKGROUND]->node ||
           node == &server->layers[ZWLR_LAYER_SHELL_V1_LAYER_BOTTOM]->node;
}

CWLToplevel *cwl_frame_border_at(CWLServer *server, double lx, double ly, uint32_t *edges) {
    // Nothing of a window or of the shell may be at the point: only the
    // desktop or nothing at all.
    double nx, ny;
    struct wlr_scene_node *node = wlr_scene_node_at(&server->scene->tree.node, lx, ly, &nx, &ny);
    if (node && !is_below_windows(server, node)) {
        return NULL;
    }
    // The topmost window whose border is there: the list is in stacking
    // order, the most recently raised first.
    CWLToplevel *toplevel;
    wl_list_for_each(toplevel, &server->toplevels, link) {
        // Shown, with its space and every tree above it.
        int frame_x, frame_y;
        if (!toplevel->mapped || !toplevel->title_bar ||
            !wlr_scene_node_coords(&toplevel->scene_tree->node, &frame_x, &frame_y) ||
            cwl_toplevel_fills_screen(toplevel)) {
            continue;
        }
        int x, y;
        wlr_scene_node_coords(&toplevel->title_bar->node, &x, &y);
        struct wlr_box geometry;
        cwl_toplevel_content_box(toplevel, &geometry);
        int width = geometry.width;
        int height = geometry.height + toplevel->title_bar_height;
        if (lx < x - resize_border || lx >= x + width + resize_border ||
            ly < y - resize_border || ly >= y + height + resize_border) {
            continue;
        }
        uint32_t found = WLR_EDGE_NONE;
        if (lx < x) found |= WLR_EDGE_LEFT;
        if (lx >= x + width) found |= WLR_EDGE_RIGHT;
        if (ly < y) found |= WLR_EDGE_TOP;
        if (ly >= y + height) found |= WLR_EDGE_BOTTOM;
        if (found == WLR_EDGE_NONE) {
            return NULL;
        }
        *edges = found;
        return toplevel;
    }
    return NULL;
}

// MARK: Input

CWLToplevel *cwl_title_bar_at(CWLServer *server, double lx, double ly, double *x, double *y) {
    double nx, ny;
    struct wlr_scene_node *node = wlr_scene_node_at(&server->scene->tree.node, lx, ly, &nx, &ny);
    if (!node || node->type != WLR_SCENE_NODE_BUFFER || !node->parent) {
        return NULL;
    }
    CWLToplevel *toplevel = node->parent->node.data;
    if (!toplevel || toplevel->kind != CWL_NODE_TOPLEVEL || !toplevel->title_bar || &toplevel->title_bar->node != node) {
        return NULL;
    }
    *x = nx;
    *y = ny;
    return toplevel;
}

void cwl_title_bar_update_hover(CWLServer *server) {
    if (!server->callbacks.toplevel_title_bar_hover) {
        return;
    }
    double x = 0, y = 0;
    // Not while a window is dragged, picked in Exposé or locked away.
    CWLToplevel *hovered = server->cursor_mode == CWL_CURSOR_PASSTHROUGH && !server->expose && !server->locked
        ? cwl_title_bar_at(server, server->cursor->x, server->cursor->y, &x, &y) : NULL;
    CWLToplevel *previous = server->title_bar_hovered;
    server->title_bar_hovered = hovered;
    if (previous && previous != hovered) {
        server->callbacks.toplevel_title_bar_hover(server->callbacks.context, previous, 0, 0, false);
    }
    if (hovered) {
        server->callbacks.toplevel_title_bar_hover(server->callbacks.context, hovered, x, y, true);
    }
}

void cwl_title_bar_notify_button(CWLServer *server, CWLToplevel *toplevel, bool pressed) {
    if (!server->callbacks.toplevel_title_bar_button || !toplevel->title_bar) {
        return;
    }
    int bx, by;
    wlr_scene_node_coords(&toplevel->title_bar->node, &bx, &by);
    server->callbacks.toplevel_title_bar_button(server->callbacks.context, toplevel,
        server->cursor->x - bx, server->cursor->y - by, pressed);
}

#else

bool cwl_toplevel_wants_title_bar(CWLToplevel *toplevel) { return false; }
void cwl_toplevel_set_title_bar(CWLToplevel *toplevel, const void *pixels, int32_t pixel_width, int32_t pixel_height, int32_t bytes_per_row, int32_t width, int32_t height) {}

#endif
