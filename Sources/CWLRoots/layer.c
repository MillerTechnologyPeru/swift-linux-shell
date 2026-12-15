//
//  layer.c
//  swift-linux-shell
//
//  Layer-shell surfaces: the menu bar, the dock and the desktop.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <stdlib.h>
#include <string.h>
#include "server.h"

// MARK: Keyboard

void cwl_server_update_layer_focus(CWLServer *server) {
    // The topmost: the overlay layer before the top one.
    struct wlr_layer_surface_v1 *exclusive = NULL;
    struct cwl_output *output;
    wl_list_for_each(output, &server->outputs, link) {
        struct cwl_layer_surface *surface;
        wl_list_for_each(surface, &output->layer_surfaces, link) {
            struct wlr_layer_surface_v1 *layer = surface->layer_surface;
            if (!layer->surface->mapped ||
                layer->current.keyboard_interactive != ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_EXCLUSIVE ||
                layer->current.layer < ZWLR_LAYER_SHELL_V1_LAYER_TOP) {
                continue;
            }
            if (!exclusive || layer->current.layer > exclusive->current.layer) {
                exclusive = layer;
            }
        }
    }
    if (exclusive == server->exclusive_layer) {
        return;
    }
    server->exclusive_layer = exclusive;
    // Locked, the keyboard stays the lock screen's.
    if (server->locked) {
        return;
    }
    if (exclusive) {
        cwl_server_keyboard_enter(server, exclusive->surface);
    } else if (server->focused_toplevel) {
        cwl_server_keyboard_enter(server, cwl_toplevel_surface(server->focused_toplevel));
    } else {
        wlr_seat_keyboard_notify_clear_focus(server->seat);
    }
}

// MARK: Surfaces

static void layer_surface_map(struct wl_listener *listener, void *data) {
    struct cwl_layer_surface *surface = wl_container_of(listener, surface, map);
    if (surface->output) {
        cwl_output_arrange_layers(surface->output);
    }
    if (cwl_layer_surface_fades(surface)) {
        cwl_fade_in(surface->server, surface->scene->tree);
    }
    cwl_server_update_layer_focus(surface->server);
}

static void layer_surface_unmap(struct wl_listener *listener, void *data) {
    struct cwl_layer_surface *surface = wl_container_of(listener, surface, unmap);
    if (surface->output && cwl_layer_surface_fades(surface)) {
        cwl_layer_surface_fade_out(surface);
        cwl_fade_finish(surface->server, surface->scene->tree);
    }
    if (surface->output) {
        cwl_output_arrange_layers(surface->output);
    }
    cwl_server_update_layer_focus(surface->server);
}

/// Keeps a surface wider or taller than its screen off the ones beside it.
static void clip_to_screen(struct cwl_layer_surface *surface, const struct wlr_box *screen) {
    struct wlr_scene_node *node = &surface->scene->tree->node;
    if (wlr_box_empty(screen)) {
        return;
    }
    struct wlr_box clip = { screen->x - node->x, screen->y - node->y, screen->width, screen->height };
    struct wlr_surface_state *state = &surface->layer_surface->surface->current;
    struct wlr_box whole = { 0, 0, state->width, state->height };
    bool fits = wlr_box_empty(&whole) ||
        (clip.x <= 0 && clip.y <= 0 && clip.x + clip.width >= whole.width && clip.y + clip.height >= whole.height);
    wlr_scene_subsurface_tree_set_clip(node, fits ? NULL : &clip);
}

static void layer_surface_commit(struct wl_listener *listener, void *data) {
    struct cwl_layer_surface *surface = wl_container_of(listener, surface, commit);
    struct wlr_layer_surface_v1 *layer_surface = surface->layer_surface;
    CWLServer *server = surface->server;
    if (!surface->output) {
        return;
    }

    // The client may move to another layer.
    struct wlr_scene_tree *tree = server->layers[layer_surface->current.layer];
    if (surface->scene->tree->node.parent != tree) {
        wlr_scene_node_reparent(&surface->scene->tree->node, tree);
    }

    // The first commit needs a configure, and later ones only when the
    // state that placement depends on changed.
    if (layer_surface->initial_commit || layer_surface->current.committed != 0) {
        cwl_output_arrange_layers(surface->output);
    }
    struct wlr_box screen;
    wlr_output_layout_get_box(server->output_layout, surface->output->wlr_output, &screen);
    clip_to_screen(surface, &screen);
    // It may have come to want the keyboard to itself, or stopped.
    if (layer_surface->current.committed & WLR_LAYER_SURFACE_V1_STATE_KEYBOARD_INTERACTIVITY) {
        cwl_server_update_layer_focus(server);
    }
    // Its buffer in the scene may be new.
    cwl_layer_surface_update_blur(surface);
    cwl_fade_committed(server, surface->scene->tree);
}

