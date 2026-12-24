# Desktop environment plan

2026-11-23, status updated 2026-12-01 · Alsey Coleman Miller

## Summary

The desktop is five Swift processes on Wayland: a compositor, a menu bar, a dock, a file manager that also owns the desktop, and a settings service. Everything the user sees is drawn with Cacao's SwiftUI. Native Linux Swift apps are the first audience. Perry is the second: loaded Mac apps get their menus in the global menu bar, an icon in the dock, and controls that match the system look.

The shape follows elementary's Pantheon (window manager, panel, dock, files, a shared look), rebuilt without GTK and with a global menu bar added.

As of 2026-12-01, most of phases 1 to 8 is written and runs in a Debian 13 VM. The distro packages none of it yet, and that work is now last. Each component and phase below carries its state.

Decisions already made:

- **SwiftUI on Cacao** for the shell and the built-in apps. No AppKit-style retained view layer is part of this plan.
- **No GTK or GNOME libraries in the shell.** GNOME apps still run as ordinary Wayland clients and follow dark mode, accent color and button layout.
- **Existing protocols first.** `com.canonical.dbusmenu` for menus, the KDE appmenu Wayland protocol to tie a menu to a window, layer-shell for shell surfaces, and xdg-desktop-portal for settings and dialogs. Only the dock-to-compositor link is private.
- **Shell first, compositor second.** The dock, menu bar and file manager are built under sway, then the stand-in is replaced by the new compositor.
- **Borrowed open artwork.** Icons come from elementary's icon theme, with GNOME's as the fallback. Nothing comes from Apple.
- **One compositor, three modes.** Desktop, tablet and phone are modes of the same compositor and shell, chosen per screen. Desktop is finished before tablet or phone work starts.
- **Distro integration last.** The desktop is developed and tested in a Debian 13 VM until its own work is done. Packaging it for the distro follows.

## Architecture

```mermaid
flowchart TB
    subgraph apps["Apps: each one is also a Wayland client"]
        native["<b>Native Swift apps</b><br/>Cacao SwiftUI + style package<br/>draw their own chrome"]
        mac["<b>Mac apps on Perry</b><br/>AppKit menus exported as dbusmenu<br/>system title bars"]
        gnome["<b>GNOME and other apps</b><br/>follow dark mode and accent<br/>keep their own header bars"]
    end
    bus(["<b>Session D-Bus</b><br/>dbusmenu · status items · dock badges · notifications · settings portal"])
    menubar["<b>Menu bar</b><br/>app menus at left,<br/>status items at right"]
    dock["<b>Dock</b><br/>launchers, running apps,<br/>badges, trash"]
    files["<b>Files and desktop</b><br/>file browser, desktop icons,<br/>file dialogs"]
    settings["<b>Settings service</b><br/>one source of truth,<br/>served by the portal"]
    compositor["<b>Compositor</b><br/>wlroots scene API with policy in Swift: focus, stacking, Exposé, effects<br/>Wayland: xdg-shell, layer-shell, appmenu, toplevel list, server-side title bars"]

    apps <--> bus
    bus <--> menubar
    bus <--> dock
    bus <--> files
    bus <--> settings
    menubar --> compositor
    dock --> compositor
    files --> compositor
    apps -- Wayland --> compositor
```

Apps publish menus, badges and status items on the session bus and read settings from it, and the shell processes sit at the other end of each. Every app is also a Wayland client of the compositor. The compositor is the only piece that knows which window is focused, so it tells the menu bar whose menu to show. The settings service has no window of its own, so it only talks over the bus.

## Components

Five pieces are new, and two existing repos change.

