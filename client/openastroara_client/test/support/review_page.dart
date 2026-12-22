import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// What the wizard's review page says: section title -> row label -> value, as
/// the Text widgets on the screen read.
Map<String, Map<String, String>> readReview(WidgetTester tester) {
  final sections = find.byWidgetPredicate(
    (w) => '${w.runtimeType}' == '_ReviewSection',
  );
  final out = <String, Map<String, String>>{};
  for (final s in sections.evaluate()) {
    final inSection = find.byElementPredicate((e) => e == s);
    List<String> texts(Finder of) => [
      for (final t in tester.widgetList<Text>(
        find.descendant(of: of, matching: find.byType(Text)),
      ))
        t.data!,
    ];
    final rows = <String, String>{};
    for (final r in find
        .descendant(of: inSection, matching: find.byType(MergeSemantics))
        .evaluate()) {
      final [label, value] = texts(find.byElementPredicate((e) => e == r));
      rows[label] = value;
    }
    out[texts(inSection).first] = rows;
  }
  return out;
}
