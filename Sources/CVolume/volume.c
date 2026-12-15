//
//  volume.c
//  CVolume
//
//  PulseAudio's client library on its own thread. The output sound plays
//  from is asked for by the server's name for it, `@DEFAULT_SINK@`, each
//  time anything about outputs or the server changes. When the server goes,
//  a new connection waits for the next one.
//

#include "CVolume.h"

#if defined(__linux__)

#include <math.h>
#include <stdlib.h>
#include <pulse/pulseaudio.h>

struct CVLClient {
    CVLCallbacks callbacks;
    pa_threaded_mainloop *loop;
    pa_context *context;
    /// How many channels the output has, to set every one's volume.
    uint8_t channels;
    bool available;
    /// The alert playing.
    pa_stream *alert;
    CVLAlert alert_kind;
    /// Waiting to connect again, after the server went.
    pa_time_event *reconnect;
};

/// How long after the server goes a new connection is made.
static const pa_usec_t reconnect_delay = 1000 * 1000;

static const char *default_sink = "@DEFAULT_SINK@";

static void report_unavailable(CVLClient *client) {
    client->available = false;
    client->channels = 0;
    if (client->callbacks.changed) {
        client->callbacks.changed(client->callbacks.context, false, 0, false);
    }
}

static void sink_info(pa_context *context, const pa_sink_info *info, int end, void *data) {
    CVLClient *client = data;
    if (end < 0) {
        // No output to play from.
        report_unavailable(client);
        return;
    }
    if (end > 0 || !info) {
        return;
    }
    client->available = true;
    client->channels = info->volume.channels;
    if (client->callbacks.changed) {
        double volume = (double)pa_cvolume_max(&info->volume) / PA_VOLUME_NORM;
        client->callbacks.changed(client->callbacks.context, true, volume, info->mute != 0);
    }
}

static void read_sink(CVLClient *client) {
    pa_operation *operation = pa_context_get_sink_info_by_name(client->context, default_sink, sink_info, client);
    if (operation) {
        pa_operation_unref(operation);
    }
}

static void subscribed_event(pa_context *context, pa_subscription_event_type_t type, uint32_t index, void *data) {
    read_sink(data);
}

static void context_state(pa_context *context, void *data);
static void drop_alert(CVLClient *client);

/// Makes the connection, which waits for a server when none runs.
static bool connect_context(CVLClient *client) {
    client->context = pa_context_new(pa_threaded_mainloop_get_api(client->loop), "Cacao Menu Bar");
    if (!client->context) {
        return false;
    }
    pa_context_set_state_callback(client->context, context_state, client);
    if (pa_context_connect(client->context, NULL, PA_CONTEXT_NOFAIL | PA_CONTEXT_NOAUTOSPAWN, NULL) < 0) {
        pa_context_set_state_callback(client->context, NULL, NULL);
        pa_context_unref(client->context);
        client->context = NULL;
        return false;
    }
    return true;
}

static void reconnect_later(CVLClient *client);

/// A connection that failed is finished with, so a new one takes its place.
static void reconnect(pa_mainloop_api *api, pa_time_event *event, const struct timeval *time, void *data) {
    CVLClient *client = data;
    api->time_free(event);
    client->reconnect = NULL;
    drop_alert(client);
    if (client->context) {
        pa_context_set_state_callback(client->context, NULL, NULL);
        pa_context_set_subscribe_callback(client->context, NULL, NULL);
        pa_context_unref(client->context);
        client->context = NULL;
    }
    if (!connect_context(client)) {
        reconnect_later(client);
    }
}

static void reconnect_later(CVLClient *client) {
    if (client->reconnect) {
        return;
    }
    pa_mainloop_api *api = pa_threaded_mainloop_get_api(client->loop);
    struct timeval when;
    pa_timeval_add(pa_gettimeofday(&when), reconnect_delay);
    client->reconnect = api->time_new(api, &when, reconnect, client);
}

