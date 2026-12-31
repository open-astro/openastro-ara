import 'dart:async';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/last_rig_service.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/server_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/stop_state.dart';

final _en = lookupAppLocalizations(const Locale('en'));

const _backyard = AraServer(
  hostname: '10.0.0.5',
  port: 5555,
  mdnsName: 'backyard',
);

/// The same rig after its address changed.
const _backyardMoved = AraServer(
  hostname: '10.0.0.9',
  port: 5555,
  mdnsName: 'backyard',
);
const _other = AraServer(hostname: '10.0.0.7', port: 5555, mdnsName: 'dome');

class _Servers extends SavedServersNotifier {
  @override
  Future<List<AraServer>> build() async => const [];

  void connect(AraServer? rig) => state = AsyncData([?rig]);
}

class _Last implements LastRigService {
  const _Last(this.rig);
  final LastRig? rig;
  @override
  Future<LastRig?> load() async => rig;
  @override
  Future<void> save(LastRig rig) async {}
}

Future<ProviderContainer> _app({AraServer? rig, LastRig? last}) async {
  final c = ProviderContainer(
    overrides: [
      savedServersProvider.overrideWith(_Servers.new),
      lastRigServiceProvider.overrideWithValue(_Last(last)),
    ],
  );
  addTearDown(c.dispose);
  await c.read(savedServersProvider.future);
  await c.read(lastRigProvider.future);
  _connect(c, rig);
  return c;
}

void _connect(ProviderContainer c, AraServer? rig) =>
    (c.read(savedServersProvider.notifier) as _Servers).connect(rig);

List<SimpleMessage> _messages(ProviderContainer c) =>
    c.read(simpleMessagesProvider);

Future<void> _sendAgain(ProviderContainer c) async {
  final m = _messages(c).single;
  c.read(simpleMessagesProvider.notifier).answer(m, m.actions.single);
  await pumpEventQueue();
}

/// A device that takes a stop when [takes], after [answer] if there is one.
class _Device {
  var sent = 0;
  var takes = true;
  Completer<void>? answer;

  Future<bool> stop() async {
    sent++;
    final ok = takes;
    await answer?.future;
    if (!ok) throw StateError('It said no.');
    return true;
  }
}

void main() {
  test('a stop with no rig is not sent, says so in both looks, and Send again sends it', () async {
    final c = await _app();
    final stops = c.read(stopProvider.notifier);
    for (final (send, words) in [
      (stops.mount, _en.stopFailedMount),
      (() => stops.run('run'), _en.stopFailedPlan),
      (
        () => stops.run('run', what: StopOf.calibration),
        _en.stopFailedCalibration,
      ),
      (stops.polarAlign, _en.stopFailedPolarAlign),
      (
        () => stops.polarAligner(inRoutine: false),
        _en.stopFailedPolarAligner,
      ),
      (stops.guiding, _en.stopFailedGuiding),
      (stops.rotator, _en.stopFailedRotator),
    ]) {
      expect(await send(), isFalse);
      final m = _messages(c).single;
      expect((m.title, m.detail), (words, _en.stopNotSent));
      expect((m.kind, m.sticky, m.bothLooks), (
        SimpleMessageKind.error,
        true,
        true,
      ));
      c.read(simpleMessagesProvider.notifier).dismiss(m.id);
    }
    var connected = false;
    expect(
      await stops.send(StopOf.mount, () async => connected),
      isFalse,
    );
    connected = true;
    await _sendAgain(c);
    expect(_messages(c), isEmpty);
  });

  test('a stop never goes to another rig than the one it was for', () async {
    for (final (rig, last) in [
      (_backyard, null),
      (null, const LastRig('backyard')),
    ]) {
      final c = await _app(rig: rig, last: last);
      final mount = _Device()..takes = false;
      await c.read(stopProvider.notifier).send(StopOf.mount, mount.stop);
      expect(mount.sent, 1);
      _connect(c, _other);
      mount.takes = true;
      await _sendAgain(c);
      expect(mount.sent, 1, reason: 'the other rig is left alone');
      expect(_messages(c).single.detail, _en.estopNotReached('backyard'));
      c.read(stopProvider.notifier).worked(StopOf.mount);
      expect(_messages(c), hasLength(1), reason: "the other rig's mount");
      _connect(c, _backyardMoved);
      await _sendAgain(c);
      expect(mount.sent, 2);
      expect(_messages(c), isEmpty);
    }
  });

  test('two stops at once both go out, and the later one has the last word', () async {
    final c = await _app(rig: _backyard);
    final stops = c.read(stopProvider.notifier);
    final mount = _Device();
    final slow = mount.answer = Completer<void>();
    mount.takes = false;
    final first = stops.send(StopOf.mount, mount.stop);
    mount
      ..answer = null
      ..takes = true;
    expect(await stops.send(StopOf.mount, mount.stop), isTrue);
    expect(mount.sent, 2);
    slow.complete();
    expect(await first, isFalse);
    expect(_messages(c), isEmpty, reason: 'the mount stopped after it');

    mount.takes = false;
    await Future.wait([
      stops.send(StopOf.mount, mount.stop),
      stops.send(StopOf.mount, mount.stop),
    ]);
    expect(_messages(c), hasLength(1), reason: 'said once');
  });

  test('a stop that works ends the message of its own thing only', () async {
    final c = await _app(rig: _backyard);
    final stops = c.read(stopProvider.notifier);
    final it = _Device()..takes = false;
    await stops.send(StopOf.mount, it.stop);
    await stops.send(StopOf.rotator, it.stop);
    expect([for (final m in _messages(c)) m.title], [
      _en.stopFailedRotator,
      _en.stopFailedMount,
    ]);
    it.takes = true;
    await stops.send(StopOf.rotator, it.stop);
    expect(_messages(c).single.title, _en.stopFailedMount);
  });
}
