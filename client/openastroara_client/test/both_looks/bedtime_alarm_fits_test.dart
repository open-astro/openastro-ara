// What the bedtime message and the alarm say about the sound (#2467) pushes no
// button out of view, on a small phone and with large text.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/preflight_checklist.dart';
import 'package:openastroara/state/preflight/preflight_state.dart';
import 'package:openastroara/state/settings/notifications_settings_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';

import '../support/section_load.dart';
import 'fake_rig.dart';
import 'looks.dart';

class _Night extends PreflightPromptNotifier {
  @override
  Future<PreflightPromptState> build() async => PreflightPromptState(
    shouldPrompt: false,
    acknowledgedTonight: false,
  );

  void ask() => state = const AsyncData(
    PreflightPromptState(shouldPrompt: true, acknowledgedTonight: false),
  );
}

class _Checklist extends PreflightChecklistNotifier {
  _Checklist(this.sound, this.device, this.warnings);
  final bool sound;
  final String device;
  final int warnings;

  @override
  Future<PreflightChecklist?> build() async => PreflightChecklist(
    generatedUtc: DateTime.utc(2026, 7, 19, 5),
    items: _warnings.take(warnings).toList(),
    alarmDevice: device,
    alarmSoundEnabled: sound,
    allGood: true,
  );
}

const _warnings = [
  PreflightItem(
    key: 'cooler',
    status: 'warn',
    title: 'Cooler',
    detail: 'The sensor is at -4 °C, its setpoint is -10 °C.',
  ),
  PreflightItem(
    key: 'equipment',
    status: 'warn',
    title: 'Equipment',
    detail: '1 of 5 selected devices is not connected: Focuser.',
  ),
];

/// A device name and how many warnings the message names.
const _contents = [
  ('bedroom-tablet', 0),
  ('Living-Rooms-MacBook-Pro.local', 0),
  ('bedroom-tablet', 1),
  ('Living-Rooms-MacBook-Pro.local', 2),
];

const _windows = [
  (Size(320, 568), 1.0),
  (Size(360, 640), 1.3),
  (Size(390, 844), 2.0),
  (Size(667, 375), 2.0),
];

void _set(WidgetTester tester, String language, double text) {
  tester.platformDispatcher
    ..textScaleFactorTestValue = text
    ..localesTestValue = [
      language == 'en' ? const Locale('en') : const Locale('pt', 'BR'),
    ];
  addTearDown(tester.platformDispatcher.clearAllTestValues);
}

void main() {
  setUpAll(prepareLooks);

  testWidgets('a drag on the words of "Before you sleep" goes on to the message under it', (
    tester,
  ) async {
    _set(tester, 'en', 1);
    final night = _Night();
    final shell = await showLook(
      tester,
      Look.phone,
      FakeRig(),
      size: const Size(320, 568),
      platform: TargetPlatform.iOS,
      overrides: [
        preflightPromptProvider.overrideWith(() => night),
        preflightChecklistProvider.overrideWith(
          () => _Checklist(true, 'Living-Rooms-MacBook-Pro.local', 2),
        ),
      ],
    );
    shell
        .read(simpleMessagesProvider.notifier)
        .show(
          SimpleMessageKind.question,
          'An older question',
          actions: [SimpleMessageAction('Answer it', () {})],
        );
    night.ask();
    await settle(tester);
    final words = find.textContaining('Before you sleep');
    final older = find.text('Answer it');
    expect(older.hitTestable(), findsNothing);
    final at = tester.getTopLeft(words) + const Offset(40, 60);
    for (var i = 0; i < 8; i++) {
      await tester.dragFrom(at, const Offset(0, -50));
      await settle(tester);
    }
    expect(older.hitTestable(), findsOneWidget);
    for (var i = 0; i < 16; i++) {
      await tester.dragFrom(at, const Offset(0, 50));
      await settle(tester);
    }
    expect(words.hitTestable(), findsOneWidget, reason: 'and back');
    await closeLook(tester, shell);
  });

  for (final (size, text) in _windows) {
    for (final language in ['en', 'pt']) {
      final at = '$size at text $text, $language';
      for (final (sound, (device, warnings)) in [
        for (final c in _contents) ...[(true, c), (false, c)],
      ]) {
        testWidgets('the answer to "Before you sleep" is in view: $at, alarm sound $sound, $device, $warnings warnings', (
          tester,
        ) async {
          _set(tester, language, text);
          final night = _Night();
          final shell = await showLook(
            tester,
            Look.phone,
            FakeRig(),
            size: size,
            platform: TargetPlatform.iOS,
            overrides: [
              preflightPromptProvider.overrideWith(() => night),
              preflightChecklistProvider.overrideWith(
                () => _Checklist(sound, device, warnings),
              ),
            ],
          );
          night.ask();
          await settle(tester);
          final answer = find.text(
            lookupAppLocalizations(
              tester.platformDispatcher.locales.first,
            ).shellBedtimeAnswer,
          );
          expect(answer.hitTestable(), findsOneWidget);
          // The messages scroll in the room they have.
          final room = tester.getRect(
            find.ancestor(of: answer, matching: find.byType(Scrollable)),
          );
          expect(
            tester.getRect(answer).bottom,
            lessThanOrEqualTo(room.bottom),
          );
          await closeLook(tester, shell);
        });
      }

      testWidgets('the words on a phone do not push Silence down: $at', (
        tester,
      ) async {
        _set(tester, language, text);
        final silence = find.byKey(const Key('simple-safety-silence'));
        final bottoms = <double>[];
        for (final sound in [false, true]) {
          final link = RigLink();
          final shell = await showLook(
            tester,
            Look.phone,
            FakeRig(),
            size: size,
            platform: TargetPlatform.iOS,
            socket: link.call,
          );
          // The switch decides, once it is loaded.
          await tester.runAsync(
            () => loadSection(
              shell,
              notificationsSettingsProvider,
              'notifications',
            ),
          );
          shell
              .read(notificationsSettingsProvider.notifier)
              .setSoundAlert(sound);
          link.send('safety.unsafe');
          await settle(tester);
          expect(
            find.byKey(const Key('simple-safety-phone-note')),
            sound ? findsOneWidget : findsNothing,
          );
          bottoms.add(tester.getRect(silence).bottom);
          await closeLook(tester, shell);
        }
        expect(bottoms.last, lessThanOrEqualTo(bottoms.first));
      });
    }
  }
}
