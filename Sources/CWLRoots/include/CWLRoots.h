//
//  CWLRoots.h
//  swift-linux-shell
//
//  A thin C shim over wlroots for CacaoWindowServer. The shim owns the
//  Wayland display, the backend, the scene graph, input and the protocol
//  handlers. It makes no policy decisions: it reports windows and input to
//  Swift through callbacks, and Swift decides focus, stacking and placement.
//
//  This header includes no wlroots or Wayland headers, so Swift never has
//  to import them. Every type here is opaque.
//
//  Linux only; elsewhere the functions do nothing and create returns NULL.
//

#ifndef C_WLROOTS_H
#define C_WLROOTS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct CWLServer CWLServer;
typedef struct CWLToplevel CWLToplevel;

/// A rectangle in layout coordinates.
typedef struct CWLBox {
    int32_t x;
    int32_t y;
    int32_t width;
    int32_t height;
} CWLBox;

/// A screen as it's arranged.
typedef struct CWLScreen {
    /// The connector's name, such as `eDP-1`, which stays the same from
    /// one session to the next. Valid until the screens change.
    const char *name;
    /// Its maker and model, each NULL when it doesn't say. Valid until the
    /// screens change.
    const char *make;
    const char *model;
    /// Where it is among the screens, and its size there, in layout
    /// coordinates.
    CWLBox box;
    float scale;
    /// How it's turned: a `wl_output_transform`, from 0 to 7.
    int32_t transform;
    /// The transform that has it the right way up, for a panel mounted
    /// sideways or upside down in its case: otherwise 0.
    int32_t panel_transform;
    /// Its size in pixels and in millimeters, before it's turned. The
    /// millimeters are 0 when it doesn't say.
    int32_t pixel_width;
    int32_t pixel_height;
    int32_t physical_width;
    int32_t physical_height;
    /// How often it shows a picture, in thousandths of a hertz, or 0 when
    /// it doesn't say.
    int32_t refresh;
    /// Whether it's turned on: one that isn't has an empty box.
    bool on;
    /// The connector's name of the screen it shows the same as, or NULL.
    /// Valid until the screens change.
    const char *mirrored;
    /// Whether its refresh rate can vary, and whether it does.
    bool has_variable_refresh;
    bool variable_refresh;
    /// Whether `cwl_server_set_tint` has an effect on it.
    bool can_be_tinted;
} CWLScreen;

/// What a screen can show: its size in pixels, and how often it shows a
/// picture, in thousandths of a hertz.
typedef struct CWLScreenMode {
    int32_t width;
    int32_t height;
    int32_t refresh;
    bool preferred;
} CWLScreenMode;

/// How a screen is to be.
typedef struct CWLScreenPlacement {
    const char *name;
    /// Its top left corner among the screens, in layout coordinates.
    int32_t x;
    int32_t y;
    /// 0 to leave it as it is.
    float scale;
    /// A `wl_output_transform`, from 0 to 7.
    int32_t transform;
    /// One of its modes, or a width of 0 to leave it as it is.
    CWLScreenMode mode;
    bool on;
    /// The screen it shows the same as, or NULL for one of its own.
    const char *mirrored;
    bool variable_refresh;
} CWLScreenPlacement;

/// The kinds of pointing device the settings tell apart.
typedef enum CWLPointerKind {
    CWLPointerKindMouse = 0,
    CWLPointerKindTouchpad = 1,
    CWLPointerKindPointingStick = 2,
} CWLPointerKind;

/// Whether the pointer goes further the faster a device moves.
typedef enum CWLAcceleration {
    CWLAccelerationAutomatic = 0,
    CWLAccelerationOff = 1,
    CWLAccelerationOn = 2,
} CWLAcceleration;

/// When a device works.
typedef enum CWLPointerUse {
    CWLPointerUseAlways = 0,
    CWLPointerUseNever = 1,
    CWLPointerUseWithoutMouse = 2,
} CWLPointerUse;

