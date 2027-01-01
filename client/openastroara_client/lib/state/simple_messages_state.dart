import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/ara_colors.dart';
import 'simple_mode_state.dart';

/// Simple Mode's message pills (ALP-4825): no popups, so results, errors and
/// questions show as pills in the top-left corner.
enum SimpleMessageKind {
  /// Green dot; fades after [kSimpleResultLife].
  result,

  /// Red outline; fades after [kSimpleErrorLife] on screen, or on ×.
  error,

  /// Amber outline; stays until dismissed: done, but the rig needs a look (an
  /// Emergency Stop that went through).
  warning,

  /// Amber outline with its buttons; stays until answered.
  question,

  /// Amber dot and outline; fades after [kSimpleResultLife]: the action was
  /// refused (no disk to eject), nothing went wrong.
  refused,

  /// Grey dot; stays until ×, and never opens or leads by itself: something to
  /// know at any time (a newer version of the app).
  news,

  /// Blue ring; stays, always first, for as long as the gear moves, and has no
  /// ×. Its button is that move's Stop, also on the folded line.
  moving,
}

/// How long a result pill stays.
const kSimpleResultLife = Duration(seconds: 10); // 6 until 2026-11-04 (user: too fast)

/// How long a plain message of Standard Mode stays, and how long an error there
/// keeps a newer message waiting.
const kSnackBarTurn = Duration(seconds: 4);

/// How long an error pill stays: longer than a result, but it fades too
/// (user, 2026-11-04: not a sticky pill); × closes it sooner.
const kSimpleErrorLife = Duration(seconds: 20);

/// Where something on screen came from: a tap on its status pill or its
/// message opens it (user, 2026-11-04).
enum SimpleStatusOrigin {
  // A stop on its way (#1911): it has no page, so a tap opens nothing.
  emergencyStop,
  preview,
  plan,
  mount,
  camera,
  // The main camera's exposure that nothing in this app started (#1755).
  mainCameraExposure,
  focuser,
  filterWheel,
  rotator,
  switches,
  flatPanel,
  dome,
  safetyMonitor,
  guiderCamera,
  focus,
  polar,
  // #1971 the Polar Aligner's own line beside the routine's: the card keys its
  // lines by origin, so the two cannot share one.
  polarAligner,
  guide,
  calibration,
}

/// The time a message has left, counted in whole seconds. It stands still while
/// the pointer or the focus is on the message ([held]). A screen reader needs
/// longer: with one on, a message whose time is up stays until a newer one comes.
class MessageTime {
  MessageTime(
    this.life, {
    Duration? turn,
    required this.over,
    required this.newest,
  }) : turn = turn ?? life;

  final Duration life;

  /// How long it keeps a newer message waiting, where one shows at a time.
  final Duration turn;

  /// Takes the message away.
  final VoidCallback over;

  /// Whether no message came after this one.
  final bool Function() newest;

  final held = ValueNotifier(false);
  var _shown = Duration.zero;
  Timer? _tick;

  /// The part of [life] that is left, from 1 to 0.
  double get left =>
      (1 - _shown.inMicroseconds / life.inMicroseconds).clamp(0, 1);

  void start() => _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
    if (held.value) return;
    _shown += const Duration(seconds: 1);
    if (_shown < turn) return;
    if (newest() &&
        (_shown < life ||
            WidgetsBinding
                .instance
                .platformDispatcher
                .accessibilityFeatures
                .accessibleNavigation)) {
      return;
    }
    stop();
    over();
  });

  void stop() => _tick?.cancel();
}

/// Holds [time] while the pointer or the focus is on [child].
class HoldsTime extends StatefulWidget {
  const HoldsTime({super.key, required this.time, required this.child});

  /// Null: the message has no end of its own.
  final MessageTime? time;
  final Widget child;

  @override
  State<HoldsTime> createState() => _HoldsTimeState();
}

class _HoldsTimeState extends State<HoldsTime> {
  var _pointer = false;
  var _focus = false;

  void _tell() => widget.time?.held.value = _pointer || _focus;

  @override
  void dispose() {
    widget.time?.held.value = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    opaque: false,
    onEnter: (_) {
      _pointer = true;
      _tell();
    },
    onExit: (_) {
      _pointer = false;
      _tell();
    },
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onFocusChange: (on) {
        _focus = on;
        _tell();
      },
      child: widget.child,
    ),
  );
}

class SimpleMessageAction {
  const SimpleMessageAction(this.label, this.onPressed);
  final String label;
  final VoidCallback onPressed;
}

