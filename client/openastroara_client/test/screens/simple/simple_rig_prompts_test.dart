import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/screens/simple/simple_rig_prompts.dart';
import 'package:openastroara/state/rig_prompts_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';

const _swap = RigPrompt(
  RigPromptKind.filterSwap,
  slot: 1,
  target: 'Ha',
  current: 'L',
);

/// The open prompts as a test puts them there; an answer to a hand swap ends
/// it, or, while [why] is set, brings it back as the module does.
class _Prompts extends RigPromptsNotifier {
  final calls = <String>[];
  Object? why;

  @override
  List<RigPrompt> build() => const [];
  void now(List<RigPrompt> open) => state = open;

  Future<bool> _answer(String call) async {
    calls.add(call);
    await Future<void>.delayed(Duration.zero);
    state = why == null ? const [] : const [_swap];
    if (why case final StateError e) throw e;
    return why == null;
  }

  @override
  Future<bool> swapDone(RigPrompt prompt) => _answer('in ${prompt.slot}');
  @override
  Future<bool> cancelSwap(RigPrompt prompt) => _answer('cancel');
}

void main() {
  late _Prompts prompts;
  late ProviderContainer c;

  Future<void> pump(WidgetTester tester, {Locale? locale}) async {
    prompts = _Prompts();
    c = ProviderContainer(
      overrides: [rigPromptsProvider.overrideWith(() => prompts)],
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SimpleRigPrompts(
            onSwitches: () {},
            onCamera: () {},
            onDevices: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  List<SimpleMessage> pills() => c.read(simpleMessagesProvider);

  /// A tap on a question's button takes the pill away first.
  Future<void> answer(WidgetTester tester, String label) async {
    final pill = pills().firstWhere(
      (m) => m.kind == SimpleMessageKind.question,
    );
    c.read(simpleMessagesProvider.notifier).dismiss(pill.id);
    pill.actions.firstWhere((a) => a.label == label).onPressed();
    await tester.pumpAndSettle();
  }

  testWidgets('a filter to swap by hand is a question with three answers', (tester) async {
    await pump(tester);
    for (final (label, call) in [
      ('Cancel swap', ['cancel']),
      ('Later', <String>[]),
      ('Ha is in', ['in 1']),
    ]) {
      prompts.calls.clear();
      prompts.now([_swap]);
      await tester.pumpAndSettle();
      final pill = pills().single;
      expect(pill.kind, SimpleMessageKind.question);
      expect(pill.title, 'Install the Ha filter');
      expect(pill.detail, contains('Take out L'));
      expect(pill.actions.map((a) => a.label), ['Cancel swap', 'Later', 'Ha is in']);
      await answer(tester, label);
      expect(prompts.calls, call);
      expect(pills(), isEmpty);
      expect(c.read(rigPromptsProvider), isEmpty);
    }
  });

  testWidgets('an answer that did not reach the rig asks again, over the reason', (tester) async {
    await pump(tester);
    for (final (label, why, says) in [
      ('Ha is in', false, "Couldn't confirm the filter: Another action is still in progress."),
      ('Cancel swap', StateError('The wheel is off.'), "Couldn't cancel the swap: The wheel is off."),
    ]) {
      prompts.now([_swap]);
      await tester.pumpAndSettle();
      prompts.why = why;
      await answer(tester, label);
      expect(pills().map((m) => (m.kind, m.title)), [
        (SimpleMessageKind.question, 'Install the Ha filter'),
        (SimpleMessageKind.error, says),
      ]);
      c.read(simpleMessagesProvider.notifier).dismiss(pills().last.id);
      prompts.now([]);
      await tester.pumpAndSettle();
      expect(pills(), isEmpty);
    }
  });

  for (final (locale, words) in [
    (const Locale('en'), 'pressed while this app had no link to the rig'),
    (const Locale('pt', 'BR'), 'acionada enquanto este app estava sem conexão'),
  ]) {
    testWidgets('a missed Emergency Stop stays until it is closed, in $locale', (tester) async {
      await pump(tester, locale: locale);
      prompts.now([
        RigPrompt(RigPromptKind.emergencyStopMissed, at: DateTime(2026, 1, 2, 2, 14)),
      ]);
      await tester.pumpAndSettle();
      final pill = pills().single;
      expect(pill.title, allOf(contains('02:14'), contains(words)));
      expect(pill.sticky, isTrue);
      c.read(simpleMessagesProvider.notifier).dismiss(pill.id);
      await tester.pumpAndSettle();
      expect(c.read(rigPromptsProvider), isEmpty);
    });
  }

  testWidgets('the filter swap pill is in Brazilian Portuguese', (tester) async {
    await pump(tester, locale: const Locale('pt', 'BR'));
    prompts.now([const RigPrompt(RigPromptKind.filterSwap, slot: 3)]);
    await tester.pumpAndSettle();
    final pill = pills().single;
    expect(pill.title, 'Coloque o filtro Posição 3');
    expect(pill.actions.map((a) => a.label), ['Cancelar troca', 'Depois', 'Posição 3 colocado']);
  });

  testWidgets("a guider start that failed late is an error with the guider's reason", (tester) async {
    await pump(tester);
    prompts.now([const RigPrompt(RigPromptKind.guideStartFailed, rigWords: 'star lost')]);
    await tester.pumpAndSettle();
    final pill = pills().single;
    expect(pill.kind, SimpleMessageKind.error);
    expect(pill.title, "Guiding didn't start: star lost.");
    expect(pill.origin, SimpleStatusOrigin.guide);
  });
}
