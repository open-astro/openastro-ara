import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart'
    show KeyDownEvent, KeyUpEvent, LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/mount_status.dart';
import '../../models/verify_position_result.dart';
import '../../services/center_api.dart';
import '../../services/mount_pose_reason.dart';
import '../../services/refusal.dart';
import '../../services/autofocus_api.dart' show AutofocusJob;
import '../../state/app_locale_state.dart';
import '../../state/equipment/mount_hold_state.dart';
import '../../state/equipment/mount_state.dart';
import '../../state/imaging/exposure_state.dart';
import '../../state/plate_solve/plate_solve_api_state.dart';
import '../../state/settings/settings_nav.dart';
import '../../state/simple_messages_state.dart';
import '../../state/simple_mode_state.dart' show simpleModeActiveProvider;
import '../../state/simple_run_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/apparent_place.dart';
import '../../util/friendly_error.dart';
import '../../util/slew_rates.dart';
import '../../widgets/equipment/mount_home_question.dart';
import '../../widgets/equipment/stops_mount.dart';
import '../../widgets/status_indicator.dart' show StatusBlink;
import 'phone_sheet.dart';
import 'sideways_rows.dart';
import 'simple_device_windows.dart' show SimpleWindowButton;
import 'simple_preview_panel.dart' show SimpleStopSquare, kSimpleStopSquare;
import 'simple_shell.dart' show SimpleSegments, simpleRailScale;

/// Simple Mode's Mount window controls for moving the mount by hand (#1649)
/// and checking where it points (#1650): the direction pad and the Pointing
/// row. The window (simple_device_windows.dart) lays them out.

/// One pad cell at 1x text, over Simple Mode's 44 pt touch minimum; it grows
/// with the text as the window does ([simpleRailScale]).
const double kSimplePadCell = 60;

/// The pad's speeds: Slow, Medium and Fast are 5 %, 25 % and 100 % of the
/// mount's top speed, each moved into the mount's rate bands (inside a band
/// as is, else to the nearest band edge, so a discrete-rate mount gets its own
/// steps), deduped, so a mount with fewer steps gets fewer names. (id, rate)
/// slowest first. Pure — unit-tested.
List<(String, double)> simplePadSpeeds(List<SlewRateBand> bands) {
  final usable = [
    for (final b in bands)
      if (b.max > 0) b,
  ];
  if (usable.isEmpty) return const [];
  final top = usable.map((b) => b.max).reduce(math.max);
  double fit(double want) {
    var best = 0.0, gap = double.infinity;
    for (final b in usable) {
      final r = want.clamp(b.min, b.max).toDouble();
      if ((r - want).abs() < gap) (best, gap) = (r, (r - want).abs());
    }
    return best;
  }

  final picks = <double>[];
  for (final want in [top * 0.05, top * 0.25, top]) {
    final r = fit(want);
    if (!picks.contains(r)) picks.add(r);
  }
  final ids = switch (picks.length) {
    1 => const ['fast'],
    2 => const ['slow', 'fast'],
    _ => const ['slow', 'medium', 'fast'],
  };
  return [for (var i = 0; i < picks.length; i++) (ids[i], picks[i])];
}

/// An offset as read in the window: arcseconds under 1′, arcminutes to one
/// place, degrees past a degree ("45″", "2.4′", "1.2°"). Pure — unit-tested.
String simpleSeparation(AppLocalizations l10n, double arcmin) {
  if (arcmin < 1) {
    final arcsec = (arcmin * 60).round();
    if (arcsec < 60) return '$arcsec″';
  }
  if (arcmin < 59.95) return '${l10n.decimal(arcmin, 1)}′';
  return '${l10n.decimal(arcmin / 60, 1)}°';
}

/// The queued Target the mount was sent to: the one within 1′ of [raDeg] /
/// [decDeg] (J2000), or null. Pure — unit-tested.
String? simplePointingTargetName(
  List<SimpleTarget> targets,
  double raDeg,
  double decDeg,
) {
  for (final t in targets) {
    if (_arcmin(t.raDeg, t.decDeg, raDeg, decDeg) <= 1) return t.name;
  }
  return null;
}

double _arcmin(double ra1, double dec1, double ra2, double dec2) {
  const r = math.pi / 180;
  final a = dec1 * r, b = dec2 * r;
  // Haversine: well behaved at the tiny separations compared here.
  final h =
      math.pow(math.sin((b - a) / 2), 2) +
      math.cos(a) * math.cos(b) * math.pow(math.sin((ra1 - ra2) * r / 2), 2);
  return 2 * math.asin(math.sqrt(h).clamp(0.0, 1.0)) / r * 60;
}