The shell repo is [MillerTechnologyPeru/swift-linux-shell](https://github.com/MillerTechnologyPeru/swift-linux-shell), created on 2026-11-23 under the MIT license. It holds the compositor, the menu bar, the dock and the settings service.

| Component | Where it lives | State on 2026-12-01 |
| --- | --- | --- |
| Compositor | Shell repo | Runs the session, with sway kept as a fallback. Rounded corners, and blur behind the dock and menu bar, when built on SceneFX. |
| Menu bar | Shell repo | App menus, status items, notifications and the system menu work. The battery and the network show their state, and the keyboard's layout and the volume can be changed. |
| Dock | Shell repo | Launchers, running apps and badges work. Windows minimize to their app's icon, and apps can be kept in the dock or removed. The trash opens Files at the trash, once Files takes `--trash`. Icons a theme has only as SVG are drawn where gdk-pixbuf and librsvg's loader are installed, and missing elsewhere. |
| Settings service and portal backend | Shell repo | Done for appearance and effects. |
| File manager and desktop | swift-linux-core-apps, with the other built-in apps | Desktop, file dialogs, trash and mounts work. No split view and no thumbnails. |
| Style package and host changes | Cacao | Done. Icon themes find PNG files only. |
| Mac app integration | Perry | Global menus and live appearance are done. Dock, status items and notifications are partial. Controls do not read the tokens. |
| Distro packages and session | The distro | Packaged, and an x86_64 image built; not yet booted to the session here. See phase 10. |

### Compositor

- Built on the wlroots scene API through a thin C shim, with window policy (focus, stacking, placement) in Swift.
- Speaks xdg-shell, layer-shell, xdg-decoration, the KDE appmenu protocol, a window list for the dock, xdg-activation, text-input, input-method, virtual-keyboard, primary selection, fractional scale, cursor-shape, output-management and xdg-output. X11 apps run through XWayland.
- Draws title bars in the system style for apps that ask for server-side decorations. That covers Perry's Mac apps, Qt apps and SDL games.
- Carries two private protocols. The dock's has the minimize target, window previews and the Exposé trigger. The status items' lets an app put a window of its own under its item in the menu bar, and tells it when a press somewhere else dismisses it.
- Shadows, rounded corners and blur behind the dock and menu bar sit behind a switch. SceneFX is the candidate, since it replaces the scene API in place.

State on 2026-12-01:

- **Written.** xdg-shell, layer-shell with exclusive zones, xdg-decoration with title bars drawn in Swift, the appmenu protocol, the window list (wlr-foreign-toplevel-management), xdg-activation, primary selection, fractional scale and cursor-shape. It also runs the seat session and VT switching, takes the Mac's shortcuts, and has Spaces, Exposé and the minimize animation.
- **Session interface.** The focused window, Log Out, Force Quit, the keyboard's layouts and the screens are served on the session bus as `org.pureswift.Cacao.WindowServer1`, which the menu bar and Settings read.
- **Menus of the shell.** A menu of the menu bar has the keyboard while it's open, and the focused window has it back when the menu closes.
- **Cursors.** The session has its own cursor theme, Cacao, made at build time from the drawings in `Data/cursors`, which are from Kenney's Cursor Pack (CC0). The compositor starts with `XCURSOR_THEME` and `XCURSOR_SIZE`, where `cacao-session` picks Cacao if it's installed, and then follows the settings service's cursor theme and size as they change. A theme that isn't installed leaves the session's. Apps that load a cursor theme themselves keep the one they started with, and a cross build leaves the theme out.
- **Effects.** The shim draws window shadows itself, and the effects setting turns them off: the focused window's is deeper and falls further than the others'. The same nine-piece image has a line around the frames the compositor draws the title bar of, Cacao's `window.border`, which stays with effects off. Windows' corners are rounded when the compositor is built on SceneFX (`CACAO_SCENEFX`, off by default), release 0.5 on wlroots 0.20, and the effects setting squares them; tried in the VM with windows that draw their own title bars and ones the compositor draws them for. In the same build the desktop is blurred behind the dock and the menu bar, which are seen through while effects are on and opaque while they are off; tried in the VM. The two are the same gray and cover as much (`ShellMaterial`), and are opaque at high contrast too. In a build without SceneFX they are seen through all the same, with nothing blurred behind them. The grid of apps, the app switcher and the volume's display are blurred behind too, and the blur has a setting of its own, off by default. Windows, the grid of apps, notifications, dialogs and the volume's display fade in as they open, and a copy of them fades away as they close, a window's getting a little smaller (`fade.c`). Run on 2026-12-15 in QEMU with all three renderers. SceneFX needs OpenGL ES and has no other renderer, so the CMake build makes a second compositor for it, `CacaoWindowServerEffects`, which `CacaoWindowServer` hands over to and which hands back where there is no GPU. Run on 2026-12-15 in QEMU on virtio-gpu, with Mesa's software renderer allowed, refused, and pixman asked for. Not run: on a GPU. SceneFX's shader for rounded corners is too long for the iBook's Radeon 9550, whose driver would draw those windows black, so its Buildroot package carries a shorter one, checked with Mesa's r300 compiler and not on the machine.
- **Dock protocol.** The compositor's end is written. A window's preview is a picture of its frame, the title bar and content without the shadow, scaled to the size the dock asks for and drawn into the dock's buffer. The window is named by its handle in the window list, so the dock asks on the connection it has the list on. A minimized window can be drawn, since the picture is put together from the window's buffers and not read from the screen; that's done in memory, not by the renderer, which is fine for a picture taken now and then. A window shown in Exposé has no preview while it's there.
- **Keyboard.** The compositor follows the settings service's keyboard layouts, XKB options and key repeat as they change, and starts with the session's (`XKB_DEFAULT_LAYOUT` and the like). Layouts that make no keymap leave the one there was. With more than one layout, Control-Space types in the next, and the menu bar shows the one typed in with a menu of them, which the compositor serves on its session interface. A layout changed by an XKB option's keys is followed too.
- **Shortcuts.** What each key does is kept by the settings service under `org.pureswift.cacao.shortcuts`, one key for each action in GTK's `<Super><Shift>q` form, with the user's own commands under `custom`; only what differs from the Mac's keys is saved. Command-Tab, Control and a space's digit, and the volume keys stay as they are. Settings asks for keys with `RecordShortcut` on `org.pureswift.Cacao.WindowServer1`: the window server takes every key until some could be a shortcut, so keys that do something already can be chosen too. Keyboard layouts can be one for all windows or one each.
- **Options.** Settings with no more to them than a value are in `DesktopOptions`: a namespace and key, GNOME's where it has one, a type and a default. The settings service keeps those that were changed and serves them all, and a shell program follows the namespaces it needs with `DesktopOptions.follow`.
- **Alerts.** A notification plays the alert sound chosen, unless the app asks for silence with `suppress-sound`, it's of low urgency, or alerts are off. The menu bar makes the sounds itself and plays them with the role `event`, whose volume the sound server keeps. It plays one when it's chosen in Settings. With sound let past full, the volume's slider and keys go to 150%.
- **Screens.** A new window opens on the screen the pointer is on. A window maximizes into the area left for windows on its own screen, goes full screen on its own screen, and is kept inside that screen's area when the area changes; its screen is the one its middle is on, or the nearest when that screen has gone. A menu is kept on the screen it opens on. There's a menu bar on every screen, each the same, and its menus open on the screen they're clicked on. The dock is on the first screen only, and Exposé and the slide between spaces are laid out for the first screen. Screens are side by side in the order they're found until they're arranged.
- **Arranging screens.** Any app can arrange the screens over wlr-output-management, as `wlr-randr`, kanshi and settings apps for wlroots compositors do: where each is among the others, its mode, scale and rotation. They're all moved in one step, and each window goes with the screen it was on, to the same place on it, as do the menu bar and the dock. The arrangement is kept in `$XDG_CONFIG_HOME/cacao/screens.json` for the screens it was made with, by their connectors' names, and put back, places, scales and rotations, the next time those are the screens there are; with other screens they're side by side again. Apps learn the screens' places and names over xdg-output. Tried with two headless screens and `wlr-randr`. Settings' Displays pane does all of that too, through `GetScreens` and the methods listed in `ScreenList` on the session interface; the screens beside one that comes out another size move to stay beside it. A panel the kernel says is mounted sideways in its case starts the right way up, and Settings counts its rotation from there. An arrangement isn't put back for another model of screen on the same connector. A screen can be turned off, but for the last one, and can show the same as another, with that one's mode if it has it and otherwise scaled to fit; apps aren't told there is such a screen. One screen is the primary, the first of the window server's: the dock and whatever else of the shell's names no screen is on it, and moves when another is chosen or it goes off, as the windows do. When a screen is unplugged and nothing was kept for those left, they all come on. A refresh rate that varies can be turned on where the screen and the graphics can. Tried headless with two screens; not yet with real ones.
- **Night Light.** The screens are warmer from sunset to sunrise, or between two times, by the settings GNOME keeps for it. Where the sun is comes from the time zone, whose city the time zone database has a place for, so nothing asks where the computer is. The window server puts the color in the screens' gamma ramps, with the next picture, and fades it in and out over half an hour. A screen without ramps, as a virtual machine's, can't be warmed, and Settings doesn't offer it then. The times and colors are tested; what it looks like hasn't been seen, since no screen here has ramps.
- **HiDPI screens.** A screen nobody chose a scale for has the one GNOME would give it, worked out as its compositor, mutter, does: from the screen's pixels and its size in millimeters, for things to be the size they are at 135 pixels to the inch, or at 110 on a screen of 20 inches or more, and then the nearest of the quarters, thirds and halves from 1 to 4 that divide the screen into whole points and leave 600 by 600 of them. So a 14-inch laptop of 2880 by 1800 starts at 167%, and a 27-inch 4K monitor at 150%. One that doesn't say its size, as a virtual machine's may not, isn't scaled. The login screen has the same scale, since it's on a window server of its own. GDM does it the same way, with GNOME Shell on mutter; like mutter's `/etc/xdg/monitors.xml`, `/etc/xdg/cacao/screens.json` sets an arrangement for everyone who has none, the login screen among them. Apps draw at the scale through the fractional scale protocol, and title bars the compositor draws are drawn at the largest scale of the screens there are. X11 apps know nothing of it and are stretched. The scales and the choice are tested against mutter's own code, and tried with a headless screen given a laptop panel's size; not yet with a real HiDPI screen.
- **Switching apps.** Super-Tab is the Mac's Command-Tab. The window server has the keyboard, so it does the switching: it lists the open apps, the one used last first, minimized ones and those on other spaces too unless the settings keep it to the space shown, and letting Super go brings the picked one forward with the window of it used last. No key reaches an app meanwhile. It tells the dock the apps and the pick with the `AppSwitcherChanged` signal, `asu`, and the dock shows them in a panel in the middle of the screen once the keys have been held for 150 ms, so a quick press switches with nothing shown. The apps can't be picked with the pointer yet.

- **Tiling and spaces.** A window dragged to the left or right edge of a screen fills that half of it, and one dragged to the top fills it all; where it would go is shown under it in the accent color. Dragged away again, it has its own size back, under the pointer. There are four spaces unless the settings say another number, or that they come as they're used, with an empty one at the end; with fewer than before, the windows of those that went are on the last. The pointer in the top left corner shows every window, once that's turned on. Left: putting windows side by side from the keyboard, resizing two halves together, and spaces on the first screen only.
- **Mice and touchpads.** The window server sets every mouse, touchpad and pointing stick by GNOME's `org.gnome.desktop.peripherals` settings, as it hears them from the settings portal: speed, acceleration and natural scrolling, the primary button, and for touchpads tapping, what scrolls, the secondary click, resting while a key is typed and when it's off. libinput does what they say, so a touchpad that can't do a thing is left as it is. `GetPointingDevices` and the `PointingDevicesChanged` signal tell the Settings app which of the three kinds are connected, so it shows only those. Tried with a mouse, a touchpad and a pointing stick made with uinput, not yet with real ones.
- **Locking the session.** A lock screen locks over ext-session-lock, as swaylock and the like do. From then every screen is black, or shows the surface the lock screen gave it, over everything else: windows, the menu bar and the dock, and whatever opens meanwhile. The keyboard and the pointer reach only the lock screen's surfaces, the compositor's shortcuts are off but for switching VTs, and an input method doesn't see the keys. Only the lock screen unlocks, and the keyboard goes back to whoever had it. A second lock screen is refused while one holds the lock; if that one goes away without unlocking, as when it crashes, the session stays locked and black until another takes over and unlocks. A second after a lock screen goes away, the window server asks the shell for another, since nothing else can be reached. Tried with two headless screens and a stand-in lock screen.
- **The lock screen.** `CacaoLockScreen` locks the session when it starts, from the system menu's Lock Screen or Control-Command-Q, which the window server hands to the menu bar. It's a Cacao app with a window in the session lock layer of every screen: the time and the date, the user's name and a password field. The password is checked through PAM, off the main thread, by the lock screen's own service, `cacao-lockscreen`, where the shell installed it, and otherwise as logging in at a console is; a wrong one says so and asks again, and the right one unlocks and the lock screen exits. Without a compositor that locks sessions it exits at once, rather than cover the session with a window that locks nothing. Tried in the VM on two screens: locking by the shortcut, a wrong password, the lock screen killed and started again, and unlocking with a PAM service of the test's own that lets anyone in; unlocking with a real password is untried, as is the installed PAM service. Not done: a wallpaper behind it, the keyboard layout and Caps Lock shown, and other ways in than a password, such as a fingerprint.
- **Logging in.** `CacaoLogin` is the login screen, a greeter for greetd, the login manager, which checks the password through PAM and starts the session as the user. greetd runs it through `cacao-greeter`, in a window server of its own that ends when the login screen exits. It's a Cacao app with a window over every screen: the time and the date, who's logging in, a field for what PAM asks, a menu of sessions, and Restart and Shut Down, through logind. The people are those in the password file with a person's user ID and a shell: one is named, several are a menu, and with none found the name is typed. The sessions are the entries among the system's Wayland sessions; the one logged in to last is offered first, then Cacao's, kept with the last user where the greeter's user may write. What PAM asks is passed on as it comes, so a second question is asked too; a wrong password says so and asks again, and the right one has greetd start the session once the login screen and its window server are gone. Tried in the VM against a stand-in for greetd, run through `cacao-greeter`: a wrong password, the right one, another session chosen, and the window server ending. Untried: greetd itself, which the VM doesn't have and takes an administrator to install, Restart and Shut Down, several users, and more than one screen. Not done: X11 sessions, a wallpaper, the keyboard layout and Caps Lock shown, and logging in without a password.
- **The shell on Wayland.** SDL takes the X server the window server offers over its Wayland display, since the window server lacks a protocol SDL wants before it prefers Wayland, which should be fifo-v1 but wasn't checked, and the menu bar and the dock then came up as X11 windows in a session started the way `cacao-session` starts it. `cacao-session` and `cacao-greeter` now have the shell, and the apps it starts, try Wayland first. Found with the login screen, and tried with the session script itself, which the other tests don't run. The protocol itself isn't done.
- **Idleness.** The compositor keeps how long it's been since a key was pressed or the pointer moved or pressed. Apps hear over ext-idle-notify, as swayidle does, and hold idleness off over idle-inhibit, as a video player does while it plays: a window that's shown holds it off, and the shell's own surfaces, in a layer of the screen or the lock screen's, don't, since SDL asks for every window of an app unless told otherwise, as Cacao now tells it. After the settings' idle delay (`org.gnome.desktop.session` `idle-delay`, five minutes at first) the window server turns every screen off, and has the shell start the lock screen, unless locking is off (`org.gnome.desktop.screensaver` `lock-enabled`); with a delay of 0 it does neither. The next key or pointer move turns the screens back on, with the lock screen there, and the key that does isn't typed anywhere. They go off again after the delay while the session is locked. The system menu's Sleep starts the lock screen first, and sleeps a moment later. Tried in the VM with a delay of six seconds: keys hold it off, the screen turns off and locks once they stop, a key turns it back on without being typed, and with locking off it turns off without locking. Sleep's lock is untried, since sleeping the VM ends the test. Not done: apps turning a screen off themselves, over wlr-output-power-management.

- **Power.** Left unused, the computer dims its screens for the last fifth of the wait, at most half a minute, turns them off, and then sleeps: after 15 minutes on its battery, and never on its power adapter, unless the settings say otherwise (`IdleSchedule`). The dimming is drawn by the compositor, over everything, so it works on any screen. The menu bar does the rest, having the system bus: the keys for the screen's and the keyboard's brightness through logind; the power button, which logind is asked to leave alone, except in a virtual machine, where it's the host asking for a shutdown; Low Power while the battery is at 20% or less; and the lock screen before the computer sleeps for whatever reason, as by its lid. Tried against stand-ins for logind, UPower and power-profiles-daemon. Untried: a real backlight, lid, power button and sleep. Left: brightness by the light in the room.
- **The time, the language and formats.** The menu bar's clock and the lock screen count hours and write dates as the settings say (GNOME's `clock-format`, `clock-show-weekday`, `clock-show-date` and `clock-show-seconds`, and its `region`), and follow the time zone from timedate1 as it changes. A session starts with the language and region chosen, which `CacaoSettings --environment` gives `cacao-session` as `LANG` and the `LC_` variables. GTK and other apps on the C library follow those. Foundation on Linux doesn't, so Cacao's apps don't yet.
- **The proxy.** GNOME's `org.gnome.system.proxy` settings, set by hand, reach the session the same way, as `http_proxy`, `https_proxy`, `all_proxy` and `no_proxy`. A script that finds a proxy (`auto`) isn't followed: there's no variable for one.
- **X11 apps.** wlroots runs an X server for them, started when the first one connects, and the session's `DISPLAY` names it. A window an X11 app leaves to its window manager is a window like any other: placed, moved, resized, maximized, minimized and closed the same way, in the dock and the menu bar under its class, with the title bar the compositor draws unless the app says it draws its own, as GTK apps do. One that opens full screen, maximized, or at the size of the screen as xterm's `-maximized` does, opens full screen or maximized. Menus, tooltips and other windows that place themselves are shown where they ask, above the windows. Where wlroots was built without XWayland, or there's no `Xwayland` to run, there are simply no X11 apps. Not done: a title bar for a dialog is the same as any window's, a GTK window's invisible border for its shadow counts as part of its size, the clipboard is wlroots' own bridge and untested, and the distro image doesn't have `Xwayland` yet.
- **Text input.** The compositor carries text between the focused app's text field and an input method: fcitx5, ibus or an on-screen keyboard, over text-input-v3 and input-method-v2. The input method learns when a field is in use, with the text around the cursor and what kind of field it is; what it composes shows in the app as it's typed, and what it inserts arrives as text. Its own window, the list of candidates, is shown under the text cursor, above the windows. One that takes the keyboard gets the keys an app would have, after the compositor's own shortcuts, and the keys it sends back through a virtual keyboard go to the app. Any app can add a virtual keyboard, which types as a real one does. With no input method running, nothing changes and apps aren't told there is one. Tried with a stand-in input method and foot; not with fcitx5 or ibus, which the distro doesn't have, and only one input method runs at a time. Not done: text-input-v1 and v2, which Chromium and older apps speak, and X11 apps, which need the input method's own X bridge.
- **Left.** Shortcuts are matched by the letter the layout types, so a layout without Latin letters loses those with letters. The compositor has no tests.

