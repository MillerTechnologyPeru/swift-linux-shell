//
//  idle.c
//  swift-linux-shell
//
//  Idleness: how long since anyone pressed a key or moved the pointer.
//  Apps hear over ext-idle-notify, as swayidle and the like do, and hold
//  it off over idle-inhibit, as a video player does while it plays. Swift
//  is told after a while of its own choosing, and again after others, to
//  dim the screens, turn them off and lock them, and have the computer
//  sleep. The screens come back on with the next key or pointer move.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <math.h>
#include <stdlib.h>
#include <wlr/types/wlr_idle_inhibit_v1.h>
#include <wlr/types/wlr_idle_notify_v1.h>
#include <wlr/types/wlr_layer_shell_v1.h>
#include <wlr/types/wlr_output.h>
#include <wlr/types/wlr_output_layout.h>
#include <wlr/types/wlr_session_lock_v1.h>
#include "server.h"

/// An app's hold on idleness.
struct cwl_idle_inhibitor {
    CWLServer *server;
    struct wlr_idle_inhibitor_v1 *inhibitor;
    struct wl_listener destroy;
};

/// Whether an app holds idleness off: one with a surface that's shown
/// and asked for it. The shell's own surfaces don't count, in a layer of
/// the screen or the lock screen's, since they're always there.
static bool is_inhibited(CWLServer *server) {
    struct wlr_idle_inhibitor_v1 *inhibitor;
    wl_list_for_each(inhibitor, &server->idle_inhibit->inhibitors, link) {
        struct wlr_surface *surface = wlr_surface_get_root_surface(inhibitor->surface);
        if (!surface->mapped ||
            wlr_layer_surface_v1_try_from_wlr_surface(surface) ||
            wlr_session_lock_surface_v1_try_from_wlr_surface(surface)) {
            continue;
        }
        return true;
    }
    return false;
}

/// Starts the wait over, or ends it with no timeout.
static void rearm(CWLServer *server) {
    if (server->idle_timer) {
        server->idle_wait = server->idle_timeout;
        wl_event_source_timer_update(server->idle_timer, (int)server->idle_wait * 1000);
    }
}

void cwl_server_wait_idle(CWLServer *server, uint32_t seconds) {
    if (server->idle_timer && seconds > 0) {
        server->idle_wait = seconds;
        wl_event_source_timer_update(server->idle_timer, (int)seconds * 1000);
    }
}

static int idle_timeout(void *data) {
    CWLServer *server = data;
    // An app holding idleness off holds this off too; it's looked at again
    // when the time has passed once more.
    bool inhibited = is_inhibited(server);
    wlr_idle_notifier_v1_set_inhibited(server->idle_notifier, inhibited);
    if (inhibited) {
        cwl_server_wait_idle(server, server->idle_wait);
        return 0;
    }
    // Not again until it's asked for, or someone is back.
    if (server->callbacks.idle) {
        server->idle = true;
        server->callbacks.idle(server->callbacks.context);
    }
    return 0;
}

static void turn(struct wl_list *outputs, bool on) {
    struct cwl_output *output;
    wl_list_for_each(output, outputs, link) {
        struct wlr_output_state state;
        wlr_output_state_init(&state);
        wlr_output_state_set_enabled(&state, on);
        // One that can't be turned off stays on, and shows what it did.
        if (!wlr_output_commit_state(output->wlr_output, &state)) {
            wlr_log(WLR_ERROR, "Could not turn %s %s", output->wlr_output->name, on ? "on" : "off");
        }
        wlr_output_state_finish(&state);
        if (on) {
            output->needs_tint = true;
            wlr_output_schedule_frame(output->wlr_output);
        }
    }
}

void cwl_server_set_screens_on(CWLServer *server, bool on) {
    if (server->screens_off == !on) {
        return;
    }
    server->screens_off = !on;
    turn(&server->outputs, on);
    turn(&server->mirrors, on);
    wlr_log(WLR_INFO, "The screens are %s", on ? "on" : "off");
}

bool cwl_server_screens_are_on(CWLServer *server) {
    return !server->screens_off;
}

void cwl_idle_activity(CWLServer *server) {
    if (!server->idle_notifier) {
        return;
    }
    // Someone is back.
    cwl_server_set_screens_on(server, true);
    wlr_idle_notifier_v1_notify_activity(server->idle_notifier, server->seat);
    bool was_idle = server->idle;
    server->idle = false;
    rearm(server);
    if (was_idle && server->callbacks.idle_ended) {
        server->callbacks.idle_ended(server->callbacks.context);
    }
}

void cwl_server_note_activity(CWLServer *server) {
    cwl_idle_activity(server);
}

// MARK: Dimming

/// How long the screens take to darken, in milliseconds, and how often they
/// do a little.
static const int dimming_duration = 1000;
static const int dimming_interval = 32;

