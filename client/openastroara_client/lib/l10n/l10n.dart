import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart' show NumberFormat;

import 'app_localizations.dart';

export 'app_localizations.dart';
export '../util/typed_number.dart' show TypedNumbers;

/// The app's strings in the device's language. Falls back to English where no
/// localizations are set up above [context] (widget tests' plain MaterialApp).
/// The app's strings outside a widget (a notifier's message): the language
/// picked in Settings, else the device's, else English.
AppLocalizations l10nFor(Locale? picked) {
  try {
    return lookupAppLocalizations(picked ?? WidgetsBinding.instance.platformDispatcher.locale);
  } catch (_) {
    return lookupAppLocalizations(const Locale('en'));
  }
}

extension L10nContext on BuildContext {
  AppLocalizations get l10n =>
      AppLocalizations.of(this) ?? lookupAppLocalizations(const Locale('en'));
}

extension L10nNumbers on AppLocalizations {
  /// [value] with [digits] decimals and the language's decimal sign: "1.42", in Portuguese "1,42".
  String decimal(num value, int digits) => decimalSign(value.toStringAsFixed(digits));

  /// A number written with a point, with the language's decimal sign.
  String decimalSign(String number) =>
      number.replaceFirst('.', NumberFormat.decimalPattern(localeName).symbols.DECIMAL_SEP);
}
