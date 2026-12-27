import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import 'phone_sheet.dart';

/// The lines of a sideways phone's panel where the height is short: 44 px each,
/// a slider on one of them, and what is seldom changed behind a line that opens
/// in place. Beside [PhoneRow] and [PhoneSwitch], which both phone looks share.

/// The height a sideways panel has for its groups: the window less the banner,
/// the panel's header and the margins. A drawn control (a wheel, a dial) grows
/// to it. Only a measure to draw to: a panel that is higher scrolls.
double simpleSideRoom(BuildContext context) {
  // The view's own padding: the screen's safe area has already used it up.
  final view = MediaQueryData.fromView(View.of(context));
  const least = AraSpace.s8;
  return MediaQuery.sizeOf(context).height -
      math.max(least, view.padding.top) -
      math.max(least, view.padding.bottom) -
      56 - // the banner and the gap under it
      PhoneSheetHeader.sidewaysHeight -
      least -
      4; // the panel's and its body's edges
}

/// One line: [label] (over [sub]) and its [control] against the right edge;
/// the control under the words where they don't fit side by side.
class SideRow extends StatelessWidget {
  const SideRow({
    super.key,
    required this.label,
    required this.control,
    this.sub,
    this.onLabel,
    this.spoken = true,
  });

  final String label;
  final Widget control;

  /// Under the label, small: a state ("Moving…"), what it is set to.
  final Widget? sub;

  /// A tap on the words, not on the control.
  final VoidCallback? onLabel;

  /// False: the control says the name to a screen reader.
  final bool spoken;

  @override
  Widget build(BuildContext context) {
    final words = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        heightFactor: 1,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              excluding: !spoken,
              child: Text(label, style: kPhoneText),
            ),
            ?sub,
          ],
        ),
      ),
    );
    return Align(
      alignment: Alignment.centerLeft,
      heightFactor: 1,
      child: OverflowBar(
        alignment: MainAxisAlignment.spaceBetween,
        spacing: AraSpace.s12,
        children: [
          onLabel == null ? words : InkWell(onTap: onLabel, child: words),
          control,
        ],
      ),
    );
  }
}

/// A line that opens in place: [label] and what it is set to now, and under it,
/// once tapped, the [children] that change it.
class SideFold extends StatefulWidget {
  const SideFold({
    super.key,
    required this.label,
    required this.value,
    required this.children,
  });

  final String label;
  final String value;
  final List<Widget> children;

  @override
  State<SideFold> createState() => _SideFoldState();
}

class _SideFoldState extends State<SideFold> {
  bool _open = false;

  void _toggle() {
    setState(() => _open = !_open);
    if (_open) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) sideReveal(context);
      });
    }
  }

  @override
  Widget build(BuildContext context) => PhoneLines(
    line: true,
    children: [
      Semantics(
        expanded: _open,
        child: PhoneRow(
          label: widget.label,
          onTap: _toggle,
          chevron: false,
          trailing: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: AraSpace.s8,
              children: [
                Flexible(
                  child: Text(
                    widget.value,
                    textAlign: TextAlign.right,
                    style: kPhoneText.copyWith(color: AraColors.textSecondary),
                  ),
                ),
                Icon(
                  _open ? Icons.expand_more : Icons.chevron_right,
                  size: 20,
                  color: AraColors.textTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
      if (_open) ...widget.children,
    ],
  );
}

/// Scrolls the panel just far enough that what [context] draws is in view, its
/// top first when it is higher than the panel.
void sideReveal(BuildContext context) {
  final box = context.findRenderObject();
  final position = Scrollable.maybeOf(context)?.position;
  if (box == null || position == null) return;
  final viewport = RenderAbstractViewport.maybeOf(box);
  if (viewport == null) return;
  final top = viewport.getOffsetToReveal(box, 0).offset;
  final end = viewport.getOffsetToReveal(box, 1).offset;
  if (end <= position.pixels && top >= position.pixels) return;
  final to = math
      .min(top, math.max(end, position.pixels))
      .clamp(position.minScrollExtent, position.maxScrollExtent);
  if (MediaQuery.disableAnimationsOf(context)) return position.jumpTo(to);
  position.animateTo(
    to,
    duration: const Duration(milliseconds: 200),
    curve: Curves.easeOut,
  );
}

/// Scrolls [child] into view as it appears: what a button asks can stand above
/// or below that button, out of view.
class SideRevealed extends StatefulWidget {
  const SideRevealed({super.key, required this.child});

  final Widget child;

  @override
  State<SideRevealed> createState() => _SideRevealedState();
}

class _SideRevealedState extends State<SideRevealed> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) sideReveal(context);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A slider on one line: [label], the track, [value]. Where the words leave the
/// track too little, it goes under them.
class SideSlide extends StatelessWidget {
  const SideSlide({
    super.key,
    required this.label,
    required this.value,
    this.widest,
    this.valueKey,
    required this.slider,
  });

  final String label;
  final String value;

  /// The longest that [value] gets, so the track keeps its width in a drag.
  final String? widest;
  final Key? valueKey;
  final Widget slider;

  /// The least a finger can set a level on.
  static const double _least = 104;

  static const _thumb = 11.0;

  double _wide(BuildContext context, String text) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(kPhoneText),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    // Rounded up: a part of a pixel short wraps the text.
    final width = painter.width.ceilToDouble() + 1;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final track = SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 6,
        activeTrackColor: AraColors.selectionBg,
        inactiveTrackColor: AraColors.textDisabled,
        thumbColor: AraColors.textPrimary,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: _thumb),
        // As wide as the thumb: the track starts beside the words.
        overlayShape: const RoundSliderOverlayShape(overlayRadius: _thumb),
        tickMarkShape: SliderTickMarkShape.noTickMark,
        // The value is on the line already.
        showValueIndicator: ShowValueIndicator.never,
      ),
      child: MergeSemantics(
        child: Semantics(
          label: label,
          child: SizedBox(height: 44, child: slider),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final words = _wide(context, label);
        final number = math.max(
          _wide(context, value),
          _wide(context, widest ?? value),
        );
        // The slider already says its name and its level.
        final name = ExcludeSemantics(child: Text(label, style: kPhoneText));
        final level = ExcludeSemantics(
          child: Text(
            value,
            key: valueKey,
            textAlign: TextAlign.right,
            style: kPhoneText.copyWith(color: AraColors.textSecondary),
          ),
        );
        if (box.maxWidth - words - number < _least) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  spacing: AraSpace.s12,
                  children: [
                    Expanded(child: name),
                    level,
                  ],
                ),
              ),
              track,
            ],
          );
        }
        return Row(
          children: [
            name,
            // The thumb at its lowest does not touch the word.
            const SizedBox(width: AraSpace.s8),
            Expanded(child: track),
            SizedBox(width: number, child: level),
          ],
        );
      },
    );
  }
}

