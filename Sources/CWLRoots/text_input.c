//
//  text_input.c
//  swift-linux-shell
//
//  Text input, between apps and an input method: text-input-v3 for apps,
//  input-method-v2 for the one input method, such as fcitx5 or an on-screen
//  keyboard. The text field with the keyboard tells the input method what
//  it holds; the input method sends back text being composed and text to
//  insert. An input method may also take the keyboard's keys, and show a
//  window of candidates by the text cursor.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <stdlib.h>
#include <wlr/types/wlr_input_method_v2.h>
#include <wlr/types/wlr_text_input_v3.h>
#include <wlr/types/wlr_virtual_keyboard_v1.h>
#include "server.h"

/// An app's text input object. An app has one for each seat, whether or
/// not a text field of its has the keyboard.
struct cwl_text_input {
    struct wl_list link;
    CWLServer *server;
    struct wlr_text_input_v3 *input;
    struct wl_listener enable;
    struct wl_listener commit;
    struct wl_listener disable;
    struct wl_listener destroy;
};

/// A window the input method shows by the text cursor, such as its
/// candidates.
struct cwl_input_popup {
    struct wl_list link;
    CWLServer *server;
    struct wlr_input_popup_surface_v2 *popup;
    struct wlr_scene_tree *tree;
    struct wl_listener commit;
    struct wl_listener destroy;
};

// MARK: The text field with the keyboard

/// The text input a text field has enabled on the surface with the
/// keyboard, or NULL.
static struct cwl_text_input *enabled_text_input(CWLServer *server) {
    struct cwl_text_input *text_input;
    wl_list_for_each(text_input, &server->text_inputs, link) {
        if (text_input->input->focused_surface && text_input->input->current_enabled) {
            return text_input;
        }
    }
    return NULL;
}

/// Tells the input method what the text field holds.
static void send_state(CWLServer *server, struct wlr_text_input_v3 *input) {
    struct wlr_input_method_v2 *input_method = server->input_method;
    if (!input_method) {
        return;
    }
    if (input->active_features & WLR_TEXT_INPUT_V3_FEATURE_SURROUNDING_TEXT) {
        wlr_input_method_v2_send_surrounding_text(
            input_method, input->current.surrounding.text ? input->current.surrounding.text : "",
            input->current.surrounding.cursor, input->current.surrounding.anchor);
    }
    wlr_input_method_v2_send_text_change_cause(input_method, input->current.text_change_cause);
    if (input->active_features & WLR_TEXT_INPUT_V3_FEATURE_CONTENT_TYPE) {
        wlr_input_method_v2_send_content_type(
            input_method, input->current.content_type.hint, input->current.content_type.purpose);
    }
    wlr_input_method_v2_send_done(input_method);
}

// MARK: The input method's windows

/// Where a surface's top left is on the screens, when it's a window's or a
/// layer surface's.
static bool surface_position(CWLServer *server, struct wlr_surface *surface, int *x, int *y) {
    CWLToplevel *toplevel = cwl_toplevel_from_surface(server, surface);
    if (toplevel) {
        struct wlr_box content;
        cwl_toplevel_content_box(toplevel, &content);
        wlr_scene_node_coords(&toplevel->content_tree->node, x, y);
        *x -= content.x;
        *y -= content.y;
        return true;
    }
    struct wlr_layer_surface_v1 *layer = wlr_layer_surface_v1_try_from_wlr_surface(wlr_surface_get_root_surface(surface));
    if (layer && layer->data) {
        struct wlr_scene_tree *tree = layer->data;
        wlr_scene_node_coords(&tree->node, x, y);
        return true;
    }
    return false;
}

/// Puts the input method's windows under the text cursor, on its screen.
static void place_popups(CWLServer *server) {
    struct cwl_text_input *text_input = enabled_text_input(server);
    struct cwl_input_popup *popup;
    wl_list_for_each(popup, &server->input_popups, link) {
        int x = 0, y = 0;
        if (!text_input || !surface_position(server, text_input->input->focused_surface, &x, &y)) {
            wlr_scene_node_set_enabled(&popup->tree->node, false);
            continue;
        }
        struct wlr_box cursor = { 0 };
        if (text_input->input->active_features & WLR_TEXT_INPUT_V3_FEATURE_CURSOR_RECTANGLE) {
            cursor = text_input->input->current.cursor_rectangle;
        }
        int left = x + cursor.x;
        int top = y + cursor.y + cursor.height;
        // Above the cursor instead, or further left, where it would leave
        // the screen.
        int width = popup->popup->surface->current.width;
        int height = popup->popup->surface->current.height;
        CWLBox screen = cwl_server_output_box_at(server, left, top);
        if (screen.width > 0) {
            if (top + height > screen.y + screen.height && y + cursor.y - height >= screen.y) {
                top = y + cursor.y - height;
            }
            if (left + width > screen.x + screen.width) {
                left = screen.x + screen.width - width;
            }
            if (left < screen.x) {
                left = screen.x;
            }
        }
        wlr_scene_node_set_position(&popup->tree->node, left, top);
        wlr_scene_node_set_enabled(&popup->tree->node, true);
        // The input method is told where the cursor is from its window.
        struct wlr_box from_popup = {
            .x = x + cursor.x - left,
            .y = y + cursor.y - top,
            .width = cursor.width,
            .height = cursor.height,
        };
        wlr_input_popup_surface_v2_send_text_input_rectangle(popup->popup, &from_popup);
    }
}

