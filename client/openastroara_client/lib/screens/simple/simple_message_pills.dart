import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/simple_messages_state.dart';
import '../../state/simple_monitor_state.dart' show monitorShowingProvider;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/reduce_motion.dart';
import 'simple_preview_panel.dart' show SimpleTapTarget, kSimpleText;
import 'simple_shell.dart' show kSimpleInset, simpleFrost, simpleTheme;
import 'simple_status_card.dart' show SimpleCardHairline, NoIntrinsicWidth;

/// A pill's height when its words take one line (two lines grow it).
const double kSimpleMessageHeight = 48;

/// An open panel, or a page over the shell, folds the messages into one line,
/// so neither covers the other. A tap opens
/// them on top. So does a new message that needs the person, by itself.
class SimpleMessageFold {
  /// The newest message already seen folded.
  int? _seen;

  /// The newest message when the fold began: an urgent one after it opens
  /// even while quiet.
  int _began = -1;
  bool _open = false;

  /// How the phone was held, and whether every message showed whole there.
  bool? _side;
  bool _whole = false;

  /// Whether the messages show in full. [foldedTo]: the newest one the person
  /// folded away. [quiet]: nothing the person opened is up (the Rig setup sheet
  /// came by itself), so only an urgent message opens over it. [lineHidden]: a
  /// window has the line's place, so a refusal and a result open too, or nobody
  /// sees them.
  /// [side]: a phone held sideways. [whole]: its panel's header shows them
  /// whole, so none has to open over the panel; a turn that ends this opens
  /// them, for nobody folded them.
  bool opened(
    List<SimpleMessage> messages, {
    required bool folds,
    required int foldedTo,
    bool quiet = false,
    bool lineHidden = false,
    bool side = false,
    bool whole = false,
  }) {
    final turnedFromWhole = _side != null && _side != side && _whole;
    _side = side;
    _whole = !folds || whole;
    if (!folds) _seen = null;
    if (!folds || messages.isEmpty) _open = false;
    if (!folds) return false;
    if (turnedFromWhole) {
      _seen = _began = -1;
    } else if (_seen == null) {
      _began = _newest(messages);
    }
    if (quiet || whole || _seen == null) _seen = _newest(messages);
    return _open ||
        messages.any(
          (m) =>
              m.raised > math.max(m.urgent ? _began : _seen!, foldedTo) &&
              (m.needsPerson || lineHidden && m.kind != SimpleMessageKind.news),
        );
  }

  void open() => _open = true;

  /// Folds them again, by the person, on every screen.
  void close(SimpleMessagesNotifier messages, List<SimpleMessage> shown) {
    _open = false;
    messages.foldedTo = math.max(messages.foldedTo, _newest(shown));
  }

  static int _newest(List<SimpleMessage> messages) =>
      messages.fold(-1, (newest, m) => math.max(newest, m.raised));
}

/// The messages, newest on top, as many as fit [maxHeight], the rest folded into one "+N more" entry that shows them all. In
/// the status card ([inCard]) they are entries under the status lines, each
/// behind a hairline; otherwise (a page pushed over the shell, the safety
/// alarm) they are free-standing pills (ALP-4825).
class SimpleMessagePills extends ConsumerStatefulWidget {
  const SimpleMessagePills({
    super.key,
    required this.maxHeight,
    this.viewHeight = double.infinity,
    this.onOpen,
    this.inCard = false,
    this.folded = false,
    this.countOnly = false,
    this.onFold,
    this.side = false,
    this.header = false,
  });

  final double maxHeight;

  /// What is in view of them before they scroll: a question with one answer
  /// keeps to it, so that its button is in sight.
  final double viewHeight;

  /// On a phone held sideways: an entry is 44 px, its detail under its title.
  final bool side;

  /// In a panel's header: whole when it fits there, else folded.
  final bool header;

  /// One line: the newest message, cut to fit, and how many more there are.
  final bool folded;

  /// Folded beside a status line, which has the words' room: the count alone.
  final bool countOnly;

  /// Opens the folded line, or folds the messages again.
  final VoidCallback? onFold;

  /// Drawn as entries of the status card, which owns the frost and border.
  final bool inCard;

  /// Opens what a message came from, on a tap (user, 2026-11-04).
  final ValueChanged<SimpleStatusOrigin>? onOpen;

