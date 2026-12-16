// swift-tools-version:6.4
import PackageDescription

/// The Cacao desktop shell for Linux.
///
/// See `Documentation/Plan.md` for the architecture. In short:
///
/// - `CacaoWindowServer`: the compositor. Window policy in Swift, over
///   wlroots through the `CWLRoots` shim.
/// - `CacaoMenuBar`: the menu bar, and the status bar in tablet and phone
///   modes.
/// - `CacaoDock`: the dock, the app grid and launcher entries.
/// - `CacaoSettings`: the settings daemon and portal backend.
/// - `CacaoLockScreen`: the lock screen.
/// - `CacaoScreenshot`: screenshots, and the overlay that chooses them.
/// - `CacaoLogin`: the login screen, greetd's greeter.
/// - `CacaoCursorTheme`: makes the cursor theme from its drawings, when
///   the shell is built.
/// - `CacaoShellKit`: what the four share: form factor, desktop entries,
///   D-Bus names and settings, and the Swift side of the dock protocol.
/// - `CacaoDrawing`: the desktop's own vector drawings: reading them,
///   drawing them at a size, and cursor files.
/// - `CWLRoots`: the C shim over wlroots, with the protocol handlers.
/// - `CShellProtocols`: code generated from protocol XML.
/// - `CToplevelList`: the dock's client of the compositor's window list.
/// - `CDockClient`: the dock's client of the private dock protocol.
/// - `CVolume`: the menu bar's client of the sound server.
/// - `CPAM`: the lock screen's check of a password, through PAM.
///
/// The compositor and its C targets build on Linux only. One wlroots
/// release is pinned here: 0.18, or 0.20 with SceneFX, which is for that
/// one. The CMake build takes either.
let package = Package(
    name: "CacaoShell",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "CacaoShellKit",
            targets: ["CacaoShellKit"]
        ),
        .executable(
            name: "CacaoMenuBar",
            targets: ["CacaoMenuBar"]
        ),
        .executable(
            name: "CacaoDock",
            targets: ["CacaoDock"]
        ),
        .executable(
            name: "CacaoSettings",
            targets: ["CacaoSettings"]
        ),
        .executable(
            name: "CacaoLockScreen",
            targets: ["CacaoLockScreen"]
        ),
        .executable(
            name: "CacaoLogin",
            targets: ["CacaoLogin"]
        ),
        .executable(
            name: "CacaoScreenshot",
            targets: ["CacaoScreenshot"]
        ),
        .executable(
            name: "CacaoCursorTheme",
            targets: ["CacaoCursorTheme"]
        )
    ] + compositorProducts,
    dependencies: [
        .package(
            url: "https://github.com/PureSwift/Cacao.git",
            branch: "develop"
        ),
        .package(
            url: "https://github.com/PureSwift/DBus.git",
            from: "0.3.1"
        ),
        .package(
            url: "https://github.com/PureSwift/Silica.git",
            from: "3.1.0"
        ),
        .package(
            url: "https://github.com/apple/swift-argument-parser.git",
            from: "1.5.0"
        ),
        .package(
            url: "https://github.com/PureSwift/SDL.git",
            from: "3.3.0"
        )
    ],
    targets: [
        .target(
            name: "CacaoShellKit",
            dependencies: [
                .product(
                    name: "DBus",
                    package: "DBus"
                ),
                // Apps' and status items' icons.
                .product(
                    name: "CacaoIconTheme",
                    package: "Cacao"
                )
            ],
            exclude: ["CMakeLists.txt"]
        ),
        .executableTarget(
            name: "CacaoMenuBar",
            dependencies: [
                "CacaoShellKit",
                .product(
                    name: "CacaoSDL",
                    package: "Cacao"
                ),
                .product(
                    name: "CacaoDBusMenu",
                    package: "Cacao"
                ),
                .product(
                    name: "DBus",
                    package: "DBus"
                ),
                // The focused window, from the compositor's window list.
                .target(
                    name: "CToplevelList",
                    condition: .when(platforms: [.linux])
                ),
                // The volume, from the sound server.
                "CVolume",
                .product(
                    name: "CacaoHost",
                    package: "Cacao",
                    condition: .when(platforms: [.linux])
                )
            ],
            exclude: ["CMakeLists.txt"]
        ),
        .executableTarget(
            name: "CacaoDock",
            dependencies: [
                "CacaoShellKit",
                // The trash's icon.
                "CacaoDrawing",
                .product(
                    name: "CacaoSDL",
                    package: "Cacao"
                ),
                // Apps' dock menus.
                .product(
                    name: "CacaoDBusMenu",
                    package: "Cacao"
                ),
                // The compositor's window list, polled from the app's loop.
                .target(
                    name: "CToplevelList",
                    condition: .when(platforms: [.linux])
                ),
                // Minimize targets and Exposé, on the Wayland connection
                // and surface SDL made for the dock's window.
                .target(
                    name: "CDockClient",
                    condition: .when(platforms: [.linux])
                ),
                .product(
                    name: "SDL3Swift",
                    package: "SDL",
                    condition: .when(platforms: [.linux])
                ),
                .product(
                    name: "CacaoHost",
                    package: "Cacao",
                    condition: .when(platforms: [.linux])
                )
            ],
            exclude: ["CMakeLists.txt"]
        ),
        // The dock's client of the private dock protocol. Elsewhere than
        // Linux it compiles to stubs.
        .target(
            name: "CDockClient",
            exclude: ["protocol", "CMakeLists.txt"],
            linkerSettings: [
                .linkedLibrary("wayland-client", .when(platforms: [.linux]))
            ]
        ),
        // The menu bar's client of the sound server, over PulseAudio's
        // protocol. Elsewhere than Linux it compiles to stubs.
        .target(
            name: "CVolume",
            exclude: ["CMakeLists.txt"],
            linkerSettings: [
                .linkedLibrary("pulse", .when(platforms: [.linux]))
            ]
        ),
        .executableTarget(
            name: "CacaoLockScreen",
            dependencies: [
                // Whether a password is the user's.
                "CPAM",
                "CacaoShellKit",
                .product(
                    name: "CacaoSDL",
                    package: "Cacao"
                )
            ],
            exclude: ["CMakeLists.txt"]
        ),
        .executableTarget(
            name: "CacaoLogin",
            dependencies: [
                // greetd, and who and what to log in to.
                "CacaoShellKit",
                .product(
                    name: "CacaoSDL",
                    package: "Cacao"
                ),
                .product(
                    name: "DBus",
                    package: "DBus"
                )
            ],
            exclude: ["CMakeLists.txt"]
        ),
        // The lock screen's check of a password, through PAM. Elsewhere
        // than Linux it compiles to stubs.
        .target(
            name: "CPAM",
            exclude: ["CMakeLists.txt"],
            linkerSettings: [
                .linkedLibrary("pam", .when(platforms: [.linux]))
            ]
        ),
        // The dock's client of wlr-foreign-toplevel-management. Elsewhere
        // than Linux it compiles to stubs.
        .target(
            name: "CToplevelList",
            exclude: ["protocol", "CMakeLists.txt"],
            linkerSettings: [
                .linkedLibrary("wayland-client", .when(platforms: [.linux]))
            ]
        ),
        .executableTarget(
            name: "CacaoSettings",
            dependencies: [
                "CacaoShellKit",
                .product(
                    name: "DBus",
                    package: "DBus"
                )
            ],
            exclude: ["CMakeLists.txt"]
        ),
        // Run when the shell is built, to make the cursor theme from the
        // drawings in Data/cursors.
        // Screenshots: the shortcuts' overlay and its tool, for the
        // shell, the screenshot portal and scripts.
        .executableTarget(
            name: "CacaoScreenshot",
            dependencies: [
                "CacaoShellKit",
                .product(
                    name: "ArgumentParser",
                    package: "swift-argument-parser"
                ),
                .product(
                    name: "Cacao",
                    package: "Cacao"
                ),
                .product(
                    name: "CacaoSDL",
                    package: "Cacao"
                ),
                .product(
                    name: "DBus",
                    package: "DBus"
                ),
                .product(
                    name: "Silica",
                    package: "Silica"
                ),
                .product(
                    name: "SilicaCairo",
                    package: "Silica"
                )
            ],
            exclude: ["CMakeLists.txt"]
        ),
        .executableTarget(
            name: "CacaoCursorTheme",
            dependencies: [
                "CacaoDrawing"
            ],
            exclude: ["CMakeLists.txt"]
        ),
        // Depends on nothing, so the cursor theme can be made before
        // anything else is built or installed.
        .target(
            name: "CacaoDrawing",
            exclude: ["CMakeLists.txt"]
        ),
        // A private dbus-daemon for the tests.
        .target(
            name: "ShellTestSupport",
            dependencies: [
                .product(
                    name: "DBus",
                    package: "DBus"
                )
            ],
            path: "Tests/ShellTestSupport"
        ),
        .testTarget(
            name: "CacaoSettingsTests",
            dependencies: [
                "CacaoSettings",
                "CacaoShellKit",
                "ShellTestSupport",
                .product(
                    name: "DBus",
                    package: "DBus"
                )
            ]
        ),
        .testTarget(
            name: "CPAMTests",
            dependencies: [
                "CPAM"
            ]
        ),
        .testTarget(
            name: "CacaoDrawingTests",
            dependencies: [
                "CacaoDrawing"
            ]
        ),
        .testTarget(
            name: "CacaoShellKitTests",
            dependencies: [
                "CacaoShellKit",
                "ShellTestSupport",
                .product(
                    name: "DBus",
                    package: "DBus"
                )
            ]
        )
    ] + compositorTargets
)

