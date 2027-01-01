import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/preflight_checklist.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/preflight_api.dart';
import 'package:openastroara/services/preflight_prefs_service.dart';
import 'package:openastroara/state/preflight/preflight_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/notifications_settings_state.dart';
import 'package:openastroara/state/settings/site_settings_state.dart';
import 'package:openastroara/state/setup/setup_readiness.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';
import 'package:openastroara/state/ws/client_session_state.dart';
import '../../support/fake_section_rig.dart';
import '../../support/section_load.dart';
import '../../support/settings_values.dart';

class _List extends SequenceListNotifier {
  _List(this.items);
  // A getter, not a value: Riverpod keeps the notifier instance across an
  // invalidate, so a test that changes the list mid-flight must be read live.
  final List<SequenceListItem> Function() items;
  @override
  Future<List<SequenceListItem>?> build() async => items();
}

class _Site extends SiteSettingsNotifier {
  _Site(this._site);
  final SiteSettings _site;
  @override
  LoadedSection<SiteSettings> build() =>
      LoadedSection(value: _site, source: SectionSource.rig);
}

class _MemPrefs extends PreflightPrefsService {
  Set<String> nights = {};
  @override
  Future<Set<String>> loadAcknowledgedNights() async => nights;
  @override
  Future<void> saveAcknowledgedNights(Set<String> n) async => nights = n;
}

class _Api extends PreflightApi {
  _Api(this._answer) : super(AraServer(hostname: 'h', port: 1));
  final PreflightChecklist? _answer;
  int calls = 0;
  @override
  Future<PreflightChecklist?> fetchToday() async {
    calls++;
    return _answer;
  }

  @override
  void close() {}
}

/// Answers with the alarm sound of the moment it was asked, once let go.
class _HeldApi extends PreflightApi {
  _HeldApi() : super(AraServer(hostname: 'h', port: 1));
  bool rig = true;

  /// What a rig that reads another switch says.
  bool? always;
  int calls = 0;
  final held = <void Function()>[];

  @override
  Future<PreflightChecklist?> fetchToday() {
    calls++;
    final answer = Completer<PreflightChecklist?>();
    final night = PreflightChecklist(
      generatedUtc: DateTime.utc(2026),
      items: const [],
      alarmDevice: 'phone',
      alarmSoundEnabled: always ?? rig,
      allGood: true,
    );
    held.add(() => answer.complete(night));
    return answer.future;
  }

  @override
  void close() {}
}

class _Session extends ClientSessionNotifier {
  _Session(this.holds);
  final bool holds;
  @override
  ClientSessionState build() =>
      ClientSessionState(sessionId: holds ? 's' : null);
}

const belen = TestSiteSettings(
  siteName: 'Belen',
  latitudeDeg: 34.66,
  longitudeDeg: -106.78,
  timeZone: 'America/Denver',
);
final running = [
  const SequenceListItem(
    id: 's1',
    name: 'M81 night',
    currentRunState: SequenceRunState.running,
  ),
];
final idle = [
  const SequenceListItem(
    id: 's1',
    name: 'M81 night',
    currentRunState: SequenceRunState.completed,
  ),
];

