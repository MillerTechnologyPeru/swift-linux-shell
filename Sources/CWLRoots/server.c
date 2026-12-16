//
//  server.c
//  swift-linux-shell
//
//  The display, backend, outputs and input.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <signal.h>
#include <sys/eventfd.h>
#include <unistd.h>
#include <linux/input-event-codes.h>
#include <wlr/version.h>
#include <wlr/types/wlr_touch.h>
#include <wlr/util/box.h>
#include <wlr/interfaces/wlr_keyboard.h>
#include <wlr/types/wlr_virtual_keyboard_v1.h>
#include <wlr/types/wlr_xdg_activation_v1.h>
#include <wlr/xcursor.h>
#include <wlr/types/wlr_input_method_v2.h>
#include "server.h"

const char *cwl_wlroots_version(void) {
    return WLR_VERSION_STR;
}

bool cwl_has_effects_renderer(void) {
#ifdef CACAO_SCENEFX
    return true;
#else
    return false;
#endif
}

// MARK: Outputs

static void output_frame(struct wl_listener *listener, void *data) {
    struct cwl_output *output = wl_container_of(listener, output, frame);
    struct wlr_scene_output *scene_output = wlr_scene_get_scene_output(output->server->scene, output->wlr_output);
    if (!scene_output) {
        return;
    }
    cwl_screens_draw(output, scene_output);
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    wlr_scene_output_send_frame_done(scene_output, &now);
}

static void output_request_state(struct wl_listener *listener, void *data) {
    // A nested backend's window was resized.
    struct cwl_output *output = wl_container_of(listener, output, request_state);
    const struct wlr_output_event_request_state *event = data;
    wlr_output_commit_state(output->wlr_output, event->state);
    cwl_output_arrange_layers(output);
}

static void output_destroy(struct wl_listener *listener, void *data) {
    struct cwl_output *output = wl_container_of(listener, output, destroy);
    CWLServer *server = output->server;
    cwl_screens_remove(output);
    wl_list_remove(&output->frame.link);
    wl_list_remove(&output->request_state.link);
    wl_list_remove(&output->destroy.link);
    free(output);
    cwl_server_update_usable_area(server);
    cwl_screens_changed(server, false);
}

static void server_new_output(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, new_output);
    struct wlr_output *wlr_output = data;

    wlr_output_init_render(wlr_output, server->allocator, server->renderer);

    struct wlr_output_state state;
    wlr_output_state_init(&state);
    wlr_output_state_set_enabled(&state, true);
    struct wlr_output_mode *mode = wlr_output_preferred_mode(wlr_output);
    if (mode) {
        wlr_output_state_set_mode(&state, mode);
    }
    // A panel mounted sideways or upside down in its case, as in many
    // handhelds and tablets (a portrait panel in a landscape GPD Win), is
    // turned the right way up.
    wlr_output_state_set_transform(&state, cwl_panel_transform(wlr_output));
    // Scaled from the start, so nothing is laid out for another size first.
    if (server->callbacks.new_screen_scale) {
        CWLScreen screen = {
            .name = wlr_output->name,
            .make = wlr_output->make,
            .model = wlr_output->model,
            .scale = wlr_output->scale,
            .transform = cwl_panel_transform(wlr_output),
            .panel_transform = cwl_panel_transform(wlr_output),
            .pixel_width = mode ? mode->width : wlr_output->width,
            .pixel_height = mode ? mode->height : wlr_output->height,
            .physical_width = wlr_output->phys_width,
            .physical_height = wlr_output->phys_height,
            .on = true,
        };
        float scale = server->callbacks.new_screen_scale(server->callbacks.context, screen);
        if (scale > 0) {
            wlr_output_state_set_scale(&state, scale);
        }
    }
    wlr_output_commit_state(wlr_output, &state);
    wlr_output_state_finish(&state);

    struct cwl_output *output = calloc(1, sizeof(*output));
    output->server = server;
    output->wlr_output = wlr_output;
    wl_list_init(&output->layer_surfaces);
    output->frame.notify = output_frame;
    wl_signal_add(&wlr_output->events.frame, &output->frame);
    output->request_state.notify = output_request_state;
    wl_signal_add(&wlr_output->events.request_state, &output->request_state);
    output->destroy.notify = output_destroy;
    wl_signal_add(&wlr_output->events.destroy, &output->destroy);
    wl_list_init(&output->link);
    output->needs_tint = true;
    cwl_screens_show(output, NULL);

    // Show the cursor from the start, before the pointer first moves: an
    // output shows it only once it has moved, so warp it, to the middle of
    // the first screen.
    cwl_server_set_cursor_name(server, "default");
    if (wl_list_length(&server->outputs) == 1) {
        struct wlr_box box;
        wlr_output_layout_get_box(server->output_layout, wlr_output, &box);
        wlr_cursor_warp(server->cursor, NULL, box.x + box.width / 2.0, box.y + box.height / 2.0);
    } else {
        wlr_cursor_warp(server->cursor, NULL, server->cursor->x, server->cursor->y);
    }

    cwl_output_arrange_layers(output);
    // An arrangement kept for these screens can be put back.
    cwl_screens_changed(server, false);
}

void cwl_server_update_usable_area(CWLServer *server) {
    // The first output's is the one the shell's own surfaces are on. A
    // change to any output's is told, since windows are on all of them.
    CWLBox area = { 0 };
    uint32_t hash = 2166136261u;
    struct cwl_output *output;
    wl_list_for_each(output, &server->outputs, link) {
        struct wlr_box usable = output->usable_area;
        if (output->link.prev == &server->outputs) {
            area = (CWLBox){ usable.x, usable.y, usable.width, usable.height };
        }
        int32_t values[4] = { usable.x, usable.y, usable.width, usable.height };
        for (int i = 0; i < 4; i++) {
            hash = (hash ^ (uint32_t)values[i]) * 16777619u;
        }
    }
    if (hash == server->usable_areas_hash) {
        return;
    }
    server->usable_areas_hash = hash;
    server->usable_area = area;
    if (server->callbacks.usable_area_changed) {
        server->callbacks.usable_area_changed(server->callbacks.context, area);
    }
}

// MARK: Keyboards

/// Whether an app made the keyboard, as an on-screen one. It has a keymap
/// of its own, so its layouts aren't the settings' and it neither follows
/// the one typed in nor changes it.
static bool keyboard_is_virtual(struct cwl_keyboard *keyboard) {
    return wlr_input_device_get_virtual_keyboard(&keyboard->wlr_keyboard->base) != NULL;
}

/// Has every keyboard type in the server's layout, keeping the modifiers
/// each has held.
static void keyboards_use_layout(CWLServer *server) {
    struct cwl_keyboard *keyboard;
    wl_list_for_each(keyboard, &server->keyboards, link) {
        struct wlr_keyboard_modifiers *modifiers = &keyboard->wlr_keyboard->modifiers;
        if (modifiers->group != server->keyboard_layout && !keyboard_is_virtual(keyboard)) {
            wlr_keyboard_notify_modifiers(keyboard->wlr_keyboard, modifiers->depressed, modifiers->latched,
                                          modifiers->locked, server->keyboard_layout);
        }
    }
}

void cwl_server_set_keyboard_layout(CWLServer *server, uint32_t index) {
    server->keyboard_layout = index;
    keyboards_use_layout(server);
}

