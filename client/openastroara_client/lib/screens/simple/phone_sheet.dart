import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../state/equipment/mount_home_ask_state.dart'
    show MountHomeAction, mountHomeAskProvider;
import '../../state/simple_mode_state.dart' show simpleOnComputerProvider;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/adaptive_controls.dart' show AdaptiveSlider;
import '../../widgets/equipment/mount_home_question.dart' show MountHomePlace;
import 'sideways_rows.dart' show WholeWords;
import 'simple_device_windows.dart' show SimpleWindowButton;
import 'simple_mount_home.dart' show SimpleMountHomeSwap;
import 'simple_shell.dart' show SimplePanel, SimpleSegments;

/// Whether the panels under it are laid out for a phone: rows in groups, the
/// panel's name on its [PhoneSheet] instead of in it (DESIGN.md "Simple Mode on
/// a phone"). The controls and what they do stay the same.
class PhoneLook extends InheritedWidget {
  const PhoneLook({
    super.key,
    this.sideways = false,
    this.columns = 1,
    required super.child,
  });

  /// Held sideways: rows are 44 px, the least a finger needs, for the height.
  final bool sideways;

  /// The columns that the groups under it may take side by side. What lays
  /// them out sets it back to one for what is inside a column.
  final int columns;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PhoneLook>() != null;

  static bool sidewaysOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PhoneLook>()?.sideways ??
      false;

  /// One at large text: a half-width column would cut its words.
  static int columnsOf(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(1) > 1.3
      ? 1
      : context.dependOnInheritedWidgetOfExactType<PhoneLook>()?.columns ?? 1;

  /// [child] in one column, whatever is around it.
  static Widget oneColumn(BuildContext context, Widget child) =>
      PhoneLook(sideways: sidewaysOf(context), child: child);

  @override
  bool updateShouldNotify(PhoneLook oldWidget) =>
      sideways != oldWidget.sideways || columns != oldWidget.columns;
}

/// A row's text on a phone's panel.
const kPhoneText = TextStyle(
  fontSize: 15,
  color: AraColors.textPrimary,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// The one frame of every panel on a phone, just above the deck or, sideways,
/// under the banner: its name, what it is about, a close button, then [child],
/// which scrolls itself ([PhoneSheetBody]) in the height that is left.
class PhoneSheet extends StatelessWidget {
  const PhoneSheet({
    super.key,
    required this.title,
    this.about,
    this.steps,
    this.columns = 1,
    this.onBack,
    this.onClose,
    this.closeKey = const Key('phone-sheet-close'),
    this.asks = const {},
    required this.child,
  });

  final String title;
  final Key closeKey;

  /// What is pressed in this panel, or on the bar for it, that may need "Is the
  /// mount at Home?" answered first: the question then takes the panel's place
  /// until it is.
  final Set<MountHomeAction> asks;

  /// Sideways, a routine's [PhoneSteps] in the header, in [about]'s place: a
  /// row of their own would take the height.
  final Widget? steps;

  /// Sideways, how many columns the groups may stand in ([PhoneLook.columns]).
  final int columns;

  /// One level up in the sheet; null on its first.
  final VoidCallback? onBack;

  /// Beside the title, at the right: a device's name, a state.
  final Widget? about;

  /// Null for a sheet that leaves by itself: no x.
  final VoidCallback? onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) => MountHomePlace(
    actions: asks,
    builder: (context, asked) => _sheet(
      context,
      title: asked == null ? title : context.l10n.homeAskTitle,
      about: asked == null ? about : null,
      steps: asked == null ? steps : null,
      onBack: asked == null ? onBack : null,
      // The x is the question's Cancel; the panel stays.
      onClose: asked == null
          ? onClose
          : ProviderScope.containerOf(
              context,
              listen: false,
            ).read(mountHomeAskProvider.notifier).cancel,
      child: SimpleMountHomeSwap(asked: asked, child: child),
    ),
  );

  Widget _sheet(
    BuildContext context, {
    required String title,
    required Widget? about,
    required Widget? steps,
    required VoidCallback? onBack,
    required VoidCallback? onClose,
    required Widget child,
  }) => SimplePanel(
    key: const Key('phone-sheet'),
    child: PhoneLook(
      sideways: phoneIsSideways(context),
      columns: phoneIsSideways(context) ? columns : 1,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PhoneSheetHeader(
            title: title,
            about: about,
            steps: steps,
            onBack: onBack,
            onClose: onClose,
            closeKey: closeKey,
          ),
          Flexible(child: child),
        ],
      ),
    ),
  );
}

