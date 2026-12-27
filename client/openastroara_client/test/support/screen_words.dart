import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/widgets/help_icon.dart';

/// Every text under [scope] that holds a word, in the order the page builds it: a page checked against the whole
/// list has no line left in another language. A bare number or a dash is left out.
List<String> wordsIn(WidgetTester tester, Finder scope) => [
  for (final t in tester.widgetList<Text>(find.descendant(of: scope, matching: find.byType(Text))))
    if (t.data case final text? when text.contains(RegExp('[A-Za-z]'))) text,
];

/// Every line of letters or with a decimal point on the screen under [scope], what a field holds too, and every tip a
/// button there shows. The help behind an (i) is a text of its own and is left out.
Set<String> linesIn(Finder scope) => {
  for (final e in find.descendant(of: scope, matching: find.byWidgetPredicate((_) => true)).evaluate())
    if (e.findAncestorWidgetOfExactType<HelpIcon>() == null)
      ...switch (e.widget) {
        RichText(:final text) => text.toPlainText(includePlaceholders: false).split('\n'),
        EditableText(:final controller) => [controller.text],
        Tooltip(:final message?) => [message],
        _ => const <String>[],
      },
}.map((t) => t.replaceAll(RegExp('[\uE000-\uF8FF]'), '').trim()).where((t) => t.contains(RegExp(r'[A-Za-z]|\d\.\d'))).toSet();

final _figure = RegExp(r'^[-−+±\d.,:/ ·x×]*(°C|°/s|%|h|m|s|min|hPa|m/s|GB|MB|µm|μm|mm|px|″|′|°|[NSELOW]| |·|\d)+$');

/// What stayed English on a page: the lines it shows alike in [english] and in [portuguese], and the figures that
/// kept their decimal point. A line both languages share for a reason stands in [shared].
Set<String> leftEnglish(Set<String> english, Set<String> portuguese, {Set<String> shared = const {}}) => {
  ...english.intersection(portuguese).where((l) => !shared.contains(l) && !_figure.hasMatch(l)),
  ...portuguese.where((l) => !shared.contains(l) && l.contains(RegExp(r'\d\.\d'))),
};
