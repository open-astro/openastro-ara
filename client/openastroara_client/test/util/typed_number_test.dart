import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final pt = lookupAppLocalizations(const Locale('pt', 'BR'));

  test('a typed number reads by the rules, in both languages', () {
    for (final (text, english, portuguese) in <(String, num?, num?)>[
      // A point is the decimal point.
      ('3.76', 3.76, 3.76),
      ('1.000', 1, 1),
      ('30.', 30, 30),
      ('.5', 0.5, 0.5),
      ('1000', 1000, 1000),
      ('1e3', 1000, 1000),
      // A comma is the decimal sign too.
      ('3,76', 3.76, 3.76),
      ('0,63', 0.63, 0.63),
      ('0,500', 0.5, 0.5),
      ('1000,5', 1000.5, 1000.5),
      ('1,2345', 1.2345, 1.2345),
      ('12,50', 12.5, 12.5),
      ('30,', 30, 30),
      (',5', 0.5, 0.5),
      // In English a comma before groups of three digits is a thousands sign,
      // in a field that can hold thousands.
      ('1,000', 1000, 1),
      ('2,032', 2032, 2.032),
      ('12,500', 12500, 12.5),
      ('1,000,000', 1000000, null),
      ('1234,567', 1234.567, 1234.567),
      // Both: the last one is the decimal sign, the other marks thousands.
      ('1,234.5', 1234.5, 1234.5),
      ('1.234,5', 1234.5, 1234.5),
      ('1,234,567.8', 1234567.8, 1234567.8),
      ('1.234.567,8', 1234567.8, 1234567.8),
      ('12,34.5', null, null),
      ('1234,567.8', null, null),
      ('0,123.5', null, null),
      ('1,234.5,6', null, null),
      // Signs and spaces.
      ('-0,5', -0.5, -0.5),
      ('+3,5', 3.5, 3.5),
      ('-1,000', -1000, -1),
      ('-1.234,5', -1234.5, -1234.5),
      (' 3,76 ', 3.76, 3.76),
      ('3, 76', null, null),
      ('1 000', null, null),
      // No number: it never guesses.
      ('', null, null),
      (' ', null, null),
      (',', null, null),
      ('.', null, null),
      ('-', null, null),
      ('-,', null, null),
      ('1,2,3', null, null),
      ('1.2.3', null, null),
      ('1.000.000', null, null),
      ('1,,5', null, null),
      ('5-3', null, null),
      ('3,76 mm', null, null),
      ('1,5e3', null, null),
      ('abc', null, null),
      ('NaN', null, null),
      ('Infinity', null, null),
    ]) {
      expect(
        en.readNumber(text, thousands: true),
        english,
        reason: 'English "$text"',
      );
      expect(
        pt.readNumber(text, thousands: true),
        portuguese,
        reason: 'Portuguese "$text"',
      );
    }
  });

  test('a field that cannot hold a thousand has no thousands comma', () {
    for (final (text, value) in <(String, num?)>[
      ('17,312', 17.312),
      ('-48,137', -48.137),
      ('4,018', 4.018),
      ('1000', 1000),
      ('1,234.5', 1234.5),
      ('1,234,567', null),
    ]) {
      expect(en.readNumber(text), value, reason: '"$text"');
    }
  });

  test('a typed whole number never joins the digits around a sign', () {
    for (final (text, english, portuguese) in <(String, int?, int?)>[
      ('15', 15, 15),
      (' 15 ', 15, 15),
      ('-15', -15, -15),
      ('1,000', 1000, null),
      ('1,5', null, null),
      ('1.5', null, null),
      ('1,', null, null),
      ('1.000', null, null),
      ('1,000.0', null, null),
      ('', null, null),
    ]) {
      expect(en.readWhole(text), english, reason: 'English "$text"');
      expect(pt.readWhole(text), portuguese, reason: 'Portuguese "$text"');
    }
  });

  test('a typed list of numbers keeps its decimals apart from its commas', () {
    for (final (text, english, portuguese) in <(String, List<num>?, List<num>?)>[
      ('60, 120, 300', [60, 120, 300], [60, 120, 300]),
      ('0.5, 60', [0.5, 60], [0.5, 60]),
      ('0,5; 60', [0.5, 60], [0.5, 60]),
      ('1,5; 2,5;', [1.5, 2.5], [1.5, 2.5]),
      ('0,5, 60', [0, 5, 60], [0.5, 60]),
      ('60,300', [60, 300], [60.3]),
      ('60,120,300', [60, 120, 300], null),
      ('-10, -5,', [-10, -5], [-10, -5]),
      ('60 300', null, null),
      ('60, x', null, null),
      ('', [], []),
    ]) {
      expect(en.readNumbers(text), english, reason: 'English "$text"');
      expect(pt.readNumbers(text), portuguese, reason: 'Portuguese "$text"');
    }
    expect(en.readNumbers('1,200; 2,400', thousands: true), [1200, 2400]);
    expect(en.readNumbers('-10,125; -5'), [-10.125, -5]);
  });
}
