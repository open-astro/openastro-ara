import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/widgets/imaging/flip_timer_banner.dart';

class _Run extends SequenceRunStateNotifier {
  _Run(this.initial);
  final SequenceRunStateInfo? initial;
  @override
  Future<SequenceRunStateInfo?> build() async => initial;
  void report(SequenceRunStateInfo? info) => state = AsyncData(info);
}

/// A run whose flip is in [flip], as the daemon reports it.
SequenceRunStateInfo _info(
  String? flip, {
  SequenceRunState state = SequenceRunState.running,
  Duration? due,
  int? waitLeft,
  String? step,
}) => SequenceRunStateInfo(
  sequenceId: 's1',
  runId: 'r1',
  state: state,
  currentInstructionDescription: step,
  reasonCode: waitLeft == null ? null : 'meridian',
  meridianWaitSecondsLeft: waitLeft,
  meridianFlip: flip == null
      ? null
      : MeridianFlipInfo(
          state: flip,
          expectedUtc: due == null ? null : clock.now().toUtc().add(due),
        ),
);

Future<_Run> _pump(
  WidgetTester tester,
  SequenceRunStateInfo? info, {
  Locale locale = const Locale('en'),
}) async {
  final run = _Run(info);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sequenceRunStateProvider.overrideWith(() => run)],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        // The rail's width: a line that does not fit must wrap, not overflow.
        home: const Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: 320, child: FlipTimerBanner()),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return run;
}

void _expectHidden() => expect(
  find.descendant(of: find.byType(FlipTimerBanner), matching: find.byType(Text)),
  findsNothing,
);

void main() {
  testWidgets('flip timer counts down each second to when imaging stops', (tester) async {
    await _pump(tester, _info('due_at', due: const Duration(minutes: 12, seconds: 30)));
    expect(find.text('Imaging stops for the flip in 12:30'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Imaging stops for the flip in 12:29'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
    expect(find.text('Imaging stops for the flip in 12:20'), findsOneWidget);
  });

  testWidgets('flip timer says the flip waits for the frame in hand', (tester) async {
    await _pump(tester, _info('waiting_for_exposure', due: Duration.zero));
    expect(find.text('Waits for the frame in hand, then flips'), findsOneWidget);
  });

  testWidgets('flip timer past its time with no new report waits for the frame', (tester) async {
    await _pump(tester, _info('due_at', due: const Duration(seconds: 2)));
    expect(find.text('Imaging stops for the flip in 0:02'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Waits for the frame in hand, then flips'), findsOneWidget);
  });

  testWidgets('flip timer counts the meridian wait down to when the mount moves', (tester) async {
    final run = await _pump(tester, _info('flipping', waitLeft: 250, step: 'Passing meridian'));
    expect(find.text('Waiting for the meridian, mount moves in 4:10'), findsOneWidget);
    expect(find.text('Meridian flip in progress'), findsNothing);
    // No report for three seconds: it keeps counting.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Waiting for the meridian, mount moves in 4:07'), findsOneWidget);
    // The daemon's own number wins when it comes.
    run.report(_info('flipping', waitLeft: 240));
    await tester.pump();
    expect(find.text('Waiting for the meridian, mount moves in 4:00'), findsOneWidget);
  });

  testWidgets('flip timer says the flip is in progress and which step it is on', (tester) async {
    await _pump(tester, _info('flipping', step: 'Flipping scope'));
    expect(find.text('Meridian flip in progress'), findsOneWidget);
    expect(find.text('Flipping scope'), findsOneWidget);
  });

  testWidgets('flip timer is hidden with no run', (tester) async {
    final run = await _pump(tester, null);
    _expectHidden();
    // A finished run still carries its last flip report.
    run.report(_info('flipping', state: SequenceRunState.completed));
    await tester.pump();
    _expectHidden();
  });

  testWidgets('flip timer is hidden with no flip to come', (tester) async {
    final run = await _pump(tester, _info('none_tonight'));
    _expectHidden();
    run.report(_info('auto_flip_off'));
    await tester.pump();
    _expectHidden();
    run.report(_info(null));
    await tester.pump();
    _expectHidden();
  });

  testWidgets('flip timer does not count while the run is paused', (tester) async {
    final run = await _pump(
      tester,
      _info('due_at', state: SequenceRunState.paused, due: const Duration(minutes: 5)),
    );
    _expectHidden();
    run.report(_info('due_at', due: const Duration(minutes: 5)));
    await tester.pump();
    expect(find.text('Imaging stops for the flip in 5:00'), findsOneWidget);
  });

  // The flip runs through a pause (#1589): the mount moves at the end of the
  // count whatever the run's state says, so the count must never hide.
  for (final state in [SequenceRunState.paused, SequenceRunState.pausedAwaitingUser]) {
    testWidgets('flip timer keeps counting to the mount\'s move while the run is ${state.name}', (tester) async {
      await _pump(tester, _info('flipping', state: state, waitLeft: 576));
      expect(find.text('Waiting for the meridian, mount moves in 9:36'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Waiting for the meridian, mount moves in 9:35'), findsOneWidget);
    });
  }

  testWidgets('flip timer does not jump when the run pauses in mid-count', (tester) async {
    final run = await _pump(tester, _info('flipping', waitLeft: 576));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    run.report(_info('flipping', state: SequenceRunState.pausedAwaitingUser, waitLeft: 576));
    await tester.pump();
    expect(find.text('Waiting for the meridian, mount moves in 9:34'), findsOneWidget);
  });

  testWidgets('flip timer stays hidden for a run that waits for the user or ends with no flip wait', (tester) async {
    final run = await _pump(tester, _info('flipping', state: SequenceRunState.pausedAwaitingUser));
    _expectHidden();
    run.report(const SequenceRunStateInfo(
      state: SequenceRunState.pausedAwaitingUser,
      reasonCode: 'meridian_refused',
      meridianWaitSecondsLeft: 576,
      meridianFlip: MeridianFlipInfo(state: 'flipping'),
    ));
    await tester.pump();
    _expectHidden();
    run.report(_info('flipping', state: SequenceRunState.aborting, waitLeft: 576));
    await tester.pump();
    _expectHidden();
  });

  testWidgets('flip timer reads in Portuguese', (tester) async {
    await _pump(
      tester,
      _info('flipping', waitLeft: 250),
      locale: const Locale('pt', 'BR'),
    );
    expect(find.text('Aguardando o meridiano, a montagem se move em 4:10'), findsOneWidget);
  });

  test('formatFlipClock', () {
    expect(formatFlipClock(const Duration(minutes: 12, seconds: 30)), '12:30');
    expect(formatFlipClock(const Duration(hours: 2, minutes: 5, seconds: 9)), '2:05:09');
    expect(formatFlipClock(const Duration(milliseconds: 400)), '0:01');
    expect(formatFlipClock(const Duration(seconds: -3)), '0:00');
  });
}