/// The direction pad: eight directions around a centre Stop, and the speed
/// segments above it (or the reason it is off in their place, so the pad's
/// bottom edge stays put). Hold a direction to move, let go to stop; while
/// held the move is renewed on a short lease, so a lost link stops the mount
/// on the rig. Leaving the app or closing the window stops it too. The arrow
/// keys drive N/S/E/W while the window has focus, Escape stops.
class SimpleMountPad extends ConsumerStatefulWidget {
  const SimpleMountPad({
    super.key,
    required this.speeds,
    required this.blocker,
    this.moving = false,
    this.canHome = false,
    this.onHome,
  });

  /// From [simplePadSpeeds]; never empty (the window says the mount can't
  /// be moved by hand instead).
  final List<(String, double)> speeds;

  /// From [watchMountHoldBlocker]: null, or why the directions are off.
  final String? blocker;

  /// The mount moves on its own (a Home, a GoTo, a park): the centre is Stop,
  /// the red square, which aborts every move.
  final bool moving;

  /// The mount can find home: the centre is Home while it is still. Without
  /// it the centre is always Stop.
  final bool canHome;

  /// Sends the mount home (the window asks first while a plan runs); null
  /// while it can't (parked).
  final VoidCallback? onHome;

  @override
  ConsumerState<SimpleMountPad> createState() => _SimpleMountPadState();
}

class _SimpleMountPadState extends ConsumerState<SimpleMountPad> {
  late String _speed = _defaultSpeed();
  late final MountHold _hold;

  late final _focus = FocusNode(
    debugLabel: 'simple-mount-pad',
    onKeyEvent: _key,
  );

  String _defaultSpeed() {
    final ids = [for (final (id, _) in widget.speeds) id];
    return ids.contains('medium') ? 'medium' : ids[(ids.length - 1) ~/ 2];
  }

  double get _rate => widget.speeds
      .firstWhere((s) => s.$1 == _speed, orElse: () => widget.speeds.first)
      .$2;

  @override
  void initState() {
    super.initState();
    _hold = MountHold(
      ref,
      onChanged: () {
        if (mounted) setState(() {});
      },
      onRefused: _refuse,
    );
  }

  @override
  void didUpdateWidget(SimpleMountPad old) {
    super.didUpdateWidget(old);
    if (!widget.speeds.any((s) => s.$1 == _speed)) _speed = _defaultSpeed();
    // Blocked while held (a plan started, the mount parked): stop at once.
    if (widget.blocker != null) _hold.release();
  }

