import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/polar_align.dart';
import 'package:openastroara/services/polar_align_api.dart';
import 'package:openastroara/services/refusal.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/night_mode_state.dart';
import 'package:openastroara/state/polar_align/polar_align_state.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/widgets/fit_pane.dart';
import 'package:openastroara/widgets/imaging/polar_align_panel.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';

import '../support/fake_mount.dart';
import '../support/imaging_sections.dart' show staleSave;
import '../support/polar_align_section.dart';
import '../support/screen_words.dart';

/// Pure fake — records calls; scripted status. The profile's polar-align
/// settings are a profile section (ADR 0015): [section], with no HTTP.
class _FakePolarAlignClient implements PolarAlignClient {
  @override
  Future<void> measurePrecision({int count = 3}) async {
    if (refuseOnce case final e?) {
      refuseOnce = null;
      throw e;
    }
    calls.add('precision:$count');
  }

  /// Item L — refuses the next start or repeat test once, then takes it.
  Object? refuseOnce;
  final calls = <String>[];
  PolarAlignStatus? status;
  final section = FakePolarAlignSection();

  /// The rig's copy of the section.
  PolarAlignSettings get settings => section.initial!;
  set settings(PolarAlignSettings s) => section.initial = s;

  @override
  Future<PolarAlignStatus?> getStatus() async => status;
  /// Refuses each start when set.
  Object? refuseStart;

  @override
  Future<void> start({String? mode}) async {
    if (refuseStart case final e?) throw e;
    if (refuseOnce case final e?) {
      refuseOnce = null;
      throw e;
    }
    calls.add('start');
    modes.add(mode);
  }

  /// Each start's mode, in order.
  final modes = <String?>[];
  @override
  Future<void> stop() async => calls.add('stop');
  @override
  Future<void> complete() async => calls.add('complete');
  @override
  Future<void> requestCapture() async => calls.add('capture');
  @override
  Future<void> measureAgain() async => calls.add('measureAgain');
  Uint8List? frame;
  @override
  Future<Uint8List?> getLiveFrame() async {
    calls.add('frame');
    return frame;
  }
  @override
  void close() {}
}

/// At Home and able to find it; records a confirmed Home (item L).
class _HomeMount extends FakeMount {
  _HomeMount() : super(mountWire());
  @override
  Future<bool> confirmHome() async {
    calls.add('confirm-home');
    return true;
  }
}

/// The rig's answer while the mount's position is unverified (item L).
const _unverified = Refusal(
  cause: RefusalCause.mountPositionUnverified,
  reason: 'mount-position-unverified',
  detail: 'Mount position unverified.',
  parameters: {'position_unverified_reason': 'at_home_on_connect'},
  status: 409,
);

/// Overridable live-state stub: exposes a setter, never touches the WS stream.
class _StubLiveNotifier extends PolarAlignLiveNotifier {
  final PolarAlignLive initial;
  _StubLiveNotifier(this.initial);
  @override
  PolarAlignLive build() => initial;
  void set(PolarAlignLive live) => state = live;
}

class _NightOn extends NightModeController {
  @override
  Future<bool> build() async => true;
}

/// [mount]: at Home, and able to find it, unless a test says otherwise.
Widget _harness(_FakePolarAlignClient api, PolarAlignLive live, {FakeMount? mount, Locale? locale}) {
  return ProviderScope(
    overrides: [
      ...polarAlignSectionOverrides(api.section),
      polarAlignApiProvider.overrideWithValue(api),
      polarAlignLiveProvider.overrideWith(() => _StubLiveNotifier(live)),
      mountProvider.overrideWith(() => mount ?? FakeMount.atHome()),
    ],
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: SingleChildScrollView(child: PolarAlignPanel())),
    ),
  );
}

// The panel is always open; the title it once tapped is hidden while a routine
// runs on a short window, so this only settles.
Future<void> _expand(WidgetTester tester) async {
  await tester.pumpAndSettle();
}

final _en = lookupAppLocalizations(const Locale('en'));

const _verdict = PolarAlignCheckResult(
  altErrorArcmin: -0.4, azErrorArcmin: 0.3, totalErrorArcmin: 0.5, totalSigmaArcmin: 0.2, verdict: 'excellent');

final _measured = PolarAlignLive(
  phase: PolarAlignStates.checked, stage: PolarAlignStages.verify, checkSolvesDone: 3, totalErrorArcmin: 1.5, zone: 'green',
  checkResult: PolarAlignCheckResult(
    altErrorArcmin: -0.2, azErrorArcmin: 1.5, totalErrorArcmin: 1.5, totalSigmaArcmin: 0.81,
    altSigmaArcmin: 0.3, azSigmaArcmin: 0.75, verdict: 'excellent'),
  precision: PolarAlignPrecision(
    count: 3, done: 3, meanTotalArcmin: 1.5, spreadTotalArcmin: 0.42, statedSigmaArcmin: 0.81,
    finishedUtc: DateTime.utc(2026, 12, 17, 3)),
  driftCheck: PolarAlignDriftCheck(errorArcmin: 2.4, sigmaArcmin: 0.72, rough: true,
    agreement: PolarAlignDriftAgreement.driftHigher, afterAlignment: true),
);