static void keyboard_modifiers(struct wl_listener *listener, void *data) {
    struct cwl_keyboard *keyboard = wl_container_of(listener, keyboard, modifiers);
    // A keyboard that changed layout itself, as an XKB option's keys do,
    // changes it for the others, and the shell hears.
    CWLServer *server = keyboard->server;
    if (server->callbacks.modifiers_changed) {
        server->callbacks.modifiers_changed(server->callbacks.context,
                                            (CWLModifiers)wlr_keyboard_get_modifiers(keyboard->wlr_keyboard));
    }
    uint32_t layout = keyboard->wlr_keyboard->modifiers.group;
    if (layout != server->keyboard_layout && !keyboard_is_virtual(keyboard)) {
        server->keyboard_layout = layout;
        keyboards_use_layout(server);
        if (server->callbacks.keyboard_layout_changed) {
            server->callbacks.keyboard_layout_changed(server->callbacks.context, layout);
        }
    }
    // An input method that took the keyboard gets its modifiers too.
    struct wlr_input_method_keyboard_grab_v2 *grab = cwl_text_input_keyboard_grab(server, keyboard->wlr_keyboard);
    if (grab) {
        wlr_input_method_keyboard_grab_v2_set_keyboard(grab, keyboard->wlr_keyboard);
        wlr_input_method_keyboard_grab_v2_send_modifiers(grab, &keyboard->wlr_keyboard->modifiers);
        return;
    }
    wlr_seat_set_keyboard(keyboard->server->seat, keyboard->wlr_keyboard);
    wlr_seat_keyboard_notify_modifiers(keyboard->server->seat, &keyboard->wlr_keyboard->modifiers);
}

/// Whether the compositor takes a pressed key: Control-Alt-F1 to F12
/// switch VTs, and the policy may take a shortcut with modifiers held.
static bool handle_key(CWLServer *server, struct wlr_keyboard *wlr_keyboard, uint32_t keycode) {
    const xkb_keysym_t *syms;
    // XKB numbers keys 8 higher than evdev.
    int count = xkb_state_key_get_syms(wlr_keyboard->xkb_state, keycode + 8, &syms);
    uint32_t modifiers = wlr_keyboard_get_modifiers(wlr_keyboard);
    for (int i = 0; i < count; i++) {
        xkb_keysym_t sym = syms[i];
        if (sym >= XKB_KEY_XF86Switch_VT_1 && sym <= XKB_KEY_XF86Switch_VT_12) {
            if (server->session) {
                wlr_session_change_vt(server->session, sym - XKB_KEY_XF86Switch_VT_1 + 1);
            }
            return true;
        }
        // Locked, the shortcuts are off, but for the computer's own keys,
        // which the policy sorts out.
        if (server->locked && !(sym >= 0x1008ff00 && sym <= 0x1008ffff)) {
            continue;
        }
        uint32_t held = modifiers & (WLR_MODIFIER_CTRL | WLR_MODIFIER_ALT | WLR_MODIFIER_LOGO);
        // The keyboard's own keys for the computer, such as the volume
        // keys, and the function keys are offered with nothing held.
        bool media = (sym >= 0x1008ff00 && sym <= 0x1008ffff) || (sym >= XKB_KEY_F1 && sym <= XKB_KEY_F35) ||
            sym == XKB_KEY_Print;
        if ((held || media || server->offers_every_key) && server->callbacks.key_shortcut &&
            server->callbacks.key_shortcut(server->callbacks.context, (CWLModifiers)modifiers, xkb_keysym_to_lower(sym))) {
            return true;
        }
    }
    // With Shift, the key as it is without it, as the Mac has Shift-Command-3
    // where the key types `#`.
    if (!server->locked && (modifiers & WLR_MODIFIER_SHIFT) &&
        (modifiers & (WLR_MODIFIER_CTRL | WLR_MODIFIER_ALT | WLR_MODIFIER_LOGO)) && server->callbacks.key_shortcut) {
        struct xkb_keymap *keymap = xkb_state_get_keymap(wlr_keyboard->xkb_state);
        xkb_layout_index_t layout = xkb_state_key_get_layout(wlr_keyboard->xkb_state, keycode + 8);
        const xkb_keysym_t *unshifted;
        int unshifted_count = layout == XKB_LAYOUT_INVALID ? 0 :
            xkb_keymap_key_get_syms_by_level(keymap, keycode + 8, layout, 0, &unshifted);
        for (int i = 0; i < unshifted_count; i++) {
            bool shifted = false;
            for (int j = 0; j < count; j++) {
                shifted = shifted || xkb_keysym_to_lower(syms[j]) == xkb_keysym_to_lower(unshifted[i]);
            }
            if (!shifted &&
                server->callbacks.key_shortcut(server->callbacks.context, (CWLModifiers)modifiers, xkb_keysym_to_lower(unshifted[i]))) {
                return true;
            }
        }
    }
    return false;
}

static void keyboard_key(struct wl_listener *listener, void *data) {
    // Shortcuts belong to apps and to the shell processes, so every other
    // key goes to the focused client.
    struct cwl_keyboard *keyboard = wl_container_of(listener, keyboard, key);
    struct wlr_keyboard_key_event *event = data;
    CWLServer *server = keyboard->server;
    // The key that turns the screens back on does only that: nobody saw
    // where it would have been typed.
    bool wakes = event->state == WL_KEYBOARD_KEY_STATE_PRESSED && !cwl_server_screens_are_on(server);
    cwl_idle_activity(server);
    if (wakes) {
        server->wake_key_held = true;
        server->wake_key = event->keycode;
        return;
    }
    if (server->wake_key_held && event->keycode == server->wake_key &&
        event->state == WL_KEYBOARD_KEY_STATE_RELEASED) {
        server->wake_key_held = false;
        return;
    }
    if (event->state == WL_KEYBOARD_KEY_STATE_PRESSED && handle_key(server, keyboard->wlr_keyboard, event->keycode)) {
        return;
    }
    // Locked, keys go to the lock screen alone, as they're typed.
    if (server->locked) {
        wlr_seat_set_keyboard(server->seat, keyboard->wlr_keyboard);
        wlr_seat_keyboard_notify_key(server->seat, event->time_msec, event->keycode, event->state);
        return;
    }
    // During Exposé, keys go to it, not to apps: Escape ends it.
    if (server->expose) {
        if (event->state == WL_KEYBOARD_KEY_STATE_PRESSED && server->callbacks.expose_key) {
            xkb_keysym_t sym = xkb_state_key_get_one_sym(keyboard->wlr_keyboard->xkb_state, event->keycode + 8);
            server->callbacks.expose_key(server->callbacks.context, sym);
        }
        return;
    }
    // An input method that took the keyboard composes with the key, and
    // sends it on if it has no use for it.
    struct wlr_input_method_keyboard_grab_v2 *grab = cwl_text_input_keyboard_grab(server, keyboard->wlr_keyboard);
    if (grab) {
        wlr_input_method_keyboard_grab_v2_set_keyboard(grab, keyboard->wlr_keyboard);
        wlr_input_method_keyboard_grab_v2_send_key(grab, event->time_msec, event->keycode, event->state);
        return;
    }
    wlr_seat_set_keyboard(server->seat, keyboard->wlr_keyboard);
    wlr_seat_keyboard_notify_key(server->seat, event->time_msec, event->keycode, event->state);
}

void cwl_server_set_offers_every_key(CWLServer *server, bool offers) {
    server->offers_every_key = offers;
}

uint32_t cwl_keysym_from_name(const char *name) {
    return xkb_keysym_from_name(name, XKB_KEYSYM_NO_FLAGS);
}

