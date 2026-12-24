//
//  server.h
//  swift-linux-shell
//
//  The shim's own types, shared by its source files. Not visible to Swift.
//

#ifndef CWL_SERVER_H
#define CWL_SERVER_H

#if defined(__linux__)

#include <wayland-server-core.h>
#include <wlr/version.h>

// wlroots 0.18 (Debian 13) and 0.20 (Buildroot) are both supported. The
// calls that changed between them are behind this.
#define CWL_WLR_AT_LEAST(major, minor) \
    (WLR_VERSION_NUM >= (((major) << 16) | ((minor) << 8)))

#include <wlr/backend.h>
#include <wlr/backend/session.h>
#include <wlr/render/allocator.h>
#include <wlr/render/wlr_renderer.h>
#include <wlr/types/wlr_compositor.h>
#include <wlr/types/wlr_cursor.h>
#include <wlr/types/wlr_data_device.h>
#include <wlr/types/wlr_foreign_toplevel_management_v1.h>
#include <wlr/types/wlr_input_device.h>
#include <wlr/types/wlr_keyboard.h>
#include <wlr/types/wlr_layer_shell_v1.h>
#include <wlr/types/wlr_output.h>
#include <wlr/types/wlr_output_layout.h>
#include <wlr/types/wlr_pointer.h>
// SceneFX has the scene API under the same names, with rounded corners and
// blur besides.
#ifdef CACAO_SCENEFX
#include <scenefx/render/fx_renderer/fx_renderer.h>
#include <scenefx/types/wlr_scene.h>
#else
#include <wlr/types/wlr_scene.h>
#endif
#include <wlr/types/wlr_seat.h>
#include <wlr/types/wlr_subcompositor.h>
#include <wlr/types/wlr_xcursor_manager.h>
#include <wlr/types/wlr_xdg_shell.h>
#include <wlr/util/box.h>
#include <wlr/util/log.h>
#include <xkbcommon/xkbcommon.h>
#include <wlr/config.h>

// X11 apps, where wlroots was built to run them.
#if WLR_HAS_XWAYLAND
#include <wlr/xwayland.h>
#define CWL_XWAYLAND 1
#else
#define CWL_XWAYLAND 0
#endif

#include "CWLRoots.h"

/// The scene trees for layer surfaces, indexed by
/// `enum zwlr_layer_shell_v1_layer`. Windows sit between bottom and top.
#define CWL_LAYER_COUNT 4

/// What the pointer is doing: passing input to clients, or moving or
/// resizing a window.
enum cwl_cursor_mode {
    CWL_CURSOR_PASSTHROUGH,
    CWL_CURSOR_MOVE,
    CWL_CURSOR_RESIZE
};

/// What a scene node's `data` points to. Every such struct starts with this.
enum cwl_node_kind {
    CWL_NODE_TOPLEVEL = 1,
    CWL_NODE_LAYER_SURFACE = 2
};

/// How many spaces there can be. Swift keeps to as many as there are to be.
#define CWL_SPACE_COUNT 36

struct CWLServer {
    CWLServerCallbacks callbacks;

    struct wl_display *display;
    struct wlr_backend *backend;
    /// The seat session on a VT, through logind or seatd; NULL when nested
    /// or headless.
    struct wlr_session *session;
    struct wlr_renderer *renderer;
    struct wlr_allocator *allocator;

    struct wlr_scene *scene;
    struct wlr_output_layout *output_layout;
    struct wlr_scene_output_layout *scene_layout;
    /// Arranging the screens (screens.c).
    struct wlr_output_manager_v1 *output_manager;
    struct wl_listener output_configuration_apply;
    struct wl_listener output_configuration_test;
    struct wl_listener output_layout_change;
    bool screens_ready;
    /// Whether the screens are being moved, one at a time.
    bool screens_arranging;
    /// Locking the session (lock.c): the lock screen that has it, or NULL,
    /// and what covers everything while it's locked.
    struct wlr_session_lock_manager_v1 *lock_manager;
    struct wlr_session_lock_v1 *lock;
    struct wlr_scene_tree *lock_tree;
    bool lock_ready;
    /// Locked until a lock screen unlocks, even with none left.
    bool locked;
    struct wl_listener new_lock;
    struct wl_listener lock_new_surface;
    struct wl_listener lock_unlock;
    struct wl_listener lock_destroy;
    /// Waiting to ask for another lock screen, after one went away.
    struct wl_event_source *lock_gone_timer;
    /// Idleness (idle.c): told to apps, held off by them, and timed for
    /// Swift.
    struct wlr_idle_notifier_v1 *idle_notifier;
    struct wl_listener new_idle_inhibitor;
    struct wl_event_source *idle_timer;
    bool idle_ready;
    /// Seconds without input until Swift is told; 0 for never.
    uint32_t idle_timeout;
    /// Seconds the timer was last set for.
    uint32_t idle_wait;
    /// Whether Swift was told, and no one has been back since.
    bool idle;
    /// What darkens the screens, how much it does now and will, and its
    /// fading.
    struct wlr_scene_rect *dimmer;
    double dimming, dimming_goal;
    struct wl_event_source *dimming_timer;
    /// Whether the screens were turned off for idleness.
    bool screens_off;
    /// The key that turned them back on, until it's let go: it isn't
    /// typed.
    bool wake_key_held;
    uint32_t wake_key;
    struct wlr_idle_inhibit_manager_v1 *idle_inhibit;
    struct wlr_scene_tree *layers[CWL_LAYER_COUNT];
    struct wlr_scene_tree *windows;
    /// Full-screen windows: above the menu bar and dock, under the overlay
    /// layer.
    struct wlr_scene_tree *fullscreen;

