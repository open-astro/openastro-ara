import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../state/equipment/mount_home_ask_state.dart';
import '../../state/equipment/mount_home_state.dart';
import '../../state/equipment/mount_state.dart';
import '../../state/equipment/pose_solve_check_state.dart';
import '../../state/simple_messages_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/equipment/mount_home_question.dart';
import '../../widgets/inline_choices.dart' show InlineAttention;
import 'phone_sheet.dart';

/// "Is the mount at Home?" in place of what a panel or a page shows (Simple
/// Mode opens no dialog). [child] keeps its state behind it. The place names
/// the question itself: a panel in its header, a page with [titled].
class SimpleMountHomeSwap extends StatelessWidget {
  const SimpleMountHomeSwap({
    super.key,
    required this.asked,
    required this.child,
    this.titled = false,
  });

  final MountHomeAsked? asked;
  final Widget child;
  final bool titled;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      Offstage(
        offstage: asked != null,
        child: ExcludeFocus(excluding: asked != null, child: child),
      ),
      if (asked case final asked?)
        _Question(key: ValueKey(asked.id), asked: asked, titled: titled),
    ],
  );
}

/// Tells in a message of its own why a stop failed after the question went.
ValueChanged<String> _stopFailed(BuildContext context) {
  final notify = userNotifier(context, origin: SimpleStatusOrigin.mount);
  return (why) => notify(why, error: true);
}

class _Question extends ConsumerWidget {
  const _Question({super.key, required this.asked, required this.titled});

