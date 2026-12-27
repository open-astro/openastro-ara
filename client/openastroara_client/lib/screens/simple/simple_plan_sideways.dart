import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/sequence/imaging_run_body.dart' show FilterPlanStep;
import '../../state/album/album_art.dart' show albumManifestProvider;
import '../../state/album/album_matching.dart' show skyPickArt;
import '../../state/equipment/camera_state.dart';
import '../../state/sky_atlas/dso_catalog_state.dart'
    show bundledCatalogProvider;
import '../../state/sky_atlas/planetarium_selection_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/adaptive_controls.dart' show AdaptiveSlider;
import '../../widgets/sky_atlas/target_preview.dart' show surveyPicture;
import 'companion_portrait_shell.dart' show kSidewaysBodyLeast;
import 'phone_sheet.dart';
import 'sideways_rows.dart' show WholeWords;
import 'simple_shell.dart' show SimpleSegment, simpleArtCredit;

/// Plan on a phone held sideways: the parts that only that layout has. What
/// they show and do comes from simple_plan_panel.dart, as upright.

/// Less height than this, buttons and all: a keyboard is up. The window has
/// made way for it, so the insets say nothing.
const double _kTight = 170;

/// The gap between a sideways panel's parts.
const double _gap = AraSpace.s8;

/// Under this much room at 1x text the picture is a narrow strip, so the rows
/// beside it keep their words whole.
const double _kRoomy = 640;
const double _kStrip = 82;

/// The most height Plan's body takes sideways at 1x text, its buttons included.
const double _kBody = 440;

/// The body of Plan sideways, as high as a phone's room; in a tall window as
/// high as its rows, up to [_kBody]: [picture] down the left, [columns] beside
/// it, [foot] in view under them, and [over], a small sheet on top of it all.
/// At large text one column, the picture on top, as high as the window has.
class SideLayout extends StatelessWidget {
  const SideLayout({
    super.key,
    this.top = const [],
    this.share = 0,
    this.picture,
    required this.columns,
    this.flex = const [],
    required this.foot,
    this.over,
    this.onCloseOver,
  });

  /// Over the columns, all the way across: what went wrong.
  final List<Widget> top;

  /// The part of the width that [picture] takes, where there is room.
  final double share;

  /// Built narrow or not; null for none.
  final Widget Function(bool narrow)? picture;
  final List<Widget> columns;
  final List<int> flex;
  final Widget foot;