  @override
  void dispose() {
    _hold.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _press(String dir) {
    if (widget.blocker != null) return;
    ref.read(simplePointingProvider.notifier).moved();
    _hold.press(dir, _rate);
  }

  void _refuse(Object e) {
    final l10n = context.l10n;
    userNotifier(context, origin: SimpleStatusOrigin.mount)(
      l10n.deviceCouldntMoveMount,
      detail: failureReason(l10n, e),
      error: true,
    );
  }

  /// The arrow keys or Escape were used since the last pointer down: the ring
  /// shows, so a keyboard user sees the pad has focus (WCAG 2.4.7) and a
  /// click never draws it (user, 2026-11-11: it read as a stray contour).
  bool _keyRing = false;

  void _showKeyRing() {
    if (!_keyRing && mounted) setState(() => _keyRing = true);
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    final keys = {
      LogicalKeyboardKey.arrowUp: 'n',
      LogicalKeyboardKey.arrowDown: 's',
      LogicalKeyboardKey.arrowLeft: 'w',
      LogicalKeyboardKey.arrowRight: 'e',
    };
    if (e.logicalKey == LogicalKeyboardKey.escape && e is KeyDownEvent) {
      _showKeyRing();
      _hold.stopAll();
      return KeyEventResult.handled;
    }
    // H is the centre's Home, so the keyboard reaches it too (WCAG 2.1.1).
    if (e.logicalKey == LogicalKeyboardKey.keyH) {
      if (e is KeyDownEvent && widget.canHome && !widget.moving) {
        _showKeyRing();
        widget.onHome?.call();
      }
      return KeyEventResult.handled;
    }
    final dir = keys[e.logicalKey];
    if (dir == null) return KeyEventResult.ignored;
    _showKeyRing();
    if (e is KeyDownEvent) {
      _press(dir);
    } else if (e is KeyUpEvent) {
      _hold.letGo(dir);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (PhoneLook.sidewaysOf(context)) {
      // Cells as wide as the card and as high as the panel leave room for.
      return LayoutBuilder(
        builder: (context, box) {
          const gaps = AraSpace.s8 * 4;
          final wide = (box.maxWidth - gaps) / 3;
          final high = (simpleSideRoom(context) - 45 - gaps) / 3;
          final most = 72 * simpleRailScale(context);
          return _pad(
            context,
            Size(wide.clamp(44, most), high.clamp(48, 64)),
            sideways: true,
          );
        },
      );
    }
    return _pad(
      context,
      Size.square(kSimplePadCell * simpleRailScale(context)),
    );
  }

  Widget _pad(BuildContext context, Size cellSize, {bool sideways = false}) {
    final l10n = context.l10n;
    final off = widget.blocker != null;
    final size = cellSize.shortestSide;
    Widget cell(String dir, String label, String semantics) => _PadCell(
      key: Key('simple-mount-pad-$dir'),
      size: cellSize,
      label: label,
      semantics: semantics,
      arrow: (_hold, dir),
      small: dir.length == 2,
      plain: sideways,
      onDown: off ? null : () => _press(dir),
    );
    final n = l10n.padNorth,
        s = l10n.padSouth,
        e = l10n.padEast,
        w = l10n.padWest;
    final rows = [
      [
        cell('nw', '$n$w', l10n.padMoveNorthWest),
        cell('n', n, l10n.padMoveNorth),
        cell('ne', '$n$e', l10n.padMoveNorthEast),
      ],
      [
        cell('w', w, l10n.padMoveWest),
        if (widget.canHome && !widget.moving)
          _PadCell(
            key: const Key('simple-mount-pad-home'),
            size: cellSize,
            plain: sideways,
            label: l10n.deviceHome,
            semantics: l10n.deviceHome,
            tooltip: l10n.deviceHome,
            // A slew: started on letting go, so a brush doesn't send the
            // mount home (Stop stays on touch).
            onRelease: true,
            glyph: Icon(
              sideways ? Icons.home_outlined : Icons.home_rounded,
              size: size * 0.45,
              color: AraColors.textPrimary,
            ),
            onDown: widget.onHome,
          )
        else
          StopsMount(child: _PadCell(
            key: const Key('simple-mount-pad-stop'),
            size: cellSize,
            plain: sideways,
            label: l10n.deviceStop,
            semantics: l10n.padStopMount,
            // The red square grows with the cell, as the house does.
            glyph: SizedBox.square(
              dimension: size * kSimpleStopSquare / kSimplePadCell,
              child: const FittedBox(child: SimpleStopSquare()),
            ),
            onDown: _hold.stopAll,
          )),
        cell('e', e, l10n.padMoveEast),
      ],
      [
        cell('sw', '$s$w', l10n.padMoveSouthWest),
        cell('s', s, l10n.padMoveSouth),
        cell('se', '$s$e', l10n.padMoveSouthEast),
      ],
    ];
    final width = cellSize.width * 3 + AraSpace.s8 * 2;
    // Over the pad: its speeds, or why it is off.
    final Widget top = off
        ? _why(sideways)
        : widget.speeds.length > 1
        ? SimpleSegments<String>(
            keyPrefix: 'simple-mount-speed',
            group: l10n.padSpeed,
            shrinkToFit: true,
            options: [
              for (final (id, _) in widget.speeds)
                (
                  id,
                  switch (id) {
                    'slow' => l10n.padSlow,
                    'medium' => l10n.padMedium,
                    _ => l10n.padFast,
                  },
                  id,
                ),
            ],
            selected: _speed,
            onPick: (id) => setState(() => _speed = id),
          )
        : const SizedBox(height: 44);
    final cells = [
      for (final row in rows)
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: row),
    ];
    return Focus(
      focusNode: _focus,
      onFocusChange: (has) {
        if (has) return;
        // The key held down is let go somewhere else: the pad never hears it.
        _hold.release();
        if (_keyRing) setState(() => _keyRing = false);
      },
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) {
          _focus.requestFocus();
          if (_keyRing) setState(() => _keyRing = false);
        },
        child: Container(
          key: _keyRing ? const Key('simple-mount-pad-focus') : null,
          width: sideways ? null : width,
          // The dials' ring (2 pt Info Blue), drawn over the pad so nothing moves.
          foregroundDecoration: _keyRing
              ? BoxDecoration(
                  border: Border.all(color: AraColors.accentInfo, width: 2),
                  borderRadius: BorderRadius.circular(AraRadius.simplePanel),
                )
              : null,
          child: sideways
              ? PhoneLines(
                  line: true,
                  children: [
                    top,
                    Padding(
                      padding: const EdgeInsets.all(AraSpace.s8),
                      child: Center(
                        heightFactor: 1,
                        child: SizedBox(
                          width: width,
                          child: Column(spacing: AraSpace.s8, children: cells),
                        ),
                      ),
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: AraSpace.s8,
                  children: [top, ...cells],
                ),
        ),
      ),
    );
  }

  Widget _why(bool sideways) => sideways
      // A line of the card, as long as it needs.
      ? ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Align(
            alignment: Alignment.centerLeft,
            heightFactor: 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Text(
                widget.blocker!,
                key: const Key('simple-mount-pad-why'),
                style: kPhoneText.copyWith(height: 1.15),
              ),
            ),
          ),
        )
      : SizedBox(
          height: 44,
          child: Center(
            child: Text(
              widget.blocker!,
              key: const Key('simple-mount-pad-why'),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: kSimpleCaption.copyWith(color: AraColors.textPrimary),
            ),
          ),
        );
}

