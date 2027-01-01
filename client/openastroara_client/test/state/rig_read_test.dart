import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/services/ws_event_stream.dart'
    show WsConnectionState;
import 'package:openastroara/state/rig_read.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

import '../support/rig_errors.dart';

/// One question of a [RigRead] at a time, answered by hand.
class _Rig {
  final asked = <Completer<String>>[];
  final shown = <(String, Set<Object>)>[];
  final link = StreamController<WsConnectionState>.broadcast();
  late final RigRead<String> read;
  late final container = ProviderContainer(
    overrides: [wsConnectionStateProvider.overrideWith((ref) => link.stream)],
  );

  _Rig() {
    final host = Provider<void>((ref) {
      read = RigRead(
        ref,
        what: 'test',
        ask: () => (asked..add(Completer())).last.future,
        show: (answer, live) => shown.add((answer, live)),
      );
    });
    container.listen(host, (_, _) {});
  }
}

void main() {
  void withRig(void Function(_Rig rig, FakeAsync time) body) =>
      fakeAsync((time) {
        final rig = _Rig();
        time.elapse(Duration.zero);
        body(rig, time);
        rig.container.dispose();
        rig.link.close();
        time.elapse(Duration.zero);
      });

  void link(_Rig rig, FakeAsync time, {required bool up}) {
    rig.link.add(
      up ? WsConnectionState.connected : WsConnectionState.reconnecting,
    );
    time.elapse(Duration.zero);
  }

  test('the rig is asked once each time its link comes up, not before', () => withRig((rig, time) {
    unawaited(rig.read.again());
    expect(rig.asked, isEmpty, reason: 'no link, no question');
    link(rig, time, up: true);
    expect(rig.asked, hasLength(1));
    link(rig, time, up: false);
    link(rig, time, up: true);
    expect(rig.asked, hasLength(2));
  }));

  test('an answer to an earlier question never replaces a later one', () => withRig((rig, time) {
    link(rig, time, up: true);
    unawaited(rig.read.again());
    rig.asked[1].complete('new');
    time.elapse(Duration.zero);
    rig.asked[0].complete('old');
    time.elapse(Duration.zero);
    expect(rig.shown.map((s) => s.$1), ['new']);
  }));

  test('an answer is told what an event said since a moment before the question', () => withRig((rig, time) {
    link(rig, time, up: true);
    rig.asked[0].complete('first');
    rig.read.heard('long ago');
    time.elapse(const Duration(seconds: 6));
    rig.read.heard('just before');
    unawaited(rig.read.again());
    rig.read.heard('meanwhile');
    rig.asked[1].complete('second');
    time.elapse(Duration.zero);
    expect(rig.shown.last.$1, 'second');
    expect(rig.shown.last.$2, {'just before', 'meanwhile'});
  }));

  test('what was heard before the link was lost stands against no answer', () => withRig((rig, time) {
    link(rig, time, up: true);
    rig.read.heard('before the gap');
    link(rig, time, up: false);
    rig.asked[0].complete('from before the gap');
    link(rig, time, up: true);
    rig.asked[1].complete('after');
    time.elapse(Duration.zero);
    expect(rig.shown.single.$1, 'after');
    expect(rig.shown.single.$2, isEmpty);
  }));

  test('no answer shows nothing, and the next one counts', () => withRig((rig, time) {
    link(rig, time, up: true);
    rig.asked[0].completeError(rigNoAnswer);
    time.elapse(Duration.zero);
    expect(rig.shown, isEmpty);
    unawaited(rig.read.again());
    rig.asked[1].complete('here');
    time.elapse(Duration.zero);
    expect(rig.shown.single.$1, 'here');
  }));

  test('a read that failed is tried again until it is answered', () => withRig((rig, time) {
    link(rig, time, up: true);
    for (var i = 0; i < 2; i++) {
      rig.asked[i].completeError(rigNoAnswer);
      time.elapse(kRigReadRetry);
      expect(rig.asked, hasLength(i + 2));
    }
    rig.asked.last.complete('here');
    time.elapse(kRigReadRetry * 3);
    expect(rig.shown.single.$1, 'here');
    expect(rig.asked, hasLength(3), reason: 'answered: no more asking');
  }));

  test('a new question, a lost link and the end of the page call the retry off', () => withRig((rig, time) {
    link(rig, time, up: true);
    rig.asked.last.completeError(rigNoAnswer);
    time.elapse(Duration.zero);
    unawaited(rig.read.again());
    time.elapse(kRigReadRetry * 2);
    expect(rig.asked, hasLength(2));

    rig.asked.last.completeError(rigNoAnswer);
    time.elapse(Duration.zero);
    link(rig, time, up: false);
    time.elapse(kRigReadRetry * 2);
    expect(rig.asked, hasLength(2));

    link(rig, time, up: true);
    rig.asked.last.completeError(rigNoAnswer);
    time.elapse(Duration.zero);
    rig.container.dispose();
    expect(time.pendingTimers, isEmpty);
  }));

  test('a clock that is set back holds no answer off', () => withRig((rig, time) {
    link(rig, time, up: true);
    final now = clock.now();
    rig.read.heard('before the change');
    withClock(Clock.fixed(now.subtract(const Duration(hours: 1))), () {
      unawaited(rig.read.again());
    });
    rig.asked.last.complete('after');
    time.elapse(Duration.zero);
    expect(rig.shown.single.$2, isEmpty);
  }));

  test('a read that the rig refuses is not tried again', () => withRig((rig, time) {
    link(rig, time, up: true);
    rig.asked.last.completeError(rigAnswers(404));
    time.elapse(kRigReadRetry * 2);
    expect(rig.asked, hasLength(1));
  }));
}