  /// A [SideOver]; a tap beside it is [onCloseOver].
  final Widget? over;
  final VoidCallback? onCloseOver;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: PhoneLook.columnsOf(context) < 2
          ? double.infinity
          : MediaQuery.textScalerOf(context).scale(_kBody),
    ),
    child: LayoutBuilder(
      // Typing in what the keyboard leaves: the buttons scroll with the rest.
      builder: (context, room) => _pane(context, room.maxHeight < _kTight),
    ),
  );

  Widget _pane(BuildContext context, bool typing) {
    final covered = over != null;
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: LayoutBuilder(
            builder: (context, room) => _body(context, room, typing, covered),
          ),
        ),
        if (!typing) Padding(padding: const EdgeInsets.all(_gap), child: foot),
      ],
    );
    return Stack(
      fit: StackFit.passthrough,
      // The shade reaches up over the sheet's header.
      clipBehavior: Clip.none,
      children: [
        ExcludeSemantics(
          excluding: covered,
          child: ExcludeFocus(excluding: covered, child: body),
        ),
        if (over case final over?) ...[
          Positioned(
            left: 0,
            right: 0,
            top: -200,
            bottom: 0,
            child: GestureDetector(
              key: const Key('side-over-shade'),
              behavior: HitTestBehavior.opaque,
              onTap: onCloseOver,
              child: const ColoredBox(color: AraColors.dialogScrim),
            ),
          ),
          // It takes all the height there is, for its rows.
          Positioned.fill(
            child: Align(alignment: Alignment.bottomRight, child: over),
          ),
        ],
      ],
    );
  }

  Widget _body(
    BuildContext context,
    BoxConstraints room,
    bool typing,
    bool covered,
  ) {
    final picture = this.picture;
    final one = PhoneLook.columnsOf(context) < 2;
    final scaler = MediaQuery.textScalerOf(context);
    final width = room.maxWidth - _gap * 2;
    final narrow = share < 0.4 && width / scaler.scale(1) < _kRoomy;
    final left = narrow ? _kStrip : (width * share).roundToDouble();
    // Over the keyboard there is only room for what is typed.
    final beside = !one && picture != null && !typing;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Container(
          constraints: BoxConstraints(
            minHeight: covered
                // More than the rows take, for the sheet on them; one column is
                // that high by itself.
                ? math.min(
                    room.maxHeight,
                    scaler.scale(one ? kSidewaysBodyLeast : _kBody),
                  )
                : math.min(room.maxHeight, kSidewaysBodyLeast),
          ),
          padding: EdgeInsets.only(
            left: beside ? left + _gap * 2 : _gap,
            right: _gap,
          ),
          child: SingleChildScrollView(
            child: PhoneLines(
              gap: _gap,
              children: [
                ...top,
                if (one) ...[
                  if (picture != null)
                    SizedBox(height: scaler.scale(96), child: picture(false)),
                  ...columns,
                ] else
                  PhoneLook.oneColumn(
                    context,
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: _gap,
                      children: [
                        for (final (i, column) in columns.indexed)
                          Expanded(
                            flex: i < flex.length ? flex[i] : 1,
                            child: column,
                          ),
                      ],
                    ),
                  ),
                if (typing) foot,
              ],
            ),
          ),
        ),
        // It stays while the rows beside it scroll.
        if (beside)
          Positioned(
            left: _gap,
            top: 0,
            bottom: 0,
            width: left,
            child: picture(narrow),
          ),
      ],
    );
  }
}

/// How wide [words] are on one line.
double _wide(BuildContext context, String words, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(
      text: words,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// One line of the foot's note, the first of [texts] that has room beside the
/// buttons: a second line would take height from the rows.
class SideFootLine extends StatelessWidget {
  const SideFootLine({super.key, required this.texts, required this.style});

  final List<String> texts;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(
        texts.firstWhere(
          (text) => _wide(context, text, style) <= room.maxWidth,
          orElse: () => texts.last,
        ),
        style: style,
      ),
    ),
  );
}

