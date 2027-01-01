import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/guider_calibration_view.dart';
import 'package:openastroara/models/guider_live.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/models/guider_advanced_settings.dart';
import 'package:openastroara/services/guider_advanced_api.dart';
import 'package:openastroara/services/guider_api.dart';
import 'package:openastroara/services/guider_live_api.dart';
import 'package:openastroara/state/guider/guider_live_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/state/imaging/main_camera_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/widgets/imaging/guide_calibration_panel.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/guiding_assistant.dart';
import 'package:openastroara/models/guiding_tune.dart';
import 'package:openastroara/services/guiding_assistant_api.dart';
import 'package:openastroara/state/guider/guiding_assistant_state.dart';
import 'package:openastroara/state/guider/guiding_tune_state.dart';
import 'package:openastroara/widgets/imaging/guide_camera_panel.dart';
import 'package:openastroara/widgets/imaging/guider_advanced_dialog.dart';
import 'package:openastroara/widgets/imaging/guiding_assistant_dialog.dart';

import '../../support/real_fonts.dart';

/// Serves one live view; records the actions.
class _FakeLive implements GuiderLiveClient {
  GuiderLive view;
  bool silent = false;
  bool refuses = false;
  final calls = <String>[];
  _FakeLive(this.view);
  @override
  Future<GuiderLive> getLive() async =>
      silent ? throw StateError('no answer') : view;
  // A real 1×1 PNG: Image.memory decodes it, so the overlay and tap layers mount.
  static final Uint8List _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );
  @override
  Future<Uint8List?> getFrame() async => view.hasFrame ? _png : null;
  @override
  Future<void> loop() async => calls.add('loop');
  @override
  Future<void> stop() async => calls.add('stop');
  @override
  Future<void> selectStar(double x, double y) async =>
      calls.add('select $x $y');
  @override
  Future<void> deselectStar() async => refuses ? throw StateError('no usable star') : calls.add('deselect');
  @override
  Future<void> findStar() async {}
  GuiderCalibrationView calibration = const GuiderCalibrationView(
    connected: true,
    verdict: 'redo',
    verdictReason: 'No calibration stored — the next guide start calibrates.',
  );
  bool calibrationFails = false;
  @override
  Future<GuiderCalibrationView> getCalibration() async {
    if (calibrationFails) throw StateError('calibration read failed');
    return calibration;
  }

  @override
  Future<List<Map<String, dynamic>>> getHistory() async => const [];
  @override
  Future<void> clearCalibration() async => calls.add('clear_calibration');
  @override
  void close() {}
}

/// The profile block and the apply call behind the multi-star chip; applying
/// makes the (fake) guider report the profile's value.
class _FakeAdvanced implements GuiderAdvancedClient {
  final _FakeLive live;
  GuiderAdvancedSettings profile = GuiderAdvancedSettings.empty;
  int applies = 0;
  _FakeAdvanced(this.live);
  @override
  Future<({GuiderAdvancedSettings value, String? etag})> getProfile() async =>
      (value: profile, etag: '"v1"');
  @override
  Future<({GuiderAdvancedSettings value, String? etag})> putProfile(
    GuiderAdvancedSettings s, {
    String? ifMatch,
  }) async => (value: profile = s, etag: '"v2"');
  @override
  Future<GuiderAdvancedView> getGuider() async =>
      GuiderAdvancedView.disconnected;
  @override
  Future<void> pushTuning() async {}
  @override
  Future<void> applyMultiStar() async {
    applies++;
    final on = profile['multi_star_enabled'] != false;
    live.view = GuiderLive.fromJson({
      'connected': true,
      'app_state': 'Looping',
      'multi_star_enabled': on,
    });
  }

  @override
  void close() {}
}

