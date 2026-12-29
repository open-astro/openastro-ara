import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/collimation_verdict.dart';
import 'package:openastroara/widgets/focus/collimation_dial.dart';

void main() {
  final at = DateTime.utc(2026, 10, 13, 2);
  final en = lookupAppLocalizations(const Locale('en'));

  test('parses the WS payload; insufficient or malformed is no verdict', () {
    final v = CollimationVerdict.fromPayload(const {
      'severity': 'slight',
      'offset_percent': 12.3,
      'direction_degrees': 90.0,
      'stars_used': 14,
    }, at: at)!;
    expect(v.severity, CollimationSeverity.slight);
    expect(v.offsetPercent, 12.3);
    expect(v.starsUsed, 14);
    expect(
      CollimationVerdict.fromPayload(const {
        'severity': 'insufficient',
        'offset_percent': 0,
      }, at: at),
      isNull,
    );
    expect(
      CollimationVerdict.fromPayload(const {'severity': 'good'}, at: at),
      isNull,
      reason: 'no offset',
    );
    expect(
      CollimationVerdict.fromPayload(const {
        'severity': 'good',
        'offset_percent': double.nan,
      }, at: at),
      isNull,
      reason: 'NaN offset',
    );
  });

  test(
    'clock position is in the image frame: +x is 3, +y (down) is 6, up is 12',
    () {
      CollimationVerdict at_(double deg) => CollimationVerdict(
        severity: CollimationSeverity.slight,
        offsetPercent: 10,
        directionDegrees: deg,
        starsUsed: 9,
        atUtc: at,
      );
      expect(at_(0).clockHour, 3);
      expect(at_(90).clockHour, 6);
      expect(at_(180).clockHour, 9);
      expect(at_(270).clockHour, 12);
      expect(at_(-90).clockHour, 12);
      expect(at_(44).clockHour, 4, reason: 'nearest hour');
    },
  );

  test('headline, detail and the design hint', () {
    final v = CollimationVerdict(
      severity: CollimationSeverity.significant,
      offsetPercent: 18.04,
      directionDegrees: 30,
      starsUsed: 1,
      atUtc: at,
    );
    expect(
      v.headline(en),
      'Significant miscollimation — collimate before continuing',
    );
    expect(
      v.detail(en),
      'The dark middle of the out-of-focus stars is 18.0 % of the star\'s width off center, toward 4 o\'clock in the picture (1 star).',
    );
    expect(collimationHintFor(en, 'sct', v.severity), contains('secondary mirror'));
    expect(
      collimationHintFor(en, 'newtonian', v.severity),
      contains('primary and/or secondary'),
    );
    expect(
      collimationHintFor(en, 'refractor', v.severity),
      contains('tilted camera'),
    );
    expect(
      collimationHintFor(en, 'sct', CollimationSeverity.good),
      'Nothing to do.',
    );
  });

  test('#1134 the focuser position of the measured picture; none from an older daemon', () {
    CollimationVerdict read(Map<String, dynamic> more) =>
        CollimationVerdict.fromPayload({'severity': 'slight', 'offset_percent': 8, ...more}, at: at)!;
    expect(read({'focuser_position': 10400}).focuserPosition, 10400);
    expect(read({}).focuserPosition, isNull);
  });

  test('#2363 a size that is a lower limit says so; an older daemon does not say', () {
    CollimationVerdict read(Map<String, dynamic> more) => CollimationVerdict.fromPayload(
      {'severity': 'slight', 'offset_percent': 10.04, 'direction_degrees': 0, 'stars_used': 9, ...more},
      at: at,
    )!;
    for (final exact in [read({}), read({'at_least': false})]) {
      expect(exact.atLeast, isFalse);
      expect(exact.canBeMoreThanSlight, isFalse);
      expect(exact.headline(en), 'Slight miscollimation detected');
      expect(exact.detail(en), contains('stars is 10.0 % of'));
    }
    final least = read({'at_least': true});
    expect(least.canBeMoreThanSlight, isTrue);
    expect(least.headline(en), 'Miscollimation detected, slight or more');
    expect(least.detail(en), contains('stars is at least 10.0 % of'));
    final significant = read({'at_least': true, 'severity': 'significant', 'offset_percent': 17});
    expect(significant.canBeMoreThanSlight, isFalse, reason: 'there is no more than significant');
    expect(significant.headline(en), 'Significant miscollimation — collimate before continuing');
    expect(significant.detail(en), contains('at least 17.0 %'));
  });

  test('the verdict is in Brazilian Portuguese, clock hour and star count agreeing', () {
    final pt = lookupAppLocalizations(const Locale('pt', 'BR'));
    CollimationVerdict verdict(CollimationSeverity s, double degrees, int stars) =>
        CollimationVerdict(severity: s, offsetPercent: 18.04, directionDegrees: degrees, starsUsed: stars, atUtc: at);
    expect(verdict(CollimationSeverity.good, 0, 1).headline(pt), 'A colimação parece boa');
    expect(verdict(CollimationSeverity.slight, 0, 1).headline(pt), 'Leve descolimação detectada');
    expect(verdict(CollimationSeverity.significant, 0, 1).headline(pt), 'Descolimação significativa — colime antes de continuar');
    expect(
      verdict(CollimationSeverity.slight, 300, 1).detail(pt),
      'O meio escuro das estrelas fora de foco está deslocado 18,0 % da largura da estrela na direção da 1 hora na '
      'imagem (1 estrela).',
    );
    expect(
      verdict(CollimationSeverity.slight, 30, 9).detail(pt),
      allOf(contains('na direção das 4 horas'), endsWith('(9 estrelas).')),
    );
    expect(collimationHintFor(pt, 'rc', CollimationSeverity.slight), contains('o espelho secundário está inclinado'));
    expect(collimationHintFor(pt, 'newtonian', CollimationSeverity.slight), startsWith('Em um newtoniano'));
    expect(collimationHintFor(pt, 'refractor', CollimationSeverity.slight), startsWith('Um refrator'));
    expect(collimationHintFor(pt, 'other', CollimationSeverity.slight), 'Consulte o procedimento de colimação do seu telescópio.');
    expect(collimationHintFor(pt, 'rc', CollimationSeverity.good), 'Nada a fazer.');
  });

  test('the dial\'s soft scale keeps slight and significant offsets apart', () {
    final f5 = CollimationDialPainter.shiftFraction(5);
    final f10 = CollimationDialPainter.shiftFraction(10);
    final f15 = CollimationDialPainter.shiftFraction(15);
    final f30 = CollimationDialPainter.shiftFraction(30);
    expect(
      f5,
      inInclusiveRange(0.3, 0.4),
      reason: 'a slight shift is visibly off-centre',
    );
    expect(f10, greaterThan(f5));
    expect(
      f15,
      greaterThan(f10 + 0.1),
      reason: '10 % and 15 % do not draw in the same place',
    );
    expect(f30, greaterThan(f15));
    expect(f30, lessThan(1));
    expect(CollimationDialPainter.shiftFraction(0), 0);
  });
}
