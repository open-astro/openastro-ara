import 'package:material_ui/material_ui.dart';

import '../theme/ara_colors.dart';
import '../util/reduce_motion.dart';

/// Health pill per playbook §51 + §53 a11y — always visible somewhere in the
/// app shell, summarizes overall daemon state with a single colored dot +
/// label. Tap opens the diagnostic panel (Phase 12 sub-PR follow-up).
class StatusIndicator extends StatelessWidget {
  final StatusLevel level;
  final String label;
  final VoidCallback? onTap;

  const StatusIndicator({
    super.key,
    required this.level,
    required this.label,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Status: $label (${level.name})',
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              StatusDot.of(level),
              const SizedBox(width: 8),
              // Flexible so a long label ("1 issue — critical") shrinks with
              // ellipsis in a tight row instead of overflowing it.
              Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A status dot. A changing one (blue, [ring]) is a ring, every other a
/// filled dot: in Night mode only brightness is left, and blue and green
/// land close (DESIGN.md status rule; `design/preview/night-status-cue-mock.html`
/// B). The ring is the level's, not the colour's: [StatusLevel.info] shares
/// the blue and stays filled. [outline] rims a filled dot in the surface
/// colour (the top-bar chips).
///
/// A fault dot carries a "!": with red-green colour blindness the red and the
/// green look the same (DESIGN.md status rule).
class StatusDot extends StatelessWidget {
  const StatusDot({
    super.key,
    required this.color,
    this.ring = false,
    this.size = 10,
    this.outline,
  });

  StatusDot.of(StatusLevel level, {super.key, this.size = 10, this.outline})
    : color = level.color,
      ring = level == StatusLevel.changing || level == StatusLevel.waiting;

  final Color color;
  final bool ring;
  final double size;
  final Color? outline;

  /// The "!" on a fault dot, for tests.
  static const faultMarkKey = ValueKey('status-dot-fault-mark');

  @override
  Widget build(BuildContext context) {
    final changing = ring;
    final dot = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: changing ? null : color,
        shape: BoxShape.circle,
        border: changing
            ? Border.all(color: color, width: 2.5)
            : outline == null
            ? null
            : Border.all(color: outline!, width: 2),
      ),
    );
    // By the colour: Fault Red on a dot has this one meaning, and some callers
    // give the colour, not the level.
    if (changing || color != AraColors.accentError) return dot;
    return CustomPaint(
      key: faultMarkKey,
      foregroundPainter: _FaultMark(outline),
      child: dot,
    );
  }
}

/// A larger red disc with a "!" over a [StatusDot].
/// It paints past the dot's box, so the layout does not move when
/// a device fails.
class _FaultMark extends CustomPainter {
  const _FaultMark(this.outline);

  final Color? outline;

  static const double _radius = 7;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    if (outline != null) {
      canvas.drawCircle(c, _radius + 2, Paint()..color = outline!);
    }
    canvas.drawCircle(c, _radius, Paint()..color = AraColors.accentError);
    final ink = Paint()..color = AraColors.bgPrimary;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: c.translate(0, -1.5), width: 2.2, height: 6),
        const Radius.circular(1.1),
      ),
      ink,
    );
    canvas.drawCircle(c.translate(0, 3.7), 1.3, ink);
  }

  @override
  bool shouldRepaint(_FaultMark old) => old.outline != outline;
}

enum StatusLevel {
  connected(AraColors.accentConnected),
  /// Connected and working (exposing, slewing, moving): green, shown blinking
  /// on the top-bar chips. Amber ([busy]) is kept for states that need a look.
  active(AraColors.accentConnected),
  /// Changing: on its way between two states (connecting, starting,
  /// calibrating, settling, cooling, parking). Blue (DESIGN.md status rule).
  changing(AraColors.accentInfo),
  /// The rig waits for a device that does not answer yet (#1901): a [changing]
  /// whose chip says so.
  waiting(AraColors.accentInfo),
  /// A warning: needs a look, nothing has failed. Amber; an in-between state
  /// is [changing], never this (DESIGN.md status rule, 2026-11-04).
  busy(AraColors.accentBusy),
  error(AraColors.accentError),
  info(AraColors.accentInfo),
  disconnected(AraColors.accentDisconnected);

  final Color color;
  const StatusLevel(this.color);
}

/// Blinks its child while [on]: a device working normally (exposing,
/// slewing, moving, guiding) blinks its green status (DESIGN.md status
/// rule). Steady with Reduce Motion on.
class StatusBlink extends StatefulWidget {
  const StatusBlink({super.key, required this.on, required this.child});

  final bool on;
  final Widget child;

  @override
  State<StatusBlink> createState() => _StatusBlinkState();
}

class _StatusBlinkState extends State<StatusBlink>
    with SingleTickerProviderStateMixin {
  late final AnimationController _blink = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
    lowerBound: 0.25,
    value: 1,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(StatusBlink old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.on && !reduceMotionOf(context)) {
      if (!_blink.isAnimating) _blink.repeat(reverse: true);
    } else {
      _blink
        ..stop()
        ..value = 1;
    }
  }

  @override
  void dispose() {
    _blink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _blink, child: widget.child);
}
