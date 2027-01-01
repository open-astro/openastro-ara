import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/models/preflight_checklist.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/preflight/preflight_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/widgets/preflight_checklist_listener.dart';

class _Prompt extends PreflightPromptNotifier {
  _Prompt(this._prompt);
  final bool _prompt;
  int acked = 0;
  @override
  Future<PreflightPromptState> build() async =>
      PreflightPromptState(shouldPrompt: _prompt, acknowledgedTonight: false);
  @override
  Future<void> acknowledgeTonight() async {
    acked++;
    state = const AsyncData(
      PreflightPromptState(shouldPrompt: false, acknowledgedTonight: true),
    );
  }
}

class _Checklist extends PreflightChecklistNotifier {
  _Checklist(this._value);
  PreflightChecklist? _value;
  int refreshes = 0;
  @override
  Future<PreflightChecklist?> build() async => _value;
  void now(PreflightChecklist value) {
    _value = value;
    ref.invalidateSelf();
  }

  @override
  Future<PreflightChecklist?> refresh() async {
    refreshes++;
    return _value;
  }
}

final _ok = PreflightChecklist(
  generatedUtc: DateTime.utc(2026, 7, 19, 5),
  items: const [
    PreflightItem(
      key: 'mount',
      status: 'ok',
      title: 'Mount safety',
      detail: 'Tracking.',
    ),
  ],
  alarmDevice: 'phone',
  alarmSoundEnabled: true,
  allGood: true,
);

void main() {
  Future<(ProviderContainer, _Prompt, _Checklist)> pump(
    WidgetTester tester, {
    required bool prompt,
    PreflightChecklist? checklist,
    bool quiet = false,
  }) async {
    final p = _Prompt(prompt);
    final c = _Checklist(checklist);
    final container = ProviderContainer(
      overrides: [
        preflightPromptProvider.overrideWith(() => p),
        preflightChecklistProvider.overrideWith(() => c),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: PreflightChecklistListener(quiet: quiet, child: const Text('shell')),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    return (container, p, c);
  }

  testWidgets(
    '#1138 the bedtime card shows a FRESH checklist and All good answers tonight',
    (tester) async {
      final (_, p, c) = await pump(tester, prompt: true, checklist: _ok);
      expect(find.text('Before you sleep'), findsOneWidget);
      expect(c.refreshes, 1, reason: 'read fresh, not the cached value');
      await tester.tap(find.text('All good — let me go to bed'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(p.acked, 1);
    },
  );

  testWidgets('in Simple Mode the bedtime card is a pill: what needs a look, and one answer; no Adjust into the full UI',
      (tester) async {
    final warn = PreflightChecklist(
      generatedUtc: DateTime.utc(2026, 7, 19, 5),
      items: const [
        PreflightItem(key: 'mount', status: 'ok', title: 'Mount safety', detail: 'Tracking.'),
        PreflightItem(key: 'disk', status: 'warn', title: 'Disk space', detail: 'Room for 40 frames.'),
      ],
      allGood: false,
    );
    final (container, p, _) = await pump(tester, prompt: true, checklist: warn, quiet: true);
    expect(find.byType(AlertDialog), findsNothing, reason: 'no popups in Simple Mode');
    final m = container.read(simpleMessagesProvider).single;
    expect(m.kind, SimpleMessageKind.question);
    expect(m.title, 'Before you sleep');
    expect(m.detail, 'Alarm device: no client connected\nDisk space: Room for 40 frames.',
        reason: 'only what needs a look, and what will ring');
    expect(m.actions.map((a) => a.label), ['Got it — let me go to bed']);
    m.actions.single.onPressed();
    await tester.pump();
    expect(p.acked, 1);
    expect(container.read(selectedTabIndexProvider), isNot(kSetupTabIndex));
  });

  testWidgets('the Simple Mode pill names the device that rings and what it needs', (
    tester,
  ) async {
    final (container, _, _) = await pump(
      tester,
      prompt: true,
      quiet: true,
      checklist: PreflightChecklist(
        generatedUtc: DateTime.utc(2026, 7, 19, 5),
        items: const [],
        alarmDevice: 'phone',
        alarmSoundEnabled: true,
        allGood: true,
      ),
    );
    expect(
      container.read(simpleMessagesProvider).single.detail,
      'Ready for the night.\n'
      'Alarm: phone. App open, screen on, volume up.',
    );
  });

  testWidgets('the Simple Mode pill does not call a night with its alarm off ready', (
    tester,
  ) async {
    final (container, _, _) = await pump(
      tester,
      prompt: true,
      quiet: true,
      checklist: PreflightChecklist(
        generatedUtc: DateTime.utc(2026, 7, 19, 5),
        items: const [],
        alarmDevice: 'phone',
        allGood: true,
      ),
    );
    expect(
      container.read(simpleMessagesProvider).single.detail,
      'Alarm sound is OFF. Turn it on in All settings › Notifications.',
    );
  });

  testWidgets('the Simple Mode pill follows what the rig says while it waits', (
    tester,
  ) async {
    PreflightChecklist night(bool sound) => PreflightChecklist(
      generatedUtc: DateTime.utc(2026, 7, 19, 5),
      items: const [],
      alarmDevice: 'phone',
      alarmSoundEnabled: sound,
      allGood: true,
    );
    final (container, p, c) = await pump(
      tester,
      prompt: true,
      quiet: true,
      checklist: night(false),
    );
    final asked = container.read(simpleMessagesProvider).single;
    expect(asked.detail, contains('OFF'));
    c.now(night(true));
    await tester.pump();
    await tester.pump();
    final now = container.read(simpleMessagesProvider).single;
    expect(now.detail, startsWith('Ready for the night.'));
    expect(now.id, asked.id, reason: 'the same question, not a new one');
    container
        .read(simpleMessagesProvider.notifier)
        .answer(now, now.actions.single);
    await tester.pump();
    expect(p.acked, 1);
    c.now(night(false));
    await tester.pump();
    await tester.pump();
    expect(container.read(simpleMessagesProvider), isEmpty);
  });

  testWidgets("the Simple Mode pill's answer still answers after its listener has gone (a switch to the full UI)",
      (tester) async {
    final (container, p, _) = await pump(tester, prompt: true, checklist: _ok, quiet: true);
    final m = container.read(simpleMessagesProvider).single;
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const MaterialApp(home: SizedBox())));
    m.actions.single.onPressed();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(p.acked, 1);
  });

  testWidgets('#1138 Adjust answers too and opens Setup → Before you sleep', (
    tester,
  ) async {
    final (container, p, _) = await pump(tester, prompt: true, checklist: _ok);
    await tester.tap(find.text('Adjust'));
    await tester.pumpAndSettle();
    expect(p.acked, 1);
    expect(container.read(selectedTabIndexProvider), kSetupTabIndex);
    expect(
      container.read(setupPreSleepRequestProvider),
      1,
      reason: 'the tab is asked to select the step',
    );
  });

  testWidgets(
    '#1138 no prompt → no dialog; an older daemon (null checklist) → no dialog, nothing answered',
    (tester) async {
      await pump(tester, prompt: false, checklist: _ok);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox());
      final (_, p, _) = await pump(tester, prompt: true, checklist: null);
      expect(find.byType(AlertDialog), findsNothing);
      expect(p.acked, 0, reason: 'the prompt stays armed for the next tick');
    },
  );
}