/// What scrolls on a touchpad.
typedef enum CWLScrollMethod {
    CWLScrollMethodNone = 0,
    CWLScrollMethodTwoFingers = 1,
    CWLScrollMethodEdge = 2,
} CWLScrollMethod;

/// What's a secondary click on a touchpad that's pressed.
typedef enum CWLClickMethod {
    CWLClickMethodAutomatic = 0,
    CWLClickMethodNone = 1,
    CWLClickMethodAreas = 2,
    CWLClickMethodFingers = 3,
} CWLClickMethod;

/// How the devices of a kind work. Those after `left_handed` are for
/// touchpads only.
typedef struct CWLPointerSettings {
    CWLPointerUse use;
    /// From -1 to 1, 0 being the device's own.
    double speed;
    CWLAcceleration acceleration;
    bool natural_scroll;
    bool left_handed;
    bool tap_to_click;
    bool disable_while_typing;
    CWLScrollMethod scroll_method;
    CWLClickMethod click_method;
} CWLPointerSettings;

/// Edges of a window being resized; the values are wlroots' and
/// xdg-shell's.
typedef enum CWLEdges {
    CWLEdgeNone = 0,
    CWLEdgeTop = 1 << 0,
    CWLEdgeBottom = 1 << 1,
    CWLEdgeLeft = 1 << 2,
    CWLEdgeRight = 1 << 3
} CWLEdges;

/// Modifier keys held with a shortcut, as wlroots numbers them.
typedef enum CWLModifiers {
    CWLModifierShift = 1 << 0,
    CWLModifierCapsLock = 1 << 1,
    CWLModifierControl = 1 << 2,
    CWLModifierAlt = 1 << 3,
    CWLModifierLogo = 1 << 6
} CWLModifiers;

/// What the dock asked Exposé to show.
typedef enum CWLExposeMode {
    CWLExposeModeAllWindows = 0,
    CWLExposeModeAppWindows = 1,
    CWLExposeModeDesktop = 2
} CWLExposeMode;

/// How far a window's move by the pointer is.
typedef enum CWLDragPhase {
    CWLDragPhaseMoved = 0,
    CWLDragPhaseDropped = 1,
    CWLDragPhaseCancelled = 2,
} CWLDragPhase;

