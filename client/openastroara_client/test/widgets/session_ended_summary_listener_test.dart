import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/services/notifications_api.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/notifications/rig_notices_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/session/session_summary_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/util/session_summary.dart';
import 'package:openastroara/widgets/session_ended_summary_listener.dart';

class _Seeded extends SessionSummaryNotifier {
  _Seeded(this._v);
  final SessionSummary? _v;
  final acked = <String>[];
  @override
  Future<SessionSummary?> build() async => _v;
  @override
  Future<void> acknowledge(SessionSummary summary) async {
    acked.add(summary.runId);
    state = const AsyncData(null);
  }
}

void main() {
  final summary = SessionSummary(
    sequenceId: 'seq-1',
    runId: 'r1',
    sequenceName: 'M81 night',
    state: SequenceRunState.pausedAwaitingUser,
    targetName: 'M81',
    startedUtc: DateTime.utc(2026, 10, 12, 22),
    endedUtc: DateTime.utc(2026, 10, 13, 3, 24),
    framesCaptured: 47,
    incidents: [
      AraNotification(
        id: 'n1',
        postedUtc: DateTime.utc(2026, 10, 13, 3, 24),
        severity: NotificationSeverity.warning,
        category: NotificationCategory.safety,
        title: 'Unattended shutdown executed',
        message: 'the equipment was put to bed: Cooler warmed. Mount parked.',
        read: false,
        dismissed: false,
      ),
    ],
  );

  Future<(ProviderContainer, _Seeded)> pump(
    WidgetTester tester,
    SessionSummary? s, {
    bool quiet = false,
    Locale? locale,
  }) async {
    final notifier = _Seeded(s);
    final container = ProviderContainer(
      overrides: [
        sessionSummaryProvider.overrideWith(() => notifier),
        wsEventStreamProvider.overrideWithValue(null),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SessionEndedSummaryListener(quiet: quiet, child: const Text('shell')),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return (container, notifier);
  }

  testWidgets(
    '#1138 the morning card names the run, the frames and the incidents',
    (tester) async {
      await pump(tester, summary);
      expect(find.text('Session paused — the rig needs you'), findsOneWidget);
      expect(find.textContaining('M81 night (M81) paused and is waiting'), findsOneWidget);
      expect(find.text('47 frames captured'), findsOneWidget);
      expect(
        find.textContaining('Unattended shutdown executed'),
        findsOneWidget,
      );
      expect(find.textContaining('Mount parked'), findsOneWidget);
      expect(find.text('Review details'), findsOneWidget);
    },
  );

  testWidgets("the morning card has the app's words for a notice it knows, in both looks", (tester) async {
    final s = SessionSummary(
      sequenceId: 'seq-1',
      runId: 'r1',
      sequenceName: 'M81 night',
      state: SequenceRunState.completed,
      framesCaptured: 47,
      incidents: [
        AraNotification(
          id: 'n1',
          postedUtc: DateTime.utc(2026, 10, 13, 13),
          severity: NotificationSeverity.warning,
          category: NotificationCategory.sequence,
          title: "The rig's title",
          message: "The rig's words.",
          read: false,
          dismissed: false,
          relatedEntityType: 'condition',
          relatedEntityId: 'flats.sky_too_late',
        ),
      ],
    );
    await pump(tester, s);
    expect(find.textContaining('Too late for twilight flats this morning'), findsOneWidget);
    expect(find.textContaining('the telescope did not move'), findsOneWidget);
    expect(find.textContaining("The rig's"), findsNothing);

    await tester.pumpWidget(const SizedBox());
    final (container, _) = await pump(tester, s, quiet: true);
    expect(container.read(simpleMessagesProvider).single.detail, contains('Too late for twilight flats this morning'));
  });

  testWidgets(
    '#1138 Got it acknowledges the run; Open the run selects it and jumps to Run',
    (tester) async {
      final (container, notifier) = await pump(tester, summary);
      await tester.tap(find.text('Open the run'));
      await tester.pumpAndSettle();
      expect(container.read(selectedSequenceIdProvider), 'seq-1');
      expect(container.read(selectedTabIndexProvider), kRunTabIndex);
      expect(notifier.acked, ['r1'], reason: 'any way out acknowledges');
      expect(find.text('Open the run'), findsNothing);
    },
  );

  testWidgets('in Simple Mode the morning card is a pill that stays until OK, and leaves nothing for the full UI',
      (tester) async {
    final (container, notifier) = await pump(tester, summary, quiet: true);
    expect(find.byType(AlertDialog), findsNothing, reason: 'no popups in Simple Mode');
    final m = container.read(simpleMessagesProvider).single;
    expect(m.kind, SimpleMessageKind.question, reason: 'stays until answered');
    expect(m.title, 'Session paused — the rig needs you');
    expect(m.detail, contains('47 frames captured'));
    expect(m.actions.map((a) => a.label), ['Review', 'OK'], reason: 'no Open the run: that is the full UI');
    m.actions.last.onPressed();
    await tester.pump();
    expect(notifier.acked, ['r1']);
    expect(container.read(selectedTabIndexProvider), isNot(kRunTabIndex));
  });

  const why = 'A step failed in M81: Mount position unverified. Press Home.';
  final failed = SessionSummary(
    sequenceId: 'seq-1',
    runId: 'r3',
    sequenceName: 'M81 night',
    state: SequenceRunState.completed,
    targetName: 'M81',
    startedUtc: DateTime.utc(2026, 10, 12, 22),
    endedUtc: DateTime.utc(2026, 10, 12, 22, 1),
    reasonCode: 'instruction_failed',
    reasonText: why,
  );

  testWidgets('the morning card for a night with a failed step says so and why, with the needs-you icon',
      (tester) async {
    await pump(tester, failed);
    expect(find.text('Session ended with errors'), findsOneWidget);
    expect(find.textContaining(why), findsOneWidget);
    expect(find.byIcon(Icons.report_problem_outlined), findsOneWidget);
    expect(find.byIcon(Icons.nights_stay_outlined), findsNothing);
  });

  testWidgets('in Simple Mode a night with a failed step is an error pill with the reason, until OK',
      (tester) async {
    final (container, notifier) = await pump(tester, failed, quiet: true);
    final m = container.read(simpleMessagesProvider).single;
    expect(m.kind, SimpleMessageKind.error, reason: 'not a clean finish');
    expect(m.sticky, isTrue, reason: 'it waits to be read, and leads Monitor until then');
    expect(m.title, 'Session ended with errors');
    expect(m.detail, contains(why));
    m.actions.single.onPressed();
    await tester.pump();
    expect(notifier.acked, ['r3']);
  });

  testWidgets("in Simple Mode the morning message names what went wrong, and Review asks for the list",
      (tester) async {
    final (container, notifier) = await pump(tester, summary, quiet: true);
    final m = container.read(simpleMessagesProvider).single;
    expect(m.detail, contains('Unattended shutdown executed'));
    expect(container.read(noticeListAskedProvider), 0);
    m.actions.first.onPressed();
    await tester.pump();
    expect(container.read(noticeListAskedProvider), 1);
    expect(notifier.acked, ['r1'], reason: 'seen: it does not come back');
  });

  testWidgets("the Simple Mode pill's OK still acknowledges after its listener has gone (a switch to the full UI)",
      (tester) async {
    final (container, notifier) = await pump(tester, summary, quiet: true);
    final m = container.read(simpleMessagesProvider).single;
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const MaterialApp(home: SizedBox())));
    m.actions.last.onPressed();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(notifier.acked, ['r1']);
  });

  // The night's own times are shown in the clock of the computer the test runs on.
  String hhmm(DateTime utc) {
    final t = utc.toLocal();
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  final pausedInPortuguese =
      'M81 night (M81) pausou e está à sua espera; o Ara cuidou do setup às ${hhmm(summary.endedUtc!)}. '
      'Retome ou pare.';

  testWidgets('the morning card is in Brazilian Portuguese', (tester) async {
    const pt = Locale('pt', 'BR');
    List<String?> words() => [
      for (final t in tester.widgetList<Text>(find.descendant(of: find.byType(AlertDialog), matching: find.byType(Text))))
        t.data,
    ];
    await pump(tester, summary, locale: pt);
    expect(words(), [
      'Sessão pausada — o setup precisa de você',
      pausedInPortuguese,
      '47 quadros capturados',
      'O que aconteceu',
      // The rig's own words stay as they came.
      '${hhmm(summary.endedUtc!)} · Unattended shutdown executed',
      'the equipment was put to bed: Cooler warmed. Mount parked.',
      'Ver detalhes',
      'Abrir a execução',
      'Entendi',
    ]);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, failed, locale: pt);
    expect(words(), [
      'A sessão terminou com erros',
      'M81 night (M81) terminou com erros às ${hhmm(failed.endedUtc!)}. $why',
      'Nenhum quadro capturado',
      'Nenhum aviso foi emitido durante a execução.',
      'Abrir a execução',
      'Entendi',
    ]);
  });

  testWidgets('in Simple Mode the morning message is in Brazilian Portuguese', (tester) async {
    final (container, _) = await pump(tester, summary, quiet: true, locale: const Locale('pt', 'BR'));
    final m = container.read(simpleMessagesProvider).single;
    expect(m.title, 'Sessão pausada — o setup precisa de você');
    expect(m.detail, '$pausedInPortuguese\n47 quadros capturados\nUnattended shutdown executed');
    expect(m.actions.map((a) => a.label), ['Ver', 'OK']);
  });

  testWidgets('#1138 nothing to say → no dialog', (tester) async {
    await pump(tester, null);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets(
    '#1138 Got it just acknowledges; Review details opens the notification centre',
    (tester) async {
      var (container, notifier) = await pump(tester, summary);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(notifier.acked, ['r1']);
      expect(
        container.read(selectedSequenceIdProvider),
        isNull,
        reason: 'Got it does not navigate',
      );
      expect(find.byType(AlertDialog), findsNothing);

      await tester.pumpWidget(const SizedBox());
      (container, notifier) = await pump(tester, summary);
      await tester.tap(find.text('Review details'));
      await tester.pumpAndSettle();
      expect(notifier.acked, ['r1']);
      expect(
        find.text('Notifications'),
        findsOneWidget,
        reason: 'the notification centre is up',
      );
    },
  );
}
