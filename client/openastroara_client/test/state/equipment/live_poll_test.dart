import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/switch_device.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/guider_api.dart';
import 'package:openastroara/services/switch_api.dart';
import 'package:openastroara/state/equipment/switch_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

/// #2502 — the guider and the switches are read slowly while a screen shows
/// them, so that one that goes silent is noticed.

class _Guider extends Fake implements GuiderClient {
  _Guider(this.rig);
  final _Rig rig;
  @override
  Future<GuiderStatus?> getStatus() async {
    rig.read();
    return GuiderStatus(
      deviceId: 'g',
      name: 'Guider',
      connectionState: rig.connected ? GuiderConnectionState.connected : GuiderConnectionState.disconnected,
      runtimeState: GuiderRuntimeState.stopped,
    );
  }
}

class _Switches extends Fake implements SwitchClient {
  _Switches(this.rig);
  final _Rig rig;
  @override
  Future<List<SwitchDevice>> getAll() async {
    rig.read();
    return [
      SwitchDevice(
        deviceId: 's',
        alpacaDeviceNumber: 0,
        name: 'Switch',
        connectionState: rig.connected ? SwitchConnectionState.connected : SwitchConnectionState.disconnected,
        ports: const [],
      ),
    ];
  }
}

class _Rig {
  var connected = true;
  var silent = false;
  var reads = 0;

  void read() {
    reads++;
    if (silent) throw StateError('no answer');
  }
}

typedef _Device = ({
  AsyncNotifierProvider<AsyncNotifier<Object?>, Object?> provider,
  Future<void> Function(ProviderContainer c) refresh,
});

final _devices = <String, _Device>{
  'guider': (
    provider: guiderStatusProvider,
    refresh: (c) => c.read(guiderStatusProvider.notifier).refresh(),
  ),
  'switches': (
    provider: switchListProvider,
    refresh: (c) => c.read(switchListProvider.notifier).refresh(),
  ),
};

void main() {
  for (final MapEntry(key: name, value: device) in _devices.entries) {
      late _Rig rig;

      void run(void Function(FakeAsync time, ProviderContainer c) body) => fakeAsync((time) {
        rig = _Rig();
        final c = ProviderContainer(
          overrides: [
            guiderApiProvider.overrideWithValue(_Guider(rig)),
            switchApiProvider.overrideWithValue(_Switches(rig)),
            wsEventsProvider.overrideWith((ref) => const Stream<WsEvent>.empty()),
            serverLinkUpProvider.overrideWithValue(true),
          ],
        );
        body(time, c);
        c.dispose();
        expect(time.pendingTimers, isEmpty);
      });

      void pass(FakeAsync time, int seconds) {
        time.elapse(Duration(seconds: seconds));
        time.flushMicrotasks();
      }

      test('$name: a connected one is read every 15 s, also after a failed read', () => run((time, c) {
        c.listen(device.provider, (_, _) {});
        pass(time, 1);
        expect(rig.reads, 1);
        pass(time, 30);
        expect(rig.reads, 3);
        rig.silent = true;
        pass(time, 60);
        expect(rig.reads, 7);
        expect(c.read(device.provider).hasError, isTrue);
        pass(time, 30);
        expect(rig.reads, 9);
        rig.silent = false;
        pass(time, 15);
        expect(c.read(device.provider).hasError, isFalse);
      }));

      test('$name: with nothing listening no read goes out, and a listener brings them back', () => run((time, c) {
        final screen = c.listen(device.provider, (_, _) {});
        pass(time, 1);
        screen.close();
        pass(time, 300);
        expect(rig.reads, 1);
        c.listen(device.provider, (_, _) {});
        pass(time, 1);
        expect(rig.reads, 2);
        pass(time, 15);
        expect(rig.reads, 3);
      }));

      test('$name: read once with nobody listening starts no poll', () => run((time, c) {
        c.read(device.provider);
        pass(time, 300);
        expect(rig.reads, 1);
      }));

      test('$name: a faster poll leaves the slow one nothing to read', () => run((time, c) {
        c.listen(device.provider, (_, _) {});
        pass(time, 1);
        for (var i = 0; i < 12; i++) {
          pass(time, 10);
          device.refresh(c);
          time.flushMicrotasks();
        }
        expect(rig.reads, 13);
      }));

      test('$name: a provider that builds again at each status asks for no read', () => run((time, c) {
        final from = Provider((ref) => ref.watch(device.provider));
        c.listen(from, (_, _) {});
        pass(time, 1);
        expect(rig.reads, 1);
        pass(time, 30);
        expect(rig.reads, 3);
      }));

      test('$name: one that is not connected is not polled', () => run((time, c) {
        rig.connected = false;
        final screen = c.listen(device.provider, (_, _) {});
        pass(time, 300);
        expect(rig.reads, 1);
        screen.close();
        c.listen(device.provider, (_, _) {});
        pass(time, 300);
        expect(rig.reads, 1);
      }));

      test('$name: one failed read of one that is not connected is no error', () => run((time, c) {
        rig.connected = false;
        c.listen(device.provider, (_, _) {});
        pass(time, 1);
        rig.silent = true;
        device.refresh(c);
        time.flushMicrotasks();
        expect(rig.reads, 2);
        expect(c.read(device.provider).hasError, isFalse);
      }));
  }
}
