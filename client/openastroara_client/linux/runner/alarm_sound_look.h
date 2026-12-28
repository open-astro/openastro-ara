#ifndef RUNNER_ALARM_SOUND_LOOK_H_
#define RUNNER_ALARM_SOUND_LOOK_H_

#include <gst/gst.h>

// What keeps this computer from playing the alarm: null when a sound can play,
// else "base" or "good" (the plugins of GStreamer that are missing), "output"
// (nothing to play on) or "late" (the look has not ended in time: ask again).
typedef void (*AlarmSoundAnswer)(const char* missing, gpointer user_data);

// Looks for all that an alarm needs, and calls |answer| once, later, on the main
// thread: within |limit_ms|, since a sound server that hangs holds the look up
// for as long as it likes. The look runs on a thread of its own, which goes on
// after "late". Nobody waits for that thread, and it touches nothing of its
// asker. To be called on the main thread.
void alarm_sound_look(guint limit_ms,
                      AlarmSoundAnswer answer,
                      gpointer user_data);

// Whether |sink|, an autoaudiosink that is ready, has something to play on.
bool alarm_sound_plays(GstBin* sink);

#endif  // RUNNER_ALARM_SOUND_LOOK_H_