class SimpleMessage {
  const SimpleMessage({
    required this.id,
    required this.kind,
    required this.title,
    this.detail,
    this.actions = const [],
    this.origin,
    this.sticky = false,
    this.fromRig = false,
    this.urgent = false,
    this.bothLooks = false,
    int? raised,
  }) : raised = raised ?? id;

  final int id;

  /// Its place in the order of asking: its [id], or later when it was asked
  /// again ([SimpleMessagesNotifier.raise]).
  final int raised;

  /// It answers a tap just made, or cannot wait: on a phone it opens over the
  /// Rig setup sheet too.
  final bool urgent;
  final SimpleMessageKind kind;
  final String title;
  final String? detail;

  /// A question's buttons, the last one the main answer.
  final List<SimpleMessageAction> actions;

  /// What a tap on the pill opens, when known.
  final SimpleStatusOrigin? origin;

  /// An error that waits to be read (an Emergency Stop's failed rung):
  /// it never fades, only × closes it.
  final bool sticky;

  /// One of the rig's notices, or an Emergency Stop that this app missed: it can
  /// stay up all night, so Monitor's top line puts what is wrong now before it.
  final bool fromRig;

  /// Standard Mode shows it too, over Emergency Stop's bar, so it stays when
  /// the look changes. For a question: its answers must not need the shell that
  /// asked.
  final bool bothLooks;

  /// Something is wrong or waits for an answer.
  bool get needsPerson => switch (kind) {
    SimpleMessageKind.error ||
    SimpleMessageKind.warning ||
    SimpleMessageKind.question => true,
    SimpleMessageKind.result ||
    SimpleMessageKind.refused ||
    SimpleMessageKind.news ||
    SimpleMessageKind.moving => false,
  };

  SimpleMessage _with({int? raised, String? detail}) => SimpleMessage(
    id: id,
    kind: kind,
    title: title,
    detail: detail ?? this.detail,
    actions: actions,
    origin: origin,
    sticky: sticky,
    fromRig: fromRig,
    urgent: urgent || raised != null,
    bothLooks: bothLooks,
    raised: raised ?? this.raised,
  );
}

/// True while Simple Mode's shell is the screen on top, showing its own
/// pills: the layer over every route draws them only when it is not.
class SimpleShellOnTopNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool onTop) {
    // Called a frame late: the container may be gone (a closing test).
    if (ref.mounted) state = onTop;
  }
}

final simpleShellOnTopProvider =
    NotifierProvider<SimpleShellOnTopNotifier, bool>(
      SimpleShellOnTopNotifier.new,
    );

/// The pills showing, newest first, after a move that can be stopped.
class SimpleMessagesNotifier extends Notifier<List<SimpleMessage>> {
  var _next = 0;

  /// The newest message the person folded away on a phone, on the main screen
  /// or on a page over it: neither opens it again by itself.
  int foldedTo = -1;
  final _times = <int, MessageTime>{};

  /// The time a result or a refusal has left; null for any other message.
  MessageTime? timeOf(int id) => _times[id];

  /// Whether no message came after this one.
  bool isNewest(int id) => !state.any((m) => m.id > id);

  @override
  List<SimpleMessage> build() {
    ref.onDispose(() {
      for (final t in _times.values) {
        t.stop();
      }
    });
    return const [];
  }

  int show(
    SimpleMessageKind kind,
    String title, {
    String? detail,
    List<SimpleMessageAction> actions = const [],
    SimpleStatusOrigin? origin,
    bool sticky = false,
    bool fromRig = false,
    bool urgent = false,
    bool bothLooks = false,
  }) {
    final id = _next++;
    // Before the state: the pill that shows it reads its time.
    if (kind == SimpleMessageKind.result || kind == SimpleMessageKind.refused) {
      _times[id] = MessageTime(
        kSimpleResultLife,
        over: () => dismiss(id),
        newest: () => isNewest(id),
      )..start();
    }
    state = _movingFirst([
      SimpleMessage(
        id: id,
        kind: kind,
        title: title,
        detail: detail,
        actions: actions,
        origin: origin,
        sticky: sticky,
        fromRig: fromRig,
        urgent: urgent,
        bothLooks: bothLooks,
      ),
      ...state,
    ]);
    return id;
  }

  static List<SimpleMessage> _movingFirst(List<SimpleMessage> messages) => [
    for (final first in [true, false])
      for (final m in messages)
        if ((m.kind == SimpleMessageKind.moving) == first) m,
  ];

