import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations_en.dart';
import 'package:openastroara/models/guiding/frame_guiding.dart';
import 'package:openastroara/models/library/live_library.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/guiding_night_api.dart';
import 'package:openastroara/services/saved_server_service.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/stats/guiding_night_state.dart';
import 'package:openastroara/widgets/guider/frame_guiding_lines.dart';
import 'package:openastroara/widgets/stats/guiding_night_section.dart';

class _Servers implements SavedServerService {
  @override
  Future<List<AraServer>> loadAll() async => const [
    AraServer(hostname: 'h', port: 5555),
  ];
  @override
  Future<void> saveAll(List<AraServer> servers) async {}
  @override
  Future<void> add(AraServer server) async {}
}

class _Night implements GuidingNightClient {
  _Night(this.night);
  final GuidingNight night;
  @override
  Future<GuidingNight> fetch() async => night;
  @override
  void close() {}
}

void main() {
  final l10n = AppLocalizationsEn();

  test('a frame detail carries its guiding from the wire', () {
    final d = LibraryFrameDetail.fromJson({
      'id': 'f1',
      'width': 10,
      'height': 10,
      'guiding': {
        'ra_rms_arcsec': 2.1,
        'dec_rms_arcsec': 0.4,
        'total_rms_arcsec': 2.14,
        'peak_arcsec': 4.0,
        'elongation_angle_deg': 3.0,
        'elongation_axis': 'ra',
        'rms_high': true,
        'elongation_high': false,
        'night_median_rms_arcsec': 0.8,
      },
    });
    final g = d.guiding!;
    expect(g.axis, StretchAxis.ra);
    expect(g.raRms, 2.1);
    expect(g.rmsHigh, isTrue);
    expect(LibraryFrameDetail.fromJson({'id': 'x'}).guiding, isNull);
  });

  test('a guided frame reads its RMS, its stretch along RA and what stands out tonight', () {
    const g = FrameGuiding(
      raRms: 2.1,
      decRms: 0.4,
      totalRms: 2.14,
      peak: 4,
      elongationAngle: 3,
      axis: StretchAxis.ra,
      rmsHigh: true,
      stretchHigh: true,
      nightMedianRms: 0.8,
      startedUnsettled: true,
    );
    expect(frameGuidingLines(l10n, g), [
      'Guiding 2.14″ (RA 2.10″, Dec 0.40″), peak 4.00″',
      'Stars stretched along RA: RA guiding 2.10″ during this frame',
      'Guiding far worse than tonight\'s usual 0.80″',
      'Stars far more stretched than tonight\'s usual',
      'Started before guiding settled',
    ]);
  });

  test('without a plate solve the stretch is told in picture terms', () {
    const g = FrameGuiding(
      totalRms: 0.7,
      raRms: 0.5,
      decRms: 0.5,
      peak: 1,
      elongationAngle: 44.6,
    );
    expect(frameGuidingLines(l10n, g), [
      'Guiding 0.70″ (RA 0.50″, Dec 0.50″), peak 1.00″',
      'Stars stretched at 45° in the picture (no plate solve yet to tell RA from Dec)',
    ]);
  });

  test(
    'a tuning change reads as one plain line with how the frames did after',
    () {
      final at = DateTime(2026, 12, 17, 23, 41);
      expect(
        guidingChangeLine(
          l10n,
          GuidingTuningChange(
            at: at,
            setting: 'ra_aggressiveness',
            from: 0.8,
            to: 0.9,
            outcome: 'kept',
            result: 'stars_rounder',
          ),
        ),
        '23:41 guiding: RA correction raised to 90%, stars rounder after',
      );
      expect(
        guidingChangeLine(
          l10n,
          GuidingTuningChange(
            at: at,
            setting: 'exposure',
            from: 2000,
            to: 4000,
            outcome: 'reverted',
            result: 'worse',
          ),
        ),
        '23:41 guiding: guide exposure changed to 4 s, put back: frames got worse',
      );
    },
  );

  testWidgets(
    'tonight\'s guiding on Stats lists the changes and the frames that stood out, on a phone',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final night = GuidingNight(
        changes: [
          GuidingTuningChange(
            at: DateTime(2026, 12, 17, 23, 41),
            setting: 'dec_aggressiveness',
            from: 0.7,
            to: 0.6,
            outcome: 'trial',
          ),
        ],
        measuredFrames: 12,
        flagged: [
          FlaggedFrame(
            'f9',
            DateTime(2026, 12, 17, 23, 58),
            'M 31',
            const FrameGuiding(
              totalRms: 2.4,
              rmsHigh: true,
              nightMedianRms: 0.8,
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            savedServerServiceProvider.overrideWithValue(_Servers()),
            guidingNightApiFactoryProvider.overrideWithValue(
              (_) => _Night(night),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: GuidingNightSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Guiding tonight'), findsOneWidget);
      expect(
        find.text(
          '23:41 guiding: Dec correction lowered to 60%, checking the next frames',
        ),
        findsOneWidget,
      );
      expect(find.text('1 of 12 frames stood out'), findsOneWidget);
      expect(
        find.text('23:58 M 31: Guiding far worse than tonight\'s usual 0.80″'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
