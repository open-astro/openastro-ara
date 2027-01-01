import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart' show DateUtils;

import '../l10n/l10n.dart';

/// "02:14", with the day in front when it is not today: a moment on the rig's
/// clock, in this device's time zone.
String rigTimeText(AppLocalizations l10n, DateTime at) {
  final local = at.toLocal();
  final time = DateUtils.isSameDay(local, DateTime.now())
      ? DateFormat.Hm(l10n.localeName)
      : DateFormat.MMMd(l10n.localeName).add_Hm();
  return time.format(local);
}