    /// The screens windows are on. The shell's own surfaces that aren't for
    /// one screen are on the first.
    struct wl_list outputs;   // struct cwl_output.link
    /// The screens that show the same as another.
    struct wl_list mirrors;   // struct cwl_output.link
    /// The screens turned off, not those of an idle session, which are
    /// still the screens windows are on.
    struct wl_list outputs_off; // struct cwl_output.link
    /// How much of red, green and blue the screens show.
    double tint[3];
    struct wl_list toplevels; // CWLToplevel.link
    struct wl_list keyboards; // struct cwl_keyboard.link
    /// Every key is offered as a shortcut, as while one is chosen.
    bool offers_every_key;
    struct wl_list pointing_devices; // struct cwl_pointing_device.link
    /// The kinds among them, as Swift was last told.
    uint32_t pointer_kinds;
    /// Each kind's settings, once they're read.
    CWLPointerSettings pointer_settings[3];
    bool pointers_are_set;
    /// The keymap every keyboard has, or NULL for the session's.
    struct xkb_keymap *keymap;
    /// How held keys repeat: keys a second, and milliseconds before the
    /// first.
    int32_t key_repeat_rate;
    int32_t key_repeat_delay;
    /// Which of the keymap's layouts every keyboard types in.
    uint32_t keyboard_layout;
    struct wl_list appmenus;  // struct cwl_appmenu.link
    struct wl_list status_windows;  // struct cwl_status_window.link

    struct wlr_compositor *compositor;
    /// The X server for X11 apps, started when the first one connects, or
    /// NULL without one.
    struct wlr_xwayland *xwayland;
    struct wl_listener xwayland_ready;
    struct wl_listener xwayland_new_surface;
    /// X11 windows that place themselves, such as menus and tooltips: above
    /// the windows and the menu bar.
    struct wlr_scene_tree *x_unmanaged;

    /// Text input (text_input.c): apps' text inputs, the one input method,
    /// and the windows it shows by the text cursor.
    struct wl_list text_inputs;   // struct cwl_text_input.link
    struct wl_list input_popups;  // struct cwl_input_popup.link
    struct wlr_input_method_v2 *input_method;
    struct wlr_scene_tree *input_popup_tree;
    bool text_input_ready;
    struct wl_listener new_text_input;
    struct wl_listener new_input_method;
    struct wl_listener new_virtual_keyboard;
    struct wl_listener text_input_focus_change;
    struct wl_listener input_method_commit;
    struct wl_listener input_method_grab_keyboard;
    struct wl_listener input_method_grab_destroy;
    struct wl_listener input_method_new_popup;
    struct wl_listener input_method_destroy;

