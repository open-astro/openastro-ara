// §58.14 — every place that gives the bedtime verdict says the same (#2467): a
// night is "all good" only with nothing to look at and an alarm that can ring.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/preflight_checklist.dart';
import 'package:openastroara/screens/tabs/setup_tab.dart';
import 'package:openastroara/state/alarm/alarm_sound_state.dart';
import 'package:openastroara/state/preflight/preflight_state.dart';
import 'package:openastroara/state/setup/setup_readiness.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/widgets/preflight/pre_sleep_check.dart';
import 'package:openastroara/widgets/preflight/preflight_checklist_card.dart';
import 'package:openastroara/widgets/preflight_checklist_listener.dart';

class _Prompt extends PreflightPromptNotifier {
  _Prompt(this.ask, this.answered);
  final bool ask, answered;
  @override
  Future<PreflightPromptState> build() async =>
      PreflightPromptState(shouldPrompt: ask, acknowledgedTonight: answered);
}

class _Checklist extends PreflightChecklistNotifier {
  _Checklist(this.value);
  final PreflightChecklist value;
  @override
  Future<PreflightChecklist?> build() async => value;
}

enum _Other { nothing, warning, failure, flipLow, flipRefused }

PreflightChecklist _night(bool sound, bool device, bool plays, _Other other) =>
    PreflightChecklist(
      generatedUtc: DateTime.utc(2026, 7, 19, 5),
      items: [
        if (other == _Other.warning || other == _Other.failure)
          PreflightItem(
            key: 'x',
            status: other == _Other.warning ? 'warn' : 'fail',
            title: 'Cooler',
            detail: 'Too warm.',
          ),
      ],
      flips: [
        if (other == _Other.flipLow || other == _Other.flipRefused)
          PreflightFlip(
            target: 'M81',
            atUtc: DateTime.utc(2026, 7, 19, 8),
            altitudeDeg: 9,
            standing: other == _Other.flipLow ? 'soft_warning' : 'below_floor',
          ),
      ],
      alarmDevice: device ? 'tablet' : null,
      alarmSoundEnabled: sound,
      soundProblem: plays ? null : AlarmSoundProblem.noOutput,
      allGood: other != _Other.failure && other != _Other.flipRefused,
    );

void main() {
  for (final locale in const [Locale('en'), Locale('pt', 'BR')]) {
    final l = lookupAppLocalizations(locale);
    for (final other in _Other.values) {
      for (final (sound, device, plays) in const [
        (true, true, true),
        (false, true, true),
        (true, false, true),
        (false, false, true),
        (true, true, false),
      ]) {
        final night = _night(sound, device, plays, other);
        final ready = sound && device && plays && other == _Other.nothing;
        final failed = other == _Other.failure || other == _Other.flipRefused;
        final name =
            '${locale.languageCode}: alarm sound $sound, device $device, plays $plays, ${other.name}';

        testWidgets('one bedtime verdict in every place: $name', (t) async {
          t.view
            ..physicalSize = const Size(1600, 1200)
            ..devicePixelRatio = 1;
          addTearDown(t.view.reset);
          late ProviderContainer container;
          Future<void> show(Widget child, {bool ask = false, bool answered = false}) async {
            await t.pumpWidget(const SizedBox());
            await t.pumpWidget(
              ProviderScope(
                overrides: [
                  preflightPromptProvider.overrideWith(() => _Prompt(ask, answered)),
                  preflightChecklistProvider.overrideWith(() => _Checklist(night)),
                ],
                child: MaterialApp(
                  locale: locale,
                  localizationsDelegates: appLocalizationsDelegates,
                  supportedLocales: AppLocalizations.supportedLocales,
                  home: Scaffold(body: child),
                ),
              ),
            );
            container = ProviderScope.containerOf(t.element(find.byType(Scaffold)));
            for (var i = 0; i < 4; i++) {
              await t.pump();
            }
          }

          // The window of Standard Mode.
          await show(
            PreflightChecklistDialog(checklist: night, onAllGood: () {}, onAdjust: () {}),
          );
          expect(find.text(ready ? l.preSleepBed : l.preSleepBedAnyway), findsOneWidget);
          final line = t.widget<Text>(find.text(night.alarmLine(l)));
          expect(
            line.style?.color == AraColors.accentBusy,
            !(sound && device && plays),
            reason: 'an alarm that cannot ring is a warning',
          );

          // The page: the Checklist step of Standard Mode, a page in Simple Mode.
          await show(const PreSleepCheck());
          expect(find.text(ready ? l.preSleepAllGood : l.preSleepBedAnyway), findsOneWidget);

          // The row of the Checklist step, before and after the answer.
          for (final (answered, words) in [
            (
              false,
              failed
                  ? l.checklistSleepFailure
                  : ready
                  ? l.checklistSleepOk
                  : l.checklistSleepWarnings,
            ),
            (
              true,
              failed
                  ? l.checklistSleepFailure
                  : ready
                  ? l.checklistSleepGood
                  : l.checklistSleepAnsweredWarnings,
            ),
          ]) {
            await show(const SetupTab(), answered: answered);
            expect(find.text(words), findsOneWidget, reason: 'answered: $answered');
            expect(
              container.read(setupPreSleepStateProvider),
              failed
                  ? SetupStepState.problem
                  : ready && answered
                  ? SetupStepState.done
                  : SetupStepState.pending,
            );
          }

          // The message of Simple Mode.
          await show(
            const PreflightChecklistListener(quiet: true, child: SizedBox()),
            ask: true,
          );
          final pill = container.read(simpleMessagesProvider).single.detail!;
          expect(pill.contains(l.shellBedtimeAllGood), ready, reason: pill);
          expect(pill, contains(night.shortAlarmLine(l)));
          if (!plays) expect(night.shortAlarmLine(l), l.alarmSoundNoOutput);
          if (other == _Other.flipLow || other == _Other.flipRefused) {
            expect(pill, contains('M81'), reason: 'the flip is named');
          }
          await t.pumpWidget(const SizedBox());
        });
      }
    }
  }
}
