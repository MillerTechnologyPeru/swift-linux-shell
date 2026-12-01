//
//  CDockClient.h
//  swift-linux-shell
//
//  The dock's end of the private dock protocol
//  (Protocols/cacao-dock-unstable-v1.xml): where each app's windows
//  minimize to, and the Exposé trigger.
//
//  Minimize targets are rectangles on the dock's own surface, so the
//  manager is bound on the Wayland connection that surface lives on, SDL's,
//  and not on one of its own as the window list is.
//
//  Linux only; elsewhere create returns NULL.
//

#ifndef C_DOCK_CLIENT_H
#define C_DOCK_CLIENT_H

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

/// Unbinds the manager, which removes the minimize targets set through it.
/// Call it before the connection closes.
void cdc_client_destroy(CDCClient *client);

#endif
