import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/calibration_status.dart';
import 'package:openastroara/models/guide_darks.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/guider_calibration_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/guider/guide_darks_state.dart';
import 'package:openastroara/state/guider/guider_build_activity_state.dart';
import 'package:openastroara/state/guider/guider_calibration_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/widgets/equipment/guider_calibration_dialog.dart';

import '../../support/fake_guide_darks.dart';
import '../../support/screen_words.dart';

class _FakeSavedServerService implements SavedServerService {
  @override
  Future<List<AraServer>> loadAll() async => const [AraServer(hostname: 'h', port: 5555)];
  @override
  Future<void> saveAll(List<AraServer> servers) async {}
  @override
  Future<void> add(AraServer server) async {}
}

class _FakeCalibrationClient implements GuiderCalibrationClient {
  @override
  Future<String?> getBuildRunning() async => null;

  _FakeCalibrationClient(this.response, {this.throwOnStatus = false, this.refusal});
  CalibrationStatusResponse response;
  final bool throwOnStatus;

  /// What the server answers to a build, when it refuses it.
  final Object? refusal;
  int darkBuilds = 0;
  int defectBuilds = 0;
  bool? darkEnabled;
  bool? defectEnabled;

  @override
  Future<CalibrationStatusResponse> getStatus() async {
    if (throwOnStatus) throw StateError('status failed');
    return response;
  }
  @override
  Future<void> buildDarkLibrary({
    int frameCount = 5,
    int? minExposureMs,
    int? maxExposureMs,
    bool clearExisting = false,
    String? notes,
    bool loadAfter = true,
  }) async {
    if (refusal != null) throw refusal!;
    darkBuilds++;
  }
  @override
  Future<void> buildDefectMap({
    int exposureMs = 3000,
    int frameCount = 10,
    String? notes,
    bool loadAfter = true,
  }) async {
    if (refusal != null) throw refusal!;
    defectBuilds++;
  }
  @override
  Future<void> setDarkLibraryEnabled(bool enabled) async => darkEnabled = enabled;
  @override
  Future<void> setDefectMapEnabled(bool enabled) async => defectEnabled = enabled;
  int deletes = 0;
  bool? lastDeleteDarks;
  bool? lastDeleteDefectmap;
  @override
  Future<CalibrationStatusResponse> deleteCalibrationFiles({
    bool darks = true,
    bool defectmap = true,
  }) async {
    deletes++;
    lastDeleteDarks = darks;
    lastDeleteDefectmap = defectmap;
    return response;
  }

  @override
  void close() {}
}

CalibrationStatusResponse _connected({
  bool darkExists = false,
  bool darkLoaded = false,
  bool autoLoadDarks = false,
  bool defectExists = false,
  bool defectLoaded = false,
  bool autoLoadDefectMap = false,
}) =>
    CalibrationStatusResponse(
      connected: true,
      status: CalibrationStatus(
        profileId: 1,
        darkLibraryExists: darkExists,
        darkLibraryLoaded: darkLoaded,
        autoLoadDarks: autoLoadDarks,
        defectMapExists: defectExists,
        defectMapLoaded: defectLoaded,
        autoLoadDefectMap: autoLoadDefectMap,
        darkCountLoaded: darkLoaded ? 20 : null,
        darkMinExposureSecondsLoaded: darkLoaded ? 1.0 : null,
        darkMaxExposureSecondsLoaded: darkLoaded ? 4.0 : null,
      ),
    );

// The dialog watches guiderBuildActivityProvider, whose real notifier watches
// the WS stream (which would dial a socket in tests) — stub it with a fixed map.
class _StubBuildActivity extends GuiderBuildActivityNotifier {
  _StubBuildActivity(this.initial);
  final Map<CalibrationArtifact, CalibrationBuildActivity> initial;
  @override
  Map<CalibrationArtifact, CalibrationBuildActivity> build() => initial;
}

