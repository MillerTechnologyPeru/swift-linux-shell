//
//  CPAM.h
//  CPAM
//
//  The lock screen's check of a password, through PAM: whatever the system
//  has set up to tell who someone is, such as the password file.
//

#ifndef CPAM_H
#define CPAM_H

#include <stdbool.h>

/// The result for a system with no PAM, as off Linux.
#define CPAM_UNAVAILABLE (-1)

/// Checks a password for a user, or for whoever runs this when `user` is
/// NULL, as a PAM service says to: a file by that name in `/etc/pam.d`, or
/// in `directory` when that's given, as tests do.
///
/// Returns 0 when the password is theirs, and PAM's error otherwise. It
/// can take seconds, as a wrong password is made to: call it off the main
/// thread.
int cpam_check_password(const char *service, const char *directory, const char *user, const char *password);

/// What a result of `cpam_check_password` means, in words.
const char *cpam_error_message(int result);

#endif
