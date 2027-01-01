import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/mount_status.dart';
import '../../state/equipment/live_reading.dart';
import '../../state/equipment/mount_state.dart';
import '../../state/settings/site_settings_state.dart';
import '../../theme/ara_colors.dart';

/// Item L — where the mount says it points, live from the rig: RA, Dec, Alt,
/// Az and pier side, the At Home and Tracking chips, and what Home looks like
/// at this site. One widget for the "Is the mount at Home?" question and the
/// Mount window's unverified-position row, in both looks. [compact] (a phone)
/// puts the numbers on two lines.
class MountPointingReadout extends ConsumerWidget {
  const MountPointingReadout({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final m = ref.watchReading(mountProvider).current;
    final latitude = ref.watch(siteSettingsProvider).value?.latitudeDeg;
    final side = switch (m?.sideOfPier) {
      'east' => l.homeAskEast,
      'west' => l.homeAskWest,
      _ => '—',
    };
    final ra = formatRaHours(m?.rightAscensionHours);
    final dec = formatDecDegrees(m?.declinationDegrees);
    final alt = formatDegreesMinutes(m?.altitudeDegrees);
    final az = formatDegreesMinutes(m?.azimuthDegrees);
    const quiet = TextStyle(fontSize: 12, color: AraColors.textSecondary);
    const value = TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      fontFeatures: [FontFeature.tabularFigures()],
      color: AraColors.textPrimary,
    );
    Widget tile(String label, String text, String id) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label.toUpperCase(), style: quiet),
        Text(text, key: Key('mount-readout-$id'), style: value),
      ],
    );
    return Container(
      key: const Key('mount-readout'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AraColors.bgPrimary,
        border: Border.all(color: AraColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 10,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Text(
                compact ? l.homeAskWhereShort : l.homeAskWhere,
                style: const TextStyle(
                  fontSize: 13,
                  color: AraColors.textSecondary,
                ),
              ),
              Text(l.homeAskLive, style: quiet),
            ],
          ),
          if (compact) ...[
            Text(
              '${l.homeAskRa} $ra · ${l.homeAskDec} $dec',
              key: const Key('mount-readout-line1'),
              style: value.copyWith(fontSize: 14),
            ),
            Text(
              '${l.homeAskAlt} $alt · ${l.homeAskAz} $az · $side',
              key: const Key('mount-readout-line2'),
              style: value.copyWith(fontSize: 14),
            ),
          ] else
            Wrap(
              spacing: 18,
              runSpacing: 8,
              children: [
                tile(l.homeAskRa, ra, 'ra'),
                tile(l.homeAskDec, dec, 'dec'),
                tile(l.homeAskAlt, alt, 'alt'),
                tile(l.homeAskAz, az, 'az'),
                tile(l.homeAskPierSide, side, 'side'),
              ],
            ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              _Chip(
                m?.atHome ?? false ? l.homeAskAtHome : l.homeAskNotAtHome,
                on: m?.atHome ?? false,
              ),
              _Chip(
                m?.tracking ?? false ? l.homeAskTracking : l.homeAskNotTracking,
                on: m?.tracking ?? false,
              ),
            ],
          ),
          Text(
            homeIsThePole(l, latitude),
            key: const Key('mount-readout-pole'),
            style: const TextStyle(
              fontSize: 13,
              color: AraColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// "Home is the pole: Dec +90°, Alt 40° (your latitude), counterweights
/// down." — Dec -90° in the south; without a site, no altitude.
String homeIsThePole(AppLocalizations l, double? latitudeDeg) {
  if (latitudeDeg == null || latitudeDeg == 0) {
    return l.homeAskPoleNoSite('±90°');
  }
  final south = latitudeDeg < 0;
  return l.homeAskPole(
    south ? '-90°' : '+90°',
    '${latitudeDeg.abs().round()}°',
  );
}

/// Degrees and arcminutes, "40° 02′"; a minus sign below zero; "—" for null.
String formatDegreesMinutes(double? degrees) {
  if (degrees == null) return '—';
  final minutes = (degrees.abs() * 60).round();
  final sign = degrees < 0 && minutes > 0 ? '-' : '';
  return '$sign${minutes ~/ 60}° ${(minutes % 60).toString().padLeft(2, '0')}′';
}

class _Chip extends StatelessWidget {
  const _Chip(this.text, {required this.on});

  final String text;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final color = on ? AraColors.accentConnected : AraColors.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        border: Border.all(color: color.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