    struct wlr_xdg_shell *xdg_shell;
    struct wlr_layer_shell_v1 *layer_shell;
    struct wlr_seat *seat;
    struct wlr_cursor *cursor;
    struct wlr_xcursor_manager *cursor_manager;
    /// The cursor shown from the desktop's theme, or NULL while an app draws
    /// its own. Drawn again when the theme changes.
    const char *cursor_name;
    struct wl_global *appmenu_global;
    struct wl_global *dock_global;
    struct wl_global *status_item_global;
    struct wl_listener status_item_focus_change;
    /// Where the pointer last pressed, in the layout: the screen whose menu
    /// bar a status item was clicked on.
    double status_item_press_x, status_item_press_y;
    /// Each space's windows and fullscreen windows, in the windows and
    /// fullscreen layers; only the current space's are shown.
    struct wlr_scene_tree *space_windows[CWL_SPACE_COUNT];
    struct wlr_scene_tree *space_fullscreen[CWL_SPACE_COUNT];
    int current_space;
    /// A slide from one space to another.
    struct wl_event_source *slide_timer;
    int slide_from, slide_width;
    int64_t slide_start;
    /// Exposé: the windows drawn smaller to pick one, while it lasts, and
    /// moving in or out.
    bool expose, expose_leaving;
    int64_t expose_start;
    struct wl_event_source *expose_timer;
    struct wl_list previews;  // struct cwl_preview.link
    struct wl_list minimize_targets;  // struct cwl_minimize_target.link
    /// The dock managers bound, by their resources' links.
    struct wl_list dock_managers;
    struct wl_list dock_apps;  // struct cwl_dock_app.link
    struct wlr_foreign_toplevel_manager_v1 *foreign_toplevels;

    // An interactive move or resize.
    enum cwl_cursor_mode cursor_mode;
    CWLToplevel *grabbed;
    double grab_x, grab_y;
    /// Where the window being moved would go, or NULL.
    struct wlr_scene_rect *drop_area;
    /// Whether the pointer is in the corner that's told of.
    bool in_hot_corner;
    struct wlr_box grab_box;
    uint32_t resize_edges;
    /// The window whose title bar the left button went down on, until it
    /// comes up.
    CWLToplevel *title_bar_pressed;
    /// The window whose title bar the pointer is over.
    CWLToplevel *title_bar_hovered;
    // A finger on a touchscreen, working as the left button.
    bool touch_pressed;
    int32_t touch_id;
    /// Whether windows have shadows: the desktop's effects setting.
    bool effects;

    /// Whether what's behind the dock and the like is blurred, with effects
    /// on. Only a compositor built on SceneFX can.
    bool blurs;

    /// Whether the dock hides itself, and so keeps no room.
    bool dock_hides;
    /// What's fading in and out (fade.c).
    struct wl_list fades;
    /// The images windows' shadows and lines are cut from, by what they
    /// show (shadow.c), and the pixels they have to a point.
    struct wlr_buffer *frame_images[32];
    int frame_image_scale;
    /// The color of the line around frames, premultiplied by nothing:
    /// its last part is how opaque it is, and zero is no line.
    float frame_line[4];
    /// The window that's activated, which has the keyboard unless a layer
    /// surface took it.
    CWLToplevel *focused_toplevel;
    /// A layer surface on the top or overlay layer that took the keyboard
    /// for as long as it's mapped, such as a dialog or a lock screen.
    struct wlr_layer_surface_v1 *exclusive_layer;

    CWLBox usable_area;
    /// Every output's usable area as Swift was last told of them, hashed.
    uint32_t usable_areas_hash;
    const char *socket;

    struct wl_listener new_output;
    struct wl_listener new_input;
    struct wl_listener new_toplevel;
    struct wl_listener new_popup;
    struct wl_listener new_layer_surface;
    struct wl_listener cursor_motion;
    struct wl_listener cursor_motion_absolute;
    struct wl_listener cursor_button;
    struct wl_listener cursor_axis;
    struct wl_listener cursor_frame;
    struct wl_listener touch_down;
    struct wl_listener touch_motion;
    struct wl_listener touch_up;
    struct wl_listener touch_cancel;
    struct wl_listener request_cursor;
    struct wl_listener request_set_selection;
    struct wl_listener request_set_primary_selection;
    struct wl_listener request_set_cursor_shape;
    struct wl_listener new_decoration;
    struct wl_listener new_virtual_pointer;
    struct wl_listener request_activate;
    /// Written from any thread to have the event loop call `woken`.
    int wake_fd;
    struct wl_event_source *wake_source;
    /// Waiting to give the keyboard back to the focused window, once a
    /// layer surface's menu has closed. See `cwl_server_return_keyboard_later`.
    struct wl_event_source *keyboard_return;

    /// Whether `cwl_protocols_init` added its listeners.
    bool protocols_ready;
};

/// What a screen is used for, which says which of the server's lists it's in.
enum cwl_screen_role {
    /// It isn't in any yet.
    CWL_SCREEN_NEW,
    CWL_SCREEN_SHOWN,
    CWL_SCREEN_MIRROR,
    CWL_SCREEN_OFF,
};