static void layer_surface_destroy(struct wl_listener *listener, void *data) {
    struct cwl_layer_surface *surface = wl_container_of(listener, surface, destroy);
    struct cwl_output *output = surface->output;
    CWLServer *server = surface->server;
    wl_list_remove(&surface->map.link);
    wl_list_remove(&surface->unmap.link);
    wl_list_remove(&surface->commit.link);
    wl_list_remove(&surface->new_popup.link);
    wl_list_remove(&surface->destroy.link);
    wl_list_remove(&surface->link);
    free(surface);
    if (output) {
        cwl_output_arrange_layers(output);
    }
    // Once it's out of the list, the keyboard goes elsewhere if it had it.
    cwl_server_update_layer_focus(server);
}

static void layer_surface_new_popup(struct wl_listener *listener, void *data) {
    // A popup, such as a menu bar's menu, once the layer shell made it the
    // surface's.
    struct cwl_layer_surface *surface = wl_container_of(listener, surface, new_popup);
    CWLServer *server = surface->server;
    cwl_popup_create(server, data, surface->scene->tree);
    // The menu's keys are its surface's, as when the surface was clicked:
    // the keyboard may have gone back to a window since, as it does when
    // one menu closes before the next opens. A menu holds the keyboard for
    // itself, so the seat is told directly.
    struct wlr_layer_surface_v1 *layer = surface->layer_surface;
    if (layer->current.keyboard_interactive != ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_NONE &&
        !server->exclusive_layer && !server->locked &&
        server->seat->keyboard_state.focused_surface != layer->surface) {
        struct wlr_keyboard *keyboard = wlr_seat_get_keyboard(server->seat);
        if (keyboard) {
            wlr_seat_keyboard_enter(server->seat, layer->surface, keyboard->keycodes, keyboard->num_keycodes,
                                    &keyboard->modifiers);
        } else {
            wlr_seat_keyboard_enter(server->seat, layer->surface, NULL, 0, NULL);
        }
    }
}

static void return_keyboard(void *data) {
    CWLServer *server = data;
    server->keyboard_return = NULL;
    struct wlr_surface *focused = server->seat->keyboard_state.focused_surface;
    struct wlr_layer_surface_v1 *layer = focused ? wlr_layer_surface_v1_try_from_wlr_surface(focused) : NULL;
    // Not from a surface with another menu open, nor from one that has the
    // keyboard to itself.
    if (!layer || server->exclusive_layer || server->locked || !wl_list_empty(&layer->popups) || !server->focused_toplevel) {
        return;
    }
    cwl_server_keyboard_enter(server, cwl_toplevel_surface(server->focused_toplevel));
}

void cwl_server_return_keyboard_later(CWLServer *server) {
    // Later, because the menu still holds the keyboard as it goes.
    if (!server->keyboard_return) {
        server->keyboard_return = wl_event_loop_add_idle(wl_display_get_event_loop(server->display), return_keyboard, server);
    }
}

void cwl_handle_new_layer_surface(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, new_layer_surface);
    struct wlr_layer_surface_v1 *layer_surface = data;

    // A surface that names no output goes on the first one.
    struct cwl_output *output = NULL;
    struct cwl_output *candidate;
    wl_list_for_each(candidate, &server->outputs, link) {
        if (!layer_surface->output || candidate->wlr_output == layer_surface->output) {
            output = candidate;
            break;
        }
    }
    if (!output) {
        wlr_layer_surface_v1_destroy(layer_surface);
        return;
    }
    bool follows_primary = !layer_surface->output;
    layer_surface->output = output->wlr_output;

    struct cwl_layer_surface *surface = calloc(1, sizeof(*surface));
    surface->kind = CWL_NODE_LAYER_SURFACE;
    surface->server = server;
    surface->output = output;
    surface->follows_primary = follows_primary;
    surface->layer_surface = layer_surface;
    surface->scene = wlr_scene_layer_surface_v1_create(server->layers[layer_surface->pending.layer], layer_surface);
    surface->scene->tree->node.data = surface;
    // Popups find their parent's scene tree here.
    layer_surface->data = surface->scene->tree;

    surface->map.notify = layer_surface_map;
    wl_signal_add(&layer_surface->surface->events.map, &surface->map);
    surface->unmap.notify = layer_surface_unmap;
    wl_signal_add(&layer_surface->surface->events.unmap, &surface->unmap);
    surface->commit.notify = layer_surface_commit;
    wl_signal_add(&layer_surface->surface->events.commit, &surface->commit);
    surface->new_popup.notify = layer_surface_new_popup;
    wl_signal_add(&layer_surface->events.new_popup, &surface->new_popup);
    surface->destroy.notify = layer_surface_destroy;
    wl_signal_add(&layer_surface->events.destroy, &surface->destroy);

    wl_list_insert(&output->layer_surfaces, &surface->link);
}

