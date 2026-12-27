import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/alarm/alarm_sound_state.dart';

const _look = MethodChannel('org.openastro.openastroara/alarm_sound');
const _player = MethodChannel('xyz.luan/audioplayers');

/// #1204: audioplayers' Linux half ends the app when GStreamer can't make its
/// player, so the runner looks first and nothing reaches the plugin.
void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late List<String> toPlayer;
  late int looks;

  /// The runner's answer to a look.
  void answer(FutureOr<String?> Function() what) =>
      messenger.setMockMethodCallHandler(_look, (call) async {
        expect(call.method, 'missing');
        looks++;
        return what();
      });

  setUp(() {
    looks = 0;
    toPlayer = [];
    messenger.setMockMethodCallHandler(_player, (call) async {
      toPlayer.add(call.method);
      return null;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers.global'),
      (call) async => null,
    );
  });

  /// Past the making of the player to the copy of the sound file, for which a
  /// test has no folder.
  Future<void> playUntilTheFile() => expectLater(
    AudioplayersAlarmPlayer().playLoop('audio/alarm_siren.wav'),
    throwsA(isA<MissingPluginException>()),
  );

  void on(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  }

  for (final (says, problem) in [
    ('base', AlarmSoundProblem.noBasePlugins),
    ('good', AlarmSoundProblem.noGoodPlugins),
    ('output', AlarmSoundProblem.noOutput),
  ]) {
    test('Linux with "$says" missing: no sound is tried and the reason is kept', () async {
      on(TargetPlatform.linux);
      answer(() => says);
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final player = AudioplayersAlarmPlayer();
      await c
          .read(alarmSoundProblemProvider.notifier)
          .ring(() => player.playLoop('audio/alarm_siren.wav'));
      await player.stop();
      player.dispose();
      expect(toPlayer, isEmpty);
      expect(c.read(alarmSoundProblemProvider), problem);
    });
  }

  test('Linux with all there makes the player', () async {
    on(TargetPlatform.linux);
    answer(() => null);
    await playUntilTheFile();
    expect(looks, 1);
    expect(toPlayer, contains('create'));
  });

  test('another system makes the player without a look', () async {
    on(TargetPlatform.macOS);
    answer(() => 'base');
    await playUntilTheFile();
    expect(looks, 0);
    expect(toPlayer, contains('create'));
  });

  test('an alarm silenced during the look never starts to ring', () async {
    on(TargetPlatform.linux);
    final gate = Completer<String?>();
    answer(() => gate.future);
    final player = AudioplayersAlarmPlayer();
    final ring = player.playLoop('audio/alarm_siren.wav');
    await pumpEventQueue();
    await player.stop();
    gate.complete(null);
    await ring;
    expect(toPlayer, isEmpty);
  });

  test('the reason goes once a sound plays', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final sound = c.read(alarmSoundProblemProvider.notifier);
    await sound.ring(() async => throw StateError('no codec'));
    expect(c.read(alarmSoundProblemProvider), AlarmSoundProblem.failed);
    await sound.ring(() async {});
    expect(c.read(alarmSoundProblemProvider), isNull);
  });

  test('a look finds what is missing and keeps a failure only a try can find', () async {
    on(TargetPlatform.linux);
    String? says = 'good';
    answer(() => says);
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final sound = c.read(alarmSoundProblemProvider.notifier);
    await sound.check();
    expect(c.read(alarmSoundProblemProvider), AlarmSoundProblem.noGoodPlugins);
    says = null; // installed
    await sound.check();
    expect(c.read(alarmSoundProblemProvider), isNull);
    await sound.ring(() async => throw StateError('no codec'));
    await sound.check();
    expect(c.read(alarmSoundProblemProvider), AlarmSoundProblem.failed);
  });

  test('the Linux runner answers the look with the words Dart knows', () {
    final runner = File('linux/runner/alarm_sound.cc').readAsStringSync();
    expect(
      File('lib/state/alarm/alarm_sound_state.dart').readAsStringSync(),
      contains("MethodChannel('${_look.name}')"),
    );
    expect(runner, contains('kChannelName = "${_look.name}"'));
    expect(runner, contains('fl_method_call_get_name(method_call), "missing"'));
    expect(runner, contains('{"playbin", "base"}'));
    expect(runner, contains('{"wavparse", "good"}'));
    expect(runner, contains('return "output";'));
    expect(
      File('linux/runner/my_application.cc').readAsStringSync(),
      contains('alarm_sound_register('),
    );

    // docs/RUNNING.md quotes what it prints. A long literal is split over
    // lines in the runner, and the page wraps its lines.
    String flat(String text) => text.replaceAll(RegExp(r'\s+'), ' ');
    final prints = flat(runner).replaceAll('" "', '');
    final doc = flat(File('../../docs/RUNNING.md').readAsStringSync());
    const missing = "alarm_sound: GStreamer can't make ";
    const noOutput = 'alarm_sound: no sound output found, so alarms are silent.';
    expect(
      prints,
      contains('"$missing%s, so alarms are silent. Install its \\"%s\\" plugins."'),
    );
    expect(
      doc,
      contains(
        '`$missing<element>, so alarms are silent. '
        'Install its "<base or good>" plugins.`',
      ),
    );
    expect(prints, contains('"$noOutput"'));
    expect(doc, contains('`$noOutput`'));
  });
}
