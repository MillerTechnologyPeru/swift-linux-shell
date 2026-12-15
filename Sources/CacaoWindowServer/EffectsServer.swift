//
//  EffectsServer.swift
//  CacaoWindowServer
//
//  The choice between the two compositors a build with SceneFX installs.
//  SceneFX draws with OpenGL ES only, and an image may run on a machine that
//  hasn't got it. `CacaoWindowServer`, on wlroots alone, hands over to
//  `CacaoWindowServerEffects` beside it, which hands back when it can't draw.
//

#if os(Linux)
import CWLRoots
import Foundation

enum EffectsServer {

    static let name = "CacaoWindowServerEffects"

    static let plainName = "CacaoWindowServer"

    /// Set by the server with effects as it hands back, so it isn't started
    /// again.
    private static let refusedVariable = "CACAO_EFFECTS_SERVER_REFUSED"

    /// Becomes the server with effects, where it's installed and the session
    /// hasn't asked for a renderer it doesn't have. Returns when this process
    /// is the one to go on.
    static func handOver() {
        guard !cwl_has_effects_renderer() else { return }
        guard getenv(refusedVariable) == nil else {
            // Not for the apps this process starts.
            unsetenv(refusedVariable)
            return
        }
        let renderer = ProcessInfo.processInfo.environment["WLR_RENDERER"] ?? "auto"
        guard renderer == "auto" || renderer == "gles2" else { return }
        become(name)
    }

    /// Becomes the server without effects, once this one has failed to
    /// start. Returns when there isn't one.
    static func handBack() {
        guard cwl_has_effects_renderer(), executable?.lastPathComponent == name else { return }
        log("Going on without SceneFX")
        setenv(refusedVariable, "1", 1)
        become(plainName)
        unsetenv(refusedVariable)
    }

    private static var executable: URL? {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")).map { URL(fileURLWithPath: $0) }
    }

    /// Runs another executable of this one's directory in this process, with
    /// the same arguments.
    private static func become(_ name: String) {
        guard let path = executable?.deletingLastPathComponent().appendingPathComponent(name).path,
              FileManager.default.isExecutableFile(atPath: path) else { return }
        // The session bus would go on seeing this server on an inherited
        // connection, holding the name the next one needs.
        let descriptors = (try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/fd")) ?? []
        for descriptor in descriptors.compactMap({ Int32($0) }) where descriptor > STDERR_FILENO {
            _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        }
        var arguments = ([path] + CommandLine.arguments.dropFirst()).map { strdup($0) } + [nil]
        execv(path, &arguments)
        log("Could not run \(path): \(String(cString: strerror(errno)))")
        arguments.forEach { free($0) }
    }
}
#endif
