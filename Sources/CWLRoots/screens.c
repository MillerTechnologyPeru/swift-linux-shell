//
//  screens.c
//  swift-linux-shell
//
//  Arranging the screens: where each is among the others, its mode, scale
//  and rotation. Any app can ask, over wlr-output-management, as wlr-randr,
//  kanshi and settings apps do, and Swift can, to put back an arrangement
//  it kept. The screens are also described to apps over xdg-output.
//
//  A screen can't be turned off here: the shell's own surfaces are on the
//  first one, and nothing moves them yet.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <wlr/backend/drm.h>
#include <wlr/types/wlr_output_management_v1.h>
#include <wlr/types/wlr_xdg_output_v1.h>
#include <wlr/util/box.h>
#include "server.h"

/// Tells apps how the screens are now.
static void send_configuration(CWLServer *server) {
    struct wlr_output_configuration_v1 *configuration = wlr_output_configuration_v1_create();
    if (!configuration) {
        return;
    }
    struct cwl_output *output;
    wl_list_for_each(output, &server->outputs, link) {
        struct wlr_output_configuration_head_v1 *head =
            wlr_output_configuration_head_v1_create(configuration, output->wlr_output);
        if (!head) {
            continue;
        }
        struct wlr_box box;
        wlr_output_layout_get_box(server->output_layout, output->wlr_output, &box);
        head->state.x = box.x;
        head->state.y = box.y;
    }
    // The manager keeps it, and frees the one before.
    wlr_output_manager_v1_set_configuration(server->output_manager, configuration);
}

static void layout_changed(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, output_layout_change);
    // Screens are moved one at a time, and the ones not yet moved may be
    // anywhere on the way: nothing follows until they all have been.
    if (server->screens_arranging) {
        return;
    }
    // The menu bar, the dock and the rest go where their screens went, and
    // the windows follow the areas left for them.
    struct cwl_output *output;
    wl_list_for_each(output, &server->outputs, link) {
        cwl_output_arrange_layers(output);
    }
    cwl_lock_arrange(server);
    send_configuration(server);
}

void cwl_server_begin_arranging_screens(CWLServer *server) {
    server->screens_arranging = true;
    struct cwl_output *output;
    wl_list_for_each(output, &server->outputs, link) {
        wlr_output_layout_get_box(server->output_layout, output->wlr_output, &output->box_before);
    }
}

void cwl_server_end_arranging_screens(CWLServer *server) {
    if (!server->screens_arranging) {
        return;
    }
    server->screens_arranging = false;
    // Each window goes with the screen its middle was on, to the same place
    // on it. Hidden ones too: minimized, or on another space.
    CWLToplevel *toplevel;
    wl_list_for_each(toplevel, &server->toplevels, link) {
        if (!toplevel->mapped) {
            continue;
        }
        struct wlr_box content;
        cwl_toplevel_content_box(toplevel, &content);
        struct wlr_scene_node *node = &toplevel->scene_tree->node;
        double x = node->x + content.x + content.width / 2.0;
        double y = node->y + content.y + content.height / 2.0;
        struct cwl_output *output;
        wl_list_for_each(output, &server->outputs, link) {
            if (!wlr_box_contains_point(&output->box_before, x, y)) {
                continue;
            }
            struct wlr_box box;
            wlr_output_layout_get_box(server->output_layout, output->wlr_output, &box);
            if (box.x != output->box_before.x || box.y != output->box_before.y) {
                cwl_toplevel_set_position(toplevel, node->x + box.x - output->box_before.x,
                                          node->y + box.y - output->box_before.y);
            }
            break;
        }
    }
    layout_changed(&server->output_layout_change, NULL);
}

void cwl_screens_changed(CWLServer *server, bool arranged) {
    if (server->callbacks.screens_changed) {
        server->callbacks.screens_changed(server->callbacks.context, arranged);
    }
}

/// A screen's state as an app asked for it. The scale comes in 256ths, and
/// is made the nearest in 120ths, which apps are told it in: asking for
/// what a screen has then changes nothing, where 5/3 would come back as
/// 1.6640625.
static void state_as_asked(struct wlr_output_configuration_head_v1 *head, struct wlr_output_state *state) {
    wlr_output_state_init(state);
    wlr_output_head_v1_state_apply(&head->state, state);
    if (state->committed & WLR_OUTPUT_STATE_SCALE) {
        wlr_output_state_set_scale(state, roundf(state->scale * 120) / 120);
    }
}

/// Whether the screens can be as asked, and makes them so unless it's only
/// a question.
static bool apply(CWLServer *server, struct wlr_output_configuration_v1 *configuration, bool test) {
    struct wlr_output_configuration_head_v1 *head;
    wl_list_for_each(head, &configuration->heads, link) {
        if (!head->state.enabled) {
            return false;
        }
        struct wlr_output_state state;
        state_as_asked(head, &state);
        bool ok = wlr_output_test_state(head->state.output, &state);
        wlr_output_state_finish(&state);
        if (!ok) {
            return false;
        }
    }
    if (test) {
        return true;
    }
    bool applied = true;
    cwl_server_begin_arranging_screens(server);
    wl_list_for_each(head, &configuration->heads, link) {
        struct wlr_output *wlr_output = head->state.output;
        struct wlr_output_state state;
        state_as_asked(head, &state);
        applied = wlr_output_commit_state(wlr_output, &state);
        wlr_output_state_finish(&state);
        if (!applied) {
            break;
        }
        // The scene's output follows the layout's, which is already there.
        wlr_output_layout_add(server->output_layout, wlr_output, head->state.x, head->state.y);
    }
    // A mode or a scale changes a screen's size without moving any, so
    // what's on the screens is always laid out again.
    cwl_server_end_arranging_screens(server);
    return applied;
}