  /// Asked again by a tap while it still shows: first in the list, and on a
  /// phone it opens again if it was folded away.
  void raise(int id) {
    final asked = state.where((m) => m.id == id).firstOrNull;
    if (asked == null) return;
    state = _movingFirst([
      asked._with(raised: _next++),
      for (final m in state)
        if (m.id != id) m,
    ]);
  }

  /// What it says has changed while it shows; it keeps its place.
  void reword(int id, String detail) => state = [
    for (final m in state) m.id == id ? m._with(detail: detail) : m,
  ];

  /// The shell closed: drops its questions, but for those that the other look
  /// takes over.
  void dismissQuestions() {
    // Called a frame late: the container may be gone (a closing test).
    if (!ref.mounted) return;
    final otherLook = !ref.read(simpleModeActiveProvider);
    state = [
      for (final m in state)
        if (m.kind != SimpleMessageKind.question || otherLook && m.bothLooks) m,
    ];
  }

  /// Runs one of its buttons. A message that waits for an answer goes with it.
  void answer(SimpleMessage message, SimpleMessageAction action) {
    // A warning's or a news line's button is help, not an answer; one of the
    // rig's notices goes when the module that raised it says so.
    if (message.kind != SimpleMessageKind.warning &&
        message.kind != SimpleMessageKind.news &&
        message.kind != SimpleMessageKind.moving &&
        !message.fromRig) {
      dismiss(message.id);
    }
    action.onPressed();
  }

  void dismiss(int id) {
    // Called a frame late: the container may be gone (a closing test).
    if (!ref.mounted) return;
    _times.remove(id)?.stop();
    state = [
      for (final m in state)
        if (m.id != id) m,
    ];
  }
}

final simpleMessagesProvider =
    NotifierProvider<SimpleMessagesNotifier, List<SimpleMessage>>(
      SimpleMessagesNotifier.new,
    );

/// Tells the user what happened: a pill in Simple Mode, the full UI's
/// snackbar otherwise ("[title]: [detail]", red when [error] unless
/// [snackBarRed] says otherwise, so the full UI keeps its look), each with
/// [action] as its button. An error, or one with a button, stays 20 s there
/// (4 s when a newer message waits behind it); a [sticky] one is no snackbar but
/// waits, in both looks, until it is closed. The answer takes the message off
/// the screen again.
typedef UserNotify = VoidCallback Function(
  String title, {
  String? detail,
  bool error,
  bool? snackBarRed,
  Duration? snackBarDuration,
  bool warning,
  bool refused,
  bool sticky,
  SimpleMessageAction? action,
});

/// A [UserNotify] for [context], captured before any await (the context may
/// be gone when the answer arrives); its pills open [origin] when tapped.
UserNotify userNotifier(BuildContext context, {SimpleStatusOrigin? origin}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final messenger = ScaffoldMessenger.maybeOf(context);
  return (
    String title, {
    String? detail,
    bool error = false,
    bool? snackBarRed,
    Duration? snackBarDuration,
    bool warning = false,
    bool refused = false,
    bool sticky = false,
    SimpleMessageAction? action,
  }) {
    if (sticky || container.read(simpleModeActiveProvider)) {
      final messages = container.read(simpleMessagesProvider.notifier);
      final id = messages.show(
        error
            ? SimpleMessageKind.error
            : warning
            ? SimpleMessageKind.warning
            : refused
            ? SimpleMessageKind.refused
            : SimpleMessageKind.result,
        title,
        detail: detail,
        actions: [?action],
        origin: origin,
        sticky: sticky,
        bothLooks: sticky,
      );
      return () => messages.dismiss(id);
    }
    // Only the one on screen can be closed: another may wait before it, and
    // then it closes as soon as it comes.
    var showing = false;
    var gone = false;
    late final ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? bar;
    bar = messenger?.showSnackBar(
      SnackBar(
        content: Text(detail == null ? title : '$title: $detail'),
        backgroundColor: (snackBarRed ?? error) ? AraColors.accentError : null,
        duration:
            snackBarDuration ??
            (error || action != null
                ? kSimpleErrorLife
                : kSnackBarTurn),
        action: action == null
            ? null
            : SnackBarAction(
                label: action.label,
                onPressed: action.onPressed,
                // The default is near-white on the light snack bar.
                backgroundColor: AraColors.buttonPrimary,
                textColor: AraColors.selectionFg,
              ),
        // With a button it would stay until pressed.
        persist: false,
        onVisible: () {
          showing = true;
          if (gone) bar?.close();
        },
      ),
    );
    unawaited(bar?.closed.whenComplete(() => showing = false));
    return () {
      gone = true;
      if (showing) bar?.close();
    };
  };
}
