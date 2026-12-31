import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/last_rig_service.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/server_state.dart'
    show lastRigServiceProvider;
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/theme/ara_theme.dart';
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/page_with_stop.dart';

import '../helpers/fake_last_rig.dart';
import 'fake_rig.dart';
import 'looks.dart';

/// Emergency Stop's size, its words at large text, and what it does when the
/// app has just started and no rig is there (#2476).

const _route = '/api/v1/server/emergency-stop';

final _stop = find.byType(EmergencyStopButton).hitTestable();
final _button = find.descendant(of: _stop, matching: find.byType(FilledButton));

/// The app has just started: no rig of this session.
class _NoServers extends SavedServersNotifier {
  @override
  Future<List<AraServer>> build() async => const [];
}

void _text(WidgetTester tester, Locale locale, double scale) {
  tester.platformDispatcher.localesTestValue = [locale];
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// Every word of the button on screen shows, to its full height.
void _whole(WidgetTester tester, String words) {
  final box = tester.getRect(_button);
  final label = find.descendant(of: _button, matching: find.text(words));
  expect(label, findsOneWidget);
  final p = tester.renderObject<RenderParagraph>(
    find.descendant(of: label, matching: find.byType(RichText)),
  );
  expect(p.didExceedMaxLines, isFalse, reason: '"$words" is cut');
  expect(
    p.size.height,
    greaterThanOrEqualTo(p.getMinIntrinsicHeight(p.size.width)),
    reason: '"$words" is squeezed',
  );
  final at = tester.getRect(label);
  expect(
    box.top <= at.top && box.bottom >= at.bottom,
    isTrue,
    reason: '$at in $box',
  );
}

void main() {
  setUpAll(prepareLooks);

  const en = (Locale('en'), 'Emergency Stop', 'Hold to confirm');
  const pt = (
    Locale('pt', 'BR'),
    'Parada de emergência',
    'Segure para confirmar',
  );

  for (final (what, platform, bar, height) in const [
    ('computer', TargetPlatform.linux, 40.0, 24.0),
    ('tablet', TargetPlatform.android, 48.0, 44.0),
  ]) {
    testWidgets(
      'Standard on a $what: a bar of ${bar.round()} px with an Emergency Stop of at least ${height.round()} px',
      (tester) async {
        final shell = await showLook(
          tester,
          Look.full,
          FakeRig(),
          platform: platform,
        );
        expect(tester.getSize(find.byType(StopStatusBar)).height, bar);
        expect(tester.getSize(_button).height, greaterThanOrEqualTo(height));
        _whole(tester, 'Emergency Stop');
        await closeLook(tester, shell);
      },
    );

    for (final (locale, words, held) in [en, pt]) {
      testWidgets(
        'Standard on a $what at 2x text in $locale: the label is whole, at rest and held',
        (tester) async {
          _text(tester, locale, 2);
          // The bar alone: the device bar on top does not fit at 2x.
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                companionPlatformProvider.overrideWithValue(platform),
                savedServersProvider.overrideWith(_NoServers.new),
              ],
              child: MaterialApp(
                theme: araTheme,
                localizationsDelegates: appLocalizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: const Scaffold(body: Center(child: StopStatusBar())),
              ),
            ),
          );
          await tester.pump();
          expect(tester.getSize(find.byType(StopStatusBar)).height, bar);
          expect(tester.getSize(_button).height, greaterThanOrEqualTo(height));
          _whole(tester, words);
          final press = await tester.startGesture(tester.getCenter(_stop));
          await tester.pump(const Duration(milliseconds: 100));
          _whole(tester, held);
          await press.up();
          await tester.pump(const Duration(seconds: 3));
        },
      );
    }
  }

  testWidgets(
    'the Shut down window at 360 px, 2x text, in Brazilian Portuguese has the whole label',
    (tester) async {
      final (locale, words, held) = pt;
      _text(tester, locale, 2);
      final rig = FakeRig();
      final shell = await showLook(
        tester,
        Look.phone,
        rig,
        size: const Size(360, 780),
        frame: false,
      );
      await tester.tap(find.byKey(const Key('shutdown-button')));
      await settle(tester);
      _whole(tester, words);
      final press = await tester.startGesture(tester.getCenter(_stop));
      await tester.pump(const Duration(milliseconds: 100));
      _whole(tester, held);
      await press.up();
      await tester.pump(const Duration(seconds: 3));
      expect(rig.told, isNot(contains(_route)));
      await closeLook(tester, shell);
    },
  );

  testWidgets(
    'a look that changes under a held STOP sends nothing; the new one works',
    (tester) async {
      final rig = FakeRig();
      final shell = await showLook(
        tester,
        Look.simple,
        rig,
        sky: const SizedBox(),
      );
      final press = await tester.startGesture(tester.getCenter(_stop));
      await tester.pump(const Duration(seconds: 1));
      await shell.read(simpleModeProvider.notifier).set(false);
      await settle(tester);
      expect(find.byType(StopStatusBar), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await press.up();
      await settle(tester);
      expect(rig.told, isNot(contains(_route)));
      expect(tester.takeException(), isNull);

      final again = await tester.startGesture(tester.getCenter(_stop));
      await tester.pump(const Duration(seconds: 2));
      await again.up();
      await settle(tester);
      expect(rig.told.where((p) => p == _route), hasLength(1));
      await closeLook(tester, shell);
    },
  );

  for (final look in Look.values) {
    testWidgets(
      '${look.title}: offline after a restart STOP works and says that the stop did not reach the last rig',
      (tester) async {
        final rig = FakeRig();
        final shell = await showLook(
          tester,
          look,
          rig,
          overrides: [
            savedServersProvider.overrideWith(_NoServers.new),
            lastRigServiceProvider.overrideWithValue(
              FakeLastRig(const LastRig('Backyard', uuid: 'rig')),
            ),
          ],
        );
        expect(tester.widget<FilledButton>(_button).onPressed, isNotNull);
        final press = await tester.startGesture(tester.getCenter(_stop));
        await tester.pump(const Duration(seconds: 2));
        await press.up();
        await settle(tester);
        expect(
          find.textContaining('The stop did not reach Backyard'),
          findsOneWidget,
        );
        expect(find.text('Send again'), findsOneWidget);
        expect(rig.told, isNot(contains(_route)));
        await closeLook(tester, shell);
      },
    );
  }

  for (final look in [Look.simple, Look.phone]) {
    testWidgets(
      '${look.title}: offline with no rig ever used STOP is drawn disabled',
      (tester) async {
        final shell = await showLook(
          tester,
          look,
          FakeRig(),
          overrides: [
            savedServersProvider.overrideWith(_NoServers.new),
            lastRigServiceProvider.overrideWithValue(FakeLastRig()),
          ],
        );
        expect(tester.widget<FilledButton>(_button).onPressed, isNull);
        await closeLook(tester, shell);
      },
    );
  }
}