struct cwl_output {
    struct wl_list link;
    CWLServer *server;
    struct wlr_output *wlr_output;
    enum cwl_screen_role role;
    struct wl_list layer_surfaces; // struct cwl_layer_surface.link
    /// The output's box less the exclusive zones of its layer surfaces.
    struct wlr_box usable_area;
    /// Where it was when the screens began to be arranged, or an empty box
    /// when no windows were on it.
    struct wlr_box box_before;
    /// Black over the screen while the session is locked.
    struct wlr_scene_rect *lock_backdrop;
    /// The screen it shows the same as, while it's among the mirrors.
    struct cwl_output *mirrored;
    /// What it showed when it was turned off: nothing is kept of it then.
    CWLScreenMode mode_before;
    /// Whether the next picture has to come with its tint.
    bool needs_tint;
    struct wl_listener frame;
    struct wl_listener request_state;
    struct wl_listener destroy;
};

struct CWLToplevel {
    enum cwl_node_kind kind;
    struct wl_list link;
    CWLServer *server;
    /// The window's xdg-shell toplevel, or NULL for an X11 window.
    struct wlr_xdg_toplevel *xdg_toplevel;
    /// The app_id the shell knows an xdg-shell window by, or NULL when
    /// that's the window's own.
    char *app_id;
    /// The window's X11 window, or NULL for an xdg-shell one.
    struct wlr_xwayland_surface *xwayland_surface;
    /// The X11 window's surface in the scene, while it has one.
    struct wlr_scene_tree *x_surface_tree;
    /// Whether an X11 window is maximized: xdg-shell keeps its own.
    bool maximized;
    struct wl_listener associate;
    struct wl_listener dissociate;
    struct wl_listener request_configure;
    struct wl_listener request_activate;
    struct wl_listener set_decorations;
    /// The window's frame: its title bar, if the compositor draws one, and
    /// its content.
    struct wlr_scene_tree *scene_tree;
    /// The xdg surface and its subsurfaces and popups, below the title bar.
    struct wlr_scene_tree *content_tree;
    /// The window's shadow, below the rest of its frame, and its nine pieces
    /// once it's been shown.
    struct wlr_scene_tree *shadow;
    struct wlr_scene_buffer *shadow_pieces[9];
    /// The image the pieces are cut from.
    struct wlr_buffer *shadow_image;
    /// Whether the frame's corners are rounded (corners.c), which the
    /// shadow and the line follow.
    bool rounds_top, rounds_bottom;
    /// The minimize animation running, if any.
    struct cwl_animation *animation;
    /// The window during Exposé, if it's in it.
    struct cwl_preview *preview;
    /// The space the window is on, and whether it's fullscreen there.
    int space;
    bool fullscreen;
    /// The title bar the compositor draws, or NULL.
    struct wlr_scene_buffer *title_bar;
    /// What it shows, held: the scene lets go of it once it has drawn it,
    /// and pictures of the window and its fading away have it too.
    struct wlr_buffer *title_bar_buffer;
    int title_bar_height;
    /// The content's size at the last commit, to tell when it changes.
    int content_width, content_height;
    bool mapped;
    struct wl_listener map;
    struct wl_listener unmap;
    struct wl_listener commit;
    struct wl_listener destroy;
    struct wl_listener set_title;
    struct wl_listener set_app_id;
    /// The window's xdg-decoration object, if it asked for one.
    struct cwl_decoration *decoration;
    struct wl_listener request_move;
    struct wl_listener request_resize;
    struct wl_listener request_maximize;
    struct wl_listener request_fullscreen;
    struct wl_listener request_minimize;

    /// The window in the window list (wlr-foreign-toplevel-management),
    /// while it's mapped.
    struct wlr_foreign_toplevel_handle_v1 *handle;
    struct wl_listener handle_request_activate;
    struct wl_listener handle_request_close;
    struct wl_listener handle_request_maximize;
    struct wl_listener handle_request_minimize;
    struct wl_listener handle_request_fullscreen;
};

struct cwl_popup {
    CWLServer *server;
    struct wlr_xdg_popup *xdg_popup;
    struct wl_listener commit;
    struct wl_listener reposition;
    struct wl_listener destroy;
};

struct cwl_layer_surface {
    enum cwl_node_kind kind;
    struct wl_list link;
    CWLServer *server;
    struct cwl_output *output;
    /// Whether it was for no screen in particular, and so goes where the
    /// shell does.
    bool follows_primary;
    struct wlr_layer_surface_v1 *layer_surface;
    struct wlr_scene_layer_surface_v1 *scene;
#ifdef CACAO_SCENEFX
    /// The blur behind it, in its tree, once it has had one.
    struct wlr_scene_blur *blur;
#endif
    struct wl_listener map;
    struct wl_listener unmap;
    struct wl_listener commit;
    struct wl_listener new_popup;
    struct wl_listener destroy;
};

