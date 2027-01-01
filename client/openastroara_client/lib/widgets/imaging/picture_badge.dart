import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../theme/ara_colors.dart';
import '../status_indicator.dart' show StatusBlink;

/// LIVE or LAST on a camera's picture. A live feed is the camera working:
/// blinking green (DESIGN.md status rule); an old picture is a steady grey.
class PictureBadge extends StatelessWidget {
  const PictureBadge({super.key, required this.live});

  final bool live;

  @override
  Widget build(BuildContext context) => StatusBlink(
    on: live,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: live ? AraColors.accentConnected : AraColors.textSecondary,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        live ? context.l10n.focusBadgeLive : context.l10n.focusBadgeLast,
        style: const TextStyle(
          // Pinned to black for legibility on the badge, independent of the
          // theme's default foreground.
          color: AraColors.imageBackdrop,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
    ),
  );
}
