//
//  xwayland.c
//  swift-linux-shell
//
//  X11 apps, through the X server wlroots runs for them. A window an X11
//  app leaves to its window manager is a window like any other, with the
//  title bar the compositor draws. One that places itself, such as a menu
//  or a tooltip, is shown where it asks, above the windows.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <stdlib.h>
#include "server.h"

#if CWL_XWAYLAND

// MARK: Windows

void cwl_x_toplevel_configure(CWLToplevel *toplevel, int width, int height) {
    struct wlr_xwayland_surface *x = toplevel->xwayland_surface;
    // An X11 window knows where it is on the screen, and places its menus
    // from there.
    int lx = 0, ly = 0;
    wlr_scene_node_coords(&toplevel->content_tree->node, &lx, &ly);
    if (width <= 0) {
        width = x->width;
    }
    if (height <= 0) {
        height = x->height;
    }
    if (lx == x->x && ly == x->y && width == x->width && height == x->height) {
        return;
    }
    wlr_xwayland_surface_configure(x, lx, ly, width, height);
}

static void x_surface_map(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, map);
    cwl_toplevel_did_map(toplevel);
    cwl_toplevel_moved(toplevel);
    // A window that opens full screen or maximized said so before it was
    // shown, when nothing could be done about it.
    CWLServer *server = toplevel->server;
    struct wlr_xwayland_surface *x = toplevel->xwayland_surface;
    if (x->fullscreen && server->callbacks.toplevel_requested_fullscreen) {
        server->callbacks.toplevel_requested_fullscreen(server->callbacks.context, toplevel, true);
        return;
    }
    // Some ask for it by name, and some, such as xterm, by asking for a
    // window the size of the screen.
    CWLBox area = cwl_server_pointer_usable_area(server);
    bool maximized = (x->maximized_horz && x->maximized_vert) ||
        (area.width > 0 && x->width >= area.width && x->height >= area.height);
    if (maximized && server->callbacks.toplevel_requested_maximize) {
        server->callbacks.toplevel_requested_maximize(server->callbacks.context, toplevel, true);
    }
}

static void x_surface_unmap(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, unmap);
    cwl_toplevel_did_unmap(toplevel);
}

static void x_surface_commit(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, commit);
    if (toplevel->mapped) {
        cwl_toplevel_did_commit(toplevel);
    }
}

/// The X11 window got its Wayland surface, which is what's drawn.
static void x_associate(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, associate);
    struct wlr_surface *surface = toplevel->xwayland_surface->surface;
    toplevel->x_surface_tree = wlr_scene_subsurface_tree_create(toplevel->content_tree, surface);
    toplevel->map.notify = x_surface_map;
    wl_signal_add(&surface->events.map, &toplevel->map);
    toplevel->unmap.notify = x_surface_unmap;
    wl_signal_add(&surface->events.unmap, &toplevel->unmap);
    toplevel->commit.notify = x_surface_commit;
    wl_signal_add(&surface->events.commit, &toplevel->commit);
}

static void x_dissociate(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, dissociate);
    wl_list_remove(&toplevel->map.link);
    wl_list_remove(&toplevel->unmap.link);
    wl_list_remove(&toplevel->commit.link);
    if (toplevel->x_surface_tree) {
        wlr_scene_node_destroy(&toplevel->x_surface_tree->node);
        toplevel->x_surface_tree = NULL;
    }
}

static void x_request_configure(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, request_configure);
    struct wlr_xwayland_surface_configure_event *event = data;
    struct wlr_xwayland_surface *x = toplevel->xwayland_surface;
    if (!toplevel->mapped) {
        // Before it's shown it gets the size it asks for; the policy
        // places it when it's mapped.
        wlr_xwayland_surface_configure(x, event->x, event->y, event->width, event->height);
        return;
    }
    // Once shown it stays where the desktop has it, and keeps its size
    // while it fills the screen.
    if (cwl_toplevel_fills_screen(toplevel)) {
        wlr_xwayland_surface_configure(x, x->x, x->y, x->width, x->height);
    } else {
        cwl_x_toplevel_configure(toplevel, event->width, event->height);
    }
}

static void x_set_title(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, set_title);
    cwl_toplevel_details_changed(toplevel);
}

static void x_set_class(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, set_app_id);
    cwl_dock_toplevel_seen(toplevel);
    cwl_toplevel_details_changed(toplevel);
}

static void x_set_decorations(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, set_decorations);
    if (toplevel->mapped) {
        cwl_toplevel_title_bar_changed(toplevel);
    }
}

