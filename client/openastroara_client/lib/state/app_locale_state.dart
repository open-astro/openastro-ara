import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The languages to pick from, each in its own words. The first follows the
/// device and has no name here: it is said in the language that shows.
const appLanguages = <(String id, Locale? locale, String? name)>[
  ('system', null, null),
  ('en', Locale('en'), 'English'),
  ('pt', Locale('pt', 'BR'), 'Português Brasileiro'),
];

/// The language picked in Settings, in either look, or null for the device's
/// own.
// shortcut: held for the session only (a testing aid while pt-BR is drafted);
// persist it like the night-mode pref if it stays.
class AppLocaleController extends Notifier<Locale?> {
  @override
  Locale? build() => null;

  void set(Locale? locale) => state = locale;
}

final appLocaleProvider = NotifierProvider<AppLocaleController, Locale?>(
  AppLocaleController.new,
);
