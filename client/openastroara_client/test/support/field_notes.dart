import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The line under each text field on the screen: what is wrong with its text,
/// or else its note.
List<String> fieldNotes(WidgetTester tester) => [
  for (final field in tester.widgetList<TextField>(find.byType(TextField)))
    ?(field.decoration?.errorText ?? field.decoration?.helperText),
];

/// The [fieldNotes] that end in "…", because they have more lines than their
/// field shows.
List<String> cutNotes(WidgetTester tester) => [
  for (final note in fieldNotes(tester))
    if (tester
        .renderObjectList<RenderParagraph>(find.text(note))
        .any((text) => text.didExceedMaxLines))
      note,
];
