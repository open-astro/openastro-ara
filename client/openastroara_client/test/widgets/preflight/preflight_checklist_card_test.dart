import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/preflight_checklist.dart';
import 'package:openastroara/widgets/preflight/preflight_checklist_card.dart';

/// Four lines: with [ready] all in order, else two to look at, or a failure.
PreflightChecklist _checklist({
  bool fail = false,
  bool alarmOn = true,
  bool ready = false,
}) =>
    PreflightChecklist(
      generatedUtc: DateTime.utc(2026, 7, 19, 5, 0),
      items: [
        const PreflightItem(
          key: 'equipment',
          status: 'ok',
          title: 'Equipment',
          detail: 'All 4 devices connected and healthy.',
        ),
        const PreflightItem(
          key: 'storage',
          status: 'ok',
          title: 'Storage',
          detail: '412 GB free.',
        ),
        PreflightItem(
          key: 'mount',
          status: ready ? 'ok' : fail ? 'fail' : 'warn',
          title: 'Mount safety',
          detail: fail ? 'Mount is parked.' : 'Mount is not tracking.',
        ),
        PreflightItem(
          key: 'cooler',
          status: ready ? 'ok' : 'unknown',
          title: 'Cooler',
          detail: 'The cooler state could not be read.',
        ),
      ],
      flips: [
        PreflightFlip(
          target: 'M81',
          atUtc: DateTime.utc(2026, 7, 19, 8, 14),
          altitudeDeg: 67.2,
          standing: 'ok',
        ),
        PreflightFlip(
          target: 'NGC 6188',
          atUtc: DateTime.utc(2026, 7, 19, 10, 33),
          altitudeDeg: 12.4,
          standing: ready ? 'ok' : 'soft_warning',
        ),
      ],
      unforecastTargets: 1,
      unattendedWindowStart: '23:00',
      unattendedWindowEnd: '06:30',
      unattendedWindowSource: 'clock',
      alarmDevice: 'macbook-bedroom.local',
      alarmSoundEnabled: alarmOn,
      allGood: !fail,
    );

Widget _wrap(Widget child, {Locale? locale}) => ProviderScope(
  child: MaterialApp(
    locale: locale,
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  ),
);

Widget _dialog(Widget child, {Locale? locale}) => ProviderScope(
  child: MaterialApp(
    locale: locale,
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  ),
);

const _pt = Locale('pt', 'BR');

