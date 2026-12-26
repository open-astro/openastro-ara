import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/autofocus_run.dart';
import 'package:openastroara/models/bahtinov_focus.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/focuser_status.dart';
import 'package:openastroara/state/equipment/focuser_state.dart';
import 'package:openastroara/state/focus/autofocus_live_state.dart';
import 'package:openastroara/state/focus/bahtinov_focus_state.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/widgets/fit_pane.dart';
import 'package:openastroara/widgets/focus/bahtinov_focus_card.dart';
import 'package:openastroara/widgets/focus/focusing_pane.dart';
import 'package:openastroara/widgets/focus/guide_focus_card.dart' show TurnAdvice;

import '../../support/real_fonts.dart';
import '../../support/screen_words.dart';

class _StubAutofocus extends AutofocusLiveNotifier {
  _StubAutofocus([this.initial = AutofocusLive.idle]);
  final AutofocusLive initial;
  @override
  AutofocusLive build() => initial;
  @override
  Future<void> refresh() async {}
}

/// Records what the card asks of the readout; [finish] runs the real logic.
class _StubBahtinov extends BahtinovFocusNotifier {
  final BahtinovFocusLive initial;
  final List<String> calls;
  _StubBahtinov(this.initial, this.calls);
  @override
  BahtinovFocusLive build() => initial;
  @override
  Future<void> refresh() async {}
  @override
  Future<void> start({double? exposureSec}) async => calls.add('start $exposureSec');
  @override
  Future<void> stop() async {
    calls.add('stop');
    state = state.copyWith(status: BahtinovFocusStatus.fromJson({..._json(state.status), 'active': false, 'state': 'stopped'}));
  }
}

class _StubFocuser extends FocuserNotifier {
  final FocuserStatus? status;
  _StubFocuser(this.status);
  @override
  Future<FocuserStatus?> build() async => status;
}

Map<String, dynamic> _json(BahtinovFocusStatus s) => {
      'active': s.active,
      'state': s.state,
      'zone_px': s.zonePx,
      'zone_from_optics': s.zoneFromOptics,
      'zone_um': s.zoneUm,
      'seq': s.seq,
      'latest': s.latest == null ? null : _sampleJson(s.latest!),
      'recent': [for (final r in s.recent) _sampleJson(r)],
    };

Map<String, dynamic> _sampleJson(BahtinovSample s) => {
      'seq': s.seq,
      'detected': s.detected,
      'problem': s.problem,
      'offset_px': s.offsetPx,
      'within_zone': s.withinZone,
    };

BahtinovSample _sample(int seq, double? offset, {double zone = 0.3}) => BahtinovSample(
      seq: seq,
      detected: offset != null,
      problem: offset == null ? BahtinovProblems.noPattern : null,
      offsetPx: offset,
      withinZone: offset != null && offset.abs() <= zone,
    );

/// A running readout whose recent offsets are [offsets] (null = no pattern).
BahtinovFocusStatus _running(List<double?> offsets, {double zone = 0.3, double? zoneUm = 13, bool active = true}) {
  final recent = [for (var i = 0; i < offsets.length; i++) _sample(i + 1, offsets[i], zone: zone)];
  return BahtinovFocusStatus(
    active: active,
    state: active ? BahtinovFocusStates.running : BahtinovFocusStates.stopped,
    exposureSec: 1,
    seq: recent.length,
    latest: recent.isEmpty ? null : recent.last,
    recent: recent,
    zonePx: zone,
    zoneFromOptics: zoneUm != null,
    zoneUm: zoneUm,
    hasFrame: true,
  );
}

FocuserStatus _focuser() => FocuserStatus(
      deviceId: 'f1',
      name: 'EAF',
      connectionState: EquipmentConnectionState.connected,
      capabilities: null,
      runtimeState: 'idle',
      position: 12000,
      temperature: null,
      tempCompEnabled: false,
    );

Widget _harness({
  BahtinovFocusLive bahtinov = BahtinovFocusLive.idle,
  FocuserStatus? focuser,
  List<String>? calls,
  double width = 1200,
  double height = 3200,
  Locale locale = const Locale('en'),
  AutofocusLive autofocus = AutofocusLive.idle,
}) =>
    ProviderScope(
      overrides: [
        autofocusLiveProvider.overrideWith(() => _StubAutofocus(autofocus)),
        bahtinovFocusProvider.overrideWith(() => _StubBahtinov(bahtinov, calls ?? [])),
        focuserProvider.overrideWith(() => _StubFocuser(focuser)),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: SizedBox(width: width, height: height, child: const FocusingPane())),
      ),
    );

