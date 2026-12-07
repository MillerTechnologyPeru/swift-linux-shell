//
//  PasswordCheck.swift
//  CacaoLockScreen
//
//  Whether a password is the user's, as the system's PAM setup says.
//

import CPAM
import Foundation

enum PasswordCheck {

    /// The lock screen's own PAM service, which the shell installs.
    static let ownService = "cacao-lockscreen"

    /// The PAM service asked: the lock screen's own where it's installed,
    /// and otherwise the one for logging in at a console, which every
    /// system has.
    static var service: String {
        let directories = ["/etc/pam.d", "/usr/lib/pam.d", "/usr/local/etc/pam.d"]
        let isInstalled = directories.contains {
            FileManager.default.fileExists(atPath: $0 + "/" + ownService)
        }
        return isInstalled ? ownService : "login"
    }

    /// Checks a password for whoever runs the lock screen. It takes a
    /// while, more so for a wrong one, so it's done off the main thread.
    static func check(_ password: String) async -> Bool {
        let service = service
        return await Task.detached {
            let result = cpam_check_password(service, nil, nil, password)
            if result != 0 {
                print("[CacaoLockScreen] Not unlocked: \(String(cString: cpam_error_message(result)))")
            }
            return result == 0
        }.value
    }
}