static void popup_commit(struct wl_listener *listener, void *data) {
    struct cwl_input_popup *popup = wl_container_of(listener, popup, commit);
    place_popups(popup->server);
}

static void popup_destroy(struct wl_listener *listener, void *data) {
    struct cwl_input_popup *popup = wl_container_of(listener, popup, destroy);
    wl_list_remove(&popup->commit.link);
    wl_list_remove(&popup->destroy.link);
    wl_list_remove(&popup->link);
    wlr_scene_node_destroy(&popup->tree->node);
    free(popup);
}

static void input_method_new_popup(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, input_method_new_popup);
    struct wlr_input_popup_surface_v2 *wlr_popup = data;
    struct cwl_input_popup *popup = calloc(1, sizeof(*popup));
    if (!popup) {
        return;
    }
    popup->server = server;
    popup->popup = wlr_popup;
    popup->tree = wlr_scene_tree_create(server->input_popup_tree);
    wlr_scene_subsurface_tree_create(popup->tree, wlr_popup->surface);
    popup->commit.notify = popup_commit;
    wl_signal_add(&wlr_popup->surface->events.commit, &popup->commit);
    popup->destroy.notify = popup_destroy;
    wl_signal_add(&wlr_popup->events.destroy, &popup->destroy);
    wl_list_insert(&server->input_popups, &popup->link);
    place_popups(server);
}

// MARK: Apps' text inputs

static void text_input_enable(struct wl_listener *listener, void *data) {
    struct cwl_text_input *text_input = wl_container_of(listener, text_input, enable);
    CWLServer *server = text_input->server;
    if (!server->input_method) {
        return;
    }
    wlr_input_method_v2_send_activate(server->input_method);
    send_state(server, text_input->input);
    place_popups(server);
}

static void text_input_commit(struct wl_listener *listener, void *data) {
    struct cwl_text_input *text_input = wl_container_of(listener, text_input, commit);
    CWLServer *server = text_input->server;
    if (!text_input->input->current_enabled || !server->input_method) {
        return;
    }
    send_state(server, text_input->input);
    place_popups(server);
}

/// The text field is done with: the input method stops composing.
static void deactivate(CWLServer *server) {
    if (server->input_method && server->input_method->active) {
        wlr_input_method_v2_send_deactivate(server->input_method);
        wlr_input_method_v2_send_done(server->input_method);
    }
    place_popups(server);
}

static void text_input_disable(struct wl_listener *listener, void *data) {
    struct cwl_text_input *text_input = wl_container_of(listener, text_input, disable);
    if (text_input->input->focused_surface) {
        deactivate(text_input->server);
    }
}

static void text_input_destroy(struct wl_listener *listener, void *data) {
    struct cwl_text_input *text_input = wl_container_of(listener, text_input, destroy);
    CWLServer *server = text_input->server;
    bool was_enabled = text_input->input->focused_surface && text_input->input->current_enabled;
    wl_list_remove(&text_input->enable.link);
    wl_list_remove(&text_input->commit.link);
    wl_list_remove(&text_input->disable.link);
    wl_list_remove(&text_input->destroy.link);
    wl_list_remove(&text_input->link);
    free(text_input);
    if (was_enabled) {
        deactivate(server);
    }
}