void cwl_keysym_name(uint32_t keysym, char *name, uint32_t size) {
    if (xkb_keysym_get_name(keysym, name, size) < 0 && size > 0) {
        name[0] = '\0';
    }
}

static void keyboard_destroy(struct wl_listener *listener, void *data) {
    struct cwl_keyboard *keyboard = wl_container_of(listener, keyboard, destroy);
    wl_list_remove(&keyboard->modifiers.link);
    wl_list_remove(&keyboard->key.link);
    wl_list_remove(&keyboard->destroy.link);
    wl_list_remove(&keyboard->link);
    free(keyboard);
}

/// A keymap from XKB's names, or NULL when they make none. NULL names are
/// the session's.
static struct xkb_keymap *keymap_from_names(const char *layout, const char *variant, const char *options) {
    struct xkb_context *context = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
    if (!context) {
        return NULL;
    }
    struct xkb_rule_names names = { .layout = layout, .variant = variant, .options = options };
    struct xkb_keymap *keymap = xkb_keymap_new_from_names(context, &names, XKB_KEYMAP_COMPILE_NO_FLAGS);
    xkb_context_unref(context);
    return keymap;
}

bool cwl_server_set_keymap(CWLServer *server, const char *layout, const char *variant, const char *options) {
    struct xkb_keymap *keymap = keymap_from_names(layout, variant, options);
    if (!keymap) {
        return false;
    }
    if (server->keymap) {
        xkb_keymap_unref(server->keymap);
    }
    server->keymap = keymap;
    // A new keymap starts at its first layout.
    server->keyboard_layout = 0;
    // The seat tells apps of its keyboard's new keymap.
    struct cwl_keyboard *keyboard;
    wl_list_for_each(keyboard, &server->keyboards, link) {
        wlr_keyboard_set_keymap(keyboard->wlr_keyboard, keymap);
    }
    return true;
}

void cwl_server_set_key_repeat(CWLServer *server, int32_t rate, int32_t delay) {
    server->key_repeat_rate = rate < 0 ? 0 : rate;
    server->key_repeat_delay = delay < 0 ? 0 : delay;
    struct cwl_keyboard *keyboard;
    wl_list_for_each(keyboard, &server->keyboards, link) {
        wlr_keyboard_set_repeat_info(keyboard->wlr_keyboard, server->key_repeat_rate, server->key_repeat_delay);
    }
}

void cwl_server_add_keyboard(CWLServer *server, struct wlr_input_device *device) {
    struct wlr_keyboard *wlr_keyboard = wlr_keyboard_from_input_device(device);

    // The layout is the settings', or the session's, from the XKB_DEFAULT_*
    // environment, until the settings are read.
    if (server->keymap) {
        wlr_keyboard_set_keymap(wlr_keyboard, server->keymap);
    } else {
        struct xkb_keymap *keymap = keymap_from_names(NULL, NULL, NULL);
        if (keymap) {
            wlr_keyboard_set_keymap(wlr_keyboard, keymap);
            xkb_keymap_unref(keymap);
        }
    }
    wlr_keyboard_set_repeat_info(wlr_keyboard, server->key_repeat_rate, server->key_repeat_delay);
    if (server->keyboard_layout != 0) {
        wlr_keyboard_notify_modifiers(wlr_keyboard, 0, 0, 0, server->keyboard_layout);
    }

    struct cwl_keyboard *keyboard = calloc(1, sizeof(*keyboard));
    keyboard->server = server;
    keyboard->wlr_keyboard = wlr_keyboard;
    keyboard->modifiers.notify = keyboard_modifiers;
    wl_signal_add(&wlr_keyboard->events.modifiers, &keyboard->modifiers);
    keyboard->key.notify = keyboard_key;
    wl_signal_add(&wlr_keyboard->events.key, &keyboard->key);
    keyboard->destroy.notify = keyboard_destroy;
    wl_signal_add(&device->events.destroy, &keyboard->destroy);

    wlr_seat_set_keyboard(server->seat, wlr_keyboard);
    wl_list_insert(&server->keyboards, &keyboard->link);
}

static void server_new_input(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, new_input);
    struct wlr_input_device *device = data;
    switch (device->type) {
    case WLR_INPUT_DEVICE_KEYBOARD:
        cwl_server_add_keyboard(server, device);
        break;
    case WLR_INPUT_DEVICE_POINTER:
        cwl_pointers_add(server, device);
        wlr_cursor_attach_input_device(server->cursor, device);
        break;
    case WLR_INPUT_DEVICE_TOUCH:
        wlr_cursor_attach_input_device(server->cursor, device);
        break;
    default:
        break;
    }
    cwl_server_update_capabilities(server);
}

void cwl_server_update_capabilities(CWLServer *server) {
    // There's always a cursor, even before a mouse is plugged in or when
    // only a virtual pointer moves it.
    uint32_t capabilities = WL_SEAT_CAPABILITY_POINTER;
    if (!wl_list_empty(&server->keyboards)) {
        capabilities |= WL_SEAT_CAPABILITY_KEYBOARD;
    }
    wlr_seat_set_capabilities(server->seat, capabilities);
}

// MARK: Pointer

/// The surface under a point in the layout, and the point in its
/// coordinates.
static struct wlr_surface *surface_at(CWLServer *server, double lx, double ly, double *sx, double *sy) {
    // Locked, there's only the lock screen.
    struct wlr_scene_node *root = server->locked ? &server->lock_tree->node : &server->scene->tree.node;
    struct wlr_scene_node *node = wlr_scene_node_at(root, lx, ly, sx, sy);
    if (!node || node->type != WLR_SCENE_NODE_BUFFER) {
        return NULL;
    }
    struct wlr_scene_buffer *scene_buffer = wlr_scene_buffer_from_node(node);
    struct wlr_scene_surface *scene_surface = wlr_scene_surface_try_from_buffer(scene_buffer);
    return scene_surface ? scene_surface->surface : NULL;
}

// MARK: Cursor theme

void cwl_server_set_cursor_name(CWLServer *server, const char *name) {
    server->cursor_name = name;
    wlr_cursor_set_xcursor(server->cursor, server->cursor_manager, name);
}

/// A cursor size a theme can be asked for, or the usual 24.
static uint32_t cursor_size_or_default(long size) {
    return size >= 8 && size <= 512 ? (uint32_t)size : 24;
}

void cwl_server_set_cursor_theme(CWLServer *server, const char *theme, uint32_t size) {
    struct wlr_xcursor_manager *manager = wlr_xcursor_manager_create(
        theme != NULL && theme[0] != '\0' ? theme : NULL, cursor_size_or_default(size));
    if (!manager) {
        return;
    }
    // The cursor on screen holds the theme it came from, so it's drawn from
    // the new one before the old one goes. A cursor an app draws holds none.
    struct wlr_xcursor_manager *old = server->cursor_manager;
    server->cursor_manager = manager;
    if (server->cursor_name) {
        wlr_cursor_set_xcursor(server->cursor, manager, server->cursor_name);
    }
    wlr_xcursor_manager_destroy(old);
}

// MARK: Interactive move and resize

void cwl_server_show_drop_area(CWLServer *server, CWLBox box, double red, double green, double blue, double alpha) {
    if (server->drop_area) {
        wlr_scene_node_destroy(&server->drop_area->node);
        server->drop_area = NULL;
    }
    CWLToplevel *toplevel = server->grabbed;
    if (!toplevel || box.width <= 0 || box.height <= 0) {
        return;
    }
    // The scene's colors have their alpha in them already.
    float color[4] = {(float)(red * alpha), (float)(green * alpha), (float)(blue * alpha), (float)alpha};
    server->drop_area = wlr_scene_rect_create(cwl_toplevel_parent_tree(toplevel), box.width, box.height, color);
    if (server->drop_area) {
        wlr_scene_node_set_position(&server->drop_area->node, box.x, box.y);
        wlr_scene_node_place_below(&server->drop_area->node, &toplevel->scene_tree->node);
    }
}

