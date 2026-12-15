//
//  pointers.c
//  swift-linux-shell
//
//  Mice, touchpads and pointing sticks: which are connected, and setting
//  them by the user's settings. libinput does what the settings say, so
//  only devices it drives are here, and not a virtual pointer or the
//  window of a compositor this one runs in.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <stdlib.h>
#include <wlr/config.h>
#include <wlr/types/wlr_input_device.h>
#include "server.h"

#if WLR_HAS_LIBINPUT_BACKEND

#include <libinput.h>
#include <wlr/backend/libinput.h>

struct cwl_pointing_device {
    struct wl_list link;
    CWLServer *server;
    struct libinput_device *device;
    CWLPointerKind kind;
    struct wl_listener destroy;
};

static CWLPointerKind kind_of(struct libinput_device *device) {
    // Only a touchpad can tap.
    if (libinput_device_config_tap_get_finger_count(device) > 0) {
        return CWLPointerKindTouchpad;
    }
    // Only a pointing stick scrolls by a button held down unless told
    // otherwise.
    if (libinput_device_config_scroll_get_default_method(device) == LIBINPUT_CONFIG_SCROLL_ON_BUTTON_DOWN) {
        return CWLPointerKindPointingStick;
    }
    return CWLPointerKindMouse;
}

/// A device set by its kind's settings. What it can't do is left as it is.
static void configure(struct cwl_pointing_device *pointer) {
    struct libinput_device *device = pointer->device;
    const CWLPointerSettings *settings = &pointer->server->pointer_settings[pointer->kind];

    if (libinput_device_config_accel_is_available(device)) {
        libinput_device_config_accel_set_speed(device, settings->speed);
        enum libinput_config_accel_profile profile;
        switch (settings->acceleration) {
        case CWLAccelerationOff: profile = LIBINPUT_CONFIG_ACCEL_PROFILE_FLAT; break;
        case CWLAccelerationOn: profile = LIBINPUT_CONFIG_ACCEL_PROFILE_ADAPTIVE; break;
        default: profile = libinput_device_config_accel_get_default_profile(device); break;
        }
        libinput_device_config_accel_set_profile(device, profile);
    }
    if (libinput_device_config_left_handed_is_available(device)) {
        libinput_device_config_left_handed_set(device, settings->left_handed);
    }
    if (libinput_device_config_scroll_has_natural_scroll(device)) {
        libinput_device_config_scroll_set_natural_scroll_enabled(device, settings->natural_scroll);
    }

    uint32_t send_events = LIBINPUT_CONFIG_SEND_EVENTS_ENABLED;
    if (settings->use == CWLPointerUseNever) {
        send_events = LIBINPUT_CONFIG_SEND_EVENTS_DISABLED;
    } else if (settings->use == CWLPointerUseWithoutMouse) {
        send_events = LIBINPUT_CONFIG_SEND_EVENTS_DISABLED_ON_EXTERNAL_MOUSE;
    }
    libinput_device_config_send_events_set_mode(device, send_events);

    if (pointer->kind != CWLPointerKindTouchpad) {
        return;
    }
    libinput_device_config_tap_set_enabled(
        device, settings->tap_to_click ? LIBINPUT_CONFIG_TAP_ENABLED : LIBINPUT_CONFIG_TAP_DISABLED);
    if (libinput_device_config_dwt_is_available(device)) {
        libinput_device_config_dwt_set_enabled(
            device, settings->disable_while_typing ? LIBINPUT_CONFIG_DWT_ENABLED : LIBINPUT_CONFIG_DWT_DISABLED);
    }

    enum libinput_config_scroll_method scroll = LIBINPUT_CONFIG_SCROLL_NO_SCROLL;
    if (settings->scroll_method == CWLScrollMethodTwoFingers) {
        scroll = LIBINPUT_CONFIG_SCROLL_2FG;
    } else if (settings->scroll_method == CWLScrollMethodEdge) {
        scroll = LIBINPUT_CONFIG_SCROLL_EDGE;
    }
    // A touchpad too old for two fingers scrolls as it can.
    if (scroll != LIBINPUT_CONFIG_SCROLL_NO_SCROLL &&
        !(libinput_device_config_scroll_get_methods(device) & scroll)) {
        scroll = libinput_device_config_scroll_get_default_method(device);
    }
    libinput_device_config_scroll_set_method(device, scroll);

    enum libinput_config_click_method click;
    switch (settings->click_method) {
    case CWLClickMethodNone: click = LIBINPUT_CONFIG_CLICK_METHOD_NONE; break;
    case CWLClickMethodAreas: click = LIBINPUT_CONFIG_CLICK_METHOD_BUTTON_AREAS; break;
    case CWLClickMethodFingers: click = LIBINPUT_CONFIG_CLICK_METHOD_CLICKFINGER; break;
    default: click = libinput_device_config_click_get_default_method(device); break;
    }
    // One with buttons of its own takes no method.
    if (click == LIBINPUT_CONFIG_CLICK_METHOD_NONE || (libinput_device_config_click_get_methods(device) & click)) {
        libinput_device_config_click_set_method(device, click);
    }
}