/// The [SheetStep]s that are open in the sheets under it, the last in front.
class SheetSteps extends InheritedWidget {
  const SheetSteps({super.key, required this.open, required super.child});

  final List<State<SheetStep>> open;

  /// Closes the one in front; false when there is none.
  static bool close(List<State<SheetStep>> open) {
    final step = open.where((s) => s.widget.onClose != null).lastOrNull;
    step?.widget.onClose!();
    return step != null;
  }

  @override
  bool updateShouldNotify(SheetSteps old) => open != old.open;
}

/// A small sheet over a sheet, or a form in its place: Escape closes it first,
/// with [onClose], as its own button does. Null while it is not open.
class SheetStep extends StatefulWidget {
  const SheetStep({super.key, required this.onClose, required this.child});

  final VoidCallback? onClose;
  final Widget child;

  @override
  State<SheetStep> createState() => _SheetStepState();
}

class _SheetStepState extends State<SheetStep> {
  List<State<SheetStep>>? _open;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _open?.remove(this);
    _open = context.dependOnInheritedWidgetOfExactType<SheetSteps>()?.open
      ?..add(this);
  }

  @override
  void dispose() {
    _open?.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Whether Simple's sideways layout shows: on a phone or a tablet held
/// sideways, and always on a computer, however high its window is.
bool phoneIsSideways(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.width >= size.height ||
      ProviderScope.containerOf(
        context,
        listen: false,
      ).read(simpleOnComputerProvider);
}

/// A sheet's top row. The title keeps most of the room; [about] shortens.
class PhoneSheetHeader extends StatelessWidget {
  const PhoneSheetHeader({
    super.key,
    required this.title,
    this.about,
    this.steps,
    this.onBack,
    this.onClose,
    this.closeKey = const Key('phone-sheet-close'),
  });

  final String title;
  final Key closeKey;
  final Widget? about;
  final Widget? steps;
  final VoidCallback? onBack;
  final VoidCallback? onClose;

  /// Its height sideways at 1x text, and how far right the title starts.
  static const double sidewaysHeight = 44;

  static final titleStyle = kSimpleHeading.copyWith(
    fontSize: 18,
    fontWeight: FontWeight.w700,
  );

  @override
  Widget build(BuildContext context) {
    final name = Text(
      title,
      key: const Key('phone-sheet-title'),
      style: titleStyle,
    );
    return Padding(
    padding: EdgeInsets.fromLTRB(
      onBack == null ? AraSpace.s16 : AraSpace.s4,
      phoneIsSideways(context) ? 0 : AraSpace.s4,
      AraSpace.s4,
      phoneIsSideways(context) ? 0 : AraSpace.s4,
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
        if (steps != null) ...[
          Semantics(
            header: true,
            child: name,
          ),
          if (PhoneHeaderSlot.of(context)?.message case final message?)
            ConstrainedBox(
              // Its count alone: the steps need the rest.
              constraints: BoxConstraints(
                maxWidth: PhoneHeaderSlot.countWidth(context),
              ),
              child: message,
            )
          else
            const SizedBox(width: AraSpace.s8),
          Expanded(child: steps!),
        ] else Expanded(
          child: _Sides(
            main: _HeaderMain(
              title: Semantics(
                header: true,
                child: phoneIsSideways(context)
                    ? WholeWords(child: name)
                    : name,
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
          key: closeKey,
          // The shutdown window is above the Navigator, where none can show.
          tooltip: Overlay.maybeOf(context) == null
              ? null
              : MaterialLocalizations.of(context).closeButtonTooltip,
          onPressed: onClose,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          icon: DecoratedBox(
            decoration: const BoxDecoration(
              color: AraColors.bgInput,
              shape: BoxShape.circle,
            ),
            child: SizedBox.square(
              dimension: 30,
              child: Icon(
                Icons.close,
                size: 18,
                color: AraColors.textPrimary,
                semanticLabel: Overlay.maybeOf(context) == null
                    ? MaterialLocalizations.of(context).closeButtonTooltip
                    : null,
              ),
            ),
          ),
        ),
      ],
    ),
  );
  }
}

/// Sideways, the shell's messages for the header of the one panel that covers
/// their place, and how much room that header has for them.
class PhoneHeaderSlot extends InheritedWidget {
  const PhoneHeaderSlot({
    super.key,
    this.on = true,
    this.message,
    this.typing = false,
    required this.onRoom,
    required super.child,
  });

  /// Off a sideways phone the headers know nothing of it.
  final bool on;

  final Widget? message;

  /// The on-screen keyboard is up; the Scaffold around the panels hides that
  /// from them.
  final bool typing;
  final ValueChanged<double> onRoom;

  /// Null outside a sideways phone's shell, and in a panel that waits hidden
  /// under another one: the messages have one place.
  static PhoneHeaderSlot? of(BuildContext context) {
    final slot = context.dependOnInheritedWidgetOfExactType<PhoneHeaderSlot>();
    return slot != null && slot.on && Visibility.of(context) ? slot : null;
  }

  static bool typingIn(BuildContext context) {
    final slot = context.dependOnInheritedWidgetOfExactType<PhoneHeaderSlot>();
    return slot != null && slot.on && slot.typing;
  }

  static double countWidth(BuildContext context) =>
      96 * MediaQuery.textScalerOf(context).scale(1).clamp(1, 2);

  @override
  bool updateShouldNotify(PhoneHeaderSlot old) => true;
}

/// A header's title, and after it the room for a message.
class _HeaderMain extends StatelessWidget {
  const _HeaderMain({required this.title});

  final Widget title;

  @override
  Widget build(BuildContext context) {
    final slot = PhoneHeaderSlot.of(context);
    if (slot == null) return title;
    return LayoutBuilder(
      builder: (context, box) => Row(
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth),
            child: title,
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, room) {
                slot.onRoom(math.max(0, room.maxWidth - AraSpace.s12));
                if (slot.message == null || room.maxWidth < 60) {
                  return const SizedBox.shrink();
                }
                final least = PhoneHeaderSlot.countWidth(context);
                return Padding(
                  padding: const EdgeInsets.only(left: AraSpace.s12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    heightFactor: 1,
                    // Large text beside a long name: smaller, never cut.
                    child: room.maxWidth - AraSpace.s12 < least
                        ? FittedBox(
                            fit: BoxFit.scaleDown,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: least),
                              child: slot.message,
                            ),
                          )
                        : slot.message,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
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
    return LayoutBuilder(builder: _body);
  }

  Widget _body(BuildContext context, BoxConstraints room) {
    // Typing in a short window: the buttons scroll with the rest, or the field
    // would have no room. The same with large text on a very small phone, where
    // they would stand over the deck.
    final typing =
        MediaQuery.viewInsetsOf(context).bottom > 0 ||
        PhoneHeaderSlot.typingIn(context);
    final pinned =
        foot != null &&
        !typing &&
        room.maxHeight >= 22 + MediaQuery.textScalerOf(context).scale(60);
    final sideways = PhoneLook.sidewaysOf(context);
    final gap = sideways ? AraSpace.s8 : AraSpace.s12;
    // A lone child that has groups of its own puts them side by side itself.
    final columns = children.length > 1 ? PhoneLook.columnsOf(context) : 1;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            controller: controller,
            padding: EdgeInsets.fromLTRB(gap, 0, gap, pinned ? 0 : gap),
            child: columns > 1
                ? PhoneLines(
                    gap: gap,
                    children: [
                      PhoneColumns(columns: columns, children: children),
                      if (foot != null && !pinned) foot!,
                    ],
                  )
                : PhoneLines(
                    gap: gap,
                    children: [...children, if (foot != null && !pinned) foot!],
                  ),
          ),
        ),
        if (pinned)
          Padding(
            padding: EdgeInsets.fromLTRB(gap, sideways ? gap : 10, gap, gap),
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
    this.picked,
    this.onTap,
  }) : assert(picked != true || onTap == null, 'the list takes the tap');

  final String label;
  final String? sub;
  final String? value;
  final Color valueColor;
  final Widget? trailing;
  final Widget? leading;
  final bool chevron;

  /// Can't be used now; [sub] says why.
  final bool dim;

  /// One of a list to choose from, picked or not: in the colours that the
  /// segments of a choice have. Null: no choice.
  final bool? picked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = dim
        ? AraColors.textDisabled
        : switch (picked) {
            true => AraColors.selectionFg,
            false => AraColors.textSecondary,
            null => null,
          };
    final name = Text(label, style: kPhoneText.copyWith(color: color));
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PhoneLook.sidewaysOf(context) ? WholeWords(child: name) : name,
        if (sub != null)
          Text(
            sub!,
            style: kSimpleUnit.copyWith(
              color: picked ?? false ? AraColors.selectionFg : null,
            ),
          ),
      ],
    );
    final leads = onTap != null && chevron;
    final row = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: PhoneLook.sidewaysOf(context) ? 44 : 50,
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          14,
          trailing == null ? 6 : 3,
          // A control has its own room at the right, a chevron has none.
          trailing == null || leads ? 14 : 6,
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
            if (leads)
              const Icon(
                Icons.chevron_right,
                size: 20,
                color: AraColors.textTertiary,
              ),
          ],
        ),
      ),
    );
    if (picked ?? false) return Ink(color: AraColors.selectionBg, child: row);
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
            Flexible(
              child: Text(
                word,
                key: Key('$id-${on ? 'off' : onId}'),
                style: kPhoneText.copyWith(color: AraColors.textSecondary),
              ),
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
  const PhoneCell.choice({super.key, required this.child})
    : padding = const EdgeInsets.all(3);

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

/// A heading among a panel's lines: the next group's ([phoneGroups]).
class PanelHead extends StatelessWidget {
  const PanelHead(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) =>
      Semantics(header: true, child: Text(text, style: AraText.section));
}

/// A caption in capitals ("RECENT") in the letters of a heading ("Recent").
String phoneWords(String text) => text == text.toUpperCase()
    ? text[0] + text.substring(1).toLowerCase()
    : text;

/// A panel's [lines] in groups, a [Divider] or a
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
        // A caption in capitals reads as words here.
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

/// The buttons at a panel's end, which its sheet keeps in view at its foot
/// ([PanelFrame]).
class PanelFoot extends StatelessWidget {
  const PanelFoot({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// A mode's panel: its sheet's body, [lines] in groups ([phoneGroups]).
class PanelFrame extends StatelessWidget {
  const PanelFrame({super.key, required this.lines});

  final List<Widget> lines;

  @override
  Widget build(BuildContext context) => PhoneSheetBody(
    foot: lines.whereType<PanelFoot>().lastOrNull,
    children: phoneGroups([
      for (final line in lines)
        if (line is! PanelFoot) line,
    ]),
  );
}

/// Where a routine stands, over its panel or in its header: the steps in a
/// row, the ones behind green, or amber when skipped, the current one lit. A
/// screen reader says which is which.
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

  TextStyle _style(int i) => kSimpleUnit.copyWith(
    fontSize: AraFontSize.simpleCaption,
    fontWeight: i == current ? FontWeight.w600 : null,
    color: i == current ? AraColors.textPrimary : null,
  );

  String _said(AppLocalizations l10n, int i) => i == current
      ? l10n.simplePreflightStepCurrent(steps[i])
      : i > current
      ? l10n.simplePreflightStepNext(steps[i])
      : skipped.contains(i)
      ? l10n.simplePreflightStepSkipped(steps[i])
      : l10n.simplePreflightStepDone(steps[i]);

  /// Whether a word of a name is wider than its [room].
  bool _breaks(BuildContext context, double room) {
    for (final (i, step) in steps.indexed) {
      final words = TextPainter(
        text: TextSpan(
          text: step,
          style: DefaultTextStyle.of(context).style.merge(_style(i)),
        ),
        textScaler: MediaQuery.textScalerOf(context),
        textDirection: Directionality.of(context),
      )..layout();
      final widest = words.minIntrinsicWidth;
      words.dispose();
      if (widest > room) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => phoneIsSideways(context)
      ? LayoutBuilder(
          builder: (context, box) =>
              _breaks(
                context,
                (box.maxWidth - AraSpace.s4 * (steps.length - 1)) /
                    steps.length,
              )
              // Large text beside a title: the bars, and the name of the step
              // under way across them.
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _row(context, sideways: true, named: false),
                    // Its bar says it already.
                    if (current < steps.length)
                      ExcludeSemantics(
                        child: Text(steps[current], style: _style(current)),
                      ),
                  ],
                )
              : _row(context, sideways: true),
        )
      : _row(context);

  Widget _row(
    BuildContext context, {
    bool sideways = false,
    bool named = true,
  }) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: AraSpace.s4,
    children: [
      for (final (i, step) in steps.indexed)
        Expanded(
          child: Semantics(
            container: true,
            selected: i == current,
            label: _said(context.l10n, i),
            excludeSemantics: true,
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
                        ? AraColors.accentInfo
                        : AraColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                if (named)
                  Text(
                    step,
                    // Sideways they are in the header, after its name.
                    textAlign: sideways ? TextAlign.start : TextAlign.center,
                    style: _style(i),
                  ),
              ],
            ),
          ),
        ),
    ],
  );
}

