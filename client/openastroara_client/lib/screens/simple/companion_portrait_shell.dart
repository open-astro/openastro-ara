import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/saved_server_state.dart' show activeServerProvider;
import '../../state/server_state.dart' show lastRigProvider;
import '../../state/simple_mode_state.dart' show simpleModeActiveProvider;
import '../../state/simple_preflight_state.dart' show doneTonightProvider, railRunningProvider;
import '../../state/ws/ws_providers.dart' show serverLinkUpProvider;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/emergency_stop_button.dart';
import '../../widgets/sky_atlas/over_sky.dart';
import '../../widgets/stop_under_windows.dart' show StopUnderWindows;
import '../../widgets/window_observer.dart';
import 'phone_sheet.dart' show phoneIsSideways;
import 'simple_calibration.dart' show SimpleCalibrationShutter;
import 'simple_screen.dart';
import 'simple_shell.dart';

/// Whether Simple Mode shows its sideways layout, for a phone or a tablet held
/// sideways and for every computer (Joey, 2026-12-24): a banner along the top,
/// and one bar down the right ([CompanionSideBar]). A phone or a tablet held
/// upright has one deck along the bottom instead (DESIGN.md "Simple Mode").
/// False in Standard, which some of the widgets that ask also belong to.
bool simpleSideways(BuildContext context, WidgetRef ref) =>
    ref.watch(simpleModeActiveProvider) && phoneIsSideways(context);

/// The sideways bar's width at 1x text.
const double kSideBarWidth = 76;

/// A sideways panel of one column, at 1x text.
const double kSidewaysPanelWidth = 332;

/// The most a sideways panel of more columns takes, at 1x text, with Settings,
/// the menu, the search and the guiding graph: all the room there is on a
/// phone, a corner of a tablet's or a computer's window.
const double kSidewaysWideWidth = 780;

/// The least height of a sideways panel's body over its buttons, where the
/// window has it: what the largest phone has, so a phone's is always full and
/// holds still, and a tall window has no hole in it.
const double kSidewaysBodyLeast = 260;

/// The height such a body has for a graph; a longer list goes past it.
const double kSidewaysBodyHeight = 400;

/// Upright everything stands in one column, at most this wide at 1x text, so a
/// label and its value stay together in a wide window.
const double kUprightColumn = 640;

/// That column's distance from the window's safe edges; [kSimpleInset] on a
/// phone. For a [context] above any SafeArea that took the edges away.
double simpleColumnMargin(BuildContext context) {
  final safe =
      MediaQuery.sizeOf(context).width -
      MediaQuery.paddingOf(context).horizontal;
  return math.max(
    kSimpleInset,
    (safe - kUprightColumn * simpleRailScale(context)) / 2,
  );
}

/// The sideways phone's least distance from the screen's edges, where the
/// phone itself asks for none.
const EdgeInsets kSidewaysEdge = EdgeInsets.all(AraSpace.s8);

/// The menu button's width, and the least that it and its neighbours take on a
/// 360 px phone.
const double _kMenuWide = 66;
const double _kMenuNarrow = 58;
const double _kWide = 60;
const double _kNarrow = 48;

/// The middle column: the shutter, and Calibration's caption under it.
const double _kMiddle = 64;

/// The bottom deck, one row like a phone's camera app: the menu button, which
/// names the mode that shows, Sky Map, the shutter in the centre, the settings
/// chip and the 60 px STOP. Every other mode and page is in the menu
/// ([CompanionMenu]). Where large text leaves no room for that row with 8 px
/// between its targets, the shutter and STOP take a row of their own, so no
/// label is cut short and no target touches the next. STOP is not the deck's:
/// the shell draws it over the room left here, in the bottom right corner.
class CompanionDeck extends ConsumerWidget {
  const CompanionDeck({
    super.key,
    required this.mode,
    this.preflight = false,
    required this.chipLabel,
    required this.settingsOpen,
    required this.menuOpen,
    required this.sky,
    required this.onMenu,
    required this.onSky,
    required this.onSettings,
  });