  @override
  ConsumerState<SimpleMessagePills> createState() => _SimpleMessagePillsState();
}

class _SimpleMessagePillsState extends ConsumerState<SimpleMessagePills> {
  bool _all = false;

  // An error fades after a while on screen (user, 2026-11-04: not a sticky
  // pill); the timers live with the pills, so none outlives the screen.
  final _fades = <int, MessageTime>{};

  void _fadeErrors(List<SimpleMessage> messages) {
    final ids = {for (final m in messages) m.id};
    _fades.removeWhere((id, t) {
      if (ids.contains(id)) return false;
      t.stop();
      return true;
    });
    for (final m in messages) {
      if (m.kind != SimpleMessageKind.error ||
          m.sticky ||
          _fades.containsKey(m.id)) {
        continue;
      }
      _fades[m.id] = MessageTime(
        kSimpleErrorLife,
        over: () => ref.read(simpleMessagesProvider.notifier).dismiss(m.id),
        newest: () => ref.read(simpleMessagesProvider.notifier).isNewest(m.id),
      )..start();
    }
  }

  @override
  void dispose() {
    for (final t in _fades.values) {
      t.stop();
    }
    super.dispose();
  }

  MessageTime? _timeOf(SimpleMessage m) =>
      _fades[m.id] ?? ref.read(simpleMessagesProvider.notifier).timeOf(m.id);

