import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/widgets/status_indicator.dart';

void main() {
  testWidgets(
    'a long label in a tight slot ellipsizes instead of overflowing',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 160,
                child: StatusIndicator(
                  level: StatusLevel.error,
                  label: 'Diagnostics: 1 issue — critical',
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final text = tester.widget<Text>(
        find.text('Diagnostics: 1 issue — critical'),
      );
      expect(text.maxLines, 1);
      expect(text.overflow, TextOverflow.ellipsis);
      expect(
        tester.getSize(find.byType(StatusIndicator)).width,
        lessThanOrEqualTo(160),
      );
    },
  );

  testWidgets(
    'Night mode: a changing dot is a ring, the rest filled, so blue and green '
    'differ by shape where only brightness is left (user, 2026-11-04)',
    (tester) async {
      BoxDecoration dot(StatusLevel l) => tester
          .widget<Container>(find.descendant(
              of: find.byKey(ValueKey(l)), matching: find.byType(Container)))
          .decoration! as BoxDecoration;

      await tester.pumpWidget(MaterialApp(
        home: Row(children: [
          for (final l in StatusLevel.values) StatusDot.of(l, key: ValueKey(l)),
        ]),
      ));
      // Waiting for a device is one of them.
      const rings = [StatusLevel.changing, StatusLevel.waiting];
      for (final ring in rings.map(dot)) {
        expect(ring.color, isNull, reason: 'hollow');
        expect(ring.border, Border.all(color: AraColors.accentInfo, width: 2.5));
      }
      for (final l in StatusLevel.values.where((l) => !rings.contains(l))) {
        expect(dot(l).color, l.color,
            reason: '$l filled: the ring is the level\'s, not the colour\'s (info shares the blue)');
      }
    },
  );

  testWidgets(
    'a fault dot carries an exclamation mark and no other dot does, so red and green differ '
    'by shape for a colour-blind person',
    (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Row(children: [
          for (final l in StatusLevel.values) StatusDot.of(l, key: ValueKey(l)),
          const StatusDot(key: ValueKey('by colour'), color: AraColors.accentError),
        ]),
      ));
      Finder mark<T>(T of) => find.descendant(
          of: find.byKey(ValueKey<T>(of)), matching: find.byKey(StatusDot.faultMarkKey));
      for (final l in StatusLevel.values) {
        expect(mark(l), l == StatusLevel.error ? findsOneWidget : findsNothing, reason: '$l');
      }
      expect(mark('by colour'), findsOneWidget, reason: 'a dot that is given the fault red itself');
      expect(
        mark(StatusLevel.error),
        paints
          ..circle(color: AraColors.accentError, radius: 5) // the dot itself
          ..circle(color: AraColors.accentError, radius: 7)
          ..rrect(color: AraColors.bgPrimary)
          ..circle(color: AraColors.bgPrimary),
      );
    },
  );

  testWidgets('the exclamation mark takes no room: a device that fails moves nothing beside its dot', (tester) async {
    Future<Rect> word(StatusLevel l) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Align(alignment: Alignment.topLeft, child: StatusIndicator(level: l, label: 'Camera')),
        ),
      ));
      return tester.getRect(find.text('Camera'));
    }

    final before = await word(StatusLevel.connected);
    expect(await word(StatusLevel.error), before);
  });
}
