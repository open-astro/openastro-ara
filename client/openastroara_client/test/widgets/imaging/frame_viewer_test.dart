import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/state/imaging/last_frame_state.dart';
import 'package:openastroara/state/imaging/live_view_frame_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';
import 'package:openastroara/widgets/imaging/frame_viewer.dart';

import '../../support/screen_words.dart';

class _LastFrame extends LastCapturedFrameId {
  @override
  String? build() => 'frame-1';
}

class _NoFrame extends LastCapturedFrameId {
  @override
  String? build() => null;
}

/// An 800×600 PNG, the size of the simulator camera's frames.
Future<Uint8List> _png(WidgetTester t) async => (await t.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 800, 600), Paint()..color = Colors.white);
      final image = await recorder.endRecording().toImage(800, 600);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    }))!;

double _scale(WidgetTester t) =>
    t.widget<InteractiveViewer>(find.byType(InteractiveViewer)).transformationController!.value.entry(0, 0);

class _Live extends LiveViewFrameNotifier {
  _Live(this.shown);
  final LiveFrameState shown;
  @override
  LiveFrameState build() => shown;
}

void main() {
  testWidgets('the viewer says in Brazilian Portuguese what it waits for (#1751)', (t) async {
    final bytes = await _png(t);
    for (final (live, says) in [
      (
        const LiveFrameState(),
        ['Nenhum quadro ainda', 'Use Fazer um quadro para capturar ou inicie uma sequência na aba Sequência'],
      ),
      (const LiveFrameState(active: true), ['Iniciando o Live View…', 'AO VIVO']),
      (const LiveFrameState(active: true, silent: true), ['Live View: Seu setup não responde.']),
      (LiveFrameState(active: true, jpeg: bytes, error: 'x', silent: true), ['ÚLTIMO', 'Live View: Não foi possível fazer isso.']),
    ]) {
      await t.pumpWidget(ProviderScope(
        overrides: [
          liveViewFrameProvider.overrideWith(() => _Live(live)),
          serverLinkUpProvider.overrideWithValue(true),
          lastCapturedFrameIdProvider.overrideWith(_NoFrame.new),
        ],
        child: MaterialApp(
          locale: const Locale('pt', 'BR'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: FrameViewer()),
        ),
      ));
      await t.pump();
      expect(wordsIn(t, find.byType(FrameViewer)), says);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets("Live View over the picture says the rig's own reason, not a status code", (t) async {
    final options = RequestOptions(path: '/frame');
    await t.pumpWidget(ProviderScope(
      overrides: [
        liveViewFrameProvider.overrideWith(() => _Live(LiveFrameState(
              active: true,
              silent: true,
              error: DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response(
                  requestOptions: options,
                  statusCode: 409,
                  data: {'detail': 'The camera is not connected.'},
                ),
              ),
            ))),
        serverLinkUpProvider.overrideWithValue(true),
      ],
      child: const MaterialApp(home: Scaffold(body: FrameViewer())),
    ));
    expect(find.text('Live View: The camera is not connected.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Live View opens fitted to the window, whole', (t) async {
    final bytes = await _png(t);
    await t.pumpWidget(ProviderScope(
      overrides: [
        liveViewFrameProvider.overrideWith(() => _Live(LiveFrameState(active: true, jpeg: bytes))),
        serverLinkUpProvider.overrideWithValue(true),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: 400, height: 200, child: FrameViewer()),
          ),
        ),
      ),
    ));
    expect(t.getRect(find.byType(Image)), const Rect.fromLTWH(0, 0, 400, 200));
    expect(t.widget<Image>(find.byType(Image)).fit, BoxFit.contain);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a frame at fit re-fits when the window grows or shrinks', (t) async {
    final bytes = await _png(t);
    final size = ValueNotifier(const Size(400, 300));
    await t.pumpWidget(ProviderScope(
      overrides: [
        lastCapturedFrameIdProvider.overrideWith(_LastFrame.new),
        framePreviewProvider('frame-1').overrideWith((ref) async => bytes),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: ValueListenableBuilder<Size>(
              valueListenable: size,
              builder: (context, s, _) => SizedBox.fromSize(size: s, child: const FrameViewer()),
            ),
          ),
        ),
      ),
    ));
    // The preview future, then the image decode (real async), then a frame.
    for (var i = 0; i < 5; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
    }
    expect(_scale(t), closeTo(0.5, 1e-6), reason: 'opens at fit');

    size.value = const Size(800, 600);
    await t.pump();
    expect(_scale(t), closeTo(1.0, 1e-6), reason: 'a bigger window re-fits');

    size.value = const Size(200, 150);
    await t.pump();
    expect(_scale(t), closeTo(0.25, 1e-6), reason: 'a smaller window re-fits');
  });
}
