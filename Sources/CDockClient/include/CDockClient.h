//
//  CDockClient.h
//  swift-linux-shell
//
//  The dock's end of the private dock protocol
//  (Protocols/cacao-dock-unstable-v1.xml): where each app's windows
//  minimize to, the Exposé trigger, pictures of windows, and which apps
//  are connected with every window closed.
//
//  Minimize targets are rectangles on the dock's own surface, so for them
//  the manager is bound on the Wayland connection that surface lives on,
//  SDL's. A picture names its window by the window's handle in the window
//  list, so for pictures it's bound again on the window list's connection.
//
//  Linux only; elsewhere create returns NULL.
//

#ifndef C_DOCK_CLIENT_H
#define C_DOCK_CLIENT_H

#include <stdbool.h>
#include <stdint.h>

typedef struct CDCClient CDCClient;

/// What Exposé shows. The values are the protocol's.
typedef enum CDCExposeMode {
    /// Every window on the current space.
    CDCExposeModeAllWindows = 0,
    /// The windows of one app.
    CDCExposeModeAppWindows = 1,
    /// Windows moved aside to show the desktop.
    CDCExposeModeDesktop = 2,
} CDCExposeMode;

/// Binds the compositor's dock manager on a Wayland connection, a
/// `struct wl_display *`. Returns NULL if the compositor doesn't offer
/// one, as sway doesn't.
CDCClient *cdc_client_create(void *display);

/// Sets where windows with an app_id minimize to and restore from: a
/// rectangle in the coordinates of a surface, a `struct wl_surface *` of
/// the same connection. Replaces any earlier rectangle for the app_id.
void cdc_client_set_minimize_target(CDCClient *client, const char *app_id, void *surface,
                                    int32_t x, int32_t y, int32_t width, int32_t height);

/// Forgets where windows with an app_id minimize to.
void cdc_client_unset_minimize_target(CDCClient *client, const char *app_id);

/// Starts Exposé, or ends it when it's showing in the same mode. The
/// app_id is for `CDCExposeModeAppWindows`, and NULL otherwise.
void cdc_client_show_expose(CDCClient *client, CDCExposeMode mode, const char *app_id);

/// A window's picture arrived: 8-bit RGBA with premultiplied alpha, rows
/// top to bottom, valid during the call only. Or it didn't, and pixels is
/// NULL: the window closed, or the compositor couldn't draw it.
typedef void (*CDCPreviewCallback)(void *context, const uint8_t *pixels,
                                   int32_t width, int32_t height, int32_t stride);

/// Asks for a picture of a window, scaled to fit a size. The window is a
/// `struct zwlr_foreign_toplevel_handle_v1 *` of the client's connection.
/// The callback is called once, from `cdc_client_dispatch` or
/// `cdc_client_destroy`.
void cdc_client_get_preview(CDCClient *client, void *toplevel, int32_t max_width, int32_t max_height,
                            CDCPreviewCallback callback, void *context);

/// An app that has shown a window is connected, or its last client has
/// gone. The app_id is valid during the call only.
typedef void (*CDCAppCallback)(void *context, const char *app_id, bool connected);

/// Asks to be told which apps are connected, with or without a window:
/// each one there is at the next `cdc_client_dispatch`, then each change.
/// Set it before the first dispatch, or the apps already there are missed.
/// A compositor with the first version of the protocol tells nothing.
void cdc_client_set_app_callback(CDCClient *client, CDCAppCallback callback, void *context);

/// Calls back for the pictures that have arrived and the apps that came
/// or went, without reading from the connection: its owner does that.
void cdc_client_dispatch(CDCClient *client);

/// Has a surface take the pointer inside a rectangle only, so elsewhere it
/// goes to what's behind. The display and the surface are the caller's, of
/// the same connection, and no dock manager is needed: every compositor
/// does this. It holds from the surface's next frame.
void cdc_surface_set_input_rect(void *display, void *surface,
                                int32_t x, int32_t y, int32_t width, int32_t height);

/// Unbinds the manager, which removes the minimize targets set through it.
/// Call it before the connection closes.
void cdc_client_destroy(CDCClient *client);

#endif