static void notify_dragged(CWLServer *server, CWLToplevel *toplevel, CWLDragPhase phase) {
    if (server->callbacks.toplevel_dragged) {
        server->callbacks.toplevel_dragged(server->callbacks.context, toplevel, server->cursor->x, server->cursor->y, phase);
    }
}

static void end_grab(CWLServer *server, bool dropped) {
    // A window being resized is told when it ends, unless it's going.
    if (server->cursor_mode == CWL_CURSOR_RESIZE && server->grabbed && server->grabbed->mapped) {
        cwl_toplevel_set_resizing(server->grabbed, false);
    }
    CWLToplevel *moved = server->cursor_mode == CWL_CURSOR_MOVE ? server->grabbed : NULL;
    server->cursor_mode = CWL_CURSOR_PASSTHROUGH;
    server->grabbed = NULL;
    cwl_server_show_drop_area(server, (CWLBox){0}, 0, 0, 0, 0);
    if (moved) {
        notify_dragged(server, moved, dropped ? CWLDragPhaseDropped : CWLDragPhaseCancelled);
    }
}

void cwl_server_end_grab(CWLServer *server) {
    end_grab(server, false);
}

static void process_cursor_move(CWLServer *server) {
    CWLToplevel *toplevel = server->grabbed;
    wlr_scene_node_set_position(&toplevel->scene_tree->node,
                                server->cursor->x - server->grab_x,
                                server->cursor->y - server->grab_y);
    cwl_toplevel_moved(toplevel);
    notify_dragged(server, toplevel, CWLDragPhaseMoved);
}

static void process_cursor_resize(CWLServer *server) {
    // The grabbed edges follow the pointer; the others stay put. The window
    // gets the new size in a configure and draws it when it can.
    CWLToplevel *toplevel = server->grabbed;
    double border_x = server->cursor->x - server->grab_x;
    double border_y = server->cursor->y - server->grab_y;
    int left = server->grab_box.x;
    int right = server->grab_box.x + server->grab_box.width;
    int top = server->grab_box.y;
    int bottom = server->grab_box.y + server->grab_box.height;

    if (server->resize_edges & WLR_EDGE_TOP) {
        top = border_y;
        if (top >= bottom) top = bottom - 1;
    } else if (server->resize_edges & WLR_EDGE_BOTTOM) {
        bottom = border_y;
        if (bottom <= top) bottom = top + 1;
    }
    if (server->resize_edges & WLR_EDGE_LEFT) {
        left = border_x;
        if (left >= right) left = right - 1;
    } else if (server->resize_edges & WLR_EDGE_RIGHT) {
        right = border_x;
        if (right <= left) right = left + 1;
    }

    int offset_x, offset_y;
    cwl_toplevel_content_offset(toplevel, &offset_x, &offset_y);
    wlr_scene_node_set_position(&toplevel->scene_tree->node, left - offset_x, top - offset_y);
    cwl_toplevel_configure_content(toplevel, right - left, bottom - top);
}

static void begin_grab(CWLToplevel *toplevel, enum cwl_cursor_mode mode, uint32_t edges) {
    CWLServer *server = toplevel->server;
    struct wlr_scene_node *node = &toplevel->scene_tree->node;
    server->grabbed = toplevel;
    server->cursor_mode = mode;
    if (mode == CWL_CURSOR_MOVE) {
        server->grab_x = server->cursor->x - node->x;
        server->grab_y = server->cursor->y - node->y;
        return;
    }
    // The content is resized; a title bar follows its top edge.
    struct wlr_box geometry;
    cwl_toplevel_content_box(toplevel, &geometry);
    int offset_x, offset_y;
    cwl_toplevel_content_offset(toplevel, &offset_x, &offset_y);
    double border_x = (node->x + offset_x) + ((edges & WLR_EDGE_RIGHT) ? geometry.width : 0);
    double border_y = (node->y + offset_y) + ((edges & WLR_EDGE_BOTTOM) ? geometry.height : 0);
    server->grab_x = server->cursor->x - border_x;
    server->grab_y = server->cursor->y - border_y;
    server->grab_box = geometry;
    server->grab_box.x = node->x + offset_x;
    server->grab_box.y = node->y + offset_y;
    server->resize_edges = edges;
    cwl_toplevel_set_resizing(toplevel, true);
}

void cwl_toplevel_begin_move(CWLToplevel *toplevel) {
    begin_grab(toplevel, CWL_CURSOR_MOVE, 0);
}

void cwl_toplevel_begin_resize(CWLToplevel *toplevel, CWLEdges edges) {
    begin_grab(toplevel, CWL_CURSOR_RESIZE, (uint32_t)edges);
}

/// Tells Swift when the pointer comes into the top left corner of the first
/// screen. It's told once, until the pointer has left.
static void watch_hot_corner(CWLServer *server) {
    CWLBox box = cwl_server_output_box(server);
    bool inside = box.width > 0 && server->cursor->x >= box.x && server->cursor->x < box.x + 1 &&
        server->cursor->y >= box.y && server->cursor->y < box.y + 1;
    bool came = inside && !server->in_hot_corner;
    server->in_hot_corner = inside;
    // With a button down something is being dragged there.
    if (came && !server->locked && server->cursor_mode == CWL_CURSOR_PASSTHROUGH &&
        server->seat->pointer_state.button_count == 0 && server->callbacks.hot_corner) {
        server->callbacks.hot_corner(server->callbacks.context);
    }
}

static void process_cursor_motion(CWLServer *server, uint32_t time) {
    watch_hot_corner(server);
    cwl_title_bar_update_hover(server);
    if (server->cursor_mode == CWL_CURSOR_MOVE) {
        process_cursor_move(server);
        return;
    }
    if (server->cursor_mode == CWL_CURSOR_RESIZE) {
        process_cursor_resize(server);
        return;
    }
    double sx, sy;
    struct wlr_surface *surface = surface_at(server, server->cursor->x, server->cursor->y, &sx, &sy);
    // During Exposé, only the shell's surfaces, such as the dock, see the
    // pointer; windows are being picked.
    if (surface && server->expose &&
        !wlr_layer_surface_v1_try_from_wlr_surface(wlr_surface_get_root_surface(surface))) {
        surface = NULL;
    }
    if (!surface && (server->expose || server->locked)) {
        cwl_server_set_cursor_name(server, "default");
        wlr_seat_pointer_clear_focus(server->seat);
        return;
    }
    if (!surface) {
        // Around a window with the compositor's title bar, the cursor shows
        // which way it resizes.
        uint32_t edges;
        const char *cursor = cwl_frame_border_at(server, server->cursor->x, server->cursor->y, &edges)
            ? wlr_xcursor_get_resize_name(edges) : "default";
        cwl_server_set_cursor_name(server, cursor);
        wlr_seat_pointer_clear_focus(server->seat);
        return;
    }
    wlr_seat_pointer_notify_enter(server->seat, surface, sx, sy);
    wlr_seat_pointer_notify_motion(server->seat, time, sx, sy);
}

