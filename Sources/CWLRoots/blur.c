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

/// The surfaces that are seen through: the dock, the menu bar, the grid of
/// apps, the app switcher and the volume's display. Menus cover what's
/// behind them.
static bool is_seen_through(const char *namespace) {
    static const char *const namespaces[] = {
        "cacao-dock", "cacao-menu-bar", "cacao-apps", "cacao-app-switcher", "cacao-level",
    };
    for (size_t i = 0; namespace && i < sizeof(namespaces) / sizeof(namespaces[0]); i++) {
        if (strcmp(namespace, namespaces[i]) == 0) {
            return true;
        }
    }
    return false;
}

struct buffer_search {
    struct wlr_surface *surface;
    struct wlr_scene_buffer *buffer;
};

/// Finds the surface's own buffer, not a popup's.
static void find_buffer(struct wlr_scene_buffer *buffer, int sx, int sy, void *data) {
    struct buffer_search *search = data;
    struct wlr_scene_surface *scene_surface = wlr_scene_surface_try_from_buffer(buffer);
    if (scene_surface && scene_surface->surface == search->surface) {
        search->buffer = buffer;
    }
}

void cwl_layer_surface_update_blur(struct cwl_layer_surface *surface) {
    if (!is_seen_through(surface->layer_surface->namespace)) {
        return;
    }
    CWLServer *server = surface->server;
    struct buffer_search search = { .surface = surface->layer_surface->surface };
    if (server->effects && server->blurs) {
        wlr_scene_node_for_each_buffer(&surface->scene->tree->node, find_buffer, &search);
    }
    if (!search.buffer) {
        if (surface->blur) {
            wlr_scene_node_set_enabled(&surface->blur->node, false);
        }
        return;
    }
    int width = search.surface->current.width;
    int height = search.surface->current.height;
    if (!surface->blur) {
        // It goes with the surface's tree.
        surface->blur = wlr_scene_blur_create(surface->scene->tree, width, height);
        if (!surface->blur) {
            return;
        }
        wlr_scene_node_lower_to_bottom(&surface->blur->node);
    }
    if (surface->blur->width != width || surface->blur->height != height) {
        wlr_scene_blur_set_size(surface->blur, width, height);
    }
    // Not where the surface draws nothing, such as around the dock's panel.
    wlr_scene_blur_set_transparency_mask_source(surface->blur, search.buffer);
    wlr_scene_node_set_enabled(&surface->blur->node, true);
}

void cwl_server_init_blur(CWLServer *server) {
    server->blurs = true;
    // Three passes, each over a picture half as large; then the colors
    // behind are brought out, as they are behind frosted glass.
    wlr_scene_set_blur_data(server->scene, 3, 6, 0.01, 1, 0.95, 1.3);
}

#else

void cwl_layer_surface_update_blur(struct cwl_layer_surface *surface) {}

void cwl_server_init_blur(CWLServer *server) {}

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

void cwl_server_set_blurs(CWLServer *server, bool blurs) {
    if (server->blurs == blurs) {
        return;
    }
    server->blurs = blurs;
    cwl_server_update_blur(server);
}

#else

void cwl_server_set_blurs(CWLServer *server, bool blurs) {}

#endif
