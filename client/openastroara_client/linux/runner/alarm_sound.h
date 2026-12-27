#ifndef RUNNER_ALARM_SOUND_H_
#define RUNNER_ALARM_SOUND_H_

#include <flutter_linux/flutter_linux.h>

// Lets Dart ask what keeps this computer from playing the alarm, before it
// makes a player (lib/state/alarm/alarm_sound_state.dart). audioplayers_linux
// throws when GStreamer can't make "playbin", outside every catch: the throw
// goes up through GLib's C code and ends the app (#1204).
void alarm_sound_register(FlBinaryMessenger* messenger);

#endif  // RUNNER_ALARM_SOUND_H_