class _PadCell extends StatelessWidget {
  const _PadCell({
    super.key,
    required this.label,
    required this.semantics,
    required this.onDown,
    required this.size,
    this.arrow,
    this.small = false,
    this.plain = false,
    this.glyph,
    this.tooltip,
    this.onRelease = false,
  });

  /// Named on hover and long press (Home's house).
  final String? tooltip;

  /// [onDown] runs on letting go instead, and not at all when the touch is
  /// cancelled (Home: a move must not start on a brush).
  final bool onRelease;

  final Size size;

  /// On a sideways phone's card: one letter size.
  final bool plain;
  final String label;

  /// Drawn instead of [label] (Home's house, Stop's red square); the label
  /// stays for screen readers.
  final Widget? glyph;
  final String semantics;
  final VoidCallback? onDown;

  /// The direction this cell holds; null for the centre.
  final (MountHold, String)? arrow;
  final bool small;

  bool get held => switch (arrow) {
    (final hold, final dir) => hold.held == dir,
    null => false,
  };

  @override
  Widget build(BuildContext context) {
    final cell = _cell();
    // The label already names it for screen readers: the tooltip is for eyes.
    return tooltip == null
        ? cell
        : Tooltip(message: tooltip!, excludeFromSemantics: true, child: cell);
  }

  Widget _cell() => Semantics(
    button: true,
    enabled: onDown != null,
    label: semantics,
    excludeSemantics: true,
    // A screen reader's double tap: a short nudge, then stop.
    onTap: onDown == null
        ? null
        : () {
            onDown!();
            if (arrow case (final hold, final dir)) {
              Future<void>.delayed(
                const Duration(milliseconds: 500),
                () => hold.letGo(dir),
              );
            }
          },
    child: Opacity(
      opacity: onDown == null ? 0.35 : 1,
      // A tap, for Home: it loses the touch to a slide off or a scroll, so a
      // swipe that starts on it sends nothing. A direction is held, and Stop
      // acts on touch.
      child: onRelease
          ? GestureDetector(onTap: onDown, child: _face())
          : switch (arrow) {
              (final hold, final dir) => MountArrow(
                hold: hold,
                direction: dir,
                onPress: onDown,
                child: _face(),
              ),
              null => Listener(
                onPointerDown: onDown == null ? null : (_) => onDown!(),
                child: _face(),
              ),
            },
    ),
  );

  Widget _face() => Container(
    width: size.width,
    height: size.height,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: held
          ? AraColors.selectionBg
          : AraColors.bgInput,
      borderRadius: BorderRadius.circular(AraRadius.simplePanel),
    ),
    child:
        glyph ??
        Text(
          label,
          style: kSimpleText.copyWith(
            fontSize: plain
                ? kPhoneText.fontSize
                : small
                ? AraFontSize.simpleUnit
                : AraFontSize.simplePadLetter,
            fontWeight: FontWeight.w600,
            color: held
                ? AraColors.selectionFg
                : AraColors.textPrimary,
          ),
        ),
  );
}

enum SimplePointingPhase { idle, solving, result, centring, error }

/// What the Pointing row shows: the last check's answer, a failure with the
/// settings panel that fixes it, or the routine under way.
class SimplePointing {
  const SimplePointing({
    this.phase = SimplePointingPhase.idle,
    this.result,
    this.error,
    this.fix,
    this.synced = false,
  });

  final SimplePointingPhase phase;

  /// The last check, kept under a centring so its figures stay.
  final VerifyPositionResult? result;
  final String? error;

