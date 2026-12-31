import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../state/simple_preflight_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/scroll_from_beside.dart';
import '../../widgets/stop_under_windows.dart' show KeepsFullSize;
import 'companion_portrait_shell.dart';
import 'phone_sheet.dart';
import 'simple_shell.dart' show SimplePanel, kSimpleInset, simpleRailScale;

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

/// A page over Simple Mode's main screen: the page, over a bottom bar with the
/// menu, the page's own buttons ([PhonePageTools]) and STOP, each where the main
/// screen's deck has it; in a window wider than high, beside a bar down the
/// right. The page keeps its state when the window turns.
class PhonePageFrame extends StatelessWidget {
  const PhonePageFrame({
    super.key,
    this.page,
    this.icon,
    this.label,
    this.grows = false,
    required this.child,
  });

  /// The menu's page this is; else [icon] and [label] name it on the menu
  /// button.
  final SimplePage? page;
  final IconData? icon;
  final String? label;

  /// A page of numbers that is not in the menu: in a large window drawn larger
  /// and kept to a column, as Stats is. It is a [PhonePageBody], for its sheet.
  final bool grows;
  final Widget child;

  @override
  Widget build(BuildContext context) => KeepsFullSize(child: _PageFrame(this));
}

class _PageFrame extends ConsumerStatefulWidget {
  const _PageFrame(this.frame);

  final PhonePageFrame frame;

  @override
  ConsumerState<_PageFrame> createState() => _PageFrameState();
}

class _PageFrameState extends ConsumerState<_PageFrame> {
  final _tools = ValueNotifier<List<PhoneTool>>(const []);

  /// Whether a [PhonePageSheet] is open. Never disposed: one that closes with
  /// its page says so a frame later.
  final _sheet = ValueNotifier(false);