/// What the shim reports to Swift. Every callback runs on the thread that
/// called `cwl_server_run`, and any may be NULL.
typedef struct CWLServerCallbacks {
    void *context;

    /// A window was mapped and can be placed and focused.
    void (*toplevel_mapped)(void *context, CWLToplevel *toplevel);
    /// A window was unmapped. It may be mapped again.
    void (*toplevel_unmapped)(void *context, CWLToplevel *toplevel);
    /// A window is about to be freed. The pointer is invalid afterwards.
    void (*toplevel_destroyed)(void *context, CWLToplevel *toplevel);
    /// A window's title or app_id changed.
    void (*toplevel_changed)(void *context, CWLToplevel *toplevel);
    /// A window set or cleared its dbusmenu address through the appmenu
    /// protocol.
    void (*toplevel_appmenu_changed)(void *context, CWLToplevel *toplevel);
    /// A window became a status item's, through the status item protocol,
    /// or stopped being one, or its item moved. See
    /// `cwl_toplevel_status_item_anchor`.
    void (*toplevel_status_item_changed)(void *context, CWLToplevel *toplevel);
    /// A pointer button was pressed over a window.
    void (*toplevel_clicked)(void *context, CWLToplevel *toplevel);
    /// The area left for windows changed, because an output or a layer
    /// surface with an exclusive zone came or went.
    void (*usable_area_changed)(void *context, CWLBox area);
    /// The screens changed. Either an app arranged them, which is worth
    /// keeping, or one came or went, and an arrangement kept for the ones
    /// there are now can be put back.
    void (*screens_changed)(void *context, bool arranged);
    /// The scale for a screen that was just found, which isn't in the
    /// layout yet.
    float (*new_screen_scale)(void *context, CWLScreen screen);
    /// The lock screen went away without unlocking, a second ago, and the
    /// session is still locked with none: another should be started, as
    /// nothing else can be reached.
    void (*lock_screen_gone)(void *context);
    /// No one has pressed a key or moved the pointer for the time set
    /// with `cwl_server_set_idle_timeout`, and no app holds idleness off.
    /// Told once, until someone is back, and again after
    /// `cwl_server_wait_idle`.
    void (*idle)(void *context);
    /// Someone is back, after `idle`.
    void (*idle_ended)(void *context);
    /// The pointer moved a window, or the button holding it was let go, or
    /// the move ended without that, as when the window closed. The point is
    /// where the pointer is, in the layout.
    void (*toplevel_dragged)(void *context, CWLToplevel *toplevel, double x, double y, CWLDragPhase phase);
    /// The pointer came into the top left corner of the first screen, with
    /// no button down.
    void (*hot_corner)(void *context);
    /// The dock asked for Exposé. `app_id` is NULL unless the mode is
    /// CWLExposeModeAppWindows.
    void (*expose_requested)(void *context, CWLExposeMode mode, const char *app_id);

    // Requests a window, the dock or another app makes. Each is the
    // policy's to grant: nothing happens until Swift acts on it.

    /// The window asked to be moved with the pointer, as from its title bar.
    void (*toplevel_requested_move)(void *context, CWLToplevel *toplevel);
    /// The window asked to be resized with the pointer from some edges.
    void (*toplevel_requested_resize)(void *context, CWLToplevel *toplevel, CWLEdges edges);
    /// The window, or the dock, asked to be maximized or restored.
    void (*toplevel_requested_maximize)(void *context, CWLToplevel *toplevel, bool maximized);
    /// The window, or the dock, asked to be full screen or not.
    void (*toplevel_requested_fullscreen)(void *context, CWLToplevel *toplevel, bool fullscreen);
    /// The window, or the dock, asked to be minimized or restored.
    void (*toplevel_requested_minimize)(void *context, CWLToplevel *toplevel, bool minimized);
    /// The dock, or another app through xdg-activation, asked for the
    /// window to come forward and take focus.
    void (*toplevel_requested_activation)(void *context, CWLToplevel *toplevel);
    /// A key was pressed with Control, Alt or Super held, or a function key
    /// or one of the keyboard's keys for the computer, such as the volume
    /// keys, with or without: for the shell's own shortcuts.
    /// `keysym` is the XKB keysym, in lowercase. Return true to take the
    /// key; false sends it to the focused window. Switching VTs never gets
    /// here.
    bool (*key_shortcut)(void *context, CWLModifiers modifiers, uint32_t keysym);
    /// The modifiers held on a keyboard changed, as when Command is let go.
    void (*modifiers_changed)(void *context, CWLModifiers modifiers);
    /// The desktop entry's ID for a Wayland window of a process, when the
    /// app_id it gives itself isn't the one to go by. Return a string from
    /// malloc, which is freed here, or NULL to keep the window's own.
    char *(*app_id_for_window)(void *context, int32_t process, const char *app_id);
    /// A window's title bar needs drawing: it came to want one, or stopped,
    /// or its content changed size. See `cwl_toplevel_wants_title_bar`.
    void (*toplevel_title_bar_changed)(void *context, CWLToplevel *toplevel);
    /// The left button went down or up on a window's title bar, at a point
    /// in the title bar's coordinates. Up comes wherever the pointer is,
    /// for the press that went down on it.
    void (*toplevel_title_bar_button)(void *context, CWLToplevel *toplevel, double x, double y, bool pressed);
    /// The pointer moved over a window's title bar, at a point in the title
    /// bar's coordinates, or left it.
    void (*toplevel_title_bar_hover)(void *context, CWLToplevel *toplevel, double x, double y, bool inside);
    /// `cwl_server_wake` was called, from any thread.
    void (*woken)(void *context);
    /// During Exposé, a window was clicked, or the desktop (NULL).
    void (*expose_window_chosen)(void *context, CWLToplevel *toplevel);
    /// During Exposé, a key was pressed that no shortcut took: its XKB
    /// keysym.
    void (*expose_key)(void *context, uint32_t keysym);
    /// The first pointing device of a kind came, or the last went. `kinds`
    /// has the bit `1 << CWLPointerKind` for each kind connected.
    void (*pointer_kinds_changed)(void *context, uint32_t kinds);
    /// A keyboard changed which of the keymap's layouts is typed in, as an
    /// XKB option's keys do. Not called for `cwl_server_set_keyboard_layout`
    /// or for a new keymap, which starts at its first layout.
    void (*keyboard_layout_changed)(void *context, uint32_t index);
} CWLServerCallbacks;

