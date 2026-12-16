import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';

void main() {
  testWidgets(
    'the app delegates give pt_BR Material, Cupertino and Widgets localizations',
    (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('pt', 'BR'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (c) {
              ctx = c;
              return const SizedBox();
            },
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(MaterialLocalizations.of(ctx).cancelButtonLabel, 'Cancelar');
      expect(CupertinoLocalizations.of(ctx).cutButtonLabel, isNot('Cut'));
      expect(WidgetsLocalizations.of(ctx).textDirection, TextDirection.ltr);
      expect(
        Localizations.of<WidgetsLocalizations>(
          ctx,
          WidgetsLocalizations,
        ).runtimeType.toString(),
        isNot('DefaultWidgetsLocalizations'),
      );
    },
  );
}
