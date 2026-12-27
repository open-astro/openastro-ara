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
}
