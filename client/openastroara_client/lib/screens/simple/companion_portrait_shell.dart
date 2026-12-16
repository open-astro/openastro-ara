import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/saved_server_state.dart' show activeServerProvider;
import '../../state/simple_mode_state.dart' show companionModeProvider;
import '../../state/ws/ws_providers.dart' show serverLinkUpProvider;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/emergency_stop_button.dart';
import 'simple_screen.dart';
import 'simple_shell.dart';

/// #1775 — Companion Mode's portrait shell: a phone held upright folds both
/// rails into one deck at the bottom (DESIGN.md "Simple Mode on a phone",
/// Layout B). The landscape phone and every other device keep the rails.
bool companionPortrait(BuildContext context, WidgetRef ref) =>
    ref.watch(companionModeProvider) &&
    MediaQuery.sizeOf(context).height > MediaQuery.sizeOf(context).width;

/// The rail's button width: room for pt-BR "Biblioteca" on one line and
/// "Mapa do céu" on two. Info, a short word, takes 48.
const double _kWide = 60;
const double _kNarrow = 48;

/// The bottom deck. Top row: every mode and page by name, swipeable, the
/// current mode lit and in view. Second row: Sky Map, Info and Library; the shutter and the settings
/// chip; the 60 px STOP. Past 1.1x text, or on a screen too narrow for the
/// one row with 8 px between its targets (a 390 px phone), the second row
/// splits in two, so no label is cut short and no target touches the next.
class CompanionDeck extends ConsumerWidget {
  const CompanionDeck({
    super.key,
    required this.mode,
    this.preflight = false,
    required this.chipLabel,
    required this.settingsOpen,
    required this.sky,
    required this.info,
    required this.onSection,
    required this.onPage,
    required this.onSky,
    required this.onInfo,
    required this.onSettings,
  });

  /// The panel's insets: the Settings veil leaves out Stop, which sits in the
  /// corner they make.
  static const double padding = AraSpace.s8;
  static const double sidePadding = 4;

  /// What shows (Preflight's step included).
  final SimpleModeScreen mode;

