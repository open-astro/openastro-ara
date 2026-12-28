// The look for a sound output (../runner/alarm_sound_look.cc) with a sound
// server that hangs or is slow (#2357).
#include "alarm_sound_look.h"

#include <vector>

namespace {

const guint kLimitMs = 500;

// What each look finds, by its number. The first |held| of them hang there until
// they are let go.
GMutex g_lock;
GCond g_changed;
int g_looks = 0;
int g_held = 0;
bool g_let_go[64];
bool g_finds_one[64];

int looks() {
  g_mutex_lock(&g_lock);
  int n = g_looks;
  g_mutex_unlock(&g_lock);
  return n;
}

void let_go(int look) {
  g_mutex_lock(&g_lock);
  g_let_go[look] = true;
  g_cond_broadcast(&g_changed);
  g_mutex_unlock(&g_lock);
}

// Stands in for a sound card: any element that is no "fakesink".
const char* kCard = "identity";

// Stands in for autoaudiosink: it hangs where the real one opens the sound card.
typedef GstBin FakeAutoSink;
typedef GstBinClass FakeAutoSinkClass;
G_DEFINE_TYPE(FakeAutoSink, fake_auto_sink, GST_TYPE_BIN)

GstStateChangeReturn fake_change_state(GstElement* element,
                                       GstStateChange change) {
  if (change == GST_STATE_CHANGE_NULL_TO_READY) {
    g_mutex_lock(&g_lock);
    int look = g_looks++;
    while (look < g_held && !g_let_go[look]) g_cond_wait(&g_changed, &g_lock);
    bool found = g_finds_one[look];
    g_mutex_unlock(&g_lock);
    gst_bin_add(GST_BIN(element),
                gst_element_factory_make(found ? kCard : "fakesink", nullptr));
  }
  return GST_ELEMENT_CLASS(fake_auto_sink_parent_class)
      ->change_state(element, change);
}

void fake_auto_sink_class_init(FakeAutoSinkClass* klass) {
  GST_ELEMENT_CLASS(klass)->change_state = fake_change_state;
}
void fake_auto_sink_init(FakeAutoSink* self) {}

GThread* g_main_thread;

struct Answers {
  std::vector<const char*> got;
};

void answer_cb(const char* missing, gpointer user_data) {
  g_assert_true(g_thread_self() == g_main_thread);
  static_cast<Answers*>(user_data)->got.push_back(missing);
}

gboolean stop_waiting_cb(gpointer user_data) {
  *static_cast<bool*>(user_data) = true;
  return G_SOURCE_REMOVE;
}

// The main loop goes on for |ms|. Returns how often it came round: a tick is due
// every 5 ms, and none comes while something holds the main thread up.
int wait(guint ms) {
  int ticks = 0;
  guint ticker = g_timeout_add(
      5,
      [](gpointer n) -> gboolean {
        ++*static_cast<int*>(n);
        return G_SOURCE_CONTINUE;
      },
      &ticks);
  bool over = false;
  g_timeout_add(ms, stop_waiting_cb, &over);
  while (!over) g_main_context_iteration(nullptr, TRUE);
  g_source_remove(ticker);
  return ticks;
}

void wait_for(const Answers& answers, size_t count) {
  while (answers.got.size() < count) g_main_context_iteration(nullptr, TRUE);
}

const char* ask() {
  Answers answers;
  alarm_sound_look(kLimitMs, answer_cb, &answers);
  g_assert_true(answers.got.empty());
  wait_for(answers, 1);
  return answers.got[0];
}

void hangs() {
  g_held = 1;
  g_finds_one[0] = true;
  Answers answers;
  gint64 start = g_get_monotonic_time();
  alarm_sound_look(kLimitMs, answer_cb, &answers);
  g_assert_cmpint(g_get_monotonic_time() - start, <, 100 * 1000);
  g_assert_cmpint(wait(kLimitMs / 2), >, 3);
  g_assert_cmpuint(answers.got.size(), ==, 0);
  wait_for(answers, 1);
  g_assert_cmpstr(answers.got[0], ==, "late");
  // The look ends after all: it has been answered already.
  let_go(0);
  wait(kLimitMs);
  g_assert_cmpuint(answers.got.size(), ==, 1);
  // It hangs again, and the process ends all the same.
  g_held = 2;
  g_assert_cmpstr(ask(), ==, "late");
}

void slow() {
  g_held = 1;
  g_finds_one[0] = true;
  g_assert_cmpstr(ask(), ==, "late");
  Answers again;
  alarm_sound_look(kLimitMs, answer_cb, &again);
  let_go(0);
  wait_for(again, 1);
  g_assert_null(again.got[0]);
  g_assert_cmpint(looks(), ==, 1);
  // The next one looks afresh.
  g_assert_cmpstr(ask(), ==, "output");
  g_assert_cmpint(looks(), ==, 2);
}

void many_asks() {
  g_held = 1;
  g_finds_one[0] = true;
  Answers answers;
  for (int i = 0; i < 50; i++) alarm_sound_look(kLimitMs, answer_cb, &answers);
  wait(kLimitMs / 4);
  let_go(0);
  wait_for(answers, 50);
  wait(kLimitMs * 2);
  g_assert_cmpuint(answers.got.size(), ==, 50);
  for (const char* missing : answers.got) g_assert_null(missing);
  g_assert_cmpint(looks(), ==, 1);
}

void fresh_look() {
  g_held = 1;
  g_finds_one[1] = true;
  g_assert_cmpstr(ask(), ==, "late");
  g_assert_cmpstr(ask(), ==, "late");
  // Twice the limit has gone by. The first look still hangs, and the sound
  // server is well again.
  wait(20);
  g_assert_null(ask());
  g_assert_cmpint(looks(), ==, 2);
}

void few_threads() {
  g_held = 64;
  for (int i = 0; i < 150; i++) {
    Answers answers;
    alarm_sound_look(10, answer_cb, &answers);
    wait_for(answers, 1);
    g_assert_cmpstr(answers.got[0], ==, "late");
  }
  // 1.5 s of asking or more: 10 ms, doubled for each one that hangs.
  g_assert_cmpint(looks(), >, 2);
  g_assert_cmpint(looks(), <, 14);
}

void old_look() {
  g_held = 2;
  g_finds_one[1] = true;
  g_assert_cmpstr(ask(), ==, "late");
  wait(kLimitMs * 2);
  Answers answers;
  alarm_sound_look(kLimitMs, answer_cb, &answers);
  let_go(0);
  // The old look found nothing. The new one is still at it, and has the word.
  wait(kLimitMs / 4);
  g_assert_cmpuint(answers.got.size(), ==, 0);
  let_go(1);
  wait_for(answers, 1);
  g_assert_null(answers.got[0]);
  g_assert_cmpint(looks(), ==, 2);
}

void old_look_finds() {
  g_held = 2;
  g_finds_one[0] = true;
  g_assert_cmpstr(ask(), ==, "late");
  wait(kLimitMs * 2);
  Answers answers;
  alarm_sound_look(kLimitMs, answer_cb, &answers);
  wait(kLimitMs / 4);
  g_assert_cmpint(looks(), ==, 2);
  let_go(0);
  // Slow, but a sound can play: no reason to wait for the new look.
  wait_for(answers, 1);
  g_assert_null(answers.got[0]);
}

void which_output() {
  for (const auto& sinks : std::vector<std::vector<const char*>>{
           {}, {"fakesink"}, {kCard, "fakesink"}, {"fakesink", kCard}}) {
    GstBin* bin = GST_BIN(gst_object_ref_sink(gst_bin_new(nullptr)));
    for (const char* sink : sinks) {
      gst_bin_add(bin, gst_element_factory_make(sink, nullptr));
    }
    g_assert_cmpint(alarm_sound_plays(bin), ==, sinks.size() == 2);
    gst_object_unref(bin);
  }
}

}  // namespace

