import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/services/tonight_sky_api.dart';
import 'package:openastroara/state/stats/stats_targets_state.dart';
import 'package:openastroara/widgets/sky_atlas/target_why.dart';

import '../../support/screen_words.dart';

void main() {
  testWidgets('every figure of why a Target is suggested has a comma in Brazilian Portuguese (#1751)', (tester) async {
    const target = TonightSkyObject(
      id: 'M42',
      name: 'Orion Nebula',
      type: 'HII',
      magnitude: 5.8,
      raDeg: 83.8,
      decDeg: -5.4,
      altitudeDeg: 40,
      maxAltitudeDeg: 60,
      scoreReasons: ['4.5 h dark window (+19)', 'mag 5.8 (+6)'],
      adviceReason: 'Bortle 4.5 sky',
      integrationBudget: 'core ~2.8 h',
      optimalSubS: 150,
    );
    Future<List<String>> words(Locale locale) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [statsTargetsApiProvider.overrideWithValue(null)],
          child: MaterialApp(
            locale: locale,
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: TargetWhy(object: target, style: TextStyle())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return wordsIn(tester, find.byType(TargetWhy)).take(5).toList();
    }

    for (final (locale, sign) in const [(Locale('en'), '.'), (Locale('pt', 'BR'), ',')]) {
      final lines = await words(locale);
      for (final (i, figure) in ['4${sign}5 h', '5${sign}8', '4${sign}5', '2${sign}8 h', '2${sign}5 min'].indexed) {
        expect(lines[i], contains(figure));
      }
    }
  });
}
