//
//  lock.c
//  swift-linux-shell
//
//  Locking the session. A lock screen asks over ext-session-lock, as
//  swaylock and the like do, and from then on every screen shows black, or
//  the surface the lock screen gave it, and nothing else: no window, no
//  menu bar, no dock. The keyboard and the pointer reach only the lock
//  screen's surfaces, and the compositor's shortcuts are off.
//
//  Only the lock screen unlocks. If it goes away without doing so, as when
//  it crashes, the session stays locked and black until another lock
//  screen takes over and unlocks, and Swift is told a second later, to
//  have one started.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <stdlib.h>
#include <wlr/types/wlr_session_lock_v1.h>
#include <wlr/util/log.h>
#include "server.h"

/// One screen's surface from the lock screen.
struct cwl_lock_surface {
    CWLServer *server;
    struct wlr_session_lock_surface_v1 *lock_surface;
    struct wlr_scene_tree *scene;
    /// The size it was last told to be.
    int width, height;
    struct wl_listener map;
    struct wl_listener destroy;
};

// MARK: Keyboard

static void keyboard_enter(CWLServer *server, struct wlr_surface *surface) {
    struct wlr_keyboard *keyboard = wlr_seat_get_keyboard(server->seat);
    if (keyboard) {
        wlr_seat_keyboard_notify_enter(server->seat, surface, keyboard->keycodes, keyboard->num_keycodes, &keyboard->modifiers);
    } else {
        wlr_seat_keyboard_notify_enter(server->seat, surface, NULL, 0, NULL);
    }
}

/// Gives the keyboard to one of the lock screen's surfaces, unless one has
/// it: the one under the pointer, else any that's shown.
static void focus_lock_surface(CWLServer *server) {
    struct wlr_surface *focused = server->seat->keyboard_state.focused_surface;
    if (focused && cwl_lock_surface_is_locks(server, focused)) {
        return;
    }
    struct wlr_surface *chosen = NULL;
    if (server->lock) {
        struct wlr_output *under = wlr_output_layout_output_at(server->output_layout, server->cursor->x, server->cursor->y);
        struct wlr_session_lock_surface_v1 *lock_surface;
        wl_list_for_each(lock_surface, &server->lock->surfaces, link) {
            if (!lock_surface->surface->mapped) {
                continue;
            }
            if (!chosen || lock_surface->output == under) {
                chosen = lock_surface->surface;
            }
        }
    }
    if (chosen) {
        keyboard_enter(server, chosen);
    } else {
        wlr_seat_keyboard_notify_clear_focus(server->seat);
    }
}

bool cwl_lock_surface_is_locks(CWLServer *server, struct wlr_surface *surface) {
    if (!server->lock || !surface) {
        return false;
    }
    struct wlr_session_lock_surface_v1 *lock_surface =
        wlr_session_lock_surface_v1_try_from_wlr_surface(wlr_surface_get_root_surface(surface));
    if (!lock_surface) {
        return false;
    }
    struct wlr_session_lock_surface_v1 *each;
    wl_list_for_each(each, &server->lock->surfaces, link) {
        if (each == lock_surface) {
            return true;
        }
    }
    return false;
}

void cwl_lock_focus(CWLServer *server, struct wlr_surface *surface) {
    if (server->locked && cwl_lock_surface_is_locks(server, surface)) {
        keyboard_enter(server, wlr_surface_get_root_surface(surface));
    }
}

// MARK: Screens

/// Puts black over a screen, whether or not the lock screen draws on it.
static void cover(CWLServer *server, struct cwl_output *output) {
    struct wlr_box box;
    wlr_output_layout_get_box(server->output_layout, output->wlr_output, &box);
    if (!output->lock_backdrop) {
        const float black[4] = { 0, 0, 0, 1 };
        output->lock_backdrop = wlr_scene_rect_create(server->lock_tree, box.width, box.height, black);
        if (!output->lock_backdrop) {
            return;
        }
    }
    // Under the lock screen's surfaces.
    wlr_scene_node_lower_to_bottom(&output->lock_backdrop->node);
    wlr_scene_rect_set_size(output->lock_backdrop, box.width, box.height);
    wlr_scene_node_set_position(&output->lock_backdrop->node, box.x, box.y);
}

