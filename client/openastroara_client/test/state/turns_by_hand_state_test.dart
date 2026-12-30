import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/rotator_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/server_api.dart' show ServerInfo;
import 'package:openastroara/state/box_state.dart' show newRigInfoProvider;
import 'package:openastroara/state/equipment/rotator_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/turns_by_hand_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

const _rig = AraServer(hostname: 'rig', port: 5555);

class _NoRotator extends RotatorNotifier {
  @override
  Future<RotatorStatus?> build() async => null;
}

class _Link extends Notifier<bool> {
  @override
  bool build() => true;
  void set(bool up) => state = up;
}

final _link = NotifierProvider<_Link, bool>(_Link.new);

void main() {
  ServerInfo info({bool turns = true}) =>
      ServerInfo(name: 'rig', version: '1', apiVersion: 'v1', cameraTurns: turns);

  ProviderContainer app(Future<ServerInfo> Function(AraServer) ask) {
    final c = ProviderContainer(
      overrides: [
        activeServerProvider.overrideWithValue(_rig),
        rotatorProvider.overrideWith(_NoRotator.new),
        newRigInfoProvider.overrideWithValue(ask),
        serverLinkUpProvider.overrideWith((ref) => ref.watch(_link)),
      ],
    );
    addTearDown(c.dispose);
    c.listen(turnsByHandProvider, (_, _) {});
    return c;
  }

  for (final (what, ask, byHand) in [
    ('a rig that waits for the camera', (AraServer _) async => info(), true),
    ('an older rig', (AraServer _) async => info(turns: false), false),
    ('a rig that gives no answer', (AraServer _) => Future<ServerInfo>.error('no answer'), false),
  ]) {
    test('whether the camera is turned by hand: $what', () async {
      final c = app(ask);
      expect(c.read(turnsByHandProvider), isFalse, reason: 'not known yet');
      await pumpEventQueue();
      expect(c.read(turnsByHandProvider), byHand);
    });
  }

  test('a rig that was updated is asked again when it is back', () async {
    var updated = false;
    final c = app((_) async => info(turns: updated));
    await pumpEventQueue();
    expect(c.read(turnsByHandProvider), isFalse);
    c.read(_link.notifier).set(false);
    await pumpEventQueue();
    updated = true;
    c.read(_link.notifier).set(true);
    await pumpEventQueue();
    expect(c.read(turnsByHandProvider), isTrue);
  });

  test('a rig that did not answer once is asked again', () {
    fakeAsync((time) {
      var asked = 0;
      final c = app((_) async {
        if (++asked == 1) throw DioException(requestOptions: RequestOptions());
        return info();
      });
      time.flushMicrotasks();
      expect((asked, c.read(turnsByHandProvider)), (1, false));
      time.elapse(const Duration(seconds: 1));
      expect((asked, c.read(turnsByHandProvider)), (2, true));
      time.elapse(const Duration(hours: 1));
      expect(asked, 2, reason: 'it answered');
    });
  });

  test('a rig that never answers is not asked in a busy loop', () {
    fakeAsync((time) {
      var asked = 0;
      final c = app((_) async {
        asked++;
        throw DioException(requestOptions: RequestOptions());
      });
      time.elapse(const Duration(seconds: 10));
      expect(asked, inInclusiveRange(2, 7), reason: 'the waits get longer');
      expect(c.read(turnsByHandProvider), isFalse);
      time.elapse(const Duration(hours: 1));
      expect(asked, lessThan(15));
    });
  });

  test('a rig that comes back after a long time is asked more than once', () {
    fakeAsync((time) {
      var asked = 0;
      var answers = false;
      final c = app((_) async {
        asked++;
        if (!answers) throw DioException(requestOptions: RequestOptions());
        return info();
      });
      time.elapse(const Duration(hours: 1));
      final before = asked;
      c.read(_link.notifier).set(false);
      time.elapse(Duration.zero);
      c.read(_link.notifier).set(true);
      time.elapse(Duration.zero);
      expect(asked, before + 1, reason: 'asked at once, and that request is lost too');
      answers = true;
      time.elapse(const Duration(seconds: 1));
      expect((asked, c.read(turnsByHandProvider)), (before + 2, true));
    });
  });

  test('a rig that said it waits keeps that when a later request is lost', () {
    fakeAsync((time) {
      var answers = true;
      final c = app((_) async {
        if (!answers) throw DioException(requestOptions: RequestOptions());
        return info();
      });
      time.elapse(Duration.zero);
      expect(c.read(turnsByHandProvider), isTrue);
      answers = false;
      c.read(_link.notifier).set(false);
      time.elapse(Duration.zero);
      c.read(_link.notifier).set(true);
      time.elapse(const Duration(hours: 1));
      expect(c.read(turnsByHandProvider), isTrue);
    });
  });
}
