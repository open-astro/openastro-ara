import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/verify_position_result.dart';

final _en = lookupAppLocalizations(const Locale('en'));
final _pt = lookupAppLocalizations(const Locale('pt', 'BR'));

void main() {
  test('§57.4 parses the daemon result and prints the three positions with their offsets', () {
    final r = VerifyPositionResult.fromJson({
      'success': true,
      'solved_ra_hours': 9.93,
      'solved_dec_degrees': 69.07,
      'mount_ra_hours': 9.93,
      'mount_dec_degrees': 69.57,
      'intended_ra_hours': 9.93,
      'intended_dec_degrees': 69.07,
      'solved_to_mount_arcmin': 30.0,
      'solved_to_intended_arcmin': 0.4,
      'exposure_seconds': 2.0,
      'note': null,
      'mount_epoch': 'J2000',
    });
    expect(r.success, isTrue);
    expect(r.lines(_en), [
      'Image solved: RA 9.93h, Dec +69.07°',
      'Mount reports: RA 9.93h, Dec +69.57° (30.0′ off)',
      'Slew was aimed at: RA 9.93h, Dec +69.07° (24″ off)',
    ]);
    final jnow = VerifyPositionResult.fromJson({
      'success': true,
      'solved_ra_hours': 9.93,
      'solved_dec_degrees': 69.07,
      'mount_ra_hours': 9.93,
      'mount_dec_degrees': 69.4,
      'solved_to_mount_arcmin': 0.3,
      'exposure_seconds': 2.0,
      'mount_epoch': 'JNOW',
    });
    expect(
      jnow.lines(_en)[1],
      'Mount reports: RA 9.93h, Dec +69.40° (JNow) (18″ off)',
      reason: 'the frame is named when the raw figures are not in the solve\'s J2000',
    );
  });

  test('§57.4 a failed solve keeps the mount figures and the daemon note; degrees past 2°', () {
    final r = VerifyPositionResult.fromJson({
      'success': false,
      'mount_ra_hours': 1.0,
      'mount_dec_degrees': -5.5,
      'exposure_seconds': 2.0,
      'note': 'The solve failed (clouds…). The mount\'s own figures are shown.',
    });
    expect(r.lines(_en), [
      'Image did not solve.',
      'Mount reports: RA 1.00h, Dec -5.50°',
      'The solve failed (clouds…). The mount\'s own figures are shown.',
    ]);
    final far = VerifyPositionResult.fromJson({
      'success': true,
      'solved_ra_hours': 1,
      'solved_dec_degrees': 0,
      'mount_ra_hours': 1,
      'mount_dec_degrees': 3,
      'solved_to_mount_arcmin': 180.0,
      'exposure_seconds': 2,
    });
    expect(far.lines(_en)[1], 'Mount reports: RA 1.00h, Dec +3.00° (3.0° off)');
    expect(
      VerifyPositionResult.fromJson(const {}).lines(_en).first,
      'Image did not solve.',
    );
  });

  test('the position check reads in Brazilian Portuguese, figures included (#1751)', () {
    VerifyPositionResult result({bool success = true, double? toMount, double? toTarget, String? epoch, String? note}) =>
        VerifyPositionResult(
          success: success,
          solvedRaHours: 9.93,
          solvedDecDegrees: 69.07,
          mountRaHours: 9.93,
          mountDecDegrees: -5.5,
          intendedRaHours: 1,
          intendedDecDegrees: 3,
          solvedToMountArcmin: toMount,
          solvedToIntendedArcmin: toTarget,
          mountEpoch: epoch,
          note: note,
          exposureSeconds: 2,
        );
    expect(result(toMount: 30, toTarget: 0.4, epoch: 'JNOW').lines(_pt), [
      'Imagem resolvida: AR 9,93h, Dec +69,07°',
      'A montagem indica: AR 9,93h, Dec -5,50° (JNow) (diferença de 30,0′)',
      'O movimento ia para: AR 1,00h, Dec +3,00° (JNow) (diferença de 24″)',
    ]);
    expect(result(toMount: 180).lines(_pt)[1], 'A montagem indica: AR 9,93h, Dec -5,50° (diferença de 3,0°)');
    expect(result(success: false, toMount: 30, note: "The rig's own words.").lines(_pt), [
      'A imagem não foi resolvida.',
      'A montagem indica: AR 9,93h, Dec -5,50°',
      'O movimento ia para: AR 1,00h, Dec +3,00°',
      "The rig's own words.",
    ]);
    expect(VerifyPositionResult.fromJson(const {}).lines(_pt)[1], 'A montagem indica: posição desconhecida');
  });

  test('Portuguese from Portugal reads the position check in English, decimal point included (#1751)', () {
    final ptPt = lookupAppLocalizations(appLocaleFor(const [Locale('pt', 'PT')]));
    const r = VerifyPositionResult(
      success: true,
      solvedRaHours: 9.93,
      solvedDecDegrees: 69.07,
      mountRaHours: 9.93,
      mountDecDegrees: 69.57,
      solvedToMountArcmin: 30,
      exposureSeconds: 2,
    );
    expect(r.lines(ptPt), [
      'Image solved: RA 9.93h, Dec +69.07°',
      'Mount reports: RA 9.93h, Dec +69.57° (30.0′ off)',
    ]);
  });
}