/// The version of wlroots the shim was built against.
const char *cwl_wlroots_version(void);

/// Whether the shim was built on SceneFX, whose renderer draws the rounded
/// corners and the blur and needs OpenGL ES.
bool cwl_has_effects_renderer(void);

/// Creates the display, backend, renderer and protocol globals. The backend
/// is chosen by wlroots: DRM on a VT, or nested in an existing Wayland or X11
/// session. Returns NULL if any of them fails.
CWLServer *cwl_server_create(CWLServerCallbacks callbacks);

/// Opens the Wayland socket and starts the backend. Returns the socket name,
/// owned by the server, or NULL on failure. Sets WAYLAND_DISPLAY so
/// processes started afterwards connect to this server.
const char *cwl_server_start(CWLServer *server);

/// Runs the event loop until `cwl_server_terminate`.
void cwl_server_run(CWLServer *server);

/// Makes `cwl_server_run` return.
void cwl_server_terminate(CWLServer *server);

/// Starts Exposé: windows are drawn where `cwl_toplevel_show_preview` puts
/// them, the rest hidden with `cwl_toplevel_hide_for_expose`, and clicks
/// and keys go to the callbacks instead of apps until it ends.
void cwl_server_begin_expose(CWLServer *server);

/// Ends Exposé, moving the windows back.
void cwl_server_end_expose(CWLServer *server);

bool cwl_server_expose_active(CWLServer *server);

/// Draws a window smaller, its frame fitted into a box in the layout, for
/// as long as Exposé lasts.
void cwl_toplevel_show_preview(CWLToplevel *toplevel, CWLBox box);

/// Hides a window for as long as Exposé lasts.
void cwl_toplevel_hide_for_expose(CWLToplevel *toplevel);

/// How many spaces there can be: desktops of their own windows, one shown at a
/// time.
int32_t cwl_server_space_count(void);

/// The space shown.
int32_t cwl_server_current_space(CWLServer *server);

/// Shows another space, sliding to it when effects are on. New windows
/// open on the space shown.
void cwl_server_show_space(CWLServer *server, int32_t space);

/// The space a window is on.
int32_t cwl_toplevel_space(CWLToplevel *toplevel);

/// Moves a window to another space.
void cwl_toplevel_set_space(CWLToplevel *toplevel, int32_t space);

/// Whether the dock hides itself: it then keeps no room on its screen,
/// whatever it asks for. Off at first.
void cwl_server_set_dock_hides(CWLServer *server, bool hides);

/// Turns the desktop's effects on or off: window shadows, rounded corners
/// and blur.
void cwl_server_set_effects(CWLServer *server, bool effects);

/// The color of the line around the frames the compositor draws, with
/// effects or without. None at first, and none with an alpha of 0.
void cwl_server_set_frame_line(CWLServer *server, float red, float green, float blue, float alpha);

/// Whether effects have the desktop blurred behind what's seen through, the
/// dock and the menu bar among them. On at first. Blur is what costs a GPU
/// the most.
void cwl_server_set_blurs(CWLServer *server, bool blurs);

