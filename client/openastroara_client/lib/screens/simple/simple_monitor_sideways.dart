import 'dart:math' as math;

import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../state/imaging/last_frame_state.dart' show framePreviewProvider;
import '../../state/simple_monitor_state.dart';
import '../../state/simple_run_state.dart' show simpleRunProvider;
import '../../state/sky_atlas/planetarium_selection_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import 'phone_banner.dart';
import 'phone_sheet.dart';
import 'sideways_rows.dart' show WholeWords;
import 'simple_device_windows.dart' show simpleClockTime;
import 'simple_monitor_screen.dart' show MonitorDestination, monitorNoDarkWords;
import 'simple_plan_panel.dart' show simpleRunDuration;
import 'simple_preview_panel.dart' show simpleCountdown;

/// Monitor on a phone held sideways, whole without scrolling: the newest frame
/// with its countdown, the target's progress and the night on the left; the
/// readings, the guiding trace and the weather on the right. Each part is the
/// short form of a tile: a tap enlarges that tile, a long press opens the
/// window it stands for, as on every other Monitor.
class MonitorSideways extends ConsumerWidget {
  const MonitorSideways({
    super.key,
    required this.s,
    required this.onBig,
    required this.onOpen,
    required this.conditionsTo,
    required this.altitude,
  });

  final MonitorSnapshot s;

  /// Enlarges the tile of this id.
  final ValueChanged<String> onBig;
  final ValueChanged<MonitorDestination> onOpen;

  /// The window that Conditions stand for.
  final MonitorDestination conditionsTo;

  /// The target's height over the night: in the trace's place on a rig that
  /// has no guider.
  final Widget altitude;

  static const double _gap = 10;

  /// How high the parts get beside each other, of the page's width: in a window
  /// nearly as high as wide the frame would be cut to a strip.
  static const double _highest = 0.8;