// Same stubbing rationale as _StubBuildActivity: the real notifier watches the
// WS stream, which would dial a socket in tests.
class _StubInvalidation extends GuiderDarkLibraryInvalidationNotifier {
  _StubInvalidation(this.initial);
  final bool initial;
  @override
  bool build() => initial;
}

Widget _host(
  GuiderCalibrationClient fake, {
  Map<CalibrationArtifact, CalibrationBuildActivity> builds = const {},
  bool invalidated = false,
  Locale? locale,
  FakeGuideDarks? darks,
}) =>
    ProviderScope(
      overrides: [
        guideDarksApiFactoryProvider.overrideWithValue((_) => darks ?? (FakeGuideDarks(missing: false)..tooOld = true)),
        savedServerServiceProvider.overrideWithValue(_FakeSavedServerService()),
        guiderCalibrationApiFactoryProvider.overrideWithValue((_) => fake),
        guiderBuildActivityProvider.overrideWith(() => _StubBuildActivity(builds)),
        guiderDarkLibraryInvalidatedProvider
            .overrideWith(() => _StubInvalidation(invalidated)),
      ],
      // Embedded in the guider Settings panel now, not a popup.
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: SingleChildScrollView(child: GuiderCalibrationSection())),
      ),
    );

Future<void> _open(WidgetTester tester) async {
  await tester.pumpAndSettle();
  expect(find.byType(Dialog), findsNothing, reason: 'calibration is embedded, not a popup');
}

