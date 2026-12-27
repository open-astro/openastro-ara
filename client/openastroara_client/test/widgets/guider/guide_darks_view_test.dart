import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/guide_darks.dart';
import 'package:openastroara/models/guiding_tune.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/guiding_tune_api.dart';
import 'package:openastroara/state/guider/guide_darks_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/guider/guiding_tune_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/widgets/guider/guide_darks_view.dart';
import 'package:openastroara/widgets/guider/guiding_step_card.dart';

import '../../support/fake_guide_darks.dart';

const _rig = AraServer(hostname: '192.0.2.10', port: 5555, uuid: 'rig-a');

class _Connected extends GuiderStatusNotifier {
  @override
  Future<GuiderStatus?> build() async => const GuiderStatus(
    name: 'OpenAstro Guider',
    connectionState: GuiderConnectionState.connected,
    runtimeState: GuiderRuntimeState.stopped,
  );
}

class _Tune implements GuidingTuneClient {
  _Tune(this.tune);
  final GuidingTune tune;
  @override
  Future<GuidingTune> get() async => tune;
  @override
  Future<GuidingTune> start({required String assistant}) async => tune;
  @override
  Future<void> stop() async {}
  @override
  Future<GuidingTune> undo() async => tune;
  @override
  void close() {}
}

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  required FakeGuideDarks darks,
  GuidingTune tune = GuidingTune.empty,
  Size size = const Size(1200, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        activeServerProvider.overrideWithValue(_rig),
        guideDarksApiFactoryProvider.overrideWithValue((_) => darks),
        guidingTuneApiFactoryProvider.overrideWithValue((_) => _Tune(tune)),
        guiderStatusProvider.overrideWith(_Connected.new),
      ],
      child: MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  // As the app's own delegates do.
  setUpAll(initializeDateFormatting);

  test('the guide darks line names the binnings, the range and the day', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final built = DateTime(2026, 12, 18, 21);
    final d = GuideDarks(
      sets: [
        GuideDarkSet(1, 500, 4000, built),
        GuideDarkSet(2, 500, 4000, built),
      ],
    );
    expect(
      guideDarksSummary(l10n, d),
      'Guide darks: 1×1 and 2×2, 0.5–4 s, built Dec 18',
    );
    expect(guideDarksSummary(l10n, GuideDarks.empty), 'Guide darks: none yet');
  });

  test('the guide darks line has the day and the range as Brazilian Portuguese writes them (#1751)', () {
    final pt = lookupAppLocalizations(const Locale('pt', 'BR'));
    final built = DateTime(2026, 12, 18, 21);
    final line = guideDarksSummary(pt, GuideDarks(sets: [GuideDarkSet(1, 500, 4000, built)]));
    expect(line, allOf(contains('0,5–4 s'), contains('18 de dez.')));
  });

  testWidgets('the build asks for the cap, and Continue goes on', (
    tester,
  ) async {
    final darks = FakeGuideDarks();
    await _pump(tester, const GuideDarksFlow(), darks: darks);
    expect(find.textContaining('about 4 min'), findsOneWidget);

    await tester.tap(find.byKey(const Key('guide-darks-build')));
    await tester.pump();
    await tester.pump();
    expect(
      find.text('Put the cap on the guide scope, then press Continue.'),
      findsOneWidget,
    );
    expect(darks.calls, ['build']);

    await tester.tap(find.byKey(const Key('guide-darks-continue')));
    await tester.pump();
    await tester.pump();
    expect(darks.calls, ['build', 'continue']);
    expect(find.byKey(const Key('guide-darks-progress')), findsOneWidget);
    expect(find.textContaining('left'), findsOneWidget);
  });

  testWidgets("a light leak shows the daemon's plain reason and Try again", (
    tester,
  ) async {
    final darks = FakeGuideDarks()..state = 'failed';
    darks.message =
        'The guide camera sees light. Cover the guide scope fully, then try again.';
    await _pump(tester, const GuideDarksFlow(), darks: darks);
    expect(find.textContaining('sees light'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('Later closes the build without starting it', (tester) async {
    final darks = FakeGuideDarks();
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showGuideDarksDialog(context),
          child: const Text('open'),
        ),
      ),
      darks: darks,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-darks-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('guide-darks-later')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-darks-dialog')), findsNothing);
    expect(darks.calls, isEmpty);
  });

  testWidgets('on a phone the build fits and its buttons are 44 px tall', (
    tester,
  ) async {
    final darks = FakeGuideDarks();
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showGuideDarksDialog(context),
          child: const Text('open'),
        ),
      ),
      darks: darks,
      size: const Size(390, 844),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    for (final key in ['guide-darks-build', 'guide-darks-later']) {
      final box = tester.getRect(find.byKey(Key(key)));
      // The button's own surface, not the tap padding around it.
      final surface = tester.getRect(
        find
            .descendant(
              of: find.byKey(Key(key)),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(surface.height, greaterThanOrEqualTo(44), reason: key);
      expect(box.left, greaterThanOrEqualTo(0), reason: key);
      expect(box.right, lessThanOrEqualTo(390), reason: key);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the Guiding step card offers the build while guide darks are missing',
    (tester) async {
      await _pump(
        tester,
        const GuidingStepCard(standard: true),
        darks: FakeGuideDarks(),
        tune: const GuidingTune(darksMissing: true),
      );
      expect(
        find.text('Guide darks are missing for what Ara may guide with.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('guiding-step-darks')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('guide-darks-dialog')), findsOneWidget);
    },
  );

  testWidgets('the guide darks line shows what exists', (tester) async {
    final darks = FakeGuideDarks(
      missing: false,
      sets: [GuideDarkSet(1, 500, 4000, DateTime(2026, 12, 18, 21))],
    );
    await _pump(tester, const GuideDarksLine(), darks: darks);
    expect(
      find.text('Guide darks: 1×1, 0.5–4 s, built Dec 18'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('guide-darks-line-build')), findsNothing);
  });
}
