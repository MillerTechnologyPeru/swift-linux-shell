# swift-linux-shell

Mobile and Desktop Shell for Swift Linux.

The Cacao desktop: a compositor, menu bar, dock and settings service, written in Swift and drawn with [Cacao](https://github.com/PureSwift/Cacao)'s SwiftUI. See [Documentation/Plan.md](Documentation/Plan.md) for the plan.

## Layout

| Target | Kind | Contents |
| --- | --- | --- |
| `CacaoWindowServer` | Executable | The compositor: window policy in Swift over wlroots (Linux only) |
| `CacaoMenuBar` | Executable | The menu bar, with apps' notifications and polkit's password dialog, and the status bar in tablet and phone modes |
| `CacaoDock` | Executable | The dock, the app grid and launcher entries |
| `CacaoSettings` | Executable | The settings daemon and portal backend |
| `CacaoLockScreen` | Executable | The lock screen: it locks the session, and unlocks it for the user's password |
| `CacaoLogin` | Executable | The login screen: greetd's greeter, run through `cacao-greeter` |
| `CacaoShellKit` | Library | Form factor, desktop entries and the live list of them, launching apps, D-Bus names and settings, and the Swift side of the dock protocol |
| `CacaoDrawing` | Library | The desktop's own drawings: SVG paths read into shapes, drawn to pixels, and written as Xcursor files. It needs only Foundation |
| `CacaoCursorTheme` | Executable | A build tool that makes the Cacao cursor theme from `Data/cursors` |
| `CWLRoots` | C target | The thin C shim over wlroots |
| `CShellProtocols` | C target | Code generated from protocol XML by `Scripts/generate-protocols.sh` |
| `CToplevelList` | C target | The dock's client of the compositor's window list (wlr-foreign-toplevel-management) |
| `CDockClient` | C target | The dock's client of the private dock protocol: minimize targets, Exposé and pictures of windows |
| `CVolume` | C target | The menu bar's client of the sound server, over PulseAudio's protocol |
| `CPAM` | C target | The lock screen's check of a password, through PAM |

- `Protocols/` holds the private dock and status item protocols, and the third-party protocol XML the generated code comes from.
- `Data/` holds the portal registration, the D-Bus service files, the session script and its entries, the login screen's script for greetd, the lock screen's PAM service, and the sway config for the fallback session.

## Building

On Debian 13:

```sh
sudo apt install libwlroots-0.18-dev libwayland-dev libxkbcommon-dev libpulse-dev libpam0g-dev
swift build
```

SDL3 is needed for the menu bar and dock, as for Cacao. The menu bar's volume needs PulseAudio's client library, and a sound server that speaks its protocol, such as PipeWire with pipewire-pulse. X11 apps need wlroots built with XWayland, as Debian's is, and `Xwayland` installed; without them the compositor runs Wayland apps only. The CMake build takes wlroots 0.20 (Buildroot's) or 0.18 (Debian 13's); the SwiftPM build is on 0.18.

The Cacao session runs on `CacaoWindowServer` (`cacao-session`). Sway, the stand-in compositor from before it, stays as a fallback session, Cacao (sway), which runs `cacao-session --sway` with `Data/sway/config`. In the Cacao session, Control-Alt-F1 to F12 switch VTs. The session's shortcuts are the Mac's, with Super as Command, and can be changed or added to in Settings: Super-Shift-Q asks to log out, Super-Alt-Shift-Q logs out without asking, Control-Super-Q locks the screen, and Super-Alt-Escape opens Force Quit. Super-Tab switches to the app used before, and with Super held shows the open apps to pick from: Tab and the arrows move along them, Shift-Tab moves back, and Escape stays with the app there was. Super-Space opens and closes the app grid, every installed app with a search field, which the dock's Apps icon opens too. Control-Space types in the next keyboard layout when the settings have more than one. The keyboard's volume and brightness keys show the level above the dock as they change it, and Control Center, in the menu bar, has both with Wi-Fi, Bluetooth, Do Not Disturb, the dark style and Night Light. The screens turn off and lock after the settings' idle delay, five minutes at first, and come back on with a key or the pointer; the screen also locks before the system menu's Sleep. The menu bar's system menu has the same actions, and Sleep, Restart and Shut Down.

Logging in is through [greetd](https://sr.ht/~kennylevinsen/greetd/), with `CacaoLogin` as its greeter. In greetd's `config.toml`:

```toml
[default_session]
command = "cacao-greeter"
user = "greeter"
```

`cacao-greeter` runs the login screen in a window server of its own, which ends once someone has logged in. The login screen offers the sessions in `/usr/share/wayland-sessions` and `/usr/local/share/wayland-sessions`.

The menu bar also runs on an X11 session, under a window manager that follows EWMH (Openbox, Xfwm, KWin and the like): it's a dock along the top of the screen that keeps windows below it, and follows focus through the window manager's `_NET_ACTIVE_WINDOW`. It shows the focused app's menu from the window's `_KDE_NET_WM_APPMENU_*` properties, the menu registrar, or the bus name made from the window's class, and the status items of the session's StatusNotifierItems.

The compositor can also be run nested in another Wayland or X11 session:

```sh
swift run CacaoWindowServer -s foot
```

### Rounded corners and blur

Windows have rounded corners, and the desktop is blurred behind the dock, the menu bar, the grid of apps, the app switcher and the volume's display, when the compositor is built on [SceneFX](https://github.com/wlrfx/scenefx), which takes the place of wlroots' scene API. It is optional and off by default: SceneFX isn't in Debian, and draws with OpenGL ES on a GPU only. Release 0.5 is the one used, which needs wlroots 0.20.

```sh
# wlroots 0.20 and SceneFX 0.5, built with meson and installed to a prefix
export PKG_CONFIG_PATH=<prefix>/lib/<triple>/pkgconfig
CACAO_SCENEFX=1 swift build --product CacaoWindowServer
```

The CMake build takes `-DCACAO_SHELL_SCENEFX=ON`, and then makes two compositors: `CacaoWindowServer` as before, with square corners and nothing blurred, and `CacaoWindowServerEffects`. The first runs the second where it is installed, and the second hands back to the first on a machine with no GPU, so a session always starts `CacaoWindowServer`. `WLR_RENDERER=pixman` keeps to the first, and `WLR_RENDERER_ALLOW_SOFTWARE=1` draws the effects with the processor.

The desktop's effects setting turns both off, and `blur` in `org.pureswift.cacao.effects` only the blur. Effects are on by default, except on PowerPC, and the blur is off until it's turned on, in Settings under Appearance.

### CMake

A CMake build sits beside SwiftPM, as in Cacao, for system images such as Buildroot. It installs the executables, `CacaoShellKit` beside Cacao's libraries in the Swift resource directory, and the session's data files. Cacao and PureSwift/DBus must be where the compiler finds them; `.github/scripts/build-cmake-dependencies.sh` builds both into one directory:

```sh
.github/scripts/build-cmake-dependencies.sh "$PWD/dependencies"
cmake -B build -G Ninja -DCMAKE_Swift_FLAGS="-I $PWD/dependencies -L $PWD/dependencies"
cmake --build build
cmake --install build
```

`CACAO_SHELL_BUILD_APPS=OFF` leaves out the menu bar and dock, and `CACAO_SHELL_BUILD_COMPOSITOR=OFF` the compositor.

The build runs `CacaoCursorTheme` to make the Cacao cursor theme, and installs it in `share/icons/Cacao`. A cross build can't run the tool and leaves the theme out; make it on the build machine with `swift run CacaoCursorTheme Data/cursors <folder>/Cacao`.
