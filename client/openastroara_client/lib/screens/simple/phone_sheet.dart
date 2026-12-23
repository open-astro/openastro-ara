import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/adaptive_controls.dart' show AdaptiveSlider;
import 'simple_device_windows.dart' show SimpleWindowButton;
import 'simple_shell.dart' show SimplePanel, SimpleSegments;

/// Whether the panels under it are laid out for a phone held upright: rows in
/// groups, the panel's name on its [PhoneSheet] instead of in it (DESIGN.md
/// "Simple Mode on a phone"). The controls and what they do stay the same.
class PhoneLook extends InheritedWidget {
  const PhoneLook({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PhoneLook>() != null;

  @override
  bool updateShouldNotify(PhoneLook oldWidget) => false;
}

/// A row's text on a phone's panel.
const kPhoneText = TextStyle(
  fontSize: 15,
  color: AraColors.textPrimary,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// The one frame of every panel on an upright phone, just above the deck: its
/// name, what it is about, a close button, then [child], which scrolls itself
/// ([PhoneSheetBody]) in the height that is left.
class PhoneSheet extends StatelessWidget {
  const PhoneSheet({
    super.key,
    required this.title,
    this.about,
    this.onBack,
    this.onClose,
    required this.child,
  });

  final String title;

  /// One level up in the sheet; null on its first.
  final VoidCallback? onBack;

  /// Beside the title, at the right: a device's name, a state.
  final Widget? about;

  /// Null for a sheet that leaves by itself: no x.
  final VoidCallback? onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) => SimplePanel(
    key: const Key('phone-sheet'),
    child: PhoneLook(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PhoneSheetHeader(
            title: title,
            about: about,
            onBack: onBack,
            onClose: onClose,
          ),
          Flexible(child: child),
        ],
      ),
    ),
  );
}

/// A sheet's top row. The title keeps most of the room; [about] shortens.
class PhoneSheetHeader extends StatelessWidget {
  const PhoneSheetHeader({
    super.key,
    required this.title,
    this.about,
    this.onBack,
    this.onClose,
  });

  final String title;
  final Widget? about;
  final VoidCallback? onBack;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      onBack == null ? AraSpace.s16 : AraSpace.s4,
      AraSpace.s4,
      AraSpace.s4,
      AraSpace.s4,
    ),
    child: Row(
      spacing: AraSpace.s8,
      children: [
        if (onBack != null)
          IconButton(
            key: const Key('phone-sheet-back'),
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back, size: 22),
          ),
        Expanded(
          child: _Sides(
            main: Semantics(
              header: true,
              child: Text(
                title,
                key: const Key('phone-sheet-title'),
                style: kSimpleHeading.copyWith(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            side: about == null
                ? null
                : DefaultTextStyle.merge(
                    style: kSimpleUnit,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    child: about!,
                  ),
          ),
        ),
        if (onClose == null)
          const SizedBox(height: 44)
        else
          IconButton(
          key: const Key('phone-sheet-close'),
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          onPressed: onClose,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          icon: const DecoratedBox(
            decoration: BoxDecoration(
              color: AraColors.bgInput,
              shape: BoxShape.circle,
            ),
            child: SizedBox.square(
              dimension: 30,
              child: Icon(Icons.close, size: 18, color: AraColors.textPrimary),
            ),
          ),
        ),
      ],
    ),
  );
}

/// [main] from the left and [side] against the right edge, no wider than two
/// thirds of the room, so a long one leaves [main] its words.
class _Sides extends StatelessWidget {
  const _Sides({required this.main, this.side});

  final Widget main;
  final Widget? side;

  @override
  Widget build(BuildContext context) => side == null
      ? main
      : LayoutBuilder(
          builder: (context, room) => Row(
            spacing: AraSpace.s12,
            children: [
              Expanded(child: main),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: room.maxWidth * 2 / 3),
                child: side,
              ),
            ],
          ),
        );
}

/// What a [PhoneSheet] holds: its groups, which scroll, over [foot], the
/// panel's buttons, which stay in view.
class PhoneSheetBody extends StatelessWidget {
  const PhoneSheetBody({
    super.key,
    required this.children,
    this.foot,
    this.controller,
  });

