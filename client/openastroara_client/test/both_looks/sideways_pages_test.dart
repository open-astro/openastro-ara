import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart' show Way;
import 'package:openastroara/screens/simple/phone_page.dart';
import 'package:openastroara/screens/simple/simple_monitor_sideways.dart';
import 'package:openastroara/state/simple_monitor_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/state/wizard_state.dart';
import 'package:openastroara/widgets/album/album_card.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/library/frame_thumbnail.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'sideways_pages_rig.dart';
import 'way_in.dart';

/// The full pages of a phone held sideways: one low row of a header, the page's
/// parts beside each other, and nothing under the bar at the right.

const _sideways = Size(844, 390);

Finder _key(String key) => find.byKey(Key(key));

Rect _rect(WidgetTester tester, String key) => tester.getRect(_key(key));

/// The bar's left edge: STOP stands in it, 8 px in.
double _bar(WidgetTester tester) =>
    tester.getRect(find.byType(EmergencyStopButton).hitTestable().first).left - 8;

/// Opens [page] on a phone of [size] with a full night on the rig; [then] runs
/// before the phone is put away. [cut] takes what overflows on the page.
Future<void> _page(
  WidgetTester tester,
  String page,
  Future<void> Function() then, {
  Size size = _sideways,
  double text = 1,
  MonitorSnapshot? monitor,
  bool running = false,
  FakeRig? rig,
  List<String>? cut,
}) async {
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  if (cut != null) {
    final report = FlutterError.onError;
    addTearDown(() => FlutterError.onError = report);
    FlutterError.onError = (d) {
      // A failed expectation quotes the overflow: that one is the test's own.
      if (d.exception is TestFailure || !'${d.exception}'.contains('overflowed')) {
        return report?.call(d);
      }
      // The main screen under the page is not this file's.
      if (!'$d'.contains('simple_shell.dart')) cut.add('$d');
    };
  }
  final c = await showLook(
    tester,
    Look.phone,
    rig ?? fullNightRig(),
    size: size,
    overrides: [
      bestTonight,
      monitorProvider.overrideWith(() => FixedMonitor(monitor ?? monitorBusy())),
      if (running) imagingRun,
    ],
  );
  // The camera cutout of a phone this long.
  if (size.width > 700) {
    tester.view.padding = const FakeViewPadding(left: 47, right: 47, bottom: 21);
  }
  await settle(tester);
  await tapInPhoneMenu(
    tester,
    page == 'library' ? 'simple-library' : 'companion-section-$page',
  );
  await settle(tester);
  await then();
  await closeLook(tester, c);
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key));
  await settle(tester);
}

/// [keys] stand whole in the window, left of the bar.
void _inView(WidgetTester tester, List<String> keys) {
  final window = Offset.zero & tester.view.physicalSize;
  final bar = _bar(tester);
  for (final k in keys) {
    final r = _rect(tester, k);
    expect(r.top >= 0 && r.bottom <= window.bottom, isTrue, reason: '$k $r');
    expect(r.left >= 0 && r.right <= bar, isTrue, reason: '$k $r, bar $bar');
  }
}