  /// (settings panel id, button label) for [error].
  final (String, String)? fix;

  /// Sync went through, until the next check.
  final bool synced;

  bool get working =>
      phase == SimplePointingPhase.solving ||
      phase == SimplePointingPhase.centring;
}

/// The Mount window's Check / Centre / Sync, kept while the window is open
/// (it clears when the window closes; a check under way carries on).
class SimplePointingNotifier extends Notifier<SimplePointing> {
  Timer? _poll;
  String? _job;

  /// The mount moved while the frame was taken: its answer is already old.
  bool _movedDuringCheck = false;

  @override
  SimplePointing build() {
    ref.onDispose(() => _poll?.cancel());
    // A slew from anywhere (a GoTo, a park, a pad nudge the mount reports)
    // makes the answer old.
    ref.listen(mountProvider.select((s) => s.value?.isBusy ?? false), (
      _,
      busy,
    ) {
      if (busy) moved();
    });
    // A check or centring that ends badly with no window open to show it says
    // so in a message pill, as any failed routine does (DESIGN.md pill rule).
    // The full UI has no pills: its MountPointingListener says it.
    listenSelf((prev, next) {
      if (prev == null || !ref.read(simpleModeActiveProvider)) return;
      final failed = failedUnseen(prev, next);
      if (failed == null) return;
      ref
          .read(simpleMessagesProvider.notifier)
          .show(
            // Amber: the rig works, the frame didn't solve.
            next.phase == SimplePointingPhase.error
                ? SimpleMessageKind.error
                : SimpleMessageKind.refused,
            failed.$1,
            detail: failed.$2,
            origin: SimpleStatusOrigin.mount,
          );
    });
    return const SimplePointing();
  }

  /// What a check or centring that ended badly says, as (title, detail), when
  /// no window is open to show it; null for any other change.
  (String, String?)? failedUnseen(SimplePointing was, SimplePointing now) {
    if (_windows > 0 || !was.working) return null;
    final title = was.phase == SimplePointingPhase.centring
        ? _l10n.pointingCouldntCentre
        : _l10n.pointingCouldntSolve;
    return switch (now.phase) {
      // A job without a reason says the title; once is enough.
      SimplePointingPhase.error => (title, now.error == title ? null : now.error),
      SimplePointingPhase.result when now.result?.success == false => (
        title,
        now.result?.note,
      ),
      _ => null,
    };
  }

  /// Mount windows open now: with none, a failure goes to a message pill.
  int _windows = 0;

  void opened() => _windows++;

  /// The Mount window closed: its answer goes with it (a check or centring
  /// under way carries on, and its pill with it).
  void closed() {
    if (_windows > 0) _windows--;
    // The other look's mount page may show the same answer over this window.
    if (_windows == 0 && ref.mounted && !state.working) {
      state = const SimplePointing();
    }
  }

  /// The mount moved since the check: drop the answer, so Sync can never
  /// write an old solve into the mount's model. A centring moves the mount
  /// itself and keeps going.
  void moved() {
    if (state.phase == SimplePointingPhase.solving) {
      _movedDuringCheck = true;
    } else if (!state.working && state.phase != SimplePointingPhase.idle) {
      state = const SimplePointing();
    }
  }

  AppLocalizations get _l10n => l10nFor(ref.read(appLocaleProvider));

  /// One quick frame at [exposureSeconds], solved on the rig.
  Future<void> check({double? exposureSeconds}) async {
    final api = ref.read(plateSolveApiProvider);
    if (api == null || state.working) return;
    final l10n = _l10n;
    state = SimplePointing(
      phase: SimplePointingPhase.solving,
      result: state.result,
    );
    _movedDuringCheck = false;
    try {
      final r = await api.verifyPosition(exposureSeconds: exposureSeconds);
      if (!ref.mounted) return;
      state = _movedDuringCheck
          ? const SimplePointing()
          : SimplePointing(phase: SimplePointingPhase.result, result: r);
    } on Refusal catch (e) {
      if (!ref.mounted) return;
      // The cause says what fixes it (ADR 0022): a missing camera is fixed in
      // Camera settings, unset optics in Optics, an unset solver in Plate
      // solving; a busy camera is waited out and a stuck gate or a missing
      // disk is not a setting. A cause this app does not know offers no fix.
      state = SimplePointing(
        phase: SimplePointingPhase.error,
        error: e.cause == RefusalCause.cameraBusy
            ? l10n.pointingCameraBusy
            : failureReason(l10n, e),
        fix: switch (e.cause) {
          RefusalCause.noCamera => ('eq.camera', l10n.pointingOpenCamera),
          RefusalCause.opticsNotSet => ('img.optics', l10n.pointingOpenOptics),
          RefusalCause.solverNotSet => (
            'img.platesolve',
            l10n.pointingOpenPlateSolving,
          ),
          _ => null,
        },
      );
    } catch (e) {
      if (!ref.mounted) return;
      state = SimplePointing(
        phase: SimplePointingPhase.error,
        error: failureReason(l10n, e),
      );
    }
  }

