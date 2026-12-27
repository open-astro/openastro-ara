import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:material_ui/material_ui.dart';

import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/reduce_motion.dart';
import 'phone_sheet.dart';

/// One of a few on a phone held sideways, flush with the card it stands in:
/// the picked one in the selection blue. Each takes a 44 px tap, drawn lower
/// in a sheet's header ([PhonePick.header]).
class PhonePick<T> extends StatelessWidget {
  const PhonePick({
    super.key,
    required this.options,
    required this.selected,
    required this.onPick,
    this.keyPrefix,
    this.group,
    this.fill = false,
    this.off = const {},
  }) : _inset = 0;

  const PhonePick.header({
    super.key,
    required this.options,
    required this.selected,
    required this.onPick,
    this.keyPrefix,
    this.group,
    this.off = const {},
  }) : fill = false,
       _inset = 5;

  /// (value, label, id): each one's key is '[keyPrefix]-id'.
  final List<(T, String, String)> options;
  final T? selected;

  /// Null locks them all. A tap on the picked one does nothing.
  final ValueChanged<T>? onPick;
  final String? keyPrefix;

  /// Read with each: what the row chooses.
  final String? group;

  /// Across the whole row, each as wide as its words ask for.
  final bool fill;

  /// Greyed out; [onPick] still gets the tap, to say why.
  final Set<T> off;

  /// Clear above and under what is drawn.
  final double _inset;

  static const _radius = BorderRadius.all(Radius.circular(AraRadius.simplePanel));

  static final _style = kSimpleText.copyWith(fontWeight: FontWeight.w600);

  int _share(BuildContext context, String label) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: _style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final share = painter.width.ceil() + 16;
    painter.dispose();
    return share;
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: _inset),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: _inset > 0
                  ? AraColors.bgPanel
                  : AraColors.bgPrimary.withValues(alpha: 0.6),
              borderRadius: _radius,
            ),
          ),
        ),
      ),
      IntrinsicHeight(
        child: Row(
          mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final option in options)
              if (fill)
                Expanded(
                  flex: _share(context, option.$2),
                  child: _one(option),
                )
              else
                Flexible(child: _one(option)),
          ],
        ),
      ),
    ],
  );

  Widget _one((T, String, String) option) {
    final (value, label, id) = option;
    final on = value == selected;
    final dim = off.contains(value) || (onPick == null && !on);
    return Semantics(
      button: true,
      label: group,
      enabled: !dim,
      selected: on,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: keyPrefix == null ? null : Key('$keyPrefix-$id'),
          borderRadius: _radius,
          onTap: onPick == null || on ? null : () => onPick!(value),
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: _inset),
            child: Ink(
              decoration: BoxDecoration(
                color: on ? AraColors.selectionBg : null,
                borderRadius: _radius,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: 44 - 2 * _inset,
                  minWidth: 44,
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: fill ? 4 : 13),
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: _style.copyWith(
                        color: on
                            ? AraColors.selectionFg
                            : dim
                            ? AraColors.textDisabled
                            : AraColors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A row of a sideways [PhoneGroup] that is a choice: its name, then a
/// [PhonePick] against the card's right edge; under the name at large text.
class PhonePickRow<T> extends StatelessWidget {
  const PhonePickRow({
    super.key,
    required this.label,
    required this.pick,
    this.inset = 14,
  });

  final String label;
  final PhonePick<T> pick;

  /// From the card's left edge to the name.
  final double inset;

  @override
  Widget build(BuildContext context) {
    final name = Text(label, style: kPhoneText);
    if (MediaQuery.textScalerOf(context).scale(1) > 1.3) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 8, inset, 4),
            child: name,
          ),
          PhonePick<T>(
            options: pick.options,
            selected: pick.selected,
            onPick: pick.onPick,
            keyPrefix: pick.keyPrefix,
            group: pick.group,
            off: pick.off,
            fill: true,
          ),
        ],
      );
    }
    return Padding(
      padding: EdgeInsets.only(left: inset),
      // Words too long to stand beside the name go under it.
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AraSpace.s8,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: name,
          ),
          pick,
        ],
      ),
    );
  }
}

/// What folds out in a sideways panel scrolls itself into view, with the row
/// that opened it over it: the panel is too low to show a row's place and what
/// opens under it. Nothing anywhere else.
class PhoneReveal extends StatefulWidget {
  const PhoneReveal({super.key, required this.child});

  final Widget child;

  @override
  State<PhoneReveal> createState() => _PhoneRevealState();
}

class _PhoneRevealState extends State<PhoneReveal> {
  /// The row over it.
  static const double _row = 52;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !PhoneLook.sidewaysOf(context)) return;
      final position = Scrollable.maybeOf(context)?.position;
      final box = context.findRenderObject();
      if (position == null || box == null) return;
      final viewport = RenderAbstractViewport.of(box);
      // To its end, but never past the row that opened it.
      final to = math.min(
        viewport.getOffsetToReveal(box, 1).offset + AraSpace.s8,
        viewport.getOffsetToReveal(box, 0).offset - _row,
      );
      if (to <= position.pixels) return;
      final target = math.min(to, position.maxScrollExtent);
      reduceMotionOf(context)
          ? position.jumpTo(target)
          : position.animateTo(
              target,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
            );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The mark on a sideways row that opens in place, as [PhoneRow]'s chevron;
/// turned down while open.
Widget phoneFoldIcon(bool open) => Icon(
  open ? Icons.expand_more : Icons.chevron_right,
  size: 20,
  color: AraColors.textTertiary,
);

/// The buttons of a sideways panel's foot are as low as its rows.
ButtonStyle phoneFootButton({bool main = true}) =>
    (main ? PhoneFoot.main : PhoneFoot.quiet).copyWith(
      minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
    );