void cwl_lock_arrange(CWLServer *server) {
    if (!server->lock_tree) {
        return;
    }
    struct cwl_output *output;
    wl_list_for_each(output, &server->outputs, link) {
        cover(server, output);
    }
    // One that shows the same as another may show more around its edges.
    wl_list_for_each(output, &server->mirrors, link) {
        cover(server, output);
    }
    if (!server->lock) {
        return;
    }
    // The lock screen's surfaces are their screens' size, where they are.
    struct wlr_session_lock_surface_v1 *lock_surface;
    wl_list_for_each(lock_surface, &server->lock->surfaces, link) {
        struct cwl_lock_surface *surface = lock_surface->data;
        if (!surface) {
            continue;
        }
        struct wlr_box box;
        wlr_output_layout_get_box(server->output_layout, lock_surface->output, &box);
        wlr_scene_node_set_position(&surface->scene->node, box.x, box.y);
        if (box.width != surface->width || box.height != surface->height) {
            surface->width = box.width;
            surface->height = box.height;
            wlr_session_lock_surface_v1_configure(lock_surface, box.width, box.height);
        }
    }
}

void cwl_lock_output_destroyed(struct cwl_output *output) {
    if (output->lock_backdrop) {
        wlr_scene_node_destroy(&output->lock_backdrop->node);
        output->lock_backdrop = NULL;
    }
}

// MARK: Surfaces

static void lock_surface_map(struct wl_listener *listener, void *data) {
    struct cwl_lock_surface *surface = wl_container_of(listener, surface, map);
    focus_lock_surface(surface->server);
}

static void lock_surface_destroy(struct wl_listener *listener, void *data) {
    struct cwl_lock_surface *surface = wl_container_of(listener, surface, destroy);
    CWLServer *server = surface->server;
    bool focused = server->seat->keyboard_state.focused_surface == surface->lock_surface->surface;
    surface->lock_surface->data = NULL;
    wl_list_remove(&surface->map.link);
    wl_list_remove(&surface->destroy.link);
    // The scene tree goes with the surface.
    free(surface);
    // The keyboard goes to another screen's.
    if (focused && server->locked) {
        wlr_seat_keyboard_notify_clear_focus(server->seat);
        focus_lock_surface(server);
    }
}

static void lock_new_surface(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, lock_new_surface);
    struct wlr_session_lock_surface_v1 *lock_surface = data;
    struct cwl_lock_surface *surface = calloc(1, sizeof(*surface));
    if (!surface) {
        return;
    }
    surface->server = server;
    surface->lock_surface = lock_surface;
    surface->scene = wlr_scene_subsurface_tree_create(server->lock_tree, lock_surface->surface);
    if (!surface->scene) {
        free(surface);
        return;
    }
    lock_surface->data = surface;
    surface->map.notify = lock_surface_map;
    wl_signal_add(&lock_surface->surface->events.map, &surface->map);
    surface->destroy.notify = lock_surface_destroy;
    wl_signal_add(&lock_surface->events.destroy, &surface->destroy);
    cwl_lock_arrange(server);
}

// MARK: Locking

/// Forgets the lock screen, which unlocked or went away.
static void forget_lock(CWLServer *server) {
    wl_list_remove(&server->lock_new_surface.link);
    wl_list_remove(&server->lock_unlock.link);
    wl_list_remove(&server->lock_destroy.link);
    server->lock = NULL;
}

static void lock_unlock(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, lock_unlock);
    forget_lock(server);
    server->locked = false;
    wlr_scene_node_set_enabled(&server->lock_tree->node, false);
    // The keyboard goes back to whoever had it.
    if (server->exclusive_layer) {
        cwl_server_keyboard_enter(server, server->exclusive_layer->surface);
    } else if (server->focused_toplevel) {
        cwl_server_keyboard_enter(server, cwl_toplevel_surface(server->focused_toplevel));
    } else {
        wlr_seat_keyboard_notify_clear_focus(server->seat);
    }
    wlr_log(WLR_INFO, "The session is unlocked");
}