  /// The panel's insets: STOP sits in the corner they make.
  static const double padding = AraSpace.s8;
  static const double sidePadding = AraSpace.s8;

  /// What shows (Preflight's step included).
  final SimpleModeScreen mode;

  /// Preflight runs, so the menu button names it, not its step.
  final bool preflight;
  final String chipLabel;
  final bool settingsOpen;
  final bool menuOpen;
  final bool sky;
  final VoidCallback onMenu;
  final VoidCallback onSky;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final scale = simpleRailScale(context);
    final stopSize = kSimpleStopSize * scale;
    final named = preflight ? SimpleModeScreen.preflight : mode;
    Widget menuButton(double? width) => CompanionMenuButton(
      icon: named.icon,
      label: named == SimpleModeScreen.calibration
          ? l10n.shellDeckCalibration
          : named.railLabelOf(l10n),
      semanticLabel: l10n.shellModeSemantics(named.labelOf(l10n)),
      open: menuOpen,
      width: width,
      onTap: onMenu,
    );
    Widget skyButton(double? width) => CompanionDeckButton(
      key: const Key('simple-sky'),
      width: width,
      glyph: (c) => SkyChartIcon(color: c),
      label: l10n.shellSky,
      selected: sky,
      onTap: onSky,
    );
    Widget chip(double? width) => CompanionDeckButton(
      key: const Key('simple-settings'),
      icon: Icons.tune,
      label: chipLabel,
      selected: settingsOpen,
      onTap: onSettings,
      width: width,
    );
    final shutter = SimpleScreen.of(mode).shutter;
    final stopRoom = SizedBox.square(dimension: stopSize);
    return SimplePanel(
      padding: const EdgeInsets.symmetric(
        vertical: padding,
        horizontal: sidePadding,
      ),
      child: LayoutBuilder(
        key: const Key('companion-deck'),
        builder: (context, box) {
          // The shutter is centred, so both sides get the same room. Each
          // target keeps 8 px from the next: a slip lands on no other.
          final side = (box.maxWidth - _kMiddle * scale) / 2 - 2 * AraSpace.s8;
          if (side >= (_kMenuNarrow + _kNarrow) * scale &&
              side >= _kNarrow * scale + stopSize) {
            final menu = math.min(_kMenuWide * scale, side - _kNarrow * scale);
            return Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      menuButton(menu),
                      const Spacer(),
                      skyButton(math.min(_kWide * scale, side - menu)),
                      const Spacer(),
                    ],
                  ),
                ),
                shutter,
                Expanded(
                  child: Row(
                    children: [
                      const Spacer(),
                      chip(math.min(_kWide * scale, side - stopSize)),
                      const Spacer(),
                      stopRoom,
                    ],
                  ),
                ),
              ],
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            spacing: AraSpace.s8,
            children: [
              Row(
                spacing: AraSpace.s8,
                children: [
                  Expanded(child: menuButton(null)),
                  Expanded(child: skyButton(null)),
                  Expanded(child: chip(null)),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [shutter, stopRoom],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The sideways layout's deck, down the right edge where a thumb is: the menu,
/// Sky Map, the shutter, the settings chip and STOP in the corner, which the
/// shell draws over the room left here. Large text scrolls the others.
class CompanionSideBar extends ConsumerWidget {
  const CompanionSideBar({
    super.key,
    required this.mode,
    this.preflight = false,
    required this.chipLabel,
    required this.settingsOpen,
    required this.menuOpen,
    required this.sky,
    required this.onMenu,
    required this.onSky,
    required this.onSettings,
  });

  final SimpleModeScreen mode;
  final bool preflight;
  final String chipLabel;
  final bool settingsOpen;
  final bool menuOpen;
  final bool sky;
  final VoidCallback onMenu;
  final VoidCallback onSky;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final named = preflight ? SimpleModeScreen.preflight : mode;
    return CompanionSideBarFrame(
      key: const Key('companion-side-bar'),
      stop: SizedBox.square(
        dimension: kSimpleStopSize * simpleRailScale(context),
      ),
      children: [
        CompanionMenuButton(
          icon: named.icon,
          label: named == SimpleModeScreen.calibration
              ? l10n.shellDeckCalibration
              : named.railLabelOf(l10n),
          semanticLabel: l10n.shellModeSemantics(named.labelOf(l10n)),
          open: menuOpen,
          width: double.infinity,
          onTap: onMenu,
        ),
        CompanionDeckButton(
          key: const Key('simple-sky'),
          glyph: (c) => SkyChartIcon(color: c),
          label: l10n.shellSky,
          selected: sky,
          onTap: onSky,
          width: double.infinity,
        ),
        mode == SimpleModeScreen.calibration
            ? const SimpleCalibrationShutter(captioned: false)
            : SimpleScreen.of(mode).shutter,
        CompanionDeckButton(
          key: const Key('simple-settings'),
          icon: Icons.tune,
          label: chipLabel,
          selected: settingsOpen,
          onTap: onSettings,
          width: double.infinity,
        ),
      ],
    );
  }
}

/// The panel of a sideways bar, on the main screen and on a page: [children],
/// the menu first, a hairline, and [stop]. A low bar shares its room between
/// the children; a tall one keeps those after the menu together in its middle.
class CompanionSideBarFrame extends StatelessWidget {
  const CompanionSideBarFrame({
    super.key,
    required this.stop,
    required this.children,
  });

  /// A page's [CompanionStop] under a [GlobalKey]: the keyboard changes the
  /// shape around it, and a hold must go on in the other one. On the main
  /// screen the room for the shell's.
  final Widget stop;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final stopSize = kSimpleStopSize * simpleRailScale(context);
      final rest = room.maxHeight - AraSpace.s8 * 4 - stopSize - 1;
      // The keyboard leaves no room for the rest: STOP by itself, over it.
      if (rest < _kBarRest) {
        return Padding(
          padding: const EdgeInsets.all(AraSpace.s8),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: OverSky(child: stop),
          ),
        );
      }
      final tall =
          children.length > 1 &&
          rest >=
              math.max(
                _kBarTall,
                // What they take with their gaps, or they would scroll.
                80 * children.length * simpleRailScale(context),
              );
      return SimplePanel(
        padding: const EdgeInsets.all(AraSpace.s8),
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: rest),
                  child: Column(
                    mainAxisAlignment: children.length > 1
                        ? MainAxisAlignment.spaceBetween
                        : MainAxisAlignment.start,
                    spacing: AraSpace.s4,
                    children: tall
                        ? [
                            children.first,
                            Column(
                              spacing: AraSpace.s24,
                              children: children.sublist(1),
                            ),
                            const SizedBox.shrink(),
                          ]
                        : children,
                  ),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: AraSpace.s8),
              child: Divider(height: 1, color: AraColors.border),
            ),
            stop,
          ],
        ),
      );
    },
  );
}

