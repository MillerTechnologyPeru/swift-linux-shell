//
//  shadow.c
//  swift-linux-shell
//
//  Soft shadows under windows, one of the desktop's effects, and the line
//  around the frames the compositor draws, which is there without effects
//  too: it keeps windows apart.
//
//  One image serves every window that looks alike: a small frame with its
//  shadow and line around it, cut into nine pieces. The corners are drawn as
//  they are, and the edges and the middle are stretched to the window's
//  frame, so nothing is drawn again when a window changes size.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "server.h"

/// A shadow: how far it spreads, how far it falls below the frame, as from
/// a light above, and its darkness at the frame.
struct shadow_style {
    int radius;
    int offset;
    double alpha;
};

/// The focused window's, which stands above the others.
static const struct shadow_style active_style = { 40, 12, 0.42 };

static const struct shadow_style inactive_style = { 24, 6, 0.24 };

/// How far the image goes beyond the frame, in points: the room for the
/// larger shadow.
#define MARGIN 52

/// How much of the frame a corner piece has, for its curve.
#define CORNER CWL_CORNER_RADIUS

/// What the images differ by, as bits of their place in the server's list.
enum {
    IMAGE_ACTIVE = 1 << 0,
    /// With a shadow, as effects have it.
    IMAGE_SHADOW = 1 << 1,
    /// With a line around the frame.
    IMAGE_LINE = 1 << 2,
    /// The frame's corners at the top and at the bottom are round.
    IMAGE_ROUND_TOP = 1 << 3,
    IMAGE_ROUND_BOTTOM = 1 << 4,
};

/// The distance from a point to the edge of a square frame around the
/// origin, below zero inside it.
static double frame_distance(double x, double y, double half, double top_radius, double bottom_radius) {
    double radius = y < 0 ? top_radius : bottom_radius;
    double qx = fabs(x) - half + radius;
    double qy = fabs(y) - half + radius;
    double outside = sqrt(fmax(qx, 0) * fmax(qx, 0) + fmax(qy, 0) * fmax(qy, 0));
    return outside + fmin(fmax(qx, qy), 0) - radius;
}

/// Draws an image: in points, the margin, a corner, one point of edge, and
/// a corner and the margin again.
static struct wlr_buffer *frame_image_create(CWLServer *server, unsigned kind, int scale) {
    int size = (2 * (MARGIN + CORNER) + 1) * scale;
    int stride = size * 4;
    unsigned char *pixels = calloc((size_t)stride * (size_t)size, 1);
    if (!pixels) {
        return NULL;
    }
    struct shadow_style style = kind & IMAGE_ACTIVE ? active_style : inactive_style;
    double top = kind & IMAGE_ROUND_TOP ? CORNER : 0;
    double bottom = kind & IMAGE_ROUND_BOTTOM ? CORNER : 0;
    double half = CORNER + 0.5;
    double sigma = style.radius / 2.5;
    for (int row = 0; row < size; row++) {
        for (int column = 0; column < size; column++) {
            // From the middle of the frame, in points.
            double x = (column + 0.5) / scale - (MARGIN + half);
            double y = (row + 0.5) / scale - (MARGIN + half);
            double alpha = 0;
            if (kind & IMAGE_SHADOW) {
                double distance = fmax(frame_distance(x, y - style.offset, half, top, bottom), 0);
                alpha = distance >= style.radius ? 0
                    : style.alpha * exp(-(distance * distance) / (2 * sigma * sigma));
            }
            // Premultiplied, black.
            double color[4] = { 0, 0, 0, alpha };
            if (kind & IMAGE_LINE) {
                // The point just outside the frame, with its edges smoothed.
                double distance = frame_distance(x, y, half, top, bottom);
                double cover = fmin(fmax(distance * scale + 0.5, 0), 1) *
                    fmin(fmax((1 - distance) * scale + 0.5, 0), 1) * server->frame_line[3];
                for (int i = 0; i < 3; i++) {
                    color[i] = server->frame_line[i] * cover + color[i] * (1 - cover);
                }
                color[3] = cover + color[3] * (1 - cover);
            }
            for (int i = 0; i < 4; i++) {
                pixels[row * stride + column * 4 + i] = (unsigned char)lround(color[i] * 255);
            }
        }
    }
    struct wlr_buffer *buffer = cwl_pixel_buffer_create(pixels, size, size, stride);
    free(pixels);
    return buffer;
}

