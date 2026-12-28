#include "alarm_sound.h"

#include "alarm_sound_look.h"

namespace {

// Must match lib/state/alarm/alarm_sound_state.dart.
const char* kChannelName = "org.openastro.openastroara/alarm_sound";

// How long an alarm waits for the look before it says that it has no sound.
const guint kLookLimitMs = 3000;

// The call holds on to its channel, so it can be answered however late.
void answer_cb(const char* missing, gpointer user_data) {
  g_autoptr(FlMethodCall) method_call = FL_METHOD_CALL(user_data);
  g_autoptr(FlValue) answer =
      missing == nullptr ? fl_value_new_null() : fl_value_new_string(missing);
  fl_method_call_respond_success(method_call, answer, nullptr);
}

void method_call_cb(FlMethodChannel* channel,
                    FlMethodCall* method_call,
                    gpointer user_data) {
  if (g_strcmp0(fl_method_call_get_name(method_call), "missing") != 0) {
    fl_method_call_respond_not_implemented(method_call, nullptr);
    return;
  }
  alarm_sound_look(kLookLimitMs, answer_cb, g_object_ref(method_call));
}

}  // namespace

void alarm_sound_register(FlBinaryMessenger* messenger) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  // Never unref'd: it lives as long as the app, like the other channels here.
  FlMethodChannel* channel =
      fl_method_channel_new(messenger, kChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, nullptr,
                                            nullptr);
}
