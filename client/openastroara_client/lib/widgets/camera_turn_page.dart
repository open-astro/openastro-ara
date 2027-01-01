import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../models/sequence/sequence_summary.dart' show CameraTurnInfo;
import '../screens/simple/phone_page.dart' show pageBar, phonePageOf;
import '../screens/simple/phone_sheet.dart' show PhoneFoot;
import '../screens/simple/simple_shell.dart' show simpleTheme;
import '../state/rig_prompts_state.dart';
import '../state/rotation/rotation_assist_state.dart';
import '../theme/ara_colors.dart';
import '../theme/ara_metrics.dart';
import '../util/friendly_error.dart';
import 'page_with_stop.dart' show AraPageRoute;
import 'sky_atlas/rotation_assist_panel.dart';

/// The question of a [RigPromptKind.turnCamera] and what is under it.
({String ask, String detail}) cameraTurnWords(
  AppLocalizations l,
  CameraTurnInfo turn,
) {
  final degrees = l.decimal(turn.turnDeg.abs(), 1);
  return (
    ask: turn.targetName == null
        ? l.cameraTurnAskNoName(degrees)
        : l.cameraTurnAsk(degrees, turn.targetName!),
    detail: turn.rotatorNotConnected
        ? l.cameraTurnDetailRotator
        : l.cameraTurnDetail(
            l.decimal(turn.positionAngleDeg, 1),
            l.decimal(turn.cameraAngleDeg, 1),
          ),
  );
}

/// Opens the Rotate camera readout for the run of [prompt], over the look on
/// screen, with the angle the run waits for. Back while it still waits asks
/// again.
Future<void> openCameraTurn(BuildContext context, RigPrompt prompt) async {
  final container = ProviderScope.containerOf(context, listen: false);
  await Navigator.of(context, rootNavigator: true).push(
    AraPageRoute<void>(builder: (_) => CameraTurnPage(prompt: prompt)),
  );
  container.read(rigPromptsProvider.notifier).askAgain(prompt);
}

/// The Rotate camera readout of a run that waits for the camera (#2344), with
/// its two answers: Resume, which checks the angle again, and "Use this angle".
/// It goes by itself when the run goes on, whoever answered.
class CameraTurnPage extends ConsumerStatefulWidget {
  const CameraTurnPage({super.key, required this.prompt});

  /// A [RigPromptKind.turnCamera].
  final RigPrompt prompt;

  @override
  ConsumerState<CameraTurnPage> createState() => _CameraTurnPageState();
}

class _CameraTurnPageState extends ConsumerState<CameraTurnPage> {
  var _busy = false;
  String? _refused;

  Future<void> _answer(
    Future<void> Function(RigPromptsNotifier prompts) work,
  ) async {
    setState(() {
      _busy = true;
      _refused = null;
    });
    String? why;
    try {
      await work(ref.read(rigPromptsProvider.notifier));
    } catch (e) {
      if (!mounted) return;
      why = friendlyError(
        context.l10n,
        e,
        action: context.l10n.planActionResume,
      );
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _refused = why;
    });
  }

  /// Only ever this page: something may have come up over it.
  void _leave() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route == null || !route.isActive) return;
      route.isCurrent
          ? route.navigator?.pop()
          : route.navigator?.removeRoute(route);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    if (ref.watch(cameraTurnProvider)?.sequenceId != widget.prompt.sequenceId) {
      _leave();
    }
    final turn = widget.prompt.turn!;
    final readout = ref
        .watch(rotationAssistProvider)
        .forAngle(turn.positionAngleDeg)
        .status;
    // Resume is the next step once the readout says so.
    final right = ref.watch(rotationAssistOldProvider) == null && readout.latest != null && readout.withinTolerance;
    return Scaffold(
      appBar: pageBar(
        context,
        title: l.rotateTitle,
        AppBar(title: Text(l.rotateTitle)),
      ),
      body: Theme(
        data: phonePageOf(context)
            ? simpleTheme(Theme.of(context))
            : Theme.of(context),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AraSpace.s16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AraSpace.s16,
                  children: [
                    RotationAssistPanel.asked(
                      asked: (
                        name: turn.targetName,
                        angleDeg: turn.positionAngleDeg,
                      ),
                      answer: FilledButton(
                        key: const Key('camera-turn-resume'),
                        style: right ? null : PhoneFoot.quietColors,
                        onPressed: _busy
                            ? null
                            : () => unawaited(
                                _answer(
                                  (prompts) => prompts.resume(
                                    widget.prompt,
                                    recenter: false,
                                  ),
                                ),
                              ),
                        child: Text(l.planResume),
                      ),
                    ),
                    if (_refused case final why?)
                      Text(
                        why,
                        style: const TextStyle(color: AraColors.errorText),
                      ),
                    const Divider(height: 1),
                    Text(
                      l.cameraTurnKeepHint,
                      style: const TextStyle(color: AraColors.textSecondary),
                    ),
                    OutlinedButton(
                      key: const Key('camera-turn-keep'),
                      onPressed: _busy
                          ? null
                          : () => unawaited(
                              _answer(
                                (prompts) =>
                                    prompts.keepCameraAngle(widget.prompt),
                              ),
                            ),
                      child: Text(l.cameraTurnKeep),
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
