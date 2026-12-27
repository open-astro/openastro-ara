import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/state/diagnostics/diagnostics_state.dart';
import 'package:openastroara/widgets/imaging/diagnostic_panel.dart';
import 'package:openastroara/widgets/imaging/fault_panel.dart';
import 'package:openastroara/widgets/status_indicator.dart';

/// Serves a fixed snapshot instead of folding the WS stream.
class _FixedDiagnostics extends DiagnosticsNotifier {
  _FixedDiagnostics(this.snapshot);
  final DiagnosticsSnapshot snapshot;
  @override
  DiagnosticsSnapshot build() => snapshot;
}

/// The Live tab's right rail is 320 px wide (less its 1 px left border).
Future<void> _pumpInRail(WidgetTester tester, DiagnosticsSnapshot snap) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        diagnosticsStateProvider.overrideWith(() => _FixedDiagnostics(snap)),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: 319, child: DiagnosticPanel()),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('a critical issue label plus the event count fits the 320 px '
      'rail: the label ellipsizes instead of overflowing', (tester) async {
    await _pumpInRail(
      tester,
      DiagnosticsSnapshot(
        level: StatusLevel.error,
        openTypes: const {'guider'},
        events: [
          DiagnosticEvent(
            timestamp: DateTime(2026, 10, 4, 21),
            level: StatusLevel.error,
            source: 'guider',
            message: 'Star lost',
          ),
        ],
      ),
    );
    expect(
      tester.takeException(),
      isNull,
      reason: 'the header row must not overflow the rail',
    );
    expect(find.text('Diagnostics: 1 issue — critical'), findsOneWidget);
    expect(find.text('1 event'), findsOneWidget);
    final label = tester.widget<Text>(
      find.text('Diagnostics: 1 issue — critical'),
    );
    expect(label.overflow, TextOverflow.ellipsis);
  });

  testWidgets('no "No recent events" filler when the log is empty', (
    tester,
  ) async {
    await _pumpInRail(
      tester,
      const DiagnosticsSnapshot(
        level: StatusLevel.connected,
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Diagnostics: nominal'), findsOneWidget);
    expect(find.text('No recent events'), findsNothing);
    expect(find.textContaining('event'), findsNothing);
  });

  testWidgets('both rows speak Portuguese', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          diagnosticsStateProvider.overrideWith(
            () => _FixedDiagnostics(
              DiagnosticsSnapshot(
                level: StatusLevel.busy,
                openTypes: const {'guider'},
                events: [
                  DiagnosticEvent(
                    timestamp: DateTime(2026, 10, 4, 21),
                    level: StatusLevel.busy,
                    source: 'guider',
                    message: 'Star lost',
                  ),
                ],
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('pt', 'BR'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Column(children: [DiagnosticPanel(), FaultPanel()]),
          ),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.chevron_right).last);
    await tester.pumpAndSettle();
    expect(find.text('Diagnóstico: 1 problema — aviso'), findsOneWidget);
    expect(find.text('1 evento'), findsOneWidget);
    expect(find.text('Falhas: nenhuma ativa'), findsOneWidget);
    expect(find.text('Nenhum servidor conectado'), findsOneWidget);
    expect(find.byTooltip('Atualizar o histórico de falhas'), findsOneWidget);
  });

  testWidgets('a critical event has the exclamation mark of a fault in the list, a warning does not', (tester) async {
    await _pumpInRail(
      tester,
      DiagnosticsSnapshot(
        level: StatusLevel.busy,
        openTypes: const {'guider'},
        events: [
          for (final (level, message) in [(StatusLevel.error, 'Star lost'), (StatusLevel.busy, 'Low disk')])
            DiagnosticEvent(timestamp: DateTime(2026, 10, 4, 21), level: level, source: 'guider', message: message),
        ],
      ),
    );
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    Finder mark(String message) => find.descendant(
        of: find.widgetWithText(ListTile, message), matching: find.byKey(StatusDot.faultMarkKey));
    expect(mark('Star lost'), findsOneWidget);
    expect(mark('Low disk'), findsNothing);
  });
}
