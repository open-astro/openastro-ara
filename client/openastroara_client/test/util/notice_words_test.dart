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
      title: 'Twilight flats canceled: another plan is running',
      message: 'You can start them from Calibration when the other plan is over.',
    ));
    expect(noticeWords(pt, notice('flats.sky_other_plan')), (
      title: 'Flats de crepúsculo cancelados: outro plano está em execução',
      message: 'Você pode começá-los em Calibração quando o outro plano terminar.',
    ));
  });

  test("a notice the app has no words for keeps the rig's own", () {
    for (final condition in [null, 'guider.link']) {
      expect(noticeWords(pt, notice(condition)), (title: "The rig's title", message: "The rig's words."));
    }
  });
}
