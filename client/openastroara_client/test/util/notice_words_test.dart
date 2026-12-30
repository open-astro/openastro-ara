import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/services/notifications_api.dart';
import 'package:openastroara/util/notice_words.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final pt = lookupAppLocalizations(const Locale('pt', 'BR'));

  AraNotification notice(String? condition) => AraNotification(
    id: 'n',
    postedUtc: DateTime.utc(2026),
    severity: NotificationSeverity.warning,
    category: NotificationCategory.sequence,
    title: "The rig's title",
    message: "The rig's words.",
    read: false,
    dismissed: false,
    relatedEntityType: condition == null ? null : 'condition',
    relatedEntityId: condition,
  );

  test('sky flats that were not taken: the notice says why and what to do, in both languages', () {
    expect(noticeWords(en, notice('flats.sky_too_late')), (
      title: 'Too late for twilight flats this morning',
      message:
          'The sun is up, so Ara did not take them and the telescope did not move. You can start them from Calibration in the evening.',
    ));
    expect(noticeWords(pt, notice('flats.sky_too_late')), (
      title: 'Tarde demais para os flats de crepúsculo desta manhã',
      message:
          'O sol já nasceu: o Ara não fez os flats e o telescópio não se moveu. Você pode começá-los em Calibração ao anoitecer.',
    ));
    expect(noticeWords(en, notice('flats.sky_no_dawn')).title, 'No dawn for sky flats today');
    expect(noticeWords(pt, notice('flats.sky_no_dawn')).title, 'Hoje não há amanhecer para os flats de céu');
    expect(noticeWords(en, notice('flats.sky_other_plan')), (
      title: 'Flats canceled: another plan is running',
      message: 'You can start them from Calibration when the other plan is over.',
    ));
    expect(noticeWords(pt, notice('flats.sky_other_plan')), (
      title: 'Flats cancelados: outro plano está em execução',
      message: 'Você pode começá-los em Calibração quando o outro plano terminar.',
    ));
  });

  test('a guide exposure that the guider does not have: the notice says both exposures, in both languages', () {
    AraNotification replaced(Object? payload) => AraNotification.fromJson({
      'title': "The rig's title",
      'message': "The rig's words.",
      'related_entity_type': 'condition',
      'related_entity_id': 'guider.exposure_replaced',
      'payload': payload,
    });
    expect(noticeWords(en, replaced({'asked_ms': 250, 'used_ms': 200})), (
      title: 'Guide exposure changed',
      message: 'The guider has no 0.25 s guide exposure. Ara uses 0.2 s.',
    ));
    expect(noticeWords(pt, replaced({'asked_ms': 2750, 'used_ms': 3000}).copyWith(read: true)), (
      title: 'Exposição de guiagem alterada',
      message: 'O guia não tem exposição de guiagem de 2,75 s. O Ara usa 3 s.',
    ));
    expect(noticeWords(pt, replaced(null)).message, "The rig's words.", reason: 'no values, no sentence with them');
  });

  test('a stop before the meridian while the plan waits: the notice says to press Resume, in both languages', () {
    AraNotification stop({required bool taken}) => AraNotification.fromJson({
      'title': "The rig's title",
      'message': "The rig's words.",
      'related_entity_type': 'condition',
      'related_entity_id': 'mount.meridian_limit',
      'payload': {'plan_waits': true, 'tracking_stopped': taken},
    });
    expect(noticeWords(en, stop(taken: true)), (
      title: 'Tracking stopped before the meridian: the plan waits for you',
      message:
          "Tracking stopped before the meridian. The plan still waits for you. Press Resume to go on: Ara turns tracking on again, and a meridian flip that is due comes before the next frame. Ara didn't move the mount.",
    ));
    expect(noticeWords(pt, stop(taken: true)).title, 'Rastreamento parado antes do meridiano: o plano espera por você');
    expect(noticeWords(pt, stop(taken: true)).message, contains('Toque em Retomar para continuar'));
    expect(noticeWords(en, stop(taken: false)).title, 'The mount did NOT stop tracking before the meridian');
    expect(noticeWords(pt, stop(taken: false)), (
      title: 'A montagem NÃO parou de rastrear antes do meridiano',
      message:
          'A montagem não parou de rastrear antes do meridiano enquanto o plano espera por você. Pare-a manualmente. O Ara não moveu a montagem.',
    ));
  });

  test('a mount whose side nobody knows: the notice says to check it and press Resume, in both languages', () {
    AraNotification stop({required bool taken}) => AraNotification.fromJson({
      'title': "The rig's title",
      'message': "The rig's words.",
      'related_entity_type': 'condition',
      'related_entity_id': 'mount.meridian_limit',
      'payload': {'plan_waits': true, 'tracking_stopped': taken, 'side_unknown': true},
    });
    expect(noticeWords(en, stop(taken: true)), (
      title: "Check the mount: Ara can't tell if it made its meridian flip",
      message:
          "The target is past the meridian, and Ara can't tell if the mount made its flip. The plan is paused and tracking is stopped. Check that the mount can move freely, then press Resume: Ara turns tracking on again and flips the mount before the next frame. Ara didn't move the mount.",
    ));
    expect(noticeWords(pt, stop(taken: true)).title, 'Confira a montagem: o Ara não sabe se ela fez a virada de meridiano');
    expect(noticeWords(pt, stop(taken: true)).message, contains('toque em Retomar'));
    expect(noticeWords(en, stop(taken: false)).message, contains("the mount didn't stop tracking. Stop it by hand."));
    expect(noticeWords(pt, stop(taken: false)).title, startsWith('A montagem NÃO parou de rastrear'));
  });

  test("a notice the app has no words for keeps the rig's own", () {
    for (final condition in [null, 'guider.link', 'mount.meridian_limit']) {
      expect(noticeWords(pt, notice(condition)), (title: "The rig's title", message: "The rig's words."));
    }
  });
}
