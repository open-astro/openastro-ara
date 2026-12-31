import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/simple_messages_state.dart';
import '../state/simple_mode_state.dart';
import '../theme/ara_colors.dart';
import 'sky_atlas/over_sky.dart';

/// The words of a SnackBar's content: Text and rich text, read through the
/// layout widgets around them. Null when there are none to read.
String? simpleSnackBarText(Widget content) {
  final text = switch (content) {
    Text(:final data, :final textSpan) =>
      // U+FFFC marks a widget inside the rich text: not words.
      data ?? textSpan?.toPlainText().replaceAll('￼', ''),
    ProxyWidget(:final child) => simpleSnackBarText(child),
    SingleChildRenderObjectWidget(:final child?) => simpleSnackBarText(child),
    MultiChildRenderObjectWidget(:final children) =>
      children.map(simpleSnackBarText).nonNulls.join(' '),
    _ => null,
  };
  return text == null || text.trim().isEmpty ? null : text.trim();
}

final _failure = RegExp(
  r"\b(failed|failure|couldn.?t|could not|can.?t|cannot|unable|error|falhou|falha|erro|não foi possível)\b",
  caseSensitive: false,
);

/// What pill a SnackBar makes: a red background or words of failure are an
/// error, anything else a result.
SimpleMessageKind simpleSnackBarKind(Color? background, String text) =>
    background == AraColors.accentError ||
        background == AraColors.errorText ||
        _failure.hasMatch(text)
    ? SimpleMessageKind.error
    : SimpleMessageKind.result;

/// Above the Navigator, so every route's snackbar lands here: while Simple
/// Mode is on it shows as a message pill (no popups, ALP-4825). Otherwise it
/// has its [MessageTime]: an error, or one with a button, at least as long as
/// Simple Mode's errors, with a close button.
class SimpleScaffoldMessenger extends ScaffoldMessenger {
  const SimpleScaffoldMessenger({super.key, required super.child});

  @override
  ScaffoldMessengerState createState() => _SimpleScaffoldMessengerState();
}

class _SimpleScaffoldMessengerState extends ScaffoldMessengerState {
  final _times = <MessageTime>{};
  Object? _newest;

  /// The bars that show or wait in Standard Mode, the oldest first.
  final _bars = <SnackBar>[];
  late final ProviderSubscription<bool> _look;

  @override
  void initState() {
    super.initState();
    _look = ProviderScope.containerOf(context, listen: false).listen(
      simpleModeActiveProvider,
      // The look can change while the tree builds.
      (_, simple) => scheduleMicrotask(() {
        if (simple && mounted) _toPills();
      }),
    );
  }

  /// Simple Mode has no snackbars, and one would lie over its STOP: what
  /// Standard Mode still shows goes on there as messages.
  void _toPills() {
    final bars = [..._bars];
    clearSnackBars();
    removeCurrentSnackBar();
    bars.forEach(showSnackBar);
  }

  @override
  void clearSnackBars() {
    // Those that wait go without a word.
    if (_bars.length > 1) _bars.removeRange(1, _bars.length);
    super.clearSnackBars();
  }

  @override
  void dispose() {
    _look.close();
    for (final time in _times) {
      time.stop();
    }
    super.dispose();
  }

  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> _showTimed(
    SnackBar bar,
    AnimationStyle? style,
  ) {
    final waits =
        bar.action != null ||
        // [userNotifier] knows an error whose words do not say so.
        bar.duration == kSimpleErrorLife ||
        simpleSnackBarKind(
              bar.backgroundColor,
              simpleSnackBarText(bar.content) ?? '',
            ) ==
            SimpleMessageKind.error;
    late final ScaffoldFeatureController<SnackBar, SnackBarClosedReason> shown;
    final time = MessageTime(
      waits && bar.duration < kSimpleErrorLife
          ? kSimpleErrorLife
          : bar.duration,
      // One shows at a time: an old error must not hide the news for 20 s.
      turn: waits ? kSnackBarTurn : null,
      over: () => shown.close(),
      newest: () => _newest == shown,
    );
    shown = super.showSnackBar(
      _TimedSnackBar(bar, time, closes: waits),
      snackBarAnimationStyle: style,
    );
    _newest = shown;
    _times.add(time);
    _bars.add(bar);
    unawaited(
      shown.closed.whenComplete(() {
        time.stop();
        _times.remove(time);
        _bars.remove(bar);
      }),
    );
    return shown;
  }