struct cwl_keyboard {
    struct wl_list link;
    CWLServer *server;
    struct wlr_keyboard *wlr_keyboard;
    struct wl_listener modifiers;
    struct wl_listener key;
    struct wl_listener destroy;
};

struct cwl_decoration {
    CWLServer *server;
    struct wlr_xdg_toplevel_decoration_v1 *decoration;
    struct wl_listener request_mode;
    struct wl_listener destroy;
};

struct cwl_appmenu {
    struct wl_list link;
    CWLServer *server;
    struct wl_resource *resource;
    struct wlr_surface *surface;
    char *service;
    char *path;
    struct wl_listener surface_destroy;
};

/// A window an app made its status item's, through the status item
/// protocol: placed under the item's rectangle in the menu bar.
struct cwl_status_window {
    struct wl_list link;
    CWLServer *server;
    struct wl_resource *resource;
    struct wlr_surface *surface;
    struct wlr_box anchor;
    struct wl_listener surface_destroy;
};

// MARK: toplevel.c

void cwl_handle_new_toplevel(struct wl_listener *listener, void *data);
void cwl_handle_new_popup(struct wl_listener *listener, void *data);

/// Shows a popup in its parent's scene tree.
void cwl_popup_create(CWLServer *server, struct wlr_xdg_popup *xdg_popup, struct wlr_scene_tree *parent_tree);

// MARK: titlebar.c

/// A buffer of premultiplied RGBA pixels, copied, for the scene to show.
struct wlr_buffer *cwl_pixel_buffer_create(const void *pixels, int32_t width, int32_t height, int32_t bytes_per_row);

/// Where the window's visible content starts in its frame: below the title
/// bar, if it has one.
void cwl_toplevel_content_offset(CWLToplevel *toplevel, int *x, int *y);

/// Lets go of the title bar's picture.
void cwl_toplevel_drop_title_bar_buffer(CWLToplevel *toplevel);

// MARK: fade.c

/// Has what a tree shows fade in, with effects on.
void cwl_fade_in(CWLServer *server, struct wlr_scene_tree *tree);

/// A surface of the tree drew, which put back how opaque it is.
void cwl_fade_committed(CWLServer *server, struct wlr_scene_tree *tree);

/// Ends a tree's fade at once, with all of it shown.
void cwl_fade_finish(CWLServer *server, struct wlr_scene_tree *tree);

/// Leaves a copy of a window that's just been unmapped, which fades away.
void cwl_toplevel_fade_out(CWLToplevel *toplevel);

/// The same for one of the shell's surfaces.
void cwl_layer_surface_fade_out(struct cwl_layer_surface *surface);

/// Whether a surface of the shell's comes and goes with a fade.
bool cwl_layer_surface_fades(struct cwl_layer_surface *surface);

// MARK: snapshot.c

/// What a node had before a window was drawn smaller or fainter.
struct cwl_node_snapshot {
    struct wlr_scene_node *node;
    int x, y;
    /// For buffers: the size they're drawn at, and their opacity.
    int width, height;
    float opacity;
};

/// A window's tree as it was, to draw it smaller somewhere else and put it
/// back.
struct cwl_snapshot {
    struct wlr_scene_tree *root;
    int root_x, root_y;
    /// The frame, title bar included, in the tree's coordinates.
    struct wlr_box frame;
    struct cwl_node_snapshot *nodes;
    size_t count, capacity;
};

/// Keeps what every node of the window's tree has. False for a window with
/// no frame yet.
bool cwl_snapshot_take(struct cwl_snapshot *snapshot, CWLToplevel *toplevel);

/// The same for any tree, with its frame in the tree's coordinates.
bool cwl_snapshot_take_tree(struct cwl_snapshot *snapshot, struct wlr_scene_tree *tree, const struct wlr_box *frame);

/// The frame where it was, in the layout's coordinates.
struct wlr_box cwl_snapshot_frame_box(struct cwl_snapshot *snapshot);

/// Draws the window with its frame fitted into a box in the layout, no
/// larger than it is, at an opacity.
void cwl_snapshot_draw(struct cwl_snapshot *snapshot, struct wlr_box box, float opacity);

/// Puts every node back as it was.
void cwl_snapshot_restore(struct cwl_snapshot *snapshot);

void cwl_snapshot_finish(struct cwl_snapshot *snapshot);

/// The monotonic clock, in milliseconds, for animations.
int64_t cwl_now_ms(void);

/// Eases in and out, from 0 to 1.
double cwl_ease(double t);

/// A box between two others.
struct wlr_box cwl_box_mix(struct wlr_box from, struct wlr_box to, double t);

