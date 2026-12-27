import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/simple/companion_portrait_shell.dart';
import 'package:openastroara/screens/simple/phone_sheet.dart';
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart' show tonightsBestProvider;
import 'package:openastroara/theme/ara_metrics.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// The bars, the menu and the routines' steps of Simple's one layout, on the
/// windows that had another one: a tablet either way up and a computer.

const _phoneUp = Size(390, 844);
const _phoneSide = Size(844, 390);
const _tabletUp = Size(820, 1180);
const _tabletSide = Size(1180, 820);
const _computer = Size(1470, 890);

String _at(Size s) => '${s.width.toInt()}x${s.height.toInt()}';
Finder _key(String key) => find.byKey(Key(key));

Future<ProviderContainer> _show(
  WidgetTester tester,
  Size size, {
  double text = 1,
  RigLink? link,
  bool aligner = false,
}) async {
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final shell = await showLook(
    tester,
    size.shortestSide < 500 ? Look.phone : Look.simple,
    FakeRig({
      '/api/v1/equipment/polaralign/status': {'state': 'idle'},
      '/api/v1/equipment/polaralign/frame.jpg': onePixel,
      if (aligner)
        '/api/v1/equipment/polaraligner': {
          'present': true,
          'carrier': 'switch',
          'name': 'Polar base',
          'drivable': true,
          'moving': false,
        },
    }),
    size: size,
    socket: (link ?? RigLink()).call,
  );
  // The shell draws the rig's earlier shot first.
  await settle(tester);
  return shell;
}

/// The bolts are being turned, far off on both axes.
Future<void> _turning(WidgetTester tester, RigLink link) async {
  await tapInPhoneMenu(tester, 'companion-section-polarAlign');
  link.send('polar_align.started', {
    'state': 'seeding',
    'stage': 'align',
    'camera': 'guide',
  });
  await settle(tester);
  link
    ..send('polar_align.frame_complete', {'frame_id': 'live-0', 'solved': true})
    ..send('polar_align.progress', {
      'iteration': 0,
      'total_error_arcmin': 129.2,
      'altitude_error_arcmin': 127.4,
      'azimuth_error_arcmin': 21.4,
      'total_sigma_arcmin': 1.3,
      'altitude_sigma_arcmin': 1.1,
      'azimuth_sigma_arcmin': 0.9,
      'live_samples': 3,
    });
  await settle(tester);
}

Future<void> _pumpAlone(
  WidgetTester tester,
  Widget child, {
  List<Object> overrides = const [],
  Size size = _phoneUp,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides.cast(),
      child: MaterialApp(
        home: Scaffold(body: Align(alignment: Alignment.topLeft, child: child)),
      ),
    ),
  );
  await tester.pump();
}

/// The words of the turn tile [id], and the letters' size, as painted but for
/// the text scale, of how far and of which way.
(List<String>, double, double) _turnTile(WidgetTester tester, String id) {
  final texts = find.descendant(
    of: _key('simple-polar-turn-$id'),
    matching: find.byType(RichText),
  );
  final said = <String>[];
  var number = 0.0;
  var words = 0.0;
  for (final e in texts.evaluate()) {
    final box = e.renderObject! as RenderParagraph;
    final text = box.text.toPlainText();
    // An icon is a letter too.
    if ((box.text as TextSpan).style?.fontFamily == 'MaterialIcons') continue;
    said.add(text);
    var font = 0.0;
    box.text.visitChildren((span) {
      font = span is TextSpan && span.text != null ? span.style!.fontSize! : 0;
      return font == 0;
    });
    font *= box.getTransformTo(null).getMaxScaleOnAxis();
    if (text.contains('′')) number = font;
    if (text.startsWith('Move') || text == 'Lower') words = font;
  }
  return (said, number, words);
}