static void x_request_move(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, request_move);
    CWLServer *server = toplevel->server;
    // Only with a button held, or the window would follow the pointer.
    if (toplevel->mapped && server->seat->pointer_state.button_count > 0 && server->callbacks.toplevel_requested_move) {
        server->callbacks.toplevel_requested_move(server->callbacks.context, toplevel);
    }
}

static void x_request_resize(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, request_resize);
    struct wlr_xwayland_resize_event *event = data;
    CWLServer *server = toplevel->server;
    if (toplevel->mapped && server->seat->pointer_state.button_count > 0 && server->callbacks.toplevel_requested_resize) {
        server->callbacks.toplevel_requested_resize(server->callbacks.context, toplevel, (CWLEdges)event->edges);
    }
}

static void x_request_maximize(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, request_maximize);
    struct wlr_xwayland_surface *x = toplevel->xwayland_surface;
    CWLServer *server = toplevel->server;
    if (toplevel->mapped && server->callbacks.toplevel_requested_maximize) {
        server->callbacks.toplevel_requested_maximize(
            server->callbacks.context, toplevel, x->maximized_horz && x->maximized_vert);
    }
}

static void x_request_fullscreen(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, request_fullscreen);
    CWLServer *server = toplevel->server;
    if (toplevel->mapped && server->callbacks.toplevel_requested_fullscreen) {
        server->callbacks.toplevel_requested_fullscreen(
            server->callbacks.context, toplevel, toplevel->xwayland_surface->fullscreen);
    }
}

static void x_request_minimize(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, request_minimize);
    struct wlr_xwayland_minimize_event *event = data;
    CWLServer *server = toplevel->server;
    if (toplevel->mapped && server->callbacks.toplevel_requested_minimize) {
        server->callbacks.toplevel_requested_minimize(server->callbacks.context, toplevel, event->minimize);
    }
}

static void x_request_activate(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, request_activate);
    CWLServer *server = toplevel->server;
    if (toplevel->mapped && server->callbacks.toplevel_requested_activation) {
        server->callbacks.toplevel_requested_activation(server->callbacks.context, toplevel);
    }
}

static void x_destroy(struct wl_listener *listener, void *data) {
    CWLToplevel *toplevel = wl_container_of(listener, toplevel, destroy);
    cwl_toplevel_will_destroy(toplevel);
    wl_list_remove(&toplevel->associate.link);
    wl_list_remove(&toplevel->dissociate.link);
    wl_list_remove(&toplevel->destroy.link);
    wl_list_remove(&toplevel->request_configure.link);
    wl_list_remove(&toplevel->set_title.link);
    wl_list_remove(&toplevel->set_app_id.link);
    wl_list_remove(&toplevel->set_decorations.link);
    wl_list_remove(&toplevel->request_move.link);
    wl_list_remove(&toplevel->request_resize.link);
    wl_list_remove(&toplevel->request_maximize.link);
    wl_list_remove(&toplevel->request_fullscreen.link);
    wl_list_remove(&toplevel->request_minimize.link);
    wl_list_remove(&toplevel->request_activate.link);
    wl_list_remove(&toplevel->link);
    toplevel->xwayland_surface->data = NULL;
    wlr_scene_node_destroy(&toplevel->scene_tree->node);
    free(toplevel);
}