  @override
  Widget build(BuildContext context) {
    final messages = ref.watch(simpleMessagesProvider);
    _fadeErrors(messages);
    if (messages.isEmpty) return const SizedBox.shrink();
    if (widget.header) {
      return LayoutBuilder(
        builder: (context, room) =>
            simpleMessagesWholeWidth(context, messages) <= room.maxWidth
            ? IntrinsicWidth(
                child: _Pill(
                  key: ValueKey(messages.first.id),
                  message: messages.first,
                  time: _timeOf(messages.first),
                  side: true,
                  onMore: () {},
                  onOpen: messages.first.origin == null || widget.onOpen == null
                      ? null
                      : () => widget.onOpen!(messages.first.origin!),
                ),
              )
            : _FoldedLine(
                messages: messages,
                inCard: false,
                countOnly:
                    room.maxWidth <=
                    160 * MediaQuery.textScalerOf(context).scale(1),
                onTap: widget.onFold,
                header: true,
              ),
      );
    }
    if (widget.folded) {
      return _FoldedLine(
        messages: messages,
        inCard: widget.inCard,
        countOnly: widget.countOnly,
        onTap: widget.onFold,
      );
    }
    // Budgeted at one line a pill plus the gap; a two-line pill can push the
    // stack a few pixels past it.
    const step = kSimpleMessageHeight + AraSpace.s8;
    // No limit (the immersive view): every message shows.
    var fit = widget.maxHeight.isFinite
        ? ((widget.maxHeight + AraSpace.s8) / step).floor()
        : messages.length;
    if (fit < messages.length) fit = ((widget.maxHeight - 44) / step).floor();
    fit = fit.clamp(1, messages.length);
    final folded = !_all && fit < messages.length;
    final shown = folded ? messages.take(fit).toList() : messages;
    // No room under the newest pill for the fold (a short window, or under
    // the Preflight row): the count rides at the end of that pill instead.
    final inline = folded && widget.maxHeight < step + 44;
    final more = messages.length - fit;
    void toggle() => setState(() => _all = !_all);
    final inCard = widget.inCard;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: inCard
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.start,
      spacing: inCard ? 0 : AraSpace.s8,
      children: [
        for (final (i, m) in shown.indexed) ...[
          if (inCard && i > 0) const SimpleCardHairline(),
          _Pill(
            key: ValueKey(m.id),
            inCard: inCard,
            side: widget.side,
            message: m,
            time: _timeOf(m),
            viewHeight:
                widget.viewHeight - (widget.onFold == null ? 0 : 44 + AraSpace.s8),
            more: inline && m == shown.first ? more : null,
            onMore: toggle,
            onOpen: m.origin == null || widget.onOpen == null
                ? null
                : () => widget.onOpen!(m.origin!),
          ),
        ],
        if (widget.onFold != null ||
            (folded && !inline) ||
            (_all && messages.length > fit)) ...[
          if (inCard) const SimpleCardHairline(),
          Semantics(
            button: true,
            child: _framed(
              inCard,
              Material(
              color: inCard ? Colors.transparent : AraColors.overlayScrim,
              shape: RoundedRectangleBorder(
                side: inCard
                    ? BorderSide.none
                    : const BorderSide(color: AraColors.border),
                borderRadius: BorderRadius.circular(AraRadius.simplePanel),
              ),
              child: InkWell(
                key: const Key('simple-messages-more'),
                borderRadius: BorderRadius.circular(AraRadius.simplePanel),
                onTap: widget.onFold ?? toggle,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  alignment: Alignment.center,
                  child: Text(
                    folded
                        ? context.l10n.pillsMore(more)
                        : context.l10n.pillsShowFewer,
                    style: kSimpleText.copyWith(color: AraColors.textSecondary),
                  ),
                ),
              ),
            ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Standard Mode's messages that wait until they are read (a stop that
/// failed) or answered (a question from before a change of look), newest first,
/// over the bar that has Emergency Stop. They take room
/// of their own, so they cover neither the button nor the page, and a snackbar
/// comes up above them.
class StandardWaitingMessages extends ConsumerWidget {
  const StandardWaitingMessages({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final messages = [
      for (final m in ref.watch(simpleMessagesProvider))
        if (m.bothLooks) m,
    ];
    // Monitor's top line has the message.
    if (messages.isEmpty || ref.watch(monitorShowingProvider)) {
      return const SizedBox.shrink();
    }
    final height = MediaQuery.sizeOf(context).height;
    return Theme(
      data: simpleTheme(Theme.of(context)),
      child: Material(
        color: AraColors.bgPanel,
        shape: Border(
          top: BorderSide(
            color: _colours(messages.first.kind).$2 ?? AraColors.border,
          ),
        ),
        child: ConstrainedBox(
          // The page keeps most of its room: more than this scrolls.
          constraints: BoxConstraints(maxHeight: height * 0.3),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, m) in messages.indexed) ...[
                  if (i > 0) const SimpleCardHairline(),
                  _Pill(
                    key: ValueKey(m.id),
                    inCard: true,
                    side: true,
                    wordsHeight: height * 0.2,
                    message: m,
                    onMore: () {},
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A message's dot, and its outline when it stands free.
(Color, Color?) _colours(SimpleMessageKind kind) => switch (kind) {
  SimpleMessageKind.result => (AraColors.accentConnected, null),
  SimpleMessageKind.refused ||
  SimpleMessageKind.warning => (AraColors.accentWarning, AraColors.accentWarning),
  SimpleMessageKind.error => (AraColors.accentError, AraColors.accentError),
  SimpleMessageKind.question => (AraColors.accentBusy, AraColors.accentBusy),
  SimpleMessageKind.news => (AraColors.textSecondary, null),
  SimpleMessageKind.moving => (AraColors.accentInfo, null),
};

/// A message's dot: a ring for what changes now (DESIGN.md, the status colours).
Widget _dot(SimpleMessageKind kind) => Icon(
  kind == SimpleMessageKind.moving ? Icons.circle_outlined : Icons.circle,
  size: 10,
  color: _colours(kind).$1,
);

/// A move with its Stop as a line of a page that draws no pills (Monitor).
class SimpleMovingLine extends ConsumerWidget {
  const SimpleMovingLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final moving = ref.watch(
      simpleMessagesProvider.select(
        (all) => all
            .where((m) => m.kind == SimpleMessageKind.moving)
            .firstOrNull,
      ),
    );
    if (moving == null) return const SizedBox.shrink();
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 2,
      child: Row(
        spacing: 10,
        children: [
          _dot(moving.kind),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                moving.title,
                style: kSimpleText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          _StopMove(moving),
        ],
      ),
    );
  }
}

/// The Stop of a move: outlined in red, as the sky card's.
class _StopMove extends StatelessWidget {
  const _StopMove(this.message);

  final SimpleMessage message;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    key: const Key('simple-stop-mount'),
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(44, 36),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      tapTargetSize: MaterialTapTargetSize.padded,
      foregroundColor: AraColors.errorText,
      side: const BorderSide(color: AraColors.accentError, width: 2),
    ),
    onPressed: message.actions.first.onPressed,
    // Shrinks on a narrow line rather than breaking the word.
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(message.actions.first.label, softWrap: false),
    ),
  );
}

/// Whether a message is a line or two with at most one button at its end.
bool _short(SimpleMessage m) =>
    m.kind != SimpleMessageKind.question && m.actions.length <= 1;

/// How wide a sideways panel's header has to be to show [messages] whole;
/// infinite when it can't: more than one, or one that asks something.
double simpleMessagesWholeWidth(
  BuildContext context,
  List<SimpleMessage> messages,
) {
  final m = messages.firstOrNull;
  if (m == null) return 0;
  if (messages.length > 1 || !_short(m)) return double.infinity;
  // Not DefaultTextStyle: the shell asks from above its Scaffold.
  final base = Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
  double width(String text, TextStyle style) {
    final p = TextPainter(
      text: TextSpan(
        text: text,
        style: base.merge(style),
      ),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: TextDirection.ltr,
    )..layout();
    final w = p.width;
    p.dispose();
    return w;
  }

  final words = math.max(
    width(m.title, kSimpleText),
    m.detail == null ? 0.0 : width(m.detail!, _detailStyle),
  );
  // Its dot and gaps, the button's own padding, the x (each a bit over).
  return words +
      40 +
      (m.actions.isEmpty
          ? 0
          : width(
                  m.actions.first.label,
                  Theme.of(context).textTheme.labelLarge ?? kSimpleText,
                ) +
                36) +
      (_closes(context, m) ? 48 : 16);
}

const _detailStyle = TextStyle(fontSize: AraFontSize.simpleUnit);

bool _closes(BuildContext context, SimpleMessage m) =>
    m.kind == SimpleMessageKind.error ||
    _staysUntilClosed(m) ||
    // With a screen reader on a result does not go by itself.
    (m.kind != SimpleMessageKind.question &&
        m.kind != SimpleMessageKind.moving &&
        MediaQuery.accessibleNavigationOf(context));

/// Its action is help, not an answer: only × closes it.
bool _staysUntilClosed(SimpleMessage m) =>
    m.kind == SimpleMessageKind.warning || m.kind == SimpleMessageKind.news;

/// The messages folded into one line ([SimpleMessageFold]).
class _FoldedLine extends StatelessWidget {
  const _FoldedLine({
    required this.messages,
    required this.inCard,
    required this.countOnly,
    required this.onTap,
    this.header = false,
  });

  /// In the header of a sideways panel: a little lower and tighter.
  final bool header;

  final List<SimpleMessage> messages;
  final bool inCard;
  final bool countOnly;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final m = messages.first;
    final outline = _colours(m.kind).$2;
    final moving = m.kind == SimpleMessageKind.moving;
    // A narrow header at large text: the room is for the Stop.
    final stopOnly =
        moving && header && MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final more = messages.length - (countOnly ? 0 : 1);
    final words = [m.title, ?m.detail].join(' · ');
    // The panel under it starts at one line's height: past 2x the words stop
    // growing here, and opened they have their full size.
    final line = Semantics(
      button: true,
      liveRegion: true,
      // Whole for a screen reader, however short it is cut.
      label: [
        words,
        if (messages.length > 1)
          context.l10n.pillsMoreSemantics(messages.length - 1),
      ].join(', '),
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        key: const Key('simple-messages-folded'),
        borderRadius: BorderRadius.circular(AraRadius.simplePanel),
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(
            minHeight: header ? 42 : kSimpleMessageHeight,
          ),
          padding: EdgeInsets.symmetric(horizontal: header ? 10 : 14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: header ? 6 : 10,
            children: [
              _dot(m.kind),
              if (!countOnly && !stopOnly)
                Flexible(
                  child: Text(
                    words,
                    style: kSimpleText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (more > 0 && !stopOnly)
                Text(
                  context.l10n.pillsMoreShort(more),
                  style: kSimpleText.copyWith(color: AraColors.textSecondary),
                ),
              const Icon(
                Icons.unfold_more,
                size: 18,
                color: AraColors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 2,
      child: _framed(
        inCard,
        Material(
          color: inCard ? Colors.transparent : AraColors.overlayScrim,
          shape: RoundedRectangleBorder(
            side: inCard
                ? BorderSide.none
                : BorderSide(color: outline ?? AraColors.border),
            borderRadius: BorderRadius.circular(AraRadius.simplePanel),
          ),
          child: moving
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    stopOnly ? line : Flexible(child: line),
                    Flexible(
                      flex: stopOnly ? 1 : 0,
                      child: Padding(
                        padding: const EdgeInsets.only(right: AraSpace.s8),
                        child: _StopMove(m),
                      ),
                    ),
                  ],
                )
              : line,
        ),
      ),
    );
  }
}

/// Free-standing pills carry their own frost; in the card it is the card's.
Widget _framed(bool inCard, Widget child) =>
    inCard ? child : simpleFrost(child);

class _Pill extends ConsumerWidget {
  const _Pill({
    super.key,
    required this.message,
    this.time,
    this.more,
    required this.onMore,
    this.onOpen,
    this.inCard = false,
    this.side = false,
    this.wordsHeight,
    this.viewHeight = double.infinity,
  });

  final SimpleMessage message;

  /// Across the window ([StandardWaitingMessages]): always one row, with its
  /// button in sight, for higher words than this scroll.
  final double? wordsHeight;

  /// [SimpleMessagePills.viewHeight], less what is under it.
  final double viewHeight;

  /// The time it has left; null when it stays.
  final MessageTime? time;

  /// On a phone held sideways ([SimpleMessagePills.side]).
  final bool side;

  /// An entry of the status card: no frost, border or outline of its own.
  final bool inCard;

  /// Opens what it came from.
  final VoidCallback? onOpen;

  /// Messages folded behind this one, shown as "+N" at its end when there is
  /// no room for the fold below it.
  final int? more;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = message;
    final notifier = ref.read(simpleMessagesProvider.notifier);
    final outline = _colours(m.kind).$2;
    final reduced = reduceMotionOf(context);
    // A warning stays and can run long: its × and dot keep to its first line,
    // and its action goes under the words so they keep the width.
    final warning = m.kind == SimpleMessageKind.warning;
    final question = m.kind == SimpleMessageKind.question;
    // A question stacks too: its words take the pill's width, its answers go
    // underneath (#1745).
    // So does an error with a choice (the morning message: Review, OK).
    // So does a failed stop, whose words are long (#1911).
    final stopFailed = m.sticky && !m.fromRig && m.actions.isNotEmpty;
    // Sideways a short one is one row, its detail under its title. Large text
    // beside a button would break a failed stop's words.
    final row =
        side &&
        _short(m) &&
        !(inCard &&
            wordsHeight == null &&
            stopFailed &&
            MediaQuery.textScalerOf(context).scale(1) > 1.3);
    final stacked =
        !row &&
        (_staysUntilClosed(m) ||
            question ||
            m.actions.length > 1 ||
            stopFailed);
    final actionBelow = stacked && m.actions.isNotEmpty;
    // Its words scroll over its one button. Never lower than that button, on
    // three lines, and a line of words.
    final keepsButton =
        question && m.actions.length == 1 && viewHeight.isFinite;
    Widget words(Widget child) => keepsButton
        ? Flexible(
            // The live region says them: a scroll view would keep them from it.
            child: ExcludeSemantics(
            // At their end a drag moves the messages on.
            child: NotificationListener<OverscrollNotification>(
              onNotification: (drag) {
                final all = Scrollable.maybeOf(context)?.position;
                all?.jumpTo(
                  (all.pixels + drag.overscroll).clamp(
                    all.minScrollExtent,
                    all.maxScrollExtent,
                  ),
                );
                return true;
              },
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: child,
              ),
            ),
            ),
          )
        : child;
    // A warning's first line grows with the text size; its dot and × follow.
    final line = TextPainter(
      text: TextSpan(
        text: 'Ag',
        style: DefaultTextStyle.of(context).style.merge(kSimpleText),
      ),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: TextDirection.ltr,
    )..layout();
    final firstLineCentre = 14 + line.height / 2;
    line.dispose();
    return HoldsTime(
      time: time,
      child: Semantics(
      // Read out as it appears.
      liveRegion: true,
      container: true,
      label: keepsButton ? [m.title, ?m.detail].join(' · ') : null,
      button: onOpen != null,
      onTap: onOpen,
      child: SimpleTapTarget(
        onTap: onOpen,
        child: _framed(
        inCard,
        Container(
        key: Key('simple-message-${m.id}'),
        constraints: BoxConstraints(
          minHeight: side ? 42 : kSimpleMessageHeight,
          maxHeight: keepsButton
              ? math.max(viewHeight, MediaQuery.textScalerOf(context).scale(110))
              : double.infinity,
        ),
        padding: EdgeInsets.only(left: side ? 12 : 14, right: side ? 0 : 4),
        decoration: inCard
            ? (warning
                  ? BoxDecoration(
                      color: AraColors.accentWarning.withValues(alpha: 0.12),
                    )
                  : null)
            : BoxDecoration(
                color: AraColors.overlayScrim,
                borderRadius: BorderRadius.circular(AraRadius.simplePanel),
                border: Border.all(color: outline ?? AraColors.border),
              ),
        child: Stack(
          children: [
            Row(
              spacing: row ? 6 : 10,
              crossAxisAlignment: stacked
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: stacked ? firstLineCentre - 5 : 0),
                  child: _dot(m.kind),
                ),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      words(Padding(
                    // A warning's first line sits level with its ×.
                    padding: row
                        ? const EdgeInsets.symmetric(vertical: 2)
                        : EdgeInsets.only(top: stacked ? 14 : 6, bottom: 6),
                    child: row
                        ? _Scrolls(
                            height: wordsHeight,
                            child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(m.title, style: kSimpleText),
                              if (m.detail != null)
                                Text(
                                  m.detail!,
                                  style: _detailStyle.copyWith(
                                    height: 1.2,
                                    color: m.kind == SimpleMessageKind.error
                                        ? AraColors.errorText
                                        : AraColors.textSecondary,
                                  ),
                                ),
                            ],
                          ),
                          )
                        : Text.rich(
                      TextSpan(
                        text: m.title,
                        children: [
                          if (m.detail != null) ...[
                            const TextSpan(
                              text: ' · ',
                              style: TextStyle(color: AraColors.textDisabled),
                            ),
                            TextSpan(
                              text: m.detail,
                              style: TextStyle(
                                color: m.kind == SimpleMessageKind.error
                                    ? AraColors.errorText
                                    : AraColors.textSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                      // Whole, however long: an Emergency Stop's summary
                      // was cut at two lines (user, 2026-11-04).
                      style: kSimpleText,
                    ),
                  )),
                      if (question && actionBelow)
                        Padding(
                          padding: const EdgeInsets.only(right: 10, bottom: 10),
                          // Measures its own width (LayoutBuilder): the card is
                          // the full 420 px while a question holds actions.
                          child: NoIntrinsicWidth(
                            child: _QuestionAnswers(
                              labels: [for (final a in m.actions) a.label],
                              onAnswer: (i) => _answer(notifier, i),
                            ),
                          ),
                        )
                      else if (actionBelow)
                        Wrap(
                          children: [
                            for (var i = 0; i < m.actions.length; i++)
                              TextButton(
                                onPressed: () => _answer(notifier, i),
                                // Shrinks in a narrow pill rather than breaking the word.
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(m.actions[i].label, softWrap: false),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
                if (more != null)
                  TextButton(
                    key: const Key('simple-messages-more'),
                    onPressed: onMore,
                    child: Text(
                      context.l10n.pillsMoreShort(more!),
                      semanticsLabel: context.l10n.pillsMoreSemantics(more!),
                    ),
                  ),
                if (m.kind == SimpleMessageKind.moving)
                  Padding(
                    padding: const EdgeInsets.only(right: AraSpace.s8),
                    child: _StopMove(m),
                  )
                else if (row && m.actions.isNotEmpty)
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(44, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: () => _answer(notifier, 0),
                    child: Text(m.actions.first.label),
                  ),
                if (_closes(context, m))
                  Padding(
                    padding: EdgeInsets.only(
                      top: stacked ? math.max(0, firstLineCentre - 24) : 0,
                    ),
                    child: IconButton(
                      tooltip: context.l10n.pillsDismiss,
                      constraints: side
                          ? const BoxConstraints.tightFor(width: 44, height: 44)
                          : null,
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => notifier.dismiss(m.id),
                    ),
                  ),
                if (m.kind != SimpleMessageKind.moving &&
                    m.actions.isNotEmpty &&
                    !actionBelow &&
                    !row)
                  // A message's one action (Undo), there while the pill lasts.
                  TextButton(
                    onPressed: () => _answer(notifier, 0),
                    child: Text(m.actions.first.label),
                  )
                else if (m.kind == SimpleMessageKind.result ||
                    m.kind == SimpleMessageKind.refused)
                  const SizedBox(width: kSimpleInset - 4),
              ],
            ),
            // A result's time left, as a line along its foot.
            if ((m.kind == SimpleMessageKind.result ||
                    m.kind == SimpleMessageKind.refused) &&
                !reduced &&
                time != null &&
                !MediaQuery.accessibleNavigationOf(context))
              Positioned(
                left: 0,
                right: 14,
                bottom: 4,
                child: _TimeLeft(
                  time: time!,
                  color: _colours(m.kind).$1.withValues(alpha: 0.6),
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

  void _answer(SimpleMessagesNotifier notifier, int i) =>
      notifier.answer(message, message.actions[i]);
}

/// [child], scrolling when it is higher than [height]; null: whole.
class _Scrolls extends StatelessWidget {
  const _Scrolls({required this.height, required this.child});

  final double? height;
  final Widget child;

  @override
  Widget build(BuildContext context) => switch (height) {
    null => child,
    final height => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: height),
      child: SingleChildScrollView(child: child),
    ),
  };
}

/// The time a message has left, as a line that runs out. It stands still while
/// the message is held.
class _TimeLeft extends StatefulWidget {
  const _TimeLeft({required this.time, required this.color});

  final MessageTime time;
  final Color color;

  @override
  State<_TimeLeft> createState() => _TimeLeftState();
}

class _TimeLeftState extends State<_TimeLeft>
    with SingleTickerProviderStateMixin {
  late final _left = AnimationController(
    vsync: this,
    duration: widget.time.life,
    // Folded and opened again, or on another page: it goes on.
    value: widget.time.left,
  );

  void _run() => widget.time.held.value ? _left.stop() : _left.reverse();

  @override
  void initState() {
    super.initState();
    widget.time.held.addListener(_run);
    _run();
  }

  @override
  void dispose() {
    widget.time.held.removeListener(_run);
    _left.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _left,
    builder: (_, _) => Align(
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        key: const Key('simple-message-time-left'),
        widthFactor: _left.value,
        child: Container(height: 2, color: widget.color),
      ),
    ),
  );
}

/// A question's answers under its words: one row across the pill's width
/// while every label fits whole, else one full-width button per line (#1745).
/// The filled primary answer stays last.
class _QuestionAnswers extends StatelessWidget {
  const _QuestionAnswers({required this.labels, required this.onAnswer});

  final List<String> labels;
  final ValueChanged<int> onAnswer;

  // A button's side padding (Material 3) plus the gap between buttons.
  static const _buttonChrome = 48.0;
  static const _gap = 6.0;

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(
      Theme.of(context).textTheme.labelLarge,
    );
    final scaler = MediaQuery.textScalerOf(context);
    double width(String label) {
      final p = TextPainter(
        text: TextSpan(text: label, style: style),
        textScaler: scaler,
        textDirection: TextDirection.ltr,
      )..layout();
      final w = p.width;
      p.dispose();
      return w + _buttonChrome;
    }

    Widget button(int i) {
      final label = Text(labels[i], textAlign: TextAlign.center);
      return i == labels.length - 1
          ? FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AraColors.accentBusy,
                foregroundColor: AraColors.bgPrimary,
              ),
              onPressed: () => onAnswer(i),
              child: label,
            )
          : TextButton(onPressed: () => onAnswer(i), child: label);
    }

    return LayoutBuilder(
      builder: (context, box) {
        final needed = labels.fold<double>(0, (sum, l) => sum + width(l)) +
            _gap * (labels.length - 1);
        if (needed <= box.maxWidth) {
          return Row(
            spacing: _gap,
            children: [
              // Shared by need, so each label keeps the width it was measured at.
              for (var i = 0; i < labels.length; i++) Expanded(flex: width(labels[i]).ceil(), child: button(i)),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: _gap,
          children: [for (var i = 0; i < labels.length; i++) button(i)],
        );
      },
    );
  }
}