static void cursor_motion(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, cursor_motion);
    struct wlr_pointer_motion_event *event = data;
    wlr_cursor_move(server->cursor, &event->pointer->base, event->delta_x, event->delta_y);
    cwl_idle_activity(server);
    process_cursor_motion(server, event->time_msec);
}

static void cursor_motion_absolute(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, cursor_motion_absolute);
    struct wlr_pointer_motion_absolute_event *event = data;
    wlr_cursor_warp_absolute(server->cursor, &event->pointer->base, event->x, event->y);
    cwl_idle_activity(server);
    process_cursor_motion(server, event->time_msec);
}

/// A button pressed or released where the cursor is, by a mouse or a
/// finger on a touchscreen.
static void handle_button(CWLServer *server, uint32_t time_msec, uint32_t button, enum wl_pointer_button_state button_state) {
    cwl_idle_activity(server);
    if (button_state != WL_POINTER_BUTTON_STATE_PRESSED) {
        if (server->cursor_mode != CWL_CURSOR_PASSTHROUGH) {
            // The end of a move or resize.
            end_grab(server, true);
        }
        if (server->title_bar_pressed && button == BTN_LEFT) {
            CWLToplevel *pressed = server->title_bar_pressed;
            server->title_bar_pressed = NULL;
            cwl_title_bar_notify_button(server, pressed, false);
        }
        wlr_seat_pointer_notify_button(server->seat, time_msec, button, button_state);
        return;
    }
    // A status item's place is told from the screen it was clicked on.
    server->status_item_press_x = server->cursor->x;
    server->status_item_press_y = server->cursor->y;
    // Locked, a press is the lock screen's or no one's.
    if (server->locked) {
        double lsx, lsy;
        struct wlr_surface *under = surface_at(server, server->cursor->x, server->cursor->y, &lsx, &lsy);
        wlr_seat_pointer_notify_button(server->seat, time_msec, button, button_state);
        cwl_lock_focus(server, under);
        return;
    }
    // During Exposé, a press picks a window, or nothing on the desktop;
    // the shell's surfaces, such as the dock, take theirs as usual.
    if (server->expose) {
        double lsx, lsy;
        struct wlr_surface *under = surface_at(server, server->cursor->x, server->cursor->y, &lsx, &lsy);
        bool on_shell = under && wlr_layer_surface_v1_try_from_wlr_surface(wlr_surface_get_root_surface(under)) &&
            !cwl_expose_toplevel_at(server, server->cursor->x, server->cursor->y);
        if (!on_shell) {
            if (button == BTN_LEFT && server->callbacks.expose_window_chosen) {
                server->callbacks.expose_window_chosen(server->callbacks.context,
                    cwl_expose_toplevel_at(server, server->cursor->x, server->cursor->y));
            }
            return;
        }
    }
    // A press anywhere but in a status item's window closes it, as a press
    // outside a menu closes the menu.
    if (!wl_list_empty(&server->status_windows)) {
        double px, py;
        struct wlr_surface *pressed = surface_at(server, server->cursor->x, server->cursor->y, &px, &py);
        cwl_status_windows_dismiss(server, pressed ? cwl_toplevel_from_surface(server, pressed) : NULL);
    }
    // Just outside a window with the compositor's title bar, the press
    // resizes it, as the window would from its own edges.
    uint32_t border_edges;
    CWLToplevel *border_owner = cwl_frame_border_at(server, server->cursor->x, server->cursor->y, &border_edges);
    if (border_owner && button == BTN_LEFT) {
        if (server->callbacks.toplevel_clicked) {
            server->callbacks.toplevel_clicked(server->callbacks.context, border_owner);
        }
        if (server->callbacks.toplevel_requested_resize) {
            server->callbacks.toplevel_requested_resize(server->callbacks.context, border_owner, (CWLEdges)border_edges);
        }
        return;
    }
    // A title bar the compositor draws takes the press itself: Swift moves
    // the window, or works its buttons.
    double bar_x, bar_y;
    CWLToplevel *bar_owner = cwl_title_bar_at(server, server->cursor->x, server->cursor->y, &bar_x, &bar_y);
    if (bar_owner) {
        if (button == BTN_LEFT) {
            server->title_bar_pressed = bar_owner;
            cwl_title_bar_notify_button(server, bar_owner, true);
        } else if (server->callbacks.toplevel_clicked) {
            server->callbacks.toplevel_clicked(server->callbacks.context, bar_owner);
        }
        return;
    }
    wlr_seat_pointer_notify_button(server->seat, time_msec, button, button_state);
    double sx, sy;
    struct wlr_surface *surface = surface_at(server, server->cursor->x, server->cursor->y, &sx, &sy);
    // A layer surface that takes the keyboard when clicked, such as the menu
    // bar, gets it. The focused window stays active, so the menu bar keeps
    // showing its menus.
    struct wlr_layer_surface_v1 *layer = surface ? wlr_layer_surface_v1_try_from_wlr_surface(wlr_surface_get_root_surface(surface)) : NULL;
    if (layer && layer->current.keyboard_interactive != ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_NONE) {
        // Unless another layer surface has the keyboard to itself.
        if (!server->exclusive_layer || server->exclusive_layer == layer) {
            cwl_server_keyboard_enter(server, layer->surface);
        }
        return;
    }
    CWLToplevel *toplevel = surface ? cwl_toplevel_from_surface(server, surface) : NULL;
    if (toplevel && server->callbacks.toplevel_clicked) {
        server->callbacks.toplevel_clicked(server->callbacks.context, toplevel);
    }
}

static void cursor_button(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, cursor_button);
    struct wlr_pointer_button_event *event = data;
    handle_button(server, event->time_msec, event->button, event->state);
}

static void cursor_axis(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, cursor_axis);
    struct wlr_pointer_axis_event *event = data;
    cwl_idle_activity(server);
    wlr_seat_pointer_notify_axis(server->seat, event->time_msec, event->orientation, event->delta,
                                 event->delta_discrete, event->source, event->relative_direction);
}

static void cursor_frame(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, cursor_frame);
    wlr_seat_pointer_notify_frame(server->seat);
}

// MARK: Touch

/// The screen a touchscreen is on: the built-in panel, which is what
/// touchscreens are, or the first screen.
static struct wlr_output *touch_output(CWLServer *server) {
    struct cwl_output *output;
    wl_list_for_each(output, &server->outputs, link) {
        const char *name = output->wlr_output->name;
        if (strncmp(name, "eDP", 3) == 0 || strncmp(name, "DSI", 3) == 0 || strncmp(name, "LVDS", 4) == 0) {
            return output->wlr_output;
        }
    }
    if (wl_list_empty(&server->outputs)) {
        return NULL;
    }
    output = wl_container_of(server->outputs.next, output, link);
    return output->wlr_output;
}

/// Where a touch is in the layout. A touchscreen reports where it was
/// touched across the panel as the panel is made, before the screen's
/// transform turns it; the same transform turns the point, so a finger
/// lands under what the screen shows there.
static bool touch_point(CWLServer *server, double x, double y, double *lx, double *ly) {
    struct wlr_output *output = touch_output(server);
    if (!output) {
        return false;
    }
    struct wlr_box layout_box;
    wlr_output_layout_get_box(server->output_layout, output, &layout_box);
    if (wlr_box_empty(&layout_box) || output->width <= 0 || output->height <= 0) {
        return false;
    }
    // In the panel's own pixels, then turned as the screen is turned.
    struct wlr_box point = {
        .x = (int)(x * output->width), .y = (int)(y * output->height), .width = 1, .height = 1,
    };
    struct wlr_box turned;
    wlr_box_transform(&turned, &point, output->transform, output->width, output->height);
    int width, height;
    wlr_output_transformed_resolution(output, &width, &height);
    *lx = layout_box.x + (turned.x + 0.5) / width * layout_box.width;
    *ly = layout_box.y + (turned.y + 0.5) / height * layout_box.height;
    return true;
}

