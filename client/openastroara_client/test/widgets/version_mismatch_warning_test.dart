import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/app_version.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/widgets/version_mismatch_warning.dart';

/// The words for [app] beside Ara Server [server], or null for none.
Future<String?> _says(
  WidgetTester tester,
  String app,
  String? server, {
  Locale locale = const Locale('en'),
  bool onlyOldApp = false,
}) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appVersionProvider.overrideWithValue(app)],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: VersionMismatchWarning(
            serverVersion: server,
            onlyOldApp: onlyOldApp,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  final words = find.descendant(
    of: find.byKey(const Key('version-mismatch-warning')),
    matching: find.byType(Text),
  );
  return words.evaluate().isEmpty ? null : tester.widget<Text>(words).data;
}

void main() {
  testWidgets('says which side is older, the app or the SBC, and what to update', (tester) async {
    for (final server in ['1.1.0', '2.0.0-beta.1']) {
      expect(
        await _says(tester, '1.0.3', server),
        'This app (1.0.3) is older than Ara on the SBC ($server). Update the app.',
      );
    }
    for (final app in ['1.1.0-beta.1', '2.0.0']) {
      expect(
        await _says(tester, app, '1.0.3'),
        'Ara on the SBC (1.0.3) is older than this app ($app). '
        'Update the SBC in Settings, under Software & updates.',
      );
    }
    expect(
      await _says(tester, '1.0.0', '1.2.0', locale: const Locale('pt', 'BR')),
      'Este app (1.0.0) é mais antigo que o Ara no SBC (1.2.0). Atualize o app.',
    );
    expect(await _says(tester, '1.0.0', '1.0.9'), isNull);
  });

  testWidgets('a test build gets no advice, and an odd number no sentence at all', (tester) async {
    for (final (app, server) in [('0.0.1', '1.0.0'), ('1.0.0', '0.0.1')]) {
      expect(
        await _says(tester, app, server),
        'Ara on the SBC ($server) and this app ($app) have different versions, and one of them is a test build.',
      );
    }
    for (final odd in ['0.9.0~~nightly20261225', '1.0.0.0', 'dev', '', null]) {
      expect(await _says(tester, '0.0.1', odd), isNull, reason: '$odd');
      expect(await _says(tester, '1.0.0', odd), isNull, reason: '$odd');
    }
    expect(await _says(tester, '0.9.0~~nightly20261225', '1.0.0'), isNull);
  });

  testWidgets('beside the button that updates the SBC, only an old app is named', (tester) async {
    expect(await _says(tester, '1.0.0', '1.1.0', onlyOldApp: true), contains('Update the app.'));
    expect(await _says(tester, '1.1.0', '1.0.0', onlyOldApp: true), isNull);
    expect(await _says(tester, '0.0.1', '1.0.0', onlyOldApp: true), isNull);
  });
}
