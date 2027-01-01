import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/guider_api.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

/// #2502 — reads and commands of the guider in a random order. When all is
/// quiet again, the client must say what the guider is.

/// As the client throws it. Riverpod reads again after an Exception, and not
/// after an Error.
final _noAnswer = DioException(requestOptions: RequestOptions());

class _Guider extends Fake implements GuiderClient {
  _Guider(this._random) : _known = _random.nextBool() {
    Timer(Duration(milliseconds: [0, 900, 3000][_random.nextInt(3)]), () => _up = true);
  }

  final Random _random;

  /// False: a rig that has no guider until a Connect.
  final bool _known;
  var state = GuiderConnectionState.disconnected;
  var runtime = GuiderRuntimeState.stopped;

  /// Every call is answered, and at once.
  var healthy = false;
  var _closed = false;

  /// False for the first seconds, as when the app starts: no read is answered.
  var _up = false;

  Future<void> _wait(List<int> milliseconds) =>
      Future<void>.delayed(Duration(milliseconds: healthy ? 0 : milliseconds[_random.nextInt(milliseconds.length)]));

  bool _oneIn(int n) => !healthy && _random.nextInt(n) == 0;

  GuiderStatus? get truth => !_known && state == GuiderConnectionState.disconnected
      ? null
      : GuiderStatus(deviceId: 'g', name: 'Guider', connectionState: state, runtimeState: runtime);

  @override
  Future<GuiderStatus?> getStatus() async {
    final fails = !_up || _oneIn(3);
    await _wait([0, 20, 300]);
    final answer = truth;
    await _wait([0, 20, 300, 3000]);
    if (fails || _closed) throw _noAnswer;
    return answer;
  }

  Future<void> _command(void Function() act) async {
    final refused = _oneIn(4);
    await _wait([0, 50, 1000]);
    if (refused || _closed) throw _noAnswer;
    act();
    await _wait([0, 50, 1000]);
  }

  @override
  Future<void> connect({String host = '', int port = 0}) => _command(() {
        state = GuiderConnectionState.connecting;
        runtime = GuiderRuntimeState.stopped;
        Timer(Duration(milliseconds: [50, 3000][_random.nextInt(2)]), () {
          if (state == GuiderConnectionState.connecting) state = GuiderConnectionState.connected;
        });
      });

  @override
  Future<void> disconnect() => _command(() {
        state = GuiderConnectionState.disconnected;
        runtime = GuiderRuntimeState.stopped;
      });

  @override
  Future<String?> startGuiding() async {
    if (_closed || state != GuiderConnectionState.connected) throw _noAnswer;
    runtime = GuiderRuntimeState.guiding;
    return 'op';
  }

  @override
  void close() => _closed = true;
}

class _Rig extends Notifier<_Guider> {
  _Rig(this._random);
  final Random _random;
  @override
  _Guider build() => _Guider(_random);
  void change() => state = _Guider(_random);
}

/// What the client says last, next to what the guider is.
(String, String) _endOf(int seed, {required bool simple}) => fakeAsync((time) {
      final random = Random(seed);
      final rig = NotifierProvider<_Rig, _Guider>(() => _Rig(random));
      final c = ProviderContainer(overrides: [
        guiderApiProvider.overrideWith((ref) {
          final guider = ref.watch(rig);
          ref.onDispose(guider.close);
          return guider;
        }),
        wsEventsProvider.overrideWith((ref) => const Stream<WsEvent>.empty()),
      ]);
      c.listen(guiderStatusProvider, (_, _) {});
      if (simple) c.listen(guiderPollProvider, (_, _) {});
      final guider = c.read(guiderStatusProvider.notifier);
      for (var step = 0; step < 6; step++) {
        time.elapse(Duration(milliseconds: [0, 10, 300, 3000][random.nextInt(4)]));
        switch (random.nextInt(8)) {
          case < 4:
            unawaited(guider.refresh());
          case < 6:
            unawaited(guider.connect());
          case 6:
            unawaited(guider.disconnect());
          // Not both in one run: a start goes on reading the rig it began on.
          case _ when seed.isEven:
            unawaited(guider.startGuiding().catchError((Object _) {}));
          default:
            c.read(rig.notifier).change();
        }
      }
      time.elapse(const Duration(seconds: 7));
      c.read(rig).healthy = true;
      // The slowest read that was still out (3.3 s), then one poll (15 s).
      time.elapse(const Duration(seconds: 19));
      String words(GuiderStatus? s) => '${s?.connectionState.name} ${s?.runtimeState.name}';
      final said = c.read(guiderStatusProvider);
      final end = (said is AsyncData && !said.isLoading ? words(said.value) : '$said', words(c.read(rig).truth));
      c.dispose();
      time.elapse(const Duration(minutes: 1));
      return end;
    });

void main() {
  for (final simple in [false, true]) {
    test('the guider is true after any order of reads and commands (simple: $simple)', () {
      final wrong = <String>[];
      for (var seed = 0; seed < 200; seed++) {
        final (said, truth) = _endOf(seed, simple: simple);
        if (said != truth) wrong.add('seed $seed: says $said, is $truth');
      }
      expect(wrong, isEmpty);
    });
  }
}
