//
//  screens.c
//  swift-linux-shell
//
//  Arranging the screens: where each is among the others, its mode, scale
//  and rotation. Any app can ask, over wlr-output-management, as wlr-randr,
//  kanshi and settings apps do, and Swift can, to put back an arrangement
//  it kept. The screens are also described to apps over xdg-output.
//
//  The screens windows are on are in `outputs`, and what's the shell's is on
//  the first. One that shows the same as another is at the same place in the
//  layout, and apps aren't told there is one. One that's off isn't in the
//  layout. The last screen can't be either.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <wlr/backend/drm.h>
#include <wlr/backend/headless.h>
#include <wlr/types/wlr_output_management_v1.h>
#include <wlr/types/wlr_xdg_output_v1.h>
#include <wlr/util/box.h>
#include "server.h"
#if CWL_WLR_AT_LEAST(0, 20)
#include <wlr/render/color.h>
#endif

static void add_heads(struct wlr_output_configuration_v1 *configuration, struct wl_list *outputs) {
    struct cwl_output *output;
    wl_list_for_each(output, outputs, link) {
        struct wlr_output_configuration_head_v1 *head =
            wlr_output_configuration_head_v1_create(configuration, output->wlr_output);
        if (!head) {
            continue;
        }
        struct wlr_box box;
        wlr_output_layout_get_box(output->server->output_layout, output->wlr_output, &box);
        head->state.x = box.x;
        head->state.y = box.y;
    }
}