/// A touch moves the cursor and works as the left button, the first finger
/// only: apps and the shell take it as they take a click and a drag.
static void touch_down(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, touch_down);
    struct wlr_touch_down_event *event = data;
    cwl_idle_activity(server);
    if (server->touch_pressed) {
        return;
    }
    double lx, ly;
    if (!touch_point(server, event->x, event->y, &lx, &ly)) {
        return;
    }
    server->touch_pressed = true;
    server->touch_id = event->touch_id;
    wlr_cursor_warp_closest(server->cursor, NULL, lx, ly);
    process_cursor_motion(server, event->time_msec);
    handle_button(server, event->time_msec, BTN_LEFT, WL_POINTER_BUTTON_STATE_PRESSED);
    wlr_seat_pointer_notify_frame(server->seat);
}

static void touch_motion(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, touch_motion);
    struct wlr_touch_motion_event *event = data;
    cwl_idle_activity(server);
    if (!server->touch_pressed || event->touch_id != server->touch_id) {
        return;
    }
    double lx, ly;
    if (!touch_point(server, event->x, event->y, &lx, &ly)) {
        return;
    }
    wlr_cursor_warp_closest(server->cursor, NULL, lx, ly);
    process_cursor_motion(server, event->time_msec);
    wlr_seat_pointer_notify_frame(server->seat);
}

static void touch_lifted(CWLServer *server, uint32_t time_msec) {
    server->touch_pressed = false;
    handle_button(server, time_msec, BTN_LEFT, WL_POINTER_BUTTON_STATE_RELEASED);
    wlr_seat_pointer_notify_frame(server->seat);
}

static void touch_up(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, touch_up);
    struct wlr_touch_up_event *event = data;
    cwl_idle_activity(server);
    if (server->touch_pressed && event->touch_id == server->touch_id) {
        touch_lifted(server, event->time_msec);
    }
}

static void touch_cancel(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, touch_cancel);
    struct wlr_touch_cancel_event *event = data;
    if (server->touch_pressed && event->touch_id == server->touch_id) {
        touch_lifted(server, event->time_msec);
    }
}

static void seat_request_cursor(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, request_cursor);
    struct wlr_seat_pointer_request_set_cursor_event *event = data;
    if (server->seat->pointer_state.focused_client == event->seat_client) {
        server->cursor_name = NULL;
        wlr_cursor_set_surface(server->cursor, event->surface, event->hotspot_x, event->hotspot_y);
    }
}

static void seat_request_set_selection(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, request_set_selection);
    struct wlr_seat_request_set_selection_event *event = data;
    wlr_seat_set_selection(server->seat, event->source, event->serial);
}

// MARK: Activation

static void handle_request_activate(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, request_activate);
    struct wlr_xdg_activation_v1_request_activate_event *event = data;
    CWLToplevel *toplevel = cwl_toplevel_from_surface(server, event->surface);
    if (toplevel && toplevel->mapped && server->callbacks.toplevel_requested_activation) {
        server->callbacks.toplevel_requested_activation(server->callbacks.context, toplevel);
    }
}

// MARK: Waking from other threads

static int handle_wake(int fd, uint32_t mask, void *data) {
    CWLServer *server = data;
    uint64_t count;
    while (read(fd, &count, sizeof(count)) > 0) {
    }
    if (server->callbacks.woken) {
        server->callbacks.woken(server->callbacks.context);
    }
    return 0;
}

void cwl_server_wake(CWLServer *server) {
    uint64_t one = 1;
    if (server->wake_fd >= 0) {
        (void)!write(server->wake_fd, &one, sizeof(one));
    }
}

// MARK: Ending clients

void cwl_toplevel_kill(CWLToplevel *toplevel) {
    // Force Quit: the process, not just its window.
#if CWL_XWAYLAND
    if (toplevel->xwayland_surface) {
        // Every X11 app is the X server's one Wayland client, so the app
        // is found by what its window says.
        pid_t x_pid = toplevel->xwayland_surface->pid;
        if (x_pid > 0 && x_pid != getpid()) {
            kill(x_pid, SIGKILL);
        } else {
            wlr_xwayland_surface_close(toplevel->xwayland_surface);
        }
        return;
    }
#endif
    struct wl_client *client = wl_resource_get_client(toplevel->xdg_toplevel->resource);
    pid_t pid = 0;
    wl_client_get_credentials(client, &pid, NULL, NULL);
    if (pid > 0 && pid != getpid()) {
        kill(pid, SIGKILL);
    } else {
        wl_client_destroy(client);
    }
}

// MARK: Server

CWLServer *cwl_server_create(CWLServerCallbacks callbacks) {
    wlr_log_init(WLR_INFO, NULL);

    CWLServer *server = calloc(1, sizeof(*server));
    server->callbacks = callbacks;
    server->wake_fd = -1;
    server->effects = true;
    server->key_repeat_rate = 25;
    server->key_repeat_delay = 600;
    wl_list_init(&server->outputs);
    wl_list_init(&server->mirrors);
    wl_list_init(&server->outputs_off);
    server->tint[0] = server->tint[1] = server->tint[2] = 1;
    wl_list_init(&server->toplevels);
    wl_list_init(&server->fades);
    wl_list_init(&server->keyboards);
    wl_list_init(&server->pointing_devices);
    wl_list_init(&server->appmenus);
    wl_list_init(&server->status_windows);
    wl_list_init(&server->minimize_targets);
    wl_list_init(&server->dock_managers);
    wl_list_init(&server->dock_apps);
    wl_list_init(&server->previews);

    server->display = wl_display_create();
    server->wake_fd = eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);
    if (server->wake_fd >= 0) {
        server->wake_source = wl_event_loop_add_fd(wl_display_get_event_loop(server->display),
            server->wake_fd, WL_EVENT_READABLE, handle_wake, server);
    }
    // On a VT, wlroots opens a seat session through logind or seatd for the
    // GPU and input devices.
    server->backend = wlr_backend_autocreate(wl_display_get_event_loop(server->display), &server->session);
    if (!server->backend) {
        wlr_log(WLR_ERROR, "Could not create a wlroots backend");
        goto fail;
    }
#ifdef CACAO_SCENEFX
    // SceneFX draws its effects with a renderer of its own, on OpenGL ES.
    if (cwl_backend_draws_in_software(server->backend)) {
        wlr_log(WLR_ERROR, "No GPU to draw effects with; WLR_RENDERER_ALLOW_SOFTWARE=1 draws them without one");
        goto fail;
    }
    server->renderer = fx_renderer_create(server->backend);
#else
    server->renderer = wlr_renderer_autocreate(server->backend);
