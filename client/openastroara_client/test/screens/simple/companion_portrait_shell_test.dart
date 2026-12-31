import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:material_ui/material_ui.dart';

import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/simple/simple_focus_panel.dart';
import 'package:openastroara/screens/simple/simple_shell.dart';
import 'package:openastroara/services/simple_mode_prefs_service.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/rig_setup_state.dart';
import 'package:openastroara/state/server_state.dart'
    show discoveredServersProvider, lastRigServiceProvider;
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/services/monitor_device_service.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/simple_monitor_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart'
    show clockProvider;
import 'package:openastroara/state/simple_preflight_state.dart';
import 'package:openastroara/state/imaging/capture_progress_state.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/screens/simple/simple_preview_panel.dart'
    show SimpleStatusPill, simpleInfoShownProvider;
import 'package:openastroara/screens/simple/simple_status_card.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';

import '../../helpers/fake_last_rig.dart';

class _Prefs extends SimpleModePrefsService {
  @override
  Future<bool> load() async => true;
  @override
  Future<void> save(bool enabled) async {}
}

/// Monitor's clock without its one-second timer, which would outlive the test.
class _Clock extends MonitorClock {
  @override
  DateTime build() => ref.watch(clockProvider)();
}

class _StartOnLive extends SelectedTabIndexNotifier {
  @override
  int build() => kLiveTabIndex;
}

/// A phone (or, with [phone] false, an iPad-sized desktop) of [size].
Future<ProviderContainer> _pump(
  WidgetTester tester,
  Size size, {
  bool phone = true,
  bool linkUp = true,
  Locale? locale,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      companionPlatformProvider.overrideWithValue(
        phone ? TargetPlatform.iOS : TargetPlatform.linux,
      ),
      simpleModePrefsProvider.overrideWithValue(_Prefs()),
      simpleModeFeaturePrefsProvider.overrideWithValue(_Prefs()),
      serverLinkUpProvider.overrideWithValue(linkUp),
      lastRigServiceProvider.overrideWithValue(FakeLastRig()),
      discoveredServersProvider.overrideWith(
        (ref) => const Stream<AraServer>.empty(),
      ),
      rigSetupHydratedProvider.overrideWith((ref) async => false),
      selectedTabIndexProvider.overrideWith(_StartOnLive.new),
      monitorClockProvider.overrideWith(_Clock.new),
      deviceBatteryProvider.overrideWith(
        (ref) => Stream.value((level: 64, charging: false)),
      ),
    ],
  );
  addTearDown(container.dispose);
  await container.read(simpleModeProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SimpleShell(planetarium: SizedBox(key: Key('sky'))),
      ),
    ),
  );
  await tester.pump();
  return container;
}

const _sections = [
  'preview',
  'focus',
  'polarAlign',
  'guide',
  'plan',
  'calibration',
];
const _portrait = Size(390, 844);
const _landscape = Size(844, 390);

/// Text from 1x to 2x, in English and Brazilian Portuguese.
const _textSizes = [
  (Locale('en'), 1.0),
  (Locale('en'), 1.5),
  (Locale('en'), 2.0),
  (Locale('pt', 'BR'), 1.0),
  (Locale('pt', 'BR'), 1.5),
  (Locale('pt', 'BR'), 2.0),
];

/// How far apart two targets are, side by side or a row apart: the gap along
/// the axis that parts them (negative where they overlap).
double _gap(Rect a, Rect b) => [
  b.left - a.right,
  a.left - b.right,
  b.top - a.bottom,
  a.top - b.bottom,
].reduce(math.max);

// The test font draws every glyph as a square, far wider than a real face,
// so fit is measured with the Roboto the Flutter SDK ships.
final _fonts =
    '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';

Future<void> _loadFonts() async {
  ByteData bytes(String f) => ByteData.view(
    Uint8List.fromList(File('$_fonts/$f').readAsBytesSync()).buffer,
  );
  final roboto = FontLoader('Roboto');
  for (final f in [
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
  ]) {
    roboto.addFont(Future.value(bytes(f)));
  }
  await roboto.load();
  await (FontLoader(
    'MaterialIcons',
  )..addFont(Future.value(bytes('MaterialIcons-Regular.otf')))).load();
}

