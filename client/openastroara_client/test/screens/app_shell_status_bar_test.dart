import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderFlex;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/screens/app_shell.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/backup/backup_stream_state.dart';
import 'package:openastroara/widgets/backup_stream_chip.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/ws_connection_indicator.dart';
import 'package:openastroara/l10n_delegates.dart';

class _StartOnSequence extends SelectedTabIndexNotifier {
  @override
  int build() => 2;
}

class _FixedBackup extends BackupStreamController {
  @override
  BackupStreamState build() =>
      const BackupStreamState(enabled: true, active: true);
}

const _launchers = [
  'Monitor',
  'Image Library',
  'Sky Album',
  'Calibration',
  'Stats',
  'Launchpad',
  'Run profile wizard',
  'Notifications',
  'Help & report a bug',
];

/// The test font is about twice as wide as the real one, so 0.5 matches the
/// real glyph width (the board's report at 1100 pt). The status bar is the
/// only thing asserted; tab bodies may still overflow at narrow widths.
Future<List<String>> _pumpAt(
  WidgetTester tester,
  double width, {
  double scale = 0.5,
  Locale? locale,
}) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final barOverflows = <String>[];
  final onError = FlutterError.onError;
  FlutterError.onError = (details) {
    final text = details.toString();
    if (text.contains('overflowed')) {
      if (text.contains('_BottomStatusBar')) barOverflows.add(text);
    } else {
      onError?.call(details);
    }
  };
  addTearDown(() => FlutterError.onError = onError);
  final container = ProviderContainer(
    overrides: [
      selectedTabIndexProvider.overrideWith(_StartOnSequence.new),
      backupStreamProvider.overrideWith(_FixedBackup.new),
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
        home: const AppShell(),
      ),
    ),
  );
  await tester.pump();
  return barOverflows;
}

void main() {
  for (final width in [1100.0, 1024.0, 768.0]) {
    testWidgets(
      'status bar at ${width.toInt()} pt: every entry visible and reachable',
      (tester) async {
        final overflows = await _pumpAt(tester, width);
        final bar = find
            .ancestor(
              of: find.byType(WsConnectionIndicator),
              matching: find.byType(Container),
            )
            .first;
        final barRect = tester.getRect(bar);
        final leftEdge = tester.getRect(find.byType(BackupStreamChip)).right;

        expect(find.byType(WsConnectionIndicator), findsOneWidget);
        expect(find.byType(EmergencyStopButton), findsOneWidget);
        expect(
          find.text('Backup: up to date'),
          findsOneWidget,
          reason: 'Backup chip stays',
        );
        expect(
          tester.getRect(find.text('Backup: up to date')).right,
          lessThanOrEqualTo(barRect.right),
        );
        expect(overflows, isEmpty, reason: 'no RenderFlex overflow in the bar');

        Finder entry(String name) => find
            .descendant(
              of: bar,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Text && w.data == name ||
                    w is Tooltip && w.message == name,
              ),
            )
            .hitTestable();
        final hidden = <String>[];
        for (final name in _launchers) {
          final f = entry(name);
          final inBar =
              f.evaluate().isNotEmpty &&
              tester.getRect(f.first).left >= leftEdge &&
              tester.getRect(f.first).right <= barRect.right;
          if (!inBar) hidden.add(name);
        }
        if (hidden.isNotEmpty) {
          final more = find.byTooltip('More');
          expect(
            more,
            findsOneWidget,
            reason: 'cut off with no More menu: $hidden',
          );
          await tester.tap(more);
          await tester.pumpAndSettle();
          for (final name in hidden) {
            expect(
              find.descendant(
                of: find.byType(PopupMenuItem<int>),
                matching: find.text(name),
              ),
              findsOneWidget,
              reason: name,
            );
          }
        }
      },
    );
  }

  testWidgets('the shell tabs and status bar are in Brazilian Portuguese', (
    tester,
  ) async {
    await _pumpAt(tester, 1700, locale: const Locale('pt', 'BR'));
    for (final label in [
      'Biblioteca de imagens',
      'Calibração',
      'Planejamento',
    ]) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    expect(find.byTooltip('Ajuda e relatar um problema'), findsOneWidget);
    expect(find.text('Image Library'), findsNothing);
  });

  testWidgets(
    'status bar at 1470 pt keeps the seven labelled launchers and the two icon buttons',
    (tester) async {
      await _pumpAt(tester, 1470);
      for (final label in [
        'Monitor',
        'Image Library',
        'Sky Album',
        'Calibration',
        'Stats',
        'Launchpad',
        'Run profile wizard',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(find.byTooltip('Notifications'), findsOneWidget);
      expect(find.byTooltip('Help & report a bug'), findsOneWidget);
      expect(find.byTooltip('More'), findsNothing);
    },
  );

  // Scale 0.5 goes down to 520, where the left group leaves the launchers
  // less than their narrowest form.
  for (final (scale, low) in [(0.5, 520), (1.0, 700)]) {
    testWidgets(
      'launcher row never overflows, 1500 down to $low, scale $scale',
      (tester) async {
        await _pumpAt(tester, 1500, scale: scale);
        final bad = <String>[];
        for (var w = 1500; w >= low; w--) {
          tester.view.physicalSize = Size(w.toDouble(), 800);
          await tester.pump();
          final help = find.byTooltip('Help & report a bug');
          final row = find.ancestor(of: help, matching: find.byType(Row)).first;
          final space = tester
              .getSize(
                find.ancestor(of: row, matching: find.byType(Align)).first,
              )
              .width;
          var sum = 0.0;
          tester
              .renderObject<RenderFlex>(row)
              .visitChildren((c) => sum += (c as RenderBox).size.width);
          // More + bell + help need 148 px; with less, help must still sit
          // inside the window. At 0 px the left group fills the bar on its
          // own, which no launcher form can fix.
          if (space >= 148 && sum > space + 0.01) {
            bad.add('$w (+${(sum - space).toStringAsFixed(1)})');
          } else if (space > 0 &&
              space < 148 &&
              tester.getRect(help).right > w + 0.01) {
            bad.add('$w (help right ${tester.getRect(help).right})');
          }
        }
        expect(bad, isEmpty, reason: 'launchers past their space at: $bad');
      },
    );
  }
}