static int lock_gone(void *data) {
    CWLServer *server = data;
    if (server->locked && !server->lock && server->callbacks.lock_screen_gone) {
        server->callbacks.lock_screen_gone(server->callbacks.context);
    }
    return 0;
}

static void lock_destroy(struct wl_listener *listener, void *data) {
    // The lock screen went away without unlocking: the session stays
    // locked, and black, until another one unlocks it.
    CWLServer *server = wl_container_of(listener, server, lock_destroy);
    forget_lock(server);
    wlr_seat_keyboard_notify_clear_focus(server->seat);
    wlr_seat_pointer_clear_focus(server->seat);
    wlr_log(WLR_ERROR, "The lock screen went away; the session stays locked");
    // Another is asked for, a little later so one that can't stay up
    // isn't started over and over without a pause.
    if (!server->lock_gone_timer) {
        server->lock_gone_timer = wl_event_loop_add_timer(wl_display_get_event_loop(server->display), lock_gone, server);
    }
    if (server->lock_gone_timer) {
        wl_event_source_timer_update(server->lock_gone_timer, 1000);
    }
}

static void new_lock(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, new_lock);
    struct wlr_session_lock_v1 *lock = data;
    // One lock screen at a time.
    if (server->lock) {
        wlr_session_lock_v1_destroy(lock);
        return;
    }
    server->lock = lock;
    server->lock_new_surface.notify = lock_new_surface;
    wl_signal_add(&lock->events.new_surface, &server->lock_new_surface);
    server->lock_unlock.notify = lock_unlock;
    wl_signal_add(&lock->events.unlock, &server->lock_unlock);
    server->lock_destroy.notify = lock_destroy;
    wl_signal_add(&lock->events.destroy, &server->lock_destroy);

    // Whatever the pointer was doing is over, and nothing but the lock
    // screen has the keyboard or the pointer from here.
    cwl_server_end_grab(server);
    server->title_bar_pressed = NULL;
    server->locked = true;
    wlr_seat_keyboard_notify_clear_focus(server->seat);
    wlr_seat_pointer_clear_focus(server->seat);
    cwl_server_set_cursor_name(server, "default");
    // Over everything, whatever came since.
    wlr_scene_node_raise_to_top(&server->lock_tree->node);
    wlr_scene_node_set_enabled(&server->lock_tree->node, true);
    cwl_lock_arrange(server);
    // Every screen is black from the next frame, so the lock holds.
    wlr_session_lock_v1_send_locked(lock);
    wlr_log(WLR_INFO, "The session is locked");
}

bool cwl_server_is_locked(CWLServer *server) {
    return server->locked;
}

// MARK: Starting

bool cwl_lock_init(CWLServer *server) {
    server->lock_manager = wlr_session_lock_manager_v1_create(server->display);
    server->lock_tree = wlr_scene_tree_create(&server->scene->tree);
    if (!server->lock_manager || !server->lock_tree) {
        return false;
    }
    wlr_scene_node_set_enabled(&server->lock_tree->node, false);
    server->new_lock.notify = new_lock;
    wl_signal_add(&server->lock_manager->events.new_lock, &server->new_lock);
    server->lock_ready = true;
    return true;
}

void cwl_lock_finish(CWLServer *server) {
    if (!server->lock_ready) {
        return;
    }
    server->lock_ready = false;
    wl_list_remove(&server->new_lock.link);
    if (server->lock_gone_timer) {
        wl_event_source_remove(server->lock_gone_timer);
        server->lock_gone_timer = NULL;
    }
    if (server->lock) {
        forget_lock(server);
    }
}

#else

bool cwl_server_is_locked(CWLServer *server) { return false; }

#endif
