import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/flat_panel_status.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/state/equipment/device_command_state.dart';
import 'package:openastroara/state/equipment/flat_panel_command_state.dart';
import 'package:openastroara/state/equipment/flat_panel_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/stop_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

FlatPanelStatus _panel({
  String runtime = 'cover_closed',
  bool open = false,
  bool light = false,
  int brightness = 0,
  bool warming = false,
  bool stopped = false,
  EquipmentConnectionState state = EquipmentConnectionState.connected,
}) => FlatPanelStatus(
  deviceId: 'flat',
  name: 'Flip-Flat',
  connectionState: state,
  runtimeState: runtime,
  coverOpen: open,
  lightOn: light,
  brightness: brightness,
  maxBrightness: 255,
  lightWarming: warming,
  coverStopped: stopped,
);

/// A flat panel the test moves by hand; [answer] is what every command returns.
class _Panel extends FlatPanelNotifier {
  final sent = <String>[];
  bool answer = true;
  Object? error;
  int refreshes = 0;

  /// What a refresh reads; null reads nothing new.
  FlatPanelStatus? onRefresh;

  @override
  Future<FlatPanelStatus?> build() async => _panel();

  @override
  Future<bool> apply({bool? openCover, bool? lightOn, int? brightness}) async {
    sent.add(
      [
        if (openCover != null) 'cover=$openCover',
        if (lightOn != null) 'light=$lightOn',
        if (brightness != null) 'brightness=$brightness',
      ].join(' '),
    );
    if (error case final e?) throw e;
    return answer;
  }

  @override
  Future<bool> haltCover() async {
    sent.add('halt');
    return true;
  }

  @override
  Future<void> refresh([client]) async {
    refreshes++;
    if (onRefresh case final s?) state = AsyncData(s);
  }

  void report(FlatPanelStatus? s) => state = AsyncData(s);
}

/// A rig on a slow link: the real flat panel notifier runs over it.
class _SlowLink implements EquipmentDeviceClient<FlatPanelStatus> {
  _SlowLink(this.readTakes);
  final Duration readTakes;
  FlatPanelStatus reads = _panel();

  @override
  Future<FlatPanelStatus?> getStatus() async {
    final s = reads; // as it stood when the read was asked for
    await Future<void>.delayed(readTakes);
    return s;
  }

  @override
  Future<void> command(String subpath, [Map<String, dynamic>? body]) async {}
  @override
  Future<void> connect(DiscoveredDevice device) async {}
  @override
  Future<void> disconnect() async {}
  @override
  Future<void> forget() async {}
  @override
  void close() {}
}

class _Run extends SequenceRunStateNotifier {
  _Run(this.running);
  final bool running;
  @override
  Future<SequenceRunStateInfo?> build() async => running
      ? const SequenceRunStateInfo(runId: 'r', state: SequenceRunState.running)
      : null;
}

/// A rig with one flat panel and one window that shows both commands.
class _Rig {
  _Rig(FakeAsync async, {bool planRunning = false}) {
    c = ProviderContainer(
      overrides: [
        flatPanelProvider.overrideWith(() => panel),
        sequenceRunStateProvider.overrideWith(() => _Run(planRunning)),
      ],
    );
    addTearDown(c.dispose);
    c.listen(flatPanelProvider, (_, _) {});
    windows = [
      c.listen(flatCoverCommandProvider, (_, _) {}),
      c.listen(flatLightCommandProvider, (_, _) {}),
    ];
    async.flushMicrotasks();
  }

  final panel = _Panel();
  late final ProviderContainer c;
  late final List<ProviderSubscription<Object?>> windows;
  final told = <(DeviceCommandRefusal, Object?)>[];

  DeviceCommand<bool> get cover => c.read(flatCoverCommandProvider);
  DeviceCommand<FlatLight> get light => c.read(flatLightCommandProvider);

  void askCover(bool open) => c
      .read(flatCoverCommandProvider.notifier)
      .request(open, onRefused: (r, e) => told.add((r, e)));
  void askLight(FlatLight to) => c
      .read(flatLightCommandProvider.notifier)
      .request(to, onRefused: (r, e) => told.add((r, e)));
}

