import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/guider_api.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

/// #2502 — a Connect or Disconnect of the guider ends with its rig, and in time.

/// As the client throws it. Riverpod reads again after an Exception, and not
/// after an Error.
final _noAnswer = DioException(requestOptions: RequestOptions());

class _Guider extends Fake implements GuiderClient {
  _Guider(this.state, {this.readTakes = Duration.zero});

  /// As it is when a read asks; null: the rig has no guider.
  GuiderConnectionState? state;
  Duration readTakes;
  var readFails = false;
  var reads = 0;

  /// The answer to a Connect or Disconnect, at once while null.
  Completer<void>? command;

  @override
  Future<GuiderStatus?> getStatus() async {
    reads++;
    final now = state;
    await Future<void>.delayed(readTakes);
    if (readFails) throw _noAnswer;
    if (now == null) return null;
    return GuiderStatus(
      deviceId: 'g',
      name: 'Guider',
      connectionState: now,
      runtimeState: GuiderRuntimeState.stopped,
    );
  }

  @override
  Future<void> connect({String host = '', int port = 0}) async => command?.future;

  @override
  Future<void> disconnect() async => command?.future;

  /// As a closed client does.
  @override
  void close() => readFails = true;
}

class _Rig extends Notifier<_Guider> {
  @override
  _Guider build() => _Guider(GuiderConnectionState.disconnected);
  void go(_Guider guider) => state = guider;
}

final _rig = NotifierProvider<_Rig, _Guider>(_Rig.new);

class _Link extends Notifier<bool> {
  @override
  bool build() => true;
  void set(bool up) => state = up;
}

final _link = NotifierProvider<_Link, bool>(_Link.new);

