import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/box_api.dart';
import 'package:openastroara/services/server_api.dart' show RigUse;
import 'package:openastroara/state/remote_access_state.dart';
import 'package:openastroara/state/saved_server_state.dart';

import '../helpers/fake_box.dart';

const _host = '192.0.2.7';

/// Runs [work] with the page open on [box].
void _open(
  FakeBox box,
  void Function(
    FakeAsync time,
    RemoteAccessNotifier press,
    RemoteAccess Function() now,
  )
  work,
) => fakeAsync((time) {
  final container = ProviderContainer(
    overrides: [
      ...box.overrides(_host).cast(),
      activeServerProvider.overrideWithValue(
        const AraServer(hostname: _host, port: 5555),
      ),
    ],
  );
  final page = container.listen(remoteAccessProvider, (_, _) {});
  time.elapse(const Duration(milliseconds: 100));
  work(time, container.read(remoteAccessProvider.notifier), page.read);
  page.close();
  container.dispose();
  time.elapse(const Duration(minutes: 1));
  final asked = box.asked;
  time.elapse(const Duration(minutes: 5));
  expect(box.asked, asked, reason: 'a closed page asks nothing');
});

void main() {
  const moment = Duration(milliseconds: 100);

  test('opening the page changes nothing on the SBC, and it is asked often only while something happens (#2552)', () {
    final box = FakeBox.rig();
    _open(box, (time, _, now) {
      expect(now().status?.state, TailscaleState.notInstalled);
      box.asked = 0;
      time.elapse(const Duration(seconds: 30));
      expect(box.asked, 2);
      box.tailscale = tailscaleSample('needs_login');
      time.elapse(const Duration(seconds: 15));
      box.asked = 0;
      time.elapse(const Duration(seconds: 10));
      expect(box.asked, 5);
      expect(box.told, isEmpty);
    });
  });

  test('an installation waits for a free rig, and says why (#2552)', () {
    for (final (use, problem) in [
      (RigUse.busy, BoxProblem.busy),
      (RigUse.busyOther, BoxProblem.busy),
      (RigUse.tracking, BoxProblem.tracking),
      (RigUse.unclear, BoxProblem.rigUnclear),
    ]) {
      // One that does not answer can be an installation that was cut off.
      for (final state in ['not_installed', 'not_answering']) {
        final box = FakeBox.rig()
          ..rigUse = use
          ..tailscale = tailscaleSample(state);
        _open(box, (time, press, now) {
          press.turnOn();
          time.elapse(moment);
          expect(now().refusal?.problem, problem);
          expect(box.told, isEmpty, reason: '$use $state');
          time.elapse(const Duration(seconds: 20));
          expect(
            now().refusal?.problem,
            problem,
            reason: 'it stays to be read',
          );
          box.rigUse = RigUse.free;
          press.turnOn();
          time.elapse(moment);
          expect((box.told.single, now().refusal), ('tailscale/on', null));
        });
      }
    }
  });

  test('a rig in use holds back no Turn off, no Unlink and no Turn on without an installation (#2552)', () {
    final box = FakeBox.rig()
      ..rigUse = RigUse.busy
      ..tailscale = tailscaleSample('connected')
      ..tailscaleNext['on'] = tailscaleSample('connected');
    _open(box, (time, press, now) {
      press.turnOff();
      time.elapse(moment);
      expect(now().status?.state, TailscaleState.off);
      press.turnOn();
      time.elapse(moment);
      expect(now().status?.state, TailscaleState.connected);
      press.unlink();
      time.elapse(moment);
      expect(now().status?.linked, isFalse);
      expect(box.told, ['tailscale/off', 'tailscale/on', 'tailscale/unlink']);
      expect(box.askedUse, 0);
    });
  });

  test('a press that loses its SBC is not sent again, and the page says that nothing answers (#2552)', () {
    final box = FakeBox.rig()..tailscale = tailscaleSample('connected');
    _open(box, (time, press, now) {
      box.off = true;
      press.turnOff();
      time.elapse(moment);
      expect((now().asking, now().refusal), (false, null));
      time.elapse(const Duration(seconds: 3));
      expect(now().silent, isTrue);
      expect(
        now().status?.viaTailscale,
        isTrue,
        reason: 'the page can say what cut it off',
      );
      box.off = false;
      time.elapse(const Duration(seconds: 3));
      expect(now().silent, isFalse);
      expect(box.told, isEmpty);
    });
  });

  test('an AlpacaBridge without remote access is too old, until it is replaced (#2552)', () {
    final box = FakeBox.rig()..tailscale = null;
    _open(box, (time, _, now) {
      expect(now().tooOld, isTrue);
      box.tailscale = tailscaleSample('not_installed');
      time.elapse(const Duration(seconds: 15));
      expect(
        (now().tooOld, now().status?.state),
        (false, TailscaleState.notInstalled),
      );
    });
  });

  test('the Alpaca server of another maker is not too old, and is asked nothing more (#2552)', () {
    final box = FakeBox.rig()..foreign = true;
    _open(box, (time, _, now) {
      expect((now().tooOld, now().silent, now().status), (false, true, null));
      box.asked = 0;
      time.elapse(const Duration(minutes: 2));
      expect(box.asked, 0);
      expect(box.told, isEmpty);
    });
  });

  test('a refused question says why, until the SBC answers (#2552)', () {
    final box = FakeBox.rig();
    _open(box, (time, _, now) {
      box.refusesHost = true;
      time.elapse(const Duration(seconds: 15));
      expect(now().refusal?.words, contains('is not allowed'));
      box.refusesHost = false;
      time.elapse(const Duration(seconds: 15));
      expect(now().refusal, isNull);
    });
  });

  test('one slow answer of Tailscale does not hold up a sign-in (#2552)', () {
    final box = FakeBox.rig()..tailscale = tailscaleSample('needs_login');
    _open(box, (time, _, now) {
      box.tailscale = tailscaleSample('not_answering');
      time.elapse(const Duration(seconds: 2));
      expect(now().status?.state, TailscaleState.notAnswering);
      box.tailscale = tailscaleSample('needs_login');
      time.elapse(const Duration(seconds: 2));
      expect(now().status?.loginUrl, isNotNull);
    });
  });
}