/// A sideways group's lines from what a window lists: each within the card's
/// margins, 44 px high; a line with margins of its own as it is. A window's
/// name is on its panel's header.
List<Widget> sideLines(Iterable<Widget> lines) => [
  for (final line in lines)
    switch (line) {
      PhoneRow() ||
      PhoneCell() ||
      PhoneNote() ||
      PhoneLines() ||
      SideFold() => line,
      Text() => PhoneCell(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: line,
      ),
      _ => PhoneCell(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: line,
      ),
    },
];

/// Text (or a column of it) in a narrow place: whole words. As it is where the
/// longest word fits its line; else, or where it is higher than the room, a
/// little smaller.
class WholeWords extends SingleChildRenderObjectWidget {
  const WholeWords({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderWholeWords();
}

class _RenderWholeWords extends RenderProxyBox {
  double _scale = 1;

  /// The scale for [box], and what [child] is laid out in for it.
  (double, BoxConstraints) _fit(
    BoxConstraints box,
    Size Function(BoxConstraints) lay,
  ) {
    final child = this.child!;
    var scale = 1.0;
    if (box.hasBoundedWidth) {
      // A pixel to spare: a part of one short breaks the word.
      final word = child.getMinIntrinsicWidth(double.infinity).ceilToDouble();
      if (word > box.maxWidth) scale = box.maxWidth / (word + 1);
    }
    BoxConstraints at(double scale) => BoxConstraints(
      minWidth: box.minWidth / scale,
      maxWidth: box.maxWidth / scale,
    );
    if (scale <= 0) return (1, box);
    // Smaller letters break into fewer lines, so step by step.
    while (box.hasBoundedHeight &&
        scale > 0.4 &&
        lay(at(scale)).height * scale > box.maxHeight + 0.01) {
      scale *= 0.95;
    }
    return (scale, at(scale));
  }

  @override
  void performLayout() {
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    final (scale, inner) = _fit(constraints, child!.getDryLayout);
    _scale = scale;
    child!.layout(inner, parentUsesSize: true);
    size = constraints.constrain(child!.size * scale);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    if (child == null) return constraints.smallest;
    final (scale, inner) = _fit(constraints, child!.getDryLayout);
    return constraints.constrain(child!.getDryLayout(inner) * scale);
  }

  /// It gets as narrow as it must.
  @override
  double computeMinIntrinsicWidth(double height) => 0;

  double _high(double width) => child == null
      ? 0
      : getDryLayout(BoxConstraints(maxWidth: width)).height;

  @override
  double computeMinIntrinsicHeight(double width) => _high(width);

  @override
  double computeMaxIntrinsicHeight(double width) => _high(width);

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) {
    final at = super.computeDistanceToActualBaseline(baseline);
    return at == null ? null : at * _scale;
  }

  Matrix4 get _smaller => Matrix4.diagonal3Values(_scale, _scale, 1);

  @override
  void applyPaintTransform(RenderObject child, Matrix4 transform) =>
      transform.multiply(_smaller);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintTransform(
        transform: _smaller,
        position: position,
        hitTest: (result, position) =>
            super.hitTestChildren(result, position: position),
      );

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_scale == 1) {
      layer = null;
      return super.paint(context, offset);
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _smaller,
      super.paint,
      oldLayer: layer as TransformLayer?,
    );
  }
}
