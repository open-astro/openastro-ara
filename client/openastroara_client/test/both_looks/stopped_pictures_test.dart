import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart' show Way;
import 'package:openastroara/screens/simple/simple_preview_panel.dart'
    show PreviewShot, SimpleShutterButton, previewShotProvider;
import 'package:openastroara/services/live_view_api.dart';
import 'package:openastroara/state/alarm/local_emergency_stop_state.dart';
import 'package:openastroara/state/app_locale_state.dart';
import 'package:openastroara/state/imaging/live_view_frame_state.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/widgets/imaging/exposure_controls_panel.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'old_readings_rig.dart';
import 'way_in.dart';

/// #2502 — a live picture that stopped never looks live, in both looks, and it
/// takes no Stop away.

/// The rig's live view: it takes pictures until [ends], and one only when
/// [exposes] is off.
class _LiveView implements LiveViewClient {
  var runs = true;
  var exposes = false;
  var _seq = 0;

  /// What a read of the picture throws.
  Object? fails;

  /// A read of the picture gets no answer at all.
  var hangs = false;
  final told = <String>[];

  /// How often the app asked whether it runs.
  var asked = 0;

  void ends() => runs = false;

  @override
  Future<void> start({required double exposureSec, int? gain, int binX = 2, int binY = 2}) async {
    told.add('start');
    runs = true;
  }

  @override
  Future<void> stop() async {
    told.add('stop');
    runs = false;
  }

  @override
  Future<bool> isActive() async {
    asked++;
    return fails == null ? runs : throw fails!;
  }

  @override
  Future<LiveFrame?> fetchFrame({void Function()? onBytes}) async {
    if (hangs) await Completer<void>().future;
    if (fails case final why?) throw why;
    if (!runs || (exposes && _seq == 0)) return null;
    return LiveFrame(onePixel, exposes ? _seq : ++_seq, 1);
  }

  @override
  void close() {}
}

/// The look with a live view that runs, its picture on the screen.
Future<ProviderContainer> _show(
  WidgetTester tester,
  Look look,
  _LiveView live, {
  FakeRig? rig,
  RigLink? link,
  Size? size,
  bool frame = true,
}) async {
  final shell = await showLook(
    tester,
    look,
    rig ?? FakeRig(),
    size: size,
    frame: frame,
    socket: (link ?? RigLink()).call,
    overrides: [liveViewApiFactoryProvider.overrideWithValue((_) => live)],
  );
  if (look == Look.full) {
    expect(await follow(tester, look, const Way(['Live'], shows: 'Take One')), isNull);
  } else {
    shell.read(previewShotProvider.notifier).set(PreviewShot.loop);
  }
  await settle(tester);
  return shell;
}

final _live = find.text('LIVE');
final _looping = find.text('Looping');

/// The control that ends Live View: the shutter's square, or the switch.
bool _stopShown(WidgetTester tester, Look look) => look == Look.full
    ? tester.widget<Switch>(_switch).value
    : tester.widget<SimpleShutterButton>(_shutter).running;

final _shutter = find.byType(SimpleShutterButton).hitTestable().first;
final _switch = find.descendant(of: find.byType(ExposureControlsPanel), matching: find.byType(Switch)).first;

Future<void> _press(WidgetTester tester, Look look) async {
  await tester.tap(look == Look.full ? _switch : _shutter);
  await settle(tester);
}

void _looksLive(Look look, Matcher how) {
  expect(_live, how);
  if (look != Look.full) expect(_looping, how);
}