int main(int argc, char** argv) {
  g_test_init(&argc, &argv, nullptr);
  // The look warns when it finds nothing: no error here.
  g_log_set_always_fatal(
      static_cast<GLogLevelFlags>(G_LOG_FATAL_MASK | G_LOG_LEVEL_CRITICAL));
  gst_init(nullptr, nullptr);
  g_main_thread = g_thread_self();
  // In the place of GStreamer's plugins, which need not be there.
  gst_element_register(nullptr, "playbin", GST_RANK_NONE, GST_TYPE_BIN);
  gst_element_register(nullptr, "wavparse", GST_RANK_NONE, GST_TYPE_BIN);
  gst_element_register(nullptr, "autoaudiosink", GST_RANK_NONE,
                       fake_auto_sink_get_type());
  g_test_add_func("/alarm-sound/hangs", hangs);
  g_test_add_func("/alarm-sound/slow", slow);
  g_test_add_func("/alarm-sound/many-asks", many_asks);
  g_test_add_func("/alarm-sound/fresh-look", fresh_look);
  g_test_add_func("/alarm-sound/few-threads", few_threads);
  g_test_add_func("/alarm-sound/old-look", old_look);
  g_test_add_func("/alarm-sound/slow-old-look", old_look_finds);
  g_test_add_func("/alarm-sound/which-output", which_output);
  return g_test_run();
}