void main() {
  test('#1138 anySequenceLive: running, starting and both pauses count; ended runs do not', () {
    expect(anySequenceLive(running), isTrue);
    expect(
      anySequenceLive([
        const SequenceListItem(
          id: 'a',
          currentRunState: SequenceRunState.pausedAwaitingUser,
        ),
      ]),
      isTrue,
    );
    expect(anySequenceLive(idle), isFalse);
    expect(anySequenceLive(null), isFalse);
  });

  test('#1138 the Setup glyph: problem on a failure, done once answered, pending otherwise', () {
    PreflightChecklist c(bool fail) => PreflightChecklist(
      generatedUtc: DateTime.utc(2026),
      items: [
        PreflightItem(
          key: 'mount',
          status: fail ? 'fail' : 'ok',
          title: 'Mount',
          detail: '',
        ),
      ],
      alarmDevice: 'phone',
      alarmSoundEnabled: true,
      allGood: !fail,
    );
    expect(preSleepStepState(AsyncData(c(true)), true), SetupStepState.problem);
    expect(preSleepStepState(AsyncData(c(false)), true), SetupStepState.done);
    expect(
      preSleepStepState(AsyncData(c(false)), false),
      SetupStepState.pending,
    );
    expect(
      preSleepStepState(const AsyncData(null), true),
      SetupStepState.pending,
    );
    expect(
      preSleepStepState(const AsyncLoading(), true),
      SetupStepState.pending,
    );
  });

  group('#1138 the bedtime prompt', () {
    late _MemPrefs prefs;
    late StreamController<int> ticks;

    ProviderContainer make({
      required List<SequenceListItem> runs,
      required DateTime now,
      SiteSettings site = belen,
    }) {
      final c = ProviderContainer(
        overrides: [
          sequenceListProvider.overrideWith(() => _List(() => runs)),
          siteSettingsProvider.overrideWith(() => _Site(site)),
          preflightPrefsProvider.overrideWithValue(prefs),
          preflightClockProvider.overrideWithValue(() => now),
          skyClockProvider.overrideWith((ref) => ticks.stream),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    setUp(() {
      prefs = _MemPrefs();
      ticks = StreamController<int>.broadcast();
    });
    tearDown(() => ticks.close());

    // 00:30 MDT on 2026-07-19 = 06:30 UTC: well past astronomical dusk at Belen.
    final midnight = DateTime.utc(2026, 7, 19, 6, 30);

    test('fires after dark with a run going, and only once per night', () async {
      final c = make(runs: running, now: midnight);
      final s = await c.read(preflightPromptProvider.future);
      expect(s.shouldPrompt, isTrue);
      expect(s.acknowledgedTonight, isFalse);

      await c.read(preflightPromptProvider.notifier).acknowledgeTonight();
      final after = c.read(preflightPromptProvider).requireValue;
      expect(after.shouldPrompt, isFalse);
      expect(after.acknowledgedTonight, isTrue);
      expect(prefs.nights, {
        '2026-07-18',
      }, reason: 'the EVENING key, persisted');

      // A fresh client (a relaunch at 03:00) reads the same night as answered.
      final later = make(runs: running, now: DateTime.utc(2026, 7, 19, 9));
      final again = await later.read(preflightPromptProvider.future);
      expect(again.shouldPrompt, isFalse);
      expect(again.acknowledgedTonight, isTrue);
    });

    test(
      'does not fire with nothing running, in daylight, or at an unset site',
      () async {
        expect(
          (await make(
            runs: idle,
            now: midnight,
          ).read(preflightPromptProvider.future)).shouldPrompt,
          isFalse,
        );
        expect(
          (await make(
            runs: running,
            now: DateTime.utc(2026, 7, 18, 20),
          ).read(preflightPromptProvider.future)).shouldPrompt,
          isFalse,
          reason: '14:00 MDT',
        );
        expect(
          (await make(
            runs: running,
            now: midnight,
            site: const TestSiteSettings(),
          ).read(preflightPromptProvider.future)).shouldPrompt,
          isFalse,
          reason: 'a (0, 0) site is never dark',
        );
      },
    );

    test('the prompt waits for the site twilight line, not a fixed -12', () async {
      // The fixture site keeps the default astronomical line (-18). Find a dusk
      // minute with the sun between -13 and -17: nautical dark, not yet site dark.
      final t = DateTime.utc(2026, 7, 19, 3, 35);
      expect(belen.twilightDefinition, TwilightDefinition.astronomical);
      final c = make(runs: running, now: t);
      final s = await c.read(preflightPromptProvider.future);
      expect(s.shouldPrompt, isFalse, reason: 'sun above the site line at $t');
    });

    test('a civil-twilight site prompts once the sun is below -6', () async {
      // Sun between -7 and -11: past the civil line, above the old fixed -12.
      final t = DateTime.utc(2026, 7, 19, 3);
      final civil = belen.copyWith(
        twilightDefinition: TwilightDefinition.civil,
      );
      final c = make(runs: running, now: t, site: civil);
      final s = await c.read(preflightPromptProvider.future);
      expect(s.shouldPrompt, isTrue, reason: 'sun below the civil line at $t');
    });

    test(
      'the sky tick re-evaluates, so a run started after dusk gets its card',
      () async {
        var runs = idle;
        final c = ProviderContainer(
          overrides: [
            sequenceListProvider.overrideWith(() => _List(() => runs)),
            siteSettingsProvider.overrideWith(() => _Site(belen)),
            preflightPrefsProvider.overrideWithValue(prefs),
            preflightClockProvider.overrideWithValue(() => midnight),
            skyClockProvider.overrideWith((ref) => ticks.stream),
          ],
        );
        addTearDown(c.dispose);
        c.listen(preflightPromptProvider, (_, _) {});
        expect(
          (await c.read(preflightPromptProvider.future)).shouldPrompt,
          isFalse,
        );
        runs = running;
        c.invalidate(sequenceListProvider);
        ticks.add(1);
        await pumpEventQueue();
        expect(
          (await c.read(preflightPromptProvider.future)).shouldPrompt,
          isTrue,
        );
      },
    );
  });

  test('#1138 the checklist provider reads the active server once and refresh re-reads', () async {
    final answer = PreflightChecklist(
      generatedUtc: DateTime.utc(2026),
      items: const [],
      allGood: true,
    );
    final api = _Api(answer);
    final c = ProviderContainer(
      overrides: [
        activeServerProvider.overrideWithValue(
          AraServer(hostname: 'h', port: 1),
        ),
        preflightApiFactoryProvider.overrideWithValue((_) => api),
      ],
    );
    addTearDown(c.dispose);
    expect(await c.read(preflightChecklistProvider.future), same(answer));
    expect(api.calls, 1);
    expect(
      await c.read(preflightChecklistProvider.notifier).refresh(),
      same(answer),
    );
    expect(api.calls, 2);
  });

  test('the checklist is read again once the alarm sound is saved, not before (#2467)', () async {
    final api = _Api(
      PreflightChecklist(
        generatedUtc: DateTime.utc(2026),
        items: const [],
        allGood: true,
      ),
    );
    final c = ProviderContainer(
      overrides: [
        activeServerProvider.overrideWithValue(
          AraServer(hostname: 'h', port: 1),
        ),
        preflightApiFactoryProvider.overrideWithValue((_) => api),
      ],
    );
    addTearDown(c.dispose);
    Future<void> rigSays(bool sound) async {
      await loadSection(c, notificationsSettingsProvider, 'notifications', {
        ...rigDefaults['notifications']!,
        'sound_alert': sound,
      });
      await pumpEventQueue();
    }

    c.listen(preflightChecklistProvider, (_, _) {});
    await pumpEventQueue();
    await rigSays(false);
    expect(api.calls, 1, reason: 'the checklist says off too');
    c.read(notificationsSettingsProvider.notifier).setSoundAlert(true);
    await pumpEventQueue();
    expect(api.calls, 1, reason: 'not saved yet: the rig still says off');
    await rigSays(true);
    expect(api.calls, 2);

    // Switched before this app had read the switch at all.
    c.read(notificationsSettingsProvider.notifier).reset();
    c.invalidate(preflightChecklistProvider);
    await pumpEventQueue();
    expect(api.calls, 3);
    await rigSays(true);
    expect(api.calls, 4);
  });

  group('a Linux computer that cannot play the alarm (#2467)', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final here = Platform.localHostname.trim();
    const look = MethodChannel('org.openastro.openastroara/alarm_sound');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late int looks;

    Future<(ProviderContainer, PreflightChecklist)> read(
      Future<Object?> Function() says, {
      TargetPlatform platform = TargetPlatform.linux,
      String? device,
      bool holds = true,
      bool sound = true,
    }) async {
      looks = 0;
      messenger.setMockMethodCallHandler(look, (_) {
        looks++;
        return says();
      });
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(look, null);
      });
      final c = ProviderContainer(
        overrides: [
          activeServerProvider.overrideWithValue(
            AraServer(hostname: 'h', port: 1),
          ),
          clientSessionProvider.overrideWith(() => _Session(holds)),
          preflightApiFactoryProvider.overrideWithValue(
            (_) => _Api(
              PreflightChecklist(
                generatedUtc: DateTime.utc(2026),
                items: const [],
                alarmDevice: device ?? here,
                alarmSoundEnabled: sound,
                allGood: true,
              ),
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      return (c, (await c.read(preflightChecklistProvider.future))!);
    }

    test('is a warning, and Refresh looks again', () async {
      String? missing = 'output';
      final (c, night) = await read(() async => missing);
      expect(night.ready, isFalse);
      missing = null;
      final again = await c.read(preflightChecklistProvider.notifier).refresh();
      expect(again!.ready, isTrue);
      expect(looks, 2);
    });

    test('a look that fails or never answers is a warning, and ends', () async {
      final (_, failed) = await read(() => throw PlatformException(code: 'x'));
      expect(failed.ready, isFalse);
      final (_, late) = await read(() => Completer<Object?>().future);
      expect(late.ready, isFalse);
    });

    test('only this device with its sound on is looked at', () async {
      Future<Object?> bad() async => 'output';
      expect((await read(bad, device: 'another')).$2.ready, isTrue);
      expect((await read(bad, holds: false)).$2.ready, isTrue);
      expect(
        (await read(bad, platform: TargetPlatform.android)).$2.ready,
        isTrue,
      );
      await read(bad, sound: false);
      expect(looks, 0);
    });
  });

  group('a checklist read while the alarm sound is saved (#2467)', () {
    late _HeldApi api;
    late ProviderContainer c;
    setUp(() {
      api = _HeldApi();
      c = ProviderContainer(
        overrides: [
          activeServerProvider.overrideWithValue(
            AraServer(hostname: 'h', port: 1),
          ),
          preflightApiFactoryProvider.overrideWithValue((_) => api),
        ],
      );
      addTearDown(c.dispose);
    });
    Future<void> save(bool sound) async {
      api.rig = sound;
      await loadSection(c, notificationsSettingsProvider, 'notifications', {
        ...rigDefaults['notifications']!,
        'sound_alert': sound,
      });
      await pumpEventQueue();
    }

    Future<void> answerAll() async {
      while (api.held.isNotEmpty) {
        api.held.removeAt(0)();
        await pumpEventQueue();
      }
    }

    bool? shown() =>
        c.read(preflightChecklistProvider).value?.alarmSoundEnabled;

    for (final first in [true, false]) {
      test('switched and back during the read again, from $first', () async {
        await save(first);
        c.listen(preflightChecklistProvider, (_, _) {});
        await pumpEventQueue();
        await answerAll();
        expect(shown(), first);
        await save(!first);
        await save(first);
        await answerAll();
        expect(shown(), first);
      });

      test('switched during the first read, from $first', () async {
        await save(first);
        c.listen(preflightChecklistProvider, (_, _) {});
        await pumpEventQueue();
        await save(!first);
        await answerAll();
        expect(shown(), !first);
      });
    }

    test('another setting does not read it again, also when an old rig never agrees', () async {
      api.always = true;
      await save(false);
      c.listen(preflightChecklistProvider, (_, _) {});
      await pumpEventQueue();
      await answerAll();
      final reads = api.calls;
      for (var i = 0; i < 10; i++) {
        c
            .read(notificationsSettingsProvider.notifier)
            .setOnSafetyEvent(i.isEven);
        await pumpEventQueue();
        await answerAll();
      }
      expect(api.calls, reads);
    });
  });

  test('#1138 no active server → null without touching the API', () async {
    final api = _Api(null);
    final c = ProviderContainer(
      overrides: [
        activeServerProvider.overrideWithValue(null),
        preflightApiFactoryProvider.overrideWithValue((_) => api),
      ],
    );
    addTearDown(c.dispose);
    expect(await c.read(preflightChecklistProvider.future), isNull);
    expect(api.calls, 0);
  });
}
