//
//  blur.c
//  CWLRoots
//
//  The desktop blurred behind the dock and the menu bar, one of the
//  desktop's effects. Only a compositor built on SceneFX has it: wlroots'
//  own scene API can't draw a surface from what's behind it. The two are
//  seen through with effects on, and blurring is what keeps them legible.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <string.h>
#include "server.h"

#ifdef CACAO_SCENEFX

struct blurring {
    struct wlr_surface *surface;
    bool blurs;
};

/// Blurs behind the surface's own buffer. Its popups are menus, which
/// cover what's behind them.
static void blur_buffer(struct wlr_scene_buffer *buffer, int sx, int sy, void *data) {
    struct blurring *blurring = data;
    struct wlr_scene_surface *scene_surface = wlr_scene_surface_try_from_buffer(buffer);
    if (!scene_surface || scene_surface->surface != blurring->surface) {
        return;
    }
    if (buffer->backdrop_blur != blurring->blurs) {
        // Each frame's own backdrop, windows included, and not where the
        // surface draws nothing.
        wlr_scene_buffer_set_backdrop_blur_optimized(buffer, false);
        wlr_scene_buffer_set_backdrop_blur_ignore_transparent(buffer, true);
        wlr_scene_buffer_set_backdrop_blur(buffer, blurring->blurs);
    }
}

void cwl_layer_surface_update_blur(struct cwl_layer_surface *surface) {
    const char *namespace = surface->layer_surface->namespace;
    bool is_bar = namespace &&
        (strcmp(namespace, "cacao-dock") == 0 || strcmp(namespace, "cacao-menu-bar") == 0);
    if (!is_bar) {
        return;
    }
    struct blurring blurring = {
        .surface = surface->layer_surface->surface,
        .blurs = surface->server->effects,
    };
    wlr_scene_node_for_each_buffer(&surface->scene->tree->node, blur_buffer, &blurring);
}

#else

void cwl_layer_surface_update_blur(struct cwl_layer_surface *surface) {}

#endif

void cwl_server_update_blur(CWLServer *server) {
    struct cwl_output *output;
    wl_list_for_each(output, &server->outputs, link) {
        struct cwl_layer_surface *surface;
        wl_list_for_each(surface, &output->layer_surfaces, link) {
            cwl_layer_surface_update_blur(surface);
        }
    }
}

#endif