void main() {
  setUpAll(prepareLooks);

  for (final (look, size) in [(Look.phone, null), (Look.phone, const Size(844, 390)), (Look.full, null)]) {
    final name = size == null ? look.title : '${look.title}, sideways';

    testWidgets('$name: when the rig ends its live view nothing looks live within 5 seconds, '
        'one message says so, and it starts again', (tester) async {
      final live = _LiveView();
      final shell = await _show(tester, look, live, size: size);
      _looksLive(look, findsOneWidget);
      expect(_stopShown(tester, look), isTrue);

      live.ends();
      await tester.pump(const Duration(seconds: 4));
      await settle(tester);
      _looksLive(look, findsNothing);
      expect(find.textContaining('Live View stopped'), findsOneWidget);
      expect(_stopShown(tester, look), isFalse);
      // Said once, with nothing to answer.
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pump(const Duration(seconds: 25));
      await settle(tester);
      expect(find.textContaining('Live View stopped'), findsNothing);

      await _press(tester, look);
      expect(live.told, ['start']);
      _looksLive(look, findsOneWidget);
      await closeLook(tester, shell);
    });

    for (final frame in [true, false]) {
      testWidgets('$name: a loop that another device starts again is shown here, and stops here'
          '${frame ? '' : ', before the first frame of the night'}', (tester) async {
        final live = _LiveView();
        final shell = await _show(tester, look, live, size: size, frame: frame);
        live.ends();
        await tester.pump(const Duration(seconds: 2));
        await settle(tester);
        expect(_stopShown(tester, look), isFalse);
        live.runs = true;
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(seconds: 1));
        await settle(tester);
        _looksLive(look, findsOneWidget);
        await _press(tester, look);
        expect(live.told, ['stop']);
        await closeLook(tester, shell);
      });
    }

    testWidgets('$name: with no answer the picture is not live, a line says why, '
        'and Live View still stops', (tester) async {
      final live = _LiveView();
      final shell = await _show(tester, look, live, size: size);
      live.fails = DioException(requestOptions: RequestOptions(), type: DioExceptionType.connectionError);
      await tester.pump(const Duration(seconds: 1));
      _looksLive(look, findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      live.fails = null;
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      _looksLive(look, findsOneWidget);

      live.fails = DioException(requestOptions: RequestOptions(), type: DioExceptionType.connectionError);
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      _looksLive(look, findsNothing);
      final line = find.textContaining("Live View: Your rig didn't answer");
      expect(line, findsOneWidget);
      expect(line.hitTestable(), findsOneWidget, reason: 'nothing lies over it');
      expect(_stopShown(tester, look), isTrue);

      live.fails = null;
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      _looksLive(look, findsOneWidget);
      expect(line, findsNothing);

      live.hangs = true;
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      _looksLive(look, findsNothing);
      expect(find.textContaining('Live View: Your rig does not answer.'), findsOneWidget);
      await _press(tester, look);
      expect(live.told, ['stop']);
      await closeLook(tester, shell);
    });

    testWidgets('$name: with the link down the picture is not live, and Live View still stops', (tester) async {
      final live = _LiveView();
      final link = RigLink();
      final shell = await _show(tester, look, live, link: link, size: size);
      _looksLive(look, findsOneWidget);
      await dropLink(tester, link);
      _looksLive(look, findsNothing);
      expect(_stopShown(tester, look), isTrue);
      expect(shell.read(liveViewFrameProvider).active, isTrue);
      link.comeBack();
      await tester.pump(const Duration(seconds: 12));
      await settle(tester);
      _looksLive(look, findsOneWidget);
      await closeLook(tester, shell);
    });

    testWidgets('$name: a 15 second exposure stays live, the first one and the next', (tester) async {
      final live = _LiveView()..exposes = true;
      final shell = await _show(tester, look, live, size: size);
      for (var picture = 0; picture < 2; picture++) {
        for (var s = 0; s < 15; s++) {
          await tester.pump(const Duration(seconds: 1));
          _looksLive(look, findsOneWidget);
        }
        live._seq++;
      }
      expect(find.textContaining('Live View stopped'), findsNothing);
      await closeLook(tester, shell);
    });
  }

  testWidgets('Full: with another tab open an ended Live View is not asked after', (tester) async {
    final live = _LiveView();
    final shell = await _show(tester, Look.full, live);
    live.ends();
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    shell.read(selectedTabIndexProvider.notifier).select(kRunTabIndex);
    await settle(tester);
    final asked = live.asked;
    await tester.pump(const Duration(seconds: 10));
    expect(live.asked, asked);
    shell.read(selectedTabIndexProvider.notifier).select(kLiveTabIndex);
    await settle(tester);
    await tester.pump(const Duration(seconds: 4));
    expect(live.asked, greaterThan(asked));
    await closeLook(tester, shell);
  });

  testWidgets('Full: an old reading shows no calibration and no measuring as the ones of now', (tester) async {
    const live = '/api/v1/equipment/guider/live';
    for (final (calibration, verdict) in [
      ({'connected': true, 'run_state': 'complete', 'verdict': 'good'}, 'Good'),
      ({'connected': true, 'run_state': 'running'}, 'Calibrating…'),
    ]) {
      final rig = FakeRig({
        live: {'connected': true, 'app_state': 'Calibrating'},
        '$live/calibration': calibration,
        '$live/assistant': {'connected': true, 'state': 'measuring'},
      });
      final shell = await showLook(tester, Look.full, rig);
      await follow(tester, Look.full, const Way(['Live'], shows: '#guide-camera-button'));
      await tester.tap(find.byKey(const Key('guide-camera-button')));
      await settle(tester);
      expect(find.text(verdict), findsOneWidget);
      rig.silent.add(live);
      for (var s = 0; s < 8; s++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text(verdict), findsNothing);
      expect(tester.widget<ButtonStyleButton>(find.byKey(const Key('guide-camera-stop'))).enabled, isTrue);

      rig.silent.clear();
      for (var s = 0; s < 8; s++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text(verdict), findsOneWidget);
      await tester.tap(find.byKey(const Key('guide-camera-assistant')));
      await settle(tester);
      expect(find.text('Measuring drift…'), findsOneWidget);
      rig.silent.add(live);
      for (var s = 0; s < 8; s++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('Measuring drift…'), findsNothing);
      expect(
        tester.widget<ButtonStyleButton>(find.byKey(const Key('guiding-assistant-stop'))).enabled,
        isTrue,
      );
      await closeLook(tester, shell);
    }
  });

  for (final look in [Look.phone, Look.full]) {
    testWidgets('${look.title}: Live View that ended with the camera gone says so', (tester) async {
      final live = _LiveView();
      final rig = FakeRig();
      final shell = await _show(tester, look, live, rig: rig);
      rig.answers[devicePath('camera')] = {
        ...rig.answers[devicePath('camera')]! as Map<String, Object?>,
        'state': 'disconnected',
      };
      live.ends();
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(find.textContaining('Live View stopped'), findsOneWidget);
      expect(find.textContaining('No camera is connected.'), findsOneWidget);
      await closeLook(tester, shell);
    });
  }

  for (final look in [Look.phone, Look.full]) {
    testWidgets('${look.title}: an Emergency Stop here says itself that it ended Live View, '
        'and keeps quiet about no later one', (tester) async {
      final live = _LiveView();
      final shell = await _show(tester, look, live);
      final said = find.textContaining('Live View stopped');
      Future<void> end() async {
        live.ends();
        await tester.pump(const Duration(seconds: 1));
        await settle(tester);
        expect(_live, findsNothing);
      }

      shell.read(localEmergencyStopProvider.notifier).pressed();
      await end();
      expect(said, findsNothing);
      await _press(tester, look);
      expect(_live, findsOneWidget);
      await end();
      expect(said, findsOneWidget);
      await closeLook(tester, shell);
    });
  }

  for (final look in [Look.phone, Look.full]) {
    testWidgets('${look.title}: an Emergency Stop that failed does not keep back that Live View stopped', (
      tester,
    ) async {
      final live = _LiveView();
      final shell = await _show(tester, look, live);
      shell.read(localEmergencyStopProvider.notifier).pressed();
      shell.read(emergencyStopInFlightProvider.notifier)
        ..begin()
        ..end(() {});
      live.ends();
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(find.textContaining('Live View stopped'), findsOneWidget);
      await closeLook(tester, shell);
    });
  }

  for (final (size, scale) in [(null, 1.0), (null, 1.3), (const Size(320, 568), 1.0), (const Size(320, 568), 1.3)]) {
    final name = '${size == null ? 'Full' : 'Full, 320 wide'}, text at $scale';
    testWidgets('$name: the guide camera window and its assistant say in full why their picture is old', (
      tester,
    ) async {
      const live = '/api/v1/equipment/guider/live';
      final rig = FakeRig({
        live: {'connected': true, 'app_state': 'Selected', 'multi_star_enabled': true},
        '$live/assistant': {'connected': true, 'state': 'idle'},
      });
      final shell = await showLook(tester, Look.full, rig);
      expect(await follow(tester, Look.full, const Way(['Live'], shows: '#guide-camera-button')), isNull);
      // Standard is made for a wider screen: other rows of it do not fit in 320.
      final report = FlutterError.onError;
      FlutterError.onError = (details) {
        if (size == null || !'${details.exception}'.contains('overflowed')) report!(details);
      };
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final (button, line) in [
        ('guide-camera-button', 'guide-camera-hint'),
        ('guide-camera-assistant', 'guiding-assistant-old'),
      ]) {
        await tester.tap(find.byKey(Key(button)));
        await settle(tester);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        if (size != null) tester.view.physicalSize = size;
        rig.silent.add(live);
        for (var s = 0; s < 8; s++) {
          await tester.pump(const Duration(seconds: 1));
        }
        for (final (locale, why) in [
          (const Locale('en'), 'Could not reach the guider. Check the connection and try again.'),
          (const Locale('pt', 'BR'), 'Não foi possível falar com o guia. Verifique a conexão e tente de novo.'),
        ]) {
          shell.read(appLocaleProvider.notifier).set(locale);
          await settle(tester);
          final words = find.descendant(of: find.byKey(Key(line)), matching: find.text(why, findRichText: true));
          expect(words, findsOneWidget, reason: '$line $locale');
          expect(tester.renderObject<RenderParagraph>(words).didExceedMaxLines, isFalse);
          final at = tester.getRect(words);
          expect(at.width, greaterThan(100));
          expect(tester.getRect(find.byType(Dialog).last).expandToInclude(at), tester.getRect(find.byType(Dialog).last));
        }
        shell.read(appLocaleProvider.notifier).set(const Locale('en'));
        rig.silent.clear();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        tester.view.physicalSize = Look.full.size;
        for (var s = 0; s < 8; s++) {
          await tester.pump(const Duration(seconds: 1));
        }
      }
      FlutterError.onError = report;
      await closeLook(tester, shell);
    });
  }
}