void main() {
  group('bullseye pure helpers', () {
    test('range zooms in as the error shrinks', () {
      expect(bullseyeRangeArcmin(null), 300.0);
      expect(bullseyeRangeArcmin(120), 300.0);
      expect(bullseyeRangeArcmin(59.9), 30.0);
      expect(bullseyeRangeArcmin(5.0), 30.0);
      expect(bullseyeRangeArcmin(4.9), 5.0);
      expect(bullseyeRangeArcmin(2.0), 5.0);
      expect(bullseyeRangeArcmin(1.9), 2.0, reason: 'the §45.16 near-pole reticle');
      expect(bullseyeRangeArcmin(0.2), 2.0);
    });

    test('the near-pole reticle takes over under 2′', () {
      expect(nearPoleReticle(null), isFalse);
      expect(nearPoleReticle(2.0), isFalse);
      expect(nearPoleReticle(1.99), isTrue);
      expect(nearPoleReticle(0.0), isTrue);
    });

    test('a bolt turned the wrong way is named after one frame', () {
      // Altitude grew by 3′ (well over the 0.5′ noise), azimuth held.
      expect(
          boltDirectionNudge(prevAlt: 10.0, prevAz: -4.0, alt: 13.0, az: -4.2),
          isTrue);
      // Azimuth grew (more negative = further east), altitude held.
      expect(
          boltDirectionNudge(prevAlt: 10.0, prevAz: -4.0, alt: 10.3, az: -7.0),
          isFalse);
      // Improvement, or growth inside the solve noise, says nothing.
      expect(boltDirectionNudge(prevAlt: 10.0, prevAz: -4.0, alt: 7.0, az: -4.0), isNull);
      expect(boltDirectionNudge(prevAlt: 10.0, prevAz: -4.0, alt: 10.4, az: -4.0), isNull);
      // Growth under 10 % of a large error is scatter at that scale.
      expect(boltDirectionNudge(prevAlt: 100.0, prevAz: 0.0, alt: 108.0, az: 0.0), isNull);
      // Both axes moved: a bump, not a bolt direction.
      expect(boltDirectionNudge(prevAlt: 10.0, prevAz: -4.0, alt: 14.0, az: -8.0), isNull);
      // Crossing zero (overshoot) is progress, not a wrong direction — even
      // when the new magnitude is larger (review r2: 1.0 → −3.0 fired the nudge
      // and "turn it back past where you started" would have been wrong).
      expect(boltDirectionNudge(prevAlt: 1.0, prevAz: 0.0, alt: -0.8, az: 0.0), isNull);
      expect(boltDirectionNudge(prevAlt: 1.0, prevAz: 0.0, alt: -3.0, az: 0.0), isNull);
      expect(boltDirectionNudge(prevAlt: 0.0, prevAz: 2.0, alt: 0.0, az: -5.0), isNull);
      // No baseline (first adjust frame) says nothing.
      expect(boltDirectionNudge(prevAlt: null, prevAz: null, alt: 13.0, az: -4.0), isNull);
    });

    test('zone colors follow the §45.10 thresholds', () {
      expect(zoneColor(90), AraColors.accentError);
      expect(zoneColor(60), AraColors.accentError);
      expect(zoneColor(59.9), AraColors.accentBusy);
      expect(zoneColor(10), AraColors.accentBusy);
      expect(zoneColor(9.9), AraColors.accentConnected);
      expect(zoneColor(null), AraColors.textSecondary);
    });

    test('dot fraction maps az right / alt up and clamps off-scale errors', () {
      final inRange = bullseyeDotFraction(15, -15, 30);
      expect(inRange.dx, closeTo(0.5, 1e-9));
      expect(inRange.dy, closeTo(0.5, 1e-9),
          reason: 'negative alt (axis below the pole) draws below center — positive canvas y');
      final clamped = bullseyeDotFraction(300, 400, 30);
      expect(clamped.distance, closeTo(1.0, 1e-9));
    });

    test('south of the equator the bullseye is mirrored to the view facing the south pole', () {
      // Facing the SCP, east is on the LEFT: an axis east of the pole draws left of center.
      final south = bullseyeDotFraction(15, -15, 30, southern: true);
      expect(south.dx, closeTo(-0.5, 1e-9));
      expect(south.dy, closeTo(0.5, 1e-9));
    });

    test('azimuth arrows point the way the words say, for the pole the user faces', () {
      // 2026-10-17, southern site: "Move east" came with an arrow to the right, but facing the
      // south pole east is on the left. The words were right; the arrows assumed the NCP.
      expect(polarAzHint(_en, 5, southern: false), (Icons.arrow_back, 'Move west'));
      expect(polarAzHint(_en, -5, southern: false), (Icons.arrow_forward, 'Move east'));
      expect(polarAzHint(_en, 5, southern: true), (Icons.arrow_forward, 'Move west'));
      expect(polarAzHint(_en, -5, southern: true), (Icons.arrow_back, 'Move east'));
      expect(polarAzHint(_en, 0.01, southern: true), (Icons.check, 'On target'));
      expect(polarAzHint(_en, null, southern: true), (Icons.remove, '—'));
    });

    test('RA/Dec render as sexagesimal', () {
      expect(formatRaHms(138.6667), '09h14m40s');
      expect(formatRaHms(359.9999), '00h00m00s');
      expect(formatDecDms(87.1822), '+87°10′56″');
      expect(formatDecDms(-5.5), '−05°30′00″');
    });

    test('pole offset reads in arcseconds under 10′, then arcminutes, then degrees', () {
      expect(formatPoleOffset(0.8), ('48″', 'arcseconds from the pole'));
      expect(formatPoleOffset(-9.9), ('594″', 'arcseconds from the pole'));
      expect(formatPoleOffset(24.4), ('24′', 'arcminutes from the pole'));
      expect(formatPoleOffset(90), ('1.5°', 'degrees from the pole'));
      // Unit boundaries follow the rounded figure: never "600″" or "60′".
      expect(formatPoleOffset(9.995), ('10′', 'arcminutes from the pole'));
      expect(formatPoleOffset(59.7), ('1.0°', 'degrees from the pole'));
    });

    test('worst-case drift is ~0.26″ per minute per arcminute of error', () {
      expect(maxDriftArcsec(1, 60), closeTo(0.2625, 1e-3));
      expect(maxDriftArcsec(-0.8, 300), closeTo(1.05, 1e-2));
    });

    test('rating tiers and Moon comparison', () {
      expect(polarErrorRating(0.8).$1, 'Excellent');
      expect(polarErrorRating(2.5).$1, 'Very good');
      expect(polarErrorRating(10).$1, 'Good');
      expect(polarErrorRating(30).$1, 'Rough');
      expect(polarErrorRating(31).$1, 'Far off');
      expect(moonWidthComparison(_en, 0.8), "1/39 of the Moon's width");
      expect(moonWidthComparison(_en, 46.5), "1.5× the Moon's width");
    });

    test('the readouts are Brazilian Portuguese with a decimal comma (#1751)', () {
      final pt = lookupAppLocalizations(const Locale('pt', 'BR'));
      expect(formatArcmin(pt, -23.41), '−23,4′');
      expect(formatPoleOffset(90, pt), ('1,5°', 'graus do polo'));
      expect(polarErrorRating(10, pt), ('Bom', 'Bom com guiagem; mantenha curtas as exposições sem guiagem.'));
      expect(moonWidthComparison(pt, 46.5), '1,5× a largura da Lua');
      expect(polarUnconfirmedText(pt, 1.2, 0.8, 1.5), pt.polarUnconfirmedBySigma('1,5', '0,8′'));
    });

    test('formatArcmin renders signed arcminutes', () {
      expect(formatArcmin(_en, 14.23), '+14.2′');
      expect(formatArcmin(_en, -23.41), '−23.4′');
      expect(formatArcmin(_en, null), '—');
    });

    test('an error reads with its 1σ in English and pt-BR, and alone without one (#2072)', () {
      final pt = lookupAppLocalizations(const Locale('pt', 'BR'));
      expect(polarErrorWithSigmaText(_en, '+0.2′', 1.1), '+0.2′ ± 1.1′');
      expect(polarErrorWithSigmaText(pt, '+0,2′', 1.14), '+0,2′ ± 1,1′');
      expect(polarErrorWithSigmaText(_en, '+0.2′', null), '+0.2′ (accuracy unknown)', reason: 'an older daemon sends no σ: never a bare number');
    });

    test("inside the tolerance but not with twice its 1σ: the text says it can't confirm and names larger turns, in English and pt-BR (#2072)", () {
      final pt = lookupAppLocalizations(const Locale('pt', 'BR'));
      final en = polarUnconfirmedText(_en, 0.5, 0.4, 1.0)!;
      expect(en, startsWith("Inside your 1′ tolerance, but at ± 0.4′ this measurement can't confirm the alignment."));
      expect(en, contains('20° in place of 10°'));
      expect(polarUnconfirmedText(pt, 0.5, 0.4, 1.0), contains('não consegue confirmar o alinhamento'));
      expect(polarUnconfirmedText(_en, 0.5, 0.25, 1.0), isNull, reason: 'confirmed: 0.5 + 2 × 0.25 is inside 1′');
      expect(polarUnconfirmedText(_en, 1.2, 0.1, 1.0), isNull, reason: 'outside the tolerance on its own: the usual hint');
    });

    test('a check rates the error plus twice its 1σ: 0.2′ ± 1.3′ does not read Excellent (#2072)', () {
      const noisy = PolarAlignCheckResult(
          altErrorArcmin: 0.1, azErrorArcmin: 0.17, totalErrorArcmin: 0.2,
          verdict: 'excellent', totalSigmaArcmin: 1.3);
      expect(polarCheckVerdict(noisy), 'very_good');
      expect(polarErrorRating(polarRatedArcmin(0.2, 1.3)).$1, isNot('Excellent'));
      const sure = PolarAlignCheckResult(
          altErrorArcmin: 0.1, azErrorArcmin: 0.17, totalErrorArcmin: 0.2,
          verdict: 'excellent', totalSigmaArcmin: 0.3);
      expect(polarCheckVerdict(sure), 'excellent');
      const older = PolarAlignCheckResult(
          altErrorArcmin: 0.1, azErrorArcmin: 0.17, totalErrorArcmin: 0.2,
          verdict: 'good');
      expect(polarCheckVerdict(older), 'good', reason: "no σ: the daemon's own token");
    });

    test("the rating takes the error and its 1σ at 0.01′, as the daemon's verdict does (#2072 review)", () {
      // 0.996 + 2 × 0.004 is 1.004 unrounded, but 1.00 + 2 × 0.00 at 0.01′:
      // the daemon rates 1.00, Excellent, and so does the client.
      expect(polarRatedArcmin(0.996, 0.004), 1.0);
      expect(polarVerdictFor(polarRatedArcmin(0.996, 0.004)), 'excellent');
      expect(polarRatedArcmin(0.2, 1.3), closeTo(2.8, 1e-9));
    });

    test('aligned needs the error plus twice its 1σ inside the tolerance; no σ judges the error alone (#2072)', () {
      expect(polarAligned(0.5, 0.25, 1.0), isTrue, reason: '0.5 + 2 × 0.25 is exactly the tolerance');
      expect(polarAligned(0.5, 0.26, 1.0), isFalse);
      expect(polarAligned(0.2, 1.1, 1.0), isFalse, reason: '0.2′ ± 1.1′ is not aligned');
      expect(polarAligned(0.9, null, 1.0), isTrue);
      expect(polarAligned(null, 0.1, 1.0), isFalse);
      expect(polarAligned(0.5, 0.1, null), isFalse, reason: 'no tolerance until the rig answers');
    });
  });

  group('PolarAlignPanel', () {
    for (final (name, size) in [('a desktop window', const Size(1400, 1000)), ('a laptop window', const Size(1280, 640))]) {
      testWidgets('$name: no line of the panel stays English in Brazilian Portuguese (#1751)', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        const adjusting = PolarAlignLive(
          phase: PolarAlignStates.adjusting,
          azErrorArcmin: 2.0,
          altErrorArcmin: -1.0,
          totalErrorArcmin: 2.24,
          totalSigmaArcmin: 0.31,
        );
        const frame = PolarAlignFrameInfo(
          frameId: 'f', exposureSeconds: 1.5, captureMs: 2600, solveMs: 1200, solved: true, raDeg: 138.7, decDeg: 87.2);
        final left = <String, Set<String>>{};
        for (final (state, live) in [
          ('ready', const PolarAlignLive()),
          ('adjusting', adjusting),
          ('no numbers yet', const PolarAlignLive(phase: PolarAlignStates.adjusting)),
          ('close', adjusting.copyWith(totalErrorArcmin: 0.8)),
          ('far', adjusting.copyWith(totalErrorArcmin: 900)),
          ('no solve', adjusting.copyWith(phase: PolarAlignStates.paused)),
          ('one missed', adjusting.copyWith(consecutiveSolveFailures: 2)),
          ('a frame', adjusting.copyWith(lastFrame: frame)),
          ('result', _measured),
        ]) {
          Future<Set<String>> lines(Locale locale) async {
            await tester.pumpWidget(const SizedBox());
            await tester.pumpWidget(_harness(_FakePolarAlignClient(), live, locale: locale));
            await tester.pump(const Duration(seconds: 1));
            return linesIn(find.byType(PolarAlignPanel));
          }

          final still = leftEnglish(await lines(const Locale('en')), await lines(const Locale('pt', 'BR')),
              shared: {'Altitude', 'ALTITUDE', 'Home'});
          if (still.isNotEmpty) left[state] = still;
        }
        expect(left, isEmpty);
      });
    }

    testWidgets('the live readout is always visible (no collapse)',
        (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(
        phase: PolarAlignStates.adjusting,
        azErrorArcmin: 14.2,
        altErrorArcmin: -6.5,
        totalErrorArcmin: 15.6,
      )));
      await tester.pumpAndSettle();
      // No tap to expand: the bullseye + Az/Alt/Total readout are on the page.
      final readout = find.byKey(const Key('polar-align-readout'));
      expect(readout, findsOneWidget);
      Finder inReadout(String text) => find.descendant(of: readout, matching: find.text(text));
      expect(inReadout('+15.6′'), findsOneWidget, reason: 'total error');
      expect(inReadout('−6.5′'), findsOneWidget, reason: 'altitude');
      expect(inReadout('+14.2′'), findsOneWidget, reason: 'azimuth');
      // Each axis carries its own knob direction.
      expect(inReadout('Raise'), findsOneWidget);
      expect(inReadout('Move west'), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets); // the bullseye
    });


    // #1751: the help of this page explains "Azimute" by that word.
    testWidgets('every layout of the readout names the axes in Brazilian Portuguese', (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const live = PolarAlignLive(
        phase: PolarAlignStates.adjusting,
        azErrorArcmin: 2.0,
        altErrorArcmin: -1.0,
        totalErrorArcmin: 2.24,
      );
      // Side by side, stacked, and the strip of a short window.
      for (final size in const [Size(1400, 1000), Size(600, 1400), Size(1100, 420)]) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(_harness(_FakePolarAlignClient(), live, locale: const Locale('pt', 'BR')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Azimute · '), findsOneWidget, reason: '$size');
        expect(find.textContaining('Azimuth'), findsNothing, reason: '$size');
      }
    });

    testWidgets('the live readout says what it measures, and warns where it reads altitude poorly (#2072)', (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const live = PolarAlignLive(
        phase: PolarAlignStates.adjusting,
        azErrorArcmin: 2.0,
        altErrorArcmin: -1.0,
        totalErrorArcmin: 2.24,
      );
      await tester.pumpWidget(_harness(_FakePolarAlignClient(), live));
      await tester.pumpAndSettle();
      final measures = find.byKey(const Key('polar-align-readout-measures'));
      expect(measures, findsOneWidget);
      expect(tester.widget<Text>(measures).data, allOf(contains('refracted pole'), contains('cos alt applied')));
      expect(find.byKey(const Key('polar-align-readout-caution')), findsNothing, reason: 'a sound readout');

      final notifier = ProviderScope.containerOf(tester.element(find.byType(PolarAlignPanel)))
          .read(polarAlignLiveProvider.notifier) as _StubLiveNotifier;
      notifier.set(live.copyWith(readoutCaution: PolarAlignReadoutCautions.altitudeWeak));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-readout-caution')), findsOneWidget);
      expect(find.text(_en.polarReadoutCautionAltitudeWeak), findsOneWidget);
    });

    for (final (name, size) in [
      ('a desktop window', const Size(1400, 1000)),
      ('a laptop window', const Size(1280, 640)),
      ('a narrow window', const Size(600, 1400)),
    ]) {
      testWidgets('$name: a shifted readout shows no rating, says what may have happened and offers Measure again', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        // A number that would be rated well, seen settled, from a run that began far off.
        const live = PolarAlignLive(
          phase: PolarAlignStates.adjusting,
          stage: PolarAlignStages.align,
          azErrorArcmin: 0.3,
          altErrorArcmin: -0.4,
          totalErrorArcmin: 0.5,
          totalSigmaArcmin: 1.9,
          initialErrorArcmin: 700,
          liveSamples: 5,
          steady: true,
          measurementNoisy: true,
        );
        final api = _FakePolarAlignClient();
        await tester.pumpWidget(_harness(api, live));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('polar-align-shifted')), findsNothing);
        final said = [
          find.byKey(const Key('polar-align-initial-error')),
          find.byKey(const Key('polar-align-noisy')),
          find.byKey(const Key('polar-align-unconfirmed')),
          find.text(_en.paSteady),
          find.text('Good'),
        ];
        for (final f in said) {
          expect(f, findsOneWidget);
        }

        final notifier = ProviderScope.containerOf(tester.element(find.byType(PolarAlignPanel)))
            .read(polarAlignLiveProvider.notifier) as _StubLiveNotifier;
        notifier.set(live.copyWith(readoutCaution: PolarAlignReadoutCautions.mountShifted));
        await tester.pumpAndSettle();
        expect(find.text(_en.polarShiftTitle), findsOneWidget);
        expect(find.text(_en.polarShiftBody), findsOneWidget);
        for (final f in said) {
          expect(f, findsNothing);
        }
        expect(find.byKey(const Key('polar-align-meaning')), findsNothing);
        final total = tester.widget<Text>(find.byKey(const Key('polar-align-total')));
        expect(total.style!.color, AraColors.textSecondary, reason: 'no zone colour');
        expect(find.byKey(const Key('polar-align-done')), findsOneWidget, reason: 'the check has the last word');
        api.calls.clear();
        await tester.ensureVisible(find.byKey(const Key('polar-align-measure-again')));
        await tester.tap(find.byKey(const Key('polar-align-measure-again')));
        await tester.pumpAndSettle();
        expect(api.calls, ['measureAgain'], reason: 'one tap, and only then');
      });
    }

    testWidgets('adjusting explains the error in arcseconds and plain English', (tester) async {
      // A tall window: a short one drops this card for the one-row readout.
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(
        phase: PolarAlignStates.adjusting,
        azErrorArcmin: 0.5,
        altErrorArcmin: -0.6,
        totalErrorArcmin: 0.8,
      )));
      await tester.pumpAndSettle();
      final card = find.byKey(const Key('polar-align-meaning'));
      expect(card, findsOneWidget);
      Finder inCard(String text) => find.descendant(of: card, matching: find.text(text));
      expect(inCard('48″'), findsOneWidget);
      expect(inCard('arcseconds from the pole · accuracy unknown'), findsOneWidget);
      expect(inCard('Excellent'), findsOneWidget);
      expect(inCard('up to 1.1″'), findsOneWidget);
      expect(inCard("1/39 of the Moon's width"), findsOneWidget);
    });

    testWidgets('a laptop window keeps the readout in one row under camera and bullseye', (tester) async {
      // 1080p at 150 %: a 1280×640 window leaves the Setup pane ≈ 918×536.
      tester.view.physicalSize = const Size(1280, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          polarAlignApiProvider.overrideWithValue(_FakePolarAlignClient()),
          polarAlignLiveProvider.overrideWith(() => _StubLiveNotifier(const PolarAlignLive(
                phase: PolarAlignStates.adjusting,
                azErrorArcmin: 14.2,
                altErrorArcmin: -6.5,
                totalErrorArcmin: 15.6,
              ))),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 918, height: 536, child: FitPane(padding: EdgeInsets.all(8), child: PolarAlignPanel())),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final readout = find.byKey(const Key('polar-align-readout'));
      expect(tester.widget(readout), isA<Row>(), reason: 'the one-row strip');
      expect(find.descendant(of: readout, matching: find.text('Rough')), findsOneWidget);
      expect(find.byKey(const Key('polar-align-meaning')), findsNothing);
      expect(find.byKey(const Key('polar-align-done')), findsOneWidget);
      final scroll = tester.state<ScrollableState>(
          find.descendant(of: find.byType(FitPane), matching: find.byType(Scrollable)).first);
      expect(scroll.position.maxScrollExtent, 0);
    });

    testWidgets('night mode draws the readout at full brightness, not the zone hue', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          polarAlignApiProvider.overrideWithValue(api),
          polarAlignLiveProvider.overrideWith(() => _StubLiveNotifier(const PolarAlignLive(
                phase: PolarAlignStates.adjusting,
                azErrorArcmin: 20,
                altErrorArcmin: -30,
                totalErrorArcmin: 36.1,
              ))),
          nightModeProvider.overrideWith(_NightOn.new),
        ],
        child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: PolarAlignPanel()))),
      ));
      await tester.pumpAndSettle();
      // 36.1′ is in the yellow zone by day; under the red filter only
      // luminance survives, so it renders in the brightest text colour.
      final total = tester.widget<Text>(find.text('+36.1′'));
      expect(total.style?.color, AraColors.textPrimary);
    });

    testWidgets('Ready, the mount away from Home: Home is the one button, and a tap sends the mount Home', (tester) async {
      final api = _FakePolarAlignClient();
      final mount = FakeMount.awayFromHome();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(), mount: mount));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-start')), findsNothing, reason: 'Start waits for Home');
      expect(find.text(_en.polarHomeHint), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Home'));
      await tester.pumpAndSettle();
      expect(mount.calls, ['home']);
      expect(api.calls, isEmpty, reason: 'Home is the mount\'s own command, not a polar-align call');
    });

    testWidgets('Ready, the mount going Home: Going Home… with a Stop that stops the mount, then Start once it is Home', (tester) async {
      final api = _FakePolarAlignClient();
      final mount = FakeMount.awayFromHome();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(), mount: mount));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('polar-align-home')));
      await tester.pump();
      mount.report(mountWire(atHome: false, runtime: 'slewing'));
      await tester.pump();
      expect(find.text('Going Home…'), findsOneWidget);
      expect(find.byKey(const Key('polar-align-home')), findsNothing);
      expect(find.byKey(const Key('polar-align-start')), findsNothing);

      await tester.tap(find.byKey(const Key('polar-align-home-stop')));
      await tester.pump();
      expect(mount.calls, ['home', 'abort']);

      mount.report(mountWire());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-start')), findsOneWidget);
      expect(find.text('Going Home…'), findsNothing);
    });

    testWidgets('Ready, the mount at Home: Start Polar Alignment with the turn it makes, and a tap posts the start', (tester) async {
      final api = _FakePolarAlignClient()..settings = rigPolarAlign.copyWith(turnSpreadDeg: 50);
      final mount = FakeMount.atHome();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(), mount: mount));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-home')), findsNothing);
      expect(find.text('The mount turns 50° in all from Home, in two halves, and measures its axis.'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Start Polar Alignment'));
      await tester.pumpAndSettle();
      expect(api.calls, ['start']);
      expect(mount.calls, isEmpty);
    });

    testWidgets('Ready, a mount that cannot find Home by itself: Start, with no Home button', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(),
          mount: FakeMount(mountWire(atHome: false, canFindHome: false))));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-home')), findsNothing);
      await tester.tap(find.byKey(const Key('polar-align-start')));
      await tester.pumpAndSettle();
      expect(api.calls, ['start']);
    });

    testWidgets("Standard: the start choice shows the profile's last one, and a pick of Here saves it", (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(), mount: FakeMount.awayFromHome()));
      await tester.pumpAndSettle();
      final choice = tester.widget<SegmentedButton<String>>(find.byKey(const Key('polar-align-start-mode')));
      expect(choice.selected, {PolarAlignStartModes.home});
      expect(tester.getSize(find.text(_en.paHereModeHere)).height, greaterThan(0));
      await tester.tap(find.text(_en.paHereModeHere));
      await tester.pumpAndSettle();
      expect(api.section.puts.single.startMode, PolarAlignStartModes.here);
    });

    testWidgets('Standard, From here on a mount away from Home: Start with where to point, no Home, and the start says here', (tester) async {
      final api = _FakePolarAlignClient()..settings = rigPolarAlign.copyWith(startMode: PolarAlignStartModes.here);
      final mount = FakeMount.awayFromHome();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(), mount: mount));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-home')), findsNothing, reason: 'a run from here never needs Home');
      expect(find.text(_en.paHerePointNorth), findsOneWidget);
      expect(find.text('The mount turns 60° in all from Home, in two halves, and measures its axis.'), findsNothing);
      await tester.tap(find.byKey(const Key('polar-align-start')));
      await tester.pumpAndSettle();
      expect(api.modes, [PolarAlignStartModes.here]);
      expect(mount.calls, isEmpty);
    });

    testWidgets("Standard, a start refused as not safe from here says why in the app's words", (tester) async {
      final api = _FakePolarAlignClient()
        ..settings = rigPolarAlign.copyWith(startMode: PolarAlignStartModes.here)
        ..refuseStart = const Refusal(
            cause: RefusalCause.polarAlignNotSafeHere,
            reason: 'polar-align-not-safe-here',
            detail: 'the daemon sentence',
            parameters: {'risks': 'horizon'},
            status: 409);
      await tester.pumpWidget(_harness(api, const PolarAlignLive(), mount: FakeMount.awayFromHome()));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('polar-align-start')));
      await tester.pumpAndSettle();
      expect(find.text(_en.paHereRefusalHorizon), findsOneWidget);
    });

    testWidgets('Ready, a parked mount: Unpark is the one button; with no mount Start is off and says why', (tester) async {
      final mount = FakeMount(mountWire(atHome: false, parked: true));
      await tester.pumpWidget(_harness(_FakePolarAlignClient(), const PolarAlignLive(), mount: mount));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-start')), findsNothing);
      expect(find.text(_en.refusalPolarAlignMountParked), findsOneWidget);
      await tester.tap(find.byKey(const Key('polar-align-unpark')));
      await tester.pumpAndSettle();
      expect(mount.calls, ['unpark']);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_harness(_FakePolarAlignClient(), const PolarAlignLive(), mount: FakeMount()));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(find.byKey(const Key('polar-align-start'))).enabled, isFalse);
      expect(find.text(_en.refusalMountNotConnected), findsOneWidget);
    });

    testWidgets('a start refused for an unverified mount asks Is the mount at Home, and Yes starts it', (tester) async {
      final api = _FakePolarAlignClient()..refuseOnce = _unverified;
      final mount = _HomeMount();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(), mount: mount));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('polar-align-start')));
      await tester.pumpAndSettle();
      expect(find.text(_en.homeAskTitle), findsOneWidget, reason: 'asked here, no other page');
      await tester.tap(find.byKey(const Key('home-ask-yes')));
      await tester.pumpAndSettle();
      expect(mount.calls, ['confirm-home']);
      expect(api.calls, ['start']);
    });

    testWidgets('a start the rig refuses for a mount away from Home shows that sentence', (tester) async {
      final api = _FakePolarAlignClient()
        ..refuseStart = const Refusal(
            cause: RefusalCause.polarAlignNotHome, reason: 'polar-align-not-home', detail: 'not at Home', status: 409);
      await tester.pumpWidget(_harness(api, const PolarAlignLive()));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('polar-align-start')));
      await tester.pumpAndSettle();
      expect(find.text(_en.refusalPolarAlignNotHome), findsOneWidget);
      expect(find.byKey(const Key('polar-align-start')), findsOneWidget, reason: 'still Ready');
    });

    testWidgets('measuring shows the point being taken and Stop, which posts stop', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(
        phase: PolarAlignStates.seeding, stage: PolarAlignStages.align, measuringPoint: 2,
      )));
      await tester.pump(); // a spinner runs: no settle
      await tester.pump();
      expect(find.text('Measuring — point 2 of 3'), findsOneWidget);
      expect(find.byKey(const Key('polar-align-readout')), findsNothing);
      expect(find.byKey(const Key('polar-align-done')), findsNothing);
      await tester.tap(find.byKey(const Key('polar-align-stop')));
      await tester.pump();
      expect(api.calls, ['stop']);

      final notifier = ProviderScope.containerOf(tester.element(find.byType(PolarAlignPanel)))
          .read(polarAlignLiveProvider.notifier) as _StubLiveNotifier;
      notifier.set(const PolarAlignLive(phase: PolarAlignStates.seeding, stage: PolarAlignStages.align));
      await tester.pump();
      expect(find.text("Measuring the mount's axis…"), findsOneWidget, reason: 'the rig has not said which point');
    });

    testWidgets('after Done: Going Home…, then the verdict under Returning Home…, each with a Stop that posts stop', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(
        phase: PolarAlignStates.homing, stage: PolarAlignStages.verify,
      )));
      await tester.pump();
      await tester.pump();
      expect(find.text('Going Home…'), findsOneWidget);
      expect(find.byKey(const Key('polar-align-verdict')), findsNothing);
      await tester.tap(find.byKey(const Key('polar-align-stop')));
      await tester.pump();
      expect(api.calls, ['stop']);

      final notifier = ProviderScope.containerOf(tester.element(find.byType(PolarAlignPanel)))
          .read(polarAlignLiveProvider.notifier) as _StubLiveNotifier;
      notifier.set(const PolarAlignLive(
        phase: PolarAlignStates.homing, stage: PolarAlignStages.verify, checkSolvesDone: 3,
        totalErrorArcmin: 0.5, checkResult: _verdict,
      ));
      await tester.pump();
      expect(find.byKey(const Key('polar-align-verdict')), findsOneWidget);
      expect(find.text('Excellent'), findsOneWidget);
      expect(find.text('Returning Home…'), findsOneWidget);
      expect(find.byKey(const Key('polar-align-result-done')), findsNothing, reason: 'the mount is still moving');
      await tester.tap(find.byKey(const Key('polar-align-stop')));
      await tester.pump();
      expect(api.calls, ['stop', 'stop']);
    });

    testWidgets('a run that failed going Home says so in one sentence, with Start to go again', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(
        phase: PolarAlignStates.failed, stage: PolarAlignStages.verify,
        errorReason: 'home_failed', errorMessage: 'FindHome was refused by the driver',
      )));
      await _expand(tester);
      expect(
        tester.widget<Text>(find.byKey(const Key('polar-align-ready-note'))).data,
        'The mount did not go Home. Check the mount, send it Home, then start again.',
      );
      expect(find.textContaining('home_failed'), findsNothing);
      expect(find.byKey(const Key('polar-align-start')), findsOneWidget);
      expect(find.byKey(const Key('polar-align-start-check')), findsNothing);
      expect(find.byKey(const Key('polar-preflight')), findsNothing);
    });

    testWidgets('a mount that turned the other way is said in the app words, with Start to go again (Standard)', (tester) async {
      await tester.pumpWidget(_harness(_FakePolarAlignClient(), const PolarAlignLive(
        phase: PolarAlignStates.failed, stage: PolarAlignStages.align,
        errorReason: 'turn_wrong_way', errorMessage: 'The mount turned 10° the other way',
      )));
      await _expand(tester);
      expect(
        tester.widget<Text>(find.byKey(const Key('polar-align-ready-note'))).data,
        startsWith('The mount turned the other way than Ara told it, so Ara stopped.'),
      );
      expect(find.byKey(const Key('polar-align-start')), findsOneWidget);
    });

    testWidgets('a noisy measurement says so under the live readout and under the verdict (#2082)', (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const live = PolarAlignLive(
        phase: PolarAlignStates.adjusting, stage: PolarAlignStages.align,
        azErrorArcmin: 2.0, altErrorArcmin: -1.0, totalErrorArcmin: 2.24,
      );
      await tester.pumpWidget(_harness(_FakePolarAlignClient(), live));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-noisy')), findsNothing, reason: 'a steady measurement');

      final notifier = ProviderScope.containerOf(tester.element(find.byType(PolarAlignPanel)))
          .read(polarAlignLiveProvider.notifier) as _StubLiveNotifier;
      notifier.set(live.copyWith(measurementNoisy: true));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-noisy')), findsOneWidget);
      expect(find.text(_en.polarNoisyMeasurement), findsOneWidget);

      notifier.set(const PolarAlignLive(
        phase: PolarAlignStates.checked, stage: PolarAlignStages.verify,
        totalErrorArcmin: 0.8, altErrorArcmin: 0.5, azErrorArcmin: 0.6,
        checkResult: PolarAlignCheckResult(
            altErrorArcmin: 0.5, azErrorArcmin: 0.6, totalErrorArcmin: 0.8, verdict: 'excellent', noisy: true),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-verdict-noisy')), findsOneWidget);
    });

    testWidgets('a run on the main camera shows its solves without a guide-camera picture (#2082)', (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _FakePolarAlignClient()..frame = Uint8List.fromList([1, 2, 3]);
      await tester.pumpWidget(_harness(api, PolarAlignLive(
        phase: PolarAlignStates.adjusting, stage: PolarAlignStages.align, camera: PolarAlignCameras.main,
        azErrorArcmin: 2.0, altErrorArcmin: -1.0, totalErrorArcmin: 2.24,
        lastFrame: PolarAlignFrameInfo.fromJson({'frame_id': 'live-1', 'solved': true, 'exposure_seconds': 3.0}),
      )));
      await tester.pumpAndSettle();
      expect(find.text('Main camera'.toUpperCase()), findsOneWidget);
      expect(find.text('No preview with the main camera'), findsOneWidget);
      expect(api.calls, isNot(contains('frame')), reason: 'the guider has no picture of this run');
    });

    testWidgets('checking says which solve it is taking, and Stop posts stop', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(
        phase: PolarAlignStates.checking, stage: PolarAlignStages.verify, checkSolvesDone: 1,
      )));
      await tester.pump(); // a spinner runs: no settle
      await tester.pump();
      expect(find.text('Checking the alignment — 2 of 3'), findsOneWidget);
      await tester.tap(find.byKey(const Key('polar-align-stop')));
      await tester.pump();
      expect(api.calls, ['stop']);
    });

    testWidgets('the result shows the verdict, what it means and both axes; Adjust again posts a start and Done leaves the result', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(
        phase: PolarAlignStates.checked, stage: PolarAlignStages.verify, checkSolvesDone: 3,
        altErrorArcmin: -2.1, azErrorArcmin: 4.0, totalErrorArcmin: 4.52, zone: 'green',
        checkResult: PolarAlignCheckResult(
          altErrorArcmin: -2.1, azErrorArcmin: 4.0, totalErrorArcmin: 4.52, verdict: 'good',
        ),
      )));
      await _expand(tester);
      expect(tester.widget<Text>(find.byKey(const Key('polar-align-verdict-rating'))).data, 'Good');
      expect(tester.widget<Text>(find.byKey(const Key('polar-align-verdict-total'))).data, '4.5′ (accuracy unknown) from the pole');
      expect(tester.widget<Text>(find.byKey(const Key('polar-align-verdict-meaning'))).data, _en.polarVerdictGoodMeaning);
      expect(tester.widget<Text>(find.byKey(const Key('polar-align-verdict-axes'))).data, 'Altitude −2.1′ · Azimuth +4.0′');
      expect(find.byKey(const Key('polar-align-stop')), findsNothing, reason: 'nothing runs');

      await tester.tap(find.widgetWithText(TextButton, 'Adjust again'));
      await tester.pumpAndSettle();
      expect(api.calls, ['start']);

      await tester.tap(find.widgetWithText(FilledButton, 'Done'));
      await tester.pumpAndSettle();
      expect(api.calls, ['start'], reason: 'the run is over: Done sends nothing');
      expect(find.byKey(const Key('polar-align-verdict')), findsNothing);
      expect(find.byKey(const Key('polar-align-start')), findsOneWidget, reason: 'Ready again');
      expect(find.text('Last result: Good, 4.5′ (accuracy unknown) from the pole.'), findsOneWidget);
    });

    testWidgets("the check verdict shows its total with the verdict's own 1σ (#2072)", (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(
        phase: PolarAlignStates.checked, stage: PolarAlignStages.verify, checkSolvesDone: 3,
        altErrorArcmin: 0.3, azErrorArcmin: 0.4, totalErrorArcmin: 0.5, totalSigmaArcmin: 1.0, zone: 'green',
        checkResult: PolarAlignCheckResult(
          altErrorArcmin: 0.3, azErrorArcmin: 0.4, totalErrorArcmin: 0.5,
          verdict: 'excellent', totalSigmaArcmin: 0.6,
        ),
      )));
      await _expand(tester);
      final total = tester.widget<Text>(find.byKey(const Key('polar-align-verdict-total')));
      expect(total.data, '0.5′ ± 0.6′ from the pole', reason: "the verdict's σ, as Simple Mode shows it");
    });

    testWidgets('the check card badge rates the error plus twice its 1σ: 0.2′ ± 1.3′ does not read Excellent (#2072)', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(
        phase: PolarAlignStates.checked, stage: PolarAlignStages.verify, checkSolvesDone: 3,
        altErrorArcmin: 0.1, azErrorArcmin: 0.17, totalErrorArcmin: 0.2, totalSigmaArcmin: 1.3, zone: 'green',
        checkResult: PolarAlignCheckResult(
          altErrorArcmin: 0.1, azErrorArcmin: 0.17, totalErrorArcmin: 0.2,
          verdict: 'excellent', totalSigmaArcmin: 1.3,
        ),
      )));
      await _expand(tester);
      final badge = tester.widget<Text>(find.byKey(const Key('polar-align-verdict-rating')));
      expect(badge.data, 'Very good', reason: '0.2 + 2 × 1.3 = 2.8′');
    });

    testWidgets('idle shows Start, and a tap posts the start at once: no confirm step', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, const PolarAlignLive()));
      await tester.pumpAndSettle();
      await _expand(tester);

      final start = find.byKey(const Key('polar-align-start'));
      expect(start, findsOneWidget);
      await tester.tap(start);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(api.calls, ['start']);
    });

    testWidgets('adjusting shows the readout, and Done posts complete outside the tolerance: the user decides', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(
          api,
          const PolarAlignLive(
            phase: PolarAlignStates.adjusting,
            iteration: 5,
            altErrorArcmin: 14.2,
            azErrorArcmin: -23.4,
            totalErrorArcmin: 27.3,
            zone: 'yellow',
          )));
      await tester.pumpAndSettle();
      await _expand(tester);

      final readout = find.byKey(const Key('polar-align-readout'));
      expect(readout, findsOneWidget);
      expect(find.descendant(of: readout, matching: find.text('−23.4′')), findsOneWidget);
      expect(find.descendant(of: readout, matching: find.text('Lower')), findsOneWidget);
      expect(find.descendant(of: readout, matching: find.text('Move east')), findsOneWidget);
      expect(find.textContaining('Done turns on'), findsNothing, reason: 'no reason line: nothing holds Done');
      expect(find.byKey(const Key('polar-align-check')), findsNothing);

      // 27.3′ is far outside the 1′ tolerance: Done is still the user's call.
      await tester.ensureVisible(find.byKey(const Key('polar-align-done')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('polar-align-done')));
      await tester.pumpAndSettle();
      expect(api.calls, ['complete']);
      await tester.tap(find.byKey(const Key('polar-align-stop')));
      await tester.pumpAndSettle();
      expect(api.calls, ['complete', 'stop']);
    });

    testWidgets('paused with no solve: Done still posts complete', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(
          api,
          const PolarAlignLive(phase: PolarAlignStates.paused, totalErrorArcmin: 12, consecutiveSolveFailures: 5)));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('polar-align-done')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('polar-align-done')));
      await tester.pumpAndSettle();
      expect(api.calls, ['complete']);
    });

    testWidgets('in-tolerance Done posts complete', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(
          api,
          const PolarAlignLive(
            phase: PolarAlignStates.adjusting,
            altErrorArcmin: 0.3,
            azErrorArcmin: 0.4,
            totalErrorArcmin: 0.5,
            zone: 'green',
          )));
      await tester.pumpAndSettle();
      await _expand(tester);

      await tester.ensureVisible(find.byKey(const Key('polar-align-done')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('polar-align-done')));
      await tester.pumpAndSettle();
      expect(api.calls, ['complete']);
    });

    testWidgets("the readout shows the total with its 1σ; inside the tolerance but not with twice it, Done is allowed and the screen says it can't confirm (#2072)",
        (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(
          api,
          const PolarAlignLive(
            phase: PolarAlignStates.adjusting,
            stage: PolarAlignStages.align,
            altErrorArcmin: 0.3,
            azErrorArcmin: 0.4,
            totalErrorArcmin: 0.5,
            totalSigmaArcmin: 0.4,
            zone: 'green',
          )));
      await _expand(tester);

      expect(find.text('+0.5′ ± 0.4′'), findsOneWidget);
      expect(find.byKey(const Key('polar-align-unconfirmed')), findsOneWidget);
      expect(find.textContaining("this measurement can't confirm the alignment"), findsOneWidget);
      // Done is not held by the σ (Joey, 2026-11-21).
      await tester.ensureVisible(find.byKey(const Key('polar-align-done')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('polar-align-done')));
      await tester.pumpAndSettle();
      expect(api.calls, ['complete']);
    });

    testWidgets('with the error plus 2σ inside the tolerance the screen does not call it unconfirmed (#2072)', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(
          api,
          const PolarAlignLive(
            phase: PolarAlignStates.adjusting,
            stage: PolarAlignStages.align,
            altErrorArcmin: 0.3,
            azErrorArcmin: 0.4,
            totalErrorArcmin: 0.5,
            totalSigmaArcmin: 0.25,
            zone: 'green',
          )));
      await _expand(tester);

      expect(find.byKey(const Key('polar-align-unconfirmed')), findsNothing, reason: '0.5 + 2 × 0.25 is exactly the 1′ tolerance');
    });

    testWidgets('the live quality card rates the error plus twice its 1σ: 0.2′ ± 1.3′ does not read Excellent (#2072)', (tester) async {
      // A tall window: a short one drops this card for the one-row readout.
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, const PolarAlignLive(
        phase: PolarAlignStates.adjusting,
        azErrorArcmin: 0.17,
        altErrorArcmin: 0.1,
        totalErrorArcmin: 0.2,
        totalSigmaArcmin: 1.3,
      )));
      await tester.pumpAndSettle();
      final card = find.byKey(const Key('polar-align-meaning'));
      Finder inCard(String text) => find.descendant(of: card, matching: find.text(text));
      expect(inCard('Excellent'), findsNothing);
      expect(inCard('Very good'), findsOneWidget);
    });

    testWidgets('single mode shows Take Frame and posts a capture request', (tester) async {
      final api = _FakePolarAlignClient()
        ..settings = rigPolarAlign.copyWith(loopMode: PolarAlignLoopModes.single);
      await tester.pumpWidget(_harness(
          api,
          const PolarAlignLive(
            phase: PolarAlignStates.adjusting,
            totalErrorArcmin: 30,
          )));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('polar-align-take-frame')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('polar-align-take-frame')));
      await tester.pumpAndSettle();
      expect(api.calls, ['capture']);
    });

    testWidgets('loop mode has no Take Frame; switching to Single saves it', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(
          api,
          const PolarAlignLive(phase: PolarAlignStates.adjusting, totalErrorArcmin: 30)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-take-frame')), findsNothing);

      await tester.ensureVisible(find.text('Single'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Single'));
      await tester.pumpAndSettle();
      expect(api.section.sent, hasLength(1));
      expect(api.settings.loopMode, PolarAlignLoopModes.single);
      expect(find.byKey(const Key('polar-align-take-frame')), findsOneWidget);
    });

    testWidgets('a failed save rolls the mode back to what the server has', (tester) async {
      final api = _FakePolarAlignClient();
      api.section.refuse = Exception('network down');
      await tester.pumpWidget(_harness(
          api,
          const PolarAlignLive(phase: PolarAlignStates.adjusting, totalErrorArcmin: 30)));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Single'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Single'));
      await tester.pumpAndSettle();
      expect(api.section.sent, hasLength(1));
      expect(api.section.puts, isEmpty);
      expect(api.settings.loopMode, PolarAlignLoopModes.loop);
      expect(find.byKey(const Key('polar-align-take-frame')), findsNothing,
          reason: 'the server still loops, so the panel must not offer Take Frame');
    });

    testWidgets("an exposure refused as stale shows the rig's copy again, and the next one saves (ADR 0015)",
        (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, const PolarAlignLive()));
      await tester.pumpAndSettle();
      final loads = api.section.loads;
      api.section.refuse = staleSave();

      await tester.enterText(find.byKey(const Key('polar-align-exposure')), '5');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(api.section.puts, isEmpty);
      expect(api.section.loads, loads + 1, reason: "the rig's copy is loaded again");
      final field = find.byKey(const Key('polar-align-exposure'));
      expect(tester.widget<TextField>(field).controller!.text, isNot('5'),
          reason: 'the rig still takes 1 s frames: 5 s must not stay on screen');
      expect(tester.widget<TextField>(field).controller!.text, '1.0');

      api.section.refuse = null;
      await tester.enterText(find.byKey(const Key('polar-align-exposure')), '5');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(api.section.puts.single.exposureSeconds, 5.0);
    });

    testWidgets('a new exposure is saved; an invalid one is refused', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, const PolarAlignLive()));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('polar-align-exposure')), '2.5');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(api.settings.exposureSeconds, 2.5);

      await tester.enterText(find.byKey(const Key('polar-align-exposure')), '0');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(api.settings.exposureSeconds, 2.5);
      expect(find.textContaining('Exposure must be'), findsOneWidget);
    });

    testWidgets(
        'the capture settings wait for the profile from the rig: Not loaded with Retry; Done does not wait for it (ADR 0015)',
        (tester) async {
      final api = _FakePolarAlignClient();
      api.section.initial = null; // the rig does not answer
      await tester.pumpWidget(_harness(
          api,
          const PolarAlignLive(phase: PolarAlignStates.adjusting, totalErrorArcmin: 0.5)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-exposure')), findsNothing, reason: 'no default exposure shows');
      expect(find.byKey(const Key('polar-align-mode')), findsNothing);
      expect(find.byKey(const Key('section-retry')), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(find.byKey(const Key('polar-align-done'))).enabled, isTrue,
          reason: 'Done judges nothing against a tolerance: it needs no profile');
      expect(api.section.sent, isEmpty);

      api.settings = rigPolarAlign;
      await tester.ensureVisible(find.byKey(const Key('section-retry')));
      await tester.tap(find.byKey(const Key('section-retry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-exposure')), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(find.byKey(const Key('polar-align-done'))).enabled, isTrue);
    });

    testWidgets("Start's line names only the rig's own turn: none until the profile loads (ADR 0015)",
        (tester) async {
      final api = _FakePolarAlignClient();
      api.section.initial = null; // the rig does not answer
      await tester.pumpWidget(_harness(api, const PolarAlignLive()));
      await _expand(tester);
      expect(find.byKey(const Key('polar-align-ready-line')), findsNothing,
          reason: 'no made-up turn is said before the mount moves');
      expect(find.byKey(const Key('polar-align-start')), findsOneWidget);

      api.settings = rigPolarAlign.copyWith(turnSpreadDeg: 40);
      await tester.ensureVisible(find.byKey(const Key('section-retry')).first);
      await tester.tap(find.byKey(const Key('section-retry')).first);
      await tester.pumpAndSettle();
      expect(find.text('The mount turns 40° in all from Home, in two halves, and measures its axis.'), findsOneWidget);
    });

    const solvedFrame = PolarAlignLive(
      phase: PolarAlignStates.adjusting,
      totalErrorArcmin: 30,
      lastFrame: PolarAlignFrameInfo(
        frameId: 'live-4',
        solved: true,
        exposureSeconds: 1,
        captureMs: 1620,
        solveMs: 480,
        raDeg: 138.6667,
        decDeg: 87.1822,
      ),
    );

    testWidgets('shows the last frame timings and solved pointing', (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(
          api,
          const PolarAlignLive(
            phase: PolarAlignStates.adjusting,
            totalErrorArcmin: 30,
            lastFrame: PolarAlignFrameInfo(
              frameId: 'live-4',
              solved: true,
              exposureSeconds: 1,
              captureMs: 1620,
              solveMs: 480,
              raDeg: 138.6667,
              decDeg: 87.1822,
            ),
          )));
      await tester.pumpAndSettle();
      expect(find.text('Last frame: 1.0 s exposure · capture 1.6 s · solve 0.5 s'), findsOneWidget);
      expect(find.text('Solved: RA 09h14m40s  Dec +87°10′56″'), findsOneWidget);
    });

    testWidgets('a short window puts the timings and the pointing on one line', (tester) async {
      await tester.pumpWidget(_harness(_FakePolarAlignClient(), solvedFrame));
      await tester.pumpAndSettle();
      expect(find.text('1.0 s · capture 1.6 s · solve 0.5 s · RA 09h14m40s  Dec +87°10′56″'), findsOneWidget);
      expect(find.byKey(const Key('polar-align-last-solve')), findsNothing);
    });

    testWidgets('an active routine shows the guide camera live view', (tester) async {
      // A real 64×48 PNG, so the view decodes and lays out the frame.
      final png = (await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 64, 48), Paint()..color = Colors.white);
        final image = await recorder.endRecording().toImage(64, 48);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data!.buffer.asUint8List();
      }))!;
      final api = _FakePolarAlignClient()
        ..status = const PolarAlignStatus(state: PolarAlignStates.adjusting, currentErrorArcmin: 30)
        ..frame = png;
      await tester.pumpWidget(_harness(
          api, const PolarAlignLive(phase: PolarAlignStates.adjusting, totalErrorArcmin: 30)));
      await tester.pumpAndSettle();

      expect(api.calls, contains('frame'));
      expect(find.byKey(const Key('polar-align-live-view')), findsOneWidget);
      // The 64-pixel frame scales up to its card instead of sitting at its own
      // pixel size (it stayed small in a big empty card at 4K).
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(tester.getRect(find.byKey(const Key('polar-align-live-view'))).width, greaterThan(100));
      // The other controls stay alongside it.
      expect(find.byKey(const Key('polar-align-exposure')), findsOneWidget);
      expect(find.byKey(const Key('polar-align-mode')), findsOneWidget);
      expect(find.byKey(const Key('polar-align-readout')), findsOneWidget);
    });

    testWidgets('the enlarged picture follows the live photos and keeps its zoom', (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<Uint8List> picture(Color color) async => (await tester.runAsync(() async {
            final recorder = ui.PictureRecorder();
            Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 640, 480), Paint()..color = color);
            final image = await recorder.endRecording().toImage(640, 480);
            return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
          }))!;
      Future<void> draw() async {
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pumpAndSettle();
        }
      }

      final first = await picture(Colors.white);
      final second = await picture(Colors.black);
      PolarAlignLive after(int frame) => PolarAlignLive(
          phase: PolarAlignStates.adjusting,
          totalErrorArcmin: 30,
          lastFrame: PolarAlignFrameInfo.fromJson({'frame_id': 'live-$frame', 'solved': true}));
      final api = _FakePolarAlignClient()..frame = first;
      await tester.pumpWidget(_harness(api, after(1)));
      await draw();
      await tester.tap(find.byKey(const Key('polar-align-live-view')));
      await draw();
      final large = find.descendant(of: find.byType(Dialog), matching: find.byType(Image));
      List<int> shown() => (tester.widget<Image>(large).image as MemoryImage).bytes;
      double zoom() => tester
          .widget<Transform>(find.ancestor(of: large, matching: find.byType(Transform)).first)
          .transform
          .getMaxScaleOnAxis();
      expect(shown(), first);

      final middle = tester.getCenter(find.byType(InteractiveViewer));
      final one = await tester.startGesture(middle - const Offset(10, 0));
      final two = await tester.startGesture(middle + const Offset(10, 0));
      await one.moveBy(const Offset(-20, 0));
      await two.moveBy(const Offset(20, 0));
      await one.up();
      await two.up();
      await tester.pumpAndSettle();
      final zoomed = zoom();
      expect(zoomed, greaterThan(1.5));

      api.frame = second;
      (ProviderScope.containerOf(tester.element(find.byType(PolarAlignPanel)))
              .read(polarAlignLiveProvider.notifier) as _StubLiveNotifier)
          .set(after(2));
      await draw();
      expect(shown(), second);
      expect(zoom(), zoomed);
    });

    testWidgets('paused shows the no-solve banner', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(
          api,
          const PolarAlignLive(
            phase: PolarAlignStates.paused,
            totalErrorArcmin: 12,
            consecutiveSolveFailures: 5,
          )));
      await tester.pumpAndSettle();
      await _expand(tester);
      expect(find.byKey(const Key('polar-align-paused-banner')), findsOneWidget);
    });

    testWidgets('a failed run shows why in one sentence', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(
          api,
          const PolarAlignLive(
            phase: PolarAlignStates.failed,
            errorReason: 'seed_solve_failed',
            errorMessage: 'check focus',
          )));
      await tester.pumpAndSettle();
      await _expand(tester);
      expect(tester.widget<Text>(find.byKey(const Key('polar-align-ready-note'))).data, 'check focus');
    });

    // #2107 the full UI words a stop from outside from its stopped_by too.
    testWidgets('Advanced: a run the fault reaction ended names the fault reaction, not Stop Mount', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(
          api,
          const PolarAlignLive(
            phase: PolarAlignStates.failed,
            errorReason: 'slew_aborted_externally',
            errorMessage: 'the mount was stopped from outside polar alignment (Stop Mount)',
            errorStoppedBy: 'fault_reaction',
          )));
      await tester.pumpAndSettle();
      await _expand(tester);
      expect(find.textContaining(_en.polarAlignStoppedFromOutside('fault_reaction')), findsOneWidget);
      expect(find.textContaining('Stop Mount'), findsNothing);
    });

    testWidgets('under 2′ the bullseye becomes the near-pole reticle', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(
          api,
          const PolarAlignLive(
            phase: PolarAlignStates.adjusting,
            iteration: 9,
            altErrorArcmin: 0.9,
            azErrorArcmin: -0.6,
            totalErrorArcmin: 1.1,
            zone: 'green',
          )));
      await tester.pumpAndSettle();
      final ring = tester.widget<Text>(find.byKey(const Key('polar-align-ring')));
      expect(ring.data, 'Reticle 2′ · rings 30″');
      final painter = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((p) => p.painter)
          .whereType<BullseyePainter>()
          .single;
      expect(painter.reticle, isTrue);
    });

    testWidgets('a bolt turned the wrong way shows the nudge, which clears once it improves',
        (tester) async {
      final api = _FakePolarAlignClient();
      const first = PolarAlignLive(
        phase: PolarAlignStates.adjusting,
        iteration: 1,
        altErrorArcmin: 10.0,
        azErrorArcmin: -4.0,
        totalErrorArcmin: 10.8,
        zone: 'yellow',
      );
      await tester.pumpWidget(_harness(api, first));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-nudge')), findsNothing, reason: 'no baseline yet');

      final notifier = ProviderScope.containerOf(tester.element(find.byType(PolarAlignPanel)))
          .read(polarAlignLiveProvider.notifier) as _StubLiveNotifier;
      notifier.set(const PolarAlignLive(
        phase: PolarAlignStates.adjusting,
        iteration: 2,
        altErrorArcmin: 13.0,
        azErrorArcmin: -4.1,
        totalErrorArcmin: 13.6,
        zone: 'yellow',
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-nudge')), findsOneWidget);
      expect(find.textContaining('altitude bolt'), findsOneWidget);

      // The nudge stays while the next frames are within noise …
      notifier.set(const PolarAlignLive(
        phase: PolarAlignStates.adjusting,
        iteration: 3,
        altErrorArcmin: 13.1,
        azErrorArcmin: -4.0,
        totalErrorArcmin: 13.7,
        zone: 'yellow',
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-nudge')), findsOneWidget);

      // … and goes the moment altitude actually improves by more than the noise.
      notifier.set(const PolarAlignLive(
        phase: PolarAlignStates.adjusting,
        iteration: 4,
        altErrorArcmin: 11.0,
        azErrorArcmin: -4.0,
        totalErrorArcmin: 11.7,
        zone: 'yellow',
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-nudge')), findsNothing);
    });

    testWidgets('the nudge expires after a few frames of no change, and a new run starts clean',
        (tester) async {
      final api = _FakePolarAlignClient();
      PolarAlignLive at(int i, double alt, {String phase = PolarAlignStates.adjusting}) => PolarAlignLive(
          phase: phase, iteration: i, altErrorArcmin: alt, azErrorArcmin: -4.0, totalErrorArcmin: alt.abs() + 0.5);
      await tester.pumpWidget(_harness(api, at(1, 10.0)));
      await tester.pumpAndSettle();
      final notifier = ProviderScope.containerOf(tester.element(find.byType(PolarAlignPanel)))
          .read(polarAlignLiveProvider.notifier) as _StubLiveNotifier;
      notifier.set(at(2, 13.0));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-nudge')), findsOneWidget);
      for (var i = 3; i <= 5; i++) {
        notifier.set(at(i, 13.0 + 0.1 * i));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('polar-align-nudge')), findsOneWidget, reason: 'frame $i');
      }
      notifier.set(at(6, 13.6));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-nudge')), findsNothing, reason: 'expired');

      // Stop, then a new run whose first adjust frame is iteration 1 again, then a
      // frame 2 that is worse than the OLD run's last frame but not than frame 1:
      // no cross-run comparison, no false nudge.
      notifier.set(at(0, 13.6, phase: PolarAlignStates.stopped));
      await tester.pumpAndSettle();
      notifier.set(at(1, 20.0));
      await tester.pumpAndSettle();
      notifier.set(at(2, 20.2));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('polar-align-nudge')), findsNothing);
    });
  });

  group('P3–P5 the result in Standard', () {
    testWidgets('the result shows each axis with its ±, the repeat test, the drift check and Measure precision', (tester) async {
      final api = _FakePolarAlignClient();
      await tester.pumpWidget(_harness(api, _measured));
      await _expand(tester);
      expect(tester.widget<Text>(find.byKey(const Key('polar-align-verdict-axes'))).data,
          'Altitude −0.2′ ± 0.3′ · Azimuth +1.5′ ± 0.8′');
      expect(find.text('The results spread ± 0.4′; each measurement said ± 0.8′.'), findsOneWidget);
      expect(find.text("Each measurement's ± was honest."), findsOneWidget);
      expect(find.textContaining('about 2.4′ ± 0.7′ (rough)'), findsOneWidget);
      final button = find.byKey(const Key('polar-measure-precision'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(api.calls, ['precision:3']);
    });

    testWidgets('a repeat test refused for an unverified mount asks, and Yes runs it', (tester) async {
      final api = _FakePolarAlignClient()..refuseOnce = _unverified;
      final mount = _HomeMount();
      await tester.pumpWidget(_harness(api, _measured, mount: mount));
      await _expand(tester);
      final button = find.byKey(const Key('polar-measure-precision'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('home-ask-yes')));
      await tester.pumpAndSettle();
      expect(mount.calls, ['confirm-home']);
      expect(api.calls, ['precision:3']);
    });

    testWidgets('a repeat test in progress names the measurement being taken', (tester) async {
      await tester.pumpWidget(_harness(_FakePolarAlignClient(), const PolarAlignLive(
        phase: PolarAlignStates.checking, stage: PolarAlignStages.verify, checkSolvesDone: 1, precisionRun: true,
        precision: PolarAlignPrecision(count: 3, done: 1),
      )));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Measuring precision: 2 of 3'), findsWidgets);
    });

    testWidgets('a drift result from before this alignment says so', (tester) async {
      await tester.pumpWidget(_harness(_FakePolarAlignClient(), PolarAlignLive(
        phase: _measured.phase, stage: _measured.stage, checkSolvesDone: 3, totalErrorArcmin: 1.5,
        checkResult: _measured.checkResult,
        driftCheck: const PolarAlignDriftCheck(errorArcmin: 2.4, lowerBound: true, afterAlignment: false),
      )));
      await _expand(tester);
      expect(find.textContaining('at least 2.4′'), findsOneWidget);
      expect(find.textContaining('Measured before this alignment'), findsOneWidget);
    });
  });
}
