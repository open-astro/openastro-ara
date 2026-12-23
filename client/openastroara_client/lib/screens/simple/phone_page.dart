import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../state/saved_server_state.dart' show activeServerProvider;
import '../../state/simple_preflight_state.dart';
import '../../state/ws/ws_providers.dart' show serverLinkUpProvider;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/emergency_stop_button.dart';
import 'companion_portrait_shell.dart';
import 'phone_sheet.dart';
import 'simple_shell.dart' show SimplePanel, kSimpleInset, kSimpleStopSize, simpleRailScale;

/// Where the menu of a page over the main screen leads: a mode, another page,
/// or Info (neither).
typedef PhoneGo = ({SimpleModeScreen? mode, SimplePage? page});

/// The main screen's answer to a page's menu, while there is a main screen
/// under it: it closes the page and opens what was picked. Null before it, so
/// a page then has no menu.
class PhoneNav extends Notifier<ValueChanged<PhoneGo>?> {
  @override
  ValueChanged<PhoneGo>? build() => null;

  void attach(ValueChanged<PhoneGo> go) => state = go;

  /// The app may be closing, with its state gone already.
  void detach(ValueChanged<PhoneGo> go) {
    if (ref.mounted && state == go) state = null;
  }
}

final phoneNavProvider = NotifierProvider<PhoneNav, ValueChanged<PhoneGo>?>(
  PhoneNav.new,
);

/// One of a page's own buttons in the bottom bar.
class PhoneTool {
  const PhoneTool({
    this.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.lit = false,
  });

  final Key? key;
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  /// What it opens is open.
  final bool selected;

  /// It changes what the page shows (a filter is on).
  final bool lit;
}

/// A page over the main screen on a phone held upright: the page, over a bottom
/// bar with the menu, the page's own buttons ([PhonePageTools]) and STOP, each
/// where the main screen's deck has it. Any other window has [other] under the
/// page. The page keeps its state when the phone turns.
class PhonePageFrame extends ConsumerStatefulWidget {
  const PhonePageFrame({
    super.key,
    this.page,
    this.icon,
    this.label,
    this.other,
    required this.child,
  });

  /// The menu's page this is; else [icon] and [label] name it on the menu
  /// button.
  final SimplePage? page;
  final IconData? icon;
  final String? label;
  final Widget? other;
  final Widget child;

  @override
  ConsumerState<PhonePageFrame> createState() => _PhonePageFrameState();
}

class _PhonePageFrameState extends ConsumerState<PhonePageFrame> {
  final _tools = ValueNotifier<List<PhoneTool>>(const []);

  /// Whether a [PhonePageSheet] is open. Never disposed: one that closes with
  /// its page says so a frame later.
  final _sheet = ValueNotifier(false);
  var _menu = false;

  @override
  void dispose() {
    _tools.dispose();
    super.dispose();
  }

  void _close() => setState(() => _menu = false);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final upright = companionPortrait(context, ref);
    // A page that is none of the app's own places (the wizard) is left by its
    // own way out, not by the menu.
    final go = widget.page == null && widget.icon == null
        ? null
        : ref.watch(phoneNavProvider);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final open = _menu && upright && go != null;
    final page = widget.page;
    final bar = !upright
        ? widget.other
        : ValueListenableBuilder(
            valueListenable: _sheet,
            builder: (context, sheet, child) =>
                _BarHeight(sheet: sheet, child: child!),
            child: Padding(
            padding: const EdgeInsets.fromLTRB(
              kSimpleInset,
              AraSpace.s8,
              kSimpleInset,
              kSimpleInset,
            ),
            child: ValueListenableBuilder(
              valueListenable: _tools,
              builder: (context, tools, _) => _PageBar(
                icon: page?.icon ?? widget.icon ?? Icons.apps,
                label: page?.labelOf(l10n) ?? widget.label ?? l10n.shellMenu,
                tools: tools,
                menuOpen: open,
                onMenu: go == null ? null : () => setState(() => _menu = !_menu),
              ),
            ),
          ));
    void pick(PhoneGo to) {
      _close();
      go!(to);
    }