// MARK: animation.c

/// Shrinks the window into its minimize target, or grows it back out, when
/// effects are on. Returns false when there's no animation: the caller
/// hides or shows the window itself. Ends any animation already running.
bool cwl_toplevel_animate_minimize(CWLToplevel *toplevel, bool minimizing);

/// Ends a running animation where it was going.
void cwl_toplevel_finish_animation(CWLToplevel *toplevel);

/// Keeps a running animation's scale after the window commits.
void cwl_toplevel_animation_committed(CWLToplevel *toplevel);

/// Puts the window's nodes back as they were while an animation runs, to
/// read them. `cwl_toplevel_animation_committed` scales them again.
void cwl_toplevel_animation_pause(CWLToplevel *toplevel);

/// Drops a running animation without putting anything back, as when the
/// window is destroyed.
void cwl_toplevel_cancel_animation(CWLToplevel *toplevel);

// MARK: expose.c

/// Keeps Exposé's scale after the window commits.
void cwl_toplevel_preview_committed(CWLToplevel *toplevel);

/// Takes the window out of Exposé, as when it goes: put back as it was
/// unless it's being destroyed.
void cwl_toplevel_drop_preview(CWLToplevel *toplevel, bool restore);

/// The window in Exposé at a point in the layout.
CWLToplevel *cwl_expose_toplevel_at(CWLServer *server, double lx, double ly);

/// Ends Exposé at once, as the server goes.
void cwl_expose_finish(CWLServer *server);

// MARK: spaces.c

/// Makes each space's trees, with the first space shown.
bool cwl_spaces_init(CWLServer *server);

/// Stops a slide, as the server goes.
void cwl_spaces_finish(CWLServer *server);

/// The tree a window's frame belongs in: its space's windows, or its
/// space's fullscreen windows.
struct wlr_scene_tree *cwl_toplevel_parent_tree(CWLToplevel *toplevel);

// MARK: shadow.c

/// Adds the window's shadow tree, below the rest of its frame.
void cwl_toplevel_create_shadow(CWLToplevel *toplevel);

/// Shows the shadow and the line around the window's frame, or hides them,
/// with its corners rounded first.
void cwl_toplevel_update_shadow(CWLToplevel *toplevel);

/// Deepens the shadow of a window that came to the front, or lightens it.
void cwl_toplevel_focus_changed(CWLToplevel *toplevel);

/// Forgets the images, which are drawn again as windows need them.
void cwl_server_drop_frame_images(CWLServer *server);

// MARK: corners.c

/// The radius of a window's corners, in layout pixels: Cacao's own for a
/// window.
#define CWL_CORNER_RADIUS 10

/// Rounds the window's corners, or squares them: rounded with effects on,
/// unless it fills the screen. Without SceneFX, nothing.
void cwl_toplevel_update_corners(CWLToplevel *toplevel);

// MARK: software.c

#ifdef CACAO_SCENEFX
/// Whether the backend's OpenGL ES is drawn by the processor, which is too
/// slow at the effects.
bool cwl_backend_draws_in_software(struct wlr_backend *backend);
#endif

// MARK: blur.c

/// How strong the blur is, once there's a scene.
void cwl_server_init_blur(CWLServer *server);

/// Blurs what's behind the dock or the menu bar, with effects on, or stops.
/// Other surfaces, and a compositor without SceneFX, nothing.
void cwl_layer_surface_update_blur(struct cwl_layer_surface *surface);

/// The same for every layer surface, as after the effects setting changes.
void cwl_server_update_blur(CWLServer *server);

/// Places the title bar and the content in the window's frame.
void cwl_toplevel_layout_frame(CWLToplevel *toplevel);

/// Tells Swift the title bar needs drawing again, or taking away.
void cwl_toplevel_title_bar_changed(CWLToplevel *toplevel);

/// The window whose title bar is at a point in the layout, and the point
/// in the title bar's coordinates.
CWLToplevel *cwl_title_bar_at(CWLServer *server, double lx, double ly, double *x, double *y);

/// The window that draws no edges of its own (it has the compositor's
/// title bar) whose resize border is at a point in the layout, and the
/// edges the point is beyond.
CWLToplevel *cwl_frame_border_at(CWLServer *server, double lx, double ly, uint32_t *edges);

/// Tells Swift which title bar the pointer is over and where, and which one
/// it left.
void cwl_title_bar_update_hover(CWLServer *server);

/// Tells Swift the left button went down or up on a window's title bar.
void cwl_title_bar_notify_button(CWLServer *server, CWLToplevel *toplevel, bool pressed);

