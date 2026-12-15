//
//  client.c
//  swift-linux-shell
//
//  A client of the private dock protocol, for the dock.
//

#if defined(__linux__)
#define _GNU_SOURCE
#endif

#include "CDockClient.h"

#if defined(__linux__)

#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-client.h>
#include "protocol/cacao-dock-unstable-v1-client-protocol.h"
#include "protocol/cacao-dock-unstable-v1-protocol.c"

/// The version both ends implement.
#define CDC_MANAGER_VERSION 2

struct CDCClient {
    struct wl_display *display;
    struct wl_event_queue *queue;
    struct wl_registry *registry;
    struct zcacao_dock_manager_v1 *manager;
    struct wl_shm *shm;
    struct wl_list previews; // struct cdc_preview.link
    CDCAppCallback app_callback;
    void *app_context;
};

/// A picture asked for, until it arrives or fails.
struct cdc_preview {
    struct wl_list link;
    CDCClient *client;
    struct zcacao_dock_preview_v1 *preview;
    CDCPreviewCallback callback;
    void *context;
    /// The buffer the compositor draws into, shared memory of ours.
    struct wl_buffer *buffer;
    uint8_t *pixels;
    size_t size;
    int32_t width, height, stride;
};

// MARK: Connected apps

static void manager_app_connected(void *data, struct zcacao_dock_manager_v1 *manager, const char *app_id) {
    CDCClient *client = data;
    if (client->app_callback) {
        client->app_callback(client->app_context, app_id, true);
    }
}

static void manager_app_disconnected(void *data, struct zcacao_dock_manager_v1 *manager, const char *app_id) {
    CDCClient *client = data;
    if (client->app_callback) {
        client->app_callback(client->app_context, app_id, false);
    }
}

static const struct zcacao_dock_manager_v1_listener manager_listener = {
    .app_connected = manager_app_connected,
    .app_disconnected = manager_app_disconnected,
};

// MARK: Registry

static void registry_global(void *data, struct wl_registry *registry, uint32_t name, const char *interface, uint32_t version) {
    CDCClient *client = data;
    if (strcmp(interface, zcacao_dock_manager_v1_interface.name) == 0 && !client->manager) {
        client->manager = wl_registry_bind(registry, name, &zcacao_dock_manager_v1_interface,
                                           version < CDC_MANAGER_VERSION ? version : CDC_MANAGER_VERSION);
        zcacao_dock_manager_v1_add_listener(client->manager, &manager_listener, client);
    } else if (strcmp(interface, wl_shm_interface.name) == 0 && !client->shm) {
        client->shm = wl_registry_bind(registry, name, &wl_shm_interface, 1);
    }
}

static void registry_global_remove(void *data, struct wl_registry *registry, uint32_t name) {}

static const struct wl_registry_listener registry_listener = {
    .global = registry_global,
    .global_remove = registry_global_remove,
};

// MARK: Previews

/// Tells the caller, with the picture or without, and forgets the preview.
static void preview_finish(struct cdc_preview *preview, bool ready) {
    wl_list_remove(&preview->link);
    preview->callback(preview->context, ready ? preview->pixels : NULL,
                      preview->width, preview->height, preview->stride);
    zcacao_dock_preview_v1_destroy(preview->preview);
    if (preview->buffer) {
        wl_buffer_destroy(preview->buffer);
    }
    if (preview->pixels) {
        munmap(preview->pixels, preview->size);
    }
    free(preview);
}

static void preview_buffer(void *data, struct zcacao_dock_preview_v1 *object,
                           uint32_t format, uint32_t width, uint32_t height, uint32_t stride) {
    struct cdc_preview *preview = data;
    CDCClient *client = preview->client;
    // Only what was asked for: a small picture, four bytes a pixel.
    if (preview->buffer || !client->shm || format != WL_SHM_FORMAT_ARGB8888
        || width == 0 || height == 0 || width > 4096 || height > 4096 || stride < width * 4 || stride > 4096 * 4) {
        preview_finish(preview, false);
        return;
    }
    size_t size = (size_t)stride * height;
    int fd = memfd_create("cacao-dock-preview", MFD_CLOEXEC);
    if (fd < 0) {
        preview_finish(preview, false);
        return;
    }
    void *pixels = ftruncate(fd, (off_t)size) == 0 ? mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0) : MAP_FAILED;
    if (pixels == MAP_FAILED) {
        close(fd);
        preview_finish(preview, false);
        return;
    }
    preview->pixels = pixels;
    preview->size = size;
    preview->width = (int32_t)width;
    preview->height = (int32_t)height;
    preview->stride = (int32_t)stride;
    struct wl_shm_pool *pool = wl_shm_create_pool(client->shm, fd, (int32_t)size);
    preview->buffer = wl_shm_pool_create_buffer(pool, 0, preview->width, preview->height, preview->stride, format);
    wl_shm_pool_destroy(pool);
    close(fd);
    zcacao_dock_preview_v1_copy(preview->preview, preview->buffer);
    wl_display_flush(client->display);
}

