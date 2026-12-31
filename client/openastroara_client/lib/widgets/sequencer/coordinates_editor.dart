/// The RA/Dec editor of the sequence field panel.
library;

import 'package:material_ui/material_ui.dart';

import '../../models/sequence/instruction_catalog.dart' show defaultCoordinates;
import '../../theme/ara_colors.dart';
import 'editor_fields.dart';

/// RA (H : M : S) / Dec (± D : M : S) editor over a nested `InputCoordinates`
/// object. Each change rebuilds the whole map (preserving `$type`) and writes it
/// back via [onChanged]. Components are range-clamped (RA h 0–23, d/m 0–59, Dec
/// deg 0–90, seconds capped at 59.999 — the 3-decimal display precision,
/// sub-arcsec); the int/double split matches the C# field types. ±90° forces the
/// Dec minutes/seconds to 0. Field [Key]s are scoped by [fieldKey] so two
/// coordinate editors on one panel (e.g. a slew and an altitude target) can't
/// collide.
class CoordinatesEditor extends StatelessWidget {
  const CoordinatesEditor({
    super.key,
    required this.fieldKey,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final String fieldKey;
  final Object? value;
  final ValueChanged<Map<String, dynamic>> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = value is Map ? value as Map : const {};
    final type = c[r'$type'] is String
        ? c[r'$type'] as String
        : defaultCoordinates[r'$type'];
    int ri(String k) => c[k] is num ? (c[k] as num).toInt() : 0;
    double rd(String k) => c[k] is num ? (c[k] as num).toDouble() : 0.0;
    // NINA's shape: DecDegrees carries the sign, NegativeDec marks -0°xx′ too.
    // Older client-written nodes carry an unsigned DecDegrees with the flag;
    // both read, and every write goes out signed.
    final neg = c['NegativeDec'] == true || ri('DecDegrees') < 0;
    final decDegMagnitude = ri('DecDegrees').abs();
    Map<String, dynamic> coord({
      int? raH,
      int? raM,
      double? raS,
      bool? negDec,
      int? decD,
      int? decM,
      double? decS,
    }) {
      var dd = decD ?? decDegMagnitude;
      var dm = decM ?? ri('DecMinutes');
      var ds = decS ?? rd('DecSeconds');
      final negative = negDec ?? neg;
      // ±90° is the declination pole — minutes/seconds must be 0 there
      // (90:30:00 is invalid). Enforce the cross-field boundary that the
      // per-component clamps can't.
      if (dd >= 90) {
        dd = 90;
        dm = 0;
        ds = 0.0;
      }
      return <String, dynamic>{
        r'$type': type,
        'RAHours': raH ?? ri('RAHours'),
        'RAMinutes': raM ?? ri('RAMinutes'),
        'RASeconds': raS ?? rd('RASeconds'),
        'NegativeDec': negative,
        'DecDegrees': negative ? -dd : dd,
        'DecMinutes': dm,
        'DecSeconds': ds,
      };
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _axisRow('RA', [
          NumField(
            key: Key('${fieldKey}_ra_h'),
            value: ri('RAHours'),
            isInt: true,
            min: 0,
            max: 23,
            enabled: enabled,
            onChanged: (v) => onChanged(coord(raH: v.toInt())),
          ),
          NumField(
            key: Key('${fieldKey}_ra_m'),
            value: ri('RAMinutes'),
            isInt: true,
            min: 0,
            max: 59,
            enabled: enabled,
            onChanged: (v) => onChanged(coord(raM: v.toInt())),
          ),
          NumField(
            key: Key('${fieldKey}_ra_s'),
            value: rd('RASeconds'),
            isInt: false,
            min: 0,
            max: 59.999,
            enabled: enabled,
            onChanged: (v) => onChanged(coord(raS: v.toDouble())),
          ),
        ]),
        const SizedBox(height: 6),
        _axisRow('Dec', [
          _SignToggle(
            negative: neg,
            onChanged: enabled ? (n) => onChanged(coord(negDec: n)) : null,
          ),
          NumField(
            key: Key('${fieldKey}_dec_d'),
            value: decDegMagnitude,
            isInt: true,
            min: 0,
            max: 90,
            enabled: enabled,
            onChanged: (v) => onChanged(coord(decD: v.toInt())),
          ),
          // At the ±90° pole, minutes/seconds must be 0 — disable them so the
          // constraint is visible (rather than silently snapping back on edit).
          NumField(
            key: Key('${fieldKey}_dec_m'),
            value: ri('DecMinutes'),
            isInt: true,
            min: 0,
            max: 59,
            enabled: enabled && decDegMagnitude < 90,
            onChanged: (v) => onChanged(coord(decM: v.toInt())),
          ),
          NumField(
            key: Key('${fieldKey}_dec_s'),
            value: rd('DecSeconds'),
            isInt: false,
            min: 0,
            max: 59.999,
            enabled: enabled && decDegMagnitude < 90,
            onChanged: (v) => onChanged(coord(decS: v.toDouble())),
          ),
        ]),
      ],
    );
  }

  static Widget _axisRow(String label, List<Widget> fields) => Row(
    children: [
      SizedBox(
        width: 32,
        child: Text(
          label,
          style: const TextStyle(color: AraColors.textSecondary, fontSize: 12),
        ),
      ),
      // Scroll the H/M/S group horizontally so the (wider) Dec row with its
      // sign toggle can't overflow a narrow side pane.
      Expanded(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < fields.length; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                SizedBox(width: 52, child: fields[i]),
              ],
            ],
          ),
        ),
      ),
    ],
  );
}

/// A compact `+ / −` toggle for the declination sign.
class _SignToggle extends StatelessWidget {
  const _SignToggle({required this.negative, required this.onChanged});
  final bool negative;
  // Nullable so a disabled coordinates editor can grey + block the toggle.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: onChanged == null ? null : () => onChanged!(!negative),
    style: OutlinedButton.styleFrom(
      padding: EdgeInsets.zero,
      // shrinkWrap drops the default ~48px of hidden touch padding that would
      // overlap the adjacent field; the explicit 36² minimum keeps it large
      // enough to tap reliably while staying inside its 44px row slot.
      minimumSize: const Size(36, 36),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      foregroundColor: AraColors.textPrimary,
    ),
    child: Text(negative ? '−' : '+', style: const TextStyle(fontSize: 16)),
  );
}