/// Tells clients which input devices the seat has.
void cwl_server_update_capabilities(CWLServer *server);

/// Gives the keyboard to a surface, with the keys held down.
void cwl_server_keyboard_enter(CWLServer *server, struct wlr_surface *surface);

// MARK: layer.c

/// Gives the keyboard to the topmost layer surface that asks for it alone,
/// or, when none does any longer, back to the focused window.
void cwl_server_update_layer_focus(CWLServer *server);

/// Gives the keyboard back to the focused window soon, if a layer surface
/// that took it when clicked, such as the menu bar, still has it and has no
/// menu open by then. Called as a layer surface's popup goes.
void cwl_server_return_keyboard_later(CWLServer *server);

/// Ends an interactive move or resize, as when its window goes.
void cwl_server_end_grab(CWLServer *server);

/// Shows a cursor from the desktop's theme. The name must outlive the
/// server, as the names of cursor shapes and of resize edges do.
void cwl_server_set_cursor_name(CWLServer *server, const char *name);

/// Tells the window list which window is active.
void cwl_toplevel_handle_set_activated(CWLToplevel *toplevel, bool activated);

/// The window a surface belongs to, or NULL.
CWLToplevel *cwl_toplevel_from_surface(CWLServer *server, struct wlr_surface *surface);

// MARK: layer.c

void cwl_handle_new_layer_surface(struct wl_listener *listener, void *data);

/// Configures every layer surface on an output and recomputes the usable
/// area. Exclusive zones are applied from the overlay layer down.
void cwl_output_arrange_layers(struct cwl_output *output);

/// Moves the layer surfaces that are for no screen in particular to the
/// first screen, from an output and, with NULL, from every other.
void cwl_layers_follow_primary(CWLServer *server, struct cwl_output *from);

/// Closes the layer surfaces on an output that is going away.
void cwl_output_close_layer_surfaces(struct cwl_output *output);

// MARK: appmenu.c

bool cwl_appmenu_init(CWLServer *server);

/// The appmenu object for a surface, or NULL.
struct cwl_appmenu *cwl_appmenu_for_surface(CWLServer *server, struct wlr_surface *surface);

// MARK: status_item.c

bool cwl_status_item_init(CWLServer *server);

/// The status item window a surface is, or NULL.
static inline struct cwl_status_window *cwl_status_window_for_surface(CWLServer *server, struct wlr_surface *surface) {
    struct cwl_status_window *window;
    wl_list_for_each(window, &server->status_windows, link) {
        if (window->surface == surface) {
            return window;
        }
    }
    return NULL;
}

/// Tells status items' windows the user went somewhere else: every one but
/// `keep`'s, which may be NULL.
void cwl_status_windows_dismiss(CWLServer *server, CWLToplevel *keep);

/// Puts the window in the window list, or takes it out: a status item's
/// window isn't listed.
void cwl_toplevel_update_handle(CWLToplevel *toplevel);

// MARK: protocols.c

bool cwl_protocols_init(CWLServer *server);
void cwl_protocols_finish(CWLServer *server);

/// Sends a window its decoration mode, once it can be sent.
void cwl_decoration_apply(struct cwl_decoration *decoration);

// MARK: capture.c

/// The size of a picture of the window's frame that fits in a size, no
/// larger than the frame is. False for a window with no frame.
bool cwl_toplevel_capture_size(CWLToplevel *toplevel, int max_width, int max_height, int *width, int *height);

/// Draws the window's frame, its title bar and content without its shadow,
/// scaled into pixels: ARGB8888 with premultiplied alpha, `stride` bytes a
/// row. The window can be hidden, as a minimized one is.
bool cwl_toplevel_capture(CWLToplevel *toplevel, uint8_t *pixels, int width, int height, size_t stride);

// MARK: dock.c

bool cwl_dock_init(CWLServer *server);

/// The minimize target the dock set for an app, in the layout's
/// coordinates.
bool cwl_dock_minimize_target(CWLServer *server, const char *app_id, struct wlr_box *box);

/// Frees the minimize targets.
void cwl_dock_finish(CWLServer *server);

/// A window was shown, or named its app: its client is counted as that
/// app's until it disconnects, and the dock told.
void cwl_dock_toplevel_seen(CWLToplevel *toplevel);

// MARK: server.c

// MARK: toplevel.c, for either kind of window

/// The window's surface, or NULL for an X11 window that has none yet.
struct wlr_surface *cwl_toplevel_surface(CWLToplevel *toplevel);