void main() {
  setUpAll(prepareLooks);

  for (final page in ['best', 'monitor', 'library', 'album', 'stats']) {
    testWidgets('sideways the header of $page is one low row that ends at the bar', (
      tester,
    ) async {
      await _page(tester, page, () async {
        final header = tester.getRect(find.byType(PhonePageHeader));
        expect(header.bottom, lessThanOrEqualTo(PhonePageHeader.sidewaysHeight));
        expect(header.right, lessThanOrEqualTo(_bar(tester)));
        // Drawn smaller, a finger's size all the same.
        final back = tester.getSize(
          find.descendant(
            of: find.byType(PhonePageHeader),
            matching: find.byTooltip('Back'),
          ),
        );
        expect(back.width, greaterThanOrEqualTo(44));
        expect(back.height, greaterThanOrEqualTo(44));
        expect(stopInReach(), isTrue);
      });
    });
  }

  testWidgets("sideways a tap in Tonight's Best picks the target beside the list", (
    tester,
  ) async {
    await _page(tester, 'best', () async {
      expect(_key('best-why-M42'), findsOneWidget);
      await _tap(tester, 'best-row-M45');
      expect(_key('best-why-M42'), findsNothing);
      expect(_key('best-why-M45'), findsOneWidget);
      // Beside it, not over it, and no sheet.
      expect(find.byType(PhonePageSheet), findsNothing);
      expect(
        _rect(tester, 'best-why-M45').left,
        greaterThan(_rect(tester, 'best-row-M45').right),
      );
      expect(find.text('Image this').hitTestable(), findsOneWidget);
    });
  });

  testWidgets("sideways Tonight's Best says why under the picked target", (
    tester,
  ) async {
    await _page(tester, 'best', () async {
      expect(find.textContaining('High for 5 hours'), findsNothing);
      await _tap(tester, 'best-why-M42');
      expect(find.textContaining('High for 5 hours'), findsOneWidget);
      expect(find.text('Image this').hitTestable(), findsOneWidget);
    });
  });

  const parts = [
    'simple-monitor-now',
    'simple-monitor-night',
    'simple-monitor-fact-guiding',
    'simple-monitor-fact-hfr',
    'simple-monitor-fact-stars',
    'simple-monitor-fact-altitude',
    'simple-monitor-fact-camera',
    'simple-monitor-fact-flip',
    'simple-monitor-trace',
    'simple-monitor-conditions',
  ];
  for (final size in [_sideways, const Size(667, 375), const Size(800, 360)]) {
    testWidgets(
      'sideways Monitor shows all of a run without scrolling at '
      '${size.width.round()}x${size.height.round()}',
      (tester) async {
        await _page(tester, 'monitor', () async {
          _inView(tester, parts);
        }, size: size);
      },
    );
  }

  testWidgets('sideways Monitor offers Pause only while a plan takes frames', (
    tester,
  ) async {
    await _page(tester, 'monitor', () async {
      expect(_key('simple-monitor-pause').hitTestable(), findsOneWidget);
      expect(_key('simple-monitor-plan').hitTestable(), findsOneWidget);
    }, running: true);
    await _page(tester, 'monitor', () async {
      expect(_key('simple-monitor-pause'), findsNothing);
      expect(_key('simple-monitor-plan').hitTestable(), findsOneWidget);
    }, monitor: monitorIdle());
  });

  testWidgets('sideways Monitor pauses a plan while a target is on its way out of the queue', (tester) async {
    final rig = fullNightRig();
    await _page(tester, 'monitor', () async {
      final run = ProviderScope.containerOf(
        tester.element(_key('simple-monitor-pause')),
      ).read(simpleRunProvider.notifier);
      run.state = run.state.copyWith(removing: true);
      await tester.pump();
      await _tap(tester, 'simple-monitor-pause');
      expect(rig.told.where((path) => path.endsWith('/run/pause')), hasLength(1));
    }, running: true, rig: rig);
  });

  test('the altitude now is read off the curve, and is unknown by day', () {
    final busy = monitorBusy();
    // 21:14 is 2 h 14 min into nine dark hours: a quarter up the sine.
    expect(monitorAltitudeNow(busy), closeTo(36.9, 0.2));
    expect(monitorAltitudeNow(monitorIdle()), isNull);
    expect(
      monitorAltitudeNow(
        MonitorSnapshot(
          asOf: busy.night.darkEnd!.add(const Duration(minutes: 1)),
          verdict: busy.verdict,
          now: busy.now,
          flip: busy.flip,
          target: busy.target,
          safety: busy.safety,
          conditions: busy.conditions,
          lastFrame: busy.lastFrame,
          night: busy.night,
        ),
      ),
      isNull,
    );
  });

  testWidgets('sideways a night in the Library is one row until all of it is asked for', (
    tester,
  ) async {
    await _page(tester, 'library', () async {
      Iterable<double> tops() => tester
          .widgetList<FrameThumbnail>(find.byType(FrameThumbnail))
          .map((w) => tester.getTopLeft(find.byWidget(w)).dy);
      // Two nights in the window, a row each.
      final rows = tops().toSet();
      expect(_key('library-all-two').hitTestable(), findsOneWidget);
      expect(rows, hasLength(lessThanOrEqualTo(3)));
      final before = _rect(tester, 'library-all-two').top;

      await _tap(tester, 'library-all-one');
      expect(find.text('Fewer'), findsOneWidget);
      expect(tops().toSet().length, greaterThanOrEqualTo(3));
      await _tap(tester, 'library-all-one');
      expect(_rect(tester, 'library-all-two').top, before);
    });
  });

  testWidgets('sideways a frame opens with its facts beside the picture', (
    tester,
  ) async {
    await _page(tester, 'library', () async {
      await tester.tap(find.byType(FrameThumbnail).first);
      await settle(tester);
      final picture = tester.getRect(find.byType(InteractiveViewer));
      final facts = tester.getRect(find.text('Type: light'));
      expect(facts.left, greaterThanOrEqualTo(picture.right));
      expect(picture.height, greaterThan(300));
      expect(facts.right, lessThan(_bar(tester)));
    });
  });

  testWidgets('sideways the Sky Album has six cards across and every catalog in view', (
    tester,
  ) async {
    await _page(tester, 'album', () async {
      expect(
        find.descendant(
          of: find.byType(PhonePageHeader),
          matching: find.text('Gold 1 · Silver 2 · Bronze 2'),
        ),
        findsOneWidget,
      );
      await _tap(tester, 'album-catalogs');
      _inView(tester, [
        for (final b in ['messier', 'caldwell', 'rcw', 'ngc', 'ic', 'sharpless'])
          'album-catalog-$b',
      ]);
      // More than one catalog can be on, so the sheet stays.
      await _tap(tester, 'album-catalog-messier');
      await _tap(tester, 'album-catalogs');
      final grid = find.descendant(
        of: find.byType(SliverGrid),
        matching: find.byType(AlbumCard),
      );
      final top = tester.getTopLeft(grid.first).dy;
      expect(
        grid.evaluate().where(
          (e) => tester.getTopLeft(find.byWidget(e.widget)).dy == top,
        ),
        hasLength(6),
      );
    });
  });

  testWidgets('sideways Stats stands in two columns, and its long parts open in place', (
    tester,
  ) async {
    await _page(tester, 'stats', () async {
      _inView(tester, [
        'stats-totals',
        'stats-heat',
        'stats-totals-rest',
        'stats-guiding-night',
      ]);
      expect(
        _rect(tester, 'stats-guiding-night').left,
        greaterThan(_rect(tester, 'stats-totals').right),
      );
      expect(find.text('Last imaged'), findsOneWidget);

      expect(find.textContaining('RA correction'), findsNothing);
      await _tap(tester, 'stats-guiding-open');
      expect(find.textContaining('RA correction'), findsOneWidget);

      expect(find.text('Andromeda'), findsNothing);
      await _tap(tester, 'stats-best-all');
      expect(find.text('Andromeda'), findsOneWidget);

      expect(find.text('Longest streak'), findsNothing);
      await _tap(tester, 'stats-achievements');
      expect(find.text('Longest streak'), findsOneWidget);
    });
  });

  testWidgets("sideways the set-up's Back is clear of the cutout, and Next of the bar", (
    tester,
  ) async {
    const cutout = 59.0;
    final c = await showLook(
      tester,
      Look.phone,
      fullNightRig(),
      size: const Size(932, 430),
    );
    tester.view.padding = const FakeViewPadding(left: cutout, right: cutout);
    await settle(tester);
    expect(
      await follow(
        tester,
        Look.phone,
        const Way([
          'tip:Settings',
          '#simple-all-settings',
          'Run wizard again',
          'Open wizard',
        ], shows: 'Stage 1 — Welcome'),
      ),
      isNull,
    );
    c.read(wizardControllerProvider.notifier).jumpTo(3);
    await settle(tester);
    final back = tester.getRect(find.widgetWithText(TextButton, 'Back'));
    expect(back.left, greaterThanOrEqualTo(cutout));
    final next = tester.getRect(find.widgetWithText(FilledButton, 'Next'));
    expect(next.right, lessThanOrEqualTo(_bar(tester)));
    expect(next.bottom, lessThanOrEqualTo(430));
    expect(stopInReach(), isTrue);
    await closeLook(tester, c);
  });

  // Every page with its sheets, small and with large text: nothing overflows
  // and STOP stays. The main screen under a page is not this test's.
  const sheets = {
    'best': ['best-sort', 'best-filter', 'best-row-M45', 'best-why-M45'],
    'album': ['album-catalogs', 'album-show'],
    'library': ['library-search', 'library-sessions'],
    'stats': ['stats-guiding-open', 'stats-best-all', 'stats-achievements'],
    'monitor': <String>[],
  };
  // What only the sideways page has: without it a pass would prove nothing.
  final marks = {
    'best': _key('best-why-M42'),
    'album': find.textContaining('All · '),
    'library': _key('library-all-one'),
    'stats': _key('stats-heat'),
    'monitor': _key('simple-monitor-sideways'),
  };
  for (final (size, text) in [
    (const Size(667, 375), 1.0),
    (const Size(800, 360), 1.0),
    (const Size(956, 440), 1.0),
    (_sideways, 1.3),
    (_sideways, 2.0),
  ]) {
    for (final MapEntry(key: page, value: tools) in sheets.entries) {
      testWidgets(
        'sideways $page fits ${size.width.round()}x${size.height.round()} at '
        '${text}x text',
        (tester) async {
          final cut = <String>[];
          await _page(tester, page, () async {
            void check(String what) {
              expect(cut, isEmpty, reason: what);
              expect(stopInReach(), isTrue, reason: what);
            }

            expect(marks[page], findsOneWidget);
            check(page);
            for (final tool in tools) {
              await _tap(tester, tool);
              check(tool);
              if (find.byType(PhonePageSheet).evaluate().isNotEmpty) {
                await _tap(tester, tool);
              }
            }
          }, size: size, text: text, cut: cut);
        },
      );
    }
  }
}
