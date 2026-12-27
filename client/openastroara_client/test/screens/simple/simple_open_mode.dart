import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opens a Simple Mode screen the way a person does: the menu button, then its
/// tile. [mode] is the tile's name: preview, focus, polarAlign, guide, plan,
/// calibration or preflight, or a page: stats, album, monitor or best.
Future<void> openMode(
  WidgetTester tester,
  String mode, {
  bool warnIfMissed = true,
}) async {
  await tester.tap(
    find.byKey(const Key('companion-menu-button')),
    warnIfMissed: warnIfMissed,
  );
  await tester.pump();
  final tile = find.byKey(Key('companion-section-$mode'));
  await tester.ensureVisible(tile);
  await tester.pump();
  await tester.tap(tile, warnIfMissed: warnIfMissed);
  await tester.pump();
}