  final List<Widget> children;
  final Widget? foot;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    // Typing in a short window: the buttons scroll with the rest, or the field
    // would have no room.
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    final pinned = foot != null && !typing;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            controller: controller,
            padding: EdgeInsets.fromLTRB(
              AraSpace.s12,
              0,
              AraSpace.s12,
              pinned ? 0 : AraSpace.s12,
            ),
            child: PhoneLines(
              gap: AraSpace.s12,
              children: [...children, if (foot != null && !pinned) foot!],
            ),
          ),
        ),
        if (pinned)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AraSpace.s12,
              10,
              AraSpace.s12,
              AraSpace.s12,
            ),
            child: foot,
          ),
      ],
    );
  }
}

/// Rows on one card, a hairline between them, under an optional [head]. A null
/// row is left out.
class PhoneGroup extends StatelessWidget {
  const PhoneGroup({super.key, this.head, required this.rows});

  final String? head;
  final List<Widget?> rows;

  @override
  Widget build(BuildContext context) {
    final shown = rows.nonNulls.toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (head != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 2, 6, 6),
            child: Semantics(
              header: true,
              child: Text(
                head!,
                style: kSimpleUnit.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        // Material, so a row's ripple draws on the card.
        Material(
          color: AraColors.bgPanel,
          borderRadius: BorderRadius.circular(AraRadius.pill),
          clipBehavior: Clip.antiAlias,
          child: PhoneLines(line: true, children: shown),
        ),
      ],
    );
  }
}

/// One line of a [PhoneGroup]: a label (over [sub]) and, at the right,
/// [value] or a control [trailing]. With [onTap] it leads somewhere and shows
/// a chevron.
class PhoneRow extends StatelessWidget {
  const PhoneRow({
    super.key,
    required this.label,
    this.sub,
    this.value,
    this.valueColor = AraColors.textSecondary,
    this.trailing,
    this.leading,
    this.chevron = true,
    this.dim = false,
    this.onTap,
  });

  final String label;
  final String? sub;
  final String? value;
  final Color valueColor;
  final Widget? trailing;
  final Widget? leading;
  final bool chevron;

  /// Can't be used now; [sub] says why.
  final bool dim;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: dim
              ? kPhoneText.copyWith(color: AraColors.textDisabled)
              : kPhoneText,
        ),
        if (sub != null) Text(sub!, style: kSimpleUnit),
      ],
    );
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 50),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          14,
          trailing == null ? 6 : 3,
          trailing == null ? 14 : 6,
          trailing == null ? 6 : 3,
        ),
        child: Row(
          spacing: AraSpace.s12,
          children: [
            ?leading,
            Expanded(
              child: _Sides(
                main: words,
                side:
                    trailing ??
                    (value == null
                        ? null
                        : Text(
                            value!,
                            textAlign: TextAlign.right,
                            style: kPhoneText.copyWith(color: valueColor),
                          )),
              ),
            ),
            if (onTap != null && chevron)
              const Icon(
                Icons.chevron_right,
                size: 20,
                color: AraColors.textTertiary,
              ),
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      child: InkWell(onTap: onTap, child: row),
    );
  }
}

/// On or off on an upright phone: a switch beside the word for its state, so
/// it reads at night as a pair of segments does. The word is keyed as the
/// segment that a tap here chooses.
class PhoneSwitch extends StatelessWidget {
  const PhoneSwitch({
    super.key,
    required this.id,
    required this.on,
    required this.words,
    this.onId = 'on',
    this.group,
    required this.onChanged,
  });

  final String id;
  final bool on;

  /// On's word and off's.
  final (String, String) words;
  final String onId;

  /// What it switches, for a screen reader.
  final String? group;

  /// Null: it shows the state but takes no tap.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    final tap = change == null ? null : () => change(!on);
    final word = on ? words.$1 : words.$2;
    return Semantics(
      label: group,
      value: word,
      toggled: on,
      enabled: tap != null,
      excludeSemantics: true,
      onTap: tap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: AraSpace.s8,
          children: [
            Text(
              word,
              key: Key('$id-${on ? 'off' : onId}'),
              style: kPhoneText.copyWith(color: AraColors.textSecondary),
            ),
            Switch(
              key: Key('$id-switch'),
              value: on,
              activeTrackColor: AraColors.accentConnected,
              activeThumbColor: AraColors.textPrimary,
              onChanged: tap == null ? null : (_) => tap(),
            ),
          ],
        ),
      ),
    );
  }
}