/// A line of the middle column: an icon, what it opens, and how much there is
/// of it, [short] where [value] would break the words.
class SideRow extends StatelessWidget {
  const SideRow({
    super.key,
    required this.icon,
    required this.label,
    this.value,
    this.short,
    this.chevron = true,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String? value;
  final String? short;
  final bool chevron;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: EdgeInsets.only(left: 14, right: chevron ? 8 : 0),
          child: Row(
            children: [
              Icon(icon, size: 20, color: AraColors.textSecondary),
              const SizedBox(width: 10),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, room) {
                    double wide(String s) => _wide(context, s, kPhoneText);
                    final said =
                        value == null ||
                            wide(label) + wide(value!) + 6 <= room.maxWidth
                        ? value
                        : short;
                    return Row(
                      spacing: 5,
                      children: [
                        Expanded(child: Text(label, style: kPhoneText)),
                        if (said != null)
                          Text(
                            said,
                            style: kPhoneText.copyWith(
                              color: AraColors.textSecondary,
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
              if (chevron)
                const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AraColors.textTertiary,
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A small sheet over Plan sideways, in its bottom right corner: the queue,
/// the options, a filter's frames, the search. Its rows scroll; [foot] stays.
class SideOver extends StatelessWidget {
  const SideOver({
    super.key,
    this.title,
    this.field,
    this.about,
    this.action,
    required this.width,
    this.columns = 1,
    this.lead,
    required this.children,
    this.foot,
    required this.onClose,
  }) : assert(title != null || field != null);

  final String? title;

  /// In the title's place: the field that is typed in, so that it stays in
  /// view over the keyboard.
  final Widget? field;
  final String? about;

  /// A way on beside the ×.
  final Widget? action;

  /// At 1x text.
  final double width;
  final int columns;

  /// Over the columns, all the way across.
  final Widget? lead;
  final List<Widget> children;
  final Widget? foot;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => SheetStep(
    onClose: onClose,
    child: LayoutBuilder(
      builder: (context, room) => _sheet(context, room.maxHeight < _kTight),
    ),
  );

  Widget _sheet(BuildContext context, bool typing) {
    final pinned = foot != null && !typing;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.textScalerOf(context).scale(width),
      ),
      child: Material(
        color: AraColors.bgPrimary,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: AraColors.border),
          borderRadius: BorderRadius.circular(AraRadius.pill),
        ),
        clipBehavior: Clip.antiAlias,
        child: PhoneLook(
          sideways: true,
          columns: columns,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The buttons close it too, and the fields need the room.
              if (!typing || field != null || foot == null) _header(context),
              Flexible(
                key: const ValueKey('rows'),
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(_gap, 0, _gap, pinned ? 0 : _gap),
                  child: PhoneLines(
                    gap: _gap,
                    children: [
                      ?lead,
                      PanelLines(
                        key: const ValueKey('lines'),
                        lines: children,
                      ),
                      if (foot != null && !pinned) foot!,
                    ],
                  ),
                ),
              ),
              if (pinned)
                Padding(padding: const EdgeInsets.all(_gap), child: foot),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) => Padding(
    padding: field == null
        ? const EdgeInsets.only(left: AraSpace.s16)
        : const EdgeInsets.fromLTRB(_gap, _gap, 0, _gap),
    child: Row(
      spacing: AraSpace.s8,
      children: [
        Expanded(
          child:
              field ??
              Semantics(
                header: true,
                child: Text(title!, style: PhoneSheetHeader.titleStyle),
              ),
        ),
        if (about != null) Text(about!, style: kSimpleUnit),
        ?action,
        SizedBox.square(
          dimension: 44,
          child: IconButton(
            key: const Key('side-over-close'),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: onClose,
            padding: EdgeInsets.zero,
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
        ),
      ],
    ),
  );
}

/// The one foot row: [note] at the left, the [buttons] at the right, the last
/// one the main one. At [large] text the buttons share the row and the note is
/// up to the panel.
class SideFoot extends StatelessWidget {
  const SideFoot({
    super.key,
    this.note,
    this.wide = false,
    required this.buttons,
  });

  /// Without a [note]: the main button takes the room the others leave.
  final bool wide;

  final Widget? note;
  final List<Widget> buttons;

  /// The buttons' heights are the row's: 44 px, not the 50 of upright.
  static final main = PhoneFoot.main.copyWith(
    minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
    padding: _pad,
  );
  static final quiet = PhoneFoot.quiet.copyWith(
    minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
    padding: _pad,
  );
  static bool large(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(1) > 1.3;

  static const _pad = WidgetStatePropertyAll<EdgeInsetsGeometry>(
    EdgeInsets.symmetric(horizontal: AraSpace.s16, vertical: AraSpace.s4),
  );

  @override
  Widget build(BuildContext context) {
    if (!large(context)) {
      return Row(
        spacing: _gap,
        children: wide
            ? [
                ...buttons.take(buttons.length - 1),
                Expanded(child: buttons.last),
              ]
            : [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: AraSpace.s4),
                    child: note,
                  ),
                ),
                ...buttons,
              ],
      );
    }
    return Row(
      spacing: _gap,
      children: [for (final b in buttons) Expanded(child: b)],
    );
  }
}

/// A setting's name and the few values it mostly has, side by side on one row.
/// Keys read '[id]-value'.
class SideChoice<T> extends StatelessWidget {
  const SideChoice({
    super.key,
    required this.id,
    required this.label,
    required this.options,
    required this.selected,
    required this.onPick,
  });

  final String id;
  final String label;

  /// (value, label, id).
  final List<(T, String, String)> options;
  final T? selected;
  final ValueChanged<T>? onPick;

  @override
  Widget build(BuildContext context) {
    final values = DecoratedBox(
      decoration: BoxDecoration(
        color: AraColors.tileFill,
        borderRadius: BorderRadius.circular(AraRadius.pill),
      ),
      // Not a Row: very large text needs a second line on a small phone.
      child: Wrap(
        children: [
          for (final (value, text, name) in options)
            // As wide as its text: a segment fills the width it may have.
            IntrinsicWidth(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 44),
                child: SimpleSegment(
                  key: Key('$id-$name'),
                  label: text,
                  group: label,
                  selected: value == selected,
                  radius: AraRadius.pill,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  onTap: onPick == null || value == selected
                      ? null
                      : () => onPick!(value),
                ),
              ),
            ),
        ],
      ),
    );
    final name = Padding(
      padding: const EdgeInsets.only(left: 14, right: AraSpace.s4),
      child: ExcludeSemantics(
        child: WholeWords(child: Text(label, style: kPhoneText)),
      ),
    );
    // Large text: the values go under the name, or it would be cut.
    if (SideFoot.large(context)) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AraSpace.s4),
        child: OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          children: [name, values],
        ),
      );
    }
    return Row(children: [Expanded(child: name), values]);
  }
}