  /// STOP keeps its hold while the bar changes its shape around it.
  final _stopKey = GlobalKey(debugLabel: 'page STOP');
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
    // The look is not asked: a page still closing after Switch look keeps its
    // STOP.
    final side = phoneIsSideways(context);
    // A page that is none of the app's own places (the wizard) is left by its
    // own way out, not by the menu.
    final go = widget.frame.page == null && widget.frame.icon == null
        ? null
        : ref.watch(phoneNavProvider);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final open = _menu && go != null;
    final page = widget.frame.page;
    final margin = simpleColumnMargin(context);
    final bar = ValueListenableBuilder(
            valueListenable: _sheet,
            builder: (context, sheet, child) =>
                _BarHeight(sheet: sheet, beside: side, child: child!),
            child: Padding(
            padding: side
                ? const EdgeInsets.only(left: AraSpace.s8)
                : EdgeInsets.fromLTRB(
              margin,
              AraSpace.s8,
              margin,
              kSimpleInset,
            ),
            child: ValueListenableBuilder(
              valueListenable: _tools,
              builder: (context, tools, _) => _PageBar(
                side: side,
                icon: page?.icon ?? widget.frame.icon ?? Icons.apps,
                label: page?.labelOf(l10n) ?? widget.frame.label ?? l10n.shellMenu,
                tools: tools,
                stop: CompanionStop(key: _stopKey),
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
        side: side,
        tools: _tools,
        sheet: _sheet,
        child: Material(
          color: AraColors.bgPrimary,
          child: Padding(
            padding: EdgeInsets.only(bottom: keyboard),
            child: MediaQuery.removeViewInsets(
              context: context,
              removeBottom: true,
              // One kind of widget both ways, so the page keeps its state.
              child: Flex(
                direction: side ? Axis.horizontal : Axis.vertical,
                crossAxisAlignment: side
                    ? CrossAxisAlignment.stretch
                    : CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: _PageRoom(
                            side: side,
                            // Not a form or the frame viewer, with sizes of
                            // their own.
                            grows: page != null || widget.frame.grows,
                            // Not a page of pictures.
                            column: switch (page) {
                              SimplePage.monitor ||
                              SimplePage.stats ||
                              SimplePage.best => true,
                              _ => widget.frame.grows,
                            },
                            // Tonight's Best has sheets, which stand by the bar.
                            child: page == SimplePage.best || widget.frame.grows
                                ? widget.frame.child
                                : _PageColumn(child: widget.frame.child),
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
                            left: side ? 0 : margin,
                            right: side ? 0 : margin,
                            child: SafeArea(
                              right: !side,
                              minimum: side
                                  ? kSidewaysEdge.copyWith(right: 0)
                                  : EdgeInsets.zero,
                              child: Align(
                                alignment: side
                                    ? Alignment.topRight
                                    : Alignment.bottomCenter,
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: side
                                        ? kSidewaysWideWidth *
                                              simpleRailScale(context)
                                        : double.infinity,
                                  ),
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
                          ),
                        ],
                      ],
                    ),
                  ),
                    SafeArea(
                      left: !side,
                      top: side,
                      minimum: side
                          ? kSidewaysEdge.copyWith(left: 0)
                          : EdgeInsets.zero,
                      child: bar,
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

/// The width and height beside the bar from which a page is drawn larger, at 1x
/// text, how much larger at most, and the width its column then keeps to. Every
/// phone is below them.
const Size _kPageGrows = Size(1100, 620);
const double _kPageLargest = 1.6;
const double _kPageWidest = 1280;

/// The room of [child], a page: all that the bar leaves. One that [grows] is
/// sideways the phone's page drawn larger as a whole in a large window (less so
/// at large text, which needs the room itself). It reads its own size from
/// [MediaQuery], in the window's shape.
class _PageRoom extends StatelessWidget {
  const _PageRoom({
    required this.side,
    required this.grows,
    required this.column,
    required this.child,
  });

  final bool side;
  final bool grows;

  /// Whether what is on the page stands in a [_PageColumn].
  final bool column;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final window = MediaQuery.of(context);
    final text = simpleRailScale(context);
    return LayoutBuilder(
      builder: (context, room) {
        final zoom = !grows || !side
            ? 1.0
            : (math.min(
                        room.maxWidth / _kPageGrows.width,
                        room.maxHeight / _kPageGrows.height,
                      ) /
                      text)
                  .clamp(1.0, _kPageLargest);
        final edges = window.removePadding(
          removeBottom: !side,
          removeRight: side,
        );
        final padding = edges.padding / zoom;
        return FittedBox(
          fit: BoxFit.fill,
          child: SizedBox(
            width: room.maxWidth / zoom,
            height: room.maxHeight / zoom,
            child: _PageZoom(
              zoom: zoom,
              column: column,
              child: MediaQuery(
                data: edges.copyWith(
                  size: window.size / zoom,
                  devicePixelRatio: window.devicePixelRatio * zoom,
                  viewPadding: edges.viewPadding / zoom,
                  // Sideways the page keeps the bar's 8 px from the window's
                  // left edge where no camera cutout does.
                  padding: !side
                      ? padding
                      : padding.copyWith(
                          left: math.max(kSidewaysEdge.left, padding.left),
                        ),
                ),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// What the page's frame says of its room ([_PageRoom]).
class _PageZoom extends InheritedWidget {
  const _PageZoom({
    required this.zoom,
    required this.column,
    required super.child,
  });

  /// How much larger the page is drawn.
  final double zoom;
  final bool column;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PageZoom>()?.zoom ?? 1;

  @override
  bool updateShouldNotify(_PageZoom old) =>
      zoom != old.zoom || column != old.column;
}

/// What is on a page, in the middle of a room wider than it needs: upright the
/// bar's column, sideways [_kPageWidest]. Pictures ([_PageZoom.column] false)
/// take the room. [MediaQuery] then says the column's width.
class _PageColumn extends StatelessWidget {
  const _PageColumn({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final column =
        context
            .dependOnInheritedWidgetOfExactType<_PageZoom>()
            ?.column ??
        false;
    if (!column) return child;
    final page = MediaQuery.of(context);
    final margin = simpleColumnMargin(context) - kSimpleInset;
    final most = phonePageSideways(context)
        ? _kPageWidest * simpleRailScale(context)
        : page.size.width - 2 * margin;
    return LayoutBuilder(
      builder: (context, room) {
        final width = math.min(room.maxWidth, most);
        return ScrollFromBeside(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: width,
            height: room.maxHeight,
            child: MediaQuery(
              data: page.copyWith(
                size: Size(
                  page.size.width - (room.maxWidth - width),
                  page.size.height,
                ),
              ),
              child: child,
            ),
          ),
        );
      },
    );
  }
}

class _PhonePageScope extends InheritedWidget {
  const _PhonePageScope({
    required this.side,
    required this.tools,
    required this.sheet,
    required super.child,
  });

  /// The window lies on its side.
  final bool side;
  final ValueNotifier<List<PhoneTool>> tools;
  final ValueNotifier<bool> sheet;

  @override
  bool updateShouldNotify(_PhonePageScope old) =>
      side != old.side || tools != old.tools;
}

/// The bar of the page on top on a phone, for the messages, which are drawn
/// over the pages: its height (null: held sideways it is beside the page, not
/// under it), and whether one of the page's sheets is open. Null: no such page.
final phonePageBar = ValueNotifier<({double? height, bool sheet})?>(null);

/// Says the height of [child] to [phonePageBar] for as long as it is there.
class _BarHeight extends StatefulWidget {
  const _BarHeight({
    required this.sheet,
    required this.beside,
    required this.child,
  });

  final bool sheet;
  final bool beside;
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
        : (
            height: top.widget.beside ? null : top._height,
            sheet: top.widget.sheet,
          );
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

/// Whether [context] is a page in a phone's [PhonePageFrame]: it then
/// takes a [PhonePageHeader], puts its buttons in the bar, and draws no STOP of
/// its own.
bool phonePageOf(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<_PhonePageScope>() != null;

/// Whether [context] is such a page with the phone held sideways: a low header,
/// and the page's parts beside each other, in rows as high as the panels'.
bool phonePageSideways(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<_PhonePageScope>()?.side ??
    false;

/// Whether a sideways page has height to spare: a phone has not, so it folds
/// its lists.
bool phonePageTall(BuildContext context) =>
    MediaQuery.sizeOf(context).height * _PageZoom.of(context) >= 700;

/// How much larger than on a phone the pictures of an upright page's grid are,
/// in steps by the window's width. Sideways the page itself is drawn larger. 1
/// in Standard.
double phonePageTiles(BuildContext context) =>
    !phonePageOf(context) || phonePageSideways(context)
    ? 1
    : switch (MediaQuery.sizeOf(context).width) {
        < 1000 => 1,
        < 1600 => 1.3,
        _ => 1.6,
      };

/// The margins of a page's parts sideways: level with the bar at the bottom,
/// and up to it at the right, where the bar has a margin of its own.
double phonePageFoot(BuildContext context) => math.max(
  kSidewaysEdge.bottom / _PageZoom.of(context),
  MediaQuery.paddingOf(context).bottom,
);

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
/// letters, and [about] at the right. Sideways one low row, [about] against its
/// right edge at the width it needs, the title a little smaller rather than cut.
class PhonePageHeader extends StatelessWidget {
  const PhonePageHeader({
    super.key,
    required this.title,
    this.titleKey,
    this.about,
    this.note,
    this.onBack,
    this.backKey,
  });

  final String title;
  final Key? titleKey;
  final Widget? about;

  /// Sideways, before [about], as long as the title leaves it the room.
  final String? note;

  /// Null: the page closes.
  final VoidCallback? onBack;
  final Key? backKey;

  /// The sideways header at 1x text, its margins with it.
  static const double sidewaysHeight = 55;

  Widget _sideways(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(0, kSidewaysEdge.top, 0, 3),
    child: LayoutBuilder(
      builder: (context, room) => Row(
        spacing: AraSpace.s8,
        children: [
          IconButton(
            key: backKey,
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: onBack ?? () => Navigator.of(context).maybePop(),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            alignment: Alignment.centerLeft,
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            // Smaller than the finger's 44 px, for the height.
            icon: const DecoratedBox(
              decoration: BoxDecoration(
                color: AraColors.bgInput,
                shape: BoxShape.circle,
              ),
              child: SizedBox.square(
                dimension: 36,
                child: Icon(
                  Icons.arrow_back,
                  size: 20,
                  color: AraColors.textPrimary,
                ),
              ),
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, left) => _name(context, left.maxWidth),
            ),
          ),
          if (about != null)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: room.maxWidth * 0.65),
              child: DefaultTextStyle.merge(
                style: kSimpleUnit,
                textAlign: TextAlign.right,
                child: about!,
              ),
            ),
        ],
      ),
    ),
  );

  /// The title, and [note] after it, in [room].
  Widget _name(BuildContext context, double room) {
    final small = MediaQuery.textScalerOf(context);
    final large = small.clamp(maxScaleFactor: _maxTitleScale);
    final style = kSimpleHeading.copyWith(
      fontSize: AraFontSize.simpleReading,
      fontWeight: FontWeight.w700,
    );
    double wide(String text, TextStyle style, TextScaler scaler) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width.ceilToDouble() + 1;
      painter.dispose();
      return width;
    }

    final needs = wide(title, style, large);
    final note = this.note;
    return Row(
      spacing: AraSpace.s4,
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              key: titleKey,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textScaler: large,
              style: style.copyWith(
                fontSize:
                    AraFontSize.simpleReading *
                    (room / needs).clamp(_leastTitle, 1),
              ),
            ),
          ),
        ),
        if (note != null &&
            needs + AraSpace.s12 + wide(note, kSimpleUnit, small) <= room)
          Padding(
            padding: const EdgeInsets.only(right: AraSpace.s4),
            child: Text(note, maxLines: 1, style: kSimpleUnit),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) =>
      (phonePageOf(context)
          ? phonePageSideways(context)
          : phoneIsSideways(context))
      ? _sideways(context)
      : Padding(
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
            // On a phone it takes the width it needs.
            child: Align(
              alignment: Alignment.centerRight,
              widthFactor: MediaQuery.sizeOf(context).width < 600 ? 1 : null,
              heightFactor: 1,
              child: DefaultTextStyle.merge(
                style: kSimpleUnit,
                textAlign: TextAlign.right,
                child: about!,
              ),
            ),
          ),
      ],
    ),
  );
}

const _maxTitleScale = 1.3;

/// The smallest a sideways title gets, of its size, before it is cut.
const _leastTitle = 0.6;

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
      phonePageSideways(context)
          // Two lines of [about] at large text.
          ? math.max(
              PhonePageHeader.sidewaysHeight,
              MediaQuery.textScalerOf(context).scale(13) * 2.8 + 11,
            )
          : math.max(60, MediaQuery.textScalerOf(context).scale(24) * 1.4 + 16),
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
                Expanded(
                  key: const ValueKey('page'),
                  child: phone ? _PageColumn(child: child) : child,
                ),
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
              picked: on,
              trailing: Padding(
                padding: const EdgeInsets.only(right: AraSpace.s8),
                child: Icon(
                  Icons.check,
                  size: 20,
                  color: on ? AraColors.selectionFg : Colors.transparent,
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
    this.columns = 1,
    this.width,
    required this.onClose,
    required this.child,
  });

  final String title;
  final Widget? about;

  /// Sideways ([PhoneSheet.columns]).
  final int columns;

  /// Sideways at 1x text; null: a panel's width for each column.
  final double? width;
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
  Widget build(BuildContext context) {
    final side = phonePageSideways(context);
    final margin = simpleColumnMargin(context);
    return PopScope(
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
          left: side
              ? math.max(AraSpace.s8, MediaQuery.paddingOf(context).left)
              : margin,
          right: side ? 0 : margin,
          top: side ? AraSpace.s8 : kSimpleInset,
          bottom: side ? phonePageFoot(context) : 0,
          child: _PageSheetPlace(
            width: widget.width ?? kSidewaysPanelWidth * widget.columns,
            child: PhoneSheet(
              columns: widget.columns,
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
}

/// Over the bar at its width; sideways beside the bar, in the bottom corner, as
/// wide as its columns need.
class _PageSheetPlace extends StatelessWidget {
  const _PageSheetPlace({required this.width, required this.child});

  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final side = phonePageSideways(context);
    return Align(
      alignment: side ? Alignment.bottomRight : Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: side
              ? width * simpleRailScale(context)
              : double.infinity,
        ),
        child: child,
      ),
    );
  }
}

/// The bar itself: the deck's panel, menu button and STOP, with the page's
/// buttons between them. Large text gives the buttons a row of their own.
class _PageBar extends StatelessWidget {
  const _PageBar({
    required this.side,
    required this.icon,
    required this.label,
    required this.tools,
    required this.stop,
    required this.menuOpen,
    required this.onMenu,
  });

  final bool side;
  final IconData icon;
  final String label;
  final List<PhoneTool> tools;
  final Widget stop;
  final bool menuOpen;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final scale = simpleRailScale(context);
    final menu = onMenu == null
        ? const SizedBox.shrink()
        : CompanionMenuButton(
            icon: icon,
            label: label,
            semanticLabel: context.l10n.shellModeSemantics(label),
            open: menuOpen,
            width: side ? double.infinity : 72 * scale,
            onTap: onMenu!,
          );
    if (side) {
      return SizedBox(
        width: kSideBarWidth * scale,
        child: CompanionSideBarFrame(
          stop: stop,
          children: [
            menu,
            for (final t in tools)
              CompanionDeckButton(
                key: t.key,
                icon: t.icon,
                label: t.label,
                selected: t.selected,
                lit: t.lit,
                onTap: t.onTap,
                width: double.infinity,
              ),
          ],
        ),
      );
    }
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
