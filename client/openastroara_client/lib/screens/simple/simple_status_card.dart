import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/alarm/local_emergency_stop_state.dart'
    show emergencyStopInFlightProvider;
import '../../state/simple_messages_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import 'simple_message_pills.dart';
import 'simple_preview_panel.dart' show SimpleSideStatus, SimpleStatusPill;
import 'simple_shell.dart' show kSimpleMessagesMaxWidth, simpleFrost;

/// The status card, top left (#1782): what the rig is doing (the status
/// lines, one per source) and what it needs from you (the messages, newest
/// first) in one frosted card, each entry behind a hairline. As wide as its
/// widest line, up to [kSimpleMessagesMaxWidth]; the full width while a
/// question holds actions; never wider than the room the shell gives it. With
/// no line and no message nothing is drawn.
///
/// The messages' and the status lines' state is unchanged; only the drawing
/// is shared. The shell places this one widget.
class SimpleStatusCard extends ConsumerStatefulWidget {
  const SimpleStatusCard({
    super.key,
    required this.maxHeight,
    this.viewHeight = double.infinity,
    this.onOpen,
    this.onFirstHeight,
    this.folded = false,
    this.wordsFirst = false,
    this.onFold,
    this.side,
    this.header = false,
    this.statusHidden = false,
  });

  /// On a phone held sideways, where guiding's graph is in its line.
  final SimpleSideStatus? side;

  /// Sideways, in a panel's header: the messages alone, on one line. A stop on
  /// its way has their place for as long as it takes.
  final bool header;

  /// The messages alone, under a stop on its way: a panel has the row, or the
  /// full picture shows.
  final bool statusHidden;

  /// One line high: a panel starts right under it ([SimpleMessageFold]).
  final bool folded;

  /// Folded, the newest message's words take the line from the status lines,
  /// not only while they are passing (nothing the person opened is up).
  final bool wordsFirst;

  /// Opens the folded messages, or folds them again; null where they don't.
  final VoidCallback? onFold;

  /// The room for it: messages beyond it fold into "+N more".
  final double maxHeight;

  /// What is in view of the card before it scrolls.
  final double viewHeight;

  /// Opens what a line or a message came from, on a tap.
  final ValueChanged<SimpleStatusOrigin>? onOpen;

  /// The top status line's height, 0 with none (a line grows with large text).
  final ValueChanged<double>? onFirstHeight;

  @override
  ConsumerState<SimpleStatusCard> createState() => _SimpleStatusCardState();
}

class _SimpleStatusCardState extends ConsumerState<SimpleStatusCard> {
  final _linesKey = GlobalKey();
  // Keeps the fading errors' timers through a fold.
  final _pillsKey = GlobalKey();
  double _linesHeight = 0;

  @override
  Widget build(BuildContext context) {
    final messages = ref.watch(simpleMessagesProvider);
    // It leads the status lines, and shows where they are hidden (#1911).
    final stopping = ref.watch(emergencyStopInFlightProvider);
    final asking = messages.any(
      (m) => m.kind == SimpleMessageKind.question && m.actions.isNotEmpty,
    );
    // The status lines' own height comes off the messages' room.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final h = _linesKey.currentContext?.size?.height ?? 0;
      if (mounted && h != _linesHeight) setState(() => _linesHeight = h);
    });
    final folded = widget.folded;
    // One line holds a status line and the messages' count, or the words of the
    // newest message: a passing one would be gone before anyone opened it.
    final newest = messages.firstOrNull;
    final passing =
        newest != null &&
        (widget.wordsFirst ||
            newest.kind == SimpleMessageKind.moving ||
            newest.kind == SimpleMessageKind.result ||
            newest.kind == SimpleMessageKind.refused ||
            (newest.kind == SimpleMessageKind.error && !newest.sticky));
    final countOnly = folded && _linesHeight > 0 && !passing;
    final status = SimpleStatusPill(
      key: _linesKey,
      onFirstHeight: widget.onFirstHeight,
      onOpen: widget.onOpen,
      hairlineBelow: messages.isNotEmpty,
      firstOnly: folded || (widget.statusHidden && stopping),
      side: widget.side,
    );
    if (widget.header) {
      return Stack(
        children: [
          // Kept, for what its lines remember.
          Offstage(
            offstage: !stopping,
            child: simpleFrost(
              _CardSurface(child: IntrinsicWidth(child: status)),
            ),
          ),
          Offstage(
            offstage: stopping,
            child: SimpleMessagePills(
              key: _pillsKey,
              maxHeight: double.infinity,
              header: true,
              onOpen: widget.onOpen,
              onFold: widget.onFold,
            ),
          ),
        ],
      );
    }
    final pills = SimpleMessagePills(
      key: _pillsKey,
      inCard: true,
      onOpen: widget.onOpen,
      folded: folded,
      countOnly: countOnly,
      onFold: widget.onFold,
      side: widget.side != null,
      viewHeight: widget.viewHeight - _linesHeight,
      maxHeight: widget.maxHeight.isFinite
          ? math.max(0, widget.maxHeight - _linesHeight)
          : widget.maxHeight,
    );
    return simpleFrost(
      _CardSurface(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: asking && !folded ? kSimpleMessagesMaxWidth : 0,
            maxWidth: kSimpleMessagesMaxWidth,
          ),
          child: IntrinsicWidth(
            child: folded
                ? countOnly || messages.isEmpty
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [Expanded(child: status), pills],
                        )
                      : Stack(
                          children: [
                            // Measured but not drawn, so the next build knows
                            // of a line that just started.
                            Positioned(
                              left: 0,
                              right: 0,
                              top: 0,
                              child: Offstage(child: status),
                            ),
                            pills,
                          ],
                        )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Offstage(
                        offstage: widget.statusHidden && !stopping,
                        child: status,
                      ),
                      if (widget.statusHidden &&
                          stopping &&
                          messages.isNotEmpty)
                        const SimpleCardHairline(),
                      pills,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// A 1 px line between two entries of the card.
class SimpleCardHairline extends StatelessWidget {
  const SimpleCardHairline({super.key});

  @override
  Widget build(BuildContext context) =>
      const SizedBox(height: 1, child: ColoredBox(color: AraColors.border));
}

/// Lets a child that measures itself (a LayoutBuilder) sit under an
/// [IntrinsicWidth]: it reports no intrinsic width, and the card's width is
/// then set by the other entries or, with a question, by its full width.
class NoIntrinsicWidth extends SingleChildRenderObjectWidget {
  const NoIntrinsicWidth({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderNoIntrinsicWidth();
}

class _RenderNoIntrinsicWidth extends RenderProxyBox {
  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) => 0;

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      child?.getDryLayout(constraints) ?? constraints.smallest;
}

/// The card's scrim and contour, painted only while it holds something.
class _CardSurface extends SingleChildRenderObjectWidget {
  const _CardSurface({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderCardSurface();
}

class _RenderCardSurface extends RenderProxyBox {
  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;
    final box = RRect.fromRectAndRadius(
      offset & size,
      const Radius.circular(AraRadius.simplePanel),
    );
    context.canvas.drawRRect(box, Paint()..color = AraColors.overlayScrim);
    super.paint(context, offset);
    // On top, not a border, so the contour takes no room from the content.
    context.canvas.drawRRect(
      box.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = AraColors.border,
    );
  }
}
