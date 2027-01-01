import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/guide_darks.dart';
import 'package:openastroara/models/guiding_tune.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/guider_api.dart' show GuiderClient;
import 'package:openastroara/services/guiding_tune_api.dart';
import 'package:openastroara/state/guider/guide_darks_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/guider/guiding_tune_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/util/friendly_error.dart';
import 'package:openastroara/widgets/guider/guide_darks_view.dart';
import 'package:openastroara/widgets/guider/guiding_step_card.dart';

import '../../support/fake_guide_darks.dart';

const _rig = AraServer(hostname: '192.0.2.10', port: 5555, uuid: 'rig-a');

class _Connected extends GuiderStatusNotifier {
  _Connected([this.cap]);

  /// What a read says of the cap (#2438).
  final String? Function()? cap;

  static GuiderStatus _says(String? cap) => GuiderStatus(
    name: 'OpenAstro Guider',
    connectionState: GuiderConnectionState.connected,
    runtimeState: GuiderRuntimeState.stopped,
    guideScopeCap: cap,
  );

  @override
  Future<GuiderStatus?> build() async => _says(cap?.call());

  @override
  Future<void> refresh([GuiderClient? client]) async =>
      state = AsyncData(_says(cap?.call()));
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
  Locale? locale,
  double textScale = 1,
  String? Function()? cap,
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
        guiderStatusProvider.overrideWith(() => _Connected(cap)),
        wsConnectionStateProvider.overrideWith((ref) => const Stream.empty()),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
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

  testWidgets('darks that are ready ask to take the cap off, until the rig sees light (#2438)', (tester) async {
    final darks = FakeGuideDarks(missing: false)..state = 'building';
    String? cap = 'take_off';
    await _pump(tester, const GuideDarksFlow(), darks: darks, cap: () => cap);
    expect(find.text('Take the cap off the guide scope.'), findsNothing);

    darks.state = 'done';
    await tester.pump(GuideDarksNotifier.activePollInterval);
    await tester.pump();
    expect(find.text('Guide darks are ready.'), findsOneWidget);
    expect(find.text('Take the cap off the guide scope.'), findsOneWidget);

    cap = null;
    await tester.pump(const Duration(seconds: 11));
    await tester.pump();
    expect(find.text('Take the cap off the guide scope.'), findsNothing);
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
  });