/// Any other control as a line of a [PhoneGroup], within its margins; nothing
/// at all while the control itself takes no room.
class PhoneCell extends StatelessWidget {
  const PhoneCell({
    super.key,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
    required this.child,
  });

  /// A choice that fills its card: the segments' own corners meet the card's.
  /// [bare]: not on a phone, no margin.
  const PhoneCell.choice({super.key, bool bare = false, required this.child})
    : padding = bare ? EdgeInsets.zero : const EdgeInsets.all(3);

  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      _Margin(padding: padding, child: child);
}

/// A drawn control (a wheel, a dial) or a card of its own among a panel's
/// lines: straight on the sheet, in no group.
class PhoneLoose extends StatelessWidget {
  const PhoneLoose({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// A heading among a panel's lines; on an upright phone the next group's.
class PanelHead extends StatelessWidget {
  const PanelHead(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(text, style: style ?? AraText.section),
  );
}

/// A caption in capitals ("RECENT") in the letters of a heading ("Recent").
String phoneWords(String text) => text == text.toUpperCase()
    ? text[0] + text.substring(1).toLowerCase()
    : text;

/// A panel's [lines] on an upright phone: in groups, a [Divider] or a
/// [PanelHead] among them starting the next one, a sentence or a slider under
/// the line it belongs to. What is a group or [PhoneLoose] already stands by itself.
List<Widget> phoneGroups(List<Widget> lines) {
  final out = <Widget>[];
  var rows = <Widget>[];
  String? head;
  void close() {
    if (rows.isNotEmpty) out.add(PhoneGroup(head: head, rows: rows));
    rows = [];
    head = null;
  }

  for (final line in lines) {
    switch (line) {
      case Divider() || SizedBox(child: null):
        close();
      case PanelHead(:final text):
        close();
        // A caption in capitals beside the rail reads as words here.
        head = phoneWords(text);
      case PhoneGroup() ||
          PhoneLoose() ||
          PhoneLines() ||
          PanelLines() ||
          PanelFoot() ||
          FilledButton() ||
          OutlinedButton() ||
          SimpleWindowButton():
        close();
        out.add(line);
      case Row(:final children) when children.every(_isButton):
        close();
        out.add(line);
      case PhoneRow() || PhoneCell() || PhoneFacts() || PhoneNote():
        rows.add(line);
      case SimpleSegments():
        rows.add(PhoneCell.choice(child: line));
      case Text() || Slider() || AdaptiveSlider() when rows.isNotEmpty:
        rows.last = PhoneLines(
          children: [
            rows.last,
            PhoneCell(
              padding: EdgeInsets.fromLTRB(14, 0, 14, line is Text ? 10 : 3),
              child: line,
            ),
          ],
        );
      case Text():
        rows.add(
          PhoneCell(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: line,
          ),
        );
      default:
        rows.add(PhoneCell(child: line));
    }
  }
  close();
  return out;
}

bool _isButton(Widget w) => switch (w) {
  Expanded(child: FilledButton() || OutlinedButton() || SimpleWindowButton()) =>
    true,
  _ => false,
};

/// The buttons at a panel's end. An upright phone's sheet keeps them in view at
/// its foot ([PanelFrame]).
class PanelFoot extends StatelessWidget {
  const PanelFoot({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// A mode's panel: beside the rail a [SimplePanel] around a column [spacing]
/// apart; on an upright phone its sheet's body, in groups.
class PanelFrame extends StatelessWidget {
  const PanelFrame({
    super.key,
    this.width,
    required this.padding,
    this.spacing = AraSpace.s8,
    required this.lines,
  });

  final double? width;
  final EdgeInsets padding;
  final double spacing;
  final List<Widget> lines;

  @override
  Widget build(BuildContext context) {
    if (PhoneLook.of(context)) {
      return PhoneSheetBody(
        foot: lines.whereType<PanelFoot>().lastOrNull,
        children: phoneGroups([
          for (final line in lines)
            if (line is! PanelFoot) line,
        ]),
      );
    }
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: spacing,
      children: lines,
    );
    return SimplePanel(
      padding: padding,
      child: width == null ? column : SizedBox(width: width, child: column),
    );
  }
}

/// Where a routine stands, over its panel on an upright phone: the steps in a
/// row, the ones behind ticked, the current one lit.
class PhoneSteps extends StatelessWidget {
  const PhoneSteps({
    super.key,
    required this.steps,
    required this.current,
    this.skipped = const {},
  });

  final List<String> steps;

  /// The index of the step under way; [steps]' length when all are done.
  final int current;

  /// The steps not done: amber once behind.
  final Set<int> skipped;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: AraSpace.s4,
    children: [
      for (final (i, step) in steps.indexed)
        Expanded(
          child: Semantics(
            selected: i == current,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 5,
              children: [
                Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: i < current
                        ? (skipped.contains(i)
                              ? AraColors.accentBusy
                              : AraColors.accentConnected)
                        : i == current
                        ? AraColors.selectionBg
                        : AraColors.bgInput,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Text(
                  step,
                  textAlign: TextAlign.center,
                  style: kSimpleUnit.copyWith(
                    fontSize: AraFontSize.simpleCaption,
                    fontWeight: i == current ? FontWeight.w600 : null,
                    color: i == current ? AraColors.textPrimary : null,
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

/// [lines] one under the other: [phoneGroups] on an upright phone, a plain
/// column [spacing] apart anywhere else.
class PanelLines extends StatelessWidget {
  const PanelLines({super.key, this.spacing = AraSpace.s4, required this.lines});

  final double spacing;
  final List<Widget> lines;

  @override
  Widget build(BuildContext context) => PhoneLook.of(context)
      ? PhoneLines(gap: AraSpace.s12, children: phoneGroups(lines))
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: spacing,
          children: lines,
        );
}

/// A column that gives a child without any height no [gap] and no hairline:
/// many of a panel's lines come and go by themselves.
class PhoneLines extends MultiChildRenderObjectWidget {
  const PhoneLines({
    super.key,
    this.gap = 0,
    this.line = false,
    required super.children,
  });

  final double gap;

  /// A hairline between the children.
  final bool line;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderLines(line ? 1 : gap, line ? AraColors.border : null);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderLines).set(
        line ? 1 : gap,
        line ? AraColors.border : null,
      );
}

class _LinesData extends ContainerBoxParentData<RenderBox> {}

class _RenderLines extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _LinesData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _LinesData> {
  _RenderLines(this._gap, this._line);

  double _gap;
  Color? _line;

  void set(double gap, Color? line) {
    if (gap != _gap) markNeedsLayout();
    if (line != _line) markNeedsPaint();
    _gap = gap;
    _line = line;
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _LinesData) child.parentData = _LinesData();
  }

  double _lay(double Function(RenderBox child, double y) height) {
    var y = 0.0;
    for (var c = firstChild; c != null; c = childAfter(c)) {
      final top = y == 0 ? 0.0 : y + _gap;
      final h = height(c, top);
      if (h > 0) y = top + h;
    }
    return y;
  }

  @override
  double computeMinIntrinsicWidth(double height) => _widest(
    (c) => c.getMinIntrinsicWidth(double.infinity),
  );

  @override
  double computeMaxIntrinsicWidth(double height) => _widest(
    (c) => c.getMaxIntrinsicWidth(double.infinity),
  );

  double _widest(double Function(RenderBox) width) {
    var w = 0.0;
    for (var c = firstChild; c != null; c = childAfter(c)) {
      w = math.max(w, width(c));
    }
    return w;
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _lay((c, _) => c.getMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _lay((c, _) => c.getMaxIntrinsicHeight(width));

  BoxConstraints _across(BoxConstraints box) => box.hasBoundedWidth
      ? BoxConstraints.tightFor(width: box.maxWidth)
      : const BoxConstraints();

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final across = _across(constraints);
    var w = 0.0;
    final h = _lay((c, _) {
      final size = c.getDryLayout(across);
      w = math.max(w, size.width);
      return size.height;
    });
    return constraints.constrain(Size(w, h));
  }

  @override
  void performLayout() {
    final across = _across(constraints);
    var w = 0.0;
    final h = _lay((c, y) {
      c.layout(across, parentUsesSize: true);
      (c.parentData! as _LinesData).offset = Offset(0, y);
      w = math.max(w, c.size.width);
      return c.size.height;
    });
    size = constraints.constrain(Size(w, h));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
    final line = _line;
    if (line == null) return;
    for (var c = firstChild; c != null; c = childAfter(c)) {
      final y = (c.parentData! as _LinesData).offset.dy;
      if (y == 0 || c.size.height == 0) continue;
      context.canvas.drawRect(
        Rect.fromLTWH(offset.dx, offset.dy + y - _gap, size.width, _gap),
        Paint()..color = line,
      );
    }
  }
}

/// [Padding] that is nothing around a child without any height.
class _Margin extends SingleChildRenderObjectWidget {
  const _Margin({required this.padding, required super.child});

  final EdgeInsets padding;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMargin(padding: padding);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderMargin).padding = padding;
}

class _RenderMargin extends RenderPadding {
  _RenderMargin({required super.padding});

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final all = super.computeDryLayout(constraints);
    return all.height <= padding.vertical
        ? constraints.constrain(Size(all.width, 0))
        : all;
  }

  @override
  double computeMinIntrinsicHeight(double width) => _bare(
    super.computeMinIntrinsicHeight(width),
  );

  @override
  double computeMaxIntrinsicHeight(double width) => _bare(
    super.computeMaxIntrinsicHeight(width),
  );

  double _bare(double h) => h <= padding.vertical ? 0 : h;

  @override
  void performLayout() {
    super.performLayout();
    if (child!.size.height == 0) {
      size = constraints.constrain(Size(size.width, 0));
    }
  }
}

/// A quiet sentence in a [PhoneGroup].
class PhoneNote extends StatelessWidget {
  const PhoneNote(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => PhoneCell(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    child: Text(text, style: kSimpleUnit.copyWith(color: color)),
  );
}

/// Readings in equal cells, the number over what it is, [columns] a row; fewer
/// as the text grows, so none is cut short.
class PhoneFacts extends StatelessWidget {
  const PhoneFacts({
    super.key,
    required this.facts,
    this.columns = 3,
    this.big = false,
  });

  /// (value, what it is).
  final List<(String, String)> facts;
  final int columns;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final across = scale > 1.3 ? (columns / scale).floor().clamp(1, columns) : columns;
    return Column(
      children: [
        for (var i = 0; i < facts.length; i += across) ...[
          if (i > 0) const Divider(height: 1, color: AraColors.border),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = i; j < i + across; j++) ...[
                  if (j > i)
                    const VerticalDivider(width: 1, color: AraColors.border),
                  Expanded(
                    child: j < facts.length
                        ? _cell(facts[j])
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _cell((String, String) fact) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              fact.$1,
              maxLines: 1,
              style: kPhoneText.copyWith(
                fontSize: big ? 24 : 18,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(fact.$2, style: kSimpleCaption),
        ],
      ),
    ),
  );
}

/// A panel's buttons at its foot: the last one is the main one and takes the
/// room the others leave. Where they don't fit side by side they stack, the
/// main one first.
class PhoneFoot extends StatelessWidget {
  const PhoneFoot({super.key, required this.children});

  final List<Widget> children;

  // A page over the main screen has the app's round buttons, not Simple's.
  static const _shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(AraRadius.container)),
  );

  /// The blue main button.
  static final main = FilledButton.styleFrom(
    backgroundColor: AraColors.selectionBg,
    foregroundColor: AraColors.selectionFg,
    minimumSize: const Size(44, 50),
    shape: _shape,
  );

  /// The quiet ones beside it.
  static final quiet = FilledButton.styleFrom(
    backgroundColor: AraColors.bgInput,
    foregroundColor: AraColors.textPrimary,
    minimumSize: const Size(44, 50),
    shape: _shape,
  );

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.textScalerOf(context).scale(1) > 1.3 &&
        children.length > 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AraSpace.s8,
        children: children.reversed.toList(),
      );
    }
    return Row(
      spacing: AraSpace.s8,
      children: [
        ...children.take(children.length - 1),
        if (children.isNotEmpty) Expanded(child: children.last),
      ],
    );
  }
}
