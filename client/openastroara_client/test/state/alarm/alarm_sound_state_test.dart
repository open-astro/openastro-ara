import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/alarm/alarm_sound_state.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

const _look = MethodChannel('org.openastro.openastroara/alarm_sound');
const _player = MethodChannel('xyz.luan/audioplayers');
const _tone = 'audio/alarm_siren.wav';

/// audioplayers' half on the device. It sounds from "resume" to "stop", and
/// keeps the player waiting at the step [holds] until [go].
class _Device {
  _Device(this._messenger, {this.holds}) {
    _messenger.setMockMethodCallHandler(_player, _take);
  }

  final TestDefaultBinaryMessenger _messenger;
  final String? holds;
  final go = Completer<void>();
  final steps = <String>[];
  bool sounds = false;
  MockStreamHandlerEventSink? _events;

  Future<Object?> _take(MethodCall call) async {
    switch (call.method) {
      case 'create':
        _messenger.setMockStreamHandler(
          EventChannel('xyz.luan/audioplayers/events/${call.arguments['playerId']}'),
          MockStreamHandler.inline(onListen: (_, events) => _events = events),
        );
      case 'setSourceUrl':
        unawaited(
          _step('prepared').then(
            (_) => _events!.success({'event': 'audio.onPrepared', 'value': true}),
          ),
        );
      case 'resume':
        sounds = true;
      case 'stop':
        sounds = false;
    }
    await _step(call.method);
    return null;
  }

  Future<void> _step(String step) async {
    steps.add(step);
    if (step == holds) await go.future;
  }

  /// The sound file is copied for real, so the fake clock is no help.
  Future<void> reaches(String step) async {
    while (!steps.contains(step)) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }
}

class _Folder extends PathProviderPlatform {
  _Folder(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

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

  group('with a folder for the sound file', () {
    setUp(() {
      final before = PathProviderPlatform.instance;
      final folder = Directory.systemTemp.createTempSync('ara-alarm-');
      PathProviderPlatform.instance = _Folder(folder.path);
      addTearDown(() {
        PathProviderPlatform.instance = before;
        folder.deleteSync(recursive: true);
      });
      on(TargetPlatform.macOS);
    });

    for (final wait in [
      'create',
      'setReleaseMode',
      'setVolume',
      'setSourceUrl',
      'prepared',
      'resume',
    ]) {
      test('Silence while the player waits for "$wait" ends the tone, and the next alarm sounds', () async {
        final device = _Device(messenger, holds: wait);
        final player = AudioplayersAlarmPlayer();
        final ring = player.playLoop(_tone);
        await device.reaches(wait);
        final silence = player.stop();
        await pumpEventQueue();
        device.go.complete();
        await ring;
        await silence;
        expect(device.sounds, isFalse);
        await player.playLoop(_tone);
        expect(device.sounds, isTrue);
      });
    }

    test('an alarm that follows a silenced one during its set-up starts the tone once', () async {
      final device = _Device(messenger, holds: 'setVolume');
      final player = AudioplayersAlarmPlayer();
      final first = player.playLoop(_tone);
      await device.reaches('setVolume');
      final silence = player.stop();
      final second = player.playLoop(_tone);
      device.go.complete();
      await Future.wait([first, silence, second]);
      expect(device.steps.where((step) => step == 'resume'), hasLength(1));
      expect(device.sounds, isTrue);
    });

    test('a player that goes during its set-up makes no sound and reports no error', () async {
      final device = _Device(messenger, holds: 'prepared');
      final player = AudioplayersAlarmPlayer();
      final ring = player.playLoop(_tone);
      await device.reaches('prepared');
      player.dispose();
      await device.reaches('dispose');
      await ring;
      expect(device.steps, isNot(contains('resume')));
    });

    test('a slow sound server: no player and the reason at first, then the tone', () async {
      on(TargetPlatform.linux);
      final device = _Device(messenger);
      final server = Completer<String?>();
      answer(() => looks == 1 ? 'late' : server.future);
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final player = AudioplayersAlarmPlayer();
      final ring = c
          .read(alarmSoundProblemProvider.notifier)
          .ring(() => player.playLoop(_tone));
      await pumpEventQueue();
      expect(c.read(alarmSoundProblemProvider), AlarmSoundProblem.noAnswer);
      expect(device.steps, isEmpty);
      server.complete(null);
      await ring;
      expect(device.sounds, isTrue);
      expect(c.read(alarmSoundProblemProvider), isNull);
    });
  });

  test('Silence while a slow sound server is asked again: no sound and no more looks', () async {
    on(TargetPlatform.linux);
    final server = Completer<String?>();
    answer(
      () => switch (looks) {
        1 => 'late',
        2 => server.future,
        _ => null,
      },
    );
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final player = AudioplayersAlarmPlayer();
    final ring = c
        .read(alarmSoundProblemProvider.notifier)
        .ring(() => player.playLoop(_tone));
    await pumpEventQueue();
    expect(looks, 2);
    await player.stop();
    server.complete('late');
    await ring;
    expect(looks, 2);
    expect(toPlayer, isEmpty);
  });

  test('a look asks a slow sound server again, but not for ever', () async {
    on(TargetPlatform.linux);
    answer(() => looks < 4 ? 'late' : null);
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final sound = c.read(alarmSoundProblemProvider.notifier);
    final told = <AlarmSoundProblem?>[];
    c.listen(alarmSoundProblemProvider, (_, now) => told.add(now));
    await sound.check();
    expect(looks, 4);
    expect(told, [AlarmSoundProblem.noAnswer, null]);
    looks = 0;
    answer(() => 'late');
    await sound.check();
    expect(looks, 10);
    expect(c.read(alarmSoundProblemProvider), AlarmSoundProblem.noAnswer);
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
    final runner =
        File('linux/runner/alarm_sound.cc').readAsStringSync() +
        File('linux/runner/alarm_sound_look.cc').readAsStringSync();
    expect(
      File('lib/state/alarm/alarm_sound_state.dart').readAsStringSync(),
      contains("MethodChannel('${_look.name}')"),
    );
    expect(runner, contains('kChannelName = "${_look.name}"'));
    expect(runner, contains('fl_method_call_get_name(method_call), "missing"'));
    expect(runner, contains('{"playbin", "base"}'));
    expect(runner, contains('{"wavparse", "good"}'));
    expect(runner, contains('return "output";'));
    expect(runner, contains('reply(ask, "late");'));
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
    const noAnswer =
        'alarm_sound: the sound server does not answer, so alarms are silent until it does.';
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
    expect(prints, contains('"$noAnswer"'));
    expect(doc, contains('`$noAnswer`'));
  });
}