/// A UTC time as the card prints it, in the clock of the computer the test
/// runs on.
String _hhmm(DateTime utc) {
  final t = utc.toLocal();
  return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

List<String> _words(WidgetTester tester, Type of) => [
  for (final t in tester.widgetList<Text>(
    find.descendant(of: find.byType(of), matching: find.byType(Text)),
  ))
    t.data ?? t.textSpan!.toPlainText(),
];

void main() {
  testWidgets('#1138 §58.14 the card prints every line of the spec mock-up', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(PreflightChecklistCard(checklist: _checklist(alarmOn: false))),
    );
    expect(find.text("Tonight's sequence — pre-flight check"), findsOneWidget);
    expect(
      find.textContaining('All 4 devices connected and healthy.'),
      findsOneWidget,
    );
    expect(find.textContaining('Mount is not tracking.'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsNWidgets(2));
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    expect(
      find.byIcon(Icons.help_outline),
      findsOneWidget,
      reason: 'unknown is shown as a question, never hidden',
    );
    expect(find.textContaining('M81 (alt 67° at flip, OK)'), findsOneWidget);
    expect(
      find.textContaining(
        'NGC 6188 (alt 12° at flip, below the soft warning, above the hard floor)',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('1 more target in the sequence is not forecast'),
      findsOneWidget,
    );
    expect(find.text('Unattended hours: 23:00 — 06:30'), findsOneWidget);
    expect(
      find.text('Alarm device: macbook-bedroom.local — alarm sound is OFF. Turn it on in Settings → Your night → Notifications.'),
      findsOneWidget,
    );
    expect(find.textContaining('not test-solved'), findsOneWidget);
  });

  testWidgets(
    '#1138 the dialog names the two ways out; a failure changes the headline button',
    (tester) async {
      var allGood = 0;
      var adjust = 0;
      await tester.pumpWidget(
        _dialog(
          PreflightChecklistDialog(
            checklist: _checklist(ready: true),
            onAllGood: () => allGood++,
            onAdjust: () => adjust++,
          ),
        ),
      );
      expect(find.text('Before you sleep'), findsOneWidget);
      await tester.tap(find.text('All good — let me go to bed'));
      await tester.tap(find.text('Adjust'));
      expect((allGood, adjust), (1, 1));

      await tester.pumpWidget(
        _dialog(
          PreflightChecklistDialog(
            checklist: _checklist(fail: true),
            onAllGood: () {},
            onAdjust: () {},
          ),
        ),
      );
      expect(find.text('I know — let me go to bed'), findsOneWidget);
      expect(find.byIcon(Icons.report_problem_outlined), findsOneWidget);
    },
  );

  testWidgets('the bedtime check is in Brazilian Portuguese', (tester) async {
    final c = _checklist(alarmOn: false);
    await tester.pumpWidget(
      _wrap(PreflightChecklistCard(checklist: c), locale: _pt),
    );
    await tester.pump();
    expect(_words(tester, PreflightChecklistCard), [
      'Sequência desta noite — verificação pré-voo',
      // What the rig reports stays as it came.
      'Equipment: All 4 devices connected and healthy.',
      'Storage: 412 GB free.',
      'Mount safety: Mount is not tracking.',
      'Cooler: The cooler state could not be read.',
      'Viradas de meridiano previstas para esta noite:',
      '• ${_hhmm(c.flips[0].atUtc)} — M81 (altura de 67° na virada, OK)',
      '• ${_hhmm(c.flips[1].atUtc)} — NGC 6188 (altura de 12° na virada, abaixo do nível de aviso, acima do limite mínimo)',
      'Mais 1 alvo da sequência está sem previsão (só o alvo atual tem).',
      'Horas sem supervisão: 23:00 — 06:30',
      'Aparelho do alarme: macbook-bedroom.local — o som do alarme está DESLIGADO. Ligue em Configurações → Your night → Notifications.',
      'Verificado às ${_hhmm(c.generatedUtc)}. O Ara confere só se o plate solver está presente, sem um plate solve de teste; a velocidade de movimento da montagem não é verificada.',
    ]);
  });

  testWidgets(
    'the bedtime check in Brazilian Portuguese: a night with no flips, and a flip the rig will refuse',
    (tester) async {
      PreflightChecklist night({
        int more = 0,
        List<PreflightFlip> flips = const [],
      }) => PreflightChecklist(
        generatedUtc: DateTime.utc(2026, 7, 19, 5),
        items: const [],
        flips: flips,
        unforecastTargets: more,
        allGood: true,
      );
      Future<List<String>> shown(PreflightChecklist c) async {
        await tester.pumpWidget(
          _wrap(PreflightChecklistCard(checklist: c), locale: _pt),
        );
        await tester.pump();
        return _words(tester, PreflightChecklistCard);
      }

      expect(
        await shown(night()),
        contains(
          'Nenhuma prevista — nada está em execução, ou o alvo atual já passou do meridiano.',
        ),
      );
      expect(
        await shown(night(more: 3)),
        containsAll([
          'Nenhuma para o alvo atual antes do amanhecer.',
          'Mais 3 alvos da sequência estão sem previsão (só o alvo atual tem).',
        ]),
      );
      final at = DateTime.utc(2026, 7, 19, 8, 14);
      expect(
        await shown(
          night(
            flips: [
              PreflightFlip(
                target: 'M81',
                atUtc: at,
                altitudeDeg: 5,
                standing: 'below_floor',
              ),
            ],
          ),
        ),
        contains(
          '• ${_hhmm(at)} — M81 (altura de 5° na virada, ABAIXO do limite mínimo — a virada será recusada)',
        ),
      );
    },
  );

  testWidgets('the bedtime window and its buttons are in Brazilian Portuguese', (
    tester,
  ) async {
    Future<void> show(bool fail) async {
      await tester.pumpWidget(
        _dialog(
          PreflightChecklistDialog(
            checklist: _checklist(fail: fail, ready: !fail),
            onAllGood: () {},
            onAdjust: () {},
          ),
          locale: _pt,
        ),
      );
      await tester.pump();
    }

    await show(false);
    expect(find.text('Antes de dormir'), findsOneWidget);
    expect(find.text('Ajustar'), findsOneWidget);
    expect(find.text('Tudo certo — vou dormir'), findsOneWidget);
    await show(true);
    expect(find.text('Eu sei — vou dormir'), findsOneWidget);
  });
}