void main() {
  setUpAll(prepareLooks);

  for (final size in [_phoneUp, _phoneSide, _tabletUp, _tabletSide]) {
    testWidgets('${_at(size)}: the bar holds a chip of two lines at every text size', (tester) async {
      for (final text in [1.0, 1.12, 1.25, 1.6, 2.0]) {
        final shell = await _show(tester, size, text: text);
        await tapInPhoneMenu(tester, 'companion-section-polarAlign');
        final chip = _key('simple-settings');
        await tester.ensureVisible(chip);
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'at $text');
        final words = find.descendant(of: chip, matching: find.textContaining('Loop'));
        expect(
          tester.renderObject<RenderParagraph>(
            find.descendant(of: words, matching: find.byType(RichText)),
          ).didExceedMaxLines,
          isFalse,
          reason: 'at $text',
        );
        final button = tester.getRect(chip);
        final line = tester.getRect(words);
        expect(button.top, lessThanOrEqualTo(line.top), reason: 'at $text');
        expect(button.bottom, greaterThanOrEqualTo(line.bottom), reason: 'at $text');
        expect(button.height, greaterThanOrEqualTo(56), reason: 'at $text');
        await closeLook(tester, shell);
      }
    });
  }

  for (final size in [_phoneUp, _phoneSide, _tabletUp, _computer]) {
    testWidgets('${_at(size)}: a screen reader can press every button of the bar, on a page too', (tester) async {
      final semantics = tester.ensureSemantics();
      final shell = await _show(tester, size);
      void pressable(Finder what, String name) {
        expect(what, findsWidgets, reason: name);
        for (var i = 0; i < what.evaluate().length; i++) {
          expect(
            tester.getSemantics(what.at(i)).getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
            reason: '$name $i',
          );
        }
      }

      pressable(find.byType(CompanionMenuButton), 'menu');
      pressable(find.byType(CompanionDeckButton), 'the deck');
      pressable(_key('simple-shutter'), 'shutter');
      pressable(
        find.descendant(of: find.byType(EmergencyStopButton), matching: find.byType(FilledButton)).hitTestable(),
        'STOP',
      );
      expect(tester.widget<CompanionDeckButton>(_key('simple-sky')).selected, isFalse);
      tester.semantics.tap(find.semantics.byLabel('Sky Map'));
      await settle(tester);
      expect(tester.widget<CompanionDeckButton>(_key('simple-sky')).selected, isTrue);

      for (final page in ['simple-library', 'companion-section-best']) {
        await tapInPhoneMenu(tester, page);
        await settle(tester);
        pressable(find.byType(CompanionMenuButton).hitTestable(), page);
        pressable(find.byType(CompanionDeckButton).hitTestable(), page);
        if (page.endsWith('best')) {
          pressable(_key('best-refresh'), page);
          final old = shell.read(tonightsBestProvider);
          tester.getSemantics(_key('best-refresh'));
          tester.semantics.tap(find.semantics.byLabel(RegExp('Refresh')));
          await tester.pump();
          expect(shell.read(tonightsBestProvider), isNot(same(old)));
        }
        if (size.width > size.height) continue;
        // Upright a page covers the deck.
        expect(_key('companion-deck').hitTestable(), findsNothing);
      }
      await closeLook(tester, shell);
      semantics.dispose();
    });
  }

  testWidgets('a bar button that is off says so to a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pumpAlone(
      tester,
      const CompanionDeckButton(icon: Icons.tune, label: 'Off', onTap: null, width: 60),
    );
    final said = tester.getSemantics(find.byType(CompanionDeckButton)).getSemanticsData();
    expect('${said.flagsCollection.isEnabled}', contains('isFalse'));
    expect(said.hasAction(SemanticsAction.tap), isFalse);
    semantics.dispose();
  });

  testWidgets('the menu marks the modes done tonight and the ones that run, for eye and ear', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pumpAlone(
      tester,
      CompanionMenu(
        current: SimpleModeScreen.preview,
        info: false,
        onSection: (_) {},
        onPage: (_) {},
        onInfo: () {},
      ),
      overrides: [
        doneTonightProvider.overrideWithValue({SimpleModeScreen.focus, SimpleModeScreen.polarAlign}),
        railRunningProvider.overrideWithValue({SimpleModeScreen.polarAlign, SimpleModeScreen.guide}),
      ],
    );
    for (final (mode, tick, dot, said) in [
      ('focus', 1, 0, 'Focus, done tonight'),
      // It runs again: that goes first.
      ('polarAlign', 0, 1, 'Polar align, running'),
      ('guide', 0, 1, 'Guider, running'),
      ('plan', 0, 0, 'Plan'),
    ]) {
      final tile = _key('companion-section-$mode');
      expect(find.descendant(of: tile, matching: _key('menu-tile-done')), findsNWidgets(tick), reason: mode);
      expect(find.descendant(of: tile, matching: _key('menu-tile-running')), findsNWidgets(dot), reason: mode);
      final node = tester.getSemantics(tile).getSemanticsData();
      expect(node.label, said);
      expect(node.hasAction(SemanticsAction.tap), isTrue, reason: mode);
    }
    semantics.dispose();
  });

  for (final size in [_phoneUp, _computer]) {
    testWidgets('${_at(size)}: while the rig guides, the menu says so on the Guider', (tester) async {
      final shell = await _show(tester, size);
      await openPhoneMenu(tester);
      expect(
        find.descendant(of: _key('companion-section-guide'), matching: _key('menu-tile-running')),
        findsOneWidget,
      );
      expect(find.descendant(of: _key('companion-section-plan'), matching: _key('menu-tile-running')), findsNothing);
      await closeLook(tester, shell);
    });
  }

  for (final (shape, size, width) in [
    ('upright', _phoneUp, 340.0),
    ('sideways', _phoneSide, 340.0),
    ('sideways without room for the names', _phoneSide, 100.0),
  ]) {
    testWidgets('$shape a screen reader hears where each step of a routine stands', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pumpAlone(
        tester,
        SizedBox(
          width: width,
          child: const PhoneSteps(
            steps: ['Plan', 'Focus', 'Polar align', 'Guide'],
            current: 2,
            skipped: {1},
          ),
        ),
        size: size,
      );
      for (final said in ['Plan, done', 'Focus, skipped', 'Polar align, current step', 'Guide, next']) {
        expect(find.bySemanticsLabel(said), findsOneWidget, reason: said);
      }
      // Nothing is said twice.
      expect(find.bySemanticsLabel('Polar align'), findsNothing);
      semantics.dispose();
    });
  }

  for (final (size, text) in [(_tabletSide, 1.0), (_computer, 1.0), (_tabletSide, 2.0)]) {
    testWidgets('${_at(size)} at $text: the tall bar keeps its buttons together in the middle', (tester) async {
      final shell = await _show(tester, size, text: text);
      void together(String where, Finder bar, List<Finder> group) {
        final all = tester.getRect(bar);
        final menu = tester.getRect(find.descendant(of: bar, matching: find.byType(CompanionMenuButton)));
        final stop = tester.getRect(find.byType(EmergencyStopButton).hitTestable());
        expect(menu.top - all.top, 8, reason: '$where: the menu is on top');
        expect(all.bottom - stop.bottom, closeTo(8, 1), reason: '$where: STOP is at the foot');
        final rects = [for (final g in group) tester.getRect(g)];
        for (var i = 1; i < rects.length; i++) {
          expect(rects[i].top - rects[i - 1].bottom, 24, reason: '$where: $i');
        }
        expect(
          rects.first.top - menu.bottom,
          closeTo(stop.top - 17 - rects.last.bottom, 1),
          reason: '$where: in the middle of what is left',
        );
      }

      together('the main screen', _key('companion-side-bar'), [
        _key('simple-sky'),
        _key('simple-shutter'),
        _key('simple-settings'),
      ]);
      await tapInPhoneMenu(tester, 'simple-library');
      final bar = find.byType(CompanionSideBarFrame).hitTestable();
      together('the library', bar, [
        for (final k in ['search', 'sessions', 'refresh']) _key('library-$k'),
      ]);
      await closeLook(tester, shell);
    });
  }

  testWidgets('a phone held sideways still shares the bar between its buttons', (tester) async {
    for (final size in [const Size(667, 375), _phoneSide, const Size(956, 440)]) {
      final shell = await _show(tester, size);
      final menu = tester.getRect(find.byType(CompanionMenuButton));
      final rects = [
        menu,
        for (final k in ['simple-sky', 'simple-shutter', 'simple-settings']) tester.getRect(_key(k)),
      ];
      final gaps = [for (var i = 1; i < 4; i++) rects[i].top - rects[i - 1].bottom];
      for (final gap in gaps) {
        expect(gap, closeTo(gaps.first, 0.1), reason: _at(size));
      }
      await closeLook(tester, shell);
    }
  });

  for (final size in [const Size(320, 700), const Size(375, 667), _phoneUp, _tabletUp]) {
    testWidgets('${_at(size)}: each bolt says how far on a line of its own, larger than the way', (tester) async {
      final link = RigLink();
      final shell = await _show(tester, size, link: link);
      await _turning(tester, link);
      expect(tester.takeException(), isNull);
      for (final (id, way, far, sigma) in [
        ('alt', 'Lower', '127.4′', ' ± 1.1′'),
        ('az', 'Move west', '21.4′', ' ± 0.9′'),
      ]) {
        final (said, number, words) = _turnTile(tester, id);
        expect(said, contains(way), reason: id);
        // The narrowest phone has no room for how sure it is.
        expect(said, contains(size.width < 340 ? far : '$far$sigma'), reason: id);
        expect(number, greaterThan(words * 1.4), reason: id);
        expect(number, greaterThan(20), reason: 'not shrunk: $id');
      }
      // The convention of the azimuth can be read.
      final axis = _key('simple-polar-turn-az-axis');
      expect(tester.getRect(axis).height, greaterThan(size.width < 340 ? 10 : 12));
      await closeLook(tester, shell);
    });
  }

  testWidgets('a screen reader hears a turn whole, also where the tile leaves out how sure it is', (tester) async {
    final semantics = tester.ensureSemantics();
    final link = RigLink();
    final shell = await _show(tester, const Size(320, 700), link: link);
    await _turning(tester, link);
    expect(
      tester.getSemantics(_key('simple-polar-turn-alt')).label,
      'Altitude: Lower 127.4′ ± 1.1′',
    );
    await closeLook(tester, shell);
    semantics.dispose();
  });

  /// Both numbers stand whole over the panel's Done button.
  void bothInView(WidgetTester tester, {required bool sideways}) {
    final done = tester.getRect(_key('simple-polar-done'));
    final close = tester.getRect(_key('phone-sheet-close'));
    for (final (id, far) in [('alt', '127.4′'), ('az', '21.4′')]) {
      final number = tester.getRect(
        find.descendant(
          of: _key('simple-polar-turn-$id'),
          matching: find.textContaining(far, findRichText: true),
        ).first,
      );
      expect(number.top, greaterThan(close.bottom), reason: id);
      expect(number.bottom, lessThanOrEqualTo(done.top), reason: id);
      expect(number.height, greaterThan(24), reason: 'read from beside the mount: $id');
      if (sideways) {
        expect(tester.getRect(_key('simple-polar-turn-$id')).bottom, lessThanOrEqualTo(done.top), reason: id);
      }
    }
  }

  for (final size in [const Size(667, 375), _phoneSide, _tabletSide, _computer]) {
    testWidgets('${_at(size)}: at large text both turns stand side by side in view', (tester) async {
      for (final text in [1.25, 1.6, 2.0]) {
        final link = RigLink();
        final shell = await _show(tester, size, text: text, link: link);
        await _turning(tester, link);
        expect(tester.takeException(), isNull);
        bothInView(tester, sideways: true);
        expect(
          tester.getRect(_key('simple-polar-turn-alt')).top,
          tester.getRect(_key('simple-polar-turn-az')).top,
          reason: 'at $text',
        );
        await closeLook(tester, shell);
      }
    });
  }

  for (final (size, text, tilesFirst) in [
    (_phoneUp, 1.25, true),
    (_phoneUp, 1.6, true),
    (const Size(430, 932), 1.25, false),
    (const Size(430, 932), 1.6, true),
    (_tabletUp, 1.6, false),
    (_tabletUp, 2.0, false),
  ]) {
    testWidgets('${_at(size)} at $text: both numbers to turn by are in view without a scroll', (tester) async {
      final link = RigLink();
      final shell = await _show(tester, size, text: text, link: link);
      await _turning(tester, link);
      expect(tester.takeException(), isNull);
      bothInView(tester, sideways: false);
      final eye = tester.getRect(_key('simple-polar-bullseye'));
      final alt = tester.getRect(_key('simple-polar-turn-alt'));
      final az = tester.getRect(_key('simple-polar-turn-az'));
      if (tilesFirst) {
        expect(eye.top, greaterThan(az.bottom));
      } else {
        // Room enough: beside each other, as at the usual text size.
        expect(eye.right, lessThan(alt.left));
      }
      for (final id in ['alt', 'az']) {
        final (_, number, _) = _turnTile(tester, id);
        // As large as the text asks for, not shrunk to fit.
        expect(
          number,
          anyOf(
            closeTo(AraFontSize.simpleReading, 0.1),
            closeTo(AraFontSize.simpleReadingLarge, 0.1),
          ),
          reason: id,
        );
      }
      // The frames' settings wait under them.
      expect(tester.getRect(_key('simple-polar-setup')).top, greaterThan(az.bottom));
      await closeLook(tester, shell);
    });
  }

  testWidgets('sideways at large text the Polar Aligner starts in view under both turns', (tester) async {
    for (final size in [_tabletSide, _computer]) {
      final link = RigLink();
      final shell = await _show(tester, size, text: 1.6, link: link, aligner: true);
      await _turning(tester, link);
      expect(tester.takeException(), isNull);
      bothInView(tester, sideways: true);
      final motors = tester.getRect(_key('polar-aligner-block'));
      expect(motors.top, greaterThan(tester.getRect(_key('simple-polar-turn-az')).bottom));
      expect(motors.top, lessThan(tester.getRect(_key('simple-polar-done')).top - 100));
      await closeLook(tester, shell);
    }
  });
}