static void x_toplevel_create(CWLServer *server, struct wlr_xwayland_surface *x) {
    CWLToplevel *toplevel = calloc(1, sizeof(*toplevel));
    if (!toplevel) {
        return;
    }
    toplevel->kind = CWL_NODE_TOPLEVEL;
    toplevel->server = server;
    toplevel->xwayland_surface = x;
    x->data = toplevel;
    toplevel->space = server->current_space;
    toplevel->scene_tree = wlr_scene_tree_create(cwl_toplevel_parent_tree(toplevel));
    toplevel->scene_tree->node.data = toplevel;
    cwl_toplevel_create_shadow(toplevel);
    // The surface comes and goes inside it.
    toplevel->content_tree = wlr_scene_tree_create(toplevel->scene_tree);

    toplevel->associate.notify = x_associate;
    wl_signal_add(&x->events.associate, &toplevel->associate);
    toplevel->dissociate.notify = x_dissociate;
    wl_signal_add(&x->events.dissociate, &toplevel->dissociate);
    toplevel->destroy.notify = x_destroy;
    wl_signal_add(&x->events.destroy, &toplevel->destroy);
    toplevel->request_configure.notify = x_request_configure;
    wl_signal_add(&x->events.request_configure, &toplevel->request_configure);
    toplevel->set_title.notify = x_set_title;
    wl_signal_add(&x->events.set_title, &toplevel->set_title);
    toplevel->set_app_id.notify = x_set_class;
    wl_signal_add(&x->events.set_class, &toplevel->set_app_id);
    toplevel->set_decorations.notify = x_set_decorations;
    wl_signal_add(&x->events.set_decorations, &toplevel->set_decorations);
    toplevel->request_move.notify = x_request_move;
    wl_signal_add(&x->events.request_move, &toplevel->request_move);
    toplevel->request_resize.notify = x_request_resize;
    wl_signal_add(&x->events.request_resize, &toplevel->request_resize);
    toplevel->request_maximize.notify = x_request_maximize;
    wl_signal_add(&x->events.request_maximize, &toplevel->request_maximize);
    toplevel->request_fullscreen.notify = x_request_fullscreen;
    wl_signal_add(&x->events.request_fullscreen, &toplevel->request_fullscreen);
    toplevel->request_minimize.notify = x_request_minimize;
    wl_signal_add(&x->events.request_minimize, &toplevel->request_minimize);
    toplevel->request_activate.notify = x_request_activate;
    wl_signal_add(&x->events.request_activate, &toplevel->request_activate);

    wl_list_insert(&server->toplevels, &toplevel->link);
}

// MARK: Menus, tooltips and the like

/// An X11 window that places itself, which X calls override-redirect.
struct cwl_x_unmanaged {
    CWLServer *server;
    struct wlr_xwayland_surface *x;
    /// Its surface in the scene, while it's mapped.
    struct wlr_scene_tree *tree;
    bool associated;
    struct wl_listener associate;
    struct wl_listener dissociate;
    struct wl_listener map;
    struct wl_listener unmap;
    struct wl_listener set_geometry;
    struct wl_listener destroy;
};

static void unmanaged_map(struct wl_listener *listener, void *data) {
    struct cwl_x_unmanaged *unmanaged = wl_container_of(listener, unmanaged, map);
    struct wlr_xwayland_surface *x = unmanaged->x;
    unmanaged->tree = wlr_scene_subsurface_tree_create(unmanaged->server->x_unmanaged, x->surface);
    if (unmanaged->tree) {
        wlr_scene_node_set_position(&unmanaged->tree->node, x->x, x->y);
    }
}

static void unmanaged_unmap(struct wl_listener *listener, void *data) {
    struct cwl_x_unmanaged *unmanaged = wl_container_of(listener, unmanaged, unmap);
    if (unmanaged->tree) {
        wlr_scene_node_destroy(&unmanaged->tree->node);
        unmanaged->tree = NULL;
    }
}

static void unmanaged_set_geometry(struct wl_listener *listener, void *data) {
    struct cwl_x_unmanaged *unmanaged = wl_container_of(listener, unmanaged, set_geometry);
    if (unmanaged->tree) {
        wlr_scene_node_set_position(&unmanaged->tree->node, unmanaged->x->x, unmanaged->x->y);
    }
}

static void unmanaged_associate(struct wl_listener *listener, void *data) {
    struct cwl_x_unmanaged *unmanaged = wl_container_of(listener, unmanaged, associate);
    struct wlr_surface *surface = unmanaged->x->surface;
    unmanaged->map.notify = unmanaged_map;
    wl_signal_add(&surface->events.map, &unmanaged->map);
    unmanaged->unmap.notify = unmanaged_unmap;
    wl_signal_add(&surface->events.unmap, &unmanaged->unmap);
    unmanaged->associated = true;
}

static void unmanaged_dissociate(struct wl_listener *listener, void *data) {
    struct cwl_x_unmanaged *unmanaged = wl_container_of(listener, unmanaged, dissociate);
    if (unmanaged->associated) {
        wl_list_remove(&unmanaged->map.link);
        wl_list_remove(&unmanaged->unmap.link);
        unmanaged->associated = false;
    }
    if (unmanaged->tree) {
        wlr_scene_node_destroy(&unmanaged->tree->node);
        unmanaged->tree = NULL;
    }
}