void cwl_server_drop_frame_images(CWLServer *server) {
    for (size_t i = 0; i < sizeof(server->frame_images) / sizeof(server->frame_images[0]); i++) {
        if (server->frame_images[i]) {
            wlr_buffer_unlock(server->frame_images[i]);
            wlr_buffer_drop(server->frame_images[i]);
            server->frame_images[i] = NULL;
        }
    }
    // The next one drawn may be where one of these was.
    CWLToplevel *toplevel;
    wl_list_for_each(toplevel, &server->toplevels, link) {
        toplevel->shadow_image = NULL;
    }
}

/// The image, at the largest scale the screens have, in whole steps so that
/// the line keeps its thickness.
static struct wlr_buffer *frame_image(CWLServer *server, unsigned kind) {
    int scale = 1;
    struct cwl_output *output;
    wl_list_for_each(output, &server->outputs, link) {
        scale = (int)fmax(scale, ceil(output->wlr_output->scale));
    }
    if (scale != server->frame_image_scale) {
        cwl_server_drop_frame_images(server);
        server->frame_image_scale = scale;
    }
    if (!server->frame_images[kind]) {
        struct wlr_buffer *image = frame_image_create(server, kind, scale);
        // Held, or the scene lets go of it once it has drawn it, and a
        // window that fades away has no shadow to copy.
        server->frame_images[kind] = image ? wlr_buffer_lock(image) : NULL;
    }
    return server->frame_images[kind];
}

static bool reject_input(struct wlr_scene_buffer *buffer, double *sx, double *sy) {
    // Clicks go through a shadow to what's under it.
    return false;
}

void cwl_toplevel_create_shadow(CWLToplevel *toplevel) {
    // Below the frame's other children: created first.
    toplevel->shadow = wlr_scene_tree_create(toplevel->scene_tree);
    if (toplevel->shadow) {
        wlr_scene_node_set_enabled(&toplevel->shadow->node, false);
    }
}

/// Places a piece: from `sx`, `sy` in the image, at `x`, `y` in the frame's
/// coordinates, `width` by `height`. All in points.
static void place(struct wlr_scene_buffer *piece, int scale, int sx, int sy, int sw, int sh,
                  int x, int y, int width, int height) {
    struct wlr_fbox source = { sx * scale, sy * scale, sw * scale, sh * scale };
    wlr_scene_buffer_set_source_box(piece, &source);
    wlr_scene_buffer_set_dest_size(piece, width, height);
    wlr_scene_node_set_position(&piece->node, x, y);
}