  @override
  Widget build(BuildContext context, WidgetRef ref) => LayoutBuilder(
    builder: (context, room) => Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight:
              room.maxWidth *
              _highest *
              MediaQuery.textScalerOf(context).scale(1).clamp(1, 2),
        ),
        child: _parts(context, ref),
      ),
    ),
  );

  Widget _parts(BuildContext context, WidgetRef ref) => PhoneLook(
    sideways: true,
    child: Row(
      key: const Key('simple-monitor-sideways'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: _gap,
      children: [
        Expanded(
          flex: 11,
          child: _Fit(
            least: 140,
            children: [_now(context, ref), _night(context)],
          ),
        ),
        Expanded(
          flex: 10,
          child: _Fit(
            fill: 1,
            least: 84,
            children: [
              _facts(context),
              s.guider == null
                  ? LayoutBuilder(
                      builder: (context, room) =>
                          SizedBox(height: room.minHeight, child: altitude),
                    )
                  : _trace(context),
              _sky(context),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _press(
    BuildContext context, {
    required String id,
    required String label,
    required String window,
    required VoidCallback onTap,
    required MonitorDestination to,
    bool enlarges = true,
    required Widget child,
  }) {
    final l10n = context.l10n;
    // As a tile: one button with its words, the window an action of its own,
    // so a screen reader reaches both (ADR 0009).
    return Semantics(
      container: true,
      button: true,
      excludeSemantics: true,
      label: label,
      onTap: onTap,
      onTapHint: enlarges ? l10n.monitorEnlarge : null,
      customSemanticsActions: {
        if (enlarges)
          CustomSemanticsAction(label: l10n.monitorOpenWindow(window)): () =>
              onOpen(to),
      },
      child: InkWell(
        key: Key('simple-monitor-$id'),
        onTap: onTap,
        onLongPress: () => onOpen(to),
        child: child,
      ),
    );
  }

  static Widget _card(Widget child) => Material(
    color: AraColors.bgPanel,
    borderRadius: BorderRadius.circular(AraRadius.pill),
    clipBehavior: Clip.antiAlias,
    child: child,
  );

  /// The run's newest frame, else the target's picture, with what the rig does
  /// over it, and how far the target is under it.
  Widget _now(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final n = s.now;
    final t = s.target;
    final idle = n.target == null;
    final name = t?.longName ?? n.target ?? t?.name;
    final frame = idle ? null : s.lastFrame.last?.id;
    final word = switch (n.word) {
      MonitorNowWord.exposing => l10n.deviceExposing,
      MonitorNowWord.working => l10n.monitorRunning,
      MonitorNowWord.flipping => l10n.monitorFlipping,
      MonitorNowWord.waitingForFlip => l10n.planWaitingForFlip,
      MonitorNowWord.paused => l10n.monitorPaused,
      MonitorNowWord.waitingForYou => l10n.monitorWaitingForYouWord,
      MonitorNowWord.waitingToStart => l10n.monitorWaiting,
      MonitorNowWord.idle || MonitorNowWord.lastKnown => l10n.monitorIdle,
    };
    final end = n.frameEndsAt ?? n.countdownTo;
    final left = end?.difference(s.asOf).inSeconds;
    final caption = n.frameEndsAt != null
        ? l10n.monitorLeftInFrame
        : n.word == MonitorNowWord.waitingForFlip
        ? l10n.monitorUntilFlip
        : l10n.monitorUntilStart;
    final line = idle
        ? l10n.monitorNoPlanReason
        : [
            if (s.frozen) l10n.monitorLastKnown,
            if (n.frame != null && n.frames != null)
              l10n.monitorFrameCount(n.frame!.clamp(0, n.frames!), n.frames!),
            if (n.filter?.trim().isNotEmpty ?? false) n.filter!,
            if (left != null)
              '${simpleCountdown(left)} $caption'
            else ...[
              word,
              if (n.instruction?.isNotEmpty ?? false) n.instruction!,
            ],
          ].join(' · ');
    final saved = n.filters.fold<int>(0, (a, f) => a + f.done);
    final share = (n.frames ?? 0) == 0
        ? null
        : (saved / n.frames!).clamp(0.0, 1.0);
    final progress = share == null
        ? null
        : l10n.monitorDoneToGo(
            '$saved',
            simpleRunDuration(n.targetSecondsLeft ?? 0),
          );
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    // Where the target is, for a survey picture of one without Album Art.
    final place = ref
        .watch(simpleRunProvider.select((r) => r.targets))
        .where((x) => x.placeKnown && !x.calibration)
        .where((x) => x.name == t?.longName || x.name == t?.name)
        .firstOrNull;
    return _card(
      _press(
        context,
        id: 'now',
        label: [
          l10n.monitorNow,
          name ?? l10n.monitorNothingRunning,
          line,
          ?progress,
        ].join(', '),
        window: l10n.previewPlan,
        onTap: () => onBig('now'),
        to: MonitorDestination.queue,
        child: LayoutBuilder(
          builder: (context, room) => PhoneFill(
            height: room.minHeight,
            least: 90,
            gap: 0,
            children: [
              PhoneBanner(
                id: 'simple-monitor-picture',
                radius: BorderRadius.zero,
                bytes: frame == null
                    ? null
                    : ref.watch(framePreviewProvider(frame)).value,
                survey: place != null,
                sel: idle || name == null
                    ? null
                    : PlanetariumSelection(
                        name: name,
                        kind: '',
                        raHours: (place?.raDeg ?? 0) / 15,
                        decDeg: place?.decDeg ?? 0,
                        raJ2000Hours: (place?.raDeg ?? 0) / 15,
                        decJ2000Deg: place?.decDeg ?? 0,
                        maxAltDeg: t?.maxAltitudeDeg ?? 0,
                        designations: [?n.target, ?t?.name],
                      ),
                empty: Icon(
                  idle ? Icons.nights_stay_outlined : Icons.auto_awesome,
                  size: 40,
                  color: AraColors.textTertiary,
                ),
                title: idle ? l10n.monitorNothingRunning : name,
                line: TextSpan(text: line),
              ),
              if (progress != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 7, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      Flex(
                        direction: large ? Axis.vertical : Axis.horizontal,
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: large
                            ? CrossAxisAlignment.start
                            : CrossAxisAlignment.center,
                        children: [
                          Text(
                            l10n.monitorThisTarget,
                            style: kSimpleUnit.copyWith(
                              color: AraColors.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (large)
                            Text(progress, style: kSimpleUnit)
                          else ...[
                            const SizedBox(width: AraSpace.s8),
                            Expanded(
                              child: Text(
                                progress,
                                textAlign: TextAlign.right,
                                style: kSimpleUnit,
                              ),
                            ),
                          ],
                        ],
                      ),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: share,
                          minHeight: 6,
                          color: AraColors.linkText,
                          backgroundColor: AraColors.border,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The night as one line with what happens on it.
  Widget _night(BuildContext context) {
    final l10n = context.l10n;
    final n = s.night;
    final next = [
      for (final b in n.blocks)
        if (b.start.isAfter(s.asOf)) b,
    ].firstOrNull;
    final from = n.blocks.isEmpty
        ? n.darkStart
        : n.blocks.map((b) => b.start).reduce((a, b) => a.isBefore(b) ? a : b);
    final to =
        n.parkAt ??
        (n.blocks.isEmpty
            ? n.darkEnd
            : n.blocks.map((b) => b.end).reduce((a, b) => a.isAfter(b) ? a : b));
    final known = from != null && to != null && to.isAfter(from);
    // The first ones keep their words where two would stand in each other.
    final marks = !known
        ? const <(DateTime, String)>[]
        : [
            if (!s.asOf.isBefore(from) && !s.asOf.isAfter(to))
              (s.asOf, l10n.monitorMarkNow),
            if (n.parkAt != null)
              (n.parkAt!, l10n.monitorMarkPark)
            else if (n.blocks.isEmpty)
              (to, l10n.monitorMarkDawn),
            if (n.blocks.isEmpty) (from, l10n.monitorMarkDark),
            if (next != null) (next.start, next.name),
            if (n.flipAt != null && n.flipAt!.isAfter(s.asOf))
              (n.flipAt!, l10n.monitorMarkFlip),
          ];
    final scaler = MediaQuery.textScalerOf(context);
    return _card(
      _press(
        context,
        id: 'night',
        label: [
          l10n.monitorTonight,
          if (!known) monitorNoDarkWords(l10n, n),
          for (final (at, what) in [...marks]..sort((a, b) => a.$1.compareTo(b.$1)))
            '${simpleClockTime(at)} $what',
        ].join(', '),
        window: l10n.previewPlan,
        onTap: () => onBig('night'),
        to: MonitorDestination.queue,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 38),
            child: known
                ? CustomPaint(
                    size: Size.fromHeight(14 + scaler.scale(12) * 2.5),
                    painter: _NightLine(
                      from: from,
                      to: to,
                      now: n.blocks.isEmpty ? null : s.asOf,
                      marks: marks,
                      scaler: scaler,
                      style: DefaultTextStyle.of(
                        context,
                      ).style.merge(kSimpleCaption).copyWith(height: 1.2),
                    ),
                  )
                : Align(
                    alignment: Alignment.centerLeft,
                    child: Text(monitorNoDarkWords(l10n, n), style: kSimpleUnit),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _facts(BuildContext context) {
    final l10n = context.l10n;
    final g = s.guider;
    final f = s.lastFrame;
    final rig = s.conditions?.rig;
    final grey = s.frozen ? AraColors.textSecondary : null;
    String n(double? v, int digits, String unit) =>
        v == null ? '—' : '${l10n.decimal(v, digits)}$unit';
    PhoneStat stat(
      String id,
      String big,
      String value,
      String label,
      MonitorDestination to, {
      bool drifts = false,
      bool amber = false,
    }) => PhoneStat(
      value,
      drifts ? '$label · ${l10n.monitorDrifting}' : label,
      key: Key('simple-monitor-fact-$id'),
      color: drifts || amber ? AraColors.accentWarning : grey,
      onTap: () => onBig(big),
      onLongPress: () => onOpen(to),
    );
    final flip = s.flip;
    final left = flip.at?.difference(s.asOf).inSeconds;
    String until(int left) {
      if (left < 3600) return simpleCountdown(left);
      final min = left ~/ 60;
      return '${min ~/ 60} h ${'${min % 60}'.padLeft(2, '0')}'; // l10n-ok
    }

    final (flips, flipWord) = switch (flip.state) {
      'due_at' || 'waiting_for_meridian' when left != null => (
        until(math.max(0, left)),
        l10n.monitorFactFlip,
      ),
      'waiting_for_exposure' ||
      'waiting_for_meridian' => (l10n.monitorFlipComingUp, l10n.monitorMarkFlip),
      'flipping' => (l10n.monitorFlipping, l10n.deviceMeridianFlip),
      'auto_flip_off' => ('—', l10n.monitorFlipOff),
      'none_tonight' => ('—', l10n.monitorFlipNone),
      _ => ('—', l10n.monitorFactFlip),
    };
    return _card(
      PhoneStats(
        stats: [
          if (g != null)
            stat(
              'guiding',
              'guide',
              n(g.rms, 2, '″'),
              switch (g.word) {
                MonitorGuiderWord.starLost => l10n.monitorStarLostWord,
                // Short here: the top line names the camera.
                MonitorGuiderWord.disconnected ||
                MonitorGuiderWord.cameraGone => l10n.monitorDisconnected,
                MonitorGuiderWord.lastKnown => l10n.monitorLastKnown,
                _ => l10n.monitorFactGuiding,
              },
              MonitorDestination.guider,
              amber: g.word == MonitorGuiderWord.starLost,
            ),
          stat(
            'hfr',
            'hfr',
            n(f.last?.hfr, 2, ''),
            l10n.monitorFactStarSize,
            MonitorDestination.frameInfo,
            drifts: f.hfrDeviation?.flagged ?? false,
          ),
          stat(
            'stars',
            'stars',
            n(f.last?.stars?.toDouble(), 0, ''),
            l10n.monitorFactStars,
            MonitorDestination.frameInfo,
            drifts: f.starsDeviation?.flagged ?? false,
          ),
          stat(
            'altitude',
            'alt',
            n(monitorAltitudeNow(s), 0, '°'),
            l10n.monitorFactAltitude,
            MonitorDestination.sky,
          ),
          if (rig?.sensorC != null)
            stat(
              'camera',
              'cond',
              n(rig!.sensorC, 1, ' °C'),
              rig.cameraLastKnown ? l10n.monitorLastKnown : l10n.monitorFactCamera,
              MonitorDestination.camera,
            ),
          stat('flip', 'flip', flips, flipWord, MonitorDestination.mount),
        ],
      ),
    );
  }

  Widget _trace(BuildContext context) {
    final l10n = context.l10n;
    final g = s.guider!;
    final word = switch (g.word) {
      MonitorGuiderWord.guiding => l10n.shellGuiding,
      MonitorGuiderWord.starLost => l10n.monitorStarLostWord,
      MonitorGuiderWord.disconnected => l10n.monitorDisconnected,
      MonitorGuiderWord.cameraGone => l10n.guiderStateCameraGone,
      MonitorGuiderWord.working => l10n.monitorRunning,
      MonitorGuiderWord.idle => l10n.monitorIdle,
      MonitorGuiderWord.lastKnown => l10n.monitorLastKnown,
    };
    final drawn = g.trace.length > 1;
    return _card(
      _press(
        context,
        id: 'guider',
        label: [
          l10n.deviceGuider,
          word,
          if (g.ra != null) 'RA ${l10n.decimal(g.ra!, 2)}″',
          if (g.dec != null) 'Dec ${l10n.decimal(g.dec!, 2)}″',
        ].join(', '),
        window: l10n.deviceGuider,
        onTap: () => onBig('guide'),
        to: MonitorDestination.guider,
        child: LayoutBuilder(
          builder: (context, room) => Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: PhoneFill(
              height: room.minHeight - 18,
              least: 40,
              gap: 4,
              children: [
                if (drawn)
                  CustomPaint(
                    key: const Key('simple-monitor-trace'),
                    painter: _Trace(g.trace),
                  )
                else
                  Center(
                    child: Text(
                      '${l10n.deviceGuider} · $word',
                      textAlign: TextAlign.center,
                      style: kSimpleUnit,
                    ),
                  ),
                if (drawn)
                  Row(
                    spacing: AraSpace.s8,
                    children: [
                      Expanded(
                        child: Text(
                          g.word == MonitorGuiderWord.guiding
                              ? l10n.monitorTraceKey
                              : word,
                          style: kSimpleCaption.copyWith(
                            color: switch (g.word) {
                              MonitorGuiderWord.starLost => AraColors.accentWarning,
                              MonitorGuiderWord.cameraGone => AraColors.errorText,
                              _ => null,
                            },
                          ),
                        ),
                      ),
                      Text('±2.5″', style: kSimpleCaption),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Safe or not, and the weather. Safety's half opens its window, as its strip
  /// does; the weather's enlarges Conditions.
  Widget _sky(BuildContext context) {
    final l10n = context.l10n;
    final safety = s.safety;
    final weather = s.conditions?.weather;
    if (safety == null && s.conditions == null) return const SizedBox.shrink();
    final cells = weather?.cells ?? const [];
    final over = cells.where((c) => c.overLimit != null).firstOrNull;
    double? cell(MonitorWeatherCell kind) =>
        cells.where((c) => c.cell == kind).firstOrNull?.value;
    final air = cell(MonitorWeatherCell.air);
    final damp = cell(MonitorWeatherCell.humidity);
    final conditions = [
      if (weather?.lastKnown ?? false) l10n.monitorLastKnown,
      if (over != null) l10n.monitorPastLimit,
      if (air != null) '${air.toStringAsFixed(0)} °C',
      if (damp != null) '${damp.toStringAsFixed(0)} %',
    ].join(' · ');
    final old = s.frozen || (safety?.lastKnown ?? false);
    final word = old
        ? l10n.monitorLastKnown
        : switch (safety?.safe) {
            true => l10n.deviceSafe,
            false => l10n.deviceUnsafe,
            null => l10n.monitorDisconnected,
          };
    final colour = old
        ? AraColors.textSecondary
        : switch (safety?.status) {
            MonitorStatus.normal || null => AraColors.accentConnected,
            MonitorStatus.fault => AraColors.errorText,
            MonitorStatus.warning => AraColors.accentWarning,
            _ => AraColors.textSecondary,
          };
    Widget half(Widget child) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 50),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: child,
      ),
    );
    return _card(
      LayoutBuilder(
        builder: (context, room) => Row(
        children: [
          if (safety != null)
            Expanded(
              child: _press(
                context,
                id: 'safety',
                label: '${l10n.shellSafetyMonitor}, $word',
                window: l10n.shellSafetyMonitor,
                onTap: () => onOpen(MonitorDestination.safety),
                to: MonitorDestination.safety,
                enlarges: false,
                child: half(
                  Row(
                    spacing: AraSpace.s12,
                    children: [
                      Icon(Icons.shield_outlined, size: 20, color: colour),
                      Expanded(
                        child: WholeWords(
                          child: Text(
                            word,
                            style: kPhoneText.copyWith(
                              color: colour == AraColors.accentConnected
                                  ? null
                                  : colour,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (s.conditions != null)
            ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: safety == null ? room.maxWidth : 0,
                maxWidth: safety == null ? room.maxWidth : room.maxWidth * 0.6,
              ),
              child: _press(
                context,
                id: 'conditions',
                label: [l10n.monitorConditions, conditions].join(', '),
                window: switch (conditionsTo) {
                  MonitorDestination.weather => l10n.shellWeather,
                  MonitorDestination.focuser => l10n.deviceFocuser,
                  _ => l10n.deviceCamera,
                },
                onTap: () => onBig('cond'),
                to: conditionsTo,
                child: half(
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: AraSpace.s8,
                    children: [
                      const Icon(
                        Icons.cloud_outlined,
                        size: 18,
                        color: AraColors.textSecondary,
                      ),
                      Flexible(
                        child: Text(
                          conditions.isEmpty
                              ? l10n.monitorConditions
                              : conditions,
                          textAlign: TextAlign.right,
                          style: kPhoneText.copyWith(
                            color: over == null || s.frozen
                                ? AraColors.textSecondary
                                : AraColors.accentWarning,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
        ),
      ),
    );
  }
}

/// How high the target stands now, off its curve from dark to dawn; null
/// without one, or in daylight. Pure, unit-tested.
double? monitorAltitudeNow(MonitorSnapshot s) {
  final curve = s.target?.curve ?? const <double>[];
  final start = s.night.darkStart, end = s.night.darkEnd;
  if (curve.length < 2 || start == null || end == null) return null;
  final span = end.difference(start).inSeconds;
  if (span <= 0) return null;
  final at = s.asOf.difference(start).inSeconds / span * (curve.length - 1);
  if (at < 0 || at > curve.length - 1) return null;
  final i = math.min(at.floor(), curve.length - 2);
  return curve[i] + (curve[i + 1] - curve[i]) * (at - i);
}

/// One of the page's columns: its [fill] child takes the height the others
/// leave; it scrolls only where they need more than there is.
class _Fit extends StatelessWidget {
  const _Fit({required this.children, required this.least, this.fill = 0});

  final List<Widget> children;
  final double least;
  final int fill;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) => SingleChildScrollView(
      child: PhoneFill(
        height: room.maxHeight,
        least: least,
        fill: fill,
        gap: MonitorSideways._gap,
        children: children,
      ),
    ),
  );
}

/// The night from [from] to [to]: behind [now] in blue, a tick at each mark
/// with its time over its name. A mark whose words would stand in an earlier
/// one's has its tick alone.
class _NightLine extends CustomPainter {
  _NightLine({
    required this.from,
    required this.to,
    required this.now,
    required this.marks,
    required this.scaler,
    required this.style,
  });

  final DateTime from, to;

  /// Null: no run, nothing is behind yet.
  final DateTime? now;
  final List<(DateTime, String)> marks;
  final TextScaler scaler;
  final TextStyle style;

  TextPainter _words(String text, TextStyle style, double width) => TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: width);

  @override
  void paint(Canvas canvas, Size size) {
    final total = to.difference(from).inSeconds;
    double x(DateTime t) =>
        (t.difference(from).inSeconds / total).clamp(0.0, 1.0) * size.width;
    RRect bar(double width) => RRect.fromLTRBR(
      0,
      4,
      width,
      10,
      const Radius.circular(3),
    );
    canvas.drawRRect(bar(size.width), Paint()..color = AraColors.border);
    if (now case final now?) {
      canvas.drawRRect(bar(x(now)), Paint()..color = AraColors.linkText);
    }
    final taken = <(double, double)>[];
    for (final (at, what) in marks) {
      final tick = x(at).clamp(1.0, size.width - 1);
      canvas.drawRect(
        Rect.fromCenter(center: Offset(tick, 7), width: 2, height: 14),
        Paint()..color = AraColors.textPrimary,
      );
      final time = _words(
        simpleClockTime(at),
        style.copyWith(
          color: AraColors.textPrimary,
          fontWeight: FontWeight.w700,
        ),
        size.width,
      );
      final name = _words(what, style, size.width / 2);
      final wide = math.max(time.width, name.width);
      final left = (tick - wide / 2)
          .clamp(0.0, math.max(0.0, size.width - wide))
          .toDouble();
      if (taken.any((t) => left < t.$2 + 6 && left + wide > t.$1 - 6)) continue;
      taken.add((left, left + wide));
      // At an edge the words keep to it, as the tick does.
      double inset(double w) => left == 0
          ? 0.0
          : left + wide >= size.width
          ? wide - w
          : (wide - w) / 2;
      time.paint(canvas, Offset(left + inset(time.width), 15));
      name.paint(
        canvas,
        Offset(left + inset(name.width), 15 + time.height),
      );
    }
  }

  @override
  bool shouldRepaint(_NightLine old) =>
      old.from != from ||
      old.to != to ||
      old.now != now ||
      old.scaler != scaler ||
      '${old.marks}' != '$marks';
}

/// The guiding errors on the same fixed scale as the enlarged tile's: RA in a
/// solid line, Dec in a dashed one, around a dashed zero.
class _Trace extends CustomPainter {
  _Trace(this.trace);

  final List<({double ra, double dec})> trace;

  /// The scale's half height (″).
  static const double scale = 2.5;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    Path line(double Function(({double ra, double dec})) of) {
      final path = Path();
      for (final (i, p) in trace.indexed) {
        final x = i / (trace.length - 1) * size.width;
        final y = mid - of(p).clamp(-scale, scale) / scale * mid;
        i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      return path;
    }

    void dashes(Path path, Paint paint, double on, double off) {
      for (final m in path.computeMetrics()) {
        for (var d = 0.0; d < m.length; d += on + off) {
          canvas.drawPath(m.extractPath(d, math.min(d + on, m.length)), paint);
        }
      }
    }

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = AraColors.border;
    dashes(
      Path()
        ..moveTo(0, mid)
        ..lineTo(size.width, mid),
      paint,
      4,
      4,
    );
    paint
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round
      ..color = AraColors.linkText;
    canvas.drawPath(line((p) => p.ra), paint);
    dashes(line((p) => p.dec), paint..color = AraColors.errorText, 6, 4);
  }

  @override
  bool shouldRepaint(_Trace old) => old.trace != trace;
}