/// Whether a surface is a dock that hides itself: windows have its room.
static bool keeps_no_room(struct cwl_layer_surface *surface) {
    const char *namespace = surface->layer_surface->namespace;
    return surface->server->dock_hides && namespace && strcmp(namespace, "cacao-dock") == 0;
}

void cwl_server_set_dock_hides(CWLServer *server, bool hides) {
    if (server->dock_hides == hides) {
        return;
    }
    server->dock_hides = hides;
    struct cwl_output *output;
    wl_list_for_each(output, &server->outputs, link) {
        cwl_output_arrange_layers(output);
    }
}

void cwl_output_arrange_layers(struct cwl_output *output) {
    struct wlr_box full_area;
    wlr_output_layout_get_box(output->server->output_layout, output->wlr_output, &full_area);
    struct wlr_box usable_area = full_area;

    // Surfaces that reserve space go first, on every layer, such as the
    // menu bar and the dock; then the rest, which stay out of that space
    // (an exclusive zone of 0) or ignore it (-1), as layer-shell has it,
    // such as notification banners and the desktop. Within each pass,
    // overlay first.
    for (int pass = 0; pass < 2; pass++) {
        bool reserving = pass == 0;
        for (int layer = CWL_LAYER_COUNT - 1; layer >= 0; layer--) {
            struct cwl_layer_surface *surface;
            wl_list_for_each(surface, &output->layer_surfaces, link) {
                struct wlr_layer_surface_v1 *layer_surface = surface->layer_surface;
                if ((int)layer_surface->current.layer != layer || !layer_surface->initialized ||
                    (layer_surface->current.exclusive_zone > 0) != reserving) {
                    continue;
                }
                struct wlr_box left = usable_area;
                wlr_scene_layer_surface_v1_configure(surface->scene, &full_area, &usable_area);
                if (keeps_no_room(surface)) {
                    usable_area = left;
                }
                clip_to_screen(surface, &full_area);
            }
        }
    }

    output->usable_area = usable_area;
    cwl_server_update_usable_area(output->server);
}

static void follow_primary(CWLServer *server, struct cwl_output *from) {
    struct cwl_output *primary = wl_container_of(server->outputs.next, primary, link);
    if (from == primary) {
        return;
    }
    // From the last, each put first, so they stay in order.
    struct cwl_layer_surface *surface, *next;
    wl_list_for_each_reverse_safe(surface, next, &from->layer_surfaces, link) {
        if (!surface->follows_primary) {
            continue;
        }
        surface->output = primary;
        surface->layer_surface->output = primary->wlr_output;
        wl_list_remove(&surface->link);
        wl_list_insert(&primary->layer_surfaces, &surface->link);
    }
}

void cwl_layers_follow_primary(CWLServer *server, struct cwl_output *from) {
    if (wl_list_empty(&server->outputs)) {
        return;
    }
    if (from) {
        follow_primary(server, from);
        return;
    }
    struct cwl_output *output;
    wl_list_for_each(output, &server->outputs, link) {
        follow_primary(server, output);
    }
}

void cwl_output_close_layer_surfaces(struct cwl_output *output) {
    struct cwl_layer_surface *surface, *next;
    wl_list_for_each_safe(surface, next, &output->layer_surfaces, link) {
        // The destroy handler frees it, and must not rearrange a dead output.
        surface->output = NULL;
        wl_list_remove(&surface->link);
        wl_list_init(&surface->link);
        wlr_layer_surface_v1_destroy(surface->layer_surface);
    }
}

#else

void cwl_server_set_dock_hides(CWLServer *server, bool hides) {}

#endif
