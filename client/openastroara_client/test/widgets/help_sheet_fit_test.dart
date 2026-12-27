// The help sheet and the tooltip of the info buttons fit every text on a phone
// (#1751): upright and on its side, up to text twice as large, in both languages.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/help/help_words.dart';
import 'package:openastroara/help/registry.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/theme/ara_theme.dart';
import 'package:openastroara/widgets/help_icon.dart';

/// The real letters: the test font is twice as wide.
Future<void> _loadFonts() async {
  final folder =
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  for (final (family, file) in [
    ('Roboto', 'Roboto-Regular.ttf'),
    ('Roboto', 'Roboto-Medium.ttf'),
    ('MaterialIcons', 'MaterialIcons-Regular.otf'),
  ]) {
    final bytes = File('$folder/$file').readAsBytes();
    await (FontLoader(
      family,
    )..addFont(bytes.then((b) => b.buffer.asByteData()))).load();
  }
}

void main() {
  setUpAll(_loadFonts);

  for (final locale in const [Locale('en'), Locale('pt', 'BR')]) {
    for (final (title, size) in const [
      ('upright', Size(360, 640)),
      ('on its side', Size(640, 360)),
    ]) {
      for (final text in const [1.0, 2.0]) {
        testWidgets(
          'every help text fits a phone $title, text ${text}x, $locale',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            tester.platformDispatcher.textScaleFactorTestValue = text;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            final entry = ValueNotifier(helpRegistry.values.first);
            addTearDown(entry.dispose);
            await tester.pumpWidget(
              ProviderScope(
                child: MaterialApp(
                  theme: araTheme,
                  locale: locale,
                  localizationsDelegates:
                      AppLocalizations.localizationsDelegates,
                  supportedLocales: AppLocalizations.supportedLocales,
                  home: Scaffold(
                    body: ValueListenableBuilder(
                      valueListenable: entry,
                      builder: (_, help, _) => Center(
                        child: HelpIcon(
                          helpKey: help.key,
                          device: help.driverNotes.keys.firstOrNull,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            final l10n = lookupAppLocalizations(locale);
            final screen = Offset.zero & size;
            final wrong = <String>[];
            void check(bool right, String what) {
              if (!right) wrong.add('${entry.value.key}: $what');
            }

            void inside(Finder f, String what) {
              final r = tester.getRect(f);
              check(screen.expandToInclude(r) == screen, '$what at $r');
            }

            final report = FlutterError.onError;
            FlutterError.onError = (d) =>
                wrong.add('${entry.value.key}: ${d.exception}');
            try {
              for (final help in helpRegistry.values) {
                entry.value = help;
                await tester.pump();
                final words = help.inLanguage(l10n);

                final tip = tester.state<TooltipState>(find.byType(Tooltip));
                tip.ensureTooltipVisible();
                await tester.pump(const Duration(milliseconds: 300));
                final whole = find.text(
                  '${words.title}: ${words.firstSentence}',
                );
                final fits = whole.evaluate().isNotEmpty;
                // Large text or a very long sentence has no room: the title alone.
                check(
                  fits || text > 1 || words.firstSentence.length > 300,
                  'the tooltip has no sentence',
                );
                inside(fits ? whole : find.text(words.title), 'the tooltip');
                Tooltip.dismissAllToolTips();
                await tester.pump(const Duration(milliseconds: 300));

                await tester.tap(find.byIcon(Icons.info_outline));
                await tester.pumpAndSettle();
                inside(find.text(words.title), 'the title');
                inside(find.byIcon(Icons.close), 'the close button');
                // Down to its end: the last line is above the edge.
                final last = help.relatedSettings.isEmpty
                    ? find.text(
                        words.noteFor(help.driverNotes.keys.firstOrNull) ??
                            words.body,
                      )
                    : find.text(help.relatedSettings.last);
                final list = tester.state<ScrollableState>(
                  find
                      .descendant(
                        of: find.byType(SingleChildScrollView),
                        matching: find.byType(Scrollable),
                      )
                      .last,
                );
                check(
                  list.position.viewportDimension > size.height / 4,
                  'only ${list.position.viewportDimension} to read in',
                );
                list.position.jumpTo(list.position.maxScrollExtent);
                await tester.pump();
                check(
                  tester.getRect(last).bottom <= size.height,
                  'the end is at ${tester.getRect(last)}',
                );
                await tester.tap(find.byIcon(Icons.close));
                await tester.pumpAndSettle();
                check(
                  find.byIcon(Icons.close).evaluate().isEmpty,
                  'stays open',
                );
              }
            } finally {
              FlutterError.onError = report;
            }
            expect(wrong, isEmpty, reason: wrong.join('\n'));
          },
        );
      }
    }
  }
}