static void configuration_apply(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, output_configuration_apply);
    struct wlr_output_configuration_v1 *configuration = data;
    if (apply(server, configuration, false)) {
        wlr_output_configuration_v1_send_succeeded(configuration);
    } else {
        wlr_output_configuration_v1_send_failed(configuration);
    }
    wlr_output_configuration_v1_destroy(configuration);
    cwl_screens_changed(server, true);
}

static void configuration_test(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, output_configuration_test);
    struct wlr_output_configuration_v1 *configuration = data;
    if (apply(server, configuration, true)) {
        wlr_output_configuration_v1_send_succeeded(configuration);
    } else {
        wlr_output_configuration_v1_send_failed(configuration);
    }
    wlr_output_configuration_v1_destroy(configuration);
}

// MARK: For Swift

enum wl_output_transform cwl_panel_transform(struct wlr_output *output) {
    // The kernel knows which panels are mounted sideways or upside down,
    // from its quirk table or the firmware, and says so in the connector's
    // "panel orientation" property.
    return wlr_output_is_drm(output) ? wlr_drm_connector_get_panel_orientation(output) : WL_OUTPUT_TRANSFORM_NORMAL;
}

static struct cwl_output *screen_at(CWLServer *server, int32_t index) {
    struct cwl_output *output;
    wl_list_for_each(output, &server->outputs, link) {
        if (index-- == 0) {
            return output;
        }
    }
    return NULL;
}

int32_t cwl_server_screen_count(CWLServer *server) {
    return wl_list_length(&server->outputs);
}

CWLScreen cwl_server_screen_at(CWLServer *server, int32_t index) {
    struct cwl_output *output = index >= 0 ? screen_at(server, index) : NULL;
    if (!output) {
        return (CWLScreen){ 0 };
    }
    struct wlr_box box;
    wlr_output_layout_get_box(server->output_layout, output->wlr_output, &box);
    return (CWLScreen){
        .name = output->wlr_output->name,
        .make = output->wlr_output->make,
        .model = output->wlr_output->model,
        .box = { box.x, box.y, box.width, box.height },
        .scale = output->wlr_output->scale,
        .transform = output->wlr_output->transform,
        .panel_transform = cwl_panel_transform(output->wlr_output),
        .pixel_width = output->wlr_output->width,
        .pixel_height = output->wlr_output->height,
        .physical_width = output->wlr_output->phys_width,
        .physical_height = output->wlr_output->phys_height,
    };
}

bool cwl_server_place_screen(CWLServer *server, const char *name, int32_t x, int32_t y, float scale, int32_t transform) {
    if (transform < WL_OUTPUT_TRANSFORM_NORMAL || transform > WL_OUTPUT_TRANSFORM_FLIPPED_270) {
        return false;
    }
    struct cwl_output *output;
    wl_list_for_each(output, &server->outputs, link) {
        struct wlr_output *wlr_output = output->wlr_output;
        if (!name || strcmp(wlr_output->name, name) != 0) {
            continue;
        }
        bool scaled = scale > 0 && scale != wlr_output->scale;
        bool turned = transform != (int32_t)wlr_output->transform;
        if (scaled || turned) {
            struct wlr_output_state state;
            wlr_output_state_init(&state);
            if (scaled) {
                wlr_output_state_set_scale(&state, scale);
            }
            if (turned) {
                wlr_output_state_set_transform(&state, transform);
            }
            bool committed = wlr_output_commit_state(wlr_output, &state);
            wlr_output_state_finish(&state);
            if (!committed) {
                return false;
            }
        }
        wlr_output_layout_add(server->output_layout, wlr_output, x, y);
        return true;
    }
    return false;
}

// MARK: Starting

bool cwl_screens_init(CWLServer *server) {
    server->output_manager = wlr_output_manager_v1_create(server->display);
    if (!server->output_manager || !wlr_xdg_output_manager_v1_create(server->display, server->output_layout)) {
        return false;
    }
    server->output_configuration_apply.notify = configuration_apply;
    wl_signal_add(&server->output_manager->events.apply, &server->output_configuration_apply);
    server->output_configuration_test.notify = configuration_test;
    wl_signal_add(&server->output_manager->events.test, &server->output_configuration_test);
    server->output_layout_change.notify = layout_changed;
    wl_signal_add(&server->output_layout->events.change, &server->output_layout_change);
    server->screens_ready = true;
    return true;
}

void cwl_screens_finish(CWLServer *server) {
    if (!server->screens_ready) {
        return;
    }
    server->screens_ready = false;
    wl_list_remove(&server->output_configuration_apply.link);
    wl_list_remove(&server->output_configuration_test.link);
    wl_list_remove(&server->output_layout_change.link);
}

#else

int32_t cwl_server_screen_count(CWLServer *server) { return 0; }
CWLScreen cwl_server_screen_at(CWLServer *server, int32_t index) { return (CWLScreen){ 0 }; }
void cwl_server_begin_arranging_screens(CWLServer *server) {}
void cwl_server_end_arranging_screens(CWLServer *server) {}
bool cwl_server_place_screen(CWLServer *server, const char *name, int32_t x, int32_t y, float scale, int32_t transform) { return false; }

#endif