static void context_state(pa_context *context, void *data) {
    CVLClient *client = data;
    switch (pa_context_get_state(context)) {
    case PA_CONTEXT_READY: {
        pa_context_set_subscribe_callback(context, subscribed_event, client);
        pa_operation *operation = pa_context_subscribe(
            context, PA_SUBSCRIPTION_MASK_SINK | PA_SUBSCRIPTION_MASK_SERVER, NULL, NULL);
        if (operation) {
            pa_operation_unref(operation);
        }
        read_sink(client);
        break;
    }
    case PA_CONTEXT_FAILED:
    case PA_CONTEXT_TERMINATED:
        report_unavailable(client);
        // Not from inside the connection's own callback.
        reconnect_later(client);
        break;
    default:
        break;
    }
}

CVLClient *cvl_client_connect(CVLCallbacks callbacks) {
    CVLClient *client = calloc(1, sizeof(*client));
    if (!client) {
        return NULL;
    }
    client->callbacks = callbacks;
    client->loop = pa_threaded_mainloop_new();
    if (!client->loop) {
        free(client);
        return NULL;
    }
    if (!connect_context(client)) {
        pa_threaded_mainloop_free(client->loop);
        free(client);
        return NULL;
    }
    if (pa_threaded_mainloop_start(client->loop) < 0) {
        pa_context_set_state_callback(client->context, NULL, NULL);
        pa_context_unref(client->context);
        pa_threaded_mainloop_free(client->loop);
        free(client);
        return NULL;
    }
    return client;
}

void cvl_client_set_volume(CVLClient *client, double volume) {
    if (!client) {
        return;
    }
    if (volume < 0) {
        volume = 0;
    } else if (volume > 1.5) {
        volume = 1.5;
    }
    pa_threaded_mainloop_lock(client->loop);
    if (client->context && client->available && client->channels > 0) {
        pa_cvolume levels;
        pa_cvolume_set(&levels, client->channels, (pa_volume_t)(volume * PA_VOLUME_NORM + 0.5));
        pa_operation *operation = pa_context_set_sink_volume_by_name(client->context, default_sink, &levels, NULL, NULL);
        if (operation) {
            pa_operation_unref(operation);
        }
    }
    pa_threaded_mainloop_unlock(client->loop);
}

void cvl_client_set_muted(CVLClient *client, bool muted) {
    if (!client) {
        return;
    }
    pa_threaded_mainloop_lock(client->loop);
    if (client->context && client->available) {
        pa_operation *operation = pa_context_set_sink_mute_by_name(client->context, default_sink, muted, NULL, NULL);
        if (operation) {
            pa_operation_unref(operation);
        }
    }
    pa_threaded_mainloop_unlock(client->loop);
}

// MARK: Alerts

#define ALERT_RATE 44100

/// How long each lasts, in seconds.
static const double alert_lengths[] = { 0.8, 0.35, 0.08, 0.5 };

/// A moment of an alert, from -1 to 1.
static double alert_sample(CVLAlert alert, double time) {
    double turn = 2 * M_PI * time;
    switch (alert) {
    case CVLAlertChime:
        // Two bells, the second a fourth above and a little after.
        return 0.3 * exp(-6 * time) * (sin(turn * 784) + 0.3 * sin(turn * 2352)) +
            (time > 0.12 ? 0.3 * exp(-6 * (time - 0.12)) * sin(turn * 1047) : 0);
    case CVLAlertDrop:
        // A tone that rises as it fades.
        return 0.5 * exp(-12 * time) * sin(2 * M_PI * (500 * time + 1400 * time * time));
    case CVLAlertClick:
        return 0.6 * exp(-90 * time) * (sin(turn * 1800) + 0.5 * sin(turn * 3100));
    case CVLAlertHum: {
        double swell = sin(M_PI * time / alert_lengths[CVLAlertHum]);
        return 0.35 * swell * (sin(turn * 220) + 0.5 * sin(turn * 330));
    }
    }
    return 0;
}

static void drop_alert(CVLClient *client) {
    if (client->alert) {
        pa_stream_set_state_callback(client->alert, NULL, NULL);
        pa_stream_set_write_callback(client->alert, NULL, NULL);
        pa_stream_disconnect(client->alert);
        pa_stream_unref(client->alert);
        client->alert = NULL;
    }
}

static void alert_played(pa_stream *stream, int success, void *data) {
    CVLClient *client = data;
    if (client->alert == stream) {
        drop_alert(client);
    }
}