  /// Slews and centres on [raDeg] / [decDeg] (J2000) by repeated solves, then
  /// checks again. [askHome] asks "Is the mount at Home?" when the rig refuses
  /// because the mount's position is unverified; after a yes it goes again.
  Future<void> centre(
    double raDeg,
    double decDeg, {
    MountHomeAsk? askHome,
  }) async {
    final api = ref.read(centerApiProvider);
    if (api == null || state.working) return;
    final l10n = _l10n;
    state = SimplePointing(
      phase: SimplePointingPhase.centring,
      result: state.result,
    );
    try {
      final job = await api.start(raDeg / 15, decDeg);
      if (!ref.mounted) return;
      _job = job.jobId;
      _poll = Timer.periodic(const Duration(seconds: 1), (_) => _follow(api));
    } catch (e) {
      if (!ref.mounted) return;
      if (askHome != null && Refusal.mountPoseOf(e) != null) {
        final before = state.result;
        state = SimplePointing(result: before);
        if (await askHome(e)) {
          if (ref.mounted) await centre(raDeg, decDeg);
          return;
        }
        if (!ref.mounted) return;
      }
      state = SimplePointing(
        phase: SimplePointingPhase.error,
        error: '${l10n.pointingCouldntCentre}: ${failureReason(l10n, e)}',
      );
    }
  }

  Future<void> _follow(CenterClient api) async {
    final id = _job;
    if (id == null) return;
    AutofocusJob? job;
    try {
      job = await api.job(id);
    } catch (_) {
      return; // a missed poll; the next one asks again
    }
    if (!ref.mounted || job == null || !job.isTerminal || _job != id) return;
    _poll?.cancel();
    _job = null;
    switch (job.state) {
      case 'complete':
        state = SimplePointing(
          phase: SimplePointingPhase.result,
          result: state.result,
        );
        await check();
      case 'cancelled':
        state = SimplePointing(
          phase: SimplePointingPhase.result,
          result: state.result,
        );
      default:
        state = SimplePointing(
          phase: SimplePointingPhase.error,
          error: job.errorMessage ?? _l10n.pointingCouldntCentre,
        );
    }
  }

  Future<void> cancelCentre() async {
    final id = _job;
    final api = ref.read(centerApiProvider);
    if (id == null || api == null) return;
    try {
      await api.cancel(id);
    } catch (_) {
      // The next poll reads whatever the job did.
    }
  }

  /// Writes the solve into the mount's model; true when the mount took it.
  Future<bool> sync() async {
    final r = state.result;
    final ra = r?.solvedRaHours, dec = r?.solvedDecDegrees;
    if (r == null || ra == null || dec == null) return false;
    // The solve is J2000; a sync is written in the mount's own frame.
    final at = r.mountEpoch == 'JNOW'
        ? j2000ToApparent(ra * 15, dec, atUtc: clock.now().toUtc())
        : (raDeg: ra * 15, decDeg: dec);
    final ok = await ref
        .read(mountProvider.notifier)
        .slewTo(at.raDeg / 15 % 24, at.decDeg, sync: true);
    if (ok && ref.mounted) {
      state = SimplePointing(phase: state.phase, result: r, synced: true);
    }
    return ok;
  }
}

// Kept while the app runs (the status pill watches it); the window clears it
// when it closes.
final simplePointingProvider =
    NotifierProvider<SimplePointingNotifier, SimplePointing>(
      SimplePointingNotifier.new,
    );

/// The intended position of a check in J2000 (the centring routine's frame).
({double raDeg, double decDeg})? simpleIntendedJ2000(VerifyPositionResult r) {
  final ra = r.intendedRaHours, dec = r.intendedDecDegrees;
  if (ra == null || dec == null) return null;
  return r.mountEpoch == 'JNOW'
      ? apparentToJ2000(ra * 15, dec, atUtc: clock.now().toUtc())
      : (raDeg: ra * 15, decDeg: dec);
}

/// The Pointing row: the mount's RA/Dec (the solved one after a check) with
/// Check beside it, and why Check is off under it.
class SimpleMountPointingRow extends ConsumerWidget {
  const SimpleMountPointingRow({
    super.key,
    required this.mount,
    required this.busy,
  });

