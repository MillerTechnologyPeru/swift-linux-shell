//
//  client.c
//  swift-linux-shell
//
//  A client of the private dock protocol, for the dock.
//

#include "CDockClient.h"

#if defined(__linux__)

#include <stdlib.h>
#include <string.h>
#include <wayland-client.h>
#include "protocol/cacao-dock-unstable-v1-client-protocol.h"
#include "protocol/cacao-dock-unstable-v1-protocol.c"

/// The version both ends implement.
#define CDC_MANAGER_VERSION 1

struct CDCClient {
    struct wl_display *display;
    struct wl_event_queue *queue;
    struct wl_registry *registry;
    struct zcacao_dock_manager_v1 *manager;
};

// MARK: Registry

static void registry_global(void *data, struct wl_registry *registry, uint32_t name, const char *interface, uint32_t version) {
    CDCClient *client = data;
    if (strcmp(interface, zcacao_dock_manager_v1_interface.name) == 0 && !client->manager) {
        client->manager = wl_registry_bind(registry, name, &zcacao_dock_manager_v1_interface,
                                           version < CDC_MANAGER_VERSION ? version : CDC_MANAGER_VERSION);
    }
}

static void registry_global_remove(void *data, struct wl_registry *registry, uint32_t name) {}

static const struct wl_registry_listener registry_listener = {
    .global = registry_global,
    .global_remove = registry_global_remove,
};

// MARK: API

CDCClient *cdc_client_create(void *display) {
    if (!display) {
        return NULL;
    }
    CDCClient *client = calloc(1, sizeof(*client));
    if (!client) {
        return NULL;
    }
    client->display = display;
    // The manager has no events, but the registry's go to a queue of our
    // own, which the connection's owner doesn't dispatch.
    client->queue = wl_display_create_queue(client->display);
    struct wl_display *wrapper = wl_proxy_create_wrapper(client->display);
    wl_proxy_set_queue((struct wl_proxy *)wrapper, client->queue);
    client->registry = wl_display_get_registry(wrapper);
    wl_proxy_wrapper_destroy(wrapper);
    wl_registry_add_listener(client->registry, &registry_listener, client);
    wl_display_roundtrip_queue(client->display, client->queue);
    if (!client->manager) {
        cdc_client_destroy(client);
        return NULL;
    }
    return client;
}

void cdc_client_set_minimize_target(CDCClient *client, const char *app_id, void *surface,
                                    int32_t x, int32_t y, int32_t width, int32_t height) {
    if (!client || !app_id || !surface) {
        return;
    }
    zcacao_dock_manager_v1_set_minimize_target(client->manager, app_id, surface, x, y, width, height);
    wl_display_flush(client->display);
}

void cdc_client_unset_minimize_target(CDCClient *client, const char *app_id) {
    if (!client || !app_id) {
        return;
    }
    zcacao_dock_manager_v1_unset_minimize_target(client->manager, app_id);
    wl_display_flush(client->display);
}

void cdc_client_show_expose(CDCClient *client, CDCExposeMode mode, const char *app_id) {
    if (!client) {
        return;
    }
    zcacao_dock_manager_v1_show_expose(client->manager, mode, mode == CDCExposeModeAppWindows ? app_id : NULL);
    wl_display_flush(client->display);
}

void cdc_client_destroy(CDCClient *client) {
    if (!client) {
        return;
    }
    if (client->manager) {
        zcacao_dock_manager_v1_destroy(client->manager);
    }
    if (client->registry) {
        wl_registry_destroy(client->registry);
    }
    wl_display_flush(client->display);
    wl_event_queue_destroy(client->queue);
    free(client);
}

#else

CDCClient *cdc_client_create(void *display) {
    return NULL;
}

void cdc_client_set_minimize_target(CDCClient *client, const char *app_id, void *surface,
                                    int32_t x, int32_t y, int32_t width, int32_t height) {}

void cdc_client_unset_minimize_target(CDCClient *client, const char *app_id) {}

void cdc_client_show_expose(CDCClient *client, CDCExposeMode mode, const char *app_id) {}

void cdc_client_destroy(CDCClient *client) {}

#endif
