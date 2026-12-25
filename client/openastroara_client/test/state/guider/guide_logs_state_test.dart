import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/state/guider/guide_logs_state.dart';
import 'package:openastroara/util/phd2_guide_log.dart';

import '../../support/guide_log_text.dart';

final _evening = DateTime(2026, 10, 3, 20, 58);
final _name = guideLogName(_evening);
final _early = DateTime(2026, 10, 3, 21, 5);
final _late = DateTime(2026, 10, 3, 22, 40);
final _before = DateTime(2026, 10, 1, 21);
final _oldName = guideLogName(_before);

/// The guider's session, as the page asks for it.
class _Guiding extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool on) => state = on;
}

final _guiding = NotifierProvider<_Guiding, bool>(_Guiding.new);

ProviderContainer _page(FakeGuiderLogs rig, {List<Override> more = const []}) {
  final c = ProviderContainer(
    overrides: [
      guiderLogsApiProvider.overrideWithValue(rig),
      guiderInSessionProvider.overrideWith((ref) => ref.watch(_guiding)),
      ...more,
    ],
  );
  // The page, which keeps all of it alive.
  c.listen(guideLogsProvider, (_, _) {});
  c.listen(guideStatsPickProvider, (_, _) {});
  c.listen(guideStatsViewProvider, (_, _) {});
  return c;
}

/// Lets what a change set off come to its end.
void _run(FakeAsync time) => time
  ..elapse(Duration.zero)
  ..flushMicrotasks()
  ..elapse(Duration.zero);

void _with(
  FakeGuiderLogs rig,
  void Function(ProviderContainer c, FakeAsync time) body,
) => fakeAsync((time) {
  final c = _page(rig);
  _run(time);
  body(c, time);
  c.dispose();
});

GuideStatsView? _view(ProviderContainer c) => c.read(guideStatsViewProvider);
GuideStatsPickNotifier _pick(ProviderContainer c) =>
    c.read(guideStatsPickProvider.notifier);