/// Records the guider's start (the panel's Guide button).
class _FakeGuider implements GuiderClient {
  int starts = 0;
  @override
  Future<GuiderStatus?> getStatus() async => null;
  @override
  Future<String?> startGuiding() async {
    starts++;
    return null;
  }
  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _FakeAssistant implements GuidingAssistantClient {
  @override
  Future<GuidingAssistantStatus> getStatus() async =>
      const GuidingAssistantStatus(connected: true, state: 'idle');
  @override
  Future<GuidingAssistantStatus> start({
    double? durationSec,
    required bool measureBacklash,
  }) async => throw UnimplementedError();
  @override
  Future<GuidingAssistantStatus> stop() async => throw UnimplementedError();
  @override
  Future<List<String>> apply(List<String> which) async =>
      throw UnimplementedError();
  @override
  void close() {}
}

Future<void> _pumpPanel(
  WidgetTester t,
  _FakeLive fake, {
  _FakeGuider? guider,
  SequenceRunStateNotifier Function() run = _IdleRun.new,
  bool guidingStepRuns = false,
  bool linkUp = true,
  Locale? locale,
  Widget home = const Scaffold(
    body: SizedBox(width: 1000, height: 600, child: GuideCameraPanel()),
  ),
}) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        sequenceRunStateProvider.overrideWith(run),
        rigCameraTakingFramesProvider.overrideWithValue(false),
        serverLinkUpProvider.overrideWithValue(linkUp),
        activeServerProvider.overrideWithValue(
          const AraServer(hostname: 'localhost', port: 5555),
        ),
        guiderLiveApiFactoryProvider.overrideWithValue((_) => fake),
        guiderApiFactoryProvider.overrideWithValue(
          (_) => guider ?? _FakeGuider(),
        ),
        // A start listens for its outcome event (#1664): no socket in a test.
        wsEventsProvider.overrideWith((ref) => const Stream<WsEvent>.empty()),
        guidingAssistantApiFactoryProvider.overrideWithValue(
          (_) => _FakeAssistant(),
        ),
        guidingTuneProvider.overrideWith(() => _Tune(guidingStepRuns)),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    ),
  );
  await t.pump();
  await t.pump();
}

/// The Checklist's Guiding step, with no rig behind it.
class _Tune extends GuidingTuneNotifier {
  _Tune(this.runs);
  final bool runs;
  @override
  GuidingTuneState build() => GuidingTuneState(
    tune: runs ? const GuidingTune(state: 'calibrating') : GuidingTune.empty,
    loaded: true,
  );
}

GuiderLive _looping([String app = 'Looping']) => GuiderLive.fromJson({
  'connected': true,
  'app_state': app,
  'frame_width': 1280,
  'frame_height': 960,
  'lock_x': 640.0,
  'lock_y': 480.0,
  'search_region': 15,
  'snr': 42.0,
  'star_mass': 12300.0,
  'multi_star_enabled': true,
  'stars': [
    {'x': 640.0, 'y': 480.0, 'snr': 42.0},
    {'x': 100.0, 'y': 200.0, 'snr': 12.0},
  ],
  'has_frame': true,
});

class _FakeRun extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async =>
      const SequenceRunStateInfo(runId: 'r1', state: SequenceRunState.running);
}

class _PausedRun extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async =>
      const SequenceRunStateInfo(runId: 'r1', state: SequenceRunState.paused);
}

class _IdleRun extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => null;
}

