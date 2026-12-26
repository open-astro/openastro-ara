import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Every text under [scope] that holds a word, in the order the page builds it: a page checked against the whole
/// list has no line left in another language. A bare number or a dash is left out.
List<String> wordsIn(WidgetTester tester, Finder scope) => [
  for (final t in tester.widgetList<Text>(find.descendant(of: scope, matching: find.byType(Text))))
    if (t.data case final text? when text.contains(RegExp('[A-Za-z]'))) text,
];