  @override
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showSnackBar(
    SnackBar snackBar, {
    AnimationStyle? snackBarAnimationStyle,
  }) {
    final container = ProviderScope.containerOf(context, listen: false);
    final simple = container.read(simpleModeActiveProvider);
    final text = simple ? simpleSnackBarText(snackBar.content) : null;
    if (text == null) {
      if (simple) {
        debugPrint(
          '[simple] a snackbar with no text to pill: ${snackBar.content}',
        );
      }
      return _showTimed(snackBar, snackBarAnimationStyle);
    }
    final action = snackBar.action;
    container
        .read(simpleMessagesProvider.notifier)
        .show(
          simpleSnackBarKind(snackBar.backgroundColor, text),
          text,
          actions: [
            if (action != null)
              SimpleMessageAction(action.label, action.onPressed),
          ],
        );
    // The caller still gets a controller whose `closed` completes; only the
    // queue's head can be removed, so nothing else may be ahead of this one.
    clearSnackBars();
    removeCurrentSnackBar();
    final controller = super.showSnackBar(snackBar);
    removeCurrentSnackBar();
    return controller;
  }
}

/// [bar] with [time] in place of the framework's own timer, which runs on under
/// the pointer.
class _TimedSnackBar extends SnackBar {
  _TimedSnackBar(this.bar, this.time, {required this.closes, super.key})
    : super(
        content: bar.content,
        behavior: bar.behavior,
        width: bar.width,
        duration: time.life,
        animation: bar.animation,
        persist: true,
      );

  final SnackBar bar;
  final MessageTime time;

  /// It has a close button.
  final bool closes;

  @override
  SnackBar withAnimation(Animation<double> newAnimation, {Key? fallbackKey}) =>
      _TimedSnackBar(
        bar.withAnimation(newAnimation),
        time,
        closes: closes,
        key: bar.key ?? fallbackKey,
      );

  @override
  State<SnackBar> createState() => _TimedSnackBarState();
}

class _TimedSnackBarState extends State<SnackBar> {
  _TimedSnackBar get _timed => widget as _TimedSnackBar;

  @override
  void initState() {
    super.initState();
    // Shown whole already on the page before this one.
    if (widget.animation!.isCompleted) _timed.time.start();
  }

  @override
  Widget build(BuildContext context) =>
      OverSky(slide: _timed.bar.animation, child: _held(context));

  Widget _held(BuildContext context) {
    final bar = _timed.bar;
    return HoldsTime(
      time: _timed.time,
      child: SnackBar(
        content: bar.content,
        backgroundColor: bar.backgroundColor,
        elevation: bar.elevation,
        margin: bar.margin,
        padding: bar.padding,
        width: bar.width,
        shape: bar.shape,
        hitTestBehavior: bar.hitTestBehavior,
        behavior: bar.behavior,
        action: bar.action,
        actionOverflowThreshold: bar.actionOverflowThreshold,
        showCloseIcon:
            bar.showCloseIcon ??
            (_timed.closes || MediaQuery.accessibleNavigationOf(context)),
        closeIconColor: bar.closeIconColor,
        duration: _timed.time.life,
        persist: true,
        animation: bar.animation,
        onVisible: () {
          _timed.time.start();
          bar.onVisible?.call();
        },
        dismissDirection: bar.dismissDirection,
        clipBehavior: bar.clipBehavior,
      ),
    );
  }
}