### Menu bar

- A layer-shell surface on the top edge with an exclusive zone, drawn in SwiftUI.
- Left side: the focused window's menus, read from its `com.canonical.dbusmenu` object. The compositor supplies the service name and object path for the focused window.
- Apps with no exported menu get a default app menu with About and Quit, built from their desktop entry.
- Right side: status items, plus built-in clock, volume, network and battery views. Cacao's and Perry's apps hand theirs to the bar over a private interface, `org.pureswift.Cacao.StatusItems1`: the app draws the item itself, at whatever width it takes, hears each click with the item's place on the screen, and opens its menu or its own window under it. Other apps' items come through a StatusNotifierItem host.
- Keyboard shortcuts stay inside each app. The bar only displays and activates items.

State on 2026-12-01:

- **Written.** The layer surface, the focused app's menus from dbusmenu, the default app menu with About and Quit, apps' own status items over the private interface, the StatusNotifierItem host with the items' menus, the clock, and notification banners from the bar's own `org.freedesktop.Notifications` server. A notification stays in the list the bell opens once its banner is gone, and the settings say which apps show banners, make a sound and are on the lock screen. Do Not Disturb keeps banners and sounds back, except the banners of critical ones. A system menu at the left has About This Computer, Force Quit, Sleep, Restart, Shut Down and Log Out.
- **Focus.** Under CacaoWindowServer it comes from the compositor's session interface. Under sway it comes from the window list, and the menu is found by `app_id`.
- **Battery and network.** The battery comes from UPower's display device and the network from NetworkManager, both on the system bus. Each is a symbol with a menu that says what it shows: the charge, the power source and the time left, or the connection, the Wi-Fi network's name and its signal. A computer with no battery shows no battery, and without NetworkManager there is no network symbol.
- **Wi-Fi.** On a computer with Wi-Fi, the network's menu goes on with a switch for it and the networks in range, the one the computer is on first with a check, then the rest by signal, ten at most. Access points with one name are one network, and one that hides its name isn't listed. Choosing a network joins it: with the connection NetworkManager saved for it, or a new one that NetworkManager fills in and saves. One that needs a password not yet saved ends with an ellipsis and asks for it in a dialog first, for WPA, WPA2 and WPA3; one that wants more, an organization's name and password, or WEP, is dimmed unless it's saved. The list is read again every ten seconds and when the connection changes, and the devices look for networks twice a minute. Tried in the VM, which has no Wi-Fi, against a stand-in for NetworkManager on a bus of the test's own: the list, joining an open network and a saved one, a password refused and then taken, and the switch. Untried against NetworkManager itself, which says a connection was added before it knows the password is wrong, so a wrong one closes the dialog there and leaves its connection saved. Not done: a hidden network, forgetting one, the signal of each as bars, and a personal hotspot or VPN.
- **Bluetooth.** On a computer with Bluetooth, Control Center has a switch for it, and while it's on the paired devices, those connected first with a check and their battery's charge where they say it. Choosing a device connects it, or lets go of one that's connected, and it says so while that takes its time. It comes from BlueZ on the system bus, read every ten seconds and after each change; BlueZ isn't started for the question, so where it isn't running, or has no adapter, there's no switch. The mark is drawn by the menu bar, since Cacao's symbols have none. Tried in the VM, which has no Bluetooth, against a stand-in for BlueZ on a bus of the test's own: the list, connecting, letting go and the switch. Untried against BlueZ itself. Pairing a new device and forgetting one are in the Settings app, which serves the agent BlueZ asks for a code. Not done: a switch held off by rfkill.
- **Power mode.** The battery's menu ends with the computer's power modes, Low Power, Balanced and High Performance, those it has, with a check by the one it's in; choosing one puts the computer in it. They come from power-profiles-daemon on the system bus, and the menu follows a change made elsewhere. When the fastest mode is held back, as by heat, the menu says so. A computer with no battery shows a bolt with the modes alone, and without the daemon, or with one mode only, there's nothing to choose and nothing more is shown. Tried in the VM, which has two modes and no battery: the menu, and a change made from outside. Choosing one reaches the daemon and is refused there, since polkit lets only a session at the computer change it and the tests run over SSH, so a change from the menu is untried.
- **Volume.** Control Center has a slider for the volume of the output sound plays from, and its speaker mutes it. The keyboard's volume keys change it, sent on from the compositor. It comes from the sound server over PulseAudio's protocol, which PipeWire speaks, through the C target `CVolume`. Without a sound server there is no slider, and it comes back when the sound server does, after a restart or a late start.
- **Control Center.** One button of the bar opens a panel with Wi-Fi, Bluetooth, Do Not Disturb, the dark style, Night Light, the screen's brightness and the volume, without those the computer doesn't have. Run on 2026-12-15 in QEMU with a sound server and no Wi-Fi, Bluetooth or backlight. Not run: on a computer that has them.
- **Levels.** The volume and brightness keys show what they change in a panel above the dock, which takes no clicks and goes by itself. The volume's was run in QEMU; a brightness needs a laptop.
- **Passwords for apps.** The menu bar is the session's polkit agent: when an app wants to do something only an administrator may, as `pkexec` does to run a program as root, polkit asks the menu bar, which asks for a password in a dialog in the middle of the screen, over everything, with the keyboard. It asks the user's own password where they may answer, and otherwise the first user's who may, the administrator's. The password goes to polkit's own helper, which runs as root, checks it through PAM and tells polkit; the menu bar only passes on what PAM asks and what's typed, so a second question, such as a code, is asked too. A wrong password says so and asks again, Cancel refuses the app, and the dialog goes when polkit takes the request back, as when the app that asked has gone. Requests wait their turn, one dialog at a time. Without polkit, outside a login session, or where the session already has an agent, the menu bar asks for nothing. Tried in the VM with `pkcheck`: a wrong password, Cancel, and the one asking killed; a right password is untried there, and is tested with a stand-in for the helper. Not done: a choice among several administrators, the action's own icon and details, and a helper reached over a socket and not run, as newer polkit can be built; Debian 13's is run.
- **Apps' status items.** The bar owns `org.pureswift.Cacao.StatusItems` on the session bus. An app that finds it registers its item there instead of as a StatusNotifierItem, and serves a picture of the item as it drew it, so the item is as wide as the app made it, with text or a count beside its symbol. A click goes to the app with the button, the modifier keys and the item's place on the screen; an item with a menu and nothing else to do has the bar open the menu, and an app can ask the bar to open it, as `popUpStatusItemMenu:` does. An app's own window goes under the item through the compositor's `cacao-status-item-unstable-v1`: centered below it, kept on the screen, with no title bar and no place in the dock, and dismissed by a press anywhere else. Run in the VM with Cacao's demo: an extra with a menu, and one whose window counts cups and changes the item's label as it does. The item's place is in the bar's own screen, and there's a bar on every screen: the compositor takes the screen the pointer last pressed on, so the window opens under the item that was clicked.
- **Other apps' icons.** A status item shows the icon it names, from its own folder or the icon theme, or else the one it sends as pixels; a symbolic icon takes the bar's text color. The About window shows the app's icon from its desktop entry. Icons come from the desktop's icon theme, then GNOME's, then hicolor, through `ThemedIcons` and Cacao's `CacaoIconTheme`, and follow the theme when it changes.
- **Left.** An icon a theme has only as an SVG, as GNOME's own apps' are on Debian, is drawn to a PNG by gdk-pixbuf and librsvg's loader where the system has them, opened when first needed and not linked; without them it isn't found, and its item shows its name. The distro build is still to render them to PNG, so the device needs no SVG renderer. Keyboard layouts are listed by XKB's names, such as DE, not by their names in words. The volume's popover stays open when the desktop is clicked, until the speaker is clicked again: a bar menu closes, so this is Cacao's popovers. The volume is one output's, the one sound plays from, with no choice of output or input.

