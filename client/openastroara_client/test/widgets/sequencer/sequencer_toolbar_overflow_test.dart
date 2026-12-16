import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/widgets/sequencer/sequencer_toolbar.dart';

/// The Run tab toolbar must keep every action reachable at any width: the
/// old horizontal scroll row silently hid Delete / Validate / Export on a
/// phone or a half-width window. Utilities that don't fit now fold into a
/// "More" menu and the run verbs never leave the screen.
Future<void> pumpAt(WidgetTester tester, double width) async {
  await tester.binding.setSurfaceSize(Size(width, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sequenceApiProvider.overrideWithValue(null)],
      // Keyed by width so each pump builds a FRESH toolbar subtree: the
      // overflow indicator reports once per render object, so reusing one
      // Row across widths would surface only the first overflow.
      child: MaterialApp(
        home: Scaffold(body: SequencerToolbar(key: ValueKey(width))),
      ),
    ),
  );
  await tester.pump();
}

Finder moreMenu() => find.byTooltip('More actions');

/// A row of the More menu carrying [label] (the item is generic over a
/// private type, so match on the base class).
Finder menuRow(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate((w) => w is PopupMenuItem),
);

bool rowEnabled(WidgetTester tester, String label) =>
    (tester.widget(menuRow(label)) as PopupMenuItem).enabled;

void main() {
  testWidgets('wide: every utility is inline and there is no More menu', (
    tester,
  ) async {
    await pumpAt(tester, 2000);
    for (final l in [
      'New',
      'Load',
      'Import',
      'Save',
      'Export',
      'Validate',
      'Delete sequence',
    ]) {
      expect(find.widgetWithText(TextButton, l), findsOneWidget, reason: l);
    }
    expect(moreMenu(), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Run'), findsOneWidget);
  });

  testWidgets('medium: the run verbs keep labels, trailing utilities fold '
      'into More', (tester) async {
    // 1200, not 1000, since #2172 added Pause after this frame to the run verbs.
    await pumpAt(tester, 1200);
    expect(find.widgetWithText(TextButton, 'New'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Run'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Abort'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Delete sequence'), findsNothing);
    expect(moreMenu(), findsOneWidget);

    await tester.tap(moreMenu());
    await tester.pumpAndSettle();
    expect(menuRow('Delete sequence'), findsOneWidget);
    expect(menuRow('Validate'), findsOneWidget);
    // Offline with nothing selected → Delete is disabled in the menu too.
    expect(rowEnabled(tester, 'Delete sequence'), isFalse);
    // Load fits inline at this width and never needs a server.
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Load'))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('phone: run verbs shrink to icons with tooltips, all utilities '
      'live in More, the status line yields', (tester) async {
    await pumpAt(tester, 400);
    expect(find.byTooltip('Run'), findsOneWidget);
    expect(find.byTooltip('Pause'), findsOneWidget);
    expect(find.byTooltip('Skip'), findsOneWidget);
    expect(find.byTooltip('Abort'), findsOneWidget);
    expect(find.text('Run'), findsNothing);
    expect(find.textContaining('Offline'), findsNothing);
    expect(moreMenu(), findsOneWidget);
    // Whatever fits stays inline (a lone New may); the rest — Delete above
    // all, the one the bug report was about — is in the menu.
    const all = [
      'New',
      'Load',
      'Import',
      'Save',
      'Export',
      'Validate',
      'Delete sequence',
    ];
    final inline = [
      for (final l in all)
        if (find.widgetWithText(TextButton, l).evaluate().isNotEmpty) l,
    ];
    expect(inline, isNot(contains('Delete sequence')));
    expect(inline.length, lessThan(3));

    await tester.tap(moreMenu());
    await tester.pumpAndSettle();
    for (final l in all.where((l) => !inline.contains(l))) {
      expect(menuRow(l), findsOneWidget, reason: l);
    }
  });

  testWidgets('selecting a folded row runs the action (Load opens its dialog)',
      (tester) async {
    // Without this, _MoreMenu.onSelected could be dropped and every other
    // test would still pass while the folded actions did nothing.
    await pumpAt(tester, 400);
    await tester.tap(moreMenu());
    await tester.pumpAndSettle();
    expect(find.text('Load sequence'), findsNothing);
    await tester.tap(menuRow('Load'));
    await tester.pumpAndSettle();
    expect(find.text('Load sequence'), findsOneWidget);
  });

  testWidgets('nothing overflows the row at any width', (tester) async {
    // 320 px is the documented floor (the smallest phone the client targets).
    // Below ~240 px the fixed More + divider + four icon buttons cluster
    // does overflow; a desktop window dragged that narrow is not a target.
    for (final w in [320.0, 360.0, 480.0, 640.0, 800.0, 1024.0, 1280.0]) {
      await pumpAt(tester, w);
      expect(tester.takeException(), isNull, reason: 'width $w');
    }
  });
}
