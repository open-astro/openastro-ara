import '../l10n/l10n.dart';
import 'sky_tonight.dart' show NightDark;

/// Why a night at a known site has no dark with a start and an end, or null.
String? nightDarkWords(AppLocalizations l, NightDark dark) => switch (dark) {
  NightDark.never => l.nightNoFullDark,
  NightDark.always => l.nightAlwaysDark,
  NightDark.noSite || NightDark.some => null,
};