const _on = (on: true, brightness: null);
const _didntMove = (DeviceCommandRefusal.didntMove, null);

void main() {
  test('a cover that never moves fails after 3 s', () {
    fakeAsync((async) {
      final rig = _Rig(async)..askCover(true);
      async.elapse(const Duration(milliseconds: 2900));
      expect(rig.panel.sent, ['cover=true']);
      expect(rig.cover.inFlight, isTrue);
      async.elapse(const Duration(milliseconds: 200));
      expect(rig.cover.phase, DeviceCommandPhase.idle);
      expect(rig.told, [_didntMove]);
    });
  });

  test('a cover seen moving gets 40 s, and lands when it reads as asked', () {
    fakeAsync((async) {
      final rig = _Rig(async)..askCover(true);
      async.flushMicrotasks();
      rig.panel.report(_panel(runtime: 'cover_moving'));
      async.elapse(const Duration(seconds: 42));
      expect(rig.cover.inFlight, isTrue);
      rig.panel.report(_panel(runtime: 'cover_open', open: true));
      expect(rig.cover.phase, DeviceCommandPhase.landed);
      rig.askCover(false);
      async.flushMicrotasks();
      rig.panel.report(_panel(runtime: 'cover_moving'));
      async.elapse(const Duration(seconds: 44));
      expect(rig.told, [_didntMove]);
    });
  });

  test('a fast cover that no read sees moving lands', () {
    fakeAsync((async) {
      final rig = _Rig(async)..askCover(true);
      async.flushMicrotasks();
      rig.panel.report(_panel(runtime: 'cover_open', open: true));
      expect(rig.cover.phase, DeviceCommandPhase.landed);
    });
  });

  // #2500 — a cover that was stopped part way does not read open either.
  test('a cover that was stopped part way lands where it is sent next', () {
    fakeAsync((async) {
      final rig = _Rig(async);
      rig.panel.report(_panel(stopped: true));
      rig.askCover(false);
      async.flushMicrotasks();
      rig.panel.report(_panel());
      expect(rig.cover.phase, DeviceCommandPhase.landed);
    });
  });

  test('a close that another app stops part way has not landed', () {
    fakeAsync((async) {
      final rig = _Rig(async);
      rig.panel.report(_panel(runtime: 'cover_open', open: true));
      rig.askCover(false);
      async.flushMicrotasks();
      rig.panel.report(_panel(runtime: 'cover_moving'));
      rig.panel.report(_panel(stopped: true));
      expect(rig.cover.phase, isNot(DeviceCommandPhase.landed));
      async.elapse(const Duration(seconds: 41));
      expect(rig.told, [_didntMove]);
    });
  });

  test('after a Stop nobody waits for the cover, nor for the light behind it', () {
    fakeAsync((async) {
      final rig = _Rig(async)..askCover(true);
      async.flushMicrotasks();
      rig.panel.report(_panel(runtime: 'cover_moving'));
      rig.askLight(_on);
      async.flushMicrotasks();
      rig.c.read(stopProvider.notifier).flatCover();
      async.flushMicrotasks();
      rig.panel.report(_panel(stopped: true));
      async.elapse(const Duration(minutes: 1));
      expect(rig.panel.sent, ['cover=true', 'light=true', 'halt']);
      expect(
        (rig.cover.phase, rig.light.phase),
        (DeviceCommandPhase.idle, DeviceCommandPhase.idle),
      );
      expect(rig.told, isEmpty);
    });
  });

  // A faulted cover reads closed to the daemon, wherever it is.
  final open = _panel(runtime: 'cover_open', open: true);
  final moving = _panel(runtime: 'cover_moving');
  final jammed = _panel(runtime: 'error');

  test('a close that jams at once has not landed, though it reads closed', () {
    fakeAsync((async) {
      final rig = _Rig(async);
      rig.panel.report(open);
      rig.askCover(false);
      async.flushMicrotasks();
      rig.panel.report(jammed);
      expect(rig.cover.inFlight, isFalse);
      async.elapse(const Duration(milliseconds: 3100));
      expect(rig.told, [_didntMove]);
    });
  });

  for (final (way, to) in [('open', true), ('closed', false)]) {
    test('a cover that jams on its way $way says so', () {
      fakeAsync((async) {
        final rig = _Rig(async);
        if (!to) rig.panel.report(open);
        rig.askCover(to);
        async.flushMicrotasks();
        rig.panel.report(moving);
        async.elapse(const Duration(seconds: 5));
        rig.panel.report(jammed);
        async.elapse(const Duration(milliseconds: 3100));
        expect(rig.cover.phase, DeviceCommandPhase.idle);
        expect(rig.told, [_didntMove]);
      });
    });
  }

  test('one failed read of a moving cover, which reads closed, is not its end', () {
    fakeAsync((async) {
      final rig = _Rig(async)..askCover(true);
      async.flushMicrotasks();
      rig.panel.report(moving);
      rig.panel.report(_panel());
      async.elapse(const Duration(seconds: 1));
      rig.panel.report(moving);
      async.elapse(const Duration(seconds: 20));
      rig.panel.report(open);
      expect(rig.cover.phase, DeviceCommandPhase.landed);
      expect(rig.told, isEmpty);
    });
  });

  test('a panel whose light is broken still closes: its fault was there with the cover open', () {
    fakeAsync((async) {
      final rig = _Rig(async);
      rig.panel.report(_panel(runtime: 'error', open: true));
      rig.askCover(false);
      async.flushMicrotasks();
      rig.panel.report(moving);
      rig.panel.report(jammed);
      expect(rig.cover.phase, DeviceCommandPhase.landed);
    });
  });

  test('closing a jammed cover to clear it is followed until it reads closed', () {
    fakeAsync((async) {
      final rig = _Rig(async);
      rig.panel.report(jammed);
      rig.askCover(false);
      async.elapse(const Duration(seconds: 1));
      expect(rig.cover.inFlight, isFalse);
      rig.panel.report(_panel());
      expect(rig.cover.phase, DeviceCommandPhase.landed);
    });
  });

  test(
    'while a plan runs the cover and the light ask first and send nothing',
    () {
      fakeAsync((async) {
        final rig = _Rig(async, planRunning: true)
          ..askCover(true)
          ..askLight(_on);
        async.flushMicrotasks();
        expect(rig.cover.phase, DeviceCommandPhase.asking);
        expect(rig.light.phase, DeviceCommandPhase.asking);
        rig.c.read(flatCoverCommandProvider.notifier).cancel();
        expect(rig.panel.sent, isEmpty);
        rig.c.read(flatLightCommandProvider.notifier).confirm();
        async.flushMicrotasks();
        expect(rig.panel.sent, ['light=true']);
      });
    },
  );

  test('a light that comes on lands with no motion to see', () {
    fakeAsync((async) {
      final rig = _Rig(async)..askLight((on: null, brightness: 80));
      async.flushMicrotasks();
      expect(rig.panel.sent, ['brightness=80']);
      rig.panel.report(_panel(light: true, brightness: 40));
      expect(rig.light.inFlight, isNotNull, reason: 'not at its level yet');
      rig.panel.report(_panel(light: true, brightness: 80));
      expect(rig.light.phase, DeviceCommandPhase.landed);
      expect(rig.told, isEmpty);
    });
  });

  test('the same brightness again is no failure', () {
    fakeAsync((async) {
      final rig = _Rig(async);
      rig.panel.report(_panel(light: true, brightness: 80));
      rig.askLight((on: null, brightness: 80));
      async.elapse(const Duration(seconds: 5));
      expect(rig.light.phase, DeviceCommandPhase.landed);
      expect(rig.told, isEmpty);
    });
  });

  test('a light that stays off fails after 3 s', () {
    fakeAsync((async) {
      final rig = _Rig(async)..askLight(_on);
      async.elapse(const Duration(milliseconds: 3100));
      expect(rig.told, [_didntMove]);
      expect(rig.light.inFlight, isNull);
    });
  });

  test('on a slow link a light that came on in time is no failure', () {
    for (final takes in const [100, 400, 600, 700, 900, 2500]) {
      fakeAsync((async) {
        final link = _SlowLink(Duration(milliseconds: takes));
        final c = ProviderContainer(
          overrides: [
            flatPanelApiProvider.overrideWithValue(link),
            wsEventsProvider.overrideWith((ref) => const Stream<WsEvent>.empty()),
            sequenceRunStateProvider.overrideWith(() => _Run(false)),
          ],
        );
        addTearDown(c.dispose);
        c.listen(flatPanelProvider, (_, _) {});
        c.listen(flatLightCommandProvider, (_, _) {});
        async.elapse(const Duration(seconds: 3));
        final told = <Object?>[];
        c
            .read(flatLightCommandProvider.notifier)
            .request(_on, onRefused: (refusal, _) => told.add(refusal));
        // The check comes 3 s after the first re-read is in.
        async.elapse(Duration(milliseconds: takes + 2900));
        link.reads = _panel(light: true, brightness: 255);
        async.elapse(const Duration(seconds: 10));
        expect(told, isEmpty, reason: 'reads take $takes ms');
        expect(
          c.read(flatLightCommandProvider).phase,
          DeviceCommandPhase.landed,
        );
      });
    }
  });

  test('the light is read again every half second', () {
    fakeAsync((async) {
      final rig = _Rig(async)..askLight(_on);
      async.elapse(const Duration(milliseconds: 2100));
      expect(rig.panel.refreshes, 4);
    });
  });

  test('a warming light is still on its way, not a failure', () {
    fakeAsync((async) {
      final rig = _Rig(async)..askLight(_on);
      async.flushMicrotasks();
      rig.panel.report(_panel(warming: true));
      async.elapse(const Duration(seconds: 20));
      expect(rig.light.inFlight, isNotNull);
      rig.panel.report(_panel(light: true, brightness: 255));
      expect(rig.light.phase, DeviceCommandPhase.landed);
    });
  });

  test('a light asked for while the cover travels waits for it, and gets 3 s more once it rests', () {
    fakeAsync((async) {
      final rig = _Rig(async)..askCover(false);
      async.flushMicrotasks();
      rig.panel.report(_panel(runtime: 'cover_moving'));
      rig.askLight(_on);
      async.elapse(const Duration(seconds: 25));
      expect(rig.panel.sent, ['cover=false', 'light=true']);
      expect(rig.light.inFlight, isNotNull);
      rig.panel.report(_panel());
      async.elapse(const Duration(milliseconds: 2900));
      expect(rig.light.inFlight, isNotNull, reason: 'the daemon sends it now');
      async.elapse(const Duration(milliseconds: 200));
      expect(rig.told, [_didntMove]);
    });
  });

  test('a cover jammed under a light command ends it after 43 s', () {
    fakeAsync((async) {
      final rig = _Rig(async);
      rig.panel.report(_panel(runtime: 'cover_moving'));
      rig.askLight(_on);
      async.elapse(const Duration(seconds: 42));
      expect(rig.light.inFlight, isNotNull);
      async.elapse(const Duration(seconds: 2));
      expect(rig.told, [_didntMove]);
    });
  });

  test('a dropped change is busy, a failed one carries its error', () {
    fakeAsync((async) {
      final rig = _Rig(async);
      rig.panel.answer = false;
      rig.askCover(true);
      async.flushMicrotasks();
      final jammed = StateError('jammed');
      rig.panel.error = jammed;
      rig.askLight(_on);
      async.flushMicrotasks();
      expect(rig.told, [
        (DeviceCommandRefusal.busy, null),
        (DeviceCommandRefusal.failed, jammed),
      ]);
    });
  });

  test('a cover is followed to its end with the window closed', () {
    fakeAsync((async) {
      final rig = _Rig(async)..askCover(true);
      async.flushMicrotasks();
      for (final w in rig.windows) {
        w.close();
      }
      // Seen only because the module reads the panel again by itself.
      rig.panel.onRefresh = _panel(runtime: 'cover_moving');
      async.elapse(const Duration(seconds: 20));
      rig.panel.onRefresh = _panel(runtime: 'cover_open', open: true);
      async.elapse(const Duration(seconds: 2));
      expect(rig.cover.phase, DeviceCommandPhase.landed);
      expect(async.pendingTimers, isEmpty);
      rig.askCover(false);
      async.elapse(const Duration(seconds: 4));
      expect(rig.told, [_didntMove], reason: 'and a failure still says so');
    });
  });
}