static void handle_new_text_input(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, new_text_input);
    struct wlr_text_input_v3 *input = data;
    struct cwl_text_input *text_input = calloc(1, sizeof(*text_input));
    if (!text_input) {
        return;
    }
    text_input->server = server;
    text_input->input = input;
    text_input->enable.notify = text_input_enable;
    wl_signal_add(&input->events.enable, &text_input->enable);
    text_input->commit.notify = text_input_commit;
    wl_signal_add(&input->events.commit, &text_input->commit);
    text_input->disable.notify = text_input_disable;
    wl_signal_add(&input->events.disable, &text_input->disable);
    text_input->destroy.notify = text_input_destroy;
    wl_signal_add(&input->events.destroy, &text_input->destroy);
    wl_list_insert(&server->text_inputs, &text_input->link);

    // An app that already has the keyboard hears so, when there's an input
    // method to type with.
    struct wlr_surface *focused = server->seat->keyboard_state.focused_surface;
    if (server->input_method && focused &&
        wl_resource_get_client(focused->resource) == wl_resource_get_client(input->resource)) {
        wlr_text_input_v3_send_enter(input, focused);
    }
}

/// The keyboard went to another surface: its app's text inputs enter it,
/// and the others leave theirs.
static void keyboard_focus_changed(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, text_input_focus_change);
    struct wlr_seat_keyboard_focus_change_event *event = data;
    struct wlr_surface *surface = event->new_surface;
    struct cwl_text_input *text_input;
    wl_list_for_each(text_input, &server->text_inputs, link) {
        struct wlr_text_input_v3 *input = text_input->input;
        if (input->focused_surface == surface) {
            continue;
        }
        if (input->focused_surface) {
            if (input->current_enabled) {
                deactivate(server);
            }
            wlr_text_input_v3_send_leave(input);
        }
        // Without an input method there's nothing to enable a text field
        // for, and apps type with the keyboard alone.
        if (surface && server->input_method &&
            wl_resource_get_client(surface->resource) == wl_resource_get_client(input->resource)) {
            wlr_text_input_v3_send_enter(input, surface);
        }
    }
}

// MARK: The input method

static void input_method_commit(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, input_method_commit);
    struct wlr_input_method_v2 *input_method = server->input_method;
    struct cwl_text_input *text_input = enabled_text_input(server);
    if (!text_input) {
        return;
    }
    struct wlr_text_input_v3 *input = text_input->input;
    // What's being composed, then what to delete around the cursor, then
    // what to insert: the order the text field applies them in is its own.
    wlr_text_input_v3_send_preedit_string(
        input, input_method->current.preedit.text,
        input_method->current.preedit.cursor_begin, input_method->current.preedit.cursor_end);
    if (input_method->current.delete.before_length || input_method->current.delete.after_length) {
        wlr_text_input_v3_send_delete_surrounding_text(
            input, input_method->current.delete.before_length, input_method->current.delete.after_length);
    }
    if (input_method->current.commit_text) {
        wlr_text_input_v3_send_commit_string(input, input_method->current.commit_text);
    }
    wlr_text_input_v3_send_done(input);
}

static void keyboard_grab_destroy(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, input_method_grab_destroy);
    struct wlr_input_method_keyboard_grab_v2 *grab = data;
    wl_list_remove(&server->input_method_grab_destroy.link);
    wl_list_init(&server->input_method_grab_destroy.link);
    // Keys held as the grab ends are the app's to see released.
    if (grab->keyboard) {
        wlr_seat_keyboard_notify_modifiers(server->seat, &grab->keyboard->modifiers);
    }
}

static void input_method_grab_keyboard(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, input_method_grab_keyboard);
    struct wlr_input_method_keyboard_grab_v2 *grab = data;
    // The keyboard's keys go to the input method, which composes with them
    // and sends on the ones it doesn't use.
    wlr_input_method_keyboard_grab_v2_set_keyboard(grab, wlr_seat_get_keyboard(server->seat));
    wl_list_remove(&server->input_method_grab_destroy.link);
    server->input_method_grab_destroy.notify = keyboard_grab_destroy;
    wl_signal_add(&grab->events.destroy, &server->input_method_grab_destroy);
}

static void input_method_destroy(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, input_method_destroy);
    wl_list_remove(&server->input_method_commit.link);
    wl_list_remove(&server->input_method_grab_keyboard.link);
    wl_list_remove(&server->input_method_new_popup.link);
    wl_list_remove(&server->input_method_destroy.link);
    server->input_method = NULL;
    // With no input method, text fields go back to the keyboard alone.
    struct cwl_text_input *text_input;
    wl_list_for_each(text_input, &server->text_inputs, link) {
        if (text_input->input->focused_surface) {
            wlr_text_input_v3_send_leave(text_input->input);
        }
    }
}

