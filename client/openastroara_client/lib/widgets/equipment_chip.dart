import 'package:material_ui/material_ui.dart';

import '../theme/ara_colors.dart';
import 'status_indicator.dart';

/// One chip in the §25.3 top equipment bar — icon + device name + colored
/// status dot. On a phone (shortest side below [kEquipmentChipCompactWidth],
/// either orientation) the name is dropped and lives on as the tooltip. Tap = open chooser; long-press = disconnect /
/// properties. Per-device wiring lands in Phase 12c (Imaging tab + chooser
/// flows); this widget is the visual primitive used everywhere.
const double kEquipmentChipCompactWidth = 600;

/// Every chip is this wide whatever its name, so the icons sit evenly spaced;
/// a longer name scales down to fit rather than widening it.
const double kEquipmentChipWidth = 76;
const double kEquipmentChipCompactChipWidth = 48;

/// Forces the chips below it to show their icons only (or names), overriding
/// the phone rule: the top bar sets it from the room it actually has, so an
/// iPad in portrait drops the names instead of pushing chips off screen.
class EquipmentChipCompact extends InheritedWidget {
  const EquipmentChipCompact({
    super.key,
    required this.compact,
    this.touch = false,
    required super.child,
  });

  final bool compact;

  /// #1777 — an upright phone's strip: each icon a 44 px square target with
  /// 4 px either side, so 8 px lie between neighbours.
  final bool touch;

  static bool? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<EquipmentChipCompact>()
      ?.compact;

  static bool touchOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<EquipmentChipCompact>()
          ?.touch ??
      false;

  @override
  bool updateShouldNotify(EquipmentChipCompact oldWidget) =>
      compact != oldWidget.compact || touch != oldWidget.touch;
}

/// Under it, chips for devices that aren't connected draw nothing: Simple
/// Mode's strip shows only the gear that's actually there.
class EquipmentChipHideDisconnected extends InheritedWidget {
  const EquipmentChipHideDisconnected({super.key, required super.child});

  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<
            EquipmentChipHideDisconnected
          >() !=
      null;

  @override
  bool updateShouldNotify(EquipmentChipHideDisconnected oldWidget) => false;
}

/// Under it a chip is a tile of the phone's Gear panel: the icon over the whole
/// name, the status dot in the corner (DESIGN.md "Simple Mode on a phone").
/// [width] is a tile's, its margin included.
class EquipmentChipTiles extends InheritedWidget {
  const EquipmentChipTiles({
    super.key,
    required this.width,
    required super.child,
  });

  final double width;

  static double? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<EquipmentChipTiles>()
      ?.width;

  @override
  bool updateShouldNotify(EquipmentChipTiles oldWidget) =>
      width != oldWidget.width;
}

class EquipmentChip extends StatelessWidget {
  final IconData icon;

  /// Drawn instead of [icon] for a device Material Icons has no glyph for.
  final Widget? glyph;
  final String label;

  /// The name on a tile ([EquipmentChipTiles]), which shows it; null: [label].
  final String? tileLabel;
  final StatusLevel status;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// [StatusLevel.waiting]: what for, in place of the name in the tooltip.
  final String? waiting;

  const EquipmentChip({
    super.key,
    required this.icon,
    this.glyph,
    required this.label,
    this.tileLabel,
    required this.status,
    this.onTap,
    this.onLongPress,
    this.waiting,
  });

  @override
  Widget build(BuildContext context) {
    if (status == StatusLevel.disconnected &&
        EquipmentChipHideDisconnected.of(context)) {
      return const SizedBox.shrink();
    }
    final tile = EquipmentChipTiles.maybeOf(context);
    if (tile != null) return _tile(context, tile);
    // shortestSide, not width: a phone in landscape is wide enough for the
    // desktop layout but not for eleven named chips plus the top-bar icons.
    final compact =
        EquipmentChipCompact.maybeOf(context) ??
        MediaQuery.sizeOf(context).shortestSide < kEquipmentChipCompactWidth;
    final touch = compact && EquipmentChipCompact.touchOf(context);
    final waiting = status == StatusLevel.waiting ? this.waiting : null;
    final chip = Semantics(
      label: waiting ?? '$label (${status.name})',
      // Either tap or long-press makes this chip interactive.
      button: onTap != null || onLongPress != null,
      child: Tooltip(
        message: waiting ?? label,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            padding: touch
                ? EdgeInsets.zero
                : const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            alignment: touch ? Alignment.center : null,
            height: touch ? 44 : null,
            width: touch
                ? 44
                : compact
                ? kEquipmentChipCompactChipWidth
                : kEquipmentChipWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    glyph ?? Icon(icon, size: 28, color: AraColors.textPrimary),
                    Positioned(
                      top: -2,
                      right: -2,
                      child: _StatusDot(status: status),
                    ),
                  ],
                ),
                if (!compact) ...[
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: AraColors.textSecondary,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return touch
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: chip,
          )
        : chip;
  }

  Widget _tile(BuildContext context, double width) {
    final name = tileLabel ?? label;
    final waiting = status == StatusLevel.waiting ? this.waiting : null;
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Semantics(
          label: waiting ?? '$name (${status.name})',
          button: onTap != null,
          excludeSemantics: true,
          onTap: onTap,
          child: Material(
            color: AraColors.bgInput,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 72),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 8,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 4,
                        children: [
                          glyph ??
                              Icon(
                                icon,
                                size: 28,
                                color: AraColors.textPrimary,
                              ),
                          Text(
                            name,
                            maxLines: 2,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: AraColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      top: 8,
                      right: 8,
                      child: _StatusDot(status: status),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The chip's status dot: steady, or blinking while the device is
/// [StatusLevel.active] (working in a good state).
class _StatusDot extends StatelessWidget {
  final StatusLevel status;
  const _StatusDot({required this.status});

  @override
  Widget build(BuildContext context) => StatusBlink(
    key: const ValueKey('equipment-chip-dot'),
    on: status == StatusLevel.active,
    child: StatusDot.of(status, outline: AraColors.bgPanel),
  );
}