static void show_dimming(CWLServer *server) {
    if (server->dimming <= 0) {
        if (server->dimmer) {
            wlr_scene_node_destroy(&server->dimmer->node);
            server->dimmer = NULL;
        }
        return;
    }
    float color[4] = {0, 0, 0, (float)server->dimming};
    struct wlr_box box;
    wlr_output_layout_get_box(server->output_layout, NULL, &box);
    if (!server->dimmer) {
        server->dimmer = wlr_scene_rect_create(&server->scene->tree, box.width, box.height, color);
        if (!server->dimmer) {
            return;
        }
    }
    wlr_scene_rect_set_color(server->dimmer, color);
    wlr_scene_rect_set_size(server->dimmer, box.width, box.height);
    wlr_scene_node_set_position(&server->dimmer->node, box.x, box.y);
    wlr_scene_node_raise_to_top(&server->dimmer->node);
}

static int dimming_tick(void *data) {
    CWLServer *server = data;
    double step = server->dimming_goal * dimming_interval / dimming_duration;
    server->dimming = fmin(server->dimming + step, server->dimming_goal);
    show_dimming(server);
    if (server->dimming < server->dimming_goal) {
        wl_event_source_timer_update(server->dimming_timer, dimming_interval);
    }
    return 0;
}

void cwl_server_set_dimming(CWLServer *server, double amount) {
    server->dimming_goal = fmin(fmax(amount, 0), 1);
    if (server->dimming_goal > 0 && server->effects && !server->dimming_timer) {
        server->dimming_timer = wl_event_loop_add_timer(wl_display_get_event_loop(server->display), dimming_tick, server);
    }
    if (server->dimming_goal > 0 && server->effects && server->dimming_timer) {
        wl_event_source_timer_update(server->dimming_timer, dimming_interval);
        return;
    }
    if (server->dimming_timer) {
        wl_event_source_timer_update(server->dimming_timer, 0);
    }
    server->dimming = server->dimming_goal;
    show_dimming(server);
}

void cwl_server_set_idle_timeout(CWLServer *server, uint32_t seconds) {
    server->idle_timeout = seconds;
    server->idle = false;
    rearm(server);
}

// MARK: Inhibitors

static void inhibitor_destroy(struct wl_listener *listener, void *data) {
    struct cwl_idle_inhibitor *inhibitor = wl_container_of(listener, inhibitor, destroy);
    CWLServer *server = inhibitor->server;
    wl_list_remove(&inhibitor->destroy.link);
    // Out of the list before the others are looked at.
    wl_list_remove(&inhibitor->inhibitor->link);
    wl_list_init(&inhibitor->inhibitor->link);
    free(inhibitor);
    wlr_idle_notifier_v1_set_inhibited(server->idle_notifier, is_inhibited(server));
}

static void new_inhibitor(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, new_idle_inhibitor);
    struct wlr_idle_inhibitor_v1 *wlr_inhibitor = data;
    struct cwl_idle_inhibitor *inhibitor = calloc(1, sizeof(*inhibitor));
    if (!inhibitor) {
        return;
    }
    inhibitor->server = server;
    inhibitor->inhibitor = wlr_inhibitor;
    inhibitor->destroy.notify = inhibitor_destroy;
    wl_signal_add(&wlr_inhibitor->events.destroy, &inhibitor->destroy);
    // A surface that isn't shown yet, or has no role yet, is looked at
    // again when the time is up.
    wlr_idle_notifier_v1_set_inhibited(server->idle_notifier, is_inhibited(server));
}

// MARK: Starting

bool cwl_idle_init(CWLServer *server) {
    server->idle_notifier = wlr_idle_notifier_v1_create(server->display);
    server->idle_inhibit = wlr_idle_inhibit_v1_create(server->display);
    server->idle_timer = wl_event_loop_add_timer(wl_display_get_event_loop(server->display), idle_timeout, server);
    if (!server->idle_notifier || !server->idle_inhibit || !server->idle_timer) {
        return false;
    }
    server->new_idle_inhibitor.notify = new_inhibitor;
    wl_signal_add(&server->idle_inhibit->events.new_inhibitor, &server->new_idle_inhibitor);
    server->idle_ready = true;
    return true;
}

void cwl_idle_finish(CWLServer *server) {
    if (server->idle_timer) {
        wl_event_source_remove(server->idle_timer);
        server->idle_timer = NULL;
    }
    if (server->dimming_timer) {
        wl_event_source_remove(server->dimming_timer);
        server->dimming_timer = NULL;
    }
    if (server->idle_ready) {
        server->idle_ready = false;
        wl_list_remove(&server->new_idle_inhibitor.link);
    }
}

#else

void cwl_server_set_idle_timeout(CWLServer *server, uint32_t seconds) {}
void cwl_server_wait_idle(CWLServer *server, uint32_t seconds) {}
void cwl_server_note_activity(CWLServer *server) {}
void cwl_server_set_dimming(CWLServer *server, double amount) {}
void cwl_server_set_screens_on(CWLServer *server, bool on) {}
bool cwl_server_screens_are_on(CWLServer *server) { return true; }

#endif