// MARK: - Compositor

// The compositor needs wlroots and libwayland-server, so it builds on Linux
// only.
#if os(Linux)
/// Whether the compositor draws through SceneFX in place of wlroots' scene
/// API, for rounded corners and blur: so when `CACAO_SCENEFX` is set while
/// building. SceneFX isn't in Debian, and draws with OpenGL ES only, so
/// the plain scene API stays the default.
var usesSceneFX: Bool { Context.environment["CACAO_SCENEFX"] != nil }

var compositorProducts: [Product] {
    [
        .executable(
            name: "CacaoWindowServer",
            targets: ["CacaoWindowServer"]
        )
    ]
}
var compositorTargets: [Target] {
    [
        .executableTarget(
            name: "CacaoWindowServer",
            dependencies: [
                "CacaoShellKit",
                "CWLRoots",
                .product(
                    name: "DBus",
                    package: "DBus"
                ),
                // Title bars, drawn as Cacao draws its own.
                .product(
                    name: "CacaoTokens",
                    package: "Cacao"
                ),
                // And in the desktop's appearance, from the settings portal.
                .product(
                    name: "CacaoDBus",
                    package: "Cacao"
                ),
                .product(
                    name: "CacaoRender",
                    package: "Cacao"
                ),
                .product(
                    name: "Silica",
                    package: "Silica"
                ),
                .product(
                    name: "SilicaCairo",
                    package: "Silica"
                )
            ],
            exclude: ["CMakeLists.txt"]
        ),
        .target(
            name: "CWLRoots",
            // SceneFX first: it has the scene API's names, and the one
            // linked first is the one used.
            dependencies: (usesSceneFX ? ["CSceneFXSystem"] : []) + [
                "CWLRootsSystem",
                "CShellProtocols"
            ],
            exclude: ["CMakeLists.txt"],
            cSettings: [
                .define("WLR_USE_UNSTABLE")
            ] + (usesSceneFX ? [.define("CACAO_SCENEFX")] : []),
            linkerSettings: [
                .linkedLibrary("wayland-server"),
                .linkedLibrary("xkbcommon"),
                // Mice and touchpads, set by the settings.
                .linkedLibrary("input"),
                // The regions of a screen, when a window or it is copied.
                .linkedLibrary("pixman-1"),
                // The shadow's falloff.
                .linkedLibrary("m")
                // Whether there is a GPU for SceneFX is asked of EGL.
            ] + (usesSceneFX ? [.linkedLibrary("EGL"), .linkedLibrary("gbm")] : [])
        ),
        // wlroots' include and library paths, from pkg-config.
        .systemLibrary(
            name: "CWLRootsSystem",
            pkgConfig: usesSceneFX ? "wlroots-0.20" : "wlroots-0.18",
            providers: [
                .apt(["libwlroots-0.18-dev"])
            ]
        ),
        .target(
            name: "CShellProtocols",
            exclude: ["protocol", "CMakeLists.txt"]
        )
    ] + (usesSceneFX ? [
        // SceneFX's include and library paths, from pkg-config.
        .systemLibrary(
            name: "CSceneFXSystem",
            pkgConfig: "scenefx-0.5"
        )
    ] : [])
}
#else
var compositorProducts: [Product] { [] }
var compositorTargets: [Target] { [] }
#endif