/// The plan's gain on one row, its slider between its name and its number.
/// The same range and steps as `SimpleGainSlider`, which takes two rows.
class SideGain extends ConsumerStatefulWidget {
  const SideGain({
    super.key,
    required this.id,
    required this.value,
    required this.onSet,
  });

  final String id;
  final int value;
  final ValueChanged<int> onSet;

  @override
  ConsumerState<SideGain> createState() => _SideGainState();
}

class _SideGainState extends ConsumerState<SideGain> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final caps = ref.watch(cameraStatusProvider).value?.capabilities;
    final named = caps?.gains ?? const <String>[];
    final lo = named.isNotEmpty ? 0 : caps?.minGain ?? 0;
    final reported = caps?.maxGain ?? 0;
    final hi = named.isNotEmpty
        ? named.length - 1
        : (reported > 0 ? reported : 300);
    final gain = _drag?.round() ?? widget.value;
    String text(int g) =>
        named.isNotEmpty && g >= 0 && g < named.length ? named[g] : '$g';
    double snap(double v) =>
        named.isNotEmpty ? v : ((v / 10).round() * 10).clamp(lo, hi).toDouble();
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            ExcludeSemantics(
              child: Text(context.l10n.deviceGain, style: kPhoneText),
            ),
            Expanded(
              child: SizedBox(
                height: 44,
                child: Semantics(
                  label: context.l10n.deviceGain,
                  child: AdaptiveSlider(
                    key: Key(widget.id),
                    min: lo.toDouble(),
                    max: hi.toDouble(),
                    divisions: hi > lo ? hi - lo : null,
                    value: gain.clamp(lo, hi).toDouble(),
                    label: text(gain),
                    onChanged: (v) => setState(() => _drag = snap(v)),
                    onChangeEnd: (v) {
                      setState(() => _drag = null);
                      widget.onSet(snap(v).round());
                    },
                  ),
                ),
              ),
            ),
            // As wide as three digits, so the slider does not jump.
            ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: MediaQuery.textScalerOf(context).scale(27),
              ),
              child: Text(
                text(gain),
                textAlign: TextAlign.right,
                style: kPhoneText.copyWith(color: AraColors.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The four sub lengths to choose from beside "Seconds", around [seconds]: it
/// is always one of them. The others are a row further. Pure — unit-tested.
List<double> sideSeconds(double seconds) {
  const usual = [60.0, 120.0, 180.0, 300.0];
  if (usual.contains(seconds)) return usual;
  const all = [1, 2, 3, 5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 240, 300, 600];
  final others = [for (final s in all) s.toDouble()]..remove(seconds);
  others.sort(
    (a, b) => (math.log(a / seconds)).abs().compareTo(
      (math.log(b / seconds)).abs(),
    ),
  );
  return [seconds, ...others.take(3)]..sort();
}

/// "120", "0.5": a sub length without its unit.
String sideSecondsText(AppLocalizations l10n, double seconds) =>
    seconds == seconds.roundToDouble()
    ? seconds.toStringAsFixed(0)
    : l10n.decimalSign('$seconds');

/// The filters of a plan in a word: "L", "L R G B", "Ha OIII SII", or the
/// first and how many more where that is too long. Pure — unit-tested.
String sideFilters(List<FilterPlanStep> steps) {
  final names = [
    for (final s in steps)
      if (s.filterName.isNotEmpty) s.filterName,
  ];
  final all = names.join(' ');
  return all.length <= 12 || names.length < 2
      ? all
      : '${names.first} +${names.length - 1}';
}

/// A target's picture filling its place, its words at the foot over a shade:
/// its Album Art, else the survey's cutout, else a drawn placeholder, as
/// `SimpleTargetPicture`. Null [sel]: nothing picked, the placeholder.
class SideTargetPicture extends ConsumerWidget {
  const SideTargetPicture({
    super.key,
    required this.id,
    required this.sel,
    required this.words,
  });

  /// Names the keys: '[id]-art', '[id]-survey'.
  final String id;
  final PlanetariumSelection? sel;
  final Widget words;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sel = this.sel;
    final manifest = ref.watch(albumManifestProvider).value;
    final catalog = ref.watch(bundledCatalogProvider).value;
    final art = sel == null || manifest == null || catalog == null
        ? null
        : skyPickArt(sel.designations, sel.name, catalog, manifest);
    final survey = sel == null || art != null ? null : surveyPicture(ref, sel);
    final Widget picture = art != null
        ? Image.asset(
            art.asset!,
            key: Key('$id-art'),
            fit: BoxFit.cover,
            cacheWidth: 900, // the widest place at 3x
            errorBuilder: (_, _, _) => const SizedBox.expand(),
          )
        : survey != null
        ? Image.memory(
            survey,
            key: Key('$id-survey'),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.expand(),
          )
        : const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0, -0.3),
                colors: [AraColors.targetArtGlow, AraColors.targetArtNight],
              ),
            ),
          );
    final whole = SizedBox.expand(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeSemantics(child: picture),
          if (sel == null || (art == null && survey == null))
            const Align(
              alignment: Alignment(0, -0.6),
              child: ExcludeSemantics(
                child: Icon(
                  Icons.auto_awesome,
                  size: 28,
                  color: AraColors.textTertiary,
                ),
              ),
            ),
          Align(
            alignment: Alignment.bottomCenter,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, AraColors.thumbnailCaptionShade],
                  stops: [0, 0.55],
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 28, 12, 10),
                child: SizedBox(width: double.infinity, child: words),
              ),
            ),
          ),
        ],
      ),
    );
    // The credit is a tap away, as on the small pictures.
    if (art != null) {
      return simpleArtCredit(context, art, Key('$id-art-credit'), whole);
    }
    if (survey == null) return whole;
    return Tooltip(
      message: context.l10n.surveyPictureCredit,
      triggerMode: TooltipTriggerMode.tap,
      showDuration: const Duration(seconds: 4),
      child: Stack(
        children: [
          whole,
          const Positioned(
            right: 2,
            bottom: 2,
            child: Icon(
              Icons.info_outline,
              size: 14,
              color: AraColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// A name in a narrow place, in whole words ([WholeWords]).
class SideName extends StatelessWidget {
  const SideName(this.text, {super.key, required this.size});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) => WholeWords(
    child: Text(
      text,
      maxLines: 8,
      overflow: TextOverflow.ellipsis,
      style: kPhoneText.copyWith(
        fontSize: size,
        fontWeight: FontWeight.w700,
        height: 1.15,
      ),
    ),
  );
}
