#include "alarm_sound_look.h"

namespace {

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

// autoaudiosink looks for something to play on when it gets ready.
bool has_output() {
  GstElement* sink = GST_ELEMENT(
      gst_object_ref_sink(gst_element_factory_make("autoaudiosink", nullptr)));
  bool found = gst_element_set_state(sink, GST_STATE_READY) !=
                   GST_STATE_CHANGE_FAILURE &&
               alarm_sound_plays(GST_BIN(sink));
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

struct Look {
  int number;
  const char* missing;
};

struct Ask {
  AlarmSoundAnswer answer;
  gpointer user_data;
  guint timer;
};

// Only the main thread touches these. The thread of a look has its Look alone.
GList* g_asks = nullptr;
int g_running = 0;           // looks that have not ended
int g_newest = 0;            // the number of the newest one
gint64 g_newest_start = 0;   // when it began, in microseconds
bool g_newest_late = false;  // it took too long for somebody

void reply(Ask* ask, const char* missing) {
  g_asks = g_list_remove(g_asks, ask);
  if (ask->timer != 0) g_source_remove(ask->timer);
  ask->answer(missing, ask->user_data);
  g_free(ask);
}

gboolean too_late_cb(gpointer user_data) {
  Ask* ask = static_cast<Ask*>(user_data);
  ask->timer = 0;
  if (!g_newest_late) {
    g_newest_late = true;
    g_warning(
        "alarm_sound: the sound server does not answer, so alarms are silent "
        "until it does.");
  }
  reply(ask, "late");
  return G_SOURCE_REMOVE;
}

gboolean look_ended_cb(gpointer user_data) {
  g_autofree Look* look = static_cast<Look*>(user_data);
  g_running--;
  // An older look that found nothing says nothing of now: the newest one does.
  if (look->missing != nullptr && look->number != g_newest) {
    return G_SOURCE_REMOVE;
  }
  // Those who asked up to now: an answer can bring the next ask.
  g_autoptr(GList) asks = g_list_copy(g_asks);
  for (GList* i = asks; i != nullptr; i = i->next) {
    reply(static_cast<Ask*>(i->data), look->missing);
  }
  return G_SOURCE_REMOVE;
}

gpointer look_thread(gpointer user_data) {
  Look* look = static_cast<Look*>(user_data);
  look->missing = missing();
  // The main loop is all it knows of the app. Once that has ended, this waits
  // there and is gone with the process.
  g_idle_add_full(G_PRIORITY_DEFAULT, look_ended_cb, look, nullptr);
  return nullptr;
}

void start_look() {
  Look* look = g_new0(Look, 1);
  look->number = g_newest + 1;
  g_autoptr(GError) error = nullptr;
  // Not joined: a thread that hangs must hold nobody up, nor the app's end.
  g_autoptr(GThread) thread =
      g_thread_try_new("alarm-sound", look_thread, look, &error);
  if (thread == nullptr) {
    g_warning("alarm_sound: no thread for the look: %s", error->message);
    g_free(look);
    return;
  }
  g_running++;
  g_newest = look->number;
  g_newest_start = g_get_monotonic_time();
  g_newest_late = false;
}

}  // namespace

bool alarm_sound_plays(GstBin* sink) {
  // Finding nothing is no error for autoaudiosink: it takes a "fakesink" and
  // plays into that.
  bool found = false;
  for (GList* i = GST_BIN_CHILDREN(sink); i != nullptr; i = i->next) {
    GstElementFactory* made_by = gst_element_get_factory(GST_ELEMENT(i->data));
    found |= made_by != nullptr &&
             g_strcmp0(GST_OBJECT_NAME(made_by), "fakesink") != 0;
  }
  return found;
}

void alarm_sound_look(guint limit_ms,
                      AlarmSoundAnswer answer,
                      gpointer user_data) {
  // One look serves all who ask while it runs. One that hangs may never end, not
  // even when the sound server is well again, so a fresh look goes beside it:
  // after twice the limit, and after double that time for each more that hangs.
  // That is about a dozen threads in a night, however often somebody asks.
  const gint64 patience = (gint64{limit_ms} * 1000) << g_running;
  if (g_running == 0 || g_get_monotonic_time() - g_newest_start >= patience) {
    start_look();
  }
  Ask* ask = g_new0(Ask, 1);
  ask->answer = answer;
  ask->user_data = user_data;
  ask->timer = g_timeout_add(limit_ms, too_late_cb, ask);
  g_asks = g_list_append(g_asks, ask);
}
