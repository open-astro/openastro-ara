import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/util/sky_tonight.dart';
import 'package:openastroara/widgets/sky_atlas/night_curve.dart';

import '../../support/settings_values.dart';

/// The star's transit. From the equator a star on the celestial equator climbs
/// 15° an hour due east, passes overhead and goes down due west.
final _top = DateTime.utc(2026, 11, 17, 22);
const _site = TestSiteSettings(longitudeDeg: 10);

DateTime _at(int hours) => _top.add(Duration(hours: hours));

TargetTrack _track(int from, int to) => targetTrack(
  _site,
  localSiderealTimeDeg(_top, _site.longitudeDeg),
  0,
  from: _at(from),
  to: _at(to),
  intervals: 48,
);

Future<void> _pump(
  WidgetTester tester,
  Widget curve, {
  Locale locale = const Locale('en'),
  double text = 1,
}) => tester.pumpWidget(
  MaterialApp(
    locale: locale,
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(text)),
      child: Center(child: curve),
    ),
  ),
);

String _hhmm(DateTime utc) {
  final t = utc.toLocal();
  return '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';
}

void main() {
  // 1 px a degree, 100 px a night: the horizon is at 91, 90° at 1.
  Widget curve(TargetTrack track, DateTime now) =>
      NightCurve(track: track, nowUtc: now, width: 100, height: 101);

  testWidgets(
    'the curve draws the height over the horizon, with a bar and a dot for now',
    (tester) async {
      await _pump(tester, curve(_track(-6, 6), _at(-3)));
      expect(
        find.descendant(
          of: find.byType(NightCurve),
          matching: find.byType(CustomPaint),
        ),
        paints
          // The time above the horizon, filled down to it.
          ..path(
            color: AraColors.border,
            includes: const [Offset(50, 3), Offset(25, 48), Offset(50, 90)],
            excludes: const [Offset(25, 44), Offset(50, 93)],
          )
          ..line(
            p1: const Offset(0, 91),
            p2: const Offset(100, 91),
            color: AraColors.textTertiary,
          )
          ..path(color: AraColors.textSecondary, style: PaintingStyle.stroke)
          ..line(color: AraColors.textPrimary)
          ..something((method, arguments) {
            if (method != #drawCircle) return false;
            final at = arguments[0] as Offset;
            expect(at.dx, closeTo(25, 0.1));
            expect(at.dy, closeTo(46, 0.2));
            return true;
          }),
      );
    },
  );

  testWidgets('a target under the horizon is drawn under its line', (
    tester,
  ) async {
    // It rises six hours before its transit: a quarter of this night is over.
    await _pump(tester, curve(_track(-8, 0), _at(-7)));
    expect(
      find.descendant(
        of: find.byType(NightCurve),
        matching: find.byType(CustomPaint),
      ),
      paints
        ..path(
          color: AraColors.border,
          excludes: const [Offset(12, 90), Offset(12, 95)],
        )
        ..line()
        ..path()
        ..line()
        ..something((method, arguments) {
          if (method != #drawCircle) return false;
          expect((arguments[0] as Offset).dy, closeTo(101, 0.1));
          return true;
        }),
    );
  });

  testWidgets('a plan made by day has no mark for now', (tester) async {
    for (final now in [_at(-7), _at(7)]) {
      await _pump(tester, curve(_track(-6, 6), now));
      expect(
        find.descendant(
          of: find.byType(NightCurve),
          matching: find.byType(CustomPaint),
        ),
        isNot(paints..circle()),
      );
    }
  });

  testWidgets(
    'a screen reader hears when it is highest, where, and which way it goes',
    (tester) async {
      String said() => tester.getSemantics(find.byType(NightCurve)).label;
      await _pump(tester, curve(_track(-6, -1), _at(-3)));
      expect(
        said(),
        'Highest tonight at ${_hhmm(_at(-1))}: 75°, east. Rising now',
      );
      await _pump(tester, curve(_track(1, 6), _at(3)));
      expect(
        said(),
        'Highest tonight at ${_hhmm(_at(1))}: 75°, west. Sinking now',
      );
      await _pump(tester, curve(_track(1, 6), _at(-3)));
      expect(said(), 'Highest tonight at ${_hhmm(_at(1))}: 75°, west');
      await _pump(
        tester,
        curve(_track(1, 6), _at(3)),
        locale: const Locale('pt', 'BR'),
      );
      expect(
        said(),
        'Mais alto esta noite às ${_hhmm(_at(1))}: 75°, oeste. Descendo agora',
      );
    },
  );

  testWidgets('it says the transit itself, not the point of the curve beside it', (
    tester,
  ) async {
    // Seven minutes off the curve's points, where the target stands northeast.
    final track = targetTrack(
      _site,
      localSiderealTimeDeg(_top, _site.longitudeDeg),
      3,
      from: _at(-6).add(const Duration(minutes: 7)),
      to: _at(6).add(const Duration(minutes: 7)),
      intervals: 48,
    );
    await _pump(tester, curve(track, _at(7)));
    expect(
      tester.getSemantics(find.byType(NightCurve)).label,
      'Highest tonight at ${_hhmm(track.transitUtc!)}: 87°, north',
    );
    expect(track.transitUtc!.difference(_top).inSeconds.abs(), lessThan(2));
    expect(track.peak!.utc, isNot(track.highest!.utc));
  });

  testWidgets('it grows with the text, to twice its height', (tester) async {
    for (final (text, height) in [(1.0, 24.0), (1.5, 36.0), (3.0, 48.0)]) {
      await _pump(
        tester,
        NightCurve(track: _track(-6, 6), nowUtc: _top),
        text: text,
      );
      expect(tester.getSize(find.byType(NightCurve)), Size(84, height));
    }
  });

  test('only another curve or another now is painted again', () {
    final track = _track(-6, 6);
    final was = NightCurvePainter(track.samples, 10);
    expect(NightCurvePainter(track.samples, 10).shouldRepaint(was), isFalse);
    expect(NightCurvePainter(track.samples, 11).shouldRepaint(was), isTrue);
    expect(
      NightCurvePainter(_track(-5, 6).samples, 10).shouldRepaint(was),
      isTrue,
    );
  });
}