void main() {
  final two = {
    _name:
        guideLogHead +
        guideLogSession(_early, ra: 0.4) +
        guideLogSession(_late, ended: false),
    _oldName: guideLogHead + guideLogSession(_before, scale: null),
  };

  test('opens on the newest session, the settling left out', () {
    _with(FakeGuiderLogs({...two}), (c, time) {
      final v = _view(c)!;
      expect(v.session.beganAt, _late);
      expect(v.live, isFalse, reason: 'the guider does not guide');
      expect(v.stats.inArcsec, isTrue);
      expect(v.stats.rmsRa, closeTo(0.4, 0.01));
      // 40 frames: 3 settle, one of them the dither's, and one star is lost.
      expect(v.frames.length, 40);
      expect(v.stats.samples, 36);
      expect(v.counted.length, 36);
      _pick(c).setIncludeSettling(true);
      expect(_view(c)!.stats.samples, 38, reason: 'the dither stays out');
      expect(_view(c)!.counted.length, 38);
    });
  });

  test('an empty newest log gives way to the last one with a session', () {
    final next = guideLogName(DateTime(2026, 10, 4, 19));
    _with(FakeGuiderLogs({next: guideLogHead, ...two}), (c, time) {
      expect(_view(c)!.log.name, _name);
      _pick(c).open(log: next);
      _run(time);
      expect(c.read(guideLogsProvider).value!.log!.name, next);
      expect(_view(c), isNull, reason: 'picked, so it says that it is empty');
    });
  });

  test('a rig without a log has nothing to show', () {
    _with(FakeGuiderLogs({}), (c, time) {
      expect(c.read(guideLogsProvider).value!.log, isNull);
      expect(_view(c), isNull);
    });
  });

  test('another log and another session can be picked', () {
    final rig = FakeGuiderLogs({...two});
    _with(rig, (c, time) {
      _pick(c).open(log: _name, session: _early);
      expect(_view(c)!.session.beganAt, _early);
      expect(_view(c)!.stats.rmsRa, closeTo(0.8, 0.01));
      _run(time);
      expect(rig.asked, [_name], reason: 'the log is not sent again');
      _pick(c).open(log: _oldName);
      _run(time);
      expect(_view(c)!.session.beganAt, _before);
      expect(_view(c)!.stats.inArcsec, isFalse, reason: 'no pixel scale');
      expect(rig.asked, [_name, _oldName]);
    });
  });

  test('a range gives its own figures, and stays on its session', () {
    final rig = FakeGuiderLogs({...two});
    _with(rig, (c, time) {
      final from = _late.add(const Duration(minutes: 1));
      final to = _late.add(const Duration(minutes: 4));
      _pick(c).select(_name, _late, (from: from, to: to));
      expect(_view(c)!.stats.samples, 6);
      // The guider starts again: a page with a range does not move.
      final next = DateTime(2026, 10, 3, 23, 30);
      rig.logs = {
        _name: rig.logs[_name]! + guideLogSession(next, minutes: 2),
        _oldName: rig.logs[_oldName]!,
      };
      c.invalidate(guideLogsProvider);
      _run(time);
      expect(_view(c)!.session.beganAt, _late);
      expect(_view(c)!.stats.samples, 6);
      _pick(c).clearRange();
      _run(time);
      expect(_view(c)!.session.beganAt, next);
      expect(_view(c)!.range, isNull);
    });
  });

  test('a picked session is kept when its range goes', () {
    _with(FakeGuiderLogs({...two}), (c, time) {
      _pick(c).open(log: _name, session: _early);
      _pick(c).select(_name, _early, (from: _early, to: _early));
      _pick(c).clearRange();
      expect(_view(c)!.session.beganAt, _early);
      expect(_view(c)!.frames.length, 40);
    });
  });

  test('while it guides the log is read again every 30 s, and once after', () {
    final rig = FakeGuiderLogs({...two});
    _with(rig, (c, time) {
      time.elapse(const Duration(minutes: 5));
      expect(rig.lists, 1, reason: 'nothing guides');
      c.read(_guiding.notifier).set(true);
      _run(time);
      expect(rig.lists, 2);
      expect(_view(c)!.live, isTrue);
      expect(rig.asked, [_name], reason: 'it has not grown');
      time.elapse(kGuideStatsEvery);
      expect(rig.lists, 3);
      rig.logs = {
        _name:
            guideLogHead +
            guideLogSession(_early, ra: 0.4) +
            guideLogSession(_late, minutes: 30),
        _oldName: rig.logs[_oldName]!,
      };
      time.elapse(kGuideStatsEvery);
      expect(rig.asked, [_name, _name]);
      expect(_view(c)!.frames.length, 60);
      expect(_view(c)!.live, isFalse, reason: 'the log says that it ended');
      c.read(_guiding.notifier).set(false);
      _run(time);
      expect(rig.lists, 5, reason: 'the last frames');
      time.elapse(const Duration(minutes: 5));
      expect(rig.lists, 5);
    });
  });

  test('a read that fails keeps the figures, and the next one has them', () {
    final rig = FakeGuiderLogs({...two});
    _with(rig, (c, time) {
      c.read(_guiding.notifier).set(true);
      _run(time);
      rig.fails = StateError('no route');
      time.elapse(kGuideStatsEvery);
      expect(c.read(guideLogsProvider).hasError, isTrue);
      expect(_view(c)!.session.beganAt, _late);
      rig.fails = null;
      time.elapse(kGuideStatsEvery);
      expect(c.read(guideLogsProvider).hasError, isFalse);
    });
  });

  test('a log that failed to come is asked for again', () {
    final rig = FakeGuiderLogs({...two});
    _with(rig, (c, time) {
      rig.failsToRead = StateError('no route');
      _pick(c).open(log: _oldName);
      _run(time);
      expect(c.read(guideLogsProvider).hasError, isTrue);
      rig.failsToRead = null;
      c.invalidate(guideLogsProvider);
      _run(time);
      expect(_view(c)!.log.name, _oldName);
    });
  });

  test('the graphs are as high as nearly all frames need, not the one gust', () {
    List<Phd2LogFrame> frames(int n, double gust) => [
      for (var i = 0; i < n; i++)
        Phd2LogFrame(at: _early, raPx: i == 0 ? gust : 0.3, decPx: -0.2),
    ];
    expect(guideStatsHalf(frames(1000, 9), 2), 1);
    expect(guideStatsHalf(frames(1000, 9), 1), 0.5);
    expect(guideStatsHalf(frames(20, -0.9), 1), 0.5, reason: '1 of 20');
    expect(guideStatsHalf(const [], 2), 1);
  });

  test('tonight goes by the rig\'s clock, not by this device\'s zone', () {
    // The rig's clock read 23:00 when this device's zone had another time:
    // the log ends at 23:00 local, written at 04:00 UTC (5 h behind UTC).
    final rig = FakeGuiderLogs({_name: two[_name]!});
    rig.written[_name] = DateTime.utc(2026, 10, 4, 4);
    _with(rig, (c, time) {
      final book = c.read(guideLogsProvider).value!;
      // The last frame is 22:59:59.5.
      expect(
        book.rigTime(DateTime.utc(2026, 10, 4, 4, 0, 1)),
        DateTime(2026, 10, 3, 23),
      );
      expect(book.tonight(_early, DateTime.utc(2026, 10, 4, 16)), isTrue);
      // Noon on the rig: the next night.
      expect(book.tonight(_early, DateTime.utc(2026, 10, 4, 17, 1)), isFalse);
    });
  });

  test('a copied log does not say what time it is on the rig', () {
    final rig = FakeGuiderLogs({_name: two[_name]!});
    rig.written[_name] = DateTime.utc(2026, 11, 20);
    _with(rig, (c, time) {
      final now = DateTime(2026, 11, 20, 21);
      expect(c.read(guideLogsProvider).value!.rigTime(now), now);
    });
  });

  test('the guider is in a session while it guides, settles or lost its star', () {
    for (final (state, on) in [
      (GuiderRuntimeState.guiding, true),
      (GuiderRuntimeState.settling, true),
      (GuiderRuntimeState.dithering, true),
      (GuiderRuntimeState.starLost, true),
      (GuiderRuntimeState.paused, true),
      (GuiderRuntimeState.looping, false),
      (GuiderRuntimeState.calibrating, false),
      (GuiderRuntimeState.stopped, false),
    ]) {
      expect(guiderStateInSession(state), on, reason: state.name);
    }
    expect(guiderStateInSession(null), isFalse);
  });
}