  /// Preflight runs, so its word is lit, not its step's.
  final bool preflight;
  final String chipLabel;
  final bool settingsOpen;
  final bool sky;
  final bool info;
  final ValueChanged<SimpleModeScreen> onSection;
  final ValueChanged<SimplePage> onPage;
  final VoidCallback onSky;
  final VoidCallback onInfo;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final scale = simpleRailScale(context);
    final stopSize = kSimpleStopSize * scale;
    final lit = preflight ? SimpleModeScreen.preflight : mode;
    final left = [
      _DeckButton(
        key: const Key('simple-sky'),
        width: _kWide * scale,
        glyph: (c) => SkyChartIcon(color: c),
        label: l10n.shellSky,
        lines: 2,
        selected: sky,
        onTap: onSky,
      ),
      _DeckButton(
        key: const Key('simple-info'),
        width: _kNarrow * scale,
        icon: Icons.info_outline,
        label: l10n.shellInfo,
        selected: info,
        onTap: onInfo,
      ),
      _DeckButton(
        key: const Key('simple-library'),
        width: _kWide * scale,
        icon: SimplePage.library.icon,
        label: SimplePage.library.labelOf(l10n),
        onTap: () => onPage(SimplePage.library),
      ),
    ];
    final middle = [
      SimpleScreen.of(mode).shutter,
      // As on the rail: the shutter, which takes a frame, clear of the chip.
      const SizedBox(width: AraSpace.s8),
      _DeckButton(
        key: const Key('simple-settings'),
        icon: Icons.tune,
        label: chipLabel,
        selected: settingsOpen,
        onTap: onSettings,
        lines: 2,
        width: _kWide * scale,
      ),
    ];
    // Disabled only on first run: no link and no rig ever chosen. After a
    // dropped link it stays live and says there is no server.
    final stop = SizedBox(
      width: stopSize,
      height: stopSize,
      child: EmergencyStopButton(
        compact: true,
        enabled:
            ref.watch(serverLinkUpProvider) ||
            ref.watch(activeServerProvider) != null,
      ),
    );
    return SimplePanel(
      padding: const EdgeInsets.symmetric(
        vertical: padding,
        horizontal: sidePadding,
      ),
      child: Column(
        key: const Key('companion-deck'),
        mainAxisSize: MainAxisSize.min,
        spacing: AraSpace.s8,
        children: [
          SingleChildScrollView(
            key: const Key('companion-sections'),
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 4,
              children: [
                for (final m in SimpleModeScreen.values)
                  _Section(
                    key: Key('companion-section-${m.name}'),
                    label: m.railLabelOf(l10n),
                    selected: m == lit,
                    onTap: () => onSection(m),
                  ),
                // Library has its button below.
                for (final page in SimplePage.values)
                  if (page != SimplePage.library)
                    _Section(
                      key: Key('companion-section-${page.name}'),
                      label: page.labelOf(l10n),
                      selected: false,
                      onTap: () => onPage(page),
                    ),
              ],
            ),
          ),
          LayoutBuilder(
            builder: (context, box) =>
                // The shutter is a Stop's size. Each target keeps 8 px from the
                // next, each spacer too, so a slip lands on no other target.
                scale <= 1 &&
                    box.maxWidth >=
                        3 * _kWide +
                            _kNarrow +
                            2 * kSimpleStopSize +
                            5 * AraSpace.s8
                ? Row(
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: AraSpace.s8,
                        children: left,
                      ),
                      const Spacer(),
                      ...middle,
                      const Spacer(),
                      stop,
                    ],
                  )
                : Column(
                    spacing: AraSpace.s8,
                    children: [
                      // Info, a short word, keeps its width; Sky Map and
                      // Library share the rest, so "Biblioteca" fits at 2x.
                      Row(
                        spacing: AraSpace.s8,
                        children: [
                          Expanded(child: left[0]),
                          left[1],
                          Expanded(child: left[2]),
                        ],
                      ),
                      Row(children: [...middle, const Spacer(), stop]),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// One word of the section row: a 44 px-high chip, lit when current. It comes
/// into view as it lights, as the row is wider than a phone.
class _Section extends StatefulWidget {
  const _Section({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  @override
  void initState() {
    super.initState();
    if (widget.selected) _show();
  }

  @override
  void didUpdateWidget(_Section old) {
    super.didUpdateWidget(old);
    if (widget.selected && !old.selected) _show();
  }

  void _show() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) Scrollable.ensureVisible(context, alignment: 0.5);
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: widget.selected,
    child: Material(
      color: widget.selected ? AraColors.selectionBg : Colors.transparent,
      borderRadius: BorderRadius.circular(AraRadius.container),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(AraRadius.container),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AraSpace.s12),
            child: Center(
              child: Text(
                widget.label,
                maxLines: 1,
                style: kSimpleText.copyWith(
                  fontWeight: FontWeight.w600,
                  color: widget.selected
                      ? AraColors.selectionFg
                      : AraColors.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// An icon over a short caption, at least 44 px each way. The caption keeps
/// its size and wraps to [lines] (Sky Map's "Mapa do céu", the chip's two).
class _DeckButton extends StatelessWidget {
  const _DeckButton({
    super.key,
    this.icon,
    this.glyph,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.lines = 1,
    this.width,
  });

  /// Null: the width the parent gives. An [Expanded] parent's share wins
  /// either way (Sky Map and Library in the split row).
  final double? width;

  final IconData? icon;
  final Widget Function(Color color)? glyph;
  final String label;
  final VoidCallback onTap;
  final bool selected;
  final int lines;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AraColors.textPrimary : AraColors.textSecondary;
    final scale = simpleRailScale(context);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: selected ? AraColors.selectionTint : Colors.transparent,
        borderRadius: BorderRadius.circular(AraRadius.container),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AraRadius.container),
          child: SizedBox(
            width: width,
            height: 56 * scale,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  glyph != null
                      ? glyph!(color)
                      : Icon(icon, size: 24, color: color),
                  Text(
                    label,
                    maxLines: lines,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: AraText.caption.copyWith(color: color),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