/// Answers the cover-the-scope confirmation that now precedes every build.
Future<void> _confirmCover(WidgetTester tester) async {
  expect(find.text('Cover the scope'), findsOneWidget);
  await tester.tap(find.text("It's covered — build"));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows dark-library status + loaded detail when connected', (tester) async {
    await tester.pumpWidget(_host(_FakeCalibrationClient(_connected(darkExists: true, darkLoaded: true))));
    await _open(tester);
    expect(find.text('Dark library'), findsOneWidget);
    expect(find.text('Loaded'), findsWidgets);
    expect(find.textContaining('20 darks'), findsOneWidget);
  });

  testWidgets('the calibration files are in Brazilian Portuguese, questions included (#1751)', (tester) async {
    const pt = Locale('pt', 'BR');
    final scene = find.byType(MaterialApp);
    Future<List<String>> shown(Widget host) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(host);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return wordsIn(tester, scene);
    }

    expect(
      await shown(_host(
        _FakeCalibrationClient(_connected(darkExists: true, darkLoaded: true, defectExists: true)),
        invalidated: true,
        locale: pt,
      )),
      [
        'A câmera de guiagem mudou — a biblioteca de darks pode não servir mais. É melhor montar de novo.',
        'Biblioteca de darks', 'Em uso', '20 darks · 1,0–4,0 s', 'Remontar', 'Apagar',
        'Mapa de pixels ruins', 'Montado (sem uso agora)', 'Remontar', 'Apagar',
        'Atualizar',
      ],
    );
    expect(find.byTooltip('Dispensar'), findsOneWidget);
    expect(find.bySemanticsLabel('Mapa de pixels ruins: uso automático'), findsOneWidget);

    final asked = find.byType(AlertDialog);
    for (final (button, words) in [
      (find.text('Remontar').first, [
        'Tampe a luneta guia',
        'Montar a biblioteca de darks captura quadros escuros — tampe antes a luneta guia (ou feche o flip-flat). '
            'Qualquer luz que chegue ao sensor estraga todos os quadros sem aviso.',
        'Cancelar', 'Está tampada — montar',
      ]),
      (find.text('Apagar').at(1), [
        'Apagar o mapa de pixels ruins?',
        'O mapa de pixels ruins guardado sai do perfil do guia. Para montar de novo é preciso tampar a luneta guia '
            'e capturar por vários minutos.',
        'Cancelar', 'Apagar',
      ]),
    ]) {
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(wordsIn(tester, asked), words);
      await tester.tap(find.descendant(of: asked, matching: find.text('Cancelar')));
      await tester.pumpAndSettle();
    }

    expect(
      await shown(_host(_FakeCalibrationClient(_connected()), locale: pt, builds: const {
        CalibrationArtifact.darkLibrary: CalibrationBuildActivity(phase: CalibrationBuildPhase.building),
        CalibrationArtifact.defectMap: CalibrationBuildActivity(phase: CalibrationBuildPhase.failed),
      })),
      [
        'Biblioteca de darks', 'Não montado', 'Montando — deixe a luneta guia tampada.', 'Montando…', 'Apagar',
        'Mapa de pixels ruins', 'Não montado', 'Falha ao montar', 'Montar', 'Apagar',
        'Atualizar',
      ],
    );
    expect(
      await shown(_host(_FakeCalibrationClient(const CalibrationStatusResponse(connected: false)), locale: pt)),
      ['Conecte o guia para gerenciar a calibração.', 'Atualizar'],
    );
    expect(
      await shown(_host(_FakeCalibrationClient(const CalibrationStatusResponse(connected: true)), locale: pt)),
      ['Estado da calibração indisponível — toque em Atualizar.', 'Atualizar'],
    );
    expect(
      await shown(_host(_FakeCalibrationClient(_connected(), throwOnStatus: true), locale: pt)),
      ['O último pedido ao guia falhou. Toque em Atualizar para verificar de novo.', 'Atualizar'],
    );
  });

  testWidgets('not connected → manage-calibration prompt', (tester) async {
    await tester.pumpWidget(_host(_FakeCalibrationClient(const CalibrationStatusResponse(connected: false))));
    await _open(tester);
    expect(find.text('Connect the guider to manage calibration.'), findsOneWidget);
  });

  testWidgets('a status fetch failure renders the neutral error message', (tester) async {
    await tester.pumpWidget(_host(_FakeCalibrationClient(_connected(), throwOnStatus: true)));
    await _open(tester);
    expect(find.text('The last guider request failed. Tap Refresh to recheck.'), findsOneWidget);
  });

  testWidgets('connected but no status → status-unavailable (not "connect")', (tester) async {
    await tester.pumpWidget(_host(_FakeCalibrationClient(const CalibrationStatusResponse(connected: true))));
    await _open(tester);
    expect(find.text('Calibration status unavailable — tap Refresh.'), findsOneWidget);
    expect(find.text('Connect the guider to manage calibration.'), findsNothing);
  });

  testWidgets('Build opens the one guide dark build, also while it runs', (tester) async {
    final fake = _FakeCalibrationClient(_connected());
    final darks = FakeGuideDarks();
    await tester.pumpWidget(_host(fake, darks: darks));
    await _open(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Build').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('guide-darks-build')));
    await tester.pumpAndSettle();
    expect(darks.calls, ['build']);
    await tester.tap(find.byKey(const Key('guide-darks-continue')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const Key('guide-darks-later')));
    await tester.pumpAndSettle();
    expect(fake.darkBuilds, 0, reason: 'not the build without a record');

    await tester.tap(find.widgetWithText(TextButton, 'Build').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-darks-progress')), findsOneWidget, reason: 'its progress and Stop');
  });

  testWidgets('the dark library says what it covers, from when, and what is wrong with it', (tester) async {
    final darks = FakeGuideDarks(sets: [GuideDarkSet(1, 500, 4000, DateTime(2026, 12, 18, 21))])..missingReason = 'gain';
    await tester.pumpWidget(_host(_FakeCalibrationClient(_connected(darkExists: true, darkLoaded: true)), darks: darks));
    await _open(tester);
    expect(find.text('Guide darks: 1×1, 0.5–4 s, built Dec 18\nThe guide darks were taken with another camera gain.'), findsOneWidget);
  });

  testWidgets('tapping Build dispatches a dark-library build on a server from before guide darks', (tester) async {
    final fake = _FakeCalibrationClient(_connected());
    await tester.pumpWidget(_host(fake));
    await _open(tester);
    // Dark library not built → the button reads "Build".
    await tester.tap(find.widgetWithText(TextButton, 'Build').first);
    await tester.pumpAndSettle();
    await _confirmCover(tester);
    expect(fake.darkBuilds, 1);
  });

  testWidgets('the enable switch reflects auto-load, not transient loaded state', (tester) async {
    // Loaded in memory but auto-load disabled — the switch must read OFF.
    final fake = _FakeCalibrationClient(_connected(darkExists: true, darkLoaded: true));
    await tester.pumpWidget(_host(fake));
    await _open(tester);
    final sw = tester.widget<Switch>(find.byType(Switch).first);
    expect(sw.value, isFalse, reason: 'bound to autoLoadDarks (false), not darkLibraryLoaded (true)');
  });

  testWidgets('toggling the dark-library switch calls setDarkLibraryEnabled', (tester) async {
    final fake = _FakeCalibrationClient(_connected(darkExists: true, darkLoaded: true, autoLoadDarks: true));
    await tester.pumpWidget(_host(fake));
    await _open(tester);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(fake.darkEnabled, isFalse, reason: 'auto-load was on → toggled off');
  });

  testWidgets('tapping the defect-map Build dispatches a defect-map build', (tester) async {
    final fake = _FakeCalibrationClient(_connected()); // neither built → two "Build" buttons
    await tester.pumpWidget(_host(fake));
    await _open(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Build').at(1)); // defect map is the second
    await tester.pumpAndSettle();
    await _confirmCover(tester);
    expect(fake.defectBuilds, 1);
  });

  testWidgets('a build refused because the guider does not hold the profile says so and what to do (#2358)', (tester) async {
    final options = RequestOptions(path: '/api/v1/equipment/guider/defectmap/build');
    final refusal = DioException(
      requestOptions: options,
      type: DioExceptionType.badResponse,
      response: Response<Object?>(
        requestOptions: options,
        statusCode: 409,
        data: '{"type":"https://openastro.net/errors/guider-out-of-step","title":"Conflict","status":409,'
            '"detail":"The Guider does not have this profile\'s guider settings: no camera. Fix it."}',
      ),
    );
    for (final (locale, build, covered, words) in [
      (const Locale('en'), 'Build', "It's covered — build",
          "The guider does not hold this profile's settings. Check the guider equipment and press "
          '“Apply to guider”, or reconnect the guider. Then try again.'),
      (const Locale('pt', 'BR'), 'Montar', 'Está tampada — montar',
          'O guia não está com as configurações deste perfil. Confira o equipamento do guia e toque em '
          '“Apply to guider”, ou reconecte o guia. Depois tente de novo.'),
    ]) {
      for (final artifact in [0, 1]) { // the dark library, the defect map
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(_host(_FakeCalibrationClient(_connected(), refusal: refusal), locale: locale));
        await _open(tester);
        await tester.tap(find.widgetWithText(TextButton, build).at(artifact));
        await tester.pumpAndSettle();
        await tester.tap(find.text(covered));
        await tester.pumpAndSettle();
        expect(find.text(words), findsOneWidget, reason: '$locale, $artifact');
      }
    }
  });

  testWidgets('an already-built dark library shows Rebuild and dispatches a build', (tester) async {
    final fake = _FakeCalibrationClient(_connected(darkExists: true, darkLoaded: true));
    await tester.pumpWidget(_host(fake));
    await _open(tester);
    expect(find.widgetWithText(TextButton, 'Rebuild'), findsWidgets);
    await tester.tap(find.widgetWithText(TextButton, 'Rebuild').first);
    await tester.pumpAndSettle();
    await _confirmCover(tester);
    expect(fake.darkBuilds, 1);
  });

  testWidgets('defect-map built-but-not-loaded shows the right state text', (tester) async {
    await tester.pumpWidget(_host(_FakeCalibrationClient(_connected(defectExists: true))));
    await _open(tester);
    // Dark library not built → "Not built"; defect map built but not loaded.
    expect(find.text('Built (not loaded)'), findsOneWidget);
    expect(find.text('Not built'), findsOneWidget);
  });

  testWidgets('toggling the defect-map switch calls setDefectMapEnabled', (tester) async {
    final fake = _FakeCalibrationClient(_connected(defectExists: true, autoLoadDefectMap: false));
    await tester.pumpWidget(_host(fake));
    await _open(tester);
    // Defect map is the second artifact / second Switch.
    await tester.tap(find.byType(Switch).at(1));
    await tester.pumpAndSettle();
    expect(fake.defectEnabled, isTrue, reason: 'auto-load was off → toggled on');
  });

  testWidgets('cancelling the cover-the-scope confirmation dispatches nothing', (tester) async {
    final fake = _FakeCalibrationClient(_connected());
    await tester.pumpWidget(_host(fake));
    await _open(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Build').first);
    await tester.pumpAndSettle();
    expect(find.text('Cover the scope'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(fake.darkBuilds, 0, reason: 'no confirm → no 202');
  });

  testWidgets('a building artifact shows the live building state and disables BOTH build buttons', (tester) async {
    final fake = _FakeCalibrationClient(_connected());
    await tester.pumpWidget(_host(fake, builds: const {
      CalibrationArtifact.darkLibrary:
          CalibrationBuildActivity(phase: CalibrationBuildPhase.building),
    }));
    // No pumpAndSettle: the indeterminate build indicators animate forever.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Building — keep the scope covered.'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Building…'), findsOneWidget);
    // One camera, one build: the defect-map Build must be disabled too.
    final defectBuild = tester.widget<TextButton>(find.widgetWithText(TextButton, 'Build').first);
    expect(defectBuild.onPressed, isNull, reason: 'shared single-build gate');
  });

  testWidgets('a failed build renders its error from the WS payload', (tester) async {
    await tester.pumpWidget(_host(_FakeCalibrationClient(_connected()), builds: const {
      CalibrationArtifact.defectMap: CalibrationBuildActivity(
          phase: CalibrationBuildPhase.failed, error: 'camera timeout'),
    }));
    await _open(tester);
    expect(find.text('Build failed: camera timeout'), findsOneWidget);
  });

  testWidgets('Delete is disabled when the artifact is not built', (tester) async {
    await tester.pumpWidget(_host(_FakeCalibrationClient(_connected())));
    await _open(tester);
    final del = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Delete').first);
    expect(del.onPressed, isNull);
  });

  testWidgets('deleting the dark library confirms, then DELETEs darks only', (tester) async {
    final fake = _FakeCalibrationClient(_connected(darkExists: true, darkLoaded: true));
    await tester.pumpWidget(_host(fake));
    await _open(tester);
    // Dark library is the first artifact → the first Delete button.
    await tester.tap(find.widgetWithText(TextButton, 'Delete').first);
    await tester.pumpAndSettle();
    expect(find.text('Delete the dark library?'), findsOneWidget);
    // The confirm button is the FilledButton (the artifact TextButtons behind
    // the confirmation dialog also read 'Delete').
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(fake.deletes, 1);
    expect(fake.lastDeleteDarks, isTrue);
    expect(fake.lastDeleteDefectmap, isFalse, reason: 'the defect map is kept');
  });

  testWidgets('deleting the defect map DELETEs the defect map only', (tester) async {
    final fake = _FakeCalibrationClient(_connected(defectExists: true));
    await tester.pumpWidget(_host(fake));
    await _open(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Delete').at(1)); // defect map is second
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(fake.deletes, 1);
    expect(fake.lastDeleteDarks, isFalse);
    expect(fake.lastDeleteDefectmap, isTrue);
  });

  testWidgets('the delete confirmation has a red Delete, for the dark library and for the defect map', (tester) async {
    await tester.pumpWidget(_host(_FakeCalibrationClient(_connected(darkExists: true, defectExists: true))));
    await _open(tester);
    for (final (i, what) in ['dark library', 'defect map'].indexed) {
      await tester.tap(find.widgetWithText(TextButton, 'Delete').at(i));
      await tester.pumpAndSettle();
      expect(find.text('Delete the $what?'), findsOneWidget);
      final delete = tester.widget<Material>(find
          .descendant(of: find.widgetWithText(FilledButton, 'Delete'), matching: find.byType(Material))
          .first);
      expect(delete.color, AraColors.accentError, reason: what);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('cancelling the delete confirmation dispatches nothing', (tester) async {
    final fake = _FakeCalibrationClient(_connected(darkExists: true));
    await tester.pumpWidget(_host(fake));
    await _open(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Delete').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(fake.deletes, 0);
  });

  testWidgets('the invalidation banner shows when flagged and is dismissible', (tester) async {
    await tester.pumpWidget(
        _host(_FakeCalibrationClient(_connected(darkExists: true)), invalidated: true));
    await _open(tester);
    expect(find.textContaining('Guide camera changed'), findsOneWidget);
    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Guide camera changed'), findsNothing);
  });

  testWidgets('no banner when the flag is off', (tester) async {
    await tester.pumpWidget(_host(_FakeCalibrationClient(_connected(darkExists: true))));
    await _open(tester);
    expect(find.textContaining('Guide camera changed'), findsNothing);
  });

  group('describeCalibrationActionError', () {
    final en = l10nFor(const Locale('en'));

    DioException problem409(Object? data) => DioException(
          requestOptions: RequestOptions(path: '/darklibrary/build'),
          response: Response<Object?>(
            requestOptions: RequestOptions(path: '/darklibrary/build'),
            statusCode: 409,
            data: data,
          ),
        );

    test('decodes application/problem+json delivered as a RAW STRING (Dio does not auto-parse it)', () {
      // Dio's default transformer only JSON-decodes application/json; the
      // daemon's Results.Problem responses are application/problem+json and
      // arrive as a string — the review-caught path.
      final msg = describeCalibrationActionError(en, problem409(
          '{"type":"$kBuildInProgressProblemType","title":"conflict","status":409}'));
      expect(msg, contains('already running'));
    });

    test('a request refused during a put-back of the guide camera says so, in both languages', () {
      final pt = l10nFor(const Locale('pt', 'BR'));
      const body = '{"title":"Another routine is running","status":409,'
          '"detail":"The defect map can\'t be built","reason":"another-routine-running",'
          '"routine":"guide_darks_put_back"}';
      expect(describeCalibrationActionError(en, problem409(body)),
          "Ara is putting the guide camera's settings back. Try again in a moment.");
      expect(describeCalibrationActionError(pt, problem409(body)),
          'O Ara está restaurando as configurações da câmera de guiagem. Tente de novo em instantes.');
    });

    test('still handles an already-decoded Map body', () {
      final msg = describeCalibrationActionError(
          en, problem409({'type': kGuiderNotConnectedProblemType}));
      expect(msg, contains('not connected'));
    });

    test('a 422 surfaces the daemon problem detail, or an actionable generic', () {
      DioException rejection(Object? data) => DioException(
            requestOptions: RequestOptions(path: '/darklibrary'),
            response: Response<Object?>(
              requestOptions: RequestOptions(path: '/darklibrary'),
              statusCode: 422,
              data: data,
            ),
          );
      expect(
          describeCalibrationActionError(
              en, rejection('{"title":"rejected","status":422,"detail":"capture active"}')),
          'capture active');
      expect(describeCalibrationActionError(en, rejection('{"status":422}')),
          contains('rejected the request'));
    });

    test('non-JSON string bodies and unknown types fall through to the neutral hint', () {
      expect(describeCalibrationActionError(en, problem409('<html>teapot</html>')),
          contains('Tap Refresh'));
      expect(describeCalibrationActionError(en, problem409('{"type":"something-else"}')),
          contains('Tap Refresh'));
      expect(describeCalibrationActionError(en, StateError('plain failure')),
          contains('Tap Refresh'));
    });
  });
}