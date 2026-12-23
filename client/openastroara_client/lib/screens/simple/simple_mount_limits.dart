import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/profile_management_state.dart';
import '../../state/settings/loaded_section.dart';
import '../../state/settings/safety_policies_state.dart';
import '../../state/settings/site_settings_state.dart';
import '../../state/simple_messages_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/friendly_error.dart';
import '../../widgets/settings/section_load_state.dart';
import 'phone_sheet.dart';
import 'simple_device_windows.dart'
    show
        SimpleChipsRow,
        kSimpleWindowControlWidth,
        simpleWindowRow,
        simpleWindowStepper;

/// Lowest altitude's range in Simple Mode (Advanced takes 0 to 90).
const int kSimpleLowestMax = 60;

/// Both meridian steppers end at 30 min, in 5 min steps.
const int kSimpleMeridianSpan = 30;

/// At the meridian starts at 5 min after it: a flip right on the meridian is
/// too early for a mount that only turns over once the target is past it
/// (#1589). A rig's smaller value still shows; Advanced takes 0.
const int kSimpleFlipAfterMin = 5;

/// One 5-unit step from [v] in direction [dir], onto the 5 grid (a value set
/// in Advanced Mode off the grid, like 23, steps to 25 or 20), kept in
/// [lo]..[hi].
int simpleLimitStep(num v, int dir, int lo, int hi) {
  final q = v / 5;
  final next = (dir > 0 ? q.floor() + 1 : q.ceil() - 1) * 5;
  return next.clamp(lo, hi);
}

/// #2044 — the Mount window's Limits group, under its rows and the pad:
/// Lowest altitude (the site's flat horizon; read-only with a measured one),
/// the meridian, and a sky arc drawn from the same values. With the flip Auto
/// the meridian is two rows: Stop before meridian (one of the rig's choices,
/// never off, #1589) and At the meridian (how long after it the flip runs).
/// With the flip Off it is one: Stop before meridian, Off or up to 30 min.
/// Each change saves at once with a sentence pill, applied to the rig's copy
/// of the section (ADR 0015); a failed save puts the rig's value back. The
/// highest altitude is the clearance limit, read-only in the rows above.
class SimpleMountLimits extends ConsumerStatefulWidget {
  const SimpleMountLimits({super.key});

  @override
  ConsumerState<SimpleMountLimits> createState() => _SimpleMountLimitsState();
}

class _SimpleMountLimitsState extends ConsumerState<SimpleMountLimits> {
  /// Saves [write] (a section's changeAndSave): applied to the rig's copy at
  /// once (loaded once more first when it isn't in) and saved whole; the
  /// section chains its saves, so a quick second tap cannot land first.
  /// Success: [pill]. Not loaded, refused, stale or failed: the rig's value
  /// shows again and the couldn't-save pill says why.
  Future<void> _save({
    required String pill,
    required Future<void> Function() write,
    String? couldnt,
  }) async {
    final notify = userNotifier(context, origin: SimpleStatusOrigin.mount);
    final l10n = context.l10n;
    try {
      await write();
      if (!mounted) return;
      notify(pill);
    } catch (e) {
      // Also when the window closed meanwhile: the rig kept its value.
      notify(
        couldnt ?? l10n.limitsCouldntSave,
        detail: e is SectionNotLoadedException || e is SectionConflictException
            ? e.toString()
            : failureReason(l10n, e),
        error: true,
      );
    }
  }

  void _setLowest(int deg) => unawaited(
    _save(
      pill: context.l10n.limitsPillLowest(deg),
      write: () => ref
          .read(siteSettingsProvider.notifier)
          .changeAndSave(
            (c) => c.copyWith(defaultHorizonAltitudeDeg: deg.toDouble()),
          ),
    ),
  );

  /// #1589 — with the flip Auto: when tracking stops and the wait starts.
  void _setPause(int min) {
    final l10n = context.l10n;
    unawaited(
      _save(
        pill: l10n.limitsPillBefore(min),
        couldnt: l10n.deviceCouldntSaveStopBeforeMeridian,
        write: () => ref
            .read(safetyPoliciesProvider.notifier)
            .changeAndSave((p) => p.copyWith(meridianPauseMin: min)),
      ),
    );
  }

  void _setFlipAfter(int min) {
    final l10n = context.l10n;
    unawaited(
      _save(
        pill: l10n.limitsPillAfter(min),
        write: () => ref
            .read(safetyPoliciesProvider.notifier)
            .changeAndSave((p) => withFlipAfterMeridianMin(p, min)),
      ),
    );
  }

  void _setStopBefore(int min) {
    final l10n = context.l10n;
    unawaited(
      _save(
        pill: min > 0 ? l10n.limitsPillStop(min) : l10n.limitsPillStopOff,
        write: () => ref
            .read(safetyPoliciesProvider.notifier)
            .changeAndSave((p) => p.copyWith(stopBeforeMeridianMin: min)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final siteSection = ref.watch(siteSettingsProvider);
    final site = siteSection.value;
    // Null until the profile's copy is in from the rig (ADR 0015). The
    // Meridian flip row above already says so for the safety section, with
    // Retry; its rows here wait for it.
    final safety = ref.watch(safetyPoliciesProvider).value;
    final low = site?.defaultHorizonAltitudeDeg.round() ?? 0;
    final measured = site?.useCustomHorizon ?? false;
    final sideways = PhoneLook.sidewaysOf(context);
    // Half a panel sideways: the numbers are short, the names need the room.
    final stepper = sideways ? 150.0 : kSimpleWindowControlWidth;
    final children = <Widget>[
      const Divider(height: AraSpace.s12, color: AraColors.border),
      PanelHead(
        PhoneLook.of(context)
            ? l10n.limitsTitle
            : l10n.limitsTitle.toUpperCase(),
      ),
    ];
    if (site == null) {
      children.add(
        SectionNotLoaded(
          section: siteSection,
          padding: EdgeInsets.zero,
          onRetry: () {
            final api = ref.read(profileApiProvider);
            if (api != null) {
              ref.read(siteSettingsProvider.notifier).load(api);
            }
          },
        ),
      );
    } else if (measured) {
      children
        ..add(
          simpleWindowRow(
            l10n.limitsLowestAltitude,
            Text(
              l10n.limitsMeasuredHorizon,
              key: const Key('simple-mount-lowest-measured'),
              style: kSimpleText.copyWith(color: AraColors.textSecondary),
            ),
            id: 'Lowest altitude',
          ),
        )
        ..add(Text(l10n.limitsMeasuredHorizonCaption, style: kSimpleCaption));
    } else {
      children.add(
        simpleWindowRow(
          l10n.limitsLowestAltitude,
          simpleWindowStepper(
            id: 'simple-mount-lowest',
            text: l10n.limitsDegrees(low),
            width: stepper,
            lessLabel: l10n.limitsLowestLower,
            moreLabel: l10n.limitsLowestRaise,
            onLess: low > 0
                ? () =>
                      _setLowest(simpleLimitStep(low, -1, 0, kSimpleLowestMax))
                : null,
            onMore: low < kSimpleLowestMax
                ? () => _setLowest(simpleLimitStep(low, 1, 0, kSimpleLowestMax))
                : null,
          ),
          id: 'Lowest altitude',
        ),
      );
    }
    if (safety == null) {
      // Nothing to show: the flip row above says Not loaded.
    } else if (safety.meridianFlipAuto) {
      final pause = safety.meridianPauseMin;
      final after = safety.minutesAfterMeridian;
      children
        ..add(
          // An older rig's off-list value shows picked.
          SimpleChipsRow<int>(
            label: l10n.deviceStopBeforeMeridian,
            keyPrefix: 'simple-mount-pause',
            options: [
              for (final m in meridianPauseOptions(pause))
                (m, l10n.deviceMinutesShort(m), '$m'),
            ],
            selected: pause,
            onPick: _setPause,
          ),
        )
        ..add(
          Text(
            l10n.deviceStopBeforeMeridianHint,
            key: const Key('simple-mount-pause-hint'),
            style: kSimpleCaption,
          ),
        )
        ..add(
          simpleWindowRow(
            l10n.limitsAtMeridian,
            simpleWindowStepper(
              id: 'simple-mount-meridian',
              width: stepper,
              text: after == 0
                  ? l10n.limitsOnMeridian
                  : l10n.limitsMinAfter(after),
              lessLabel: l10n.limitsAtMeridianEarlier,
              moreLabel: l10n.limitsAtMeridianLater,
              onLess: after > kSimpleFlipAfterMin
                  ? () => _setFlipAfter(
                      simpleLimitStep(
                        after,
                        -1,
                        kSimpleFlipAfterMin,
                        kSimpleMeridianSpan,
                      ),
                    )
                  : null,
              onMore: after < kSimpleMeridianSpan
                  ? () => _setFlipAfter(
                      simpleLimitStep(
                        after,
                        1,
                        kSimpleFlipAfterMin,
                        kSimpleMeridianSpan,
                      ),
                    )
                  : null,
            ),
            id: 'At the meridian',
          ),
        )
        ..add(
          Text(
            after == 0
                ? l10n.limitsCaptionOn
                : l10n.limitsCaptionAfter(after),
            style: kSimpleCaption,
          ),
        );
    } else {
      final m = safety.stopBeforeMeridianMin;
      children
        ..add(
          simpleWindowRow(
            l10n.limitsStopBefore,
            simpleWindowStepper(
              id: 'simple-mount-stop-before',
              width: stepper,
              text: m > 0 ? l10n.limitsMinutes(m) : l10n.deviceOff,
              lessLabel: l10n.limitsStopBeforeLower,
              moreLabel: l10n.limitsStopBeforeRaise,
              onLess: m > 0
                  ? () => _setStopBefore(
                      simpleLimitStep(m, -1, 0, kSimpleMeridianSpan),
                    )
                  : null,
              onMore: m < kSimpleMeridianSpan
                  ? () => _setStopBefore(
                      simpleLimitStep(m, 1, 0, kSimpleMeridianSpan),
                    )
                  : null,
            ),
            id: 'Stop before meridian',
          ),
        )
        ..add(
          Text(
            m > 0 ? l10n.limitsStopCaption(m) : l10n.limitsStopCaptionOff,
            style: kSimpleCaption,
          ),
        );
    }
    // A measured horizon depends on the azimuth, which one arc cannot draw.
    if (site != null && safety != null && !measured) {
      children.add(
        SimpleLimitsArc(
          lowestDeg: low,
          // Rounded down: never drawn higher than the rig stops (#1589).
          highestDeg: safety.clearanceLimitEnabled
              ? safety.clearanceMaxAltitudeDeg.floor()
              : null,
        ),
      );
    }
    if (sideways) {
      // In place under the line it opened from, which names it.
      return PhoneLines(
        key: const Key('simple-mount-limits'),
        line: true,
        children: _sideLimits(children.skip(2).toList()),
      );
    }
    return PanelLines(
      key: const Key('simple-mount-limits'),
      lines: children,
    );
  }
}

/// [lines] with a sentence under the line it is about.
List<Widget> _sideLimits(List<Widget> lines) {
  final out = <Widget>[];
  for (final line in lines) {
    if (line is Text && out.isNotEmpty) {
      out.last = PhoneLines(
        children: [
          out.last,
          PhoneCell(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: line,
          ),
        ],
      );
    } else {
      out.add(
        PhoneCell(
          padding: EdgeInsets.symmetric(
            horizontal: 14,
            vertical: line is SimpleChipsRow<int> ? 8 : 0,
          ),
          child: line,
        ),
      );
    }
  }
  return out;
}

/// The Limits line's value on a sideways phone: where the mount may point,
/// from the lowest altitude up to the clearance limit when that is on.
String simpleLimitsWord(
  WidgetRef ref,
  AppLocalizations l10n,
  SafetyPolicies safety,
) {
  final site = ref.watch(siteSettingsProvider).value;
  if (site == null) return '—';
  if (site.useCustomHorizon) return l10n.limitsMeasuredHorizon;
  final low = site.defaultHorizonAltitudeDeg.round();
  return safety.clearanceLimitEnabled
      // Rounded down: never above where the rig stops (#1589).
      ? l10n.limitsBetween(low, safety.clearanceMaxAltitudeDeg.floor())
      : l10n.limitsAndUp(low);
}

/// The sky from the horizon (left) to the zenith (top) as a quarter circle:
/// red under the lowest altitude and from the clearance limit up, green where
/// the mount may point.
class SimpleLimitsArc extends StatelessWidget {
  const SimpleLimitsArc({super.key, required this.lowestDeg, this.highestDeg});

  final int lowestDeg;

  /// The clearance limit (#1589); null while it is off.
  final int? highestDeg;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return LayoutBuilder(
      builder: (context, box) {
        // The mock's 360 × 150, narrower when the window is.
        final width = math.min(360.0, box.maxWidth);
        // The top pad keeps the 90° label inside at larger text.
        return Padding(
          padding: const EdgeInsets.only(top: AraSpace.s8),
          child: Center(
            child: Semantics(
              key: const Key('simple-mount-limits-arc'),
              image: true,
              label: switch (highestDeg) {
                null => l10n.limitsArcLabel(lowestDeg),
                final high => l10n.limitsArcLabelTo(lowestDeg, high),
              },
              child: ExcludeSemantics(
                child: CustomPaint(
                  size: Size(width, width * 150 / 360),
                  painter: _ArcPainter(
                    lowestDeg: lowestDeg,
                    highestDeg: highestDeg ?? 90,
                    tooLow: l10n.limitsArcTooLow,
                    ok: l10n.limitsArcOk,
                    horizon: l10n.limitsArcHorizon,
                    scaler: MediaQuery.textScalerOf(context),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ArcPainter extends CustomPainter {
  _ArcPainter({
    required this.lowestDeg,
    required this.highestDeg,
    required this.tooLow,
    required this.ok,
    required this.horizon,
    required this.scaler,
  });

  final int lowestDeg;
  final int highestDeg;
  final String tooLow;
  final String ok;
  final String horizon;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 360;
    final c = Offset(40 * s, 138 * s);
    final r = 118 * s;
    Offset at(double deg, double radius) {
      final a = deg * math.pi / 180;
      return c + Offset(radius * math.cos(a), -radius * math.sin(a));
    }

    final disk = Rect.fromCircle(center: c, radius: r);
    void wedge(double from, double to, Color color) => canvas.drawArc(
      disk,
      -from * math.pi / 180,
      -(to - from) * math.pi / 180,
      true,
      Paint()..color = color,
    );
    void label(
      String text,
      Offset p,
      double fontSize,
      Color color, {
      bool centre = false,
    }) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(fontSize: fontSize, color: color),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      tp.paint(canvas, p - Offset(centre ? tp.width / 2 : 0, tp.height / 2));
      tp.dispose();
    }

    final low = lowestDeg.clamp(0, 90).toDouble();
    final high = highestDeg.clamp(low, 90).toDouble();
    final refused = AraColors.accentError.withValues(alpha: 0.35);
    if (low > 0) wedge(0, low, refused);
    if (high > low) {
      wedge(low, high, AraColors.accentConnected.withValues(alpha: 0.28));
    }
    if (high < 90) wedge(high, 90, refused);
    final tick = Paint()
      ..color = AraColors.textDisabled
      ..strokeWidth = 1;
    for (final a in const [0.0, 30.0, 60.0, 90.0]) {
      canvas.drawLine(at(a, r), at(a, r + 4 * s), tick);
      label(
        '${a.round()}°',
        at(a, r + 14 * s),
        10,
        AraColors.textSecondary,
        centre: a == 90,
      );
    }
    if (low > 0) {
      label(
        tooLow,
        at(math.max(low / 2, 4), r * 0.62),
        11,
        AraColors.textPrimary,
      );
    }
    if (high > low) {
      label(ok, at((low + high) / 2, r * 0.62), 11, AraColors.textPrimary);
    }
    canvas.drawLine(c, c + Offset(r + 6 * s, 0), tick);
    label(horizon, c + Offset(r + 10 * s, 0), 10, AraColors.textSecondary);
  }

  @override
  bool shouldRepaint(_ArcPainter old) =>
      old.lowestDeg != lowestDeg ||
      old.highestDeg != highestDeg ||
      old.tooLow != tooLow ||
      old.ok != ok ||
      old.horizon != horizon ||
      old.scaler != scaler;
}