/// Tells Swift the kinds connected, when they aren't those it was told.
static void update_kinds(CWLServer *server) {
    uint32_t kinds = 0;
    struct cwl_pointing_device *pointer;
    wl_list_for_each(pointer, &server->pointing_devices, link) {
        kinds |= 1u << pointer->kind;
    }
    if (kinds == server->pointer_kinds) {
        return;
    }
    server->pointer_kinds = kinds;
    if (server->callbacks.pointer_kinds_changed) {
        server->callbacks.pointer_kinds_changed(server->callbacks.context, kinds);
    }
}

static void handle_destroy(struct wl_listener *listener, void *data) {
    struct cwl_pointing_device *pointer = wl_container_of(listener, pointer, destroy);
    CWLServer *server = pointer->server;
    wl_list_remove(&pointer->destroy.link);
    wl_list_remove(&pointer->link);
    free(pointer);
    update_kinds(server);
}

void cwl_pointers_add(CWLServer *server, struct wlr_input_device *device) {
    if (!wlr_input_device_is_libinput(device)) {
        return;
    }
    struct cwl_pointing_device *pointer = calloc(1, sizeof(*pointer));
    if (!pointer) {
        return;
    }
    pointer->server = server;
    pointer->device = wlr_libinput_get_device_handle(device);
    pointer->kind = kind_of(pointer->device);
    pointer->destroy.notify = handle_destroy;
    wl_signal_add(&device->events.destroy, &pointer->destroy);
    wl_list_insert(&server->pointing_devices, &pointer->link);
    // Until the settings are read, it's as libinput has it.
    if (server->pointers_are_set) {
        configure(pointer);
    }
    update_kinds(server);
}

static void configure_all(CWLServer *server, CWLPointerKind kind) {
    struct cwl_pointing_device *pointer;
    wl_list_for_each(pointer, &server->pointing_devices, link) {
        if (pointer->kind == kind) {
            configure(pointer);
        }
    }
}

#else

void cwl_pointers_add(CWLServer *server, struct wlr_input_device *device) {}
static void configure_all(CWLServer *server, CWLPointerKind kind) {}

#endif

void cwl_server_set_pointers(CWLServer *server, CWLPointerSettings mouse, CWLPointerSettings touchpad,
                             CWLPointerSettings pointing_stick) {
    server->pointer_settings[CWLPointerKindMouse] = mouse;
    server->pointer_settings[CWLPointerKindTouchpad] = touchpad;
    server->pointer_settings[CWLPointerKindPointingStick] = pointing_stick;
    server->pointers_are_set = true;
    configure_all(server, CWLPointerKindMouse);
    configure_all(server, CWLPointerKindTouchpad);
    configure_all(server, CWLPointerKindPointingStick);
}

#else

void cwl_server_set_pointers(CWLServer *server, CWLPointerSettings mouse, CWLPointerSettings touchpad,
                             CWLPointerSettings pointing_stick) {}

#endif