/// Changes the cursor theme and its size, and draws the cursor on screen
/// from it. NULL is the system's default theme, and a size no theme has is
/// the usual 24. Until this is called the theme and size are the session's:
/// `XCURSOR_THEME` and `XCURSOR_SIZE`.
void cwl_server_set_cursor_theme(CWLServer *server, const char *theme, uint32_t size);

/// Makes every keyboard's keymap from XKB's names: layouts, each one's
/// variant, and options, in lists with commas between, such as `us,de` and
/// `,nodeadkeys`. NULL is the session's (`XKB_DEFAULT_LAYOUT` and the like)
/// or the system's default. Returns false, and keeps the keymap there was,
/// when the names make no keymap.
bool cwl_server_set_keymap(CWLServer *server, const char *layout, const char *variant, const char *options);

/// How held keys repeat: keys a second, or 0 for none, and the milliseconds
/// a key is held before the first.
void cwl_server_set_key_repeat(CWLServer *server, int32_t rate, int32_t delay);

/// Offers every key to `key_shortcut`, with or without a modifier, as while
/// the user chooses the keys for a shortcut; or only those that could be one.
void cwl_server_set_offers_every_key(CWLServer *server, bool offers);

/// The XKB keysym of a name, such as `Escape`, or 0 for none; and the name
/// of a keysym, written into `name` and cut to its size.
uint32_t cwl_keysym_from_name(const char *name);
void cwl_keysym_name(uint32_t keysym, char *name, uint32_t size);

/// How mice, touchpads and pointing sticks work, those connected now and
/// later. Until it's called each works as libinput has it. What a device
/// can't do is left out.
void cwl_server_set_pointers(CWLServer *server, CWLPointerSettings mouse, CWLPointerSettings touchpad,
                             CWLPointerSettings pointing_stick);

/// Types in another of the keymap's layouts, counted from 0 in the order
/// `cwl_server_set_keymap` was given them, on every keyboard.
void cwl_server_set_keyboard_layout(CWLServer *server, uint32_t index);

/// Whether the server runs on a VT with a seat session of its own, as the
/// desktop session does, rather than nested or headless.
bool cwl_server_has_seat_session(CWLServer *server);

/// The X server's display, which X11 apps find in `DISPLAY`, once the
/// server has started. NULL where X11 apps can't run.
const char *cwl_server_x_display(CWLServer *server);

/// Has the event loop call the `woken` callback soon. Safe from any thread,
/// unlike the rest of the shim.
void cwl_server_wake(CWLServer *server);

/// Disconnects clients and frees everything.
void cwl_server_destroy(CWLServer *server);

/// The area of the first output not reserved by layer surfaces, in layout
/// coordinates. Empty with no outputs.
CWLBox cwl_server_usable_area(CWLServer *server);

/// The whole of the first output, in layout coordinates. Empty with no
/// outputs.
CWLBox cwl_server_output_box(CWLServer *server);

/// The area not reserved by layer surfaces of the output a point is on, or
/// the nearest output to it, in layout coordinates. Empty with no outputs.
CWLBox cwl_server_usable_area_at(CWLServer *server, int32_t x, int32_t y);

/// The whole of the output a point is on, or the nearest output to it.
CWLBox cwl_server_output_box_at(CWLServer *server, int32_t x, int32_t y);

/// The usable area of the output the pointer is on.
CWLBox cwl_server_pointer_usable_area(CWLServer *server);

/// How many screens there are.
int32_t cwl_server_screen_count(CWLServer *server);

/// A screen. The first is the one the menu bar and the dock are on; those
/// that show the same as another and those that are off are last.
CWLScreen cwl_server_screen_at(CWLServer *server, int32_t index);

/// How many modes a screen has, none when it doesn't say, and one of them.
int32_t cwl_server_screen_mode_count(CWLServer *server, int32_t index);
CWLScreenMode cwl_server_screen_mode_at(CWLServer *server, int32_t index, int32_t mode);

