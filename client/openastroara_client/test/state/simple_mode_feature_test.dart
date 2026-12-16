import 'dart:io';

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/services/simple_mode_prefs_service.dart';
import 'package:openastroara/state/simple_mode_state.dart';

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('simple_feature');
  });
  tearDown(() => dir.delete(recursive: true));

  SimpleModePrefsService mode() =>
      SimpleModePrefsService(supportDir: () async => dir);
  SimpleModePrefsService setting() => SimpleModePrefsService(
    supportDir: () async => dir,
    fileName: 'simple_mode_feature.json',
  );

  /// The app started on what the files in [dir] say.
  Future<ProviderContainer> start() async {
    final c = ProviderContainer(
      overrides: [
        companionPlatformProvider.overrideWithValue(TargetPlatform.linux),
        simpleModePrefsProvider.overrideWithValue(mode()),
        simpleModeFeaturePrefsProvider.overrideWithValue(setting()),
      ],
    );
    addTearDown(c.dispose);
    await c.read(simpleModeProvider.future);
    return c;
  }

  test('the toggle is saved in its own file, off by default', () async {
    expect((await start()).read(simpleModeActiveProvider), isFalse);
    expect(await setting().load(), isFalse);
    await setting().save(true);
    expect(await setting().load(), isTrue);
    expect(await mode().load(), isFalse, reason: 'separate from the mode pref');
    expect((await start()).read(simpleModeActiveProvider), isFalse);
  });

  test('an update keeps the look each computer showed', () async {
    // The look was Simple Mode, but the Experimental setting was off again.
    await mode().save(true);
    await setting().save(false);
    expect((await start()).read(simpleModeActiveProvider), isFalse);
    // The same with the setting on.
    await setting().save(true);
    expect((await start()).read(simpleModeActiveProvider), isTrue);
  });

  test('the look a person picks is there after a restart', () async {
    final c = await start();
    await c.read(simpleModeProvider.notifier).set(true);
    expect(c.read(simpleModeActiveProvider), isTrue);
    expect((await start()).read(simpleModeActiveProvider), isTrue);
    await c.read(simpleModeProvider.notifier).set(false);
    expect((await start()).read(simpleModeActiveProvider), isFalse);
  });
}
