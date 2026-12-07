//
//  status_item.c
//  swift-linux-shell
//
//  The compositor's end of the private status item protocol
//  (Protocols/cacao-status-item-unstable-v1.xml): an app makes one of its
//  windows the one that opens under its status item in the menu bar. Where
//  the window goes is Swift's to decide; here it's remembered, and told
//  when the user goes somewhere else.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <stdlib.h>
#include "server.h"
#include "cacao-status-item-unstable-v1-server-protocol.h"

#define CWL_STATUS_ITEM_VERSION 1

/// Tells Swift, and the window list and title bar, that a window became a
/// status item's, or stopped, or its item moved.
static void status_window_notify(CWLServer *server, struct wlr_surface *surface) {
    CWLToplevel *toplevel = surface ? cwl_toplevel_from_surface(server, surface) : NULL;
    if (!toplevel) {
        return;
    }
    cwl_toplevel_update_handle(toplevel);
    cwl_toplevel_title_bar_changed(toplevel);
    if (server->callbacks.toplevel_status_item_changed) {
        server->callbacks.toplevel_status_item_changed(server->callbacks.context, toplevel);
    }
}

static void window_destroy(struct wl_client *client, struct wl_resource *resource) {
    wl_resource_destroy(resource);
}

/// An item's rectangle in the layout. An app has it from the menu bar, in
/// the bar's own screen from its top left, and there's a bar on every
/// screen: the item is on the one the pointer last pressed on, or else the
/// one the pointer is on.
static struct wlr_box anchor_in_layout(CWLServer *server, int32_t x, int32_t y, int32_t width, int32_t height) {
    struct wlr_output *output = wlr_output_layout_output_at(server->output_layout,
        server->status_item_press_x, server->status_item_press_y);
    if (!output) {
        output = wlr_output_layout_output_at(server->output_layout, server->cursor->x, server->cursor->y);
    }
    struct wlr_box screen = { 0 };
    if (output) {
        wlr_output_layout_get_box(server->output_layout, output, &screen);
    }
    return (struct wlr_box){ screen.x + x, screen.y + y, width, height };
}

static void window_set_anchor(struct wl_client *client, struct wl_resource *resource,
                              int32_t x, int32_t y, int32_t width, int32_t height) {
    struct cwl_status_window *window = wl_resource_get_user_data(resource);
    window->anchor = anchor_in_layout(window->server, x, y, width, height);
    status_window_notify(window->server, window->surface);
}

static const struct zcacao_status_item_window_v1_interface window_implementation = {
    .destroy = window_destroy,
    .set_anchor = window_set_anchor,
};

static void window_detach_surface(struct cwl_status_window *window) {
    if (window->surface) {
        wl_list_remove(&window->surface_destroy.link);
        window->surface = NULL;
    }
}

static void window_surface_destroy(struct wl_listener *listener, void *data) {
    struct cwl_status_window *window = wl_container_of(listener, window, surface_destroy);
    window_detach_surface(window);
}

static void window_resource_destroy(struct wl_resource *resource) {
    struct cwl_status_window *window = wl_resource_get_user_data(resource);
    CWLServer *server = window->server;
    struct wlr_surface *surface = window->surface;
    window_detach_surface(window);
    wl_list_remove(&window->link);
    free(window);
    // The window is ordinary again.
    status_window_notify(server, surface);
}

static void manager_destroy(struct wl_client *client, struct wl_resource *resource) {
    wl_resource_destroy(resource);
}

static void manager_get_window(struct wl_client *client, struct wl_resource *resource, uint32_t id,
                               struct wl_resource *surface_resource,
                               int32_t x, int32_t y, int32_t width, int32_t height) {
    CWLServer *server = wl_resource_get_user_data(resource);
    struct wlr_surface *surface = wlr_surface_from_resource(surface_resource);
    if (cwl_status_window_for_surface(server, surface)) {
        wl_resource_post_error(resource, ZCACAO_STATUS_ITEM_MANAGER_V1_ERROR_ALREADY_A_WINDOW,
                               "the surface is a status item's window already");
        return;
    }
    struct cwl_status_window *window = calloc(1, sizeof(*window));
    if (!window) {
        wl_resource_post_no_memory(resource);
        return;
    }
    window->resource = wl_resource_create(client, &zcacao_status_item_window_v1_interface,
                                          wl_resource_get_version(resource), id);
    if (!window->resource) {
        free(window);
        wl_resource_post_no_memory(resource);
        return;
    }
    window->server = server;
    window->surface = surface;
    window->anchor = anchor_in_layout(server, x, y, width, height);
    window->surface_destroy.notify = window_surface_destroy;
    wl_signal_add(&surface->events.destroy, &window->surface_destroy);
    wl_resource_set_implementation(window->resource, &window_implementation, window, window_resource_destroy);
    wl_list_insert(&server->status_windows, &window->link);
    status_window_notify(server, surface);
}

static const struct zcacao_status_item_manager_v1_interface manager_implementation = {
    .destroy = manager_destroy,
    .get_window = manager_get_window,
};

static void manager_bind(struct wl_client *client, void *data, uint32_t version, uint32_t id) {
    struct wl_resource *resource = wl_resource_create(client, &zcacao_status_item_manager_v1_interface, version, id);
    if (!resource) {
        wl_client_post_no_memory(client);
        return;
    }
    wl_resource_set_implementation(resource, &manager_implementation, data, NULL);
}

/// Another window, or a panel, has the keyboard now: status items' windows
/// close, but for the one that got it, whose own popups count as it.
static void handle_focus_change(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, status_item_focus_change);
    struct wlr_seat_keyboard_focus_change_event *event = data;
    if (wl_list_empty(&server->status_windows) || !event->new_surface) {
        return;
    }
    cwl_status_windows_dismiss(server, cwl_toplevel_from_surface(server, event->new_surface));
}

bool cwl_status_item_init(CWLServer *server) {
    server->status_item_focus_change.notify = handle_focus_change;
    wl_signal_add(&server->seat->keyboard_state.events.focus_change, &server->status_item_focus_change);
    server->status_item_global = wl_global_create(server->display, &zcacao_status_item_manager_v1_interface,
                                                  CWL_STATUS_ITEM_VERSION, server, manager_bind);
    return server->status_item_global != NULL;
}

void cwl_status_windows_dismiss(CWLServer *server, CWLToplevel *keep) {
    struct wlr_surface *kept = keep ? cwl_toplevel_surface(keep) : NULL;
    struct cwl_status_window *window;
    wl_list_for_each(window, &server->status_windows, link) {
        if (!window->surface || window->surface == kept) {
            continue;
        }
        // Only a window that's showing has anything to close.
        CWLToplevel *toplevel = cwl_toplevel_from_surface(server, window->surface);
        if (toplevel && toplevel->mapped) {
            zcacao_status_item_window_v1_send_dismissed(window->resource);
        }
    }
}

#endif
