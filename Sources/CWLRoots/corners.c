//
//  corners.c
//  CWLRoots
//
//  Rounded corners on windows, one of the desktop's effects. Only a
//  compositor built on SceneFX has them: wlroots' own scene API draws a
//  window's pixels as they are, with no way to cut its corners off.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include "server.h"

#ifdef CACAO_SCENEFX

/// The radius of a window's corners, in layout pixels: Cacao's own for a
/// window.
static const int corner_radius = 10;

struct rounding {
    struct wlr_surface *surface;
    struct fx_corner_radii radii;
};

static bool same_radii(struct fx_corner_radii a, struct fx_corner_radii b) {
    return a.top_left == b.top_left && a.top_right == b.top_right &&
        a.bottom_left == b.bottom_left && a.bottom_right == b.bottom_right;
}

static void round_corners(struct wlr_scene_buffer *buffer, struct fx_corner_radii radii) {
    if (!same_radii(buffer->corners, radii)) {
        wlr_scene_buffer_set_corner_radii(buffer, radii);
    }
}

/// Rounds the window's own surface among its content's buffers. Its
/// subsurfaces and popups keep their corners: they're not at the window's.
static void round_buffer(struct wlr_scene_buffer *buffer, int sx, int sy, void *data) {
    struct rounding *rounding = data;
    struct wlr_scene_surface *scene_surface = wlr_scene_surface_try_from_buffer(buffer);
    if (scene_surface && scene_surface->surface == rounding->surface) {
        round_corners(buffer, rounding->radii);
    }
}

void cwl_toplevel_update_corners(CWLToplevel *toplevel) {
    CWLServer *server = toplevel->server;
    struct wlr_surface *surface = toplevel->xdg_toplevel ? toplevel->xdg_toplevel->base->surface
        : NULL;
    // A window that fills the screen has the screen's corners.
    int radius = server->effects && !cwl_toplevel_fills_screen(toplevel) ? corner_radius : 0;
    if (surface) {
        // A window that draws a margin around itself, as for a shadow of
        // its own, has its corners inside its surface, where only it can
        // round them.
        struct wlr_box geometry;
        cwl_toplevel_content_box(toplevel, &geometry);
        bool fills_surface = geometry.x == 0 && geometry.y == 0 &&
            geometry.width == surface->current.width && geometry.height == surface->current.height;
        int own = fills_surface ? radius : 0;
        struct rounding rounding = {
            .surface = surface,
            // Under a title bar, the top corners are the bar's.
            .radii = toplevel->title_bar ? corner_radii_bottom(own) : corner_radii_all(own),
        };
        wlr_scene_node_for_each_buffer(&toplevel->content_tree->node, round_buffer, &rounding);
    }
    if (toplevel->title_bar) {
        round_corners(toplevel->title_bar, corner_radii_top(radius));
    }
    // The shadow's middle lies under the window, so where a corner is cut
    // off the shadow shows, as dark as beside it.
}

#else

void cwl_toplevel_update_corners(CWLToplevel *toplevel) {}

#endif

#endif
