//
//  CVolume.h
//  CVolume
//
//  The menu bar's client of the sound server: the volume of the output
//  sound plays from, over PulseAudio's protocol, which PipeWire speaks too.
//

#ifndef CVOLUME_H
#define CVOLUME_H

#include <stdbool.h>

typedef struct CVLClient CVLClient;

typedef struct CVLCallbacks {
    void *context;
    /// The output's volume or its mute changed, or another output became
    /// the one sound plays from, or the sound server came or went.
    /// `available` is false while there's no server or no output; `volume`
    /// is from 0 to 1, or above for an output turned up past full.
    ///
    /// Called on the client's own thread.
    void (*changed)(void *context, bool available, double volume, bool muted);
} CVLCallbacks;

/// Starts following the sound server, waiting for one if none runs yet,
/// and for the next one when it goes.
/// Returns NULL where there's no client library, as off Linux.
CVLClient *cvl_client_connect(CVLCallbacks callbacks);

/// Sets the volume of the output sound plays from: 0 to 1.
void cvl_client_set_volume(CVLClient *client, double volume);

/// Mutes the output sound plays from, or lets it sound again.
void cvl_client_set_muted(CVLClient *client, bool muted);

/// Stops following. No callback comes after this returns.
void cvl_client_disconnect(CVLClient *client);

#endif
