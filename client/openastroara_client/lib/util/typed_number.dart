import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';

/// The one way to read a number that a person typed, and the characters a
/// number field takes. Files, logs, catalogs and the rig's answers are not
/// typed: there the point is the rule, and `double.parse` reads them.
///
/// A point is the decimal sign, and so is a comma: many phones have no other
/// key for it. Two readings are left: in a field that can hold thousands, a
/// comma in front of groups of three digits ("12,500") marks them while the app
/// is in English, and where both signs stand ("1,234.5", "1.234,5") the last
/// one is the decimal sign. Anything else is no number, never a guess.
extension TypedNumbers on AppLocalizations {
  bool get _english => localeName.split('_').first == 'en';

  /// "3,76" and "3.76" are 3.76; null when [text] is no number.
  ///
  /// Only a field that can hold a thousand of its unit, as a focal length in
  /// millimetres can, says so with [thousands]. Anywhere else a comma is a
  /// decimal sign in English too: a focuser step of 4,018 µm is 4.018.
  double? readNumber(String text, {bool thousands = false}) =>
      readTypedNumber(text, thousands: thousands && _english);

  /// "15" is 15; null for "1,5" too, so no sign ever joins the digits.
  int? readWhole(String text) {
    final t = text.trim();
    return int.tryParse(
      _english && _thousands.hasMatch(t) ? t.replaceAll(',', '') : t,
    );
  }

  /// A list as in "60, 120" or "0,5; 1,5", null when one of them is no number.
  /// A semicolon ends a number, and without one a comma does: in English any
  /// comma, elsewhere one with a space behind it ("0,5, 60" is 0.5 and 60).
  /// In a list of [whole] numbers any comma does, whatever the language.
  List<double>? readNumbers(
    String text, {
    bool whole = false,
    bool thousands = false,
  }) {
    final between = text.contains(';')
        ? ';'
        : _english || whole
        ? ','
        : RegExp(r',(?=\s|$)');
    final numbers = [
      for (final part in text.split(between))
        if (part.trim().isNotEmpty)
          readNumber(part, thousands: whole || thousands),
    ];
    return numbers.contains(null) ? null : numbers.nonNulls.toList();
  }
}

final _thousands = RegExp(r'^[+-]?(?!0,)\d{1,3}(?:,\d{3})+$');
final _decimalComma = RegExp(r'^[+-]?(?:\d+,\d*|,\d+)$');
final _commaThenPoint = RegExp(r'^[+-]?(?!0,)\d{1,3}(?:,\d{3})+\.\d*$');
final _pointThenComma = RegExp(r'^[+-]?(?!0\.)\d{1,3}(?:\.\d{3})+,\d*$');

/// [TypedNumbers.readNumber] where no language is at hand.
double? readTypedNumber(String text, {bool thousands = false}) {
  final t = text.trim();
  final String plain;
  if (!t.contains(',')) {
    plain = t;
  } else if (thousands && _thousands.hasMatch(t) || _commaThenPoint.hasMatch(t)) {
    plain = t.replaceAll(',', '');
  } else if (_decimalComma.hasMatch(t) || _pointThenComma.hasMatch(t)) {
    plain = t.replaceAll('.', '').replaceFirst(',', '.');
  } else {
    return null;
  }
  final v = double.tryParse(plain);
  return v != null && v.isFinite ? v : null;
}

/// What a number field lets through. The comma and the point stay in a field
/// for whole numbers too: dropped, "1,5" would turn into 15 without a word.
abstract final class NumberInput {
  static final unsignedDecimal = [NumberFormatter._(r'[0-9.,]')];
  static final signedDecimal = [NumberFormatter._(r'[0-9.,\-]')];
  static final unsignedInt = [NumberFormatter._(r'[0-9.,]', whole: true)];
  static final signedInt = [NumberFormatter._(r'[0-9.,\-]', whole: true)];

  /// A count of at most [max]: its digits and no more. A sign takes no place,
  /// or "1,000" would lose its last key in a field for four digits.
  static List<TextInputFormatter> count(int max) => [
    ...unsignedInt,
    TextInputFormatter.withFunction(
      (old, typed) =>
          RegExp(r'\d').allMatches(typed.text).length > '$max'.length
          ? old
          : typed,
    ),
  ];

  static List<NumberFormatter> of({
    required bool decimal,
    required bool signed,
  }) => decimal
      ? (signed ? signedDecimal : unsignedDecimal)
      : (signed ? signedInt : unsignedInt);
}

class NumberFormatter extends FilteringTextInputFormatter {
  NumberFormatter._(String allowed, {this.whole = false})
    : super.allow(RegExp(allowed));

  /// The field takes whole numbers only.
  final bool whole;

  bool reads(AppLocalizations l10n, String text) =>
      (whole ? l10n.readWhole(text) : l10n.readNumber(text)) != null;
}