void main() {
  final hasFonts = File('$_fonts/Roboto-Regular.ttf').existsSync();
  setUpAll(() async {
    if (hasFonts) await _loadFonts();
  });
  Finder section(String name) => find.byKey(Key('companion-section-$name'));
  final stop = find.byType(EmergencyStopButton);

  final menuButton = find.byKey(const Key('companion-menu-button'));
  final menu = find.byKey(const Key('companion-menu'));

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(menuButton);
    await tester.pump();
    expect(menu, findsOneWidget);
  }

  /// Opens the menu and taps the tile, scrolled to where large text needs it.
  Future<void> tapSection(WidgetTester tester, String name) async {
    await openMenu(tester);
    await tester.ensureVisible(section(name));
    await tester.pump();
    await tester.tap(section(name));
    await tester.pump();
  }

  /// STOP is on screen, at least 44 px each way, and a held press starts its hold.
  Future<void> expectHoldable(WidgetTester tester, String why) async {
    expect(stop, findsOneWidget, reason: why);
    final rect = tester.getRect(stop);
    expect(rect.width, greaterThanOrEqualTo(60), reason: why);
    expect(rect.height, greaterThanOrEqualTo(60), reason: why);
    final screen = tester.view.physicalSize;
    expect(
      rect.left >= 0 &&
          rect.top >= 0 &&
          rect.right <= screen.width &&
          rect.bottom <= screen.height,
      isTrue,
      reason: '$why: STOP is on the screen',
    );
    final g = await tester.startGesture(rect.center);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('HOLD'), findsOneWidget, reason: '$why: the hold started');
    await g.up();
    await tester.pump();
  }

  testWidgets('on a phone held upright (390x844) both rails fold into one deck: the menu, Sky Map, '
      'the shutter, the chip and STOP', (tester) async {
    await _pump(tester, _portrait);
    expect(find.byKey(const Key('companion-deck')), findsOneWidget);
    expect(
      find.byKey(const Key('simple-mode')),
      findsNothing,
      reason: 'the right rail is gone',
    );
    expect(
      find.byKey(const Key('simple-stats')),
      findsNothing,
      reason: 'the left rail is gone',
    );
    for (final k in [
      'companion-menu-button',
      'simple-sky',
      'simple-shutter',
      'simple-settings',
    ]) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    expect(menu, findsNothing, reason: 'the menu starts closed');
    expect(
      tester.getBottomRight(find.byKey(const Key('companion-deck'))).dy,
      lessThanOrEqualTo(844),
    );
  });

  testWidgets('the menu shows every mode, every page and Info at once, over the deck', (
    tester,
  ) async {
    await _pump(tester, _portrait);
    await openMenu(tester);
    final words = tester.widgetList<Text>(
      find.descendant(of: menu, matching: find.byType(Text)),
    );
    expect(words.map((t) => t.data), [
      'Modes',
      'Preview',
      'Focus',
      'Polar align',
      'Guider',
      'Plan',
      'Calibration',
      'Preflight',
      'Pages',
      'Library',
      'Stats',
      'Sky Album',
      'Monitor',
      'Best',
      'Info',
    ]);
    for (final t in words.skip(1)) {
      if (t.data == 'Pages') continue;
      expect(
        find.descendant(of: menu, matching: find.text(t.data!)).hitTestable(),
        findsOneWidget,
        reason: '${t.data} needs no scrolling',
      );
    }
    expect(
      tester.getRect(menu).bottom,
      lessThanOrEqualTo(
        tester.getRect(find.byKey(const Key('companion-deck'))).top,
      ),
    );
    await expectHoldable(tester, 'with the menu open');
  });

  testWidgets(
    'the menu button names the mode that shows, and a tap on another one shows it',
    (tester) async {
      final c = await _pump(tester, _portrait);
      Finder named(String word) =>
          find.descendant(of: menuButton, matching: find.text(word));
      expect(c.read(simpleShowingProvider), SimpleModeScreen.preview);
      expect(named('Preview'), findsOneWidget);
      await tapSection(tester, 'focus');
      expect(c.read(simpleShowingProvider), SimpleModeScreen.focus);
      expect(menu, findsNothing, reason: 'the pick closes the menu');
      expect(named('Focus'), findsOneWidget);
      await openMenu(tester);
      Color? fill(String name) => tester
          .widget<Material>(
            find
                .descendant(of: section(name), matching: find.byType(Material))
                .first,
          )
          .color;
      expect(
        fill('focus'),
        AraColors.selectionBg,
        reason: 'the current mode is lit',
      );
      expect(fill('preview'), AraColors.tileFill);
      expect(
        tester.getSemantics(section('focus')),
        isSemantics(isSelected: true),
      );
    },
  );

  testWidgets('the menu closes by its button, by a tap beside it, and by a pick of the mode that shows', (
    tester,
  ) async {
    final c = await _pump(tester, _portrait);
    await openMenu(tester);
    await tester.tap(menuButton);
    await tester.pump();
    expect(menu, findsNothing, reason: 'the button again');
    await openMenu(tester);
    await tester.tapAt(const Offset(195, 200));
    await tester.pump();
    expect(menu, findsNothing, reason: 'a tap beside it');
    await tapSection(tester, 'preview');
    expect(menu, findsNothing, reason: 'the mode that shows');
    expect(c.read(simpleShowingProvider), SimpleModeScreen.preview);
  });

  testWidgets('Sky Map closes the menu, so the sky it shows is in view', (
    tester,
  ) async {
    await _pump(tester, _portrait);
    await openMenu(tester);
    await tester.tap(find.byKey(const Key('simple-sky')));
    await tester.pump();
    expect(menu, findsNothing);
    expect(
      tester.getSemantics(find.byKey(const Key('simple-sky'))),
      isSemantics(isSelected: true),
    );
  });

  testWidgets("the menu's Info switches the picture's details on, lit, and off", (
    tester,
  ) async {
    final c = await _pump(tester, _portrait);
    for (final on in [true, false]) {
      await openMenu(tester);
      await tester.tap(find.byKey(const Key('simple-info')));
      await tester.pump();
      expect(menu, findsNothing);
      expect(c.read(simpleInfoShownProvider), on);
      await openMenu(tester);
      expect(
        tester.getSemantics(find.byKey(const Key('simple-info'))),
        isSemantics(isSelected: on),
      );
      await tester.tap(menuButton);
      await tester.pump();
    }
  });

  testWidgets('Preflight is lit while it runs, not its step', (tester) async {
    final c = await _pump(tester, _portrait);
    c.read(simplePreflightProvider.notifier).start();
    await tester.pump();
    await tester.pump();
    expect(
      find.descendant(of: menuButton, matching: find.text('Preflight')),
      findsOneWidget,
    );
    await openMenu(tester);
    expect(
      tester.getSemantics(section('preflight')),
      isSemantics(isSelected: true),
    );
    expect(
      tester.getSemantics(section('plan')),
      isSemantics(isSelected: false),
    );
  });

  for (final size in [_portrait, const Size(360, 640)]) {
    for (final name in _sections) {
      testWidgets(
        'at $size STOP stays visible and holdable on $name, closed and with its panel open',
        (tester) async {
          await _pump(tester, size);
          await tapSection(tester, name);
          await expectHoldable(tester, name);
          await tester.tap(find.byKey(const Key('simple-settings')));
          await tester.pump();
          await expectHoldable(tester, '$name with its panel open');
        },
      );
    }
  }

  testWidgets("the menu's Monitor opens the page, whose STOP is a 60 px square", (
    tester,
  ) async {
    await _pump(tester, _portrait);
    await tapSection(tester, 'monitor');
    await tester.pump(const Duration(milliseconds: 500));
    // No overflow: the tiles lie in one column on a phone, and the verdict
    // shows whole.
    expect(find.byKey(const Key('simple-monitor')), findsOneWidget);
    expect(find.byKey(const Key('simple-monitor-column')), findsOneWidget);
    final verdict = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byKey(const Key('simple-monitor-verdict')),
        matching: find.byType(RichText),
      ),
    );
    expect(verdict.didExceedMaxLines, isFalse, reason: 'the verdict is cut');
    final size = tester.getSize(find.byType(EmergencyStopButton));
    expect(
      size.width,
      lessThanOrEqualTo(64),
      reason: 'a phone\'s Stop is 60 px, not the iPad\'s 108 pt',
    );
    expect(size.width, greaterThanOrEqualTo(60));
  });

  for (final size in [_portrait, const Size(360, 780)]) {
    for (final (locale, scale) in _textSizes) {
      testWidgets(
        'opened from the menu at $size in $locale at text ${scale}x, Monitor gives the verdict a line of its own and fits the Stop label',
        skip: !hasFonts,
        (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await _pump(tester, size, locale: locale);
          await tapSection(tester, 'monitor');
          await tester.pump(const Duration(milliseconds: 500));
          // No takeException(): an overflow anywhere fails the case.
          expect(find.byKey(const Key('simple-monitor')), findsOneWidget);
          final verdict = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.byKey(const Key('simple-monitor-verdict')),
              matching: find.byType(RichText),
            ),
          );
          expect(
            verdict.didExceedMaxLines,
            isFalse,
            reason: 'the verdict is cut',
          );
          expect(
            verdict.size.width,
            greaterThanOrEqualTo(size.width / 2),
            reason: 'the verdict is squeezed beside the clock',
          );
          final button = tester.getRect(
            find.descendant(of: stop, matching: find.byType(FilledButton)),
          );
          final label = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.descendant(
                of: stop,
                matching: find.text(
                  lookupAppLocalizations(locale).estopCompactStop,
                ),
              ),
              matching: find.byType(RichText),
            ),
          );
          final drawn = MatrixUtils.transformRect(
            label.getTransformTo(null),
            Offset.zero & label.size,
          );
          expect(
            label.didExceedMaxLines,
            isFalse,
            reason: 'the Stop label is cut',
          );
          expect(
            drawn.left >= button.left &&
                drawn.top >= button.top &&
                drawn.right <= button.right &&
                drawn.bottom <= button.bottom,
            isTrue,
            reason: 'the Stop label $drawn lies inside its button $button',
          );
          // The bar has the only STOP, under the page and never over it.
          expect(stop, findsOneWidget);
          expect(
            tester.getRect(find.byKey(const Key('simple-monitor-column'))).bottom,
            lessThanOrEqualTo(tester.getRect(stop).top),
            reason: 'the column ends over the bar',
          );
        },
      );
    }
  }

  testWidgets(
    'an open panel stays above the deck, so the deck and STOP stay clear of it',
    (tester) async {
      await _pump(tester, _portrait);
      await tapSection(tester, 'focus');
      final deck = tester.getRect(find.byKey(const Key('companion-deck')));
      final panel = find.byType(SimpleFocusPanel);
      expect(panel, findsOneWidget, reason: 'the section opens its panel');
      expect(
        tester.getRect(panel).bottom,
        lessThanOrEqualTo(deck.top),
        reason: 'the panel stops above the deck',
      );
      expect(tester.getRect(panel).width, greaterThan(250));
    },
  );

  for (final name in _sections) {
    testWidgets(
      'on $name every panel keeps both edges on the screen, closed and with its panel open',
      (tester) async {
        await _pump(tester, _portrait);
        await tapSection(tester, name);
        Future<void> onScreen(String why) async {
          await tester.pump(const Duration(milliseconds: 500));
          expect(tester.takeException(), isNull, reason: why);
          for (final box
              in find
                  .byType(SimplePanel)
                  .evaluate()
                  .map((e) => e.renderObject! as RenderBox)) {
            final r = box.localToGlobal(Offset.zero) & box.size;
            expect(r.left, greaterThanOrEqualTo(0), reason: '$why: $r');
            expect(r.right, lessThanOrEqualTo(390), reason: '$why: $r');
          }
        }

        await onScreen(name);
        await tester.tap(find.byKey(const Key('simple-settings')));
        await onScreen('$name after the chip');
      },
    );
  }

  testWidgets(
    'on a phone upright an open panel hides the shutter hint rather than cut through it',
    (tester) async {
      await _pump(tester, _portrait);
      final hint = find.byKey(const Key('simple-shutter-hint'));
      expect(hint, findsOneWidget, reason: 'nothing open: the hint shows');
      expect(find.text('Tap the shutter to take a frame'), findsOneWidget);
      // P.A.'s short panel opens across the middle of the screen.
      await tapSection(tester, 'polarAlign');
      await tester.pump(const Duration(milliseconds: 500));
      expect(hint, findsNothing, reason: 'the hint shows half under the panel');
      await tester.tap(find.byKey(const Key('simple-settings')));
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        hint,
        findsOneWidget,
        reason: 'the panel closed: the hint is back',
      );
      expect(
        find.text('Tap the shutter to start Polar align'),
        findsOneWidget,
        reason: 'the shutter takes no frame here',
      );
    },
  );

  for (final (size, locale, scale) in [
    for (final size in [const Size(360, 780), const Size(375, 667), _portrait])
      for (final locale in [const Locale('en'), const Locale('pt', 'BR')])
        for (final scale in [1.0, 1.5, 2.0]) (size, locale, scale),
  ]) {
    testWidgets(
      'on a phone upright at $size in $locale at text ${scale}x the shutter hint sits whole between the strip and the deck',
      skip: !hasFonts,
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _pump(tester, size, locale: locale);
        final hint = find.text(lookupAppLocalizations(locale).shellTapShutter);
        expect(hint, findsOneWidget, reason: 'no frame yet: the hint shows');
        final rect = tester.getRect(hint);
        // The strip's and the deck's frosted panels, as drawn.
        Rect panel(String key) => tester.getRect(
          find
              .ancestor(
                of: find.byKey(Key(key)),
                matching: find.byType(SimplePanel),
              )
              .first,
        );
        final strip = panel('simple-ara-mark');
        final deck = panel('companion-deck');
        expect(
          rect.top,
          greaterThanOrEqualTo(strip.bottom),
          reason: 'the hint runs under the strip: $rect, $strip',
        );
        expect(
          rect.bottom,
          lessThanOrEqualTo(deck.top),
          reason: 'the hint runs under the deck: $rect, $deck',
        );
        // Whole and at its size: not clipped to the room, not shrunk into it.
        final p = tester.renderObject<RenderParagraph>(hint);
        expect(
          p.size.height,
          greaterThanOrEqualTo(p.getMinIntrinsicHeight(p.size.width)),
          reason: 'the hint is cut short',
        );
        expect(
          MatrixUtils.transformRect(
            p.getTransformTo(null),
            Offset.zero & p.size,
          ).height,
          greaterThanOrEqualTo(p.textScaler.scale(p.text.style!.fontSize!)),
          reason: 'the hint is shrunk',
        );
      },
    );
  }

  testWidgets(
    'before any rig has been connected STOP is drawn disabled in its place and starts no hold',
    (tester) async {
      await _pump(tester, _portrait, linkUp: false);
      expect(stop, findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.descendant(of: stop, matching: find.byType(FilledButton)),
            )
            .onPressed,
        isNull,
      );
      // Still reads as STOP: the word is drawn, in a colour of its own.
      final word = find.descendant(of: stop, matching: find.text('STOP'));
      expect(word, findsOneWidget);
      final ink = tester
          .renderObject<RenderParagraph>(
            find.descendant(of: word, matching: find.byType(RichText)),
          )
          .text
          .style!
          .color!;
      final fill = tester
          .widget<Material>(
            find.descendant(
              of: find.descendant(
                of: stop,
                matching: find.byType(FilledButton),
              ),
              matching: find.byType(Material),
            ),
          )
          .color!;
      expect(ink.a, greaterThan(0.5), reason: 'the word is not see-through');
      expect(ink, isNot(fill), reason: 'the word differs from the fill');
      final g = await tester.startGesture(tester.getCenter(stop));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('HOLD'), findsNothing);
      await g.up();
      await tester.pump();
    },
  );

  // 360 and 375 px: the narrowest phones, where the button row is tightest.
  for (final (size, locale, scale) in [
    for (final size in [const Size(360, 780), const Size(375, 667), _portrait])
      for (final locale in [const Locale('en'), const Locale('pt', 'BR')])
        for (final scale in [1.0, 1.25, 1.5, 1.75, 2.0]) (size, locale, scale),
  ]) {
    testWidgets(
      'on a phone upright at $size in $locale at text ${scale}x no label of the deck or its menu is cut and every target is 44 px',
      skip: !hasFonts,
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _pump(tester, size, locale: locale);
        expect(tester.takeException(), isNull);
        final deck = find.byKey(const Key('companion-deck'));
        await openMenu(tester);
        for (final p in [
          for (final part in [deck, stop, menu])
            ...tester.renderObjectList<RenderParagraph>(
              find.descendant(of: part, matching: find.byType(RichText)),
            ),
        ]) {
          // One word is never broken over two lines.
          expect(
            p.size.width,
            greaterThanOrEqualTo(
              p.getMinIntrinsicWidth(double.infinity) - precisionErrorTolerance,
            ),
            reason: '"${p.text.toPlainText()}" is broken inside a word',
          );
          expect(
            p.didExceedMaxLines,
            isFalse,
            reason: '"${p.text.toPlainText()}" is cut off',
          );
          // Drawn at its size: no label is shrunk to fit its button.
          final drawn = MatrixUtils.transformRect(
            p.getTransformTo(null),
            Offset.zero & p.size,
          );
          expect(
            drawn.height,
            greaterThanOrEqualTo(p.textScaler.scale(p.text.style!.fontSize!)),
            reason: '"${p.text.toPlainText()}" is shrunk',
          );
        }
        for (final k in [
          'companion-menu-button',
          'simple-sky',
          'simple-info',
          'simple-library',
          'simple-settings',
          'companion-section-preview',
          'companion-section-monitor',
          'companion-section-best',
        ]) {
          final r = tester.getRect(find.byKey(Key(k)));
          expect(r.height, greaterThanOrEqualTo(44), reason: '$k height');
          expect(r.width, greaterThanOrEqualTo(44), reason: '$k width');
        }
        expect(
          tester.getRect(stop).right,
          lessThanOrEqualTo(size.width),
          reason: 'STOP is on the screen',
        );
        expect(tester.getRect(deck).bottom, lessThanOrEqualTo(size.height));
      },
    );
  }

  for (final size in [
    const Size(360, 780),
    const Size(375, 667),
    _portrait,
    const Size(412, 915),
    const Size(430, 932),
  ]) {
    for (final locale in [const Locale('en'), const Locale('pt', 'BR')]) {
      testWidgets(
        'at $size in $locale the deck is one row high with the shutter in its centre',
        (tester) async {
          await _pump(tester, size, locale: locale);
          Rect at(String key) => tester.getRect(find.byKey(Key(key)));
          final row = [
            at('companion-menu-button'),
            at('simple-sky'),
            at('simple-shutter'),
            at('simple-settings'),
            tester.getRect(stop),
          ];
          for (final r in row) {
            expect(r.center.dy, moreOrLessEquals(row.first.center.dy));
          }
          final deck = tester.getRect(
            find
                .ancestor(
                  of: find.byKey(const Key('companion-deck')),
                  matching: find.byType(SimplePanel),
                )
                .first,
          );
          expect(deck.height, lessThanOrEqualTo(76));
          expect(row[2].center.dx, moreOrLessEquals(size.width / 2));
        },
      );
    }
  }

  for (final size in [
    _portrait,
    const Size(360, 780),
    const Size(375, 667),
    const Size(412, 915),
    const Size(430, 932),
  ]) {
    for (final locale in [const Locale('en'), const Locale('pt', 'BR')]) {
      testWidgets(
        'at $size in $locale the deck keeps 8 px between the menu, Sky Map, the shutter, the chip and STOP',
        (tester) async {
          await _pump(tester, size, locale: locale);
          Rect at(String key) => tester.getRect(find.byKey(Key(key)));
          for (final (what, a, b) in [
            (
              'the menu to Sky Map',
              at('companion-menu-button'),
              at('simple-sky'),
            ),
            ('Sky Map to the shutter', at('simple-sky'), at('simple-shutter')),
            (
              'the shutter to the chip',
              at('simple-shutter'),
              at('simple-settings'),
            ),
            ('the chip to STOP', at('simple-settings'), tester.getRect(stop)),
          ]) {
            // A share of the split row need not be a whole pixel.
            expect(
              _gap(a, b),
              greaterThanOrEqualTo(8 - precisionErrorTolerance),
              reason: '$what: $a, $b',
            );
          }
        },
      );
    }
  }

  testWidgets(
    'a phone held upright keeps its deck STOP and its shutter also holds for Emergency Stop (two paths until S5, #1911)',
    (tester) async {
      await _pump(tester, _portrait);
      expect(stop, findsOneWidget, reason: 'the deck STOP stays');
      expect(find.byKey(const Key('simple-rail-stop')), findsNothing);
      final no = lookupAppLocalizations(const Locale('en')).estopNoServer;
      final g = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('simple-shutter'))),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('HOLD'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1400));
      await tester.pump();
      expect(
        find.text(no),
        findsOneWidget,
        reason: 'the shutter hold is a stop',
      );
      await g.up();
      await tester.pump(const Duration(seconds: 15));
    },
  );

  testWidgets(
    'a phone on its side (844x390) has one bar down the right with STOP at its foot, no deck',
    (tester) async {
      await _pump(tester, _landscape);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('companion-deck')), findsNothing);
      for (final key in ['companion-menu-button', 'simple-sky', 'simple-shutter', 'simple-settings']) {
        final at = tester.getRect(find.byKey(Key(key)));
        expect(at.left, greaterThan(744), reason: key);
        expect(at.bottom, lessThanOrEqualTo(tester.getRect(stop).top), reason: key);
      }
      expect(
        tester.getCenter(stop).dx,
        greaterThan(744),
        reason: 'STOP at its foot',
      );
      expect(tester.getCenter(stop).dy, greaterThan(300));
      expect(stop, findsOneWidget);
    },
  );

  for (final (what, size, phone, upright, switches) in [
    ('phone', _portrait, true, true, false),
    ('phone', _landscape, true, false, false),
    // Not a computer: a tablet turns, and is no phone.
    ('tablet', const Size(820, 1180), true, true, true),
    ('tablet', const Size(1180, 820), true, false, true),
    ('PC', const Size(1280, 800), false, false, true),
    ('PC', const Size(1100, 1200), false, false, true),
  ]) {
    testWidgets(
      "a tablet and a PC get the phone's deck or bar, and Switch look: a $what at $size",
      (tester) async {
        await _pump(tester, size, phone: phone);
        final one = find.byKey(
          Key(upright ? 'companion-deck' : 'companion-side-bar'),
        );
        expect(one, findsOneWidget);
        expect(
          find.byKey(Key(upright ? 'companion-side-bar' : 'companion-deck')),
          findsNothing,
        );
        for (final k in [
          'companion-menu-button',
          'simple-sky',
          'simple-shutter',
          'simple-settings',
        ]) {
          expect(
            find.descendant(of: one, matching: find.byKey(Key(k))),
            findsOneWidget,
            reason: k,
          );
        }
        expect(
          find.byKey(const Key('switch-look')).hitTestable(),
          switches ? findsOneWidget : findsNothing,
        );
        await expectHoldable(tester, '$what at $size');
      },
    );
  }

  // The deck keeps the caption under the shutter; an idle shutter has none, so
  // the deck keeps Preview's size and its top stays put.
  testWidgets('the phone deck is the same size on Preview and on an idle '
      'Calibration (#2038)', (tester) async {
    final container = await _pump(tester, _portrait);
    final deck = find.byKey(const Key('companion-deck'));
    Future<Rect> open(SimpleModeScreen mode) async {
      container.read(simpleShowingProvider.notifier).pick(mode);
      await tester.pumpAndSettle();
      return tester.getRect(deck);
    }

    final preview = await open(SimpleModeScreen.preview);
    expect(await open(SimpleModeScreen.calibration), preview);
  });

  testWidgets(
    'on a phone the camera pill is a line of the status card, with the messages, not a pill of its own',
    (tester) async {
      final c = await _pump(tester, _portrait);
      c
          .read(captureProgressProvider.notifier)
          .beginExposing(const Duration(seconds: 5));
      c
          .read(simpleMessagesProvider.notifier)
          .show(SimpleMessageKind.warning, 'Check the cable');
      await tester.pump();
      final card = find.byType(SimpleStatusCard);
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.byType(SimpleStatusPill)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card,
          matching: find.textContaining('Taking a frame'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('Check the cable')),
        findsOneWidget,
        reason: 'the message is in the same card',
      );
      expect(find.byType(SimpleStatusPill), findsOneWidget);
      c.read(captureProgressProvider.notifier).reset();
      await tester.pump(const Duration(seconds: 1));
    },
  );
}
