//
//  xwayland.c
//  swift-linux-shell
//
//  X11 apps, through the X server wlroots runs for them. A window an X11
//  app leaves to its window manager is a window like any other, with the
//  title bar the compositor draws. One that places itself, such as a menu
//  or a tooltip, is shown where it asks, above the windows.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <stdlib.h>
#include "server.h"

#if CWL_XWAYLAND

// MARK: Windows

void cwl_x_toplevel_configure(CWLToplevel *toplevel, int width, int height) {
    struct wlr_xwayland_surface *x = toplevel->xwayland_surface;
    // An X11 window knows where it is on the screen, and places its menus
    // from there.
    int lx = 0, ly = 0;
    wlr_scene_node_coords(&toplevel->content_tree->node, &lx, &ly);
    if (width <= 0) {
        width = x->width;
    }
    if (height <= 0) {
        height = x->height;
    }
    if (lx == x->x && ly == x->y && width == x->width && height == x->height) {
        return;
    }
    wlr_xwayland_surface_configure(x, lx, ly, width, height);
}

void cwl_xwayland_init(CWLServer *server) {}
void cwl_xwayland_finish(CWLServer *server) {}
const char *cwl_server_x_display(CWLServer *server) { return NULL; }

#else

void cwl_xwayland_init(CWLServer *server) {}
void cwl_xwayland_finish(CWLServer *server) {}
void cwl_x_toplevel_configure(CWLToplevel *toplevel, int width, int height) {}
const char *cwl_server_x_display(CWLServer *server) { return NULL; }

#endif

#else

const char *cwl_server_x_display(CWLServer *server) { return 0; }

#endif
