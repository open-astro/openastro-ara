import 'package:material_ui/material_ui.dart';

import 'l10n/app_localizations.dart';

/// The app's localization delegates. Use this, not
/// `AppLocalizations.localizationsDelegates`: Flutter 3.50's gen-l10n still
/// emits the deprecated flutter_localizations Material and Cupertino
/// delegates, whose types material_ui and cupertino_ui widgets do not look
/// up, so every Material widget would throw "No MaterialLocalizations found".
const List<LocalizationsDelegate<dynamic>> appLocalizationsDelegates =
    <LocalizationsDelegate<dynamic>>[
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ];
