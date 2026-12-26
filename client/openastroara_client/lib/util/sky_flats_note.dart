import '../l10n/l10n.dart';
import '../state/settings/safety_policies_state.dart';
import 'sky_tonight.dart' show CompassPoint;

/// That twilight sky flats move the telescope and where they point it (#1185),
/// said at every place that offers them. The rig's own settings give the place,
/// in whole degrees cut as the rig cuts them; until they are read ([policies]
/// null) it says the move alone, never a guessed place (ADR 0015).
String skyFlatsMove(AppLocalizations l, SafetyPolicies? policies) =>
    policies == null
    ? l.calibrationSkyMovesUnread
    : l.calibrationSkyMoves(
        policies.skyFlatTargetAltitude.toInt(),
        l.compassWord(CompassPoint.at(policies.skyFlatTargetAzimuth).name),
      );