#endif
    if (!server->renderer) {
        wlr_log(WLR_ERROR, "Could not create a renderer");
        goto fail;
    }
    wlr_renderer_init_wl_display(server->renderer, server->display);
    server->allocator = wlr_allocator_autocreate(server->backend, server->renderer);
    if (!server->allocator) {
        wlr_log(WLR_ERROR, "Could not create an allocator");
        goto fail;
    }

    server->compositor = wlr_compositor_create(server->display, 5, server->renderer);
    wlr_subcompositor_create(server->display);
    wlr_data_device_manager_create(server->display);

    server->output_layout = wlr_output_layout_create(server->display);
    server->new_output.notify = server_new_output;
    wl_signal_add(&server->backend->events.new_output, &server->new_output);

    // Bottom to top: background, bottom, windows, top, overlay.
    server->scene = wlr_scene_create();
    cwl_server_init_blur(server);
    server->scene_layout = wlr_scene_attach_output_layout(server->scene, server->output_layout);
    server->layers[ZWLR_LAYER_SHELL_V1_LAYER_BACKGROUND] = wlr_scene_tree_create(&server->scene->tree);
    server->layers[ZWLR_LAYER_SHELL_V1_LAYER_BOTTOM] = wlr_scene_tree_create(&server->scene->tree);
    server->windows = wlr_scene_tree_create(&server->scene->tree);
    server->layers[ZWLR_LAYER_SHELL_V1_LAYER_TOP] = wlr_scene_tree_create(&server->scene->tree);
    server->fullscreen = wlr_scene_tree_create(&server->scene->tree);
    server->x_unmanaged = wlr_scene_tree_create(&server->scene->tree);
    server->layers[ZWLR_LAYER_SHELL_V1_LAYER_OVERLAY] = wlr_scene_tree_create(&server->scene->tree);
    if (!cwl_spaces_init(server)) {
        wlr_log(WLR_ERROR, "Could not create the spaces");
        goto fail;
    }

    // Version 5 tells windows what the window manager can do
    // (wm_capabilities), so they show only the buttons that work.
    server->xdg_shell = wlr_xdg_shell_create(server->display, 5);
    server->new_toplevel.notify = cwl_handle_new_toplevel;
    wl_signal_add(&server->xdg_shell->events.new_toplevel, &server->new_toplevel);
    server->new_popup.notify = cwl_handle_new_popup;
    wl_signal_add(&server->xdg_shell->events.new_popup, &server->new_popup);

    server->layer_shell = wlr_layer_shell_v1_create(server->display, 4);
    server->new_layer_surface.notify = cwl_handle_new_layer_surface;
    wl_signal_add(&server->layer_shell->events.new_surface, &server->new_layer_surface);

    server->cursor = wlr_cursor_create();
    wlr_cursor_attach_output_layout(server->cursor, server->output_layout);
    // The session names the cursor theme and its size as it does for apps,
    // and without them the system's default theme is used.
    const char *cursor_theme = getenv("XCURSOR_THEME");
    const char *cursor_size_text = getenv("XCURSOR_SIZE");
    server->cursor_manager = wlr_xcursor_manager_create(
        cursor_theme != NULL && cursor_theme[0] != '\0' ? cursor_theme : NULL,
        cursor_size_or_default(cursor_size_text != NULL ? strtol(cursor_size_text, NULL, 10) : 0));
    server->cursor_motion.notify = cursor_motion;
    wl_signal_add(&server->cursor->events.motion, &server->cursor_motion);
    server->cursor_motion_absolute.notify = cursor_motion_absolute;
    wl_signal_add(&server->cursor->events.motion_absolute, &server->cursor_motion_absolute);
    server->cursor_button.notify = cursor_button;
    wl_signal_add(&server->cursor->events.button, &server->cursor_button);
    server->cursor_axis.notify = cursor_axis;
    wl_signal_add(&server->cursor->events.axis, &server->cursor_axis);
    server->cursor_frame.notify = cursor_frame;
    wl_signal_add(&server->cursor->events.frame, &server->cursor_frame);
    server->touch_down.notify = touch_down;
    wl_signal_add(&server->cursor->events.touch_down, &server->touch_down);
    server->touch_motion.notify = touch_motion;
    wl_signal_add(&server->cursor->events.touch_motion, &server->touch_motion);
    server->touch_up.notify = touch_up;
    wl_signal_add(&server->cursor->events.touch_up, &server->touch_up);
    server->touch_cancel.notify = touch_cancel;
    wl_signal_add(&server->cursor->events.touch_cancel, &server->touch_cancel);

    server->new_input.notify = server_new_input;
    wl_signal_add(&server->backend->events.new_input, &server->new_input);
    server->seat = wlr_seat_create(server->display, "seat0");
    server->request_cursor.notify = seat_request_cursor;
    wl_signal_add(&server->seat->events.request_set_cursor, &server->request_cursor);
    server->request_set_selection.notify = seat_request_set_selection;
    wl_signal_add(&server->seat->events.request_set_selection, &server->request_set_selection);

    if (!cwl_appmenu_init(server) || !cwl_dock_init(server) || !cwl_status_item_init(server)) {
        wlr_log(WLR_ERROR, "Could not create the appmenu, dock and status item globals");
        goto fail;
    }
    if (!cwl_protocols_init(server)) {
        wlr_log(WLR_ERROR, "Could not create the decoration and virtual pointer globals");
        goto fail;
    }
    server->protocols_ready = true;
    if (!cwl_text_input_init(server)) {
        wlr_log(WLR_ERROR, "Could not create the text input globals");
        goto fail;
    }
    server->text_input_ready = true;
    if (!cwl_screens_init(server)) {
        wlr_log(WLR_ERROR, "Could not create the output management globals");
        goto fail;
    }

    if (!cwl_idle_init(server)) {
        wlr_log(WLR_ERROR, "Could not create the idle globals");
        goto fail;
    }
    if (!cwl_lock_init(server)) {
        wlr_log(WLR_ERROR, "Could not create the session lock global");
        goto fail;
    }

    // The window list the dock and menu bar read.
    server->foreign_toplevels = wlr_foreign_toplevel_manager_v1_create(server->display);

    // Apps handing focus to each other, as when a link opens a browser.
    struct wlr_xdg_activation_v1 *activation = wlr_xdg_activation_v1_create(server->display);
    server->request_activate.notify = handle_request_activate;
    wl_signal_add(&activation->events.request_activate, &server->request_activate);

    return server;

fail:
    cwl_server_destroy(server);
    return NULL;
}

const char *cwl_server_start(CWLServer *server) {
    const char *socket = wl_display_add_socket_auto(server->display);
    if (!socket) {
        return NULL;
    }
    if (!wlr_backend_start(server->backend)) {
        return NULL;
    }
    setenv("WAYLAND_DISPLAY", socket, true);
    server->socket = socket;
    // X11 apps find their display in the environment too.
    cwl_xwayland_init(server);
    return socket;
}

void cwl_server_run(CWLServer *server) {
    wl_display_run(server->display);
}

void cwl_server_terminate(CWLServer *server) {
    wl_display_terminate(server->display);
}