static void unmanaged_destroy(struct wl_listener *listener, void *data) {
    struct cwl_x_unmanaged *unmanaged = wl_container_of(listener, unmanaged, destroy);
    if (unmanaged->associated) {
        wl_list_remove(&unmanaged->map.link);
        wl_list_remove(&unmanaged->unmap.link);
    }
    if (unmanaged->tree) {
        wlr_scene_node_destroy(&unmanaged->tree->node);
    }
    wl_list_remove(&unmanaged->associate.link);
    wl_list_remove(&unmanaged->dissociate.link);
    wl_list_remove(&unmanaged->set_geometry.link);
    wl_list_remove(&unmanaged->destroy.link);
    free(unmanaged);
}

static void x_unmanaged_create(CWLServer *server, struct wlr_xwayland_surface *x) {
    struct cwl_x_unmanaged *unmanaged = calloc(1, sizeof(*unmanaged));
    if (!unmanaged) {
        return;
    }
    unmanaged->server = server;
    unmanaged->x = x;
    unmanaged->associate.notify = unmanaged_associate;
    wl_signal_add(&x->events.associate, &unmanaged->associate);
    unmanaged->dissociate.notify = unmanaged_dissociate;
    wl_signal_add(&x->events.dissociate, &unmanaged->dissociate);
    unmanaged->set_geometry.notify = unmanaged_set_geometry;
    wl_signal_add(&x->events.set_geometry, &unmanaged->set_geometry);
    unmanaged->destroy.notify = unmanaged_destroy;
    wl_signal_add(&x->events.destroy, &unmanaged->destroy);
}

// MARK: The X server

static void xwayland_new_surface(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, xwayland_new_surface);
    struct wlr_xwayland_surface *x = data;
    if (x->override_redirect) {
        x_unmanaged_create(server, x);
    } else {
        x_toplevel_create(server, x);
    }
}

static void xwayland_ready(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, xwayland_ready);
    // X11 apps get the pointer and keyboard the Wayland ones have.
    wlr_xwayland_set_seat(server->xwayland, server->seat);
    // Until an X11 app sets a cursor of its own, the desktop's arrow.
    struct wlr_xcursor *cursor = wlr_xcursor_manager_get_xcursor(server->cursor_manager, "default", 1);
    if (cursor && cursor->image_count > 0) {
        struct wlr_xcursor_image *image = cursor->images[0];
        // 0.19 takes the image as a buffer rather than raw pixels.
#if CWL_WLR_AT_LEAST(0, 19)
        wlr_xwayland_set_cursor(server->xwayland, wlr_xcursor_image_get_buffer(image),
                                image->hotspot_x, image->hotspot_y);
#else
        wlr_xwayland_set_cursor(server->xwayland, image->buffer, image->width * 4,
                                image->width, image->height, image->hotspot_x, image->hotspot_y);
#endif
    }
}

void cwl_xwayland_init(CWLServer *server) {
    if (server->xwayland || !server->compositor) {
        return;
    }
    // The X server starts with the session, not when the first X11 app
    // connects: started lazily, an app launched from the dock waited on
    // Xwayland's start-up, and one that gave up first (Steam's bootstrap
    // checks the display at once) never showed a window.
    server->xwayland = wlr_xwayland_create(server->display, server->compositor, false);
    if (!server->xwayland) {
        wlr_log(WLR_INFO, "No X server, so no X11 apps");
        unsetenv("DISPLAY");
        return;
    }
    server->xwayland_ready.notify = xwayland_ready;
    wl_signal_add(&server->xwayland->events.ready, &server->xwayland_ready);
    server->xwayland_new_surface.notify = xwayland_new_surface;
    wl_signal_add(&server->xwayland->events.new_surface, &server->xwayland_new_surface);
    setenv("DISPLAY", server->xwayland->display_name, true);
}

void cwl_xwayland_finish(CWLServer *server) {
    if (!server->xwayland) {
        return;
    }
    wl_list_remove(&server->xwayland_ready.link);
    wl_list_remove(&server->xwayland_new_surface.link);
    wlr_xwayland_destroy(server->xwayland);
    server->xwayland = NULL;
}

const char *cwl_server_x_display(CWLServer *server) {
    return server->xwayland ? server->xwayland->display_name : NULL;
}

#else

void cwl_xwayland_init(CWLServer *server) {
    // Nothing answers on a display left over from another session.
    unsetenv("DISPLAY");
}
void cwl_xwayland_finish(CWLServer *server) {}
void cwl_x_toplevel_configure(CWLToplevel *toplevel, int width, int height) {}
const char *cwl_server_x_display(CWLServer *server) { return NULL; }

#endif

#else

const char *cwl_server_x_display(CWLServer *server) { return 0; }

#endif
