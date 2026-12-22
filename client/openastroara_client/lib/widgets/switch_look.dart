import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../state/focus/bahtinov_focus_state.dart';
import '../state/last_place_state.dart';
import '../state/polar_align/polar_align_state.dart';
import '../state/rotation/rotation_assist_state.dart';
import '../state/simple_messages_state.dart';
import '../state/simple_mode_state.dart';
import '../state/simple_preflight_state.dart';
import '../theme/ara_colors.dart';
import 'ask_before_losing_work.dart';

/// The button between the two looks (record 0027), the same one between Night
/// mode and Settings in both: Simple Mode and the full UI. A phone always
/// shows Simple Mode, so it has no button.
class SwitchLookButton extends ConsumerWidget {
  const SwitchLookButton({super.key, this.style, this.onPressed});

  /// Its neighbours' style.
  final ButtonStyle? style;

  /// Simple Mode's shell asks about its own unsaved rows first; without it the
  /// button is [switchLook].
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(companionModeProvider)) return const SizedBox.shrink();
    final l = context.l10n;
    return IconButton(
      key: const Key('switch-look'),
      style: style,
      icon: const Icon(
        Icons.fit_screen_outlined,
        size: 22,
        color: AraColors.accentInfo,
      ),
      tooltip: ref.watch(simpleModeActiveProvider)
          ? l.switchLookToFull
          : l.switchLookToSimple,
      onPressed: onPressed ?? () => unawaited(switchLook(context)),
    );
  }
}

/// Goes to the other look. It asks first when the switch would lose unsaved
/// changes, stop the polar alignment that Preflight started, or leave a
/// Bahtinov mask forgotten on the telescope. A camera loop for turning the
/// camera by hand ends, for the other look does not open on it; the rig is
/// told nothing else, so a plan, guiding and a focus run carry on.
Future<void> switchLook(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(companionModeProvider)) return;
  final toSimple = !container.read(simpleModeActiveProvider);
  // Simple Mode has no sequence editor and shows settings as saved. The other
  // way nothing is lost: Settings in the full UI still holds the changes.
  if (toSimple && !await mayLoseUnsavedWork(context)) return;
  if (!context.mounted) return;
  final l = context.l10n;
  if (container.read(simplePreflightProvider) ==
          SimplePreflightStep.polarAlign &&
      container.read(polarAlignLiveProvider).isActive) {
    final answer = await _ask(
      context,
      l.switchLookStopsPolar,
      l.switchLookStopsPolarHint,
      [l.switchLookStopPolar, l.switchLookStay],
    );
    if (answer != 0 || !context.mounted) return;
  }
  final bahtinov = container.read(bahtinovFocusProvider);
  if (bahtinov.status.hasMeasurement && !bahtinov.finished) {
    final answer = await _ask(
      context,
      l.bahtinovMaskQuestion,
      l.bahtinovMaskQuestionDetail,
      [l.switchLookStay, l.switchLookAnyway, l.bahtinovMaskRemoved],
    );
    if (answer == null || answer == 0 || !context.mounted) return;
    if (answer == 2) {
      await container.read(bahtinovFocusProvider.notifier).finish();
    }
  }
  // The other way Simple Mode's sheet ends it as it closes.
  if (toSimple) {
    unawaited(container.read(rotationAssistProvider.notifier).stopOwnLoop());
  }
  // Back to the shell, from a page that lies over it.
  if (context.mounted) {
    Navigator.of(
      context,
      rootNavigator: true,
    ).popUntil((route) => route.isFirst);
  }
  await container
      .read(lastPlaceProvider)
      .switchTo(
        simple: toSimple,
        change: () => container.read(simpleModeProvider.notifier).set(toSimple),
      );
}

/// The question in the look that shows: a pill in Simple Mode (it has no
/// popups), a dialog in the full UI. Returns the answer's place in [answers],
/// the last one the main answer; null when there was none.
Future<int?> _ask(
  BuildContext context,
  String title,
  String detail,
  List<String> answers,
) {
  final container = ProviderScope.containerOf(context, listen: false);
  if (!container.read(simpleModeActiveProvider)) {
    return showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(detail),
        actions: [
          for (final (i, answer) in answers.indexed)
            i == answers.length - 1
                ? FilledButton(
                    onPressed: () => Navigator.of(ctx).pop(i),
                    child: Text(answer),
                  )
                : TextButton(
                    onPressed: () => Navigator.of(ctx).pop(i),
                    child: Text(answer),
                  ),
        ],
      ),
    );
  }
  final messages = container.read(simpleMessagesProvider.notifier);
  // Pressed again: one question, not two.
  for (final m in container.read(simpleMessagesProvider)) {
    if (m.kind == SimpleMessageKind.question && m.title == title) {
      messages.dismiss(m.id);
    }
  }
  final answered = Completer<int?>();
  messages.show(
    SimpleMessageKind.question,
    title,
    detail: detail,
    urgent: true,
    actions: [
      for (final (i, answer) in answers.indexed)
        SimpleMessageAction(answer, () => answered.complete(i)),
    ],
  );
  return answered.future;
}