final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  group('bahtinovHint', () {
    test('waits, then explains a missing pattern', () {
      expect(bahtinovHint(_en, BahtinovFocusStatus.idle).advice, TurnAdvice.wait);
      final none = bahtinovHint(_en, _running([null]));
      expect(none.title, 'No spikes');
      expect(none.detail, contains('Fit the mask'));
    });

    test('asks for a move until there is history', () {
      expect(bahtinovHint(_en, _running([2.0, 2.0])).title, 'Make a move');
    });

    test('keep going while the offset shrinks, sized from the last move', () {
      // 3.0 → 2.0: one pixel per move, two to go.
      final h = bahtinovHint(_en, _running([3.0, 3.0, 3.0, 2.0, 2.0, 2.0]));
      expect(h.advice, TurnAdvice.keepGoing);
      expect(h.detail, 'Same way — about twice your last move again.');
    });

    test('go back when the offset grows', () {
      final h = bahtinovHint(_en, _running([1.0, 1.0, 1.0, 2.0, 2.0, 2.0]));
      expect(h.advice, TurnAdvice.turnBack);
      expect(h.detail, contains('Wrong way'));
    });

    test('passed focus when the sign flips, and how far back', () {
      // 1.2 → −0.6: a 1.8 px move overshot by 0.6 — back a third.
      final h = bahtinovHint(_en, _running([1.2, 1.2, 1.2, -0.6, -0.6, -0.6]));
      expect(h.advice, TurnAdvice.turnBack);
      expect(h.detail, 'You passed focus. Turn back about a third of your last move.');
    });

    test('a frame taken mid-move does not size the next move', () {
      // 2.9 → (1.4 while turning) → 0.77: about a third of the last move to go.
      final h = bahtinovHint(_en, _running([2.9, 2.9, 2.9, 2.9, 1.4, 0.77, 0.77, 0.77, 0.77, 0.77]));
      expect(h.advice, TurnAdvice.keepGoing);
      expect(h.detail, 'Same way — about a third of your last move again.');
    });

    test('the advice holds after the move until the next one', () {
      // Ten fast frames at the new position: still the same advice.
      final h = bahtinovHint(_en, _running([3.0, 3.0, 3.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0]));
      expect(h.advice, TurnAdvice.keepGoing);
      expect(h.detail, 'Same way — about twice your last move again.');
    });

    test('jitter is not a move; in focus inside the zone', () {
      expect(bahtinovHint(_en, _running([2.0, 2.05, 1.95, 2.0, 2.02, 1.98])).title, 'Make a move');
      final h = bahtinovHint(_en, _running([2.0, 1.0, 0.1]));
      expect(h.advice, TurnAdvice.atBest);
      expect(h.detail, contains('±13 µm'));
    });
  });

  group('headline', () {
    test('follows the readout', () {
      expect(BahtinovFocusCard.headlineFor(_en, BahtinovFocusLive.idle).$1, 'Fit the mask, then Start');
      // The headline is the median of the last five measured frames, so one
      // early 1.0 px frame does not pull it; three at 0.1 px read in focus.
      final inFocus = BahtinovFocusCard.headlineFor(_en, BahtinovFocusLive(status: _running([1.0, 0.1, 0.1, 0.1])));
      expect(inFocus, ('In focus · 0.10 px', AraColors.accentConnected));
      final jitter = BahtinovFocusCard.headlineFor(_en, BahtinovFocusLive(status: _running([0.1, 0.1, 0.1, 0.1, 2.5])));
      expect(jitter.$1, 'In focus · 0.10 px', reason: 'one seeing-blown frame does not move the readout');
      final passed = BahtinovFocusCard.headlineFor(_en, BahtinovFocusLive(status: _running([1.2, 1.2, 1.2, -0.6, -0.6, -0.6])));
      expect(passed, ('Go back · 0.60 px from focus', AraColors.accentWarning));
      final stopped = BahtinovFocusCard.headlineFor(_en, BahtinovFocusLive(status: _running([1.5], active: false)));
      expect(stopped.$1, 'Stopped · last 1.50 px from focus');
      final off = BahtinovFocusCard.headlineFor(_en, BahtinovFocusLive(status: _running([0.1], active: false), finished: true));
      expect(off.$1, 'In focus · mask off');
      // Finish reads the same median as the live headline, never one frame:
      // a last frame blown by seeing does not deny focus, a lucky one does not
      // grant it, and mask-off frames after the last measurement do not count.
      final jitterOff = BahtinovFocusCard.headlineFor(_en, 
          BahtinovFocusLive(status: _running([0.1, 0.1, 0.1, 0.1, 2.5, null, null], active: false), finished: true));
      expect(jitterOff.$1, 'In focus · mask off');
      final luckyOff = BahtinovFocusCard.headlineFor(_en, 
          BahtinovFocusLive(status: _running([2.5, 2.5, 2.5, 2.5, 0.1], active: false), finished: true));
      expect(luckyOff.$1, 'Mask off');
    });
  });

  test('status parses the daemon snapshot', () {
    final s = BahtinovFocusStatus.fromJson({
      'active': true,
      'state': 'running',
      'exposure_sec': 1.0,
      'seq': 4,
      'zone_px': 0.62,
      'zone_from_optics': true,
      'zone_um': 27.5,
      'best_offset_px': -0.4,
      'has_frame': true,
      'latest': {
        'seq': 4,
        'detected': true,
        'offset_px': -1.8,
        'defocus_um': -79.7,
        'within_zone': false,
        'peak_adu': 65535,
        'overlay': {
          'crop_size': 256,
          'intersection_x': 128.2,
          'intersection_y': 127.1,
          'lines': [
            {'role': 'outer', 'x1': 0, 'y1': 10, 'x2': 256, 'y2': 240},
            {'role': 'central', 'x1': 100, 'y1': 0, 'x2': 150, 'y2': 256},
            {'role': 'outer', 'x1': 256, 'y1': 10, 'x2': 0, 'y2': 240},
          ],
        },
      },
      'recent': [
        {'seq': 3, 'detected': false, 'problem': 'no_pattern'},
        {'seq': 4, 'detected': true, 'offset_px': -1.8},
      ],
    });
    expect(s.latest!.offsetPx, -1.8);
    expect(s.latest!.overlay!.lines.where((l) => l.isCentral), hasLength(1));
    expect(s.recent.first.problem, BahtinovProblems.noPattern);
    expect(s.zoneUm, 27.5);
    expect(s.hasMeasurement, isTrue);
  });

  testWidgets('without a focuser the main card opens on the Bahtinov mask', (t) async {
    await t.pumpWidget(_harness());
    await t.pump();
    expect(find.text('Fit the mask, then Start'), findsWidgets);
    expect(find.textContaining('Manual focuser'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Start'), findsOneWidget);
    expect(find.text('Autofocus'), findsOneWidget, reason: 'the picker offers the other method');
  });

  testWidgets('with a focuser it opens on autofocus, and the picker switches', (t) async {
    await t.pumpWidget(_harness(focuser: _focuser()));
    await t.pump();
    await t.pump();
    expect(find.text('No autofocus yet'), findsOneWidget);
    await t.tap(find.text('Bahtinov mask'));
    await t.pumpAndSettle();
    expect(find.text('Fit the mask, then Start'), findsWidgets);
  });

  testWidgets('the locked method picker still shows which method runs', (t) async {
    await t.pumpWidget(_harness(bahtinov: BahtinovFocusLive(status: _running([2.5]), frame: _png, frameSeq: 1)));
    await t.pump();
    final picker = find.byType(MainFocusMethodSelector);
    double fill(String label) {
      final segment = find.ancestor(of: find.descendant(of: picker, matching: find.text(label)), matching: find.byType(Material));
      return t.widget<Material>(segment.first).color?.a ?? 0;
    }

    expect(t.widget<SegmentedButton<MainFocusMethod>>(find.byType(SegmentedButton<MainFocusMethod>)).onSelectionChanged, isNull);
    expect(fill('Autofocus'), 0);
    expect(fill('Bahtinov mask'), greaterThan(0));
  });

  testWidgets('the locked exposure picker shows the time the readout runs with', (t) async {
    await t.pumpWidget(_harness(bahtinov: BahtinovFocusLive(status: _running([2.5]), frame: _png, frameSeq: 1)));
    await t.pump();
    final picker = find.byType(SegmentedButton<double>);
    expect(t.widget<SegmentedButton<double>>(picker).onSelectionChanged, isNull);
    double fill(String label) => t
        .widget<Material>(
          find
              .ancestor(
                of: find.descendant(of: picker, matching: find.text(label)),
                matching: find.byType(Material),
              )
              .first,
        )
        .color
        ?.a ?? 0;
    // The app was opened, or this page came back, after the start (1 s).
    expect(fill('1 s'), greaterThan(0));
    expect(fill('2 s'), 0);
  });

  testWidgets('a live readout shows the offset, the advice and the overlay', (t) async {
    final calls = <String>[];
    await t.pumpWidget(_harness(
      calls: calls,
      bahtinov: BahtinovFocusLive(status: _running([1.2, 1.2, 1.2, -0.6, -0.6, -0.6]), frame: _png, frameSeq: 6),
    ));
    await t.pump();
    expect(find.text('Go back · 0.60 px from focus'), findsOneWidget);
    expect(find.text('−0.60'), findsOneWidget);
    expect(find.text('Go back'), findsOneWidget, reason: 'the advice capsule');
    expect(find.widgetWithText(FilledButton, 'Stop'), findsOneWidget);
    expect(find.text('Finish'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Stop'));
    expect(calls, ['stop']);
  });

  // A 1080p laptop at 150 % leaves a ≈ 1280×640 window; the Setup shell takes
  // 362 px of width and 104 of height around the pane.
  testWidgets('a live readout fits a laptop window without scrolling', (t) async {
    t.view.physicalSize = const Size(1280, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_harness(
      width: 1280 - 362,
      height: 640 - 104,
      bahtinov: BahtinovFocusLive(
        status: _running([1.2, 1.2, 1.2, -0.6, -0.6, -0.6]),
        frame: _png,
        frameSeq: 6,
      ),
    ));
    await t.pump();
    final scroll = t.state<ScrollableState>(
        find.descendant(of: find.byType(FitPane), matching: find.byType(Scrollable)).first);
    expect(scroll.position.maxScrollExtent, 0);
  });

  testWidgets('a live readout fits a phone-width card', (t) async {
    t.view.physicalSize = const Size(390 * 3, 3200 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(_harness(
      width: 390,
      bahtinov: BahtinovFocusLive(status: _running([1.2, 1.2, 1.2, -0.6, -0.6, -0.6]), frame: _png, frameSeq: 6),
    ));
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.text('−0.60'), findsOneWidget);
  });

  testWidgets('Finish asks for the mask, then marks the scope focused', (t) async {
  // A working device's status blinks (DESIGN.md status rule) and never settles: Reduce Motion holds it.
  t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final calls = <String>[];
    late WidgetRef ref;
    await t.pumpWidget(ProviderScope(
      overrides: [
        autofocusLiveProvider.overrideWith(_StubAutofocus.new),
        bahtinovFocusProvider.overrideWith(
            // The last frame is out of the zone; the median of the last five is in it.
            () => _StubBahtinov(BahtinovFocusLive(status: _running([0.1, 0.1, 0.1, 0.1, 2.5]), frame: _png, frameSeq: 5), calls)),
        focuserProvider.overrideWith(() => _StubFocuser(null)),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Consumer(builder: (context, r, _) {
            ref = r;
            return const SizedBox(width: 1200, height: 3200, child: FocusingPane());
          }),
        ),
      ),
    ));
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Finish'));
    await t.pumpAndSettle();
    expect(find.text('Remove the Bahtinov mask'), findsOneWidget);
    await t.tap(find.text('Not yet'));
    await t.pumpAndSettle();
    expect(calls, isEmpty);
    expect(ref.read(autofocusLiveProvider).focusedThisSession, isFalse);

    await t.tap(find.widgetWithText(FilledButton, 'Finish'));
    await t.pumpAndSettle();
    await t.tap(find.text('Mask removed'));
    await t.pumpAndSettle();
    expect(calls, ['stop']);
    expect(ref.read(autofocusLiveProvider).focusedThisSession, isTrue);
    expect(find.text('In focus · mask off'), findsOneWidget);
  });

  testWidgets('leaving Bahtinov with the mask possibly on asks first', (t) async {
    await t.pumpWidget(_harness(
      bahtinov: BahtinovFocusLive(status: _running([1.5], active: false), frame: _png, frameSeq: 1),
    ));
    await t.pump();
    await t.tap(find.text('Autofocus'));
    await t.pumpAndSettle();
    expect(find.text('Remove the Bahtinov mask'), findsOneWidget);
    await t.tap(find.text('Not yet'));
    await t.pumpAndSettle();
    expect(find.text('Stopped · last 1.50 px from focus'), findsOneWidget, reason: 'still on the Bahtinov card');
    await t.tap(find.text('Autofocus'));
    await t.pumpAndSettle();
    await t.tap(find.text('Mask removed'));
    await t.pumpAndSettle();
    expect(find.text('No autofocus yet'), findsOneWidget);
  });

  group('in Brazilian Portuguese (#1751)', () {
    const pt = Locale('pt', 'BR');
    final picture = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR4nGNgAAAAAgABSK+kcQAAAABJRU5ErkJggg==');
    const overlay = BahtinovOverlay(cropSize: 256, intersectionX: 128, intersectionY: 128, lines: [
      BahtinovLine(role: 'outer', x1: 0, y1: 10, x2: 256, y2: 240),
      BahtinovLine(role: 'central', x1: 100, y1: 0, x2: 150, y2: 256),
      BahtinovLine(role: 'outer', x1: 256, y1: 10, x2: 0, y2: 240),
    ]);
    // Everything under the method picker of the card.
    List<String> card(WidgetTester t) {
      final all = wordsIn(t, find.byType(FocusingPane));
      return all.sublist(all.lastIndexOf('Foco automático') + 2);
    }

    testWidgets('the Bahtinov card is in Brazilian Portuguese, before a start, live and finished', (t) async {
      await t.pumpWidget(_harness(locale: pt));
      await t.pump();
      const times = ['0,5 s', '1 s', '2 s', '4 s', '8 s'];
      expect(card(t), [
        'Coloque a máscara e toque em Iniciar',
        'Focalizador manual · Máscara de Bahtinov',
        ...times,
        'Iniciar',
        'Coloque a máscara e toque em Iniciar',
        'Coloque a máscara de Bahtinov na frente do telescópio e aponte para uma estrela brilhante. '
            'O Ara usa a estrela mais brilhante do quadro e mostra a que distância a espícula do meio está do centro do X.',
      ]);

      await t.pumpWidget(const SizedBox());
      final reading = _running([1.2, 1.2, 1.2, -0.6, -0.6, -0.6], zoneUm: null);
      await t.pumpWidget(_harness(
          locale: pt, bahtinov: BahtinovFocusLive(status: reading, frame: picture, frameSeq: 6, overlay: overlay)));
      await t.pump();
      expect(card(t), [
        'Volte · 0,60 px do foco',
        'Focalizador manual · Máscara de Bahtinov · quadros de 1 s',
        ...times,
        'Concluir',
        'Parar',
        'Até você definir a óptica (Configurações → Imaging → Optics), em foco quer dizer a até 0,30 px.',
        'AO VIVO',
        'Espículas do X',
        'Espícula do meio',
        'quadro 6',
        'quadros · faixa verde = zona de foco crítico',
        'desvio (px)',
        'DESVIO DA ESPÍCULA',
        'px · em foco ≤ 0,30',
        'Volte',
        'Você passou do foco. Volte cerca de um terço do último movimento.',
        'Melhor',
        'Zona',
        '≤0,30px',
        'Pico',
        'Quadros',
      ]);
      expect(find.text('−0,60'), findsOneWidget, reason: 'a decimal comma, as Brazil writes it');
      expect(find.byTooltip('Pare primeiro o foco em andamento'), findsOneWidget);

      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(_harness(
          locale: pt, bahtinov: BahtinovFocusLive(status: _running([0.1], active: false), frame: picture, frameSeq: 1, finished: true)));
      await t.pump();
      expect(card(t), [
        'Em foco · sem máscara',
        'Focalizador manual · Máscara de Bahtinov',
        ...times,
        'Iniciar de novo',
        'Focado com a máscara de Bahtinov, já sem a máscara. Trave o focalizador.',
        'ÚLTIMO',
        'quadro 1',
        'O gráfico do desvio aparece depois dos primeiros quadros medidos.',
        'DESVIO DA ESPÍCULA',
        'px · em foco ≤ 0,30',
        'Melhor',
        'Zona',
        '±13µm',
        'Pico',
        'Quadros',
      ]);
    });

    testWidgets('each Bahtinov notice is in Brazilian Portuguese', (t) async {
      await t.pumpWidget(_harness(locale: pt, bahtinov: BahtinovFocusLive(status: _running([2.5], active: false), finished: true)));
      await t.pump();
      expect(find.text('A máscara foi retirada. A leitura não chegou à zona de foco — inicie de novo para conferir o foco.'), findsOneWidget);
      expect(find.text('Aguardando o primeiro quadro…'), findsOneWidget);

      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(_harness(
          locale: pt, autofocus: const AutofocusLive(run: AutofocusRun(state: AutofocusRunStates.running, phase: 'coarse'))));
      await t.pump();
      expect(find.text('O foco automático está usando a câmera. Espere terminar ou cancele em Foco automático.'), findsOneWidget);
    });

    testWidgets('the question about the mask is in Brazilian Portuguese', (t) async {
      await t.pumpWidget(_harness(
          locale: pt, bahtinov: BahtinovFocusLive(status: _running([1.5], active: false), frame: picture, frameSeq: 1)));
      await t.pump();
      await t.tap(find.text('Concluir'));
      await t.pumpAndSettle();
      expect(wordsIn(t, find.byType(AlertDialog)), [
        'Retire a máscara de Bahtinov',
        'Tire a máscara da frente do telescópio antes de fotografar. Se ficar, ela põe espículas em todas as estrelas e rouba luz.',
        'Ainda não',
        'Máscara retirada',
      ]);
    });

    // Sizes on the page need the letters the app draws. This group stays the last of the file: the font it loads stays.
    group('with real letters', () {
      setUpAll(loadRealFonts);

      final live = BahtinovFocusLive(status: _running([1.2, 1.2, 1.2, -0.6, -0.6, -0.6]), frame: picture, frameSeq: 6, overlay: overlay);
      // The pane of Standard on an upright iPad mini: 744 px less the rail and the checklist.
      const narrow = 382.0;

      Future<void> show(WidgetTester t, {required double width, required double height, double textScale = 1, FocuserStatus? focuser,
          BahtinovFocusLive bahtinov = BahtinovFocusLive.idle}) async {
        t.view.physicalSize = Size(width + 362, height + 104);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        t.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        await t.pumpWidget(_harness(locale: pt, width: width, height: height, focuser: focuser, bahtinov: bahtinov));
        await t.pump();
        await t.pump();
      }

      testWidgets('the method picker keeps both labels readable on one line on a narrow card in Brazilian Portuguese', (t) async {
        for (final textScale in const [1.0, 2.0]) {
          await show(t, width: narrow, height: 3200, textScale: textScale, bahtinov: live);
          final picker = find.byType(MainFocusMethodSelector);
          expect(t.getSize(picker).height, lessThanOrEqualTo(48), reason: 'no empty block at $textScale x text');
          for (final label in ['Foco automático', 'Máscara de Bahtinov']) {
            final text = find.descendant(of: picker, matching: find.text(label));
            final line = t.renderObject<RenderParagraph>(text);
            expect(line.size.width, greaterThanOrEqualTo(line.getMaxIntrinsicWidth(double.infinity)), reason: '$label is whole');
            final drawn = 14 * textScale * t.getRect(text).height / line.size.height;
            expect(drawn, greaterThanOrEqualTo(11), reason: '$label at $textScale x text: 11 px is the smallest label of DESIGN.md');
          }
          await t.pumpWidget(const SizedBox());
        }
      });

      // The labels a picture can carry: tag, legend, frame number, zoom, the way back, and the hint of the whole frame.
      BahtinovFocusLive reading({bool crop = true, bool pick = true}) {
        final last = _running([1.2, 1.2, 1.2, -0.6, -0.6, -0.6]);
        const peak = BahtinovSample(seq: 1106, detected: true, offsetPx: -0.6, peakAdu: 65535);
        return BahtinovFocusLive(
          status: BahtinovFocusStatus(
            active: true, state: BahtinovFocusStates.running, exposureSec: 1, seq: 1106, latest: peak, recent: last.recent,
            zonePx: 0.3, zoneFromOptics: true, zoneUm: 13, hasFrame: true, frameWidth: 3856, frameHeight: 2180,
            frameCrop: crop ? const BahtinovFrameCrop(left: 1800, top: 900, size: 256) : null,
            pickX: pick ? 1900 : null, pickY: pick ? 1000 : null,
          ),
          frame: picture, frameSeq: 1106, overlay: crop ? overlay : null,
        );
      }

      for (final (what, bahtinov, labels) in [
        ('a picked star', reading(), ['AO VIVO', 'Espículas do X', 'Espícula do meio', 'quadro 1106 · pico 65,5k', '1×', '2×', '4×', 'Quadro inteiro']),
        ('the whole frame', reading(crop: false), ['AO VIVO', 'quadro 1106 · pico 65,5k', 'Toque em uma estrela para ampliá-la', 'Quadro inteiro']),
      ]) {
        testWidgets('the labels on the picture of $what stay apart and inside it in Brazilian Portuguese', (t) async {
          // An iPad mini upright and sideways, a 10.2-inch iPad sideways, a MacBook Air and a laptop at 150 %.
          for (final (width, height) in const [
            (narrow, 1029.0), (1133.0 - 362, 744.0 - 104), (1080.0 - 362, 810.0 - 104), (1470.0 - 362, 860.0 - 104), (1280.0 - 362, 640.0 - 104),
          ]) {
            for (final textScale in const [1.0, 2.0]) {
              await show(t, width: width, height: height, textScale: textScale, focuser: _focuser(), bahtinov: bahtinov);
              final view = find.byType(BahtinovFrameView);
              final where = 'at ${width.toInt()} px and $textScale x text';
              final boxes = {for (final l in labels) l: t.getRect(find.descendant(of: view, matching: find.text(l)))};
              for (final (i, a) in labels.indexed) {
                expect(t.getRect(view).expandToInclude(boxes[a]!), t.getRect(view), reason: '"$a" is inside the picture $where');
                for (final b in labels.skip(i + 1)) {
                  expect(boxes[a]!.overlaps(boxes[b]!), isFalse, reason: '"$a" and "$b" do not touch $where');
                }
              }
              await t.pumpWidget(const SizedBox());
            }
          }
        });
      }

      testWidgets('the hint alone on the bottom edge of a short picture stays at its right', (t) async {
        await show(t, width: 1280 - 362, height: 640 - 104, focuser: _focuser(), bahtinov: reading(crop: false, pick: false));
        final view = t.getRect(find.byType(BahtinovFrameView));
        final hint = t.getRect(find.text('Toque em uma estrela para ampliá-la'));
        expect(view.height, lessThan(200), reason: 'the frame number is on the top edge');
        expect(view.right - hint.right, lessThan(40));
      });

      for (final (page, focuser, bahtinov) in [('live Bahtinov', null, live), ('empty autofocus', _focuser(), BahtinovFocusLive.idle)]) {
        testWidgets('the $page page has room for text twice as large on a narrow card in Brazilian Portuguese', (t) async {
          await show(t, width: narrow, height: 1029, textScale: 2, focuser: focuser, bahtinov: bahtinov);
          expect(find.text('TELESCÓPIO PRINCIPAL'), findsOneWidget);
          expect(find.text('Nenhum foco automático ainda'), focuser == null ? findsNothing : findsOneWidget);
          expect(t.takeException(), isNull);
        });
      }

      for (final (width, height) in const [(1280.0 - 362, 640.0 - 104), (390.0, 3200.0)]) {
        testWidgets('a live readout still fits a ${width.toInt()} px card in Brazilian Portuguese, focuser connected', (t) async {
          await show(t, width: width, height: height, focuser: _focuser(), bahtinov: live);
          expect(find.text('DESVIO DA ESPÍCULA'), findsOneWidget);
          expect(find.textContaining('Focalizador em 12000'), findsOneWidget);
          expect(t.takeException(), isNull);
          final scroll = t.state<ScrollableState>(
              find.descendant(of: find.byType(FitPane), matching: find.byType(Scrollable)).first);
          expect(scroll.position.maxScrollExtent, 0);
        });
      }
    });
  });
}

/// A 1×1 transparent PNG: enough for Image.memory.
final _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);