void cwl_server_destroy(CWLServer *server) {
    if (!server) {
        return;
    }
    if (server->display) {
        cwl_xwayland_finish(server);
        wl_display_destroy_clients(server->display);
    }
    if (server->scene) {
        // Only listeners that were added are removed.
        wl_list_remove(&server->new_toplevel.link);
        wl_list_remove(&server->new_popup.link);
        wl_list_remove(&server->new_layer_surface.link);
        wl_list_remove(&server->cursor_motion.link);
        wl_list_remove(&server->cursor_motion_absolute.link);
        wl_list_remove(&server->cursor_button.link);
        wl_list_remove(&server->cursor_axis.link);
        wl_list_remove(&server->cursor_frame.link);
        wl_list_remove(&server->touch_down.link);
        wl_list_remove(&server->touch_motion.link);
        wl_list_remove(&server->touch_up.link);
        wl_list_remove(&server->touch_cancel.link);
        wl_list_remove(&server->new_input.link);
        wl_list_remove(&server->request_cursor.link);
        wl_list_remove(&server->request_set_selection.link);
        cwl_lock_finish(server);
        cwl_idle_finish(server);
        cwl_screens_finish(server);
        if (server->text_input_ready) {
            cwl_text_input_finish(server);
        }
        if (server->protocols_ready) {
            wl_list_remove(&server->request_activate.link);
            cwl_protocols_finish(server);
        }
        wl_list_remove(&server->new_output.link);
        wlr_scene_node_destroy(&server->scene->tree.node);
        wlr_xcursor_manager_destroy(server->cursor_manager);
        wlr_cursor_destroy(server->cursor);
    }
    if (server->allocator) {
        wlr_allocator_destroy(server->allocator);
    }
    if (server->renderer) {
        wlr_renderer_destroy(server->renderer);
    }
    if (server->backend) {
        wlr_backend_destroy(server->backend);
    }
    if (server->wake_source) {
        wl_event_source_remove(server->wake_source);
    }
    if (server->keyboard_return) {
        wl_event_source_remove(server->keyboard_return);
    }
    cwl_server_drop_frame_images(server);
    if (server->keymap) {
        xkb_keymap_unref(server->keymap);
    }
    cwl_expose_finish(server);
    cwl_dock_finish(server);
    cwl_spaces_finish(server);
    if (server->wake_fd >= 0) {
        close(server->wake_fd);
    }
    if (server->display) {
        wl_display_destroy(server->display);
    }
    free(server);
}

CWLBox cwl_server_usable_area(CWLServer *server) {
    return server->usable_area;
}

bool cwl_server_has_seat_session(CWLServer *server) {
    return server->session != NULL;
}

CWLBox cwl_server_output_box(CWLServer *server) {
    if (wl_list_empty(&server->outputs)) {
        return (CWLBox){ 0 };
    }
    struct cwl_output *output = wl_container_of(server->outputs.next, output, link);
    struct wlr_box box;
    wlr_output_layout_get_box(server->output_layout, output->wlr_output, &box);
    return (CWLBox){ box.x, box.y, box.width, box.height };
}

/// The output a point is on, or the nearest to it. NULL with no outputs.
static struct cwl_output *output_at(CWLServer *server, double x, double y) {
    struct cwl_output *nearest = NULL;
    double nearest_distance = 0;
    struct cwl_output *output;
    wl_list_for_each(output, &server->outputs, link) {
        struct wlr_box box;
        wlr_output_layout_get_box(server->output_layout, output->wlr_output, &box);
        if (wlr_box_empty(&box)) {
            continue;
        }
        double closest_x, closest_y;
        wlr_box_closest_point(&box, x, y, &closest_x, &closest_y);
        double distance = (closest_x - x) * (closest_x - x) + (closest_y - y) * (closest_y - y);
        if (!nearest || distance < nearest_distance) {
            nearest = output;
            nearest_distance = distance;
        }
    }
    return nearest;
}

CWLBox cwl_server_usable_area_at(CWLServer *server, int32_t x, int32_t y) {
    struct cwl_output *output = output_at(server, x, y);
    if (!output) {
        return (CWLBox){ 0 };
    }
    struct wlr_box usable = output->usable_area;
    return (CWLBox){ usable.x, usable.y, usable.width, usable.height };
}

CWLBox cwl_server_output_box_at(CWLServer *server, int32_t x, int32_t y) {
    struct cwl_output *output = output_at(server, x, y);
    if (!output) {
        return (CWLBox){ 0 };
    }
    struct wlr_box box;
    wlr_output_layout_get_box(server->output_layout, output->wlr_output, &box);
    return (CWLBox){ box.x, box.y, box.width, box.height };
}

CWLBox cwl_server_pointer_usable_area(CWLServer *server) {
    return cwl_server_usable_area_at(server, (int32_t)server->cursor->x, (int32_t)server->cursor->y);
}

void cwl_server_clear_focus(CWLServer *server) {
    CWLToplevel *previous = server->focused_toplevel;
    if (previous) {
        cwl_toplevel_set_activated(previous, false);
        cwl_toplevel_handle_set_activated(previous, false);
        server->focused_toplevel = NULL;
        cwl_toplevel_focus_changed(previous);
    }
    // A layer surface that took the keyboard keeps it, as the lock screen
    // does.
    if (!server->exclusive_layer && !server->locked) {
        wlr_seat_keyboard_notify_clear_focus(server->seat);
    }
}

CWLToplevel *cwl_server_focused_toplevel(CWLServer *server) {
    return server->focused_toplevel;
}

void cwl_server_keyboard_enter(CWLServer *server, struct wlr_surface *surface) {
    // Locked, the keyboard is the lock screen's; whoever is given it here
    // has it once that unlocks.
    if (server->locked) {
        return;
    }
    struct wlr_keyboard *keyboard = wlr_seat_get_keyboard(server->seat);
    if (keyboard) {
        wlr_seat_keyboard_notify_enter(server->seat, surface, keyboard->keycodes, keyboard->num_keycodes, &keyboard->modifiers);
    } else {
        wlr_seat_keyboard_notify_enter(server->seat, surface, NULL, 0, NULL);
    }
}

#else

const char *cwl_wlroots_version(void) { return NULL; }
bool cwl_has_effects_renderer(void) { return false; }
CWLServer *cwl_server_create(CWLServerCallbacks callbacks) { return NULL; }
const char *cwl_server_start(CWLServer *server) { return NULL; }
void cwl_server_run(CWLServer *server) {}
void cwl_server_terminate(CWLServer *server) {}
void cwl_server_destroy(CWLServer *server) {}
void cwl_server_wake(CWLServer *server) {}
void cwl_toplevel_kill(CWLToplevel *toplevel) {}
CWLBox cwl_server_usable_area(CWLServer *server) { return (CWLBox){ 0 }; }
bool cwl_server_has_seat_session(CWLServer *server) { return false; }
CWLToplevel *cwl_server_focused_toplevel(CWLServer *server) { return NULL; }
CWLBox cwl_server_output_box(CWLServer *server) { return (CWLBox){ 0 }; }
CWLBox cwl_server_usable_area_at(CWLServer *server, int32_t x, int32_t y) { return (CWLBox){ 0 }; }
CWLBox cwl_server_output_box_at(CWLServer *server, int32_t x, int32_t y) { return (CWLBox){ 0 }; }
CWLBox cwl_server_pointer_usable_area(CWLServer *server) { return (CWLBox){ 0 }; }
void cwl_server_clear_focus(CWLServer *server) {}
void cwl_server_set_cursor_theme(CWLServer *server, const char *theme, uint32_t size) {}
bool cwl_server_set_keymap(CWLServer *server, const char *layout, const char *variant, const char *options) { return false; }
void cwl_server_set_key_repeat(CWLServer *server, int32_t rate, int32_t delay) {}
void cwl_server_set_keyboard_layout(CWLServer *server, uint32_t index) {}
void cwl_server_set_offers_every_key(CWLServer *server, bool offers) {}
uint32_t cwl_keysym_from_name(const char *name) { return 0; }
void cwl_keysym_name(uint32_t keysym, char *name, uint32_t size) {}
void cwl_toplevel_begin_move(CWLToplevel *toplevel) {}
void cwl_server_show_drop_area(CWLServer *server, CWLBox box, double red, double green, double blue, double alpha) {}
void cwl_toplevel_begin_resize(CWLToplevel *toplevel, CWLEdges edges) {}

#endif
