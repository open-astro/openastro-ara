import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/services/monitor_device_service.dart';

void main() {
  test('a battery answer that comes after Monitor closed is dropped', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('dev.fluttercommunity.plus/battery');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final asked = Completer<void>(), answer = Completer<String>();
    messenger.setMockMethodCallHandler(channel, (call) {
      if (!asked.isCompleted) asked.complete();
      return answer.future;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final errors = <Object>[];
    await runZonedGuarded(() async {
      final c = ProviderContainer();
      c.listen(deviceBatteryProvider, (_, _) {});
      await asked.future;
      c.dispose();
      answer.complete('unknown');
      await pumpEventQueue();
    }, (e, _) => errors.add(e));
    expect(errors, isEmpty);
  });
}