static void handle_new_input_method(struct wl_listener *listener, void *data) {
    CWLServer *server = wl_container_of(listener, server, new_input_method);
    struct wlr_input_method_v2 *input_method = data;
    // One input method at a time.
    if (server->input_method) {
        wlr_input_method_v2_send_unavailable(input_method);
        return;
    }
    server->input_method = input_method;
    server->input_method_commit.notify = input_method_commit;
    wl_signal_add(&input_method->events.commit, &server->input_method_commit);
    server->input_method_grab_keyboard.notify = input_method_grab_keyboard;
    wl_signal_add(&input_method->events.grab_keyboard, &server->input_method_grab_keyboard);
    server->input_method_new_popup.notify = input_method_new_popup;
    wl_signal_add(&input_method->events.new_popup_surface, &server->input_method_new_popup);
    server->input_method_destroy.notify = input_method_destroy;
    wl_signal_add(&input_method->events.destroy, &server->input_method_destroy);

    // The app with the keyboard can enable its text field now.
    struct wlr_surface *focused = server->seat->keyboard_state.focused_surface;
    struct cwl_text_input *text_input;
    wl_list_for_each(text_input, &server->text_inputs, link) {
        struct wlr_text_input_v3 *input = text_input->input;
        if (focused && !input->focused_surface &&
            wl_resource_get_client(focused->resource) == wl_resource_get_client(input->resource)) {
            wlr_text_input_v3_send_enter(input, focused);
        }
    }
}

struct wlr_input_method_keyboard_grab_v2 *cwl_text_input_keyboard_grab(CWLServer *server, struct wlr_keyboard *keyboard) {
    struct wlr_input_method_v2 *input_method = server->input_method;
    if (!input_method || !input_method->keyboard_grab) {
        return NULL;
    }
    // The keys the input method sends on itself, from its own virtual
    // keyboard, are the app's.
    struct wlr_virtual_keyboard_v1 *virtual_keyboard = wlr_input_device_get_virtual_keyboard(&keyboard->base);
    if (virtual_keyboard &&
        wl_resource_get_client(virtual_keyboard->resource) == wl_resource_get_client(input_method->resource)) {
        return NULL;
    }
    return input_method->keyboard_grab;
}

// MARK: Virtual keyboards

static void handle_new_virtual_keyboard(struct wl_listener *listener, void *data) {
    // Types like a keyboard: an input method sends on the keys it doesn't
    // use with one, and tests type with one.
    CWLServer *server = wl_container_of(listener, server, new_virtual_keyboard);
    struct wlr_virtual_keyboard_v1 *virtual_keyboard = data;
    cwl_server_add_keyboard(server, &virtual_keyboard->keyboard.base);
    cwl_server_update_capabilities(server);
}

// MARK: Setup

bool cwl_text_input_init(CWLServer *server) {
    wl_list_init(&server->text_inputs);
    wl_list_init(&server->input_popups);
    wl_list_init(&server->input_method_grab_destroy.link);
    struct wlr_text_input_manager_v3 *text_inputs = wlr_text_input_manager_v3_create(server->display);
    struct wlr_input_method_manager_v2 *input_methods = wlr_input_method_manager_v2_create(server->display);
    struct wlr_virtual_keyboard_manager_v1 *virtual_keyboards = wlr_virtual_keyboard_manager_v1_create(server->display);
    if (!text_inputs || !input_methods || !virtual_keyboards) {
        return false;
    }
    // Above everything, as a menu is.
    server->input_popup_tree = wlr_scene_tree_create(&server->scene->tree);
    server->new_text_input.notify = handle_new_text_input;
#if CWL_WLR_AT_LEAST(0, 19)
    wl_signal_add(&text_inputs->events.new_text_input, &server->new_text_input);
#else
    wl_signal_add(&text_inputs->events.text_input, &server->new_text_input);
#endif
    server->new_input_method.notify = handle_new_input_method;
#if CWL_WLR_AT_LEAST(0, 19)
    wl_signal_add(&input_methods->events.new_input_method, &server->new_input_method);
#else
    wl_signal_add(&input_methods->events.input_method, &server->new_input_method);
#endif
    server->new_virtual_keyboard.notify = handle_new_virtual_keyboard;
    wl_signal_add(&virtual_keyboards->events.new_virtual_keyboard, &server->new_virtual_keyboard);
    server->text_input_focus_change.notify = keyboard_focus_changed;
    wl_signal_add(&server->seat->keyboard_state.events.focus_change, &server->text_input_focus_change);
    return true;
}

void cwl_text_input_finish(CWLServer *server) {
    wl_list_remove(&server->new_text_input.link);
    wl_list_remove(&server->new_input_method.link);
    wl_list_remove(&server->new_virtual_keyboard.link);
    wl_list_remove(&server->text_input_focus_change.link);
}

#endif
