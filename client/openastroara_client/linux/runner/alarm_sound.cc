#include "alarm_sound.h"

#include <gst/gst.h>

namespace {

// Must match lib/state/alarm/alarm_sound_state.dart.
const char* kChannelName = "org.openastro.openastroara/alarm_sound";

// What the alarm needs, and the plugin package each is in. The player makes the
// first one and the last one; the sound files are WAV.
struct Need {
  const char* element;
  const char* package;
};
const Need kNeeds[] = {
    {"playbin", "base"},
    {"wavparse", "good"},
    {"autoaudiosink", "good"},
};

// Makes the element, as the player will: a plugin can be on the list of
// GStreamer and still not load.
const Need* first_missing() {
  for (const Need& need : kNeeds) {
    GstElement* element = gst_element_factory_make(need.element, nullptr);
    if (element == nullptr) return &need;
    gst_object_unref(gst_object_ref_sink(element));
  }
  return nullptr;
}

// autoaudiosink looks for something to play on when it gets ready. Finding
// nothing is no error for it: it takes a "fakesink" and plays into that.
bool has_output() {
  GstElement* sink = GST_ELEMENT(
      gst_object_ref_sink(gst_element_factory_make("autoaudiosink", nullptr)));
  bool found = false;
  if (gst_element_set_state(sink, GST_STATE_READY) !=
      GST_STATE_CHANGE_FAILURE) {
    for (GList* i = GST_BIN_CHILDREN(sink); i != nullptr; i = i->next) {
      GstElementFactory* made_by = gst_element_get_factory(GST_ELEMENT(i->data));
      found = made_by != nullptr &&
              g_strcmp0(GST_OBJECT_NAME(made_by), "fakesink") != 0;
    }
  }
  gst_element_set_state(sink, GST_STATE_NULL);
  gst_object_unref(sink);
  return found;
}

// Null when a sound can play, else "base", "good" or "output".
const char* missing() {
  if (!gst_init_check(nullptr, nullptr, nullptr)) return "base";
  const Need* need = first_missing();
  if (need != nullptr) {
    // Perhaps installed since GStreamer last looked: no restart needed then.
    gst_update_registry();
    need = first_missing();
  }
  if (need != nullptr) {
    g_warning(
        "alarm_sound: GStreamer can't make %s, so alarms are silent. Install "
        "its \"%s\" plugins.",
        need->element, need->package);
    return need->package;
  }
  if (has_output()) return nullptr;
  g_warning("alarm_sound: no sound output found, so alarms are silent.");
  return "output";
}

void method_call_cb(FlMethodChannel* channel,
                    FlMethodCall* method_call,
                    gpointer user_data) {
  if (g_strcmp0(fl_method_call_get_name(method_call), "missing") != 0) {
    fl_method_call_respond_not_implemented(method_call, nullptr);
    return;
  }
  const char* what = missing();
  g_autoptr(FlValue) answer =
      what == nullptr ? fl_value_new_null() : fl_value_new_string(what);
  fl_method_call_respond_success(method_call, answer, nullptr);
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