static void preview_ready(void *data, struct zcacao_dock_preview_v1 *object) {
    struct cdc_preview *preview = data;
    if (!preview->pixels) {
        preview_finish(preview, false);
        return;
    }
    // The compositor draws blue first, and callers want red first.
    for (int32_t y = 0; y < preview->height; y++) {
        uint8_t *pixel = preview->pixels + (size_t)y * preview->stride;
        for (int32_t x = 0; x < preview->width; x++, pixel += 4) {
            uint8_t blue = pixel[0];
            pixel[0] = pixel[2];
            pixel[2] = blue;
        }
    }
    preview_finish(preview, true);
}

static void preview_failed(void *data, struct zcacao_dock_preview_v1 *object) {
    preview_finish(data, false);
}

static const struct zcacao_dock_preview_v1_listener preview_listener = {
    .buffer = preview_buffer,
    .ready = preview_ready,
    .failed = preview_failed,
};

// MARK: Input

static void compositor_global(void *data, struct wl_registry *registry, uint32_t name, const char *interface, uint32_t version) {
    struct wl_compositor **compositor = data;
    if (strcmp(interface, wl_compositor_interface.name) == 0 && !*compositor) {
        *compositor = wl_registry_bind(registry, name, &wl_compositor_interface, 1);
    }
}

static const struct wl_registry_listener compositor_listener = {
    .global = compositor_global,
    .global_remove = registry_global_remove,
};

void cdc_surface_set_input_rect(void *display, void *surface,
                                int32_t x, int32_t y, int32_t width, int32_t height) {
    // The dock has one connection, so what makes regions is bound once.
    static struct wl_compositor *compositor;
    if (!display || !surface) {
        return;
    }
    if (!compositor) {
        struct wl_event_queue *queue = wl_display_create_queue(display);
        struct wl_display *wrapper = wl_proxy_create_wrapper(display);
        wl_proxy_set_queue((struct wl_proxy *)wrapper, queue);
        struct wl_registry *registry = wl_display_get_registry(wrapper);
        wl_proxy_wrapper_destroy(wrapper);
        wl_registry_add_listener(registry, &compositor_listener, &compositor);
        wl_display_roundtrip_queue(display, queue);
        wl_registry_destroy(registry);
        if (compositor) {
            // It has no events; the queue goes.
            wl_proxy_set_queue((struct wl_proxy *)compositor, NULL);
        }
        wl_event_queue_destroy(queue);
    }
    if (!compositor) {
        return;
    }
    struct wl_region *region = wl_compositor_create_region(compositor);
    wl_region_add(region, x, y, width, height);
    wl_surface_set_input_region(surface, region);
    wl_region_destroy(region);
    // Committed with the frame being drawn. A commit of our own here would
    // come in the middle of the caller's, which then isn't shown.
}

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
    wl_list_init(&client->previews);
    // Events go to a queue of our own, which the connection's owner doesn't
    // dispatch: the registry's here, and previews' in cdc_client_dispatch.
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

void cdc_client_get_preview(CDCClient *client, void *toplevel, int32_t max_width, int32_t max_height,
                            CDCPreviewCallback callback, void *context) {
    struct cdc_preview *preview = client && toplevel ? calloc(1, sizeof(*preview)) : NULL;
    if (!preview) {
        callback(context, NULL, 0, 0, 0);
        return;
    }
    preview->client = client;
    preview->callback = callback;
    preview->context = context;
    wl_list_insert(&client->previews, &preview->link);
    preview->preview = zcacao_dock_manager_v1_get_preview(client->manager, toplevel, max_width, max_height);
    zcacao_dock_preview_v1_add_listener(preview->preview, &preview_listener, preview);
    wl_display_flush(client->display);
}

void cdc_client_set_app_callback(CDCClient *client, CDCAppCallback callback, void *context) {
    if (client) {
        client->app_callback = callback;
        client->app_context = context;
    }
}

void cdc_client_dispatch(CDCClient *client) {
    if (client) {
        wl_display_dispatch_queue_pending(client->display, client->queue);
        wl_display_flush(client->display);
    }
}

void cdc_client_destroy(CDCClient *client) {
    if (!client) {
        return;
    }
    struct cdc_preview *preview, *next;
    wl_list_for_each_safe(preview, next, &client->previews, link) {
        preview_finish(preview, false);
    }
    if (client->shm) {
        wl_shm_destroy(client->shm);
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

void cdc_client_get_preview(CDCClient *client, void *toplevel, int32_t max_width, int32_t max_height,
                            CDCPreviewCallback callback, void *context) {
    callback(context, NULL, 0, 0, 0);
}

void cdc_client_set_app_callback(CDCClient *client, CDCAppCallback callback, void *context) {}

void cdc_surface_set_input_rect(void *display, void *surface,
                                int32_t x, int32_t y, int32_t width, int32_t height) {}

void cdc_client_dispatch(CDCClient *client) {}

void cdc_client_destroy(CDCClient *client) {}

#endif