/// The window's content in its surface's coordinates: xdg-shell's window
/// geometry, or the whole of an X11 window.
void cwl_toplevel_content_box(CWLToplevel *toplevel, struct wlr_box *box);

/// Asks the window to make its content a size. Zero lets it choose.
void cwl_toplevel_configure_content(CWLToplevel *toplevel, int width, int height);

void cwl_toplevel_set_activated(CWLToplevel *toplevel, bool activated);
void cwl_toplevel_set_resizing(CWLToplevel *toplevel, bool resizing);

/// Whether the window is maximized or fullscreen.
bool cwl_toplevel_fills_screen(CWLToplevel *toplevel);

/// The window's frame moved. An X11 window is told where it is, which it
/// places its menus by.
void cwl_toplevel_moved(CWLToplevel *toplevel);

/// What every window does as it's mapped, unmapped, drawn again, renamed
/// and destroyed, whichever shell it's from.
void cwl_toplevel_did_map(CWLToplevel *toplevel);
void cwl_toplevel_did_unmap(CWLToplevel *toplevel);
void cwl_toplevel_did_commit(CWLToplevel *toplevel);
void cwl_toplevel_details_changed(CWLToplevel *toplevel);
void cwl_toplevel_will_destroy(CWLToplevel *toplevel);

// MARK: screens.c

/// The transform that has a screen the right way up as it's mounted.
enum wl_output_transform cwl_panel_transform(struct wlr_output *output);

/// Takes an output out of the screens as it's destroyed. Another is turned
/// on when it was the last, and what's the shell's goes to the first.
void cwl_screens_remove(struct cwl_output *output);

/// Adds an output to those windows are on, at a place among them or, with
/// NULL, to the right of the rest.
void cwl_screens_show(struct cwl_output *output, const struct wlr_box *at);

/// Shows the next picture, with the output's tint if it needs it.
void cwl_screens_draw(struct cwl_output *output, struct wlr_scene_output *scene_output);

/// Serves the screens' arrangement to apps, and takes theirs.
bool cwl_screens_init(CWLServer *server);
void cwl_screens_finish(CWLServer *server);

/// Tells Swift the screens changed: arranged by an app, or one came or
/// went.
void cwl_screens_changed(CWLServer *server, bool arranged);

// MARK: idle.c

/// Makes the idle-notify and idle-inhibit globals.
bool cwl_idle_init(CWLServer *server);
void cwl_idle_finish(CWLServer *server);

/// Someone pressed a key, or moved or pressed the pointer.
void cwl_idle_activity(CWLServer *server);

// MARK: lock.c

/// Makes the session lock global.
bool cwl_lock_init(CWLServer *server);
void cwl_lock_finish(CWLServer *server);

/// Covers each screen, where it is now, and sizes the lock screen's
/// surfaces to them.
void cwl_lock_arrange(CWLServer *server);
void cwl_lock_output_destroyed(struct cwl_output *output);

/// Whether a surface is the lock screen's, or under one of its.
bool cwl_lock_surface_is_locks(CWLServer *server, struct wlr_surface *surface);

/// Gives the keyboard to the lock screen's surface, when pressed.
void cwl_lock_focus(CWLServer *server, struct wlr_surface *surface);

// MARK: text_input.c

struct wlr_input_method_keyboard_grab_v2;

/// Makes the text-input, input-method and virtual-keyboard globals.
bool cwl_text_input_init(CWLServer *server);
void cwl_text_input_finish(CWLServer *server);

/// The input method's hold on the keyboard, when a keyboard's keys are to
/// go to it and not to the app: NULL with no input method, with one that
/// leaves the keyboard alone, and for the input method's own keys.
struct wlr_input_method_keyboard_grab_v2 *cwl_text_input_keyboard_grab(CWLServer *server, struct wlr_keyboard *keyboard);

// MARK: xwayland.c

/// Starts listening for X11 apps. Without wlroots' support, or without an
/// X server to run, there are none, which is no failure.
void cwl_xwayland_init(CWLServer *server);
void cwl_xwayland_finish(CWLServer *server);

/// An X11 window's part of the above.
void cwl_x_toplevel_configure(CWLToplevel *toplevel, int width, int height);

// MARK: server.c

/// Takes a keyboard, real or virtual, as one of the seat's.
void cwl_server_add_keyboard(CWLServer *server, struct wlr_input_device *device);

/// Sets a mouse, touchpad or pointing stick by the settings, now and as
/// they change.
void cwl_pointers_add(CWLServer *server, struct wlr_input_device *device);

/// Recomputes the usable area and tells Swift if it changed.
void cwl_server_update_usable_area(CWLServer *server);

#endif
#endif