  final MountStatus mount;

  /// Why Check is off (the main camera busy, polar alignment), or null.
  final String? busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = ref.watch(simplePointingProvider);
    final r = p.phase == SimplePointingPhase.result ? p.result : null;
    final solved = r != null && r.success && r.solvedRaHours != null;
    final ra = solved ? r.solvedRaHours : mount.rightAscensionHours;
    final dec = solved ? r.solvedDecDegrees : mount.declinationDegrees;
    final exposure = ref.watch(
      exposureControllerProvider.select((e) => e.exposure),
    );
    final check = SimpleWindowButton(
      key: const Key('simple-mount-check'),
      label: l10n.pointingCheck,
      onTap: busy != null || p.working
          ? null
          : () => ref
                .read(simplePointingProvider.notifier)
                .check(exposureSeconds: exposure.inMilliseconds / 1000),
    );
    if (PhoneLook.sidewaysOf(context)) {
      return _side(l10n, check, solved: solved, ra: ra, dec: dec);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s4,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          // Bottom-aligned, so Check's bottom is the row's (the pad lines up
          // with it).
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: AraSpace.s8,
            children: [
              Expanded(
                child: MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        solved ? l10n.pointingSolved : l10n.pointingLabel,
                        style: kSimpleCaption.copyWith(
                          color: AraColors.textPrimary,
                        ),
                      ),
                      Text(
                        '${formatRaHours(ra)} · ${formatDecDegrees(dec)}',
                        key: const Key('simple-mount-pointing-radec'),
                        style: kSimpleText.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Tooltip(message: l10n.pointingCheckHint, child: check),
            ],
          ),
        ),
        if (busy case final why?)
          Text(
            why,
            key: const Key('simple-mount-check-why'),
            style: kSimpleCaption,
          ),
      ],
    );
  }

  /// One line on a sideways phone, to the minute; the solved position, with a
  /// longer name, in full under it.
  Widget _side(
    AppLocalizations l10n,
    Widget check, {
    required bool solved,
    required double? ra,
    required double? dec,
  }) {
    final full = '${formatRaHours(ra)} · ${formatDecDegrees(dec)}';
    final short = ra == null || dec == null
        ? full
        : '${_toTheMinute(formatRaHours(ra))} · '
              '${_toTheMinute(formatDecDegrees(dec)).replaceFirst('-', '−')}';
    final button = Tooltip(message: l10n.pointingCheckHint, child: check);
    return PhoneLines(
      children: [
        Row(
          children: [
            const SizedBox(width: 14),
            Expanded(
              child: MergeSemantics(
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AraSpace.s8,
                  children: [
                    Text(
                      solved ? l10n.pointingSolved : l10n.pointingLabel,
                      style: solved ? kSimpleUnit : kPhoneText,
                    ),
                    Text(
                      (solved ? full : short).replaceAll(' ', '\u00A0'),
                      key: const Key('simple-mount-pointing-radec'),
                      style: kPhoneText.copyWith(
                        fontSize: 14,
                        color: AraColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: AraSpace.s8),
            button,
          ],
        ),
        if (busy case final why?)
          PhoneCell(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
            child: Text(
              why,
              key: const Key('simple-mount-check-why'),
              style: kSimpleCaption,
            ),
          ),
      ],
    );
  }
}

/// "05h 35m" and "−5° 23′": where the mount points, to the minute, for a line
/// with a name before it and a button behind it.
String _toTheMinute(String full) => full.substring(0, full.lastIndexOf(' '));

/// Under the Pointing row: a check or centring under way, a failure with the
/// setting that fixes it, or the answer: how far from the Target, with Sync
/// while nothing runs ([idle]) and Centre when more than 1′ off.
class SimpleMountPointingResult extends ConsumerWidget {
  const SimpleMountPointingResult({
    super.key,
    required this.idle,
    required this.busy,
  });

  /// Nothing runs (no plan imaging, no guiding, the mount still and
  /// unparked): Sync may write into the mount's model.
  final bool idle;

  /// Why Check (and so Centre) is off, or null.
  final String? busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = ref.watch(simplePointingProvider);
    final notifier = ref.read(simplePointingProvider.notifier);
    final working = kSimpleText.copyWith(color: AraColors.accentConnected);
    if (PhoneLook.sidewaysOf(context)) {
      // It is the last of a low panel's lines: scrolled to as it changes.
      ref.listen(simplePointingProvider.select((p) => p.phase), (_, _) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) sideReveal(context);
        });
      });
    }
    final children = <Widget>[
      if (p.phase == SimplePointingPhase.solving)
        StatusBlink(
          on: true,
          child: Text(l10n.pointingSolving, style: working),
        ),
      if (p.phase == SimplePointingPhase.centring)
        Row(
          spacing: AraSpace.s8,
          children: [
            Expanded(
              child: StatusBlink(
                on: true,
                child: Text(l10n.pointingCentring, style: working),
              ),
            ),
            SimpleWindowButton(
              key: const Key('simple-mount-centre-cancel'),
              label: l10n.deviceCancel,
              onTap: notifier.cancelCentre,
            ),
          ],
        ),
      if (p.phase == SimplePointingPhase.error) ...[
        Text(
          p.error ?? '',
          key: const Key('simple-mount-pointing-error'),
          style: kSimpleText.copyWith(color: AraColors.errorText),
        ),
        if (p.fix case (final panel, final label))
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('simple-mount-pointing-fix'),
              onPressed: () => openSettingsPanel(ref, panel),
              child: Text(label),
            ),
          ),
      ],
      if (p.phase == SimplePointingPhase.result && p.result != null)
        ..._answer(context, ref, l10n, p),
    ];
    // Announced as it changes, as the pills are; not the progress words, which
    // the status pill already announces.
    return Semantics(
      liveRegion: !p.working,
      container: true,
      child: Column(
        key: const Key('simple-mount-pointing'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AraSpace.s4,
        children: children,
      ),
    );
  }

  List<Widget> _answer(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    SimplePointing p,
  ) {
    final r = p.result!;
    if (!r.success) {
      return [
        Text(
          l10n.pointingCouldntSolve,
          key: const Key('simple-mount-pointing-unsolved'),
          // Amber: the rig works, this frame didn't solve (user, 2026-11-11).
          style: kSimpleText.copyWith(color: AraColors.accentWarning),
        ),
        if (r.note case final note?) Text(note, style: kSimpleCaption),
      ];
    }
    final target = simpleIntendedJ2000(r);
    final off = r.solvedToIntendedArcmin;
    final name = target == null
        ? null
        : simplePointingTargetName(
            ref.watch(simpleRunProvider.select((s) => s.targets)),
            target.raDeg,
            target.decDeg,
          );
    final captions = [
      if (r.solvedToMountArcmin case final m?)
        l10n.pointingMountOff(simpleSeparation(l10n, m)),
      if (r.rotatorSyncedDegrees case final a?)
        l10n.pointingRotatorSynced('${l10n.decimal(a, 1)}°'),
    ];
    Future<void> sync() async {
      final notify = userNotifier(context, origin: SimpleStatusOrigin.mount);
      try {
        if (await ref.read(simplePointingProvider.notifier).sync()) {
          notify(l10n.pointingSyncedPill);
        }
      } catch (e) {
        notify(
          l10n.pointingCouldntSync,
          detail: failureReason(l10n, e),
          error: true,
        );
      }
    }

    return [
      Row(
        spacing: AraSpace.s8,
        children: [
          Expanded(
            child: off == null
                ? const SizedBox.shrink()
                : Text(
                    name == null
                        ? l10n.pointingFromLastGoto(simpleSeparation(l10n, off))
                        : l10n.pointingFrom(simpleSeparation(l10n, off), name),
                    key: const Key('simple-mount-pointing-offset'),
                    style: kSimpleText,
                  ),
          ),
          if (off != null && off <= 1)
            Text(
              l10n.pointingOnTarget,
              style: kSimpleText.copyWith(color: AraColors.accentConnected),
            ),
          if (idle)
            SimpleWindowButton(
              key: const Key('simple-mount-sync'),
              label: p.synced ? l10n.pointingSynced : l10n.pointingSync,
              onTap: p.synced ? null : sync,
            ),
          if (off != null && off > 1 && target != null)
            SimpleWindowButton(
              key: const Key('simple-mount-centre'),
              label: l10n.pointingCentre,
              onTap: busy != null
                  ? null
                  // Item L — an unverified mount asks "Is the mount at Home?" here.
                  : () => ref
                        .read(simplePointingProvider.notifier)
                        .centre(
                          target.raDeg,
                          target.decDeg,
                          askHome: mountHomeAsk(
                            context,
                            MountHomeAction.center,
                          ),
                        ),
            ),
        ],
      ),
      if (captions.isNotEmpty)
        Text(
          captions.join(' · '),
          key: const Key('simple-mount-pointing-captions'),
          style: kSimpleCaption,
        ),
    ];
  }
}
