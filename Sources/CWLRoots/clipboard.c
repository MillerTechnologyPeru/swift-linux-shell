//
//  clipboard.c
//  swift-linux-shell
//
//  What the window server puts on the clipboard itself, as a screenshot
//  copied there. It's the compositor's own selection, so it stays after the
//  program that asked has gone, until something else is copied, and needs
//  none of the input a client needs to set the selection.
//
//  Each paste is written to its pipe as the pipe takes it, from the event
//  loop, so a slow reader holds nothing up.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <wlr/types/wlr_data_device.h>
#include <wlr/types/wlr_seat.h>
#include "server.h"

/// The bytes on the clipboard, shared by the selection and the pastes
/// still being written.
struct clipboard_data {
    int references;
    size_t size;
    uint8_t bytes[];
};

static void data_release(struct clipboard_data *data) {
    if (--data->references == 0) {
        free(data);
    }
}

/// The compositor's selection.
struct clipboard_source {
    struct wlr_data_source base;
    struct wl_event_loop *loop;
    struct clipboard_data *data;
};

/// A paste being written.
struct clipboard_write {
    struct clipboard_data *data;
    size_t written;
    int fd;
    struct wl_event_source *source;
};

static void write_end(struct clipboard_write *write) {
    wl_event_source_remove(write->source);
    close(write->fd);
    data_release(write->data);
    free(write);
}

/// Writes as `write` does, but a reader that went away is only an error,
/// EPIPE, without the SIGPIPE that would end the window server.
static ssize_t write_quietly(int fd, const void *bytes, size_t size) {
    sigset_t pipe_signal, mask;
    sigemptyset(&pipe_signal);
    sigaddset(&pipe_signal, SIGPIPE);
    sigset_t pending;
    sigpending(&pending);
    bool was_pending = sigismember(&pending, SIGPIPE);
    pthread_sigmask(SIG_BLOCK, &pipe_signal, &mask);
    ssize_t count = write(fd, bytes, size);
    int error = errno;
    if (count < 0 && error == EPIPE && !was_pending) {
        struct timespec now = { 0 };
        while (sigtimedwait(&pipe_signal, NULL, &now) < 0 && errno == EINTR) {
        }
    }
    pthread_sigmask(SIG_SETMASK, &mask, NULL);
    errno = error;
    return count;
}

static int write_more(int fd, uint32_t mask, void *context) {
    struct clipboard_write *paste = context;
    if (mask & (WL_EVENT_HANGUP | WL_EVENT_ERROR)) {
        write_end(paste);
        return 0;
    }
    while (paste->written < paste->data->size) {
        ssize_t count = write_quietly(fd, paste->data->bytes + paste->written, paste->data->size - paste->written);
        if (count < 0) {
            if (errno == EINTR) {
                continue;
            }
            if (errno != EAGAIN) {
                write_end(paste);
            }
            return 0;
        }
        paste->written += (size_t)count;
    }
    write_end(paste);
    return 0;
}

static void source_send(struct wlr_data_source *base, const char *mime_type, int32_t fd) {
    struct clipboard_source *source = wl_container_of(base, source, base);
    struct clipboard_write *paste = calloc(1, sizeof(*paste));
    int flags = fcntl(fd, F_GETFL);
    if (!paste || flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
        free(paste);
        close(fd);
        return;
    }
    paste->data = source->data;
    paste->data->references++;
    paste->fd = fd;
    paste->source = wl_event_loop_add_fd(source->loop, fd, WL_EVENT_WRITABLE, write_more, paste);
    if (!paste->source) {
        data_release(paste->data);
        close(fd);
        free(paste);
    }
}

static void source_destroy(struct wlr_data_source *base) {
    struct clipboard_source *source = wl_container_of(base, source, base);
    data_release(source->data);
    free(source);
}

static const struct wlr_data_source_impl source_impl = {
    .send = source_send,
    .destroy = source_destroy,
};

bool cwl_server_set_clipboard(CWLServer *server, const char *mime_type, const void *bytes, size_t size) {
    if (!mime_type || (!bytes && size > 0)) {
        return false;
    }
    struct clipboard_source *source = calloc(1, sizeof(*source));
    struct clipboard_data *data = malloc(sizeof(*data) + size);
    char *type = strdup(mime_type);
    char **types = NULL;
    if (source && data && type) {
        wlr_data_source_init(&source->base, &source_impl);
        types = wl_array_add(&source->base.mime_types, sizeof(*types));
    }
    if (!types) {
        if (source && data && type) {
            wl_array_release(&source->base.mime_types);
        }
        free(source);
        free(data);
        free(type);
        return false;
    }
    *types = type;
    data->references = 1;
    data->size = size;
    if (size > 0) {
        memcpy(data->bytes, bytes, size);
    }
    source->data = data;
    source->loop = wl_display_get_event_loop(server->display);
    wlr_seat_set_selection(server->seat, &source->base, wl_display_next_serial(server->display));
    return true;
}

#else

bool cwl_server_set_clipboard(CWLServer *server, const char *mime_type, const void *bytes, size_t size) { return false; }

#endif