/// [lines] one under the other, in groups ([phoneGroups]).
class PanelLines extends StatelessWidget {
  const PanelLines({super.key, required this.lines});

  final List<Widget> lines;

  @override
  Widget build(BuildContext context) {
    final groups = phoneGroups(lines);
    final gap = PhoneLook.sidewaysOf(context) ? AraSpace.s8 : AraSpace.s12;
    final columns = groups.length > 1 ? PhoneLook.columnsOf(context) : 1;
    return columns > 1
        ? PhoneColumns(columns: columns, children: groups)
        : PhoneLines(gap: gap, children: groups);
  }
}

/// A sideways panel's groups in [columns] side by side, in their order: the
/// first ones fill the first column, and the split is the one that leaves the
/// panel lowest. A group without any height takes no gap, as in [PhoneLines].
class PhoneColumns extends StatelessWidget {
  const PhoneColumns({super.key, required this.columns, required this.children});

  final int columns;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => PhoneLook.oneColumn(
    context,
    _Columns(columns: columns, gap: AraSpace.s8, children: children),
  );
}

/// Two parts of a sideways panel beside each other whatever their heights: a
/// drawn control, and the rows it goes with. In one column, [left] on top.
class PhoneSplit extends StatelessWidget {
  const PhoneSplit({
    super.key,
    required this.left,
    required this.right,
    this.leftFlex = 1,
    this.rightFlex = 1,
  });