/// The least height over STOP that shows the bar's other buttons.
const double _kBarRest = 160;

/// The least height over STOP that keeps the bar's buttons together. No phone
/// has it.
const double _kBarTall = 420;

/// The phone's square STOP. Disabled only on first run: no link and no rig ever
/// connected, on an earlier start either. After a dropped link, or offline, it
/// stays live and says that the stop did not reach the rig.
///
/// While a window or a menu is open over the page, [StopUnderWindows] draws one
/// in the same place, above it.
class CompanionStop extends ConsumerStatefulWidget {
  const CompanionStop({super.key}) : _overWindows = false;

  /// The one of [StopUnderWindows].
  const CompanionStop.overWindows({super.key}) : _overWindows = true;

  final bool _overWindows;

  @override
  ConsumerState<CompanionStop> createState() => _CompanionStopState();
}

class _CompanionStopState extends ConsumerState<CompanionStop> {
  @override
  void initState() {
    super.initState();
    if (!widget._overWindows) windowObserver.simpleStop(context, here: true);
  }

  @override
  void dispose() {
    if (!widget._overWindows) windowObserver.simpleStop(context, here: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: kSimpleStopSize * simpleRailScale(context),
    child: EmergencyStopButton(
      compact: true,
      enabled:
          ref.watch(serverLinkUpProvider) ||
          ref.watch(activeServerProvider) != null ||
          // Live too for the moment it takes to read which rig was the last.
          switch (ref.watch(lastRigProvider)) {
            AsyncData(value: null) => false,
            _ => true,
          },
    ),
  );
}

/// The first button of the deck and of a page's bar: the mode or the page that
/// shows, by icon and name, with an arrow that says it opens a menu. Never a
/// bare menu icon, which would hide where you are.
class CompanionMenuButton extends StatelessWidget {
  const CompanionMenuButton({
    super.key,
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.open,
    required this.width,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String semanticLabel;
  final bool open;
  final double? width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = open ? AraColors.selectionFg : AraColors.textPrimary;
    return Semantics(
      key: const Key('companion-menu-button'),
      button: true,
      expanded: open,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: open ? AraColors.selectionBg : AraColors.tileFill,
        borderRadius: BorderRadius.circular(AraRadius.simplePanel),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AraRadius.simplePanel),
          child: SizedBox(
            width: width,
            height: 56 * simpleRailScale(context),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Sideways the menu opens beside it, not over it.
                    if (phoneIsSideways(context)) ...[
                      Icon(
                        open ? Icons.close : Icons.grid_view,
                        size: 16,
                        color: color,
                      ),
                      const SizedBox(width: 2),
                    ],
                    Icon(icon, size: 24, color: color),
                    if (!phoneIsSideways(context))
                      Icon(
                        open ? Icons.expand_more : Icons.expand_less,
                        size: 16,
                        color: color,
                      ),
                  ],
                ),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AraText.caption.copyWith(
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What the deck's menu button opens, over the deck: every mode, then every
/// page and Info, as tiles that all show at once (large text scrolls). A mode
/// done tonight has a tick, one that runs a dot.
class CompanionMenu extends ConsumerWidget {
  const CompanionMenu({
    super.key,
    required this.current,
    this.page,
    required this.info,
    required this.onSection,
    required this.onPage,
    required this.onInfo,
  });

  /// The mode that is lit (Preflight while it runs); null on a page.
  final SimpleModeScreen? current;

  /// The page that is lit.
  final SimplePage? page;

  /// Info is on.
  final bool info;
  final ValueChanged<SimpleModeScreen> onSection;
  final ValueChanged<SimplePage> onPage;
  final VoidCallback onInfo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final done = ref.watch(doneTonightProvider);
    final running = ref.watch(railRunningProvider);
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(left: AraSpace.s4),
      child: Semantics(header: true, child: Text(text, style: kSimpleUnit)),
    );
    return SimplePanel(
      child: SingleChildScrollView(
        key: const Key('companion-menu'),
        padding: const EdgeInsets.all(AraSpace.s12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AraSpace.s8,
          children: [
            heading(l10n.shellRailTabs),
            _Tiles([
              for (final m in SimpleModeScreen.values)
                _Tile(
                  key: Key('companion-section-${m.name}'),
                  icon: m.icon,
                  label: m.labelOf(l10n),
                  selected: m == current,
                  done: done.contains(m),
                  running: running.contains(m),
                  fill: AraColors.selectionBg,
                  onTap: () => onSection(m),
                ),
            ]),
            heading(l10n.shellMenuPages),
            _Tiles([
              for (final p in SimplePage.values)
                _Tile(
                  key: p == SimplePage.library
                      ? const Key('simple-library')
                      : Key('companion-section-${p.name}'),
                  icon: p.icon,
                  label: p.labelOf(l10n),
                  selected: p == page,
                  fill: AraColors.selectionBg,
                  onTap: () => onPage(p),
                ),
              _Tile(
                key: const Key('simple-info'),
                icon: Icons.info_outline,
                label: l10n.shellInfo,
                selected: info,
                fill: AraColors.selectionTint,
                onTap: onInfo,
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// Tiles in columns of one width: four, fewer as the text grows. A row is as
/// tall as its tallest label.
class _Tiles extends StatelessWidget {
  const _Tiles(this.tiles);

  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // "Calibration", the longest word, unbroken.
      final least = 4 + 62 * MediaQuery.textScalerOf(context).scale(1);
      final columns = ((box.maxWidth + AraSpace.s8) / (least + AraSpace.s8))
          .floor()
          .clamp(2, phoneIsSideways(context) ? 7 : 4);
      return Column(
        spacing: AraSpace.s8,
        children: [
          for (var i = 0; i < tiles.length; i += columns)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AraSpace.s8,
                children: [
                  for (var j = i; j < i + columns; j++)
                    Expanded(
                      child: j < tiles.length ? tiles[j] : const SizedBox(),
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );
}

/// One mode or page of the menu: its icon over its whole name.
class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.done = false,
    this.running = false,
    this.fill = AraColors.tileFill,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  /// Done tonight, and under way now, which goes first.
  final bool done;
  final bool running;

  /// Its colour while [selected].
  final Color fill;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AraColors.selectionFg : AraColors.textPrimary;
    final mark = selected ? AraColors.selectionFg : AraColors.accentConnected;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? fill : AraColors.tileFill,
        borderRadius: BorderRadius.circular(AraRadius.simplePanel),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AraRadius.simplePanel),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 68),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 2,
                vertical: AraSpace.s8,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: AraSpace.s4,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(icon, size: 24, color: color),
                      if (running)
                        Positioned(
                          top: 0,
                          left: 30,
                          child: Icon(
                            Icons.circle,
                            key: const Key('menu-tile-running'),
                            size: 8,
                            color: mark,
                          ),
                        )
                      else if (done)
                        Positioned(
                          top: -3,
                          left: 27,
                          child: Icon(
                            Icons.check,
                            key: const Key('menu-tile-done'),
                            size: 14,
                            color: mark,
                          ),
                        ),
                    ],
                  ),
                  Text(
                    label,
                    semanticsLabel: running
                        ? context.l10n.shellRailTabRunning(label)
                        : done
                        ? context.l10n.shellRailTabDone(label)
                        : null,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    style: kSimpleCaption.copyWith(
                      fontWeight: FontWeight.w500,
                      color: color,
                    ),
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

/// An icon over a short caption, at least 44 px each way. The caption keeps
/// its size and wraps to two lines (Sky Map's "Mapa do céu", the chip's two),
/// for which the button grows as the text does.
class CompanionDeckButton extends StatelessWidget {
  const CompanionDeckButton({
    super.key,
    this.icon,
    this.glyph,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.lit = false,
    this.width,
  });

  /// Null: the width the parent gives.
  final double? width;

  final IconData? icon;
  final Widget Function(Color color)? glyph;
  final String label;
  final VoidCallback? onTap;
  final bool selected;

  /// In the link blue: it changes what shows (a page's filter is on).
  final bool lit;

  @override
  Widget build(BuildContext context) {
    final color = onTap == null
        ? AraColors.textDisabled
        : selected
        ? AraColors.textPrimary
        : lit
        ? AraColors.linkText
        : AraColors.textSecondary;
    final scale = simpleRailScale(context);
    return Semantics(
      button: true,
      enabled: onTap != null,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected ? AraColors.selectionTint : Colors.transparent,
        borderRadius: BorderRadius.circular(AraRadius.container),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AraRadius.container),
          child: SizedBox(
            width: width,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: 56 * scale),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    glyph != null
                        ? glyph!(color)
                        : Icon(icon, size: 24, color: color),
                    Text(
                      label,
                      maxLines: 2,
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
      ),
    );
  }
}
