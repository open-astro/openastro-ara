import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/equipment/live_reading.dart';

/// #2502 — what a reading is in each state that a device provider can be in.

final _rig = NotifierProvider<_Rig, int>(_Rig.new);

class _Rig extends Notifier<int> {
  @override
  int build() => 1;
  void go(int rig) => state = rig;
}

/// A device that reads at each change of rig, as the device providers do.
class _Device extends AsyncNotifier<String?> {
  static var answer = Completer<String?>();

  @override
  Future<String?> build() {
    ref.watch(_rig);
    return answer.future;
  }

  void refreshed(AsyncValue<String?> read) => state = read;
}

final _device = AsyncNotifierProvider<_Device, String?>(
  _Device.new,
  retry: (count, _) => const Duration(hours: 1),
);

void main() {
  late ProviderContainer c;

  setUp(() {
    _Device.answer = Completer();
    c = ProviderContainer();
    addTearDown(c.dispose);
    c.listen(_device, (_, _) {});
  });

  (Type, OldReading?, String?, String?) seen({bool linkUp = true, bool awaited = false}) {
    final read = c.read(_device);
    final r = LiveReading<String>(read, linkUp: linkUp, awaited: awaited);
    return (
      switch (read) {
        AsyncData() => AsyncData,
        AsyncLoading() => AsyncLoading,
        AsyncError() => AsyncError,
      },
      r.old,
      r.current,
      r.last,
    );
  }

  Future<void> answers(String? value) async {
    _Device.answer.complete(value);
    await pumpEventQueue();
  }

  Future<void> fails() async {
    _Device.answer.completeError(StateError('no answer'));
    await pumpEventQueue();
  }

  Future<void> otherRig() async {
    _Device.answer = Completer();
    c.read(_rig.notifier).go(2);
    await pumpEventQueue();
  }

  test('a first read on its way, and its answer', () async {
    expect(seen(), (AsyncLoading, null, null, null));
    await answers('Safe');
    expect(seen(), (AsyncData, null, 'Safe', 'Safe'));
    expect(seen(linkUp: false), (AsyncData, OldReading.linkDown, null, 'Safe'));
  });

  test('a first read of all that fails is a failed read', () async {
    await fails();
    expect(seen().$2, OldReading.readFailed);
    expect(seen().$3, isNull);
    expect(seen().$4, isNull);
  });

  test('a refresh keeps the value current, and one that fails makes it old', () async {
    await answers('Safe');
    final device = c.read(_device.notifier);
    device.refreshed(const AsyncData('Unsafe'));
    expect(seen(), (AsyncData, null, 'Unsafe', 'Unsafe'));
    device.refreshed(AsyncError(StateError('no answer'), StackTrace.empty));
    expect(seen(), (AsyncError, OldReading.readFailed, null, 'Unsafe'));
    device.refreshed(const AsyncData('Safe'));
    expect(seen(), (AsyncData, null, 'Safe', 'Safe'));
  });

  test('the value of the rig before is not current while the new rig is read', () async {
    await answers('Safe');
    await otherRig();
    expect(seen(), (AsyncLoading, OldReading.unread, null, 'Safe'));
    await answers('Unsafe');
    expect(seen(), (AsyncData, null, 'Unsafe', 'Unsafe'));
  });

  test('the value of the rig before is not current when the first read of the new rig fails', () async {
    await answers('Safe');
    await otherRig();
    await fails();
    expect(seen().$2, OldReading.readFailed);
    expect(seen().$3, isNull);
  });

  test('a failed read of the rig before is not one of the new rig', () async {
    await answers('Safe');
    c.read(_device.notifier).refreshed(AsyncError(StateError('no answer'), StackTrace.empty));
    await otherRig();
    expect(seen(), (AsyncLoading, OldReading.unread, null, 'Safe'));
  });

  test('no device on the rig before is no old reading', () async {
    await answers(null);
    await otherRig();
    expect(seen(), (AsyncLoading, null, null, null));
  });

  test('a value is old until the answer awaited since the return is in', () async {
    await answers('Safe');
    expect(seen(awaited: true), (AsyncData, OldReading.unread, null, 'Safe'));
    expect(seen(), (AsyncData, null, 'Safe', 'Safe'));
  });

  test('a lost link and a failed read come before the awaited answer', () {
    for (final (linkUp, readFailed, why) in [
      (false, true, OldReading.linkDown),
      (false, false, OldReading.linkDown),
      (true, true, OldReading.readFailed),
      (true, false, OldReading.unread),
    ]) {
      expect(oldReading(linkUp: linkUp, readFailed: readFailed, waiting: true), why);
    }
    expect(oldReading(linkUp: true, readFailed: false, waiting: false), isNull);
  });
}
