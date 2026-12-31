import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/guiding_assistant.dart';
import 'package:openastroara/widgets/guiding_assistant_tip_listener.dart';

void main() {
  test('the polar alignment tip gives what guiding measured, and what Polar Align said when that is far less (#2519)', () {
    String tip({double? error, bool atLeast = false, double? align, String language = 'en'}) => guidingAssistantTipText(
      lookupAppLocalizations(Locale(language)),
      GuidingAssistantTip.polarAlign,
      status: GuidingAssistantStatus.fromJson({
        'state': 'done',
        'polar_align_error_arcmin': ?error,
        'polar_align_error_is_lower_bound': atLeast,
      }),
      alignArcmin: align,
    );

    expect(tip(), startsWith('Polar alignment could be better'));
    expect(tip(error: 6.2), contains('a polar error of about 6.2′: run Polar Align'));
    expect(tip(error: 6.2, align: 5.8), contains('about 6.2′: run Polar Align'), reason: 'they agree');
    expect(tip(error: 18.6, atLeast: true, align: 4.5), contains('at least 18.6′, but Polar Align said 4.5′'));
  });
}