    return PopScope(
      canPop: !open,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: _PhonePageScope(
        upright: upright,
        tools: _tools,
        sheet: _sheet,
        child: Material(
          color: upright ? AraColors.bgPrimary : AraColors.bgPanel,
          child: Padding(
            padding: EdgeInsets.only(bottom: keyboard),
            child: MediaQuery.removeViewInsets(
              context: context,
              removeBottom: true,
              child: Column(
                children: [
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Builder(
                            builder: (context) => MediaQuery.removePadding(
                              context: context,
                              // Sideways a page with no bar runs to the edge.
                              removeBottom: bar != null,
                              child: widget.child,
                            ),
                          ),
                        ),
                        if (open) ...[
                          Positioned.fill(
                            child: ModalBarrier(
                              key: const Key('companion-menu-barrier'),
                              color: AraColors.popoverShade,
                              onDismiss: _close,
                            ),
                          ),
                          Positioned.fill(
                            left: kSimpleInset,
                            right: kSimpleInset,
                            child: SafeArea(
                              child: Align(
                                alignment: Alignment.bottomCenter,
                                child: CompanionMenu(
                                  current: null,
                                  page: page,
                                  info: false,
                                  onSection: (m) => pick((mode: m, page: null)),
                                  onPage: (p) => p == page
                                      ? _close()
                                      : pick((mode: null, page: p)),
                                  onInfo: () => pick((mode: null, page: null)),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (bar != null) SafeArea(top: false, child: bar),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PhonePageScope extends InheritedWidget {
  const _PhonePageScope({
    required this.upright,
    required this.tools,
    required this.sheet,
    required super.child,
  });

  final bool upright;
  final ValueNotifier<List<PhoneTool>> tools;
  final ValueNotifier<bool> sheet;

  @override
  bool updateShouldNotify(_PhonePageScope old) =>
      upright != old.upright || tools != old.tools;
}

/// The bottom bar of the page on top on an upright phone, for the messages,
/// which are drawn over the pages: its height, and whether one of the page's
/// sheets stands on it. Null: no such page.
final phonePageBar = ValueNotifier<({double height, bool sheet})?>(null);

/// Says the height of [child] to [phonePageBar] for as long as it is there.
class _BarHeight extends StatefulWidget {
  const _BarHeight({required this.sheet, required this.child});

  final bool sheet;
  final Widget child;

  @override
  State<_BarHeight> createState() => _BarHeightState();
}

class _BarHeightState extends State<_BarHeight> {
  /// The bars of the pages on each other, the last on top.
  static final _bars = <_BarHeightState>[];
  double _height = 0;

  static void _tell() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final top = _bars.lastOrNull;
    phonePageBar.value = top == null || !top.mounted
        ? null
        : (height: top._height, sheet: top.widget.sheet);
  });

  @override
  void initState() {
    super.initState();
    _bars.add(this);
  }

  @override
  void dispose() {
    _bars.remove(this);
    _tell();
    super.dispose();
  }

  @override
  void didUpdateWidget(_BarHeight old) {
    super.didUpdateWidget(old);
    _tell();
  }

  @override
  Widget build(BuildContext context) => _Measured(
    onHeight: (height) {
      _height = height;
      _tell();
    },
    child: widget.child,
  );
}

/// Says the height of its child each time it is laid out.
class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({required this.onHeight, required super.child});

  final ValueChanged<double> onHeight;

  @override
  _RenderMeasured createRenderObject(BuildContext context) =>
      _RenderMeasured(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasured box) =>
      box.onHeight = onHeight;
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this.onHeight);

  ValueChanged<double> onHeight;

  @override
  void performLayout() {
    super.performLayout();
    onHeight(size.height);
  }
}

/// Whether [context] is a page in an upright phone's [PhonePageFrame]: it then
/// takes a [PhonePageHeader], puts its buttons in the bar, and draws no STOP of
/// its own.
bool phonePageOf(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<_PhonePageScope>()?.upright ??
    false;

/// Puts [tools] in the bottom bar of the page's frame; no more than three.
class PhonePageTools extends StatefulWidget {
  const PhonePageTools({super.key, required this.tools, required this.child});

  final List<PhoneTool> tools;
  final Widget child;

  @override
  State<PhonePageTools> createState() => _PhonePageToolsState();
}

class _PhonePageToolsState extends State<PhonePageTools> {
  ValueNotifier<List<PhoneTool>>? _bar;

  // A frame late: the bar is outside the page that is being built.
  void _tell() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _bar?.value = widget.tools;
  });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bar = context
        .dependOnInheritedWidgetOfExactType<_PhonePageScope>()
        ?.tools;
    _tell();
  }

  @override
  void didUpdateWidget(PhonePageTools old) {
    super.didUpdateWidget(old);
    _tell();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A page's title on an upright phone: a round Back button, the name in large
/// letters, and [about] at the right.
class PhonePageHeader extends StatelessWidget {
  const PhonePageHeader({
    super.key,
    required this.title,
    this.titleKey,
    this.about,
    this.onBack,
    this.backKey,
  });

  final String title;
  final Key? titleKey;
  final Widget? about;

  /// Null: the page closes.
  final VoidCallback? onBack;
  final Key? backKey;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 10, 16, 6),
    child: Row(
      children: [
        IconButton(
          key: backKey,
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: onBack ?? () => Navigator.of(context).maybePop(),
          style: IconButton.styleFrom(
            backgroundColor: AraColors.bgInput,
            foregroundColor: AraColors.textPrimary,
            shape: const CircleBorder(),
            minimumSize: const Size.square(44),
            fixedSize: const Size.square(44),
            padding: EdgeInsets.zero,
          ),
          icon: const Icon(Icons.arrow_back, size: 22),
        ),
        const SizedBox(width: AraSpace.s12),
        Expanded(
          flex: 3,
          child: Semantics(
            header: true,
            child: Text(
              title,
              key: titleKey,
              // Large already: at twice the text its words would break.
              textScaler: MediaQuery.textScalerOf(
                context,
              ).clamp(maxScaleFactor: _maxTitleScale),
              style: kSimpleHeading.copyWith(
                fontSize: 24,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        if (about != null)
          Flexible(
            flex: 2,
            child: DefaultTextStyle.merge(
              style: kSimpleUnit,
              textAlign: TextAlign.right,
              child: about!,
            ),
          ),
      ],
    ),
  );
}

const _maxTitleScale = 1.3;

/// A page's top on an upright phone in place of [bar]: a [PhonePageHeader].
PreferredSizeWidget pageBar(
  BuildContext context,
  PreferredSizeWidget bar, {
  required String title,
  Widget? about,
}) {
  if (!phonePageOf(context)) return bar;
  return PreferredSize(
    preferredSize: Size.fromHeight(
      math.max(60, MediaQuery.textScalerOf(context).scale(24) * 1.4 + 16),
    ),
    child: SafeArea(
      bottom: false,
      child: PhonePageHeader(title: title, about: about),
    ),
  );
}

/// A page's body: on an upright phone with [under] at its top, [tools] in the
/// bar and [sheet], what a tool opened, over it. [child] keeps its state when
/// the phone turns.
class PhonePageBody extends StatelessWidget {
  const PhonePageBody({
    super.key,
    this.tools = const [],
    this.under,
    this.sheet,
    required this.child,
  });

  final List<PhoneTool> tools;
  final Widget? under;
  final Widget? sheet;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final phone = phonePageOf(context);
    return PhonePageTools(
      tools: phone ? tools : const [],
      child: Stack(
        children: [
          Positioned.fill(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (phone) ?under,
                Expanded(key: const ValueKey('page'), child: child),
              ],
            ),
          ),
          if (phone && sheet != null) Positioned.fill(child: sheet!),
        ],
      ),
    );
  }
}

/// A list to pick from in a sheet, the picked one ticked.
class PhonePick extends StatelessWidget {
  const PhonePick({
    super.key,
    this.head,
    required this.options,
  });

  final String? head;

  /// (what it is, a line under it, picked, a tap).
  final List<(Key?, String, String?, bool, VoidCallback)> options;

  @override
  Widget build(BuildContext context) => PhoneGroup(
    head: head,
    rows: [
      for (final (key, label, sub, on, pick) in options)
        Semantics(
          button: true,
          selected: on,
          child: InkWell(
            key: key,
            onTap: pick,
            child: PhoneRow(
              label: label,
              sub: sub,
              trailing: Padding(
                padding: const EdgeInsets.only(right: AraSpace.s8),
                child: Icon(
                  Icons.check,
                  size: 20,
                  color: on ? AraColors.linkText : Colors.transparent,
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

/// A panel over a page, just above the bar and over a shade: what one of the
/// page's [PhoneTool]s opens. The page puts it last in a [Stack].
class PhonePageSheet extends StatefulWidget {
  const PhonePageSheet({
    super.key,
    required this.title,
    this.about,
    required this.onClose,
    required this.child,
  });

  final String title;
  final Widget? about;
  final VoidCallback onClose;
  final Widget child;

  @override
  State<PhonePageSheet> createState() => _PhonePageSheetState();
}

class _PhonePageSheetState extends State<PhonePageSheet> {
  ValueNotifier<bool>? _open;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _open = context
        .dependOnInheritedWidgetOfExactType<_PhonePageScope>()
        ?.sheet;
    _say(_open, true);
  }

  // A frame late: the bar is built already.
  void _say(ValueNotifier<bool>? open, bool on) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (on == mounted) open?.value = on;
      });

  @override
  void dispose() {
    _say(_open, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) widget.onClose();
    },
    child: Stack(
      children: [
        Positioned.fill(
          child: ModalBarrier(
            key: const Key('phone-page-barrier'),
            color: AraColors.popoverShade,
            onDismiss: widget.onClose,
          ),
        ),
        Positioned.fill(
          left: kSimpleInset,
          right: kSimpleInset,
          top: kSimpleInset,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: PhoneSheet(
              title: widget.title,
              about: widget.about,
              onClose: widget.onClose,
              child: widget.child,
            ),
          ),
        ),
      ],
    ),
  );
}

/// The bar itself: the deck's panel, menu button and STOP, with the page's
/// buttons between them. Large text gives the buttons a row of their own.
class _PageBar extends ConsumerWidget {
  const _PageBar({
    required this.icon,
    required this.label,
    required this.tools,
    required this.menuOpen,
    required this.onMenu,
  });

  final IconData icon;
  final String label;
  final List<PhoneTool> tools;
  final bool menuOpen;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scale = simpleRailScale(context);
    final stopSize = kSimpleStopSize * scale;
    final menu = onMenu == null
        ? const SizedBox.shrink()
        : CompanionMenuButton(
            icon: icon,
            label: label,
            semanticLabel: context.l10n.shellModeSemantics(label),
            open: menuOpen,
            width: 72 * scale,
            onTap: onMenu!,
          );
    final stop = SizedBox.square(
      dimension: stopSize,
      child: EmergencyStopButton(
        compact: true,
        enabled:
            ref.watch(serverLinkUpProvider) ||
            ref.watch(activeServerProvider) != null,
      ),
    );
    Widget tool(PhoneTool t) => Expanded(
      child: CompanionDeckButton(
        key: t.key,
        icon: t.icon,
        label: t.label,
        selected: t.selected,
        lit: t.lit,
        onTap: t.onTap,
      ),
    );
    return SimplePanel(
      padding: const EdgeInsets.symmetric(
        vertical: CompanionDeck.padding,
        horizontal: CompanionDeck.sidePadding,
      ),
      child: scale > 1.2 && tools.isNotEmpty
          ? Column(
              mainAxisSize: MainAxisSize.min,
              spacing: AraSpace.s8,
              children: [
                Row(
                  spacing: AraSpace.s8,
                  children: [for (final t in tools) tool(t)],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [menu, stop],
                ),
              ],
            )
          : Row(
              spacing: AraSpace.s8,
              children: [
                menu,
                if (tools.isEmpty) const Spacer(),
                for (final t in tools) tool(t),
                stop,
              ],
            ),
    );
  }
}
