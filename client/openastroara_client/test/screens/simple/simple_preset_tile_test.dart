import 'dart:ui' show SemanticsAction, Tristate;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPicker;
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/screens/simple/simple_preview_panel.dart';
import 'package:openastroara/theme/ara_colors.dart';

Future<List<int>> _pump(
  WidgetTester tester, {
  bool enabled = true,
  TargetPlatform? platform,
  int value = 10,
}) async {
  tester.view.physicalSize = const Size(800, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final picks = <int>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: platform ?? TargetPlatform.iOS),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SimplePresetTile<int>(
          key: const Key('tile'),
          label: 'Frames',
          value: value,
          options: const [5, 10, 20],
          format: (n) => '× $n',
          onSelected: enabled ? picks.add : null,
        ),
      ),
    ),
  );
  return picks;
}

/// The tile itself; the Key'd widget also holds the wheel under it.
final _tileHead = find.descendant(
  of: find.byKey(const Key('tile')),
  matching: find.byType(InkWell),
);

bool _popup(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator)).canPop();

void main() {
  testWidgets('the wheel opens in place and folding it sets the spun value', (
    tester,
  ) async {
    final picks = await _pump(tester);
    await tester.tap(_tileHead);
    await tester.pumpAndSettle();
    expect(_popup(tester), isFalse, reason: 'no modal popup route');
    tester
        .widget<CupertinoPicker>(find.byType(CupertinoPicker))
        .onSelectedItemChanged!(0);
    await tester.tap(_tileHead);
    await tester.pumpAndSettle();
    expect(picks, [5]);
    expect(find.byType(CupertinoPicker), findsNothing);
  });

  testWidgets('a tap on a row picks that value once and folds the wheel', (
    tester,
  ) async {
    final picks = await _pump(tester);
    await tester.tap(_tileHead);
    await tester.pumpAndSettle();
    await tester.tap(find.text('× 20'));
    await tester.pumpAndSettle();
    expect(picks, [20]);
    expect(find.byType(CupertinoPicker), findsNothing);
  });

  testWidgets("a row tap picks on Android's flat picker too", (tester) async {
    final picks = await _pump(tester, platform: TargetPlatform.android);
    await tester.tap(_tileHead);
    await tester.pumpAndSettle();
    await tester.tap(find.text('× 5'));
    await tester.pumpAndSettle();
    expect(picks, [5]);
    expect(find.byType(ListWheelScrollView), findsNothing);
  });

  testWidgets(
    'a spin alone sets nothing; the tile tap that folds it sets it once',
    (tester) async {
      final picks = await _pump(tester);
      await tester.tap(_tileHead);
      await tester.pumpAndSettle();
      final picker = tester.widget<CupertinoPicker>(
        find.byType(CupertinoPicker),
      );
      picker.onSelectedItemChanged!(2);
      picker.onSelectedItemChanged!(0);
      picker.onSelectedItemChanged!(2);
      await tester.pumpAndSettle();
      expect(picks, isEmpty, reason: 'browsing moves nothing');
      await tester.tap(_tileHead);
      await tester.pumpAndSettle();
      expect(picks, [20]);
      expect(find.byType(CupertinoPicker), findsNothing);
    },
  );

  testWidgets('a wheel folded without a spin sets nothing', (tester) async {
    final picks = await _pump(tester);
    await tester.tap(_tileHead);
    await tester.pumpAndSettle();
    await tester.tap(_tileHead);
    await tester.pumpAndSettle();
    expect(picks, isEmpty);
  });

  testWidgets('a fold without a spin keeps a value moved elsewhere', (
    tester,
  ) async {
    final picks = await _pump(tester);
    await tester.tap(_tileHead);
    await tester.pumpAndSettle();
    // Another client moves the gear while the wheel is open.
    final later = await _pump(tester, value: 20);
    await tester.pumpAndSettle();
    await tester.tap(_tileHead);
    await tester.pumpAndSettle();
    expect([...picks, ...later], isEmpty);
  });

  testWidgets('the wheel has no Done button', (tester) async {
    await _pump(tester);
    await tester.tap(_tileHead);
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoPicker), findsOneWidget);
    expect(find.text('Done'), findsNothing);
    expect(find.byType(TextButton), findsNothing);
  });

  testWidgets('the open iOS wheel is three rows tall, none cut at an edge', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(_tileHead);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(CupertinoPicker)).height, 132);
  });

  testWidgets(
    'the open Android wheel is three rows tall, none cut at an edge',
    (tester) async {
      await _pump(tester, platform: TargetPlatform.android);
      await tester.tap(_tileHead);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(ListWheelScrollView)).height, 132);
    },
  );

  testWidgets(
    "each phone its own picker: the iOS wheel, Android's flat number picker",
    (tester) async {
      final picks = await _pump(tester, platform: TargetPlatform.android);
      await tester.tap(_tileHead);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('simple-wheel-android')), findsOneWidget);
      expect(find.byType(CupertinoPicker), findsNothing);
      tester
          .widget<ListWheelScrollView>(find.byType(ListWheelScrollView))
          .onSelectedItemChanged!(2);
      await tester.tap(_tileHead);
      await tester.pumpAndSettle();
      expect(picks, [20]);
      await _pump(tester, platform: TargetPlatform.iOS);
      await tester.tap(_tileHead);
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoPicker), findsOneWidget);
      expect(find.byKey(const Key('simple-wheel-android')), findsNothing);
    },
  );

  testWidgets(
    "Android's wheel steps with a screen reader's swipe, as the iOS wheel does",
    (tester) async {
      final handle = tester.ensureSemantics();
      final picks = await _pump(tester, platform: TargetPlatform.android);
      await tester.tap(_tileHead);
      await tester.pumpAndSettle();
      final node = tester.getSemantics(
        find.byKey(const Key('simple-wheel-android')),
      );
      expect(node.value, '× 10');
      expect(node.increasedValue, '× 20');
      expect(node.decreasedValue, '× 5');
      expect(
        node.getSemanticsData().hasAction(SemanticsAction.increase),
        isTrue,
      );
      tester
          .widget<Semantics>(find.byKey(const Key('simple-wheel-android')))
          .properties
          .onIncrease!();
      await tester.pumpAndSettle();
      await tester.tap(_tileHead);
      await tester.pumpAndSettle();
      expect(picks, [20]);
      handle.dispose();
    },
  );

  testWidgets('a disabled tile greys out and tells screen readers', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, enabled: false);
    for (final words in ['Frames', '× 10']) {
      expect(
        tester.widget<Text>(find.text(words)).style?.color,
        AraColors.textDisabled,
        reason: words,
      );
    }
    final node = tester.getSemantics(find.byType(InkWell));
    expect(node.label, 'Frames');
    expect(node.value, '× 10');
    expect(node.flagsCollection.isEnabled, Tristate.isFalse);
    handle.dispose();
  });

  testWidgets('a tile disabled while open folds away and takes no pick', (
    tester,
  ) async {
    final picks = await _pump(tester);
    await tester.tap(_tileHead);
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoPicker), findsOneWidget);
    await _pump(tester, enabled: false);
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoPicker), findsNothing);
    expect(picks, isEmpty);
  });

  group('SimpleCountField', () {
    Future<List<int>> pumpCount(
      WidgetTester tester, {
      int value = 10,
    }) async {
      final sets = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: StatefulBuilder(
                  builder: (context, setState) => SimpleCountField(
                    id: 'n',
                    label: 'Frames',
                    value: value,
                    onChanged: (n) => setState(() {
                      value = n;
                      sets.add(n);
                    }),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      return sets;
    }

    testWidgets('a typed count is set as typed, any number, not only presets', (
      tester,
    ) async {
      final sets = await pumpCount(tester);
      await tester.enterText(find.byKey(const Key('n')), '47');
      await tester.pump();
      expect(sets.last, 47);
      expect(
        tester.widget<TextField>(find.byKey(const Key('n'))).keyboardType,
        TextInputType.number,
        reason: 'the phone\'s own number pad',
      );
    });

    testWidgets('a comma joins no digits of a count', (tester) async {
      final sets = await pumpCount(tester);
      await tester.enterText(find.byKey(const Key('n')), '1,5');
      await tester.pump();
      expect(sets, isEmpty);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('10'), findsOneWidget, reason: 'the last count is back');
    });

    testWidgets('a thousand typed with its comma, key by key, is a thousand', (
      tester,
    ) async {
      final sets = await pumpCount(tester);
      Future<void> type(String text) async {
        for (var i = 1; i <= text.length; i++) {
          await tester.enterText(
            find.byKey(const Key('n')),
            text.substring(0, i),
          );
          await tester.pump();
        }
      }

      await type('1,000');
      expect(sets.last, 1000);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('1000'), findsOneWidget);

      await type('9,999');
      expect(sets.last, 9999);
      await tester.enterText(find.byKey(const Key('n')), '9,9999');
      await tester.pump();
      expect(find.text('9,999'), findsOneWidget, reason: 'no fifth digit');
    });

    testWidgets('after typing a count, + steps from it and the field shows the new count', (
      tester,
    ) async {
      final sets = await pumpCount(tester);
      await tester.enterText(find.byKey(const Key('n')), '47');
      await tester.pump();
      // A touch on + leaves the phone's focus in the field.
      await tester.tap(find.byKey(const Key('n-up')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('n-up')));
      await tester.pump();
      expect(sets, [47, 48, 49]);
      expect(
        tester.widget<TextField>(find.byKey(const Key('n'))).controller!.text,
        '49',
      );
    });

    testWidgets('holding + repeats the step, and letting go stops it', (
      tester,
    ) async {
      final sets = await pumpCount(tester);
      final hold = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('n-up'))),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 10));
      // Frames come between the 90 ms steps, as on a phone.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(sets.length, greaterThan(2), reason: 'held, it repeats');
      expect(sets, List.generate(sets.length, (i) => 11 + i));
      await hold.up();
      await tester.pump();
      final held = sets.length;
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(sets.length, held, reason: 'let go, it stops');
    });

    testWidgets(
      'holding + then losing the touch (a call, a system swipe) stops it',
      (tester) async {
        final sets = await pumpCount(tester);
        final hold = await tester.startGesture(
          tester.getCenter(find.byKey(const Key('n-up'))),
        );
        await tester.pump(kLongPressTimeout + const Duration(milliseconds: 10));
        await tester.pump(const Duration(milliseconds: 200));
        await hold.cancel();
        await tester.pump();
        final held = sets.length;
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(sets.length, held, reason: 'a cancelled hold stops');
      },
    );

    testWidgets('holding + while the row goes from the panel stops it', (
      tester,
    ) async {
      var shown = true;
      var value = 10;
      late StateSetter change;
      final sets = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, setState) {
                  change = setState;
                  if (!shown) return const SizedBox();
                  return SizedBox(
                    width: 300,
                    child: SimpleCountField(
                      id: 'n',
                      label: 'Frames',
                      value: value,
                      onChanged: (n) => setState(() {
                        value = n;
                        sets.add(n);
                      }),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.startGesture(
        tester.getCenter(find.byKey(const Key('n-up'))),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 10));
      await tester.pump(const Duration(milliseconds: 200));
      change(() => shown = false);
      await tester.pump();
      expect(find.byKey(const Key('n-up')), findsNothing);
      final held = sets.length;
      expect(held, greaterThan(0), reason: 'precondition: it repeated');
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(sets.length, held, reason: 'no button, no repeat');
    });

    testWidgets('- and + step by one and stop at 1', (tester) async {
      final sets = await pumpCount(tester, value: 2);
      await tester.tap(find.byKey(const Key('n-up')));
      await tester.pump();
      expect(sets, [3]);
      await tester.tap(find.byKey(const Key('n-down')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('n-down')));
      await tester.pump();
      expect(sets, [3, 2, 1]);
      expect(
        tester.widget<IconButton>(find.byKey(const Key('n-down'))).onPressed,
        isNull,
        reason: 'nothing under 1',
      );
    });

    testWidgets(
      'an empty or 0 field puts the last count back when it is left',
      (tester) async {
        final sets = await pumpCount(tester, value: 12);
        await tester.enterText(find.byKey(const Key('n')), '0');
        await tester.pump();
        expect(sets, isEmpty);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(find.text('12'), findsOneWidget);
      },
    );
  });
}
