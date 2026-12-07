//
//  pam.c
//  CPAM
//

#include "CPAM.h"

#if defined(__linux__)

#include <pwd.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <security/pam_appl.h>

/// Answers PAM's questions: the password to whatever it asks for, and
/// nothing to what it only says.
static int converse(int count, const struct pam_message **messages, struct pam_response **responses, void *data) {
    const char *password = data;
    if (count <= 0 || count > PAM_MAX_NUM_MSG) {
        return PAM_CONV_ERR;
    }
    // PAM frees the answers.
    struct pam_response *answers = calloc((size_t)count, sizeof(*answers));
    if (!answers) {
        return PAM_BUF_ERR;
    }
    for (int index = 0; index < count; index++) {
        int style = messages[index]->msg_style;
        if (style != PAM_PROMPT_ECHO_OFF && style != PAM_PROMPT_ECHO_ON) {
            continue;
        }
        answers[index].resp = strdup(password);
        if (!answers[index].resp) {
            for (int made = 0; made < index; made++) {
                free(answers[made].resp);
            }
            free(answers);
            return PAM_BUF_ERR;
        }
    }
    *responses = answers;
    return PAM_SUCCESS;
}

int cpam_check_password(const char *service, const char *directory, const char *user, const char *password) {
    if (!service || !password) {
        return PAM_SYSTEM_ERR;
    }
    if (!user) {
        struct passwd *entry = getpwuid(getuid());
        if (!entry) {
            return PAM_USER_UNKNOWN;
        }
        user = entry->pw_name;
    }
    struct pam_conv conversation = { .conv = converse, .appdata_ptr = (void *)password };
    pam_handle_t *handle = NULL;
    int result = directory
        ? pam_start_confdir(service, user, &conversation, directory, &handle)
        : pam_start(service, user, &conversation, &handle);
    if (result != PAM_SUCCESS) {
        return result;
    }
    result = pam_authenticate(handle, 0);
    pam_end(handle, result);
    return result;
}

const char *cpam_error_message(int result) {
    if (result == CPAM_UNAVAILABLE) {
        return "There's no PAM on this system";
    }
    return pam_strerror(NULL, result);
}

#else

int cpam_check_password(const char *service, const char *directory, const char *user, const char *password) {
    return CPAM_UNAVAILABLE;
}

const char *cpam_error_message(int result) {
    return "There's no PAM on this system";
}

#endif