void main() {
  setUpAll(loadRealFonts);

  for (final (how, down) in [('with the link down', true), ('after four failed reads', false)]) {
    testWidgets('$how the guide camera shows no old guiding, and its Stop works', (t) async {
      final fake = _FakeLive(GuiderLive.fromJson({'connected': true, 'app_state': 'Guiding', 'snr': 42.0}));
      Text summary() => t.widget<Text>(find.byKey(const Key('guide-camera-summary')));
      await _pumpPanel(t, fake);
      expect(summary().data, 'Guiding · SNR 42');
      if (down) {
        await t.pumpWidget(const SizedBox());
        await _pumpPanel(t, fake, linkUp: false);
      } else {
        fake.silent = true;
        await t.pump(const Duration(seconds: 1));
        await t.pump(const Duration(seconds: 1));
        await t.pump(const Duration(seconds: 1));
        expect(summary().data, 'Guiding · SNR 42', reason: 'a blip changes nothing');
        await t.pump(const Duration(seconds: 1));
      }
      expect(find.byKey(const Key('guide-camera-summary')), findsNothing);
      final why = t.widget<Text>(find.byKey(const Key('guide-camera-hint')));
      expect(why.data, down ? 'Rig not connected' : 'Could not reach the guider. Check the connection and try again.');
      expect(why.style!.color, AraColors.textSecondary);
      await t.tap(find.text('Stop guiding'));
      await t.pump();
      expect(fake.calls, ['stop']);
      fake.silent = false;
      await t.pump(const Duration(seconds: 1));
      if (!down) expect(summary().data, 'Guiding · SNR 42');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('$how the guide camera offers no command but Stop, and its picture is the LAST', (t) async {
      for (final app in ['Stopped', 'Selected']) {
        final fake = _FakeLive(_looping(app));
        VoidCallback? press(String label) => t
            .widget<ButtonStyleButton>(
              find.ancestor(of: find.text(label), matching: find.bySubtype<ButtonStyleButton>()),
            )
            .onPressed;
        VoidCallback? chip() => t.widget<ActionChip>(find.byKey(const Key('guide-camera-multistar'))).onPressed;
        await _pumpPanel(t, fake);
        expect(find.text('LAST'), findsNothing);
        for (final on in [
          press(app == 'Stopped' ? 'Loop' : 'Stop'),
          press('Guide'),
          press('Deselect star'),
          press('Clear calibration'),
          chip(),
        ]) {
          expect(on, isNotNull, reason: app);
        }
        if (down) {
          await t.pumpWidget(const SizedBox());
          await _pumpPanel(t, fake, linkUp: false);
        } else {
          fake.silent = true;
          // A stopped guider is read every 3 s.
          for (var s = 0; s < 12; s++) {
            await t.pump(const Duration(seconds: 1));
          }
        }
        expect(find.text('LAST'), findsOneWidget);
        for (final off in [press('Loop'), press('Guide'), press('Deselect star'), chip()]) {
          expect(off, isNull, reason: app);
        }
        expect(find.text('Clear calibration'), findsNothing);
        await t.tapAt(t.getCenter(find.byType(GuideCameraView)));
        await t.pump();
        expect(fake.calls, isEmpty);
        expect(press('Stop'), app == 'Stopped' ? isNull : isNotNull);
        await t.pumpWidget(const SizedBox());
      }
    });
  }

  testWidgets('a command refused before the guider went silent does not hide why the picture is old', (t) async {
    final fake = _FakeLive(_looping())..refuses = true;
    await _pumpPanel(t, fake);
    await t.tap(find.text('Deselect star'));
    await t.pump();
    fake.silent = true;
    for (var s = 0; s < 5; s++) {
      await t.pump(const Duration(seconds: 1));
    }
    final why = t.widget<Text>(find.byKey(const Key('guide-camera-hint')));
    expect(why.data, 'Could not reach the guider. Check the connection and try again.');
    expect(why.style!.color, AraColors.textSecondary);
    final refused = t.widget<Text>(find.textContaining('no usable star'));
    expect(refused.style!.color, AraColors.accentError);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a paused run shows the line and Resume; Clear calibration and Guide work (#1589)', (t) async {
    final fake = _FakeLive(GuiderLive.fromJson({'connected': true, 'app_state': 'Stopped'}));
    final guider = _FakeGuider();
    await _pumpPanel(t, fake, guider: guider, run: _PausedRun.new);
    expect(find.text('The run is paused. Press Resume to carry on.'), findsOneWidget);
    expect(find.byKey(const Key('paused-run-resume')), findsOneWidget);
    await t.tap(find.text('Clear calibration'));
    await t.pump();
    await t.pump();
    expect(fake.calls, contains('clear_calibration'));
    await t.tap(find.byKey(const Key('guide-camera-guide')));
    await t.pump();
    expect(guider.starts, 1);
  });

  testWidgets('Clear calibration is off while the Guiding step runs, and says why', (t) async {
    final fake = _FakeLive(_looping());
    await _pumpPanel(t, fake, guidingStepRuns: true, locale: const Locale('pt', 'BR'));
    expect(find.textContaining('A etapa de Guiagem está em andamento.'), findsOneWidget);
    await t.tap(find.text('Clear calibration'));
    await t.pump();
    expect(fake.calls, isNot(contains('clear_calibration')));
  });

  testWidgets('the calibration fits at large text, and shows why Clear calibration is off', (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    for (final height in [668.0, 800.0]) {
      for (final (locale, why) in [
        (const Locale('en'), 'The Guiding step is running.'),
        (const Locale('pt', 'BR'), 'A etapa de Guiagem está em andamento.'),
      ]) {
        t.view.physicalSize = Size(1280, height);
        final fake = _FakeLive(_looping())
          ..calibration = const GuiderCalibrationView(
            connected: true,
            runState: 'complete',
            verdict: 'good',
            verdictReason: 'RA and Dec axes are square and both rates are in range.',
            data: GuiderCalibrationData(
              calibrated: true,
              xAngleDeg: 12.3,
              yAngleDeg: 102.1,
              xRatePxPerSec: 5.12,
              yRatePxPerSec: 4.98,
              declinationDeg: 41.2,
              orthogonalityErrorDeg: 0.2,
            ),
          );
        await _pumpPanel(
          t,
          fake,
          guidingStepRuns: true,
          locale: locale,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showGuideCameraDialog(context),
              child: const Text('open'),
            ),
          ),
        );
        await t.tap(find.text('open'));
        for (var i = 0; i < 5; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        final at = '$locale, $height high';
        expect(t.takeException(), isNull, reason: at);
        final sentence = t.getRect(find.textContaining(why));
        final list = t.getRect(
          find.ancestor(
            of: find.textContaining(why),
            matching: find.byType(SingleChildScrollView),
          ),
        );
        expect(list.contains(sentence.bottomLeft - const Offset(0, 1)), isTrue, reason: at);
        expect(sentence.top, greaterThanOrEqualTo(list.top), reason: at);
        final clear = t.getRect(find.text('Clear calibration'));
        expect(clear.bottom, lessThan(t.getRect(find.byType(GuideCameraPanel)).bottom), reason: at);
        expect(
          t.getSize(find.byWidgetPredicate((w) => w is Container && w.color == AraColors.frameBackdrop).last).height,
          greaterThan(20),
          reason: 'the plot is still there: $at',
        );
        await t.pumpWidget(const SizedBox());
      }
    }
  });

  test('the live view parses and summarises', () {
    final v = _looping();
    expect(v.connected, isTrue);
    expect(v.isLooping, isTrue);
    expect(v.hasLock, isTrue);
    expect(v.stars, hasLength(2));
    expect(
      v.summary,
      'Looping',
      reason: 'the last guide frame\'s SNR is not shown while looping',
    );
    expect(
      GuiderLive.fromJson({
        'connected': true,
        'app_state': 'Guiding',
        'snr': 42.0,
        'star_mass': 12300.0,
      }).summary,
      'Guiding · SNR 42 · mass 12.3k',
    );
    expect(
      GuiderLive.fromJson({'connected': false}).summary,
      'Guider not connected',
    );
    expect(
      GuiderLive.fromJson({'connected': true, 'app_state': 'LostLock'}).summary,
      'Star lost',
    );
  });

  testWidgets(
    'the multi-star chip toggles the setting and shows what the guider reports',
    (t) async {
      final fake = _FakeLive(
        GuiderLive.fromJson({
          'connected': true,
          'app_state': 'Looping',
          'multi_star_enabled': true,
        }),
      );
      final adv = _FakeAdvanced(fake);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            sequenceRunStateProvider.overrideWith(_IdleRun.new),
            rigCameraTakingFramesProvider.overrideWithValue(false),
            activeServerProvider.overrideWithValue(
              const AraServer(hostname: 'localhost', port: 5555),
            ),
            serverLinkUpProvider.overrideWithValue(true),
            guiderLiveApiFactoryProvider.overrideWithValue((_) => fake),
            guidingTuneProvider.overrideWith(() => _Tune(false)),
            guiderAdvancedApiFactoryProvider.overrideWithValue((_) => adv),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 1000,
                height: 600,
                child: GuideCameraPanel(),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump();
      final chip = find.byKey(const Key('guide-camera-multistar'));
      expect(find.text('Multi-star'), findsOneWidget);
      expect(
        t.getSemantics(find.bySemanticsLabel('Multi-star guiding')),
        matchesSemantics(
          isButton: true,
          hasToggledState: true,
          isToggled: true,
          label: 'Multi-star guiding',
          hasTapAction: true,
          hasEnabledState: true,
          isEnabled: true,
        ),
      );

      await t.tap(chip);
      await t.pump();
      await t.pump();
      expect(adv.applies, 1);
      expect(
        adv.profile['multi_star_enabled'],
        false,
        reason: 'the tap writes the setting',
      );
      expect(
        find.text('Single star'),
        findsOneWidget,
        reason: 'the chip reads the guider, not the tap',
      );

      await t.tap(chip);
      await t.pump();
      await t.pump();
      expect(adv.profile['multi_star_enabled'], true);
      expect(find.text('Multi-star'), findsOneWidget);
    },
  );

  testWidgets('a tap on the picture picks a star, and a screen reader finds nothing there to tap (#2465)', (t) async {
    final handle = t.ensureSemantics();
    final fake = _FakeLive(_looping());
    await _pumpPanel(t, fake);
    final picture = t.getRect(find.byType(GuideCameraView));

    // Every node under the picture's middle: where a double tap would land.
    final there = <SemanticsNode>[];
    void walk(SemanticsNode node, Matrix4 at) {
      final here = node.transform == null ? at : at.multiplied(node.transform!);
      final box = MatrixUtils.transformRect(here, node.rect);
      if (picture.contains(box.center)) there.add(node);
      node.visitChildren((child) {
        walk(child, here);
        return true;
      });
    }

    // The root is in physical pixels.
    final scale = 1 / t.view.devicePixelRatio;
    walk(t.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!, Matrix4.diagonal3Values(scale, scale, 1));
    expect(
      [
        for (final n in there)
          if (n.getSemanticsData() case final d
              when d.hasAction(SemanticsAction.tap) || d.flagsCollection.isImage)
            d,
      ],
      isEmpty,
    );
    expect(fake.calls, isEmpty);

    await t.tapAt(picture.center);
    await t.pump();
    expect(fake.calls.single, startsWith('select '));
    handle.dispose();
  });

  testWidgets('the multi-star chip is disabled while guiding', (t) async {
    final fake = _FakeLive(
      GuiderLive.fromJson({
        'connected': true,
        'app_state': 'Guiding',
        'multi_star_enabled': true,
      }),
    );
    final adv = _FakeAdvanced(fake);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          sequenceRunStateProvider.overrideWith(_IdleRun.new),
          rigCameraTakingFramesProvider.overrideWithValue(false),
          activeServerProvider.overrideWithValue(
            const AraServer(hostname: 'localhost', port: 5555),
          ),
          serverLinkUpProvider.overrideWithValue(true),
          guiderLiveApiFactoryProvider.overrideWithValue((_) => fake),
          guidingTuneProvider.overrideWith(() => _Tune(false)),
          guiderAdvancedApiFactoryProvider.overrideWithValue((_) => adv),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 1000, height: 600, child: GuideCameraPanel()),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    expect(
      t
          .widget<ActionChip>(find.byKey(const Key('guide-camera-multistar')))
          .onPressed,
      isNull,
    );
    expect(adv.applies, 0);
  });

  testWidgets('the multi-star chip is disabled while a sequence runs', (
    t,
  ) async {
    // Between targets the guider is stopped, but applying would release its equipment under the run.
    final fake = _FakeLive(
      GuiderLive.fromJson({
        'connected': true,
        'app_state': 'Stopped',
        'multi_star_enabled': true,
      }),
    );
    final adv = _FakeAdvanced(fake);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          rigCameraTakingFramesProvider.overrideWithValue(false),
          activeServerProvider.overrideWithValue(
            const AraServer(hostname: 'localhost', port: 5555),
          ),
          serverLinkUpProvider.overrideWithValue(true),
          guiderLiveApiFactoryProvider.overrideWithValue((_) => fake),
          guidingTuneProvider.overrideWith(() => _Tune(false)),
          guiderAdvancedApiFactoryProvider.overrideWithValue((_) => adv),
          sequenceRunStateProvider.overrideWith(_FakeRun.new),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 1000, height: 600, child: GuideCameraPanel()),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    expect(
      t
          .widget<ActionChip>(find.byKey(const Key('guide-camera-multistar')))
          .onPressed,
      isNull,
    );
    expect(adv.applies, 0);
  });

  testWidgets('a paused guide offers Stop guiding, not Loop', (t) async {
    final fake = _FakeLive(
      GuiderLive.fromJson({'connected': true, 'app_state': 'Paused'}),
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          sequenceRunStateProvider.overrideWith(_IdleRun.new),
          rigCameraTakingFramesProvider.overrideWithValue(false),
          activeServerProvider.overrideWithValue(
            const AraServer(hostname: 'localhost', port: 5555),
          ),
          serverLinkUpProvider.overrideWithValue(true),
          guiderLiveApiFactoryProvider.overrideWithValue((_) => fake),
          guidingTuneProvider.overrideWith(() => _Tune(false)),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 1000, height: 600, child: GuideCameraPanel()),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    expect(
      t
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Loop'))
          .onPressed,
      isNull,
      reason: 'Loop would throw the paused guide away',
    );
    expect(
      t
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Stop guiding'),
          )
          .onPressed,
      isNotNull,
    );
  });

  // 2026-10-17: the panel's "Stop" quietly ended a run's guiding, and
  // nothing in the client could start it again.
  testWidgets('while guiding, Stop says Stop guiding and Guide is off', (
    t,
  ) async {
    final fake = _FakeLive(
      GuiderLive.fromJson({'connected': true, 'app_state': 'Guiding'}),
    );
    await _pumpPanel(t, fake);
    expect(
      find.descendant(
        of: find.byKey(const Key('guide-camera-stop')),
        matching: find.text('Stop guiding'),
      ),
      findsOneWidget,
    );
    expect(
      t
          .widget<FilledButton>(find.byKey(const Key('guide-camera-guide')))
          .onPressed,
      isNull,
    );
  });

  // A lost star is still a guiding phase, so Stop guiding stays, but Guide
  // must be on to pick the guide back up.
  testWidgets('a lost lock offers both Guide and Stop guiding', (t) async {
    final fake = _FakeLive(
      GuiderLive.fromJson({'connected': true, 'app_state': 'LostLock'}),
    );
    final guider = _FakeGuider();
    await _pumpPanel(t, fake, guider: guider);
    expect(
      find.descendant(
        of: find.byKey(const Key('guide-camera-stop')),
        matching: find.text('Stop guiding'),
      ),
      findsOneWidget,
    );
    expect(
      t
          .widget<FilledButton>(find.byKey(const Key('guide-camera-guide')))
          .onPressed,
      isNotNull,
    );

    await t.tap(find.byKey(const Key('guide-camera-guide')));
    await t.pump();
    await t.pump();

    expect(guider.starts, 1);
  });

  testWidgets('a stopped guider can Guide again from the panel', (t) async {
    final fake = _FakeLive(
      GuiderLive.fromJson({'connected': true, 'app_state': 'Stopped'}),
    );
    final guider = _FakeGuider();
    await _pumpPanel(t, fake, guider: guider);
    expect(
      find.descendant(
        of: find.byKey(const Key('guide-camera-stop')),
        matching: find.text('Stop'),
      ),
      findsOneWidget,
    );

    await t.tap(find.byKey(const Key('guide-camera-guide')));
    await t.pump();
    await t.pump();

    expect(guider.starts, 1);
  });

  test('frame pixels map onto a BoxFit.contain picture', () {
    // 1280×960 in a 1000×500 box: scale 0.5208, picture 666.7×500, 166.7 px letterbox each side.
    const box = Size(1000, 500);
    final centre = GuideMarksPainter.toCanvas(640, 480, 1280, 960, box);
    expect(centre.dx, closeTo(500, 0.01));
    expect(centre.dy, closeTo(250, 0.01));
    final origin = GuideMarksPainter.toCanvas(0, 0, 1280, 960, box);
    expect(origin.dx, closeTo(166.67, 0.01));
    expect(origin.dy, closeTo(0, 0.01));
    expect(
      GuideMarksPainter.scaleFor(1280, 960, box),
      closeTo(500 / 960, 1e-9),
    );
  });

  testWidgets(
    'the panel shows the guider state and sends a tap as a star pick',
    (t) async {
      final fake = _FakeLive(_looping());
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            sequenceRunStateProvider.overrideWith(_IdleRun.new),
            rigCameraTakingFramesProvider.overrideWithValue(false),
            activeServerProvider.overrideWithValue(
              const AraServer(hostname: 'localhost', port: 5555),
            ),
            serverLinkUpProvider.overrideWithValue(true),
            guiderLiveApiFactoryProvider.overrideWithValue((_) => fake),
            guiderApiFactoryProvider.overrideWithValue((_) => _FakeGuider()),
            wsEventsProvider.overrideWith((ref) => const Stream<WsEvent>.empty()),
            guidingTuneProvider.overrideWith(() => _Tune(false)),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 1000,
                height: 600,
                child: GuideCameraPanel(),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump();
      expect(find.text('Looping'), findsOneWidget);
      expect(find.text('Multi-star'), findsOneWidget);
      expect(find.byKey(const Key('guide-camera-hint')), findsOneWidget);
      // Tap the picture's centre: the frame's middle in guide pixels.
      await t.tap(find.byType(GuideCameraView));
      await t.pump();
      await t.pump();
      expect(
        fake.calls.where((c) => c.startsWith('select')),
        hasLength(1),
        reason: fake.calls.join(','),
      );
      final pick = fake.calls
          .firstWhere((c) => c.startsWith('select'))
          .split(' ');
      expect(double.parse(pick[1]), closeTo(640, 3));
      expect(double.parse(pick[2]), closeTo(480, 3));
      // Stop is the live action while looping; Loop is not.
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Loop'))
            .onPressed,
        isNull,
      );
      await t.tap(find.widgetWithText(FilledButton, 'Stop'));
      await t.pump();
      expect(fake.calls, contains('stop'));
    },
  );

  test(
    'the calibration view parses and the plot scale fits the farthest step',
    () {
      final v = GuiderCalibrationView.fromJson({
        'connected': true,
        'run_state': 'complete',
        'steps': [
          {'direction': 'West', 'step': 1, 'dx': -1.3, 'dy': -0.1, 'dist': 1.3},
          {'direction': 'West', 'step': 2, 'dx': -2.5, 'dy': -0.6, 'dist': 2.6},
          {'direction': 'North', 'step': 1, 'dx': -0.6, 'dy': 2.0, 'dist': 2.1},
          {
            'direction': 'North',
            'step': 8,
            'dx': -5.3,
            'dy': 13.4,
            'dist': 14.4,
          },
        ],
        'data': {
          'calibrated': true,
          'x_angle_deg': 172.4,
          'y_angle_deg': 84.1,
          'x_rate_px_per_sec': 12.1,
          'y_rate_px_per_sec': 11.6,
          'declination_deg': 44.2,
          'orthogonality_error_deg': 1.7,
        },
        'verdict': 'good',
      });
      expect(v.steps, hasLength(4));
      expect(v.steps.first.isRa, isTrue);
      expect(v.steps.last.isRa, isFalse);
      expect(v.data!.orthogonalityErrorDeg, 1.7);
      expect(v.verdict, 'good');
      expect(GuideCalibrationPanel.verdictStyle(v).$1, 'Good');
      expect(
        GuideCalibrationPanel.verdictStyle(
          const GuiderCalibrationView(connected: true, runState: 'running'),
        ).$1,
        'Calibrating…',
      );
      expect(
        GuideCalibrationPanel.verdictStyle(GuiderCalibrationView.disconnected)
            .$1,
        'No guider',
      );
      // 13.4 px is the farthest step: it lands 12% inside a 200-px square's half-side.
      expect(
        CalibrationStepsPainter.scaleFor(v.steps, 200) * 13.4,
        closeTo(88, 1e-9),
      );
    },
  );

  testWidgets('the panel shows the calibration verdict and clears on request', (
    t,
  ) async {
    final fake = _FakeLive(_looping());
    fake.calibration = const GuiderCalibrationView(
      connected: true,
      runState: 'complete',
      verdict: 'check',
      verdictReason: 'RA and Dec axes are 15° from square — the mount or camera may have moved during calibration.',
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          sequenceRunStateProvider.overrideWith(_IdleRun.new),
          rigCameraTakingFramesProvider.overrideWithValue(false),
          activeServerProvider.overrideWithValue(
            const AraServer(hostname: 'localhost', port: 5555),
          ),
          serverLinkUpProvider.overrideWithValue(true),
          guiderLiveApiFactoryProvider.overrideWithValue((_) => fake),
          guidingTuneProvider.overrideWith(() => _Tune(false)),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 1000, height: 600, child: GuideCameraPanel()),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    expect(find.byKey(const Key('calibration-verdict')), findsOneWidget);
    expect(find.text('Check'), findsOneWidget);
    expect(find.textContaining('15° from square'), findsOneWidget);
    await t.tap(find.text('Clear calibration'));
    await t.pump();
    expect(fake.calls, contains('clear_calibration'));
  });

  testWidgets('a failed calibration read keeps the picture and the state', (
    t,
  ) async {
    final fake = _FakeLive(_looping())..calibrationFails = true;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          sequenceRunStateProvider.overrideWith(_IdleRun.new),
          rigCameraTakingFramesProvider.overrideWithValue(false),
          activeServerProvider.overrideWithValue(
            const AraServer(hostname: 'localhost', port: 5555),
          ),
          serverLinkUpProvider.overrideWithValue(true),
          guiderLiveApiFactoryProvider.overrideWithValue((_) => fake),
          guidingTuneProvider.overrideWith(() => _Tune(false)),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 1000, height: 600, child: GuideCameraPanel()),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    expect(
      find.text('Looping · SNR 42 · mass 12.3k'),
      findsNothing,
      reason: 'SNR only while guiding',
    );
    expect(find.byKey(const Key('guide-camera-summary')), findsOneWidget);
    expect(
      find.textContaining('Looping'),
      findsWidgets,
      reason: 'the live state still landed',
    );
    expect(
      find.textContaining('calibration read failed'),
      findsNothing,
      reason: 'no error for the side column',
    );
  });

  // #1364 item 4 — the header's assistant button opens the Guiding Assistant.
  testWidgets('the assistant button opens the Guiding Assistant dialog', (
    t,
  ) async {
    final fake = _FakeLive(GuiderLive.disconnected);
    await _pumpPanel(t, fake);
    await t.tap(find.byKey(const Key('guide-camera-assistant')));
    await t.pump();
    await t.pump();
    expect(find.byType(GuidingAssistantPanel), findsOneWidget);
    expect(
      t.widget<Text>(find.byKey(const Key('guiding-assistant-headline'))).data,
      startsWith('Not ready'),
    );
  });
}