### Dock

- A rounded panel just off the bottom edge, in a layer-shell surface as wide as the screen.
- Pinned launchers come from desktop entries. Running apps come from the compositor's window list, matched by Wayland `app_id`. A Flatpak's window is listed under its desktop entry's ID, which the compositor works out from the sandbox, since the `app_id` a toolkit makes up may be the program's name: Luanti's is `luanti.bin`.
- Badges, progress and per-app dock menus use `com.canonical.Unity.LauncherEntry`, the existing D-Bus interface for launcher badges, so no new one is needed.
- Holds minimized windows and the trash.

State on 2026-12-01:

- **Written.** The layer surface, launchers from desktop entries, running apps from the window list, focusing and minimizing an app's window with a click, and badges, progress, urgency and dock menus from launcher entries.
- **Launchers.** An icon's menu keeps an app in the dock or removes it, saved in `$XDG_CONFIG_HOME/cacao/dock.json`. Until then the launchers are Files, Software and Settings, after the Apps icon, those that are installed. Dragging a launcher along the dock moves it to where it's dropped, with the others stepping aside on the way, and the order is saved the same way. Running apps without a launcher aren't dragged, and nothing is dragged into or out of the dock.
- **The panel.** It's as wide as what's in it, and its icons shrink when there are too many for the screen, down to 24 points. A layer surface keeps the size it opened with, so the surface is as wide as the screen, sees through around the panel, and takes the pointer on the panel only. An icon has no name under it: the name shows over it while the pointer is there. `DockLayout` has the sizes. Magnification was left out on purpose.
- **Starting an app.** Its icon bounces until it has a window, for eight seconds at most. With effects off it doesn't.
- **Hiding.** With `autohide` in `org.pureswift.cacao.dock` on, the dock slides out of sight when the pointer leaves it, and comes back when the pointer is at the screen's edge under it. Windows then have its room: the window server follows the same setting, since a layer surface here can't change the room it asks for. Off by default, and Settings has no switch for it yet.
- **Left.** An app whose icon the themes don't have at all has the placeholder symbol, as does one they have only as an SVG where the system can't draw one; the others have their icons, from their desktop entries. GNOME's own apps, whose icons Debian has only as SVGs, have theirs in the VM: seen in the dock on 2026-12-10. The trash is drawn from the dock's own vector drawing, from Kenney's Game Icons (CC0), and a click starts `files --trash`, which Files answers once swift-linux-core-apps#23 is in.
- **Dock menus.** An app's launcher entry can name a `quicklist`, a `com.canonical.dbusmenu` object on its connection. The dock reads it and shows its items, with submenus, checkmarks and disabled items, at the top of the icon's menu, above the dock's own items. Choosing one sends the app the click, and the menu follows the app's changes until the app leaves the bus. Items' icons and shortcuts are not shown. Cacao apps don't export a dock menu yet.
- **Dock protocol.** The dock sets each open app's minimize target to its icon, and an icon's menu shows the app's windows in Exposé.
- **Minimized windows.** A minimized window is shown as a small picture of itself before the trash, and a click brings it back. The picture is the compositor's preview, taken when the window is minimized, and it's still under its app's icon too, where it minimizes to. Three are shown; more are under their apps' icons only. Under a compositor without the dock protocol there are no pictures. Not done: a window minimizing to its picture and not its app's icon.

### All apps

Every installed app, in one place: a full-screen grid opened from the dock, like Launchpad, and an Applications place in Files (swift-linux-core-apps, `Documentation/Files.md`). Both list the same desktop entries, so the image's apps, Steam, EmulationStation, AppRuntime bundles and Flatpak apps all appear. The grid is on the desktop too; tablet mode (phase 11) reuses it as its home screen.

- **One live list, `AppCatalog` (CacaoShellKit).** The installed desktop entries, sorted by name, from every `applications` folder of `XDG_DATA_HOME` and `XDG_DATA_DIRS`, as `DesktopEntry.installed()` reads them now. AppRuntime apps come in through `/var/lib/linux-app/.exports/share`, which Swift Linux's `/etc/profile.d/linux-app.sh` adds, and Flatpak's through its own profile script.
  - Watched with inotify, from Glibc. A folder that doesn't exist yet, such as the user's Flatpak exports before the first install or `/var/lib/linux-app/.exports` before the first `linux-app install --system`, is watched through its nearest existing parent until it appears.
  - Reloaded 300 ms after the last change, so an install that writes many files reloads once.
  - The dock's `Launchers` and `KeptLaunchers` defaults, the menu bar's `SystemActions` and `AppMenus` all use it, in place of reading the entries once at startup. "System Settings…" enables itself once Settings is installed, a new app appears without logging out, and a removed one leaves the dock.
  - Shown: not `NoDisplay` or `Hidden` (which `DesktopEntry` reads already), `OnlyShowIn` and `NotShowIn` against `Cacao`, and `TryExec` found. Read as well: `Keywords`, localized `Name[xx]`, and `Desktop Action` groups, such as Steam's Store and Library.
- **Launching (CacaoShellKit).** One `launch(_:)` replaces the dock's `Launchers.launch` and the system menu's `openSettings`. A `Terminal=true` entry runs in the first terminal found, in the same order as Files' `FileOpener.terminals` (`x-terminal-emulator` first, foot later), as `<terminal> -e …`. An action runs its own `Exec`.
- **The grid (CacaoDock).** A full-screen window, id `apps`, on the overlay layer, anchored to all four edges, taking the keyboard, and see-through. The menu bar's overlay windows are all centred (`edges: []`), so this is the first one anchored to every edge: checked first. It asks for no regard for the room others reserve (`exclusiveZone: -1`), so it covers the menu bar and the dock. It's in the dock's process, which shares the catalog and the kept launchers with it.
  - A search field with the cursor in it, over a scrolling grid of 64-point icons and names, alphabetical. Search matches the name, generic name, keywords and comment.
  - Typing filters, the arrows move the selection, Return opens, Esc closes. A click opens an app and closes the grid; a click on empty space closes it.
  - An icon's menu: Open, the entry's actions, then "Keep in Dock" or "Remove from Dock".
  - Scrolls, rather than pages as Launchpad does: simpler with a mouse.
  - The grid's view is apart from its window, for tablet mode's home screen.
- **Opening it.** A fixed Apps icon (`square.grid.3x3`) first in the dock, with `DockView.width` given one more slot, and ⌘Space, which the window server sends as a `show-apps` action on its `ActionRequested` D-Bus signal, like its other shortcuts; the dock answers it and the menu bar ignores it. ⌘Space because the grid opens on its search field, so it's both Launchpad and Spotlight; many keyboards have no Launchpad key (F4), and Super alone fires by accident around ⌘-shortcuts.
- **Tests (CacaoShellKitTests).** Reloading on change in temporary folders: an entry added, removed and replaced, a folder made after watching starts, and a folder reached through a symlink. Search, localized names included. `OnlyShowIn`, `NotShowIn` and `TryExec`. Terminal and action command lines.
- **Shipping.** Commits to the shell, then core-apps, then `cacao-shell` and `core-apps` bumped in buildroot-ports and swift-linux's `ports`. Then a Cacao x86_64 image in QEMU: the grid from the dock and ⌘Space, search, htop in a terminal, Steam's actions, an entry dropped into `~/.local/share/applications` appearing in the grid and Files without logging out, and "System Settings…" enabled. The image has no `linux-app` yet (LinuxAppRuntime isn't packaged), so no AppRuntime guest is installed in that test.
- **Not in this.** The Software app, core-apps' Flathub store, in the image: it needs its CMake build, a Flathub remote for the user, and `linux-app` packaged for its AppRuntime half. Its own step.

State on 2026-12-13: the shell's half is written.

- **Written.** `AppCatalog`, `DirectoryWatcher` and `AppLauncher` in CacaoShellKit, with `DesktopEntry` reading localized names, keywords, `OnlyShowIn`, `NotShowIn`, `TryExec` and actions. The dock, its kept launchers and the menu bar follow the catalog. The grid, its Apps icon and ⌘Space, tried in a headless session: search, Escape, ⌘Space to open and close, and Return to open the selected app.
- **Cacao.** The arrows move the selection since PureSwift/Cacao#110: Cacao gave a focused text field the key before any `onKeyPress` handler on it, unlike SwiftUI.
- **Files.** The Applications place is in core-apps (#33).
- **Left.** Shipping in the image.

### File manager and desktop

- The window is a `NavigationSplitView` with a sectioned sidebar, an icon grid, a toolbar and search. Cacao's coverage doc lists all of these as supported.
- The same process owns the desktop: a layer-shell background surface with the wallpaper and icons.
- It backs the portal file chooser, so every app shows the same open and save dialog.
- Trash, mounts through UDisks2, and thumbnails.

State on 2026-12-01: Files lives in swift-linux-core-apps with the other built-in apps.

- **Written.** The browser with a sectioned sidebar, an icon grid, a toolbar and search. `files --desktop` draws the wallpaper and the Desktop folder's icons on a background layer surface. The portal file chooser, the trash, and mounts through UDisks2.
- **Left.** The window is a `NavigationStack`, not a `NavigationSplitView`. Thumbnails are a symbol for each kind of file. Files' own document lists the rest: drag and drop, a file clipboard, tabs and Open With.

### Settings service and portal backend

- A daemon with no UI that holds appearance state: color scheme, accent color, contrast, button layout, fonts, icon theme and cursor theme. It holds the keyboard's layouts and key repeat too.
- Implements `org.freedesktop.impl.portal.Settings` and emits `SettingChanged`.
- Answers `org.gnome.*` reads through the same portal, which is how Flatpak GTK apps ask. GNOME apps come only from Flatpak, so the host needs no dconf or GSettings store.
- It is the only settings provider on the system. Two providers that disagree is a known failure on other desktops.
- Later additions: the file chooser portal (delegating to the file manager), notifications, screenshot and screencast, and inhibit.

State on 2026-12-01:

- **Written.** The store, kept in `$XDG_CONFIG_HOME/cacao/settings.json`. The portal Settings backend, version 2, with `SettingChanged`. Answers for `org.gnome.desktop.interface` and `org.gnome.desktop.wm.preferences`. The keyboard's layouts, XKB options and key repeat under GNOME's keys, `org.gnome.desktop.input-sources` and `org.gnome.desktop.peripherals.keyboard`, which the compositor follows. The shell's own `Set` method, and an effects setting that is off by default on PowerPC. It also holds a form factor for each screen, which nothing reads yet.
- **Elsewhere.** The file chooser portal is Files' own backend, and notifications are the menu bar's. The Settings app in swift-linux-core-apps changes appearance through this service.
- **Left.** The Settings app has a switch for effects but no keyboard pane, so layouts are set over D-Bus for now. Its Power pane sets `idle-delay` and `lock-enabled` through this service. Screenshot, screencast and inhibit fall back to the wlroots portal.

### Style package (Cacao)

- SwiftUI styles for buttons, segmented controls, search fields, sidebar lists, toolbars, menus and window chrome with left-side window buttons.
- Colors, gradients, radii, fonts and metrics live in a small module with no SwiftUI dependency, so Perry's AppKit can read the same values.
- Light and dark variants, tinted by the accent color.

State on 2026-12-01: done. The styles are in the `Cacao` module and are the default look of every Cacao app, and `.interfaceLook(.stock)` selects the stock styles. The tokens are the `CacaoTokens` module. Double-clicking a title bar zooms the window, and again puts it back: the compositor counts an app's two requests to move, since an app that draws its own title bar never sees the presses.

### Cacao host changes

- **Layer-shell surfaces.** SDL3 can create a roleless Wayland surface and still handle input and rendering. `CacaoWayland` assigns the layer-shell role and handles its configure events.
- **Borderless windows** with drag and resize hit regions, so the style package can draw the title bar and toolbar as one surface. `CacaoHost` creates system-decorated windows today.
- **Menu export.** `commands` and `CommandMenu` are published as a dbusmenu object and tied to the window with the appmenu protocol. On Linux they only provide shortcuts today.
- **Live appearance.** Subscribe to `SettingChanged` and add accent color. The fallback path in `DesktopAppearance` asks once and never hears changes.
- **App identity.** Set the Wayland `app_id` from the bundle identifier.
- **PureSwift/DBus as the shared D-Bus library**, used by Cacao, Perry and every shell process.
- **Icon themes.** Look icons up by name in a freedesktop icon theme, with the Phosphor symbols behind `Image(systemName:)` as the fallback. The distro build renders the theme's SVGs to PNG at the sizes in use, so no SVG renderer is needed on the device.

State on 2026-12-07: every item is done. Icon themes are `CacaoIconTheme`, which finds an icon's file by name and size; it finds PNG files unless asked for more, and nothing falls back on the Phosphor symbols by itself: the shell shows a symbol or a name where no icon is found. Layer surfaces are the `windowLayer` scene modifier. A window's menu is tied to it with the appmenu protocol, and under a compositor without that protocol the bar finds the menu by a bus name made from the `app_id`.

### Shell repo layout

`swift-linux-shell` is one Swift package with four executables, one shared library and four C targets.

| Target | Kind | Contents |
| --- | --- | --- |
| `CacaoWindowServer` | Executable | The compositor: window policy for each form factor, protocol handlers and title bar drawing |
| `CacaoMenuBar` | Executable | The menu bar, and the status bar in tablet and phone modes |
| `CacaoDock` | Executable | The dock, the app grid and launcher entries |
| `CacaoSettings` | Executable | The settings daemon and portal backend |
| `CacaoShellKit` | Library | Code the four share: form factor, desktop entries, D-Bus interface definitions and the Swift side of the dock protocol |
| `CWLRoots` | C target | wlroots headers and the listener glue |
| `CShellProtocols` | C target | Code generated from protocol XML: layer-shell, appmenu and the private dock protocol |
| `CToplevelList` | C target | The dock's and the menu bar's client of the compositor's window list |
| `CDockClient` | C target | The dock's client of the private dock protocol |

Other paths in the repo:

- `Documentation/Plan.md` holds this plan, exported as Markdown.
- `Protocols/` holds the XML for the private dock protocol, and the third-party XML the generated code comes from.
- `Data/` holds the portal registration file, D-Bus service files, the session script and its entries, and the sway config for the fallback session.
- A CMake build sits beside SwiftPM, as in Cacao, so Buildroot can package it.

Rules for the repo:

- **Dependencies.** Cacao, PureSwift/DBus, Silica for the title bars, PureSwift/SDL for the dock's Wayland surface, and the system's wlroots and Wayland libraries.
- **Names.** No target reuses a Cacao module name. `CacaoCompositor`, `CacaoHost`, `CacaoWayland`, `CacaoRender` and `CacaoSDL` are taken.
- **Shared menu code lives in Cacao.** The dbusmenu exporter and reader go in a Cacao target with no SwiftUI dependency, because Cacao apps, Perry and the menu bar all use them.
- **Layer-shell client support lives in Cacao** too, in `CacaoHost` and `CacaoWayland`, so any Cacao app can use it.
- **No GPL artwork.** The repo is MIT. The elementary icon theme ships as its own package.

## Perry integration

Perry needs five additions to feel native on this desktop, and none of them change how it loads or runs apps. Everything stays optional, so Perry keeps working on GNOME and other desktops as it does now.

What Perry did when the plan was written, read from the repo on 2026-11-23:

| Area | Behavior on 2026-11-23 | File |
| --- | --- | --- |
| Main menu | Drawn inside each titled window. About, Preferences and Quit are folded into Help, Edit and File, and the Window menu is dropped. | `PerryAppKit/MenuBar.swift` |
| Shortcuts | Command key equivalents are mapped to Control. | `PerryAppKit/MenuBar.swift` |
| Appearance | Reads the portal `color-scheme` once at launch through `gdbus`. | `PerryAppKit/Appearance.swift` |
| Title bar | Left to the desktop to draw. | `PerryAppKit/NSWindow.swift` |
| File panels | SDL file dialogs, which go through the portal. | `PerryAppKit/FilePanels.swift` |
| Dock | `dockTile` returns nil and `requestUserAttention:` does nothing. | `PerryAppKit/NSApplication.swift` |
| Drawing | Already goes through Cacao's display list and compositor. | `Package.swift` |

State of the five additions on 2026-12-01:

| Addition | State | Left |
| --- | --- | --- |
| Global menus | Done | The in-window bar, kept for other desktops, still writes shortcuts as Ctrl+ text |
| Dock | Run on 2026-12-08 in the VM with a small AppKit program, on MillerTechnologyPeru/Perry#617: a desktop entry and an icon from the `.icns` written as the app launches, the delegate's dock menu with its items chosen, a count badge and a badge of words. The urgent flag was written earlier and not run again. An open menu shows the items read last, so a menu the app makes as it's asked for is the one shown: run on 2026-12-09 with the same program, whose menu says how many times it was asked. The menu bar's menus do the same, which was not run with a menu that changes. | A dock menu and a badge from a shipping Mac app: Amphetamine, run on 2026-12-09 on MillerTechnologyPeru/Perry#627, has its icon and name in the dock and sets neither |
| Status items | Run on 2026-12-07 in the VM with a small AppKit program, on Perry built from its `master`: items drawn by the app in the order it made them, a menu whose command changes the item's title, a window and a transient popover under the item that a second click or a click elsewhere closes, right clicks through `sendActionOn:`, and `popUpStatusItemMenu:`. Custom views are written and were not run. Amphetamine, a shipping menu bar app, was run on 2026-12-09 on MillerTechnologyPeru/Perry#627: its item is drawn, a click opens its menu under the item, a command in it starts a session and the item's picture changes, and a submenu opens. | Its welcome window: Next turns the page with MillerTechnologyPeru/Perry#630, and the second page's text is laid out below the window's edge by Perry's stack view. Of five other apps tried, Transmission wants libcurl, Bonjeff, HextEdit and The Unarchiver want Darwin's Swift runtime, and PCalc crashes as it launches |
| Look and feel | Partial: live appearance and accent color | Controls reading the tokens, and unified toolbars |
| Notifications | `UNUserNotificationCenter`, and `NSUserNotificationCenter` on MillerTechnologyPeru/Perry#617, run on 2026-12-08: a notification shown by the menu bar, and its button and its body each clicked | A notification's extra actions, which were not run |

Perry uses PureSwift/DBus, and takes the dbusmenu exporter and the portal appearance observer from Cacao.

### 1. Global menus

- Export the `NSMenu` tree as a dbusmenu object, unmodified. The application menu and the Window menu stay where the Mac app put them.
- Tie it to each window with the appmenu protocol. When the compositor offers that protocol, hide the in-window bar; otherwise keep today's behavior.
- Run `validateMenuItem:` when the bar asks to open a menu, so enabled states and titles are current.
- Show key equivalents with their Mac glyphs, and map Command to Super on this desktop. Control stays the mapping on other desktops.

### 2. Dock

- Set the Wayland `app_id` to the bundle identifier, and write a desktop entry with an icon converted from the bundle's `.icns`.
- Implement `NSDockTile`: `badgeLabel` becomes the launcher entry's count, and `applicationDockMenu:` becomes its menu. A badge that isn't a number goes in a property of Perry's own, `x-badge-label`, which the dock shows where there is no count.
- Map `requestUserAttention:` to the launcher entry's urgent flag.

### 3. Status items

- Implement `NSStatusBar` and `NSStatusItem` as items of the menu bar's private interface, so they land on the right side of the menu bar as the app draws them, and as StatusNotifierItem objects on other desktops.
- Place a borderless window the app shows right after a click under the item, with the compositor's status item protocol, as a menu bar app's popover sits.

### 4. Look and feel

- **Title bars** need no Perry work. The compositor's server-side decoration gives Mac windows the system title bar and window buttons.
- **Controls.** `Cells.swift` and `Controls.swift` read colors, gradients and metrics from the style package's token module, so buttons, scrollers and selection match native apps.
- **Appearance.** Listen for `SettingChanged` so a running app switches, and map the portal accent color to `controlAccentColor`. Apps built before the 10.14 SDK stay in Aqua, as they do now.
- **Unified toolbars** come last. A window with an `NSToolbar` needs either a hint that lets the compositor blend the title bar into it, or client-side chrome in Perry.

### 5. Notifications

- `UNUserNotificationCenter` and `NSUserNotificationCenter` tell the delegate a notification was delivered and show nothing. Post them to the desktop's notification service instead.

File panels already go through the portal, so they pick up the desktop's dialog with no changes. iPhone apps have no menu bar, so they get the default app menu and a dock icon. iPad apps do get menus, covered under Tablet and phone modes.

## Tablet and phone modes

Tablet and phone are modes of the same compositor and shell, not separate codebases. The settings service holds a form factor (desktop, tablet or phone) for each screen. The compositor picks its window policy from it, and each shell process picks its presentation.

| | Desktop | Tablet | Phone |
| --- | --- | --- | --- |
| Windows | Free-floating, with title bars | Full screen, or two apps split | One app, full screen |
| Top bar | Menu bar, always shown | Status bar. App menus slide down on a swipe from the top edge, or when a pointer reaches it. | Status bar only. No menus. |
| Dock | Always shown | Hidden until a swipe up from the bottom edge | None. A home gesture bar instead. |
| Home | Desktop with icons | App grid | App grid |
| Keyboard | Hardware | On-screen when no hardware keyboard is attached | On-screen |
| Window buttons | Yes | No | No |

### How the mode is chosen

- **Per screen, not per session.** A phone plugged into a monitor keeps phone mode on its own screen and shows desktop mode on the monitor.
- **Default from the device.** Screen size and touch support set the starting mode, and a convertible follows its tablet-mode switch.
- **Override in settings.** The user can force any mode.
- **Live.** A mode change rearranges running apps. Nothing restarts.

### What is shared

- **Unchanged:** the settings service, portal backend, notifications, style tokens, and every app.
- **Same process, second presentation:** the compositor swaps its policy module. The menu bar becomes the status bar. The dock becomes the app grid and the swipe-up dock.
- **New for these modes:** edge gestures and the app switcher in the compositor, the on-screen keyboard and rotation.

### What apps have to do

- **Layout.** Apps receive an ordinary resize. Cacao already provides `horizontalSizeClass`, and its `NavigationSplitView` and `TabView` adapt to it, so a well-built SwiftUI app needs no mode check.
- **Menus.** Apps export their menus in every mode. The shell decides whether to show them, so the tablet and phone difference needs no app change. Shortcuts still work in phone mode with a hardware keyboard.
- **Safe area.** The status bar is its own surface and reserves its space, so apps never draw under it. No screen cutouts are supported, so insets are plain top and bottom values. Letting an app draw under the bar, with Wi-Fi and battery shown over its own content, comes after the MVP.

### iOS and iPadOS apps on Perry

None of this has started, and the table still describes Perry on 2026-12-01.

What Perry does today, read from the repo on 2026-11-23:

| Area | Current behavior | File |
| --- | --- | --- |
| Idiom | Every iOS app reports phone. Only Mac Catalyst apps report pad or mac. | `PerryUIKit/Provider.swift` |
| Screen | The display's usable area, or a fixed iPhone or iPad size from `PERRY_UIKIT_SCREEN`. | `PerryUIKit/UIView.swift` |
| Menus | `UIKeyCommand` exists. `UIMenuBuilder` does not. | `PerryUIKit/Keyboard.swift` |

Changes:

- **Idiom from the app and the mode.** An app whose `UIDeviceFamily` includes iPad reports pad on a tablet or desktop screen. Everything else reports phone.
- **iPhone-only apps** fill the screen in phone mode and run in a fixed phone-size window in the other two modes.
- **iPad apps** get a resizable window in desktop mode and full screen or split in tablet mode.
- **Menus for iPad apps.** Implement `UIMenuBuilder` and the main menu system, then export the result through the same dbusmenu exporter as `NSMenu`. Titled `UIKeyCommand`s land in those menus. Phone-idiom apps export nothing and get the default app menu.
- **Status bar style and insets** come after the MVP, with the in-app status bar.

## Phases

Each phase ends with a test that can be run by hand. Perry work starts in phase 4 and runs alongside from there. CacaoWindowServer has been the default session since 2026-11-25, and sway is kept as a fallback session.

Until distro integration, the exit tests run in a Debian 13 VM. Each phase's state is as of 2026-12-01, and says what is written, not whether its exit test has passed.

**Rerun of 2026-12-07.** The exit tests of phases 1 to 8 were run again in the VM, which phase 9's exit asks for. All eight pass, two of them only after a fix the rerun called for. The session had no display: sway for phases 1 to 3 and CacaoWindowServer for 4 to 8, each started by `cacao-session`, driven by a virtual pointer and keyboard, and read from screenshots, the compositors' window lists and the logs. The Cacao apps were `CacaoDemo` and Contacts, the Mac app a small AppKit program built with the macOS 11 SDK's deployment target and run by Perry, and the GNOME apps Calculator and Text Editor from Flatpak.

| Phase | Result | What was seen |
|---|---|---|
| 1 | Passes, after a fix | The menu bar is a layer on the top edge and sway's workspace starts 28 points down. The session bus tests pass. CI's CMake job builds the four executables. |
| 2 | Passes | `CacaoDemo` moved by its title bar and narrowed by its edge under sway, in light and in dark; it also moves under CacaoWindowServer. |
| 3 | Passes, after the same fix | The menu bar, the dock and the desktop are up; Calculator and Clocks launch from the dock, and their icons switch between them. |
| 4 | Passes | The Mac app's File menu and `CacaoDemo`'s Catalog menu open in the bar and their items act in the app. The Mac window has no menu bar of its own. |
| 5 | Passes | Dark and back to light reached `CacaoDemo`, the Mac app and Flatpak's Calculator, with the same processes before and after. |
| 6 | Passes, after a fix | Import in Contacts, Open in the Mac app and Open in Flatpak's Text Editor all show Files' chooser. |
| 7 | Passes | No sway in the session. The Mac window has the system's title bar and moves by it, and the window server's log names each focused window's menu as the bar changes. |
| 8 | Passes | With effects off the shadows go, and the dock still launches and switches apps, windows still move, and menus still act. |

What the rerun found:

- **Under sway the shell was on sway's X server**, where the menu bar and the dock are ordinary windows and reserve nothing: SDL passes over sway's Wayland display for want of a protocol it likes, and only the window server's branch of `cacao-session` told it otherwise. The script now says so for both, which phases 1 and 3 needed.
- **The file chooser came up blank.** xdg-desktop-portal starts Files' chooser through D-Bus, which gave it the display but not the session's choice of Wayland, so it drew on the X server and showed nothing. The window server and sway's config now hand that choice to the services D-Bus starts, which phase 6 needed.
- **CI's package jobs had failed at their test step** since the polkit agent's helper tests, on a file still open for writing on Linux and on a path macOS lacks. The tests are fixed; the run for that fix had not finished when this was written.
- **The window server hands its display to D-Bus only with a seat**, so with no display the test session did that step itself, and had the D-Bus service files an install puts in place. An installed session on real hardware is phase 10's test.
- **Effects were turned off through the settings service.** The switch in the Settings app came later and was tried on its own: it turns the setting off and on.

1. **Foundations.** The shell repo scaffold, PureSwift/DBus wired into Cacao and Perry, layer-shell surfaces in `CacaoHost`, `app_id`, and the style token module.
    - Exit: a Cacao window anchors to the top edge under sway and reserves its space, a Swift test calls a method on the session bus, and the shell repo builds its four executables in CI.
    - State: written. CI builds the package on macOS and Linux, and the CMake build on Linux.
2. **Look.** Style package and borderless window chrome.
    - Exit: `CacaoDemo` runs with the new styles and a custom title bar that drags and resizes, in light and dark.
    - State: written.
3. **Shell under sway.** Dock with launchers and a window list, menu bar with clock and status area, and the desktop surface with wallpaper.
    - Exit: the session starts with the three surfaces, and apps launch and switch from the dock.
    - State: written, with apps' icons from the icon theme. Icons the themes have only as SVG are drawn where the system has gdk-pixbuf and librsvg's loader, and the distro build renders them otherwise. Left: Files' side of opening the trash.
4. **Global menus.** Menu export in Cacao, menu export in Perry, the menu bar's reader, and an interim way to find the focused app's menu by `app_id`.
    - Exit: a Cacao app and a loaded Mac app both show and operate their menus in the bar, and Perry hides its in-window bar.
    - State: written.
5. **Settings and portal.** Settings service, the portal Settings backend, its answers for GNOME setting reads, and live switching in Cacao and Perry.
    - Exit: flipping dark mode switches a Cacao app, a Mac app built with a 10.14 or later SDK, and a Flatpak GNOME app, with none of them restarted.
    - State: written, with a Settings app in swift-linux-core-apps.
6. **File manager.** Browsing, desktop icons, trash, mounts, and the portal file chooser.
    - Exit: Open in a Cacao app, a Mac app and a GNOME app all show the same dialog.
    - State: written. Left: the split view and thumbnails.
7. **Compositor.** Replaces sway: xdg-shell, layer-shell, server-side title bars, appmenu, the window list and the dock protocol.
    - Exit: the full session runs with no sway, Mac windows get system title bars, and the menu bar follows focus through the appmenu protocol.
    - State: written.
8. **Polish.** Shadows and blur, the minimize animation, Exposé and Spaces, notifications, dock badges and Perry status items.
    - Exit: effects can be turned off from settings, and the session stays usable with them off.
    - State: shadows, the effects setting, the minimize animation, Exposé, Spaces, notifications and dock badges are written. The effects switch is in the Settings app, the dock and menu bar are seen through, and corners are rounded and the bars' backdrop blurred in a build on SceneFX. Perry's dock menu, word badges, desktop entry and `NSUserNotificationCenter` are in MillerTechnologyPeru/Perry#617. Amphetamine runs with its status item, on MillerTechnologyPeru/Perry#627, and its notification that a session started is shown by the menu bar, on MillerTechnologyPeru/Perry#634: run on 2026-12-09 with its session notifications turned on in its preferences file. PCalc opens its window, menus and dock icon on the same branch; its keys' labels aren't drawn and its Functions menu is empty, for reasons not found. Neither it nor Amphetamine gives the dock a menu: each only names `applicationDockMenu:` through the delegate protocol, so the dock rightly shows its own two items for them. Transmission is the one that sets a dock menu, and it runs on MillerTechnologyPeru/Perry#636, which binds libcurl's variadic calls on arm64: run on 2026-12-10, its Pause All, Resume All and Speed Limit stand above the dock's own items, and Speed Limit chosen there is ticked when the menu opens again. Its badge was run on 2026-12-10 on MillerTechnologyPeru/Perry#638, with a torrent fed by a web seed on the same machine: the transfer runs to its end with its progress bar drawn, the menu bar shows Download Complete, and with another app in front when it ends the dock icon has a badge of 1, the downloads finished while Transmission was away. That took NSGradient's colors and locations, without which Transmission stopped at its first transfer, and a window that isn't main while its app isn't active. The rates Transmission draws on its icon while a transfer runs are a view of its own on the dock tile: on MillerTechnologyPeru/Perry#643 Perry draws that view into a picture and sends it with the launcher entry as `x-icon-png`, and the dock shows it in place of the icon. Run on 2026-12-10, the icon shows the download rate and follows it, once Transmission's badge artwork was decoded on a Mac with Perry's `Scripts/extract-assets.sh`, since its asset catalog keeps it as deepmap2, which Perry doesn't decode. Found on the way: Perry ends an app when its last window closes, which a Mac doesn't, and the dock dropped a running app that had no window. The dock now keeps one whose launcher entry is still on the bus, with its mark, badge and menu: a click on such an icon calls the app's `org.freedesktop.Application.Activate`, and launches it from its desktop entry if it doesn't answer. On MillerTechnologyPeru/Perry#645 Perry keeps an app running with no window on Cacao's desktop, sends its launcher entry once it has launched, and answers Activate by asking its delegate to reopen: run on 2026-12-10, Transmission's window closed leaves it in the dock with its transfer going on, and a click on its icon brings the window back. On MillerTechnologyPeru/Perry#655 the running app owns its ID as its name on the session bus, and a second launch calls Activate on that name and ends: run on 2026-12-11, Transmission launched again with its window closed brings the first one's window back and leaves one icon in the dock. The same branch gives a document app reopened with no window an untitled document, which hasn't been run with one. On MillerTechnologyPeru/Perry#660 a second launch with files to open passes them to the first through `org.freedesktop.Application.Open`, which goes to the document controller or, for an app with no document types, its delegate: run on 2026-12-11, Transmission launched again with a second torrent lists two transfers in the one running. Both were then run with TextMate, which keeps its documents itself, and took three fixes on MillerTechnologyPeru/Perry#667: its delegate is asked for an untitled file on reopen, `replyToOpenOrPrint:` is there for it to send, and key-value observing drops its link to an object that is deallocated. Run on 2026-12-11, a click on TextMate's dock icon with its window closed opens an untitled document, and launched again with a file the one running shows it. An app that sends no launcher entry is kept too where it owns its `app_id` as a bus name, as GTK and KDE apps do: once it has shown a window the dock gives it an entry with nothing on it, which goes when the name does. Run on 2026-12-12 with a GTK app that holds itself open: its window closed leaves its icon marked as running, and a click opens a window again. An app that owns no such name is kept by its connection to the compositor: the private dock protocol, at version 2, tells the dock each `app_id` whose client has shown a window and is still connected, and when its last client goes. Run on 2026-12-12 with the same GTK app kept off the bus: its window closed leaves its icon, a click launches it from its desktop entry, and one that ends with its last window loses its icon. An X11 app's windows all come through the X server's one client, so the compositor keeps it by the process its window names, until that ends. Run on 2026-12-12 with the same GTK app on X11, given a class its desktop entry names: its window closed leaves its icon, and one that ends with its last window loses it. An app the dock has no desktop entry for isn't kept, since it has no name or icon to show. Transmission's window buttons changing ends between runs was the test session, which had no portal configuration, so GNOME's settings backend answered with its own button layout when it started in time; with `Data/cacao.portal` and `Data/cacao-portals.conf` in place the buttons are Cacao's. With the badge, everything the phase lists has been run with a shipping Mac app.
9. **Desktop completion.** Login and lock screen, a polkit agent, and network, Bluetooth and power controls in the menu bar and settings.
    - Exit: the desktop session needs none of the distro's stand-in tools, and every exit test from phases 1 to 8 still passes.
    - State: written. The lock screen is written, and the compositor locks the session for it; the menu bar is the polkit agent and has the power modes, Wi-Fi and Bluetooth. The login screen is written, for greetd. The Settings app in swift-linux-core-apps has Wi-Fi, Bluetooth with pairing, and Power: the battery, the power mode, and when the screens turn off and lock. With that, everything the phase lists is written. The exit tests of phases 1 to 8 were run again on 2026-12-07 and pass, as the note above the phases records. Not yet shown: Wi-Fi and Bluetooth against real hardware, which the VM has none of, and greetd itself. The system menu already has Sleep, Restart, Shut Down and Log Out, and the menu bar shows the battery and the network without controlling them.
10. **Distro integration.** Packages for the shell, PureSwift/DBus and the built-in apps, a current Cacao package, a session bus and xdg-desktop-portal in the image, the session entry, the elementary icon package with its PNGs rendered at build time, and a pass on the iBook G4 with effects off.
    - Exit: the image boots to the Cacao session, every exit test from phases 1 to 9 passes on it, and the session is usable on the iBook G4.
    - State: packaged. buildroot-ports has packages for the shell (`cacao-shell`), PureSwift/DBus and Socket (`swift-dbus`, `swift-socket`), the core apps (`core-apps`), a current Cacao, greetd for the login screen, and xdg-desktop-portal, and swift-linux has a `cacao` frontend that puts them in an image in place of sway, with XWayland and polkit. An x86_64 image with it was built by CI on 2026-12-12, run 48980925401 of swift-linux's Build Images; the keymaps libxkbcommon needs and a getty for tty1 when greetd stands down were added after. The elementary icon theme, rendered to PNG at build time at 1× and 2×, with its symbolic icons at four sizes, is in MillerTechnologyPeru/buildroot-ports#14: the rendering was run in a Debian container, and the dock in the VM finds its icons, but the package hasn't been built by Buildroot. `cacao-shell` is pinned to `dfe453a`, before the dock's keeping of windowless apps. Not yet shown: the image booted to the Cacao session, the exit tests of phases 1 to 9 on it, and the iBook G4.
11. **Tablet mode.** Form factor in the settings service, per-screen window policy, full-screen and split windows, a status bar that reveals app menus, a swipe-up dock, the app grid, and the on-screen keyboard.
    - Exit: on a touch Chromebook, switching to tablet mode rearranges running apps without restarting them, and an iPad app on Perry shows its menus on a swipe from the top edge.
    - State: not started.
12. **Phone mode.** Single-app policy, gesture navigation, the app switcher and rotation.
    - Exit: on a phone-size screen, a Cacao app and an iPhone app on Perry both run full screen, and the home gesture and app switcher work.
    - State: not started.

Desktop is finished before anything else starts. No tablet or phone work begins until phase 10 passes. The only allowance made earlier is structural: window policy is its own module inside the compositor, so the later modes add a module instead of rewriting it. The settings service also holds each screen's form factor already.

## Risks

| Risk | Why it matters | Containment |
| --- | --- | --- |
| Compositor on wlroots from Swift | wlroots changes its API between releases, and its listener pattern is awkward to call from Swift. | Keep the glue in a small C shim, pin one wlroots release, 0.18, and keep sway as a fallback session. |
| Layer-shell through SDL3 | SDL does not deliver size changes for roleless surfaces. | `CacaoWayland` owns the layer-surface configure events and resizes the SDL window itself. |
| Global menu coverage | Only Cacao, Perry and KDE or Qt apps export menus. GNOME apps have none to export. | The default app menu covers everything else, so the bar is never empty. |
| Performance on the iBook G4 | Blur and shadows are costly on a Radeon 9550, and the SwiftUI graph adds per-update work. | Effects default to off on PowerPC. The dock is measured on the G4 in phase 10, since nothing runs on PowerPC before the distro packages the desktop. |
| Scope creep | A desktop also needs a lock screen, login, a polkit agent, and network, Bluetooth and power controls. | They are phase 9, after the core desktop works. The distro keeps its current tools until then. |
| Distro integration last | Until phase 10 the desktop runs only in an arm64 VM with a virtual GPU. Problems that need the real image, real graphics drivers or PowerPC stay hidden until then. | The CMake build that Buildroot will use is built in CI on every change, and effects are already off by default on PowerPC. |
| Dependencies followed by branch | The shell follows Cacao's `develop` branch, so a change there can break its build, as Silica's new drawing API did on 2026-11-25 when Silica was followed by branch too. | DBus, Silica and SDL are taken by release, and `Package.resolved` is kept in the repo, so Cacao moves only when the shell updates it. Move Cacao to a release once it has one. |
| Protocol churn for menus | KDE has a draft to replace its appmenu protocol with a standard XDG one. | Isolate the window-to-menu link in one module on each side, so swapping it is a small change. |
| Look too close to Apple's | Shipping Apple's icons, wallpaper or names would be a problem. | Original or openly licensed artwork and original names throughout. |
| Touch input and on-screen keyboard | Gestures, the input-method protocols and a keyboard are each sizeable, and nothing in phases 1 to 10 exercises them. | Tablet mode comes after desktop and works with a hardware keyboard first. The on-screen keyboard is its own milestone. |
| Phone hardware | Mainline Linux supports few phones, and each needs board work in the distro. | Phone mode is developed and tested on a phone-size screen before any device is chosen. |

## Decisions

Twelve choices were settled on 2026-11-23, and one more on 2026-12-01. One remains open.

### Settled

| Decision | Choice | What it changes |
| --- | --- | --- |
| Repo layout | One shell repo, swift-linux-shell, for the compositor, menu bar, dock and settings service. The file manager has its own. | The private dock protocol lives beside both of its ends. |
| D-Bus library | PureSwift/DBus | It is pure Swift and already has an object server, exported objects, signals and name ownership. Phase 1 wires it in instead of writing a client. |
| Stand-in compositor | sway | Already in the distro. Its config floats every window, so behavior stays close to the final desktop. It is a fallback session now that CacaoWindowServer runs the default one. |
| Command key for Mac apps | Super, the Windows logo key | Mac shortcuts match their menu glyphs. Perry keeps Control on other desktops. |
| GNOME apps | Flatpak only | GTK, dconf and the GNOME schemas stay off the base image. The settings service answers GNOME setting reads through the portal and keeps no GSettings store. |
| Names | Every component's codename starts with Cacao | CacaoWindowServer for the compositor, then CacaoDock, CacaoMenuBar, CacaoFiles and CacaoSettings. The compositor is not CacaoCompositor because the Cacao package already has a library by that name. |
| First touch hardware | Touch Chromebooks | Tablet mode is developed on real devices. Phone mode still starts on a phone-size screen. |
| Tablet windowing | Full-screen apps with split screen | No floating windows and no window buttons in tablet mode. |
| Status bar and insets | A self-contained status bar, and no screen cutouts | The bar is its own surface and reserves its space, so insets are plain top and bottom values. An in-app status bar, with Wi-Fi and battery drawn over the app's own content, comes after the MVP. |
| Artwork | elementary's icon theme first, GNOME's Adwaita as the fallback | The elementary icons are GPL-3.0, so they ship as their own package with their license and are loaded by name at runtime. Their distributor logo is replaced, and the elementary name is not used. Cacao gains icon theme lookup. |
| Order of modes | Desktop is fully complete before tablet or phone work starts | A new phase 9 finishes the desktop: login, lock screen, polkit agent, and network, Bluetooth and power controls. Tablet and phone follow distro integration, as phases 11 and 12. |
| Distro integration | Last of the desktop work, as phase 10, settled on 2026-12-01 | The desktop is developed and tested in a Debian 13 VM until then. The pass on the iBook G4 moves from phase 8 to phase 10, and tablet mode's test on a Chromebook waits for it. |

### Still open

| Decision | Options | Recommendation |
| --- | --- | --- |
| Third-party look | Only built-in apps use the style, or every Cacao app does by default | Default for every Cacao app, with the stock styles still selectable. Cacao works this way today, so settling it the other way means a change there. |

## References

- [xdg-desktop-portal Settings interface](https://flatpak.github.io/xdg-desktop-portal/docs/doc-org.freedesktop.portal.Settings.html)
- [KDE appmenu Wayland protocol](https://wayland.app/protocols/kde-appmenu)
- [Proposed standard replacement for the appmenu protocol](https://gitlab.freedesktop.org/wayland/wayland-protocols/-/merge_requests/52)
- [SceneFX](https://github.com/wlrfx/scenefx)
- [SDL3 on Wayland, including roleless surfaces](https://wiki.libsdl.org/SDL3/README-wayland)
- [elementary OS](https://elementary.io)
- [PureSwift/Cacao](https://github.com/PureSwift/Cacao) and [MillerTechnologyPeru/Perry](https://github.com/MillerTechnologyPeru/Perry), both read on 2026-11-23 and again on 2026-12-01