/// Screens are moved between these two, however many: the windows and the
/// shell's own surfaces follow at the end, each window with the screen it
/// was on, and not through wherever the screens were on the way.
void cwl_server_begin_arranging_screens(CWLServer *server);
void cwl_server_end_arranging_screens(CWLServer *server);

/// Has a screen be as it's to be, between
/// `cwl_server_begin_arranging_screens` and its end. False if there's no
/// screen by the name, or it can't be so, and then it's as it was. One that
/// shows the same as another is placed after that one, and the last screen
/// that's on can't be turned off.
bool cwl_server_place_screen(CWLServer *server, CWLScreenPlacement placement);

/// Has the menu bar, the dock and whatever else of the shell's isn't for
/// one screen be on a screen that's on and of its own.
void cwl_server_set_primary_screen(CWLServer *server, const char *name);

/// How much of each color every screen shows, from 0 to 1: all 1 for as
/// they are, as at first, and less blue and green for warmer.
void cwl_server_set_tint(CWLServer *server, double red, double green, double blue);

/// Whether the session is locked: a lock screen asked, over
/// ext-session-lock, and hasn't unlocked since.
bool cwl_server_is_locked(CWLServer *server);

/// How long without input until `idle` is called, in seconds; 0 for
/// never, as at first.
void cwl_server_set_idle_timeout(CWLServer *server, uint32_t seconds);

/// Calls `idle` once more after some seconds, if no one is back by then.
/// For use in the callback.
void cwl_server_wait_idle(CWLServer *server, uint32_t seconds);

/// Has the session be as if someone pressed a key, as when the computer
/// wakes: the screens come on, and the wait for idleness starts over.
void cwl_server_note_activity(CWLServer *server);

/// Darkens every screen, fading to how much: from 0, not at all and at
/// once, to 1 for black.
void cwl_server_set_dimming(CWLServer *server, double amount);

/// Shows where a window being moved would go if it were dropped, under it,
/// in a color with its alpha, from 0 to 1; or nothing, with an empty box.
void cwl_server_show_drop_area(CWLServer *server, CWLBox box, double red, double green, double blue, double alpha);

/// Turns every screen off, or back on. They also come back on with the
/// next key or pointer move.
void cwl_server_set_screens_on(CWLServer *server, bool on);
bool cwl_server_screens_are_on(CWLServer *server);

/// The window with keyboard focus, or NULL.
CWLToplevel *cwl_server_focused_toplevel(CWLServer *server);

/// Takes keyboard focus from every window, as when the last one goes.
void cwl_server_clear_focus(CWLServer *server);

// MARK: Pictures

/// A picture: four bytes a pixel, blue first, with premultiplied alpha
/// (ARGB8888), `stride` bytes a row and the top row first. Its pixels are
/// the taker's to `free`; NULL when there's no picture.
typedef struct CWLPicture {
    uint8_t *pixels;
    int32_t width;
    int32_t height;
    int32_t stride;
} CWLPicture;

/// Whether a process may read the screens and the clipboard without the
/// user's say: whether its program is listed, by its full path, in
/// `screen-capture.allow` in the shell's data directory or in
/// /etc/cacao. Only those programs, and root, are offered the protocols
/// that do so, and only they may ask the window server for screenshots.
bool cwl_process_may_capture(int32_t pid);

/// What's told a picture once it's taken, or one with NULL pixels when it
/// can't be.
typedef void (*CWLPictureTaken)(void *context, CWLPicture picture);

/// Takes a picture of a screen, by its connector's name, at its next
/// frame: all its pixels, turned as the screen is, with the pointer if
/// asked. Screen tints aren't in it. `taken` is called once, from the event
/// loop, never before this returns; false, and it isn't called, when
/// there's no such screen turned on.
bool cwl_server_capture_screen(CWLServer *server, const char *name, bool with_pointer,
                               CWLPictureTaken taken, void *context);

// MARK: Clipboard

/// Puts some bytes on the clipboard, as one type, such as `image/png`: the
/// window server's own, until something else is copied. False when it
/// can't.
bool cwl_server_set_clipboard(CWLServer *server, const char *mime_type, const void *bytes, size_t size);