/// Tells apps how the screens are now.
static void send_configuration(CWLServer *server) {
    struct wlr_output_configuration_v1 *configuration = wlr_output_configuration_v1_create();
    if (!configuration) {
        return;
    }
    add_heads(configuration, &server->outputs);
    add_heads(configuration, &server->mirrors);
    add_heads(configuration, &server->outputs_off);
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

static void mirror(struct cwl_output *output, struct cwl_output *mirrored);

static int min_int(int a, int b) {
    return a < b ? a : b;
}

void cwl_server_begin_arranging_screens(CWLServer *server) {
    server->screens_arranging = true;
    struct cwl_output *output;
    wl_list_for_each(output, &server->outputs, link) {
        wlr_output_layout_get_box(server->output_layout, output->wlr_output, &output->box_before);
    }
    wl_list_for_each(output, &server->mirrors, link) {
        output->box_before = (struct wlr_box){ 0 };
    }
    wl_list_for_each(output, &server->outputs_off, link) {
        output->box_before = (struct wlr_box){ 0 };
    }
}

/// The screen of a list that a point was on before.
static struct cwl_output *screen_before(struct wl_list *outputs, double x, double y) {
    struct cwl_output *output;
    wl_list_for_each(output, outputs, link) {
        if (wlr_box_contains_point(&output->box_before, x, y)) {
            return output;
        }
    }
    return NULL;
}

void cwl_server_end_arranging_screens(CWLServer *server) {
    if (!server->screens_arranging) {
        return;
    }
    // One that shows the same as another goes where that one went.
    struct cwl_output *mirroring;
    wl_list_for_each(mirroring, &server->mirrors, link) {
        mirror(mirroring, mirroring->mirrored);
    }
    server->screens_arranging = false;
    cwl_layers_follow_primary(server, NULL);
    // Each window goes with the screen its middle was on, to the same place
    // on it, or on the first if that one isn't windows' any more. Hidden
    // ones too: minimized, or on another space.
    CWLToplevel *toplevel;
    wl_list_for_each(toplevel, &server->toplevels, link) {
        if (!toplevel->mapped || wl_list_empty(&server->outputs)) {
            continue;
        }
        struct wlr_box content;
        cwl_toplevel_content_box(toplevel, &content);
        struct wlr_scene_node *node = &toplevel->scene_tree->node;
        double x = node->x + content.x + content.width / 2.0;
        double y = node->y + content.y + content.height / 2.0;
        struct cwl_output *output = screen_before(&server->outputs, x, y);
        struct cwl_output *gone = output ? NULL : screen_before(&server->mirrors, x, y);
        if (!output && !gone) {
            gone = screen_before(&server->outputs_off, x, y);
        }
        if (!output && !gone) {
            continue;
        }
        struct wlr_box before = output ? output->box_before : gone->box_before;
        if (!output) {
            output = wl_container_of(server->outputs.next, output, link);
        }
        struct wlr_box box;
        wlr_output_layout_get_box(server->output_layout, output->wlr_output, &box);
        int to_x = node->x + box.x - before.x;
        int to_y = node->y + box.y - before.y;
        if (gone) {
            // Its middle on the screen too, which may be a smaller one.
            to_x = min_int(to_x, box.x + box.width - content.x - content.width / 2 - 1);
            to_y = min_int(to_y, box.y + box.height - content.y - content.height / 2 - 1);
        }
        if (to_x != node->x || to_y != node->y) {
            cwl_toplevel_set_position(toplevel, to_x, to_y);
        }
    }
    layout_changed(&server->output_layout_change, NULL);
}

void cwl_screens_changed(CWLServer *server, bool arranged) {
    if (server->callbacks.screens_changed) {
        server->callbacks.screens_changed(server->callbacks.context, arranged);
    }
}

// MARK: What each is used for

/// Has the output shown from a place in the layout.
static void put_in_layout(struct cwl_output *output, const struct wlr_box *at) {
    CWLServer *server = output->server;
    struct wlr_output_layout_output *layout_output = at
        ? wlr_output_layout_add(server->output_layout, output->wlr_output, at->x, at->y)
        : wlr_output_layout_add_auto(server->output_layout, output->wlr_output);
    if (layout_output && !wlr_scene_get_scene_output(server->scene, output->wlr_output)) {
        struct wlr_scene_output *scene_output = wlr_scene_output_create(server->scene, output->wlr_output);
        if (scene_output) {
            wlr_scene_output_layout_add_output(server->scene_layout, layout_output, scene_output);
        }
    }
}

/// Puts an output in the list for what it's used for, last.
static void set_role(struct cwl_output *output, enum cwl_screen_role role) {
    CWLServer *server = output->server;
    if (role == output->role) {
        return;
    }
    wl_list_remove(&output->link);
    output->role = role;
    output->mirrored = NULL;
    switch (role) {
    case CWL_SCREEN_SHOWN: wl_list_insert(server->outputs.prev, &output->link); break;
    case CWL_SCREEN_MIRROR: wl_list_insert(server->mirrors.prev, &output->link); break;
    case CWL_SCREEN_OFF: wl_list_insert(server->outputs_off.prev, &output->link); break;
    case CWL_SCREEN_NEW: wl_list_init(&output->link); break;
    }
}

static void mirror(struct cwl_output *output, struct cwl_output *mirrored) {
    struct wlr_box box;
    wlr_output_layout_get_box(output->server->output_layout, mirrored->wlr_output, &box);
    put_in_layout(output, &box);
    // It's the layout's to make. Apps see one screen.
    wlr_output_destroy_global(output->wlr_output);
    output->mirrored = mirrored;
}

/// Windows aren't on the output any more: what's the shell's goes to the
/// first screen, an app's surface that was for this one closes, and what
/// showed the same as it shows the first.
static void leave_shown(struct cwl_output *output, enum cwl_screen_role role) {
    CWLServer *server = output->server;
    bool was_shown = output->role == CWL_SCREEN_SHOWN;
    set_role(output, role);
    if (!was_shown) {
        return;
    }
    cwl_layers_follow_primary(server, output);
    cwl_output_close_layer_surfaces(output);
    output->usable_area = (struct wlr_box){ 0 };
    if (wl_list_empty(&server->outputs)) {
        return;
    }
    struct cwl_output *first = wl_container_of(server->outputs.next, first, link);
    struct cwl_output *other;
    wl_list_for_each(other, &server->mirrors, link) {
        if (other->mirrored == output) {
            mirror(other, first);
        }
    }
}

void cwl_screens_show(struct cwl_output *output, const struct wlr_box *at) {
    set_role(output, CWL_SCREEN_SHOWN);
    put_in_layout(output, at);
}

static CWLScreenMode current_mode(struct cwl_output *output) {
    struct wlr_output *wlr_output = output->wlr_output;
    if (wlr_output->width <= 0) {
        return output->mode_before;
    }
    return (CWLScreenMode){ wlr_output->width, wlr_output->height, wlr_output->refresh };
}

static bool turn_off(struct cwl_output *output) {
    CWLServer *server = output->server;
    if (output->role == CWL_SCREEN_OFF) {
        return true;
    }
    if (output->role == CWL_SCREEN_SHOWN && wl_list_length(&server->outputs) < 2) {
        return false;
    }
    output->mode_before = current_mode(output);
    leave_shown(output, CWL_SCREEN_OFF);
    cwl_lock_output_destroyed(output);
    struct wlr_scene_output *scene_output = wlr_scene_get_scene_output(server->scene, output->wlr_output);
    if (scene_output) {
        wlr_scene_output_destroy(scene_output);
    }
    wlr_output_layout_remove(server->output_layout, output->wlr_output);
    struct wlr_output_state state;
    wlr_output_state_init(&state);
    wlr_output_state_set_enabled(&state, false);
    if (!wlr_output_commit_state(output->wlr_output, &state)) {
        wlr_log(WLR_ERROR, "Could not turn %s off", output->wlr_output->name);
    }
    wlr_output_state_finish(&state);
    return true;
}

/// Asks for a mode in a state: the screen's own of that size whose rate is
/// nearest, or any for a screen without modes, which has no real ones.
static void set_mode(struct wlr_output *wlr_output, struct wlr_output_state *state, CWLScreenMode wanted) {
    if (wanted.width <= 0 || wanted.height <= 0) {
        return;
    }
    struct wlr_output_mode *nearest = NULL;
    struct wlr_output_mode *mode;
    wl_list_for_each(mode, &wlr_output->modes, link) {
        if (mode->width == wanted.width && mode->height == wanted.height &&
            (!nearest || abs(mode->refresh - wanted.refresh) < abs(nearest->refresh - wanted.refresh))) {
            nearest = mode;
        }
    }
    if (nearest) {
        wlr_output_state_set_mode(state, nearest);
    } else if (wl_list_empty(&wlr_output->modes)) {
        wlr_output_state_set_custom_mode(state, wanted.width, wanted.height, wanted.refresh);
    }
}

void cwl_screens_remove(struct cwl_output *output) {
    CWLServer *server = output->server;
    if (output->role == CWL_SCREEN_SHOWN && wl_list_length(&server->outputs) == 1) {
        // Otherwise there'd be none to see anything on.
        struct cwl_output *other = NULL;
        if (!wl_list_empty(&server->mirrors)) {
            other = wl_container_of(server->mirrors.next, other, link);
        } else if (!wl_list_empty(&server->outputs_off)) {
            other = wl_container_of(server->outputs_off.next, other, link);
            struct wlr_output_state state;
            wlr_output_state_init(&state);
            wlr_output_state_set_enabled(&state, true);
            set_mode(other->wlr_output, &state, other->mode_before);
            if (!wlr_output_commit_state(other->wlr_output, &state)) {
                wlr_log(WLR_ERROR, "Could not turn %s on", other->wlr_output->name);
            }
            wlr_output_state_finish(&state);
            other->needs_tint = true;
        }
        if (other) {
            cwl_screens_show(other, NULL);
        }
    }
    leave_shown(output, CWL_SCREEN_NEW);
    cwl_lock_output_destroyed(output);
}

// MARK: Tint

/// Puts ramps in a state for red, green and blue, one after the other.
static bool set_ramps(struct wlr_output_state *state, size_t size, const uint16_t *ramps) {
#if CWL_WLR_AT_LEAST(0, 20)
    struct wlr_color_transform *transform = wlr_color_transform_init_lut_3x1d(size, ramps, ramps + size, ramps + 2 * size);
    if (!transform) {
        return false;
    }
    wlr_output_state_set_color_transform(state, transform);
    wlr_color_transform_unref(transform);
    return true;
#else
    return wlr_output_state_set_gamma_lut(state, size, ramps, ramps + size, ramps + 2 * size);
#endif
}

void cwl_screens_draw(struct cwl_output *output, struct wlr_scene_output *scene_output) {
    struct wlr_output *wlr_output = output->wlr_output;
    size_t size = output->needs_tint ? wlr_output_get_gamma_size(wlr_output) : 0;
    output->needs_tint = false;
    uint16_t *ramps = size > 0 ? calloc(size * 3, sizeof(uint16_t)) : NULL;
    if (!ramps) {
        wlr_scene_output_commit(scene_output, NULL);
        return;
    }
    for (int color = 0; color < 3; color++) {
        for (size_t i = 0; i < size; i++) {
            double full = size > 1 ? (double)i / (size - 1) : 1;
            ramps[color * size + i] = (uint16_t)lround(UINT16_MAX * full * output->server->tint[color]);
        }
    }
    struct wlr_output_state state;
    wlr_output_state_init(&state);
    if (wlr_scene_output_build_state(scene_output, &state, NULL)) {
        // With the picture, so there's no frame without one of them.
        bool tinted = set_ramps(&state, size, ramps) &&
            wlr_output_test_state(wlr_output, &state) && wlr_output_commit_state(wlr_output, &state);
        if (!tinted) {
            wlr_log(WLR_ERROR, "Could not tint %s", wlr_output->name);
            wlr_scene_output_commit(scene_output, NULL);
        }
    }
    wlr_output_state_finish(&state);
    free(ramps);
}

void cwl_server_set_tint(CWLServer *server, double red, double green, double blue) {
    if (server->tint[0] == red && server->tint[1] == green && server->tint[2] == blue) {
        return;
    }
    server->tint[0] = red;
    server->tint[1] = green;
    server->tint[2] = blue;
    struct wl_list *lists[] = { &server->outputs, &server->mirrors };
    for (int i = 0; i < 2; i++) {
        struct cwl_output *output;
        wl_list_for_each(output, lists[i], link) {
            output->needs_tint = true;
            wlr_output_schedule_frame(output->wlr_output);
        }
    }
}

// MARK: For apps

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

static struct cwl_output *screen_for(CWLServer *server, struct wlr_output *wlr_output) {
    struct wl_list *lists[] = { &server->outputs, &server->mirrors, &server->outputs_off };
    for (int i = 0; i < 3; i++) {
        struct cwl_output *output;
        wl_list_for_each(output, lists[i], link) {
            if (output->wlr_output == wlr_output) {
                return output;
            }
        }
    }
    return NULL;
}

/// Whether the screens can be as asked, and makes them so unless it's only
/// a question.
static bool apply(CWLServer *server, struct wlr_output_configuration_v1 *configuration, bool test) {
    struct wlr_output_configuration_head_v1 *head;
    bool leaves_one = false;
    wl_list_for_each(head, &configuration->heads, link) {
        leaves_one = leaves_one || head->state.enabled;
        struct wlr_output_state state;
        state_as_asked(head, &state);
        bool ok = wlr_output_test_state(head->state.output, &state);
        wlr_output_state_finish(&state);
        if (!ok) {
            return false;
        }
    }
    if (!leaves_one) {
        return false;
    }
    if (test) {
        return true;
    }
    bool applied = true;
    cwl_server_begin_arranging_screens(server);
    wl_list_for_each(head, &configuration->heads, link) {
        struct wlr_output *wlr_output = head->state.output;
        struct cwl_output *output = screen_for(server, wlr_output);
        if (!head->state.enabled || !output) {
            continue;
        }
        struct wlr_output_state state;
        state_as_asked(head, &state);
        applied = wlr_output_commit_state(wlr_output, &state);
        wlr_output_state_finish(&state);
        if (!applied) {
            break;
        }
        // The scene's output follows the layout's, which is already there.
        struct wlr_box at = { .x = head->state.x, .y = head->state.y };
        cwl_screens_show(output, &at);
    }
    // Once the others are on, for what's on these to go there.
    if (applied) {
        wl_list_for_each(head, &configuration->heads, link) {
            struct cwl_output *output = screen_for(server, head->state.output);
            if (!head->state.enabled && output) {
                applied = turn_off(output) && applied;
            }
        }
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
    if (index < 0) {
        return NULL;
    }
    struct wl_list *lists[] = { &server->outputs, &server->mirrors, &server->outputs_off };
    for (int i = 0; i < 3; i++) {
        struct cwl_output *output;
        wl_list_for_each(output, lists[i], link) {
            if (index-- == 0) {
                return output;
            }
        }
    }
    return NULL;
}

static struct cwl_output *screen_named(CWLServer *server, const char *name) {
    struct cwl_output *output;
    for (int32_t i = 0; name && (output = screen_at(server, i)); i++) {
        if (strcmp(output->wlr_output->name, name) == 0) {
            return output;
        }
    }
    return NULL;
}

int32_t cwl_server_screen_count(CWLServer *server) {
    return wl_list_length(&server->outputs) + wl_list_length(&server->mirrors) + wl_list_length(&server->outputs_off);
}

CWLScreen cwl_server_screen_at(CWLServer *server, int32_t index) {
    struct cwl_output *output = screen_at(server, index);
    if (!output) {
        return (CWLScreen){ 0 };
    }
    struct wlr_output *wlr_output = output->wlr_output;
    struct wlr_box box;
    wlr_output_layout_get_box(server->output_layout, wlr_output, &box);
    CWLScreenMode mode = current_mode(output);
    return (CWLScreen){
        .name = wlr_output->name,
        .make = wlr_output->make,
        .model = wlr_output->model,
        .box = { box.x, box.y, box.width, box.height },
        .scale = wlr_output->scale,
        .transform = wlr_output->transform,
        .panel_transform = cwl_panel_transform(wlr_output),
        .pixel_width = mode.width,
        .pixel_height = mode.height,
        .physical_width = wlr_output->phys_width,
        .physical_height = wlr_output->phys_height,
        .refresh = mode.refresh,
        .on = output->role != CWL_SCREEN_OFF,
        .mirrored = output->mirrored ? output->mirrored->wlr_output->name : NULL,
        .has_variable_refresh = wlr_output->adaptive_sync_supported,
        .variable_refresh = wlr_output->adaptive_sync_status == WLR_OUTPUT_ADAPTIVE_SYNC_ENABLED,
        .can_be_tinted = wlr_output_get_gamma_size(wlr_output) > 0,
    };
}

/// What a screen that isn't a real one can be: it's any size it's told to.
static const CWLScreenMode headless_modes[] = {
    { 1024, 768, 60000 }, { 1280, 720, 60000 }, { 1280, 800, 60000 },
    { 1920, 1080, 60000 }, { 1920, 1080, 30000 }, { 2560, 1600, 60000 },
};

int32_t cwl_server_screen_mode_count(CWLServer *server, int32_t index) {
    struct cwl_output *output = screen_at(server, index);
    if (!output) {
        return 0;
    }
    if (wlr_output_is_headless(output->wlr_output)) {
        return sizeof(headless_modes) / sizeof(headless_modes[0]);
    }
    return wl_list_length(&output->wlr_output->modes);
}

CWLScreenMode cwl_server_screen_mode_at(CWLServer *server, int32_t index, int32_t mode_index) {
    struct cwl_output *output = screen_at(server, index);
    if (!output || mode_index < 0 || mode_index >= cwl_server_screen_mode_count(server, index)) {
        return (CWLScreenMode){ 0 };
    }
    if (wlr_output_is_headless(output->wlr_output)) {
        return headless_modes[mode_index];
    }
    struct wlr_output_mode *mode;
    wl_list_for_each(mode, &output->wlr_output->modes, link) {
        if (mode_index-- == 0) {
            return (CWLScreenMode){ mode->width, mode->height, mode->refresh, mode->preferred };
        }
    }
    return (CWLScreenMode){ 0 };
}

bool cwl_server_place_screen(CWLServer *server, CWLScreenPlacement placement) {
    struct cwl_output *output = screen_named(server, placement.name);
    if (!output || placement.transform < WL_OUTPUT_TRANSFORM_NORMAL || placement.transform > WL_OUTPUT_TRANSFORM_FLIPPED_270) {
        return false;
    }
    if (!placement.on) {
        return turn_off(output);
    }
    struct cwl_output *mirrored = NULL;
    if (placement.mirrored) {
        mirrored = screen_named(server, placement.mirrored);
        if (!mirrored || mirrored == output || mirrored->role != CWL_SCREEN_SHOWN) {
            return false;
        }
    }
    struct wlr_output *wlr_output = output->wlr_output;
    struct wlr_output_state state;
    wlr_output_state_init(&state);
    CWLScreenMode mode = current_mode(output);
    CWLScreenMode wanted = placement.mode.width > 0 ? placement.mode : mode;
    bool comes_on = output->role == CWL_SCREEN_OFF;
    if (comes_on) {
        wlr_output_state_set_enabled(&state, true);
        output->needs_tint = true;
    }
    if (comes_on || wanted.width != mode.width || wanted.height != mode.height || wanted.refresh != mode.refresh) {
        set_mode(wlr_output, &state, wanted);
    }
    if (placement.scale > 0 && placement.scale != wlr_output->scale) {
        wlr_output_state_set_scale(&state, placement.scale);
    }
    if (placement.transform != (int32_t)wlr_output->transform) {
        wlr_output_state_set_transform(&state, placement.transform);
    }
    if (wlr_output->adaptive_sync_supported &&
        placement.variable_refresh != (wlr_output->adaptive_sync_status == WLR_OUTPUT_ADAPTIVE_SYNC_ENABLED)) {
        wlr_output_state_set_adaptive_sync_enabled(&state, placement.variable_refresh);
    }
    bool committed = state.committed == 0 || wlr_output_commit_state(wlr_output, &state);
    wlr_output_state_finish(&state);
    if (!committed) {
        return false;
    }
    if (mirrored) {
        leave_shown(output, CWL_SCREEN_MIRROR);
        mirror(output, mirrored);
    } else {
        struct wlr_box at = { .x = placement.x, .y = placement.y };
        cwl_screens_show(output, &at);
    }
    return true;
}

void cwl_server_set_primary_screen(CWLServer *server, const char *name) {
    struct cwl_output *output = screen_named(server, name);
    if (!output || output->role != CWL_SCREEN_SHOWN) {
        return;
    }
    wl_list_remove(&output->link);
    wl_list_insert(&server->outputs, &output->link);
    if (!server->screens_arranging) {
        cwl_layers_follow_primary(server, NULL);
        layout_changed(&server->output_layout_change, NULL);
    }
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
bool cwl_server_place_screen(CWLServer *server, CWLScreenPlacement placement) { return false; }
int32_t cwl_server_screen_mode_count(CWLServer *server, int32_t index) { return 0; }
CWLScreenMode cwl_server_screen_mode_at(CWLServer *server, int32_t index, int32_t mode) { return (CWLScreenMode){ 0 }; }
void cwl_server_set_primary_screen(CWLServer *server, const char *name) {}
void cwl_server_set_tint(CWLServer *server, double red, double green, double blue) {}

#endif