void main() {
  void run(void Function(FakeAsync time, ProviderContainer c, List<AsyncValue<GuiderStatus?>> seen) body) =>
      fakeAsync((time) {
        final c = ProviderContainer(overrides: [
          guiderApiProvider.overrideWith((ref) {
            final guider = ref.watch(_rig);
            ref.onDispose(guider.close);
            return guider;
          }),
          wsEventsProvider.overrideWith((ref) => const Stream<WsEvent>.empty()),
          serverLinkUpProvider.overrideWith((ref) => ref.watch(_link)),
        ]);
        final seen = <AsyncValue<GuiderStatus?>>[];
        c.listen(guiderStatusProvider, (_, next) => seen.add(next));
        time.elapse(const Duration(seconds: 1));
        body(time, c, seen);
        c.dispose();
        time.elapse(const Duration(minutes: 1));
      });

  for (final (how, other) in [
    ('connects', () => _Guider(GuiderConnectionState.connecting)),
    (
      'is slow',
      () => _Guider(GuiderConnectionState.connected, readTakes: const Duration(seconds: 3)),
    ),
  ]) {
    test('a Connect that waits ends with its rig: the new one $how and gets no error', () => run((time, c, seen) {
      final first = c.read(_rig)..state = GuiderConnectionState.connecting;
      unawaited(c.read(guiderStatusProvider.notifier).connect());
      time.elapse(const Duration(seconds: 2));
      final reads = first.reads;
      seen.clear();
      final second = other();
      c.read(_rig.notifier).go(second);
      time.elapse(const Duration(seconds: 20));
      expect(seen.where((s) => s.hasError), isEmpty);
      expect(c.read(guiderStatusProvider).value?.connectionState, second.state);
      expect(first.reads, reads);
    }));
  }

  for (final (how, send) in <(String, Future<void> Function(GuiderStatusNotifier))>[
    ('Connect', (n) => n.connect()),
    ('Disconnect', (n) => n.disconnect()),
  ]) {
    for (final (ends, end) in <(String, void Function(Completer<void>))>[
      ('fails', (answer) => answer.completeError(_noAnswer)),
      ('is accepted', (answer) => answer.complete()),
    ]) {
      test('a $how that $ends after a change of rig is no error of the new rig', () => run((time, c, seen) {
        final first = c.read(_rig);
        final answer = first.command = Completer();
        final reads = first.reads;
        unawaited(send(c.read(guiderStatusProvider.notifier)));
        time.elapse(const Duration(seconds: 1));
        c.read(_rig.notifier).go(_Guider(GuiderConnectionState.connected));
        time.elapse(const Duration(seconds: 1));
        seen.clear();
        end(answer);
        time.elapse(const Duration(seconds: 1));
        expect(seen, isEmpty);
        expect(first.reads, reads);
        expect(c.read(guiderStatusProvider).value?.isConnected, isTrue);
      }));
    }
  }

  for (final before in [null, GuiderConnectionState.disconnected]) {
    test('a read from before a Connect that lands after it changes nothing ($before)', () => run((time, c, seen) {
      final guider = c.read(_rig)
        ..state = before
        ..readTakes = const Duration(seconds: 4);
      unawaited(c.read(guiderStatusProvider.notifier).refresh());
      time.elapse(const Duration(seconds: 1));
      guider
        ..state = GuiderConnectionState.connected
        ..readTakes = Duration.zero;
      unawaited(c.read(guiderStatusProvider.notifier).connect());
      time.elapse(const Duration(seconds: 10));
      expect(c.read(guiderStatusProvider).value?.isConnected, isTrue);
    }));
  }

  test('a Connect reads on when a read from before it landed and the first one after it fails', () => run((time, c, seen) {
    final guider = c.read(_rig)..readTakes = const Duration(milliseconds: 200);
    final answer = guider.command = Completer();
    unawaited(c.read(guiderStatusProvider.notifier).refresh());
    unawaited(c.read(guiderStatusProvider.notifier).connect());
    time.elapse(const Duration(milliseconds: 300));
    guider
      ..state = GuiderConnectionState.connected
      ..readFails = true;
    answer.complete();
    time.elapse(const Duration(milliseconds: 210));
    guider.readFails = false;
    time.elapse(const Duration(seconds: 10));
    expect(c.read(guiderStatusProvider).value?.isConnected, isTrue);
  }));

  test('the first read of a guider does not end a Connect that is on its way', () => run((time, c, seen) {
    final guider = _Guider(GuiderConnectionState.disconnected, readTakes: const Duration(seconds: 2));
    c.read(_rig.notifier).go(guider);
    time.elapse(const Duration(seconds: 1));
    guider.readTakes = Duration.zero;
    unawaited(c.read(guiderStatusProvider.notifier).refresh());
    time.elapse(const Duration(milliseconds: 1));
    guider
      ..state = GuiderConnectionState.connected
      ..readTakes = const Duration(seconds: 3);
    unawaited(c.read(guiderStatusProvider.notifier).connect());
    time.elapse(const Duration(milliseconds: 500));
    seen.clear();
    time.elapse(const Duration(seconds: 10));
    expect(seen.map((s) => s.value?.connectionState), everyElement(GuiderConnectionState.connected));
    expect(c.read(guiderStatusProvider).value?.isConnected, isTrue);
  }));

  test('a Connect reads on when a newer read is out as its first one ends', () => run((time, c, seen) {
    final guider = c.read(_rig)
      ..state = GuiderConnectionState.connecting
      ..readTakes = const Duration(milliseconds: 100);
    unawaited(c.read(guiderStatusProvider.notifier).connect());
    time.elapse(const Duration(milliseconds: 50));
    unawaited(c.read(guiderStatusProvider.notifier).refresh());
    time.elapse(const Duration(milliseconds: 100));
    guider.state = GuiderConnectionState.connected;
    time.elapse(const Duration(seconds: 1));
    expect(c.read(guiderStatusProvider).value?.isConnected, isTrue);
  }));

  for (final (ends, end) in <(String, void Function(Completer<void>))>[
    ('is refused', (answer) => answer.completeError(_noAnswer)),
    ('is accepted', (answer) => answer.complete()),
  ]) {
    test('a Connect that $ends outlives the retries of a first read that failed', () => run((time, c, seen) {
      final guider = _Guider(GuiderConnectionState.disconnected)..readFails = true;
      c.read(_rig.notifier).go(guider);
      // Read at 0, 200 and 600 ms; the next retry comes at 1400 ms.
      time.elapse(const Duration(milliseconds: 900));
      guider.readFails = false;
      final answer = guider.command = Completer();
      unawaited(c.read(guiderStatusProvider.notifier).refresh());
      time.elapse(const Duration(milliseconds: 1));
      unawaited(c.read(guiderStatusProvider.notifier).connect());
      time.elapse(const Duration(seconds: 1));
      seen.clear();
      if (ends == 'is accepted') guider.state = GuiderConnectionState.connected;
      end(answer);
      time.elapse(const Duration(seconds: 10));
      if (ends == 'is accepted') {
        expect(c.read(guiderStatusProvider).value?.isConnected, isTrue);
      } else {
        expect(seen.last, isA<AsyncError<GuiderStatus?>>());
      }
    }));
  }

  test('the error of a refused Connect goes at the next poll', () => run((time, c, seen) {
    final guider = c.read(_rig);
    final answer = guider.command = Completer();
    unawaited(c.read(guiderStatusProvider.notifier).connect());
    answer.completeError(_noAnswer);
    time.elapse(const Duration(seconds: 1));
    expect(c.read(guiderStatusProvider).hasError, isTrue);
    time.elapse(const Duration(seconds: 15));
    expect(c.read(guiderStatusProvider).hasError, isFalse);
  }));

  test('the guider is read at once when the link is back, also with a read still out', () => run((time, c, seen) {
    final guider = _Guider(GuiderConnectionState.disconnected);
    c.read(_rig.notifier).go(guider);
    time.elapse(const Duration(seconds: 1));
    guider.readTakes = const Duration(seconds: 30);
    unawaited(c.read(guiderStatusProvider.notifier).refresh());
    c.read(_link.notifier).set(false);
    time.elapse(const Duration(seconds: 2));
    guider
      ..state = GuiderConnectionState.connected
      ..readTakes = Duration.zero;
    c.read(_link.notifier).set(true);
    time.elapse(const Duration(seconds: 1));
    expect(c.read(guiderStatusProvider).value?.isConnected, isTrue);
  }));

  test('the first read of a guider leaves no timer when a newer one has written', () => run((time, c, seen) {
    final guider = _Guider(GuiderConnectionState.disconnected, readTakes: const Duration(seconds: 1));
    c.read(_rig.notifier).go(guider);
    time.flushMicrotasks();
    guider.readTakes = const Duration(milliseconds: 1100);
    unawaited(c.read(guiderStatusProvider.notifier).refresh());
    time.elapse(const Duration(milliseconds: 1101));
    expect(c.read(guiderStatusProvider), isA<AsyncData<GuiderStatus?>>());
    c.dispose();
    expect(time.pendingTimers, isEmpty);
  }));

  test('a Disconnect whose first read fails does not say what a read from before it said', () => run((time, c, seen) {
    final guider = _Guider(GuiderConnectionState.connected);
    c.read(_rig.notifier).go(guider);
    time.elapse(const Duration(seconds: 1));
    guider.readTakes = const Duration(milliseconds: 200);
    final answer = guider.command = Completer();
    unawaited(c.read(guiderStatusProvider.notifier).refresh());
    unawaited(c.read(guiderStatusProvider.notifier).disconnect());
    time.elapse(const Duration(milliseconds: 300));
    guider
      ..state = GuiderConnectionState.disconnected
      ..readFails = true;
    answer.complete();
    time.elapse(const Duration(milliseconds: 210));
    expect(c.read(guiderStatusProvider), isA<AsyncError<GuiderStatus?>>());
  }));

  test('a retry of the first read ends when a newer read fails once', () => run((time, c, seen) {
    final guider = _Guider(GuiderConnectionState.connected)..readFails = true;
    c.read(_rig.notifier).go(guider);
    // Read at 0, 200 and 600 ms; the next retry comes at 1400 ms.
    time.elapse(const Duration(milliseconds: 900));
    guider.readFails = false;
    unawaited(c.read(guiderStatusProvider.notifier).refresh());
    time.elapse(const Duration(milliseconds: 400));
    guider.readTakes = const Duration(milliseconds: 200);
    time.elapse(const Duration(milliseconds: 150));
    guider.readTakes = Duration.zero;
    unawaited(c.read(guiderStatusProvider.notifier).refresh());
    guider.readFails = true;
    time.elapse(const Duration(milliseconds: 10));
    guider.readFails = false;
    time.elapse(const Duration(seconds: 5));
    expect(c.read(guiderStatusProvider).isLoading, isFalse);
  }));

  test('a first read that fails late does not replace a newer one', () => run((time, c, seen) {
    final guider = _Guider(GuiderConnectionState.connected, readTakes: const Duration(seconds: 4));
    c.read(_rig.notifier).go(guider);
    time.elapse(const Duration(seconds: 1));
    guider.readTakes = Duration.zero;
    unawaited(c.read(guiderStatusProvider.notifier).refresh());
    time.elapse(const Duration(seconds: 1));
    guider.readFails = true;
    time.elapse(const Duration(seconds: 3));
    expect(seen.where((s) => s.hasError), isEmpty);
  }));

  test('the first read of a guider does not take back a newer one', () => run((time, c, seen) {
    final guider = _Guider(GuiderConnectionState.disconnected, readTakes: const Duration(seconds: 4));
    c.read(_rig.notifier).go(guider);
    time.elapse(const Duration(seconds: 1));
    guider
      ..state = GuiderConnectionState.connected
      ..readTakes = Duration.zero;
    unawaited(c.read(guiderStatusProvider.notifier).refresh());
    time.elapse(const Duration(seconds: 10));
    expect(c.read(guiderStatusProvider).value?.isConnected, isTrue);
  }));

  test('a Connect whose reads hang asks for no more after 15 s', () => run((time, c, seen) {
    final guider = c.read(_rig)
      ..readTakes = const Duration(seconds: 8)
      ..readFails = true;
    var done = false;
    final before = guider.reads;
    unawaited(c.read(guiderStatusProvider.notifier).connect().whenComplete(() => done = true));
    time.elapse(const Duration(seconds: 17));
    expect(done, isTrue);
    expect(guider.reads - before, 2);
  }));
}