  testWidgets('the guide darks line builds them again where darks are all there', (tester) async {
    final darks = FakeGuideDarks(
      missing: false,
      sets: [GuideDarkSet(1, 500, 4000, DateTime(2026, 12, 18, 21))],
    );
    await _pump(tester, const GuideDarksLine(), darks: darks);
    expect(
      find.descendant(
        of: find.byKey(const Key('guide-darks-line-build')),
        matching: find.text('Build again'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('guide-darks-line-build')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('guide-darks-build')));
    await tester.pump();
    expect(darks.calls, ['build']);
  });

  testWidgets('a server from before guide darks gets no guide darks line', (tester) async {
    await _pump(tester, const GuideDarksLine(), darks: FakeGuideDarks()..tooOld = true);
    expect(find.byKey(const Key('guide-darks-line')), findsNothing);
    expect(find.byKey(const Key('guide-darks-line-build')), findsNothing);
  });

  testWidgets('the line does not say Build again where there are no darks', (tester) async {
    // No guide camera in the profile: none are missing.
    await _pump(tester, const GuideDarksLine(), darks: FakeGuideDarks(missing: false));
    expect(find.text('Guide darks: none yet'), findsOneWidget);
    expect(find.text('Build again'), findsNothing);
    expect(find.text('Build guide darks'), findsOneWidget);
  });

  // ── #2321 — what a build covers ──

  const choices = GuideDarksChoices(
    exposuresMs: [500, 1000, 1500, 2000, 2500, 3000, 3500, 4000, 6000],
    binnings: [1, 2],
  );

  Future<void> pick(WidgetTester tester, String key, String value) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(value).last);
    await tester.pumpAndSettle();
  }

  String what(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('guide-darks-what'))).data!;

  testWidgets('one line says what is built; Change picks other lengths and binning, and Build sends them', (
    tester,
  ) async {
    final darks = FakeGuideDarks(choices: choices);
    await _pump(tester, const GuideDarksFlow(), darks: darks);
    expect(what(tester), contains('1×1 and 2×2, 0.5–4 s,'));
    expect(what(tester), contains('about 4 min'));
    expect(find.byKey(const Key('guide-darks-shortest')), findsNothing);

    await tester.tap(find.byKey(const Key('guide-darks-change')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-darks-narrow')), findsNothing);
    await pick(tester, 'guide-darks-shortest', '1 s');
    await pick(tester, 'guide-darks-longest', '2 s');
    await tester.tap(find.byKey(const Key('guide-darks-binning-2')));
    await tester.pumpAndSettle();
    // (1 + 1.5 + 2) s × 5 + 20 s + 5 s.
    expect(what(tester), contains('2×2, 1–2 s,'));
    expect(what(tester), contains('It takes 48 s.'));
    expect(find.byKey(const Key('guide-darks-narrow')), findsOneWidget);

    await tester.tap(find.byKey(const Key('guide-darks-build')));
    await tester.pumpAndSettle();
    expect(darks.asked!.toJson(), {
      'min_exposure_ms': 1000,
      'max_exposure_ms': 2000,
      'binnings': [2],
    });
  });

  testWidgets('a shortest exposure picked over the longest one takes it along', (
    tester,
  ) async {
    final darks = FakeGuideDarks(choices: choices);
    await _pump(tester, const GuideDarksFlow(), darks: darks);
    await tester.tap(find.byKey(const Key('guide-darks-change')));
    await tester.pumpAndSettle();
    await pick(tester, 'guide-darks-shortest', '6 s');
    expect(what(tester), contains(', 6 s,'));
    await pick(tester, 'guide-darks-longest', '0.5 s');
    expect(what(tester), contains(', 0.5 s,'));
  });

  testWidgets('where darks of one binning exist at a time, one is picked', (
    tester,
  ) async {
    final darks = FakeGuideDarks(
      binnings: [1],
      choices: const GuideDarksChoices(
        exposuresMs: [500, 1000, 2000, 4000],
        binnings: [1, 2],
        oneBinning: true,
      ),
    );
    await _pump(tester, const GuideDarksFlow(), darks: darks);
    await tester.tap(find.byKey(const Key('guide-darks-change')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-darks-one-binning')), findsOneWidget);
    expect(find.byKey(const Key('guide-darks-binning-all')), findsNothing);
    await tester.tap(find.byKey(const Key('guide-darks-binning-2')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('guide-darks-narrow')),
      findsNothing,
      reason: 'the other binning is not less than Ara guides with',
    );
    await tester.tap(find.byKey(const Key('guide-darks-build')));
    await tester.pumpAndSettle();
    expect(darks.asked!.binnings, [2]);
  });

  testWidgets('a server that takes no choice gets none, and Change is not there', (
    tester,
  ) async {
    final darks = FakeGuideDarks();
    await _pump(tester, const GuideDarksFlow(), darks: darks);
    expect(what(tester), contains('0.5–4 s'));
    expect(find.byKey(const Key('guide-darks-change')), findsNothing);
    await tester.tap(find.byKey(const Key('guide-darks-build')));
    await tester.pumpAndSettle();
    expect(darks.calls, ['build']);
    expect(darks.asked, isNull);
  });

  testWidgets('a running build says which dark it takes and how long is left', (
    tester,
  ) async {
    final darks = FakeGuideDarks(
      binnings: [1],
      choices: const GuideDarksChoices(
        exposuresMs: [500, 1000, 1500, 2000, 4000],
        binnings: [1, 2],
      ),
    )..state = 'building';
    darks.progress = const GuideDarksProgress(
      binning: 1,
      exposureMs: 2000,
      exposureIndex: 4,
      exposureCount: 5,
      frame: 3,
      frameCount: 5,
    );
    await _pump(tester, const GuideDarksFlow(), darks: darks);
    expect(find.text('Taking darks: 1×1, 2 s (4 of 5)…'), findsOneWidget);
    // Of 45 s of frames 19 s are taken.
    expect(
      tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value,
      closeTo(19 / 45, 0.001),
    );
    expect(find.text('26 s left'), findsOneWidget);
    final stop = tester.widget<FilledButton>(find.byKey(const Key('guide-darks-stop')));
    expect(stop.style!.backgroundColor!.resolve({}), AraColors.emergencyStop);
  });

  for (final (how, words) in [
    ('soon', 'Stopping…'),
    ('after_frame_set', 'Stopping after this frame set…'),
  ]) {
    testWidgets('a stop under way says so: $how', (tester) async {
      final darks = FakeGuideDarks()
        ..state = 'building'
        ..stopping = how;
      await _pump(tester, const GuideDarksFlow(), darks: darks);
      expect(find.text(words), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(const Key('guide-darks-stop'))).onPressed,
        isNull,
      );
      expect(find.textContaining('left'), findsNothing);
    });
  }

  bool stopIsOn(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byKey(const Key('guide-darks-stop'))).onPressed != null;

  testWidgets('Stop says so at once, and the page goes on reading while the server takes its time', (
    tester,
  ) async {
    final darks = FakeGuideDarks()
      ..state = 'building'
      ..stopAnswers = Completer<void>();
    await _pump(tester, const GuideDarksFlow(), darks: darks);
    await tester.tap(find.byKey(const Key('guide-darks-stop')));
    await tester.pump();
    expect(find.text('Stopping…'), findsOneWidget);
    expect(stopIsOn(tester), isFalse);
    darks.stopping = 'after_frame_set';
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('Stopping after this frame set…'), findsOneWidget);
    darks
      ..stopping = null
      ..stopAnswers!.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('Stopped. No new guide darks were kept.'), findsOneWidget);
    expect(darks.calls, ['stop']);
  });

  testWidgets('a server that answers Stop only at the end of the build has stopped it all the same', (
    tester,
  ) async {
    final darks = FakeGuideDarks()
      ..state = 'building'
      ..stopThrows = DioException.receiveTimeout(
        timeout: const Duration(seconds: 10),
        requestOptions: RequestOptions(path: '/guide-darks/stop'),
      );
    await _pump(tester, const GuideDarksFlow(), darks: darks);
    await tester.tap(find.byKey(const Key('guide-darks-stop')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('Stopping…'), findsOneWidget);
    expect(find.textContaining('timeout'), findsNothing);
    darks.state = 'stopped';
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('Stopped. No new guide darks were kept.'), findsOneWidget);
  });

  testWidgets('a Stop that did not get through says so and can be pressed again', (tester) async {
    final error = Exception('no link');
    final darks = FakeGuideDarks()
      ..state = 'building'
      ..stopThrows = error;
    await _pump(tester, const GuideDarksFlow(), darks: darks);
    await tester.tap(find.byKey(const Key('guide-darks-stop')));
    await tester.pump();
    await tester.pump();
    expect(find.text('Stopping…'), findsNothing);
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(failureReason(l10n, error)), findsOneWidget);
    expect(stopIsOn(tester), isTrue);
  });

  // The page reads every second while a build waits or runs, every 30 s else.
  for (final (button, state) in [
    ('build', 'idle'),
    ('continue', 'waiting_cap'),
    ('stop', 'building'),
  ]) {
    testWidgets('why a press of $button did not get through stays there to read', (tester) async {
      final error = Exception('Connect the guider first.');
      final words = failureReason(lookupAppLocalizations(const Locale('en')), error);
      final darks = FakeGuideDarks()
        ..state = state
        ..buildThrows = true
        ..continueThrows = error
        ..stopThrows = error;
      await _pump(tester, const GuideDarksFlow(), darks: darks);
      await tester.tap(find.byKey(Key('guide-darks-$button')));
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text(words), findsOneWidget);

      // The build went on or ended by itself: the words are old news.
      darks.state = state == 'building' ? 'done' : 'building';
      for (var i = 0; i < 31; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text(words), findsNothing);
    });
  }

  testWidgets('a press that did not get through is forgotten when the build is opened anew', (tester) async {
    final darks = FakeGuideDarks(buildThrows: true);
    final words = failureReason(
      lookupAppLocalizations(const Locale('en')),
      Exception('Connect the guider first.'),
    );
    await _pump(tester, const GuideDarksLine(), darks: darks);
    await tester.tap(find.byKey(const Key('guide-darks-line-build')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('guide-darks-build')));
    await tester.pumpAndSettle();
    expect(find.text(words), findsOneWidget);
    await tester.tap(find.byKey(const Key('guide-darks-later')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('guide-darks-line-build')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-darks-build')), findsOneWidget);
    expect(find.text(words), findsNothing);
  });

  testWidgets('a read that failed is forgotten with the next good one', (tester) async {
    final error = Exception('no link');
    final words = failureReason(lookupAppLocalizations(const Locale('en')), error);
    final darks = FakeGuideDarks()
      ..state = 'building'
      ..getThrows = error;
    await _pump(tester, const GuideDarksFlow(), darks: darks);
    expect(find.text(words), findsOneWidget);
    darks.getThrows = null;
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    expect(find.text(words), findsNothing);
  });

  testWidgets('after a build: its lengths, binning and day, and Build again', (
    tester,
  ) async {
    final darks = FakeGuideDarks(
      missing: false,
      choices: choices,
      sets: [GuideDarkSet(2, 1000, 2000, DateTime(2026, 12, 18, 21))],
    )..state = 'done';
    await _pump(tester, const GuideDarksFlow(), darks: darks);
    expect(find.text('Guide darks: 2×2, 1–2 s, built Dec 18'), findsOneWidget);
    expect(find.byKey(const Key('guide-darks-build')), findsNothing);
    await tester.tap(find.byKey(const Key('guide-darks-again')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-darks-change')), findsOneWidget);
    await tester.tap(find.byKey(const Key('guide-darks-build')));
    await tester.pumpAndSettle();
    expect(darks.calls, ['build']);
  });

  testWidgets('a choice ends with the build it was for', (tester) async {
    final darks = FakeGuideDarks(choices: choices, cover: 'device');
    await _pump(tester, const GuideDarksFlow(), darks: darks);
    await tester.tap(find.byKey(const Key('guide-darks-change')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('guide-darks-binning-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('guide-darks-build')));
    await tester.pump(const Duration(milliseconds: 100));
    darks
      ..state = 'done'
      ..asked = null
      ..missing = false;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('guide-darks-again')));
    await tester.pumpAndSettle();
    expect(what(tester), contains('1×1 and 2×2'));
  });

  test('each reason for missing darks has its own plain words in both languages', () {
    const reasons = [
      'none', 'camera', 'gain', 'temperature', 'binning', 'exposure', 'old', //
      'pending', 'unrecorded',
    ];
    for (final locale in const [Locale('en'), Locale('pt', 'BR')]) {
      final l10n = lookupAppLocalizations(locale);
      final words = {
        for (final r in reasons)
          guideDarksMissing(l10n, GuideDarks(missing: true, missingReason: r)),
      };
      expect(words, hasLength(reasons.length), reason: '$locale');
      expect(words, isNot(contains(l10n.darksMissingLine)));
      expect(
        guideDarksMissing(l10n, const GuideDarks(missingReason: 'new-one')),
        l10n.darksMissingLine,
      );
    }
    expect(
      guideDarksMissing(
        lookupAppLocalizations(const Locale('pt', 'BR')),
        const GuideDarks(
          missingReason: 'unrecorded',
          loaded: GuideDarksLoaded(8, 500, 4000),
        ),
      ),
      'O guia tem darks de 0,5–4 s que o Ara não fez. O Ara não sabe se eles servem.',
    );
  });

  test('how a build ended is said in the app language, else in the server words', () {
    const reasons = [
      'cover_not_closed', 'stars', 'light', 'no_copy', 'binning_not_restored', //
      'no_bin_two', 'earlier_build', 'finished_anyway', 'profile_changed', 'cover_not_opened',
      'darks_not_back', 'darks_may_be_gone',
    ];
    final l10n = lookupAppLocalizations(const Locale('pt', 'BR'));
    final words = {
      for (final r in reasons)
        guideDarksMessage(l10n, GuideDarks(message: 'english', messageReason: r)),
    };
    expect(words, hasLength(reasons.length));
    expect(words, isNot(contains('english')));
    expect(guideDarksMessage(l10n, const GuideDarks(message: 'camera gone')), 'camera gone');
  });

  testWidgets('the Guiding step says what is wrong with the darks', (tester) async {
    await _pump(
      tester,
      const GuidingStepCard(standard: true),
      darks: FakeGuideDarks()..missingReason = 'temperature',
      tune: const GuidingTune(darksMissing: true),
    );
    expect(
      find.text('The guide darks were taken at another camera temperature.'),
      findsOneWidget,
    );
  });

  for (final locale in const [Locale('en'), Locale('pt', 'BR')]) {
    for (final size in const [Size(320, 568), Size(568, 320), Size(1200, 900)]) {
      testWidgets('the choices fit at twice the text size: $locale, ${size.width.round()} wide', (
        tester,
      ) async {
        final darks = FakeGuideDarks(choices: choices)..missingReason = 'unrecorded';
        await _pump(
          tester,
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showGuideDarksDialog(context),
              child: const Text('open'),
            ),
          ),
          darks: darks,
          size: size,
          locale: locale,
          textScale: 2,
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('guide-darks-change')));
        await tester.tap(find.byKey(const Key('guide-darks-change')));
        await tester.pumpAndSettle();
        for (final key in ['shortest', 'longest', 'binning-all', 'build', 'later']) {
          final one = find.byKey(Key('guide-darks-$key'));
          await tester.ensureVisible(one);
          await tester.pumpAndSettle();
          final box = tester.getRect(one);
          expect(box.left, greaterThanOrEqualTo(0), reason: key);
          expect(box.right, lessThanOrEqualTo(size.width), reason: key);
          expect(box.height, greaterThanOrEqualTo(44), reason: key);
        }
        expect(tester.takeException(), isNull);
      });
    }
  }
}
