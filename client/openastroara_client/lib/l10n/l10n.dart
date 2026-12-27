import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart' show NumberFormat;

import 'app_localizations.dart';

export 'app_localizations.dart';
export '../util/typed_number.dart' show TypedNumbers;

/// The app's language on a device that prefers [preferred], in that order. Only
/// Brazilian Portuguese is translated: any other Portuguese is passed over, or
/// its English text would hold Portuguese dates and figures.
Locale appLocaleFor(List<Locale>? preferred, [Iterable<Locale> _ = const []]) =>
    basicLocaleListResolution(
      preferred?.where((l) => l.languageCode != 'pt' || l.countryCode == 'BR').toList(),
      AppLocalizations.supportedLocales.where((l) => l != const Locale('pt')),
    );

/// The app's strings outside a widget (a notifier's message): the language
/// picked in Settings, else the device's, else English.
AppLocalizations l10nFor(Locale? picked) {
  try {
    return lookupAppLocalizations(
      picked ?? appLocaleFor(WidgetsBinding.instance.platformDispatcher.locales),
    );
  } catch (_) {
    return lookupAppLocalizations(const Locale('en'));
  }
}

/// The app's strings in the device's language. Falls back to English where no
/// localizations are set up above [context] (widget tests' plain MaterialApp).
extension L10nContext on BuildContext {
  AppLocalizations get l10n =>
      AppLocalizations.of(this) ?? lookupAppLocalizations(const Locale('en'));
}

/// The point between two digits: no other point is a decimal sign.
final _decimalPoint = RegExp(r'(?<=\d)\.(?=\d)');

extension L10nNumbers on AppLocalizations {
  /// [value] with [digits] decimals and the language's decimal sign: "1.42", in Portuguese "1,42".
  String decimal(num value, int digits) => decimalSign(value.toStringAsFixed(digits));

  /// A number written with a point, or a line of them such as "1.5–2.5 s", with the language's decimal sign.
  String decimalSign(String number) =>
      number.replaceAll(_decimalPoint, NumberFormat.decimalPattern(localeName).symbols.DECIMAL_SEP);
}

extension L10nMoon on AppLocalizations {
  /// The words for a phase of `moonPhase`, such as 'waxing crescent'.
  String moonPhaseWords(String phaseName) {
    final [first, last] = phaseName.split(' ');
    return deviceMoonPhase('$first${last[0].toUpperCase()}${last.substring(1)}');
  }
}