  final List<Widget> left;
  final List<Widget> right;
  final int leftFlex;
  final int rightFlex;

  @override
  Widget build(BuildContext context) {
    final gap = PhoneLook.sidewaysOf(context) ? AraSpace.s8 : AraSpace.s12;
    if (PhoneLook.columnsOf(context) < 2) {
      return PhoneLines(gap: gap, children: [...left, ...right]);
    }
    return PhoneLook.oneColumn(
      context,
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: gap,
        children: [
          Expanded(flex: leftFlex, child: PhoneLines(gap: gap, children: left)),
          Expanded(
            flex: rightFlex,
            child: PhoneLines(gap: gap, children: right),
          ),
        ],
      ),
    );
  }
}

class _Columns extends MultiChildRenderObjectWidget {
  const _Columns({
    required this.columns,
    required this.gap,
    required super.children,
  });

  final int columns;
  final double gap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderColumns(columns, gap);

  @override
  void updateRenderObject(BuildContext context, _RenderColumns renderObject) =>
      renderObject.set(columns, gap);
}

class _RenderColumns extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _LinesData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _LinesData> {
  _RenderColumns(this._columns, this._gap);

  int _columns;
  double _gap;

  void set(int columns, double gap) {
    if (columns == _columns && gap == _gap) return;
    _columns = columns;
    _gap = gap;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _LinesData) child.parentData = _LinesData();
  }

  double _across(double width) => (width - _gap * (_columns - 1)) / _columns;

  /// Each child's column and top for these [heights], and the height of all.
  (List<(int, double)>, double) _place(List<double> heights) {
    // How many columns it takes with none higher than [most].
    (List<(int, double)>, int) fill(double most) {
      final at = <(int, double)>[];
      var column = 0;
      var y = 0.0;
      for (final h in heights) {
        if (h == 0) {
          at.add((column, y));
          continue;
        }
        var top = y == 0 ? 0.0 : y + _gap;
        if (y > 0 && top + h > most + 0.01) {
          column++;
          top = 0;
        }
        at.add((column, top));
        y = top + h;
      }
      return (at, column + 1);
    }

    // The best height is that of some run of neighbours.
    final runs = <double>{0};
    for (var i = 0; i < heights.length; i++) {
      var y = 0.0;
      for (var j = i; j < heights.length; j++) {
        if (heights[j] == 0) continue;
        y += (y == 0 ? 0 : _gap) + heights[j];
        runs.add(y);
      }
    }
    final tallest = heights.fold(0.0, math.max);
    for (final most in runs.toList()..sort()) {
      if (most < tallest) continue;
      final (at, used) = fill(most);
      if (used <= _columns) return (at, most);
    }
    return (fill(double.infinity).$1, runs.fold(0.0, math.max));
  }

  List<double> _heights(double Function(RenderBox child) height) => [
    for (var c = firstChild; c != null; c = childAfter(c)) height(c),
  ];

  @override
  double computeMinIntrinsicWidth(double height) =>
      _heights((c) => c.getMinIntrinsicWidth(double.infinity))
              .fold(0.0, math.max) *
          _columns +
      _gap * (_columns - 1);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _heights((c) => c.getMaxIntrinsicWidth(double.infinity))
              .fold(0.0, math.max) *
          _columns +
      _gap * (_columns - 1);

  @override
  double computeMinIntrinsicHeight(double width) =>
      _place(_heights((c) => c.getMinIntrinsicHeight(_across(width)))).$2;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _place(_heights((c) => c.getMaxIntrinsicHeight(_across(width)))).$2;

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final box = BoxConstraints.tightFor(width: _across(constraints.maxWidth));
    return constraints.constrain(
      Size(
        constraints.maxWidth,
        _place(_heights((c) => c.getDryLayout(box).height)).$2,
      ),
    );
  }

  @override
  void performLayout() {
    final across = _across(constraints.maxWidth);
    final box = BoxConstraints.tightFor(width: across);
    final (at, height) = _place(
      _heights((c) {
        c.layout(box, parentUsesSize: true);
        return c.size.height;
      }),
    );
    var i = 0;
    for (var c = firstChild; c != null; c = childAfter(c)) {
      final (column, top) = at[i++];
      (c.parentData! as _LinesData).offset = Offset(
        column * (across + _gap),
        top,
      );
    }
    size = constraints.constrain(Size(constraints.maxWidth, height));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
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
    this.colors = const [],
    this.columns = 3,
    this.big = false,
  });

  /// (value, what it is).
  final List<(String, String)> facts;

  /// The colours of the values, in the order of [facts].
  final List<Color?> colors;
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
                        ? _cell(
                            facts[j],
                            PhoneLook.sidewaysOf(context) ? 6 : 10,
                            colors.elementAtOrNull(j),
                          )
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

  Widget _cell((String, String) fact, double above, Color? color) =>
      MergeSemantics(
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: above),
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
                color: color,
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

  /// The colours of Simple's buttons, upright and sideways: a panel's one main
  /// button is blue, the others are grey with a hairline around them, or their
  /// end would not show on a tile. Its theme gives them to every
  /// [FilledButton] and [OutlinedButton] without a style of its own.
  static final mainColors = FilledButton.styleFrom(
    backgroundColor: AraColors.selectionBg,
    foregroundColor: AraColors.selectionFg,
  );
  static final quietColors = FilledButton.styleFrom(
    backgroundColor: AraColors.bgInput,
    foregroundColor: AraColors.textPrimary,
    side: quietEdge,
  );
  static const quietEdge = BorderSide(color: AraColors.border);

  static const _size = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size(44, 50)),
    shape: WidgetStatePropertyAll(_shape),
  );

  /// The blue main button of a foot, and the quiet ones beside it.
  static final main = mainColors.merge(_size);
  static final quiet = quietColors.merge(_size);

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