  final MountHomeAsked asked;
  final bool titled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final notifier = ref.read(mountHomeAskProvider.notifier);
    final face = MountHomeFace.of(
      ref.watch,
      notifier,
      l,
      asked,
      stopFailed: _stopFailed(context),
      onSendHome: notifier.askSendHome,
    );
    void cancel() => asked.planAsked ? notifier.leavePlan() : notifier.cancel();
    Widget button(MountHomeButton b, ButtonStyle style) => FilledButton(
      key: Key(b.id),
      style: b.stop
          ? style.copyWith(
              backgroundColor: const WidgetStatePropertyAll(
                AraColors.emergencyStop,
              ),
              foregroundColor: const WidgetStatePropertyAll(
                AraColors.onEmergencyStop,
              ),
            )
          : style,
      onPressed: b.onPressed,
      child: Text(b.label, textAlign: TextAlign.center),
    );
    return SheetStep(
      onClose: cancel,
      child: InlineAttention(
        title: face.title,
        child: PhoneSheetBody(
          key: const Key('home-ask'),
          foot: PhoneFoot(
            children: [
              FilledButton(
                key: const Key('home-ask-cancel'),
                style: PhoneFoot.quiet,
                onPressed: cancel,
                child: Text(l.homeAskCancel),
              ),
              if (face.mainButton case final main?)
                button(main, PhoneFoot.main),
            ],
          ),
          children: [
            if (titled)
              PhoneLoose(
                child: Padding(
                  padding: const EdgeInsets.only(top: AraSpace.s16),
                  child: Semantics(
                    header: true,
                    child: Text(face.title, style: PhoneSheetHeader.titleStyle),
                  ),
                ),
              ),
            PhoneGroup(
              rows: [
                PhoneCell(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: face.lines(
                      compact: true,
                      body: kPhoneText,
                      caption: kSimpleUnit,
                    ),
                  ),
                ),
              ],
            ),
            if (face.otherButtons case final others when others.isNotEmpty)
              PhoneLoose(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AraSpace.s8,
                  children: [
                    for (final b in others) button(b, PhoneFoot.quiet),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The same question as a message pill, while no panel or page on screen can
/// show it: the shutter was pressed with its panel closed, or the panel was
/// closed since. A tap on its words opens the panel. It draws nothing itself.
class SimpleMountHomePill extends ConsumerStatefulWidget {
  const SimpleMountHomePill({super.key});

  @override
  ConsumerState<SimpleMountHomePill> createState() =>
      _SimpleMountHomePillState();
}

class _SimpleMountHomePillState extends ConsumerState<SimpleMountHomePill> {
  late final SimpleMessagesNotifier _messages = ref.read(
    simpleMessagesProvider.notifier,
  );

  /// The pill that shows, and what it says: it is put up anew when that
  /// changes, or a tap on one of its buttons took it away.
  int? _pill;
  String? _says;

  /// What the question reads, listened to only while it is a pill.
  final _reads = <ProviderSubscription<Object?>>[];
  bool _waits = false;

  @override
  void initState() {
    super.initState();
    _messages;
    // Manual, so a page pushed over the shell does not pause it.
    ref.listenManual(mountHomeAskProvider, (_, _) => _soon());
    ref.listenManual(mountHomePlacesProvider, (_, _) => _soon());
    ref.listenManual(simpleMessagesProvider, (_, showing) {
      if (_pill case final id? when !showing.any((m) => m.id == id)) {
        _pill = null;
        _soon();
      }
    });
    _soon();
  }

  /// After the frame, and once for all that changes with it: a turned phone
  /// closes one panel and opens the next.
  void _soon() {
    if (_waits) return;
    _waits = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        scheduleMicrotask(() {
          _waits = false;
          if (mounted) _show();
        });
      })
      ..ensureVisualUpdate();
  }

  void _show() {
    final asked = ref.read(mountHomeAskProvider);
    // An answer on its way to the rig leaves nothing to press.
    if (asked?.busy ?? false) return _takeAway();
    if (asked == null ||
        ref
            .read(mountHomePlacesProvider)
            .values
            .any((a) => a.contains(asked.action))) {
      for (final r in _reads) {
        r.close();
      }
      _reads.clear();
      _takeAway();
      return;
    }
    if (_reads.isEmpty) {
      _reads.addAll([
        ref.listenManual(mountProvider, (_, _) => _soon()),
        ref.listenManual(mountHomeProvider, (_, _) => _soon()),
        ref.listenManual(poseSolveCheckProvider, (_, _) => _soon()),
        ref.listenManual(poseSolveAvailabilityProvider, (_, _) => _soon()),
      ]);
    }
    final l = context.l10n;
    final notifier = ref.read(mountHomeAskProvider.notifier);
    final face = MountHomeFace.of(
      ref.read,
      notifier,
      l,
      asked,
      stopFailed: _stopFailed(context),
      onSendHome: notifier.askSendHome,
    );
    final buttons = [
      ...face.otherButtons,
      if (face.mainButton case final main? when main.onPressed != null) main,
    ];
    final says = [
      asked.id,
      face.title,
      face.words,
      for (final b in buttons) b.label,
    ].join('\n');
    if (_pill != null && says == _says) return;
    _takeAway();
    _says = says;
    _pill = _messages.show(
      SimpleMessageKind.question,
      face.title,
      detail: face.words,
      urgent: true,
      origin: switch (asked.action) {
        MountHomeAction.polarAlign ||
        MountHomeAction.repeatTest => SimpleStatusOrigin.polar,
        MountHomeAction.guiding => SimpleStatusOrigin.guide,
        MountHomeAction.plan => SimpleStatusOrigin.plan,
        MountHomeAction.park ||
        MountHomeAction.home ||
        MountHomeAction.center => SimpleStatusOrigin.mount,
        // The sky's card has no page of its own.
        MountHomeAction.goTo => null,
      },
      actions: [
        SimpleMessageAction(
          l.homeAskCancel,
          asked.planAsked ? notifier.leavePlan : notifier.cancel,
        ),
        for (final b in buttons) SimpleMessageAction(b.label, b.onPressed!),
      ],
    );
  }

  void _takeAway() {
    final id = _pill;
    // Off the books first, or its going would read as an answer.
    _pill = _says = null;
    if (id != null) _messages.dismiss(id);
  }

  @override
  void dispose() {
    final id = _pill;
    if (id != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _messages.dismiss(id),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