void cwl_toplevel_update_shadow(CWLToplevel *toplevel) {
    CWLServer *server = toplevel->server;
    if (!toplevel->shadow) {
        return;
    }
    cwl_toplevel_update_corners(toplevel);
    struct wlr_box geometry;
    cwl_toplevel_content_box(toplevel, &geometry);
    int width = geometry.width;
    int height = geometry.height + (toplevel->title_bar ? toplevel->title_bar_height : 0);
    unsigned kind = 0;
    if (server->effects) {
        kind |= IMAGE_SHADOW;
    }
    // A window that draws its own title bar draws its own line.
    if (toplevel->title_bar && server->frame_line[3] > 0) {
        kind |= IMAGE_LINE;
    }
    // A maximized or fullscreen window has nothing beside it to shade, and
    // one smaller than its corners has no room for them.
    if (!kind || !toplevel->mapped || width < 2 * CORNER + 1 || height < 2 * CORNER + 1 ||
        cwl_toplevel_fills_screen(toplevel)) {
        wlr_scene_node_set_enabled(&toplevel->shadow->node, false);
        return;
    }
    if (server->focused_toplevel == toplevel) {
        kind |= IMAGE_ACTIVE;
    }
    if (toplevel->rounds_top) {
        kind |= IMAGE_ROUND_TOP;
    }
    if (toplevel->rounds_bottom) {
        kind |= IMAGE_ROUND_BOTTOM;
    }
    struct wlr_buffer *image = frame_image(server, kind);
    if (!image) {
        wlr_scene_node_set_enabled(&toplevel->shadow->node, false);
        return;
    }
    struct wlr_scene_buffer **piece = toplevel->shadow_pieces;
    for (int i = 0; i < 9; i++) {
        if (!piece[i]) {
            piece[i] = wlr_scene_buffer_create(toplevel->shadow, image);
            if (!piece[i]) {
                return;
            }
            piece[i]->point_accepts_input = reject_input;
        } else if (toplevel->shadow_image != image) {
            wlr_scene_buffer_set_buffer(piece[i], image);
        }
    }
    toplevel->shadow_image = image;
    wlr_scene_node_set_enabled(&toplevel->shadow->node, true);

    int scale = server->frame_image_scale;
    // A corner piece's side, and what's between two of them.
    int side = MARGIN + CORNER;
    int x = geometry.x;
    int y = geometry.y;
    int across = width - 2 * CORNER;
    int down = height - 2 * CORNER;
    int left = x - MARGIN, middle = x + CORNER, right = x + width - CORNER;
    int top = y - MARGIN, center = y + CORNER, bottom = y + height - CORNER;
    // Corners.
    place(piece[0], scale, 0, 0, side, side, left, top, side, side);
    place(piece[1], scale, side + 1, 0, side, side, right, top, side, side);
    place(piece[2], scale, 0, side + 1, side, side, left, bottom, side, side);
    place(piece[3], scale, side + 1, side + 1, side, side, right, bottom, side, side);
    // Edges, stretched along the frame.
    place(piece[4], scale, side, 0, 1, side, middle, top, across, side);
    place(piece[5], scale, side, side + 1, 1, side, middle, bottom, across, side);
    place(piece[6], scale, 0, side, side, 1, left, center, side, down);
    place(piece[7], scale, side + 1, side, side, 1, right, center, side, down);
    // The middle, under the window.
    place(piece[8], scale, side, side, 1, 1, middle, center, across, down);
}

void cwl_toplevel_focus_changed(CWLToplevel *toplevel) {
    cwl_toplevel_update_shadow(toplevel);
    // A new image during an animation or Exposé is scaled with the rest.
    cwl_toplevel_animation_committed(toplevel);
    cwl_toplevel_preview_committed(toplevel);
}

static void update_shadows(CWLServer *server) {
    CWLToplevel *toplevel;
    wl_list_for_each(toplevel, &server->toplevels, link) {
        cwl_toplevel_update_shadow(toplevel);
    }
}

void cwl_server_set_frame_line(CWLServer *server, float red, float green, float blue, float alpha) {
    const float line[4] = { red, green, blue, alpha };
    if (memcmp(line, server->frame_line, sizeof(line)) == 0) {
        return;
    }
    memcpy(server->frame_line, line, sizeof(line));
    cwl_server_drop_frame_images(server);
    update_shadows(server);
}

void cwl_server_set_effects(CWLServer *server, bool effects) {
    if (server->effects == effects) {
        return;
    }
    server->effects = effects;
    update_shadows(server);
    cwl_server_update_blur(server);
}

#else

void cwl_server_set_effects(CWLServer *server, bool effects) {}
void cwl_server_set_frame_line(CWLServer *server, float red, float green, float blue, float alpha) {}

#endif
