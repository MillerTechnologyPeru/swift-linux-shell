//
//  protocols.c
//  swift-linux-shell
//
//  The standard protocols wlroots implements that apps expect a desktop to
//  offer, and that need little or no policy: decorations, scaling, the
//  primary selection, cursor shapes, screenshots, and virtual pointers for
//  testing.
//
//  The protocols that read the screens and the clipboard without asking,
//  screencopy, export-dmabuf and data-control, are offered only to the
//  programs listed for them, and to root.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <fnmatch.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <wlr/types/wlr_cursor_shape_v1.h>
#include <wlr/types/wlr_data_control_v1.h>
#include <wlr/types/wlr_export_dmabuf_v1.h>
#include <wlr/types/wlr_fractional_scale_v1.h>
#include <wlr/types/wlr_presentation_time.h>
#include <wlr/types/wlr_primary_selection.h>
#include <wlr/types/wlr_primary_selection_v1.h>
#include <wlr/types/wlr_screencopy_v1.h>
#include <wlr/types/wlr_single_pixel_buffer_v1.h>
#include <wlr/types/wlr_viewporter.h>
#include <wlr/types/wlr_virtual_pointer_v1.h>
#include <wlr/types/wlr_xdg_decoration_v1.h>
#include <wlr/types/wlr_xdg_output_v1.h>
#include "server.h"

// CMake gives where the shell is installed; a SwiftPM build isn't installed.
#ifndef CWL_DATADIR
#define CWL_DATADIR "/usr/share"
#endif

// MARK: Decorations

/// The mode a window gets: the one it asks for, and client-side when it
/// doesn't ask. Cacao apps ask for client-side and draw their own title
/// bar. Apps that ask for server-side, such as Mac apps on Perry, Qt apps
/// and SDL games, get the title bar the compositor draws (titlebar.c).
static enum wlr_xdg_toplevel_decoration_v1_mode decoration_mode(struct wlr_xdg_toplevel_decoration_v1 *decoration) {
    if (decoration->requested_mode == WLR_XDG_TOPLEVEL_DECORATION_V1_MODE_NONE) {
        return WLR_XDG_TOPLEVEL_DECORATION_V1_MODE_CLIENT_SIDE;
    }
    return decoration->requested_mode;
}

void cwl_decoration_apply(struct cwl_decoration *decoration) {
    // A mode can only be sent once the window has had its first commit;
    // until then, the toplevel's commit handler sends it.
    if (decoration->decoration->toplevel->base->initialized) {
        wlr_xdg_toplevel_decoration_v1_set_mode(decoration->decoration, decoration_mode(decoration->decoration));
    }
}

/// The window a decoration belongs to.
static CWLToplevel *decoration_toplevel(struct cwl_decoration *decoration) {
    CWLToplevel *toplevel;
    wl_list_for_each(toplevel, &decoration->server->toplevels, link) {
        if (toplevel->decoration == decoration) {
            return toplevel;
        }
    }
    return NULL;
}

static void decoration_request_mode(struct wl_listener *listener, void *data) {
    struct cwl_decoration *decoration = wl_container_of(listener, decoration, request_mode);
    cwl_decoration_apply(decoration);
    CWLToplevel *toplevel = decoration_toplevel(decoration);
    if (toplevel) {
        cwl_toplevel_title_bar_changed(toplevel);
    }
}

static void decoration_destroy(struct wl_listener *listener, void *data) {
    struct cwl_decoration *decoration = wl_container_of(listener, decoration, destroy);
    CWLToplevel *toplevel;
    wl_list_for_each(toplevel, &decoration->server->toplevels, link) {
        if (toplevel->decoration == decoration) {
            // The window draws its own title bar again.
            toplevel->decoration = NULL;
            cwl_toplevel_title_bar_changed(toplevel);
        }
    }
    wl_list_remove(&decoration->request_mode.link);
    wl_list_remove(&decoration->destroy.link);
    free(decoration);
}

static void handle_new_decoration(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, new_decoration);
    struct wlr_xdg_toplevel_decoration_v1 *wlr_decoration = data;

    struct cwl_decoration *decoration = calloc(1, sizeof(*decoration));
    if (!decoration) {
        return;
    }
    decoration->server = server;
    decoration->decoration = wlr_decoration;
    decoration->request_mode.notify = decoration_request_mode;
    wl_signal_add(&wlr_decoration->events.request_mode, &decoration->request_mode);
    decoration->destroy.notify = decoration_destroy;
    wl_signal_add(&wlr_decoration->events.destroy, &decoration->destroy);

    CWLToplevel *toplevel;
    wl_list_for_each(toplevel, &server->toplevels, link) {
        if (toplevel->xdg_toplevel == wlr_decoration->toplevel) {
            toplevel->decoration = decoration;
        }
    }
    cwl_decoration_apply(decoration);
    toplevel = decoration_toplevel(decoration);
    if (toplevel) {
        cwl_toplevel_title_bar_changed(toplevel);
    }
}

// MARK: Primary selection

static void seat_request_set_primary_selection(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, request_set_primary_selection);
    struct wlr_seat_request_set_primary_selection_event *event = data;
    wlr_seat_set_primary_selection(server->seat, event->source, event->serial);
}

// MARK: Cursor shapes

static void seat_request_set_cursor_shape(struct wl_listener *listener, void *data) {
    // An app names a cursor instead of drawing one, so it comes from the
    // desktop's cursor theme at the desktop's size. As with a cursor the app
    // draws, only the app under the pointer chooses it.
    CWLServer *server = wl_container_of(listener, server, request_set_cursor_shape);
    struct wlr_cursor_shape_manager_v1_request_set_shape_event *event = data;
    if (event->device_type != WLR_CURSOR_SHAPE_MANAGER_V1_DEVICE_TYPE_POINTER ||
        server->cursor_mode != CWL_CURSOR_PASSTHROUGH ||
        server->seat->pointer_state.focused_client != event->seat_client) {
        return;
    }
    cwl_server_set_cursor_name(server, wlr_cursor_shape_v1_name(event->shape));
}