static void alert_state(pa_stream *stream, void *data) {
    CVLClient *client = data;
    switch (pa_stream_get_state(stream)) {
    case PA_STREAM_FAILED:
    case PA_STREAM_TERMINATED:
        pa_stream_set_state_callback(stream, NULL, NULL);
        pa_stream_set_write_callback(stream, NULL, NULL);
        pa_stream_unref(stream);
        client->alert = NULL;
        break;
    default:
        break;
    }
}

/// The first the server asks for is the whole alert, as it's asked to buffer
/// that much.
static void alert_write(pa_stream *stream, size_t size, void *data) {
    CVLClient *client = data;
    CVLAlert alert = client->alert_kind;
    size_t count = (size_t)(alert_lengths[alert] * ALERT_RATE);
    float *samples = malloc(count * sizeof(*samples));
    if (samples) {
        for (size_t i = 0; i < count; i++) {
            samples[i] = (float)alert_sample(alert, (double)i / ALERT_RATE);
        }
        pa_stream_write(stream, samples, count * sizeof(*samples), free, 0, PA_SEEK_RELATIVE);
    }
    pa_stream_set_write_callback(stream, NULL, NULL);
    // Once it's all there, since draining nothing is over at once.
    pa_operation *operation = pa_stream_drain(stream, alert_played, client);
    if (operation) {
        pa_operation_unref(operation);
    }
}

void cvl_client_play_alert(CVLClient *client, CVLAlert alert) {
    if (!client) {
        return;
    }
    pa_threaded_mainloop_lock(client->loop);
    if (client->context && pa_context_get_state(client->context) == PA_CONTEXT_READY && !client->alert) {
        pa_sample_spec format = { .format = PA_SAMPLE_FLOAT32NE, .rate = ALERT_RATE, .channels = 1 };
        // The server keeps how loud alerts are by this role.
        pa_proplist *properties = pa_proplist_new();
        pa_proplist_sets(properties, PA_PROP_MEDIA_ROLE, "event");
        pa_stream *stream = pa_stream_new_with_proplist(client->context, "Alert", &format, NULL, properties);
        pa_proplist_free(properties);
        if (stream) {
            client->alert = stream;
            client->alert_kind = alert;
            pa_stream_set_state_callback(stream, alert_state, client);
            pa_stream_set_write_callback(stream, alert_write, client);
            uint32_t bytes = (uint32_t)(alert_lengths[alert] * ALERT_RATE) * sizeof(float);
            pa_buffer_attr buffer = {
                .maxlength = bytes * 2, .tlength = bytes, .prebuf = 0, .minreq = (uint32_t)-1, .fragsize = (uint32_t)-1,
            };
            if (pa_stream_connect_playback(stream, NULL, &buffer, 0, NULL, NULL) < 0) {
                drop_alert(client);
            }
        }
    }
    pa_threaded_mainloop_unlock(client->loop);
}

void cvl_client_disconnect(CVLClient *client) {
    if (!client) {
        return;
    }
    pa_threaded_mainloop_lock(client->loop);
    client->callbacks.changed = NULL;
    drop_alert(client);
    if (client->reconnect) {
        pa_threaded_mainloop_get_api(client->loop)->time_free(client->reconnect);
        client->reconnect = NULL;
    }
    if (client->context) {
        pa_context_set_state_callback(client->context, NULL, NULL);
        pa_context_set_subscribe_callback(client->context, NULL, NULL);
        pa_context_disconnect(client->context);
    }
    pa_threaded_mainloop_unlock(client->loop);
    pa_threaded_mainloop_stop(client->loop);
    if (client->context) {
        pa_context_unref(client->context);
    }
    pa_threaded_mainloop_free(client->loop);
    free(client);
}

#else

CVLClient *cvl_client_connect(CVLCallbacks callbacks) { return 0; }
void cvl_client_set_volume(CVLClient *client, double volume) {}
void cvl_client_set_muted(CVLClient *client, bool muted) {}
void cvl_client_play_alert(CVLClient *client, CVLAlert alert) {}
void cvl_client_disconnect(CVLClient *client) {}

#endif