// MARK: Toplevels

/// The window's title, or NULL. Valid until the next callback.
const char *cwl_toplevel_title(CWLToplevel *toplevel);

/// The window's Wayland app_id, or the one `app_id_for_window` gave it, or
/// NULL. Valid until the next callback.
const char *cwl_toplevel_app_id(CWLToplevel *toplevel);

/// The D-Bus service and object path of the window's com.canonical.dbusmenu
/// object, from the appmenu protocol, or NULL. Valid until the next callback.
const char *cwl_toplevel_appmenu_service(CWLToplevel *toplevel);
const char *cwl_toplevel_appmenu_path(CWLToplevel *toplevel);

/// Whether the window is a status item's, which opens under the item in
/// the menu bar: if so, `anchor` is the item's rectangle in the layout.
/// Such a window has no title bar and isn't in the window list.
bool cwl_toplevel_status_item_anchor(CWLToplevel *toplevel, CWLBox *anchor);

/// The window's geometry: its position in the layout and its size.
CWLBox cwl_toplevel_geometry(CWLToplevel *toplevel);

/// Whether the window asked for the compositor to draw its title bar: for
/// server-side decorations.
bool cwl_toplevel_wants_title_bar(CWLToplevel *toplevel);

/// Ends the window's app at once, as Force Quit does: its process is
/// killed, or, when that's unknown, its connection closed.
void cwl_toplevel_kill(CWLToplevel *toplevel);

/// Shows a title bar `width` by `height` points above the window's content,
/// from premultiplied RGBA pixels with the top row first, as many as suit
/// the screens' scale; with NULL pixels, takes it away. The window's frame, as `cwl_toplevel_geometry` gives it
/// and `cwl_toplevel_set_size` takes it, includes the title bar.
void cwl_toplevel_set_title_bar(CWLToplevel *toplevel, const void *pixels, int32_t pixel_width, int32_t pixel_height, int32_t bytes_per_row, int32_t width, int32_t height);

/// Moves the window to a position in the layout.
void cwl_toplevel_set_position(CWLToplevel *toplevel, int32_t x, int32_t y);

/// Asks the window to take a size. Zero lets the client choose.
void cwl_toplevel_set_size(CWLToplevel *toplevel, int32_t width, int32_t height);

/// Raises the window above the others, marks it active and gives it
/// keyboard focus. The previously focused window is deactivated.
void cwl_toplevel_focus(CWLToplevel *toplevel);

/// Asks the window to close.
void cwl_toplevel_close(CWLToplevel *toplevel);

/// Moves the window with the pointer until the button is released.
void cwl_toplevel_begin_move(CWLToplevel *toplevel);

/// Resizes the window from some edges with the pointer until the button is
/// released.
void cwl_toplevel_begin_resize(CWLToplevel *toplevel, CWLEdges edges);

/// Tells the window, and the window list, whether it's maximized. The
/// policy sets its position and size.
void cwl_toplevel_set_maximized(CWLToplevel *toplevel, bool maximized);

/// Tells the window which of its edges are against something else, so it
/// draws them square; `CWLEdgeNone` for none.
void cwl_toplevel_set_tiled(CWLToplevel *toplevel, uint32_t edges);

/// Tells the window, and the window list, whether it's full screen, and
/// puts it above the menu bar and dock or back among the windows. The
/// policy sets its position and size.
void cwl_toplevel_set_fullscreen(CWLToplevel *toplevel, bool fullscreen);

/// Hides or shows the window, and tells the window list it's minimized.
void cwl_toplevel_set_minimized(CWLToplevel *toplevel, bool minimized);

/// A picture of the window's frame, its title bar and content without its
/// shadow, `scale` pixels a point: hidden or not, as a minimized window
/// is. No pixels for a window with no frame.
CWLPicture cwl_toplevel_picture(CWLToplevel *toplevel, float scale);

#endif