// MARK: Virtual pointers

static void handle_new_virtual_pointer(struct wl_listener *listener, void *data) {
    // Moves and clicks like a mouse; tests drive the desktop with it.
    CWLServer *server = wl_container_of(listener, server, new_virtual_pointer);
    struct wlr_virtual_pointer_v1_new_pointer_event *event = data;
    wlr_cursor_attach_input_device(server->cursor, &event->new_pointer->pointer.base);
    cwl_server_update_capabilities(server);
}

// MARK: Setup

// MARK: Screen capture

/// The protocols that read what's on the screens, or on the clipboard,
/// without the user's say.
static const char *const capture_interfaces[] = {
    "zwlr_screencopy_manager_v1",
    "zwlr_export_dmabuf_manager_v1",
    "zwlr_data_control_manager_v1",
    "ext_data_control_manager_v1",
    "ext_image_copy_capture_manager_v1",
};

/// Whether a file lists a program, by its full path or a pattern of paths,
/// as `/usr/lib/linux-app/org.pureswift.screenshot.app/bin/*/Screenshot`
/// for an app bundle's every architecture: one a line, with blank lines and
/// lines starting with `#` left out.
static bool lists(const char *path, const char *program) {
    FILE *file = fopen(path, "re");
    if (!file) {
        return false;
    }
    char line[PATH_MAX + 2];
    bool listed = false;
    while (!listed && fgets(line, sizeof(line), file)) {
        char *start = line + strspn(line, " \t");
        size_t length = strcspn(start, "\r\n");
        while (length > 0 && (start[length - 1] == ' ' || start[length - 1] == '\t')) {
            length--;
        }
        start[length] = '\0';
        listed = *start != '#' && *start != '\0' && fnmatch(start, program, FNM_PATHNAME) == 0;
    }
    fclose(file);
    return listed;
}

bool cwl_process_may_capture(int32_t pid) {
    if (pid <= 0) {
        return false;
    }
    char link[64];
    snprintf(link, sizeof(link), "/proc/%d/exe", (int)pid);
    char program[PATH_MAX];
    ssize_t length = readlink(link, program, sizeof(program) - 1);
    if (length <= 0) {
        return false;
    }
    program[length] = '\0';
    return lists(CWL_DATADIR "/cacao/screen-capture.allow", program)
        || lists("/etc/cacao/screen-capture.allow", program);
}

static bool filter_global(const struct wl_client *client, const struct wl_global *global, void *data) {
    const char *name = wl_global_get_interface(global)->name;
    for (size_t i = 0; i < sizeof(capture_interfaces) / sizeof(*capture_interfaces); i++) {
        if (strcmp(name, capture_interfaces[i]) == 0) {
            pid_t pid = 0;
            uid_t uid = (uid_t)-1;
            wl_client_get_credentials((struct wl_client *)client, &pid, &uid, NULL);
            return uid == 0 || cwl_process_may_capture(pid);
        }
    }
    return true;
}

bool cwl_protocols_init(CWLServer *server) {
    struct wl_display *display = server->display;

    wl_display_set_global_filter(display, filter_global, server);

    wlr_viewporter_create(display);
    wlr_fractional_scale_manager_v1_create(display, 1);
    wlr_single_pixel_buffer_manager_v1_create(display);
#if CWL_WLR_AT_LEAST(0, 19)
    wlr_presentation_create(display, server->backend, 2);
#else
    wlr_presentation_create(display, server->backend);
#endif
    wlr_xdg_output_manager_v1_create(display, server->output_layout);
    wlr_screencopy_manager_v1_create(display);
    wlr_export_dmabuf_manager_v1_create(display);
    wlr_data_control_manager_v1_create(display);

    wlr_primary_selection_v1_device_manager_create(display);
    server->request_set_primary_selection.notify = seat_request_set_primary_selection;
    wl_signal_add(&server->seat->events.request_set_primary_selection, &server->request_set_primary_selection);

    struct wlr_cursor_shape_manager_v1 *cursor_shapes = wlr_cursor_shape_manager_v1_create(display, 1);
    if (!cursor_shapes) {
        return false;
    }
    server->request_set_cursor_shape.notify = seat_request_set_cursor_shape;
    wl_signal_add(&cursor_shapes->events.request_set_shape, &server->request_set_cursor_shape);

    struct wlr_xdg_decoration_manager_v1 *decorations = wlr_xdg_decoration_manager_v1_create(display);
    if (!decorations) {
        return false;
    }
    server->new_decoration.notify = handle_new_decoration;
    wl_signal_add(&decorations->events.new_toplevel_decoration, &server->new_decoration);

    struct wlr_virtual_pointer_manager_v1 *virtual_pointers = wlr_virtual_pointer_manager_v1_create(display);
    if (!virtual_pointers) {
        return false;
    }
    server->new_virtual_pointer.notify = handle_new_virtual_pointer;
    wl_signal_add(&virtual_pointers->events.new_virtual_pointer, &server->new_virtual_pointer);

    return true;
}

void cwl_protocols_finish(CWLServer *server) {
    wl_list_remove(&server->request_set_primary_selection.link);
    wl_list_remove(&server->request_set_cursor_shape.link);
    wl_list_remove(&server->new_decoration.link);
    wl_list_remove(&server->new_virtual_pointer.link);
}

#else

bool cwl_process_may_capture(int32_t pid) { return false; }

#endif
