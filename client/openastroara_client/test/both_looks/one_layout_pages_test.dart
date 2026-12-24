import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart' show Way;
import 'package:openastroara/screens/simple/phone_page.dart';
import 'package:openastroara/state/simple_monitor_state.dart';
import 'package:openastroara/widgets/album/album_card.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/library/frame_thumbnail.dart';
import 'package:openastroara/widgets/settings/editable_field.dart';

import 'looks.dart';
import 'sideways_pages_rig.dart';
import 'way_in.dart';

/// The full pages of Simple Mode on a tablet and a computer: the phone's pages,
/// sensibly sized.

const _tall = Size(1024, 1366);
const _laptop = Size(1470, 890);
const _screen = Size(2560, 1440);

Finder _key(String key) => find.byKey(Key(key));

Rect _rect(WidgetTester tester, String key) => tester.getRect(_key(key));

/// Opens [page] in a window of [size] with a full night on the rig; [then] runs
/// before the window is put away. [cut] takes what overflows on the page.
Future<void> _page(
  WidgetTester tester,
  String page,
  Size size,
  Future<void> Function() then, {
  double text = 1,
  List<String>? cut,
  TargetPlatform? platform,
}) async {
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  if (cut != null) {
    final report = FlutterError.onError;
    addTearDown(() => FlutterError.onError = report);
    FlutterError.onError = (d) {
      if (d.exception is TestFailure || !'${d.exception}'.contains('overflowed')) {
        return report?.call(d);
      }
      // The main screen under the page is not this file's.
      if (!'$d'.contains('simple_shell.dart')) cut.add('$d');
    };
  }
  final c = await showLook(
    tester,
    size.shortestSide < 600 ? Look.phone : Look.simple,
    fullNightRig(),
    size: size,
    platform: platform,
    overrides: [
      bestTonight,
      monitorProvider.overrideWith(() => FixedMonitor(monitorBusy())),
    ],
  );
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

/// How much larger than laid out [what] is drawn.
double _zoom(WidgetTester tester, Finder what) =>
    tester.getRect(what).width / tester.getSize(what).width;

Finder _header() => find.byType(PhonePageHeader);

/// STOP of the page's bar.
Rect _stop(WidgetTester tester) =>
    tester.getRect(find.byType(EmergencyStopButton).hitTestable().first);

void main() {
  setUpAll(prepareLooks);

  testWidgets("in a tall window Monitor is the phone's one column, however wide", (
    tester,
  ) async {
    // At large text the column is as wide as the desktop's grid would need.
    for (final (text, wide) in [(1.0, 660), (2.0, 1024)]) {
      await _page(tester, 'monitor', _tall, () async {
        final column = _rect(tester, 'simple-monitor-column');
        expect(column.width, lessThanOrEqualTo(wide));
        expect(column.center.dx, 512);
        // Tiles under each other, Conditions under the target.
        expect(
          _rect(tester, 'simple-monitor-conditions').top,
          greaterThan(_rect(tester, 'simple-monitor-target').bottom),
        );
      }, text: text);
    }
  });

  testWidgets('in a tall window a page, its bar, sheet and menu stand in one column', (
    tester,
  ) async {
    await _page(tester, 'best', _tall, () async {
      // The bar's panel is 8 px around its buttons.
      final left = _rect(tester, 'companion-menu-button').left - 8;
      final right = _stop(tester).right + 8;
      expect(right - left, closeTo(640, 1));
      final rows = _rect(tester, 'best-rows');
      expect(rows.left, closeTo(left, 5));
      expect(rows.right, closeTo(right, 5));
      await _tap(tester, 'best-sort');
      final sheet = _rect(tester, 'phone-sheet');
      expect(sheet.left, closeTo(left, 1));
      expect(sheet.right, closeTo(right, 1));
      await _tap(tester, 'best-sort');
      await openPhoneMenu(tester);
      final menu = _rect(tester, 'companion-menu');
      expect(menu.left, closeTo(left, 2));
      expect(menu.right, closeTo(right, 2));
    });
  });

  testWidgets('in a tall window the pictures fill the width over the bar', (
    tester,
  ) async {
    await _page(tester, 'library', _tall, () async {
      final frames = find.byType(FrameThumbnail);
      expect(tester.getRect(frames.first).left, lessThan(30));
      final row = [
        for (final e in frames.evaluate())
          tester.getRect(find.byWidget(e.widget)),
      ].where((r) => r.top == tester.getRect(frames.first).top);
      expect(row.last.right, greaterThan(1000));
      // The search stands on the bar's column.
      await _tap(tester, 'library-search');
      expect(tester.getSize(find.byType(TextField)).width, 640);
    });
  });

  testWidgets('a tap beside the page puts its sheet away', (tester) async {
    await _page(tester, 'best', _tall, () async {
      await _tap(tester, 'best-sort');
      expect(find.byType(PhonePageSheet), findsOneWidget);
      await tester.tapAt(const Offset(40, 700));
      await settle(tester);
      expect(find.byType(PhonePageSheet), findsNothing);
      expect(_header(), findsOneWidget);
    });
  });

  for (final page in ['monitor', 'stats', 'best', 'library', 'album']) {
    testWidgets("in a large window $page is the phone's page drawn larger, its bar is not", (
      tester,
    ) async {
      await _page(tester, page, const Size(844, 390), () async {
        expect(_zoom(tester, _header()), 1);
      });
      await _page(tester, page, _laptop, () async {
        // One size for every page in one window.
        expect(_zoom(tester, _header()), closeTo(1.26, 0.01));
        expect(_stop(tester).size, const Size(60, 60));
        expect(_zoom(tester, find.byType(EmergencyStopButton).hitTestable().first), 1);
        // Down to the foot of the bar.
        if (page == 'monitor') {
          expect(
            _rect(tester, 'simple-monitor-night').bottom,
            closeTo(_laptop.height - 8, 1),
          );
        }
      });
      await _page(tester, page, _screen, () async {
        expect(_zoom(tester, _header()), closeTo(1.6, 0.001));
        final header = tester.getRect(_header());
        final room = _stop(tester).left - 17;
        if (page == 'library' || page == 'album') {
          // Pictures take all that the bar leaves.
          expect(header.width, closeTo(room, 40));
        } else {
          expect(header.width, lessThanOrEqualTo(1280 * 1.6));
          // In the middle of what the bar leaves.
          expect(header.center.dx, closeTo(room / 2, 8));
        }
        expect(_stop(tester).size, const Size(60, 60));
      });
    });
  }

  testWidgets('on the larger page a tap lands where it is seen, and a drag turns it', (
    tester,
  ) async {
    await _page(tester, 'best', _laptop, () async {
      expect(_key('best-why-M42'), findsOneWidget);
      await tester.tapAt(_rect(tester, 'best-row-M33').center);
      await settle(tester);
      expect(_key('best-why-M33'), findsOneWidget);
      await tester.tapAt(_rect(tester, 'best-why-M33').center);
      await settle(tester);
      expect(find.textContaining('High for 5 hours').hitTestable(), findsOneWidget);
    });
    await _page(tester, 'stats', const Size(1280, 700), () async {
      final heat = _rect(tester, 'stats-heat');
      await tester.dragFrom(heat.center, const Offset(0, -60));
      await settle(tester);
      expect(_rect(tester, 'stats-heat').top, lessThan(heat.top));
    });
  });

  testWidgets('large text is not made larger again', (tester) async {
    for (final page in ['monitor', 'stats']) {
      await _page(tester, page, _laptop, () async {
        expect(_zoom(tester, _header()), 1);
      }, text: 2);
    }
  });

  testWidgets('in a window as high as wide Monitor keeps its sideways page and its frame', (
    tester,
  ) async {
    await _page(tester, 'monitor', const Size(1000, 1000), () async {
      expect(_key('simple-monitor-sideways'), findsOneWidget);
      expect(tester.getSize(_header()).height, PhonePageHeader.sidewaysHeight);
      final all = _rect(tester, 'simple-monitor-sideways');
      expect(all.height, lessThanOrEqualTo(all.width * 0.8 + 1));
    });
  });

  for (final (size, text) in [
    (_screen, 1.0),
    (_laptop, 1.3),
    (const Size(1180, 820), 2.0),
    (_tall, 1.0),
    (_tall, 2.0),
  ]) {
    testWidgets(
      "Monitor's enlarged tile fits ${size.width.round()}x${size.height.round()} "
      'at ${text}x text',
      (tester) async {
        final cut = <String>[];
        await _page(tester, 'monitor', size, () async {
          await _tap(tester, 'simple-monitor-now');
          expect(_key('simple-monitor-enlarged'), findsOneWidget);
          expect(cut, isEmpty);
          expect(find.text('01:12'), findsOneWidget);
          final clock = tester.getRect(find.text('01:12'));
          expect(clock.right, lessThan(_stop(tester).right));
          // Up next stands beside the clock, in a column under it.
          final next = tester.getRect(find.text('Up next'));
          expect(
            size == _tall ? next.top > clock.bottom : next.left > clock.right,
            isTrue,
          );
          expect(stopInReach(), isTrue);
        }, text: text, cut: cut);
      },
    );
  }

  testWidgets('Stats opens its lists where the window has the height', (
    tester,
  ) async {
    await _page(tester, 'stats', _laptop, () async {
      expect(find.text('Andromeda'), findsOneWidget);
      expect(find.text('Longest streak'), findsOneWidget);
      // Folding them again is still a tap.
      await _tap(tester, 'stats-best-all');
      expect(find.text('Andromeda'), findsNothing);
      await _tap(tester, 'stats-achievements');
      expect(find.text('Longest streak'), findsNothing);
    });
  });

  testWidgets("the Library's and the Album's pictures grow with the window", (
    tester,
  ) async {
    Future<double> wide(String page, Type picture, Size size) async {
      late double width;
      await _page(tester, page, size, () async {
        final p = find.byType(picture).first;
        width = tester.getRect(p).width;
        // They keep their shape.
        if (picture == FrameThumbnail) {
          expect(
            width / tester.getRect(p).height,
            inInclusiveRange(1, 1.6),
          );
        }
      });
      return width;
    }

    for (final (page, picture) in [
      ('library', FrameThumbnail),
      ('album', AlbumCard),
    ]) {
      final phone = await wide(page, picture, const Size(844, 390));
      final laptop = await wide(page, picture, _laptop);
      final screen = await wide(page, picture, _screen);
      expect(laptop, greaterThan(phone * 1.15), reason: page);
      expect(screen, greaterThan(laptop * 1.1), reason: page);
      // Upright too.
      final held = await wide(page, picture, const Size(390, 844));
      final tablet = await wide(page, picture, _tall);
      expect(tablet, greaterThan(held * 1.15), reason: page);
    }
  });

  testWidgets('All settings keeps a field near its name in a large window of Simple', (
    tester,
  ) async {
    final field = find.widgetWithText(EditableNumberRow, 'Resume delay (min)');
    final c = await showLook(tester, Look.simple, fullNightRig(), size: _laptop);
    expect(
      await follow(
        tester,
        Look.simple,
        const Way([
          'tip:Settings',
          '#simple-all-settings',
          'When to stop',
        ], shows: 'Resume delay (min)'),
      ),
      isNull,
    );
    final row = tester.getRect(field);
    expect(row.width, inInclusiveRange(600, 760));
    // Beside the list, not in the middle of nowhere.
    expect(row.left, lessThan(320));
    await closeLook(tester, c);
  });

  testWidgets('beside a page the wheel, a finger and the trackpad scroll it', (
    tester,
  ) async {
    for (final page in ['stats', 'monitor']) {
      await _page(tester, page, const Size(1100, 1110), () async {
        final list = tester
            .stateList<ScrollableState>(
              find.descendant(
                of: find.byType(PhonePageFrame),
                matching: find.byType(Scrollable),
              ),
            )
            .map((s) => s.position)
            .firstWhere((p) => p.maxScrollExtent > 40);
        double at() => list.pixels;
        for (final x in [60.0, 1040.0]) {
          Future<void> back() async {
            await tester.dragFrom(Offset(x, 500), const Offset(0, 300));
            await settle(tester);
            expect(at(), 0, reason: '$page finger at $x');
          }

          final wheel = TestPointer(1, PointerDeviceKind.mouse);
          await tester.sendEventToBinding(wheel.hover(Offset(x, 500)));
          await tester.sendEventToBinding(wheel.scroll(const Offset(0, 40)));
          await settle(tester);
          expect(at(), 40, reason: '$page wheel at $x');
          await back();
          final pad = await tester.createGesture(
            kind: PointerDeviceKind.trackpad,
          );
          await pad.panZoomStart(Offset(x, 500));
          await pad.panZoomUpdate(Offset(x, 500), pan: const Offset(0, -30));
          await pad.panZoomUpdate(Offset(x, 500), pan: const Offset(0, -60));
          await pad.panZoomEnd();
          await settle(tester);
          expect(at(), greaterThan(0), reason: '$page trackpad at $x');
          await back();
        }
      }, text: 1.3);
    }
  });

  testWidgets('beside the fields of All settings the wheel scrolls them', (
    tester,
  ) async {
    final c = await showLook(tester, Look.simple, fullNightRig(), size: _laptop);
    expect(
      await follow(
        tester,
        Look.simple,
        const Way([
          'tip:Settings',
          '#simple-all-settings',
          'When to stop',
        ], shows: 'Resume delay (min)'),
      ),
      isNull,
    );
    final field = find.widgetWithText(EditableNumberRow, 'Resume delay (min)');
    final start = tester.getRect(field);
    final beside = Offset(start.right + 150, 500);
    final wheel = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(wheel.hover(beside));
    await tester.sendEventToBinding(wheel.scroll(const Offset(0, 40)));
    await settle(tester);
    expect(tester.getRect(field).top, start.top - 40);
    await closeLook(tester, c);
  });

  testWidgets("on a very wide screen a page's sheet stands beside the bar", (
    tester,
  ) async {
    await _page(tester, 'best', const Size(3440, 1440), () async {
      final rows = _rect(tester, 'best-rows');
      await _tap(tester, 'best-sort');
      final sheet = _rect(tester, 'phone-sheet');
      expect(sheet.right, closeTo(_stop(tester).left - 17, 4));
      // The page itself keeps its place in the middle.
      expect(_rect(tester, 'best-rows'), rows);
      expect(_header(), findsOneWidget);
      expect(tester.getRect(_header()).right, lessThan(sheet.right - 400));
      await tester.tapAt(const Offset(60, 700));
      await settle(tester);
      expect(find.byType(PhonePageSheet), findsNothing);
    });
  });

  testWidgets('a card of the larger Album turns from where it is drawn', (
    tester,
  ) async {
    await _page(tester, 'album', _screen, () async {
      final card = find.byType(AlbumCard).hitTestable().first;
      final from = tester.getRect(card);
      await tester.tapAt(from.center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      final turning = find.descendant(
        of: find.byWidgetPredicate((w) => w is Positioned && w.width != null),
        matching: find.byType(Transform),
      );
      expect(tester.getSize(turning.first).width, closeTo(from.width, 4));
      await settle(tester);
    });
  });

  testWidgets('a page keeps what is open when the tablet turns', (tester) async {
    await _page(tester, 'best', const Size(900, 880), () async {
      await _tap(tester, 'best-filter');
      expect(find.byType(PhonePageSheet), findsOneWidget);
      for (final size in const [Size(880, 900), Size(1470, 890), Size(900, 880)]) {
        tester.view.physicalSize = size;
        await settle(tester);
        expect(find.byType(PhonePageSheet), findsOneWidget, reason: '$size');
        expect(stopInReach(), isTrue);
      }
    }, platform: TargetPlatform.iOS);
  });

  // Every page with its sheets: nothing overflows and STOP stays.
  const sheets = {
    'best': ['best-sort', 'best-filter', 'best-row-M45'],
    'album': ['album-catalogs', 'album-show'],
    'library': ['library-search', 'library-sessions'],
    'stats': <String>[],
    'monitor': <String>[],
  };
  for (final (size, text) in [
    (const Size(1180, 820), 1.0),
    (_laptop, 1.3),
    (_laptop, 2.0),
    (_screen, 1.0),
    (_tall, 1.3),
    (_tall, 2.0),
  ]) {
    testWidgets(
      'every page fits ${size.width.round()}x${size.height.round()} at ${text}x text',
      (tester) async {
        for (final MapEntry(key: page, value: tools) in sheets.entries) {
          final cut = <String>[];
          await _page(tester, page, size, () async {
            void check(String what) {
              expect(cut, isEmpty, reason: what);
              expect(stopInReach(), isTrue, reason: what);
            }

            check(page);
            for (final tool in tools) {
              await _tap(tester, tool);
              check(tool);
              if (find.byType(PhonePageSheet).evaluate().isNotEmpty) {
                await tester.binding.handlePopRoute();
                await settle(tester);
              }
            }
          }, text: text, cut: cut);
        }
      },
    );
  }
}
