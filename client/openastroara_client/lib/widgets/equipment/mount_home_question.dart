import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/mount_status.dart';
import '../../models/pose_solve_check.dart';
import '../../services/mount_pose_reason.dart';
import '../../services/refusal.dart';
import '../../state/equipment/mount_home_state.dart';
import '../../state/equipment/mount_state.dart';
import '../../state/equipment/pose_solve_check_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/friendly_error.dart';
import 'ask_before_gear_moves.dart';
import 'mount_pointing_readout.dart';
import 'pose_solve_check.dart' show poseSolveResultText;

/// What the person asked for when the rig said the mount's position is
/// unverified: the "Carry on with …" button names it.
enum MountHomeAction {
  polarAlign,
  repeatTest,
  guiding,
  goTo,
  park,
  home,
  center,
  plan,
}

/// Item L — when [error] is the mount-position-unverified refusal, asks "Is
/// the mount at Home?" right where the person is (no other page): Yes
/// confirms Home, a photo can check it, Send it Home homes it. True when the
/// position is trusted now (or, just after a connect, the person tries again)
/// and the refused action may go again; false for any other error or Cancel.
/// Never trusts the position without the person's Yes, a Home the rig accepts
/// or a photo that agrees.
Future<bool> askMountHome(
  BuildContext context,
  Object error, {
  required MountHomeAction action,
}) async {
  final refusal = Refusal.mountPoseOf(error);
  if (refusal == null || !context.mounted) return false;
  final go = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => MountHomeQuestion(refusal: refusal, action: action),
  );
  return go == true;
}

/// [askMountHome] as a [MountHomeAsk], for a state method that catches its
/// own errors.
MountHomeAsk mountHomeAsk(BuildContext context, MountHomeAction action) =>
    (error) => askMountHome(context, error, action: action);

/// Runs [run]; when the rig refuses it because the mount's position is
/// unverified, asks [askMountHome] and runs it once more after a yes. Any
/// other failure, a Cancel, or a second refusal is thrown as it came.
Future<T> retryAfterHomeQuestion<T>(
  BuildContext context,
  MountHomeAction action,
  Future<T> Function() run,
) async {
  try {
    return await run();
  } catch (e) {
    if (!context.mounted || !await askMountHome(context, e, action: action)) {
      rethrow;
    }
  }
  return run();
}

/// The one plain line of why, per reason the rig sends.
String mountHomeWhy(AppLocalizations l, MountPoseReason? reason) =>
    switch (reason) {
      MountPoseReason.atHomeOnConnect => l.homeAskWhyAtHomeOnConnect,
      MountPoseReason.poseJumpOnReconnect => l.homeAskWhyPoseJumpOnReconnect,
      MountPoseReason.atHomeWithoutCommand => l.homeAskWhyAtHomeWithoutCommand,
      MountPoseReason.stopUnconfirmed => l.homeAskWhyStopUnconfirmed,
      MountPoseReason.notReadYet => l.homeAskWhyNotReadYet,
      MountPoseReason.poseJumpInSession ||
      null => l.homeAskWhyPoseJumpInSession,
    };

String _actionWord(AppLocalizations l, MountHomeAction a) => switch (a) {
  MountHomeAction.polarAlign => l.homeAskActionPolarAlign,
  MountHomeAction.repeatTest => l.homeAskActionRepeatTest,
  MountHomeAction.guiding => l.homeAskActionGuiding,
  MountHomeAction.goTo => l.homeAskActionGoTo,
  MountHomeAction.park => l.homeAskActionPark,
  MountHomeAction.home => l.homeAskActionHome,
  MountHomeAction.center => l.homeAskActionCenter,
  MountHomeAction.plan => l.homeAskActionPlan,
};

/// The question itself; pops true when the refused action may go again.
class MountHomeQuestion extends ConsumerStatefulWidget {
  const MountHomeQuestion({
    super.key,
    required this.refusal,
    required this.action,
  });

  final Refusal refusal;
  final MountHomeAction action;

  @override
  ConsumerState<MountHomeQuestion> createState() => _MountHomeQuestionState();
}

class _MountHomeQuestionState extends ConsumerState<MountHomeQuestion> {
  bool _busy = false;
  bool _sentHome = false;
  bool _photoAsked = false;
  String? _error;

  /// Widths below this are a phone: two-line readout, stacked buttons.
  static const _phoneWidth = 600.0;
  static const _minTap = Size(64, 44);

  void _done(bool go) {
    if (mounted) Navigator.of(context).pop(go);
  }

  Future<void> _yes() async {
    final l = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final took = await ref.read(mountProvider.notifier).confirmHome();
      if (took) return _done(true);
    } catch (e) {
      if (mounted) {
        _error = '${l.mountCouldntConfirmHome}: ${failureReason(l, e)}';
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _sendHome() async {
    final l = context.l10n;
    if (!await mayMoveGear(context, GearMove.homeMount) || !mounted) return;
    setState(() {
      _error = null;
      _sentHome = true;
      _photoAsked = false;
    });
    try {
      await ref.read(mountHomeProvider.notifier).home();
    } catch (e) {
      if (mounted) {
        setState(() {
          _sentHome = false;
          _error = failureReason(l, e);
        });
      }
    }
  }

  Future<void> _photo() async {
    setState(() {
      _error = null;
      _photoAsked = true;
    });
    await ref.read(poseSolveCheckProvider.notifier).check();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final reason = widget.refusal.mountPoseReason;
    final m = ref.watch(mountProvider).value;
    final phone = MediaQuery.sizeOf(context).width < _phoneWidth;
    final canFindHome = m?.capabilities?.canFindHome ?? false;
    // A Home the rig trusts by itself: wait for it rather than ask.
    final homeTrusts =
        reason?.homeAloneTrusts(
          homeIsSensorSearch:
              widget.refusal.homeIsSensorSearch ||
              (m?.capabilities?.homeIsSensorSearch ?? false),
        ) ??
        false;
    final homing = ref.watch(mountHomeProvider);
    final run = ref.watch(poseSolveCheckProvider);
    final photoReady = switch (ref.watch(poseSolveAvailabilityProvider)) {
      AsyncData(:final value) => value?.available ?? false,
      AsyncLoading() || AsyncError() => false,
    };
    // A Home the rig itself trusts (only the stop was in doubt, or a real
    // home-sensor search) lets the refused action go: the person pressed it.
    ref.listen(mountProvider.select((s) => s.value?.positionUnverified), (
      _,
      unverified,
    ) {
      if (_sentHome && unverified == false) _done(true);
    });
    final result = _photoAsked && !run.running ? run.result : null;
    final photoError = _photoAsked && !run.running ? run.error : null;
    final agrees = result?.outcome == PoseSolveOutcome.trusted;
    final disagrees = switch (result?.outcome) {
      PoseSolveOutcome.mismatch ||
      PoseSolveOutcome.pierSideDisagrees ||
      PoseSolveOutcome.pierSideUnknown ||
      PoseSolveOutcome.syncNotTaken => true,
      _ => false,
    };
    final notReadYet = reason == MountPoseReason.notReadYet;
    final atHome = m?.atHome ?? false;
    final moving = homing || (m?.isBusy ?? false);

    const body = TextStyle(fontSize: 14, height: 1.5);
    const caption = TextStyle(
      fontSize: 13,
      height: 1.5,
      color: AraColors.textSecondary,
    );
    final lines = <Widget>[
      if (!(result != null && (agrees || disagrees)))
        Text(
          mountHomeWhy(l, reason),
          key: const Key('home-ask-why'),
          style: body,
        )
      else if (agrees)
        Text(l.homeAskPhotoTook, style: body),
      if (!notReadYet) MountPointingReadout(compact: phone),
      if (!notReadYet && !agrees && !disagrees) ...[
        if (_sentHome && (moving || (atHome && homeTrusts)))
          Text(
            l.homeAskGoingHome,
            key: const Key('home-ask-going'),
            style: caption,
          )
        else if (_sentHome && atHome)
          Text(
            l.homeAskAtHomeNow,
            key: const Key('home-ask-at-home-now'),
            style: caption,
          )
        else if (!atHome)
          Text(
            canFindHome
                ? l.homeAskSayNotHome
                : l.mountPositionUnverifiedRunZeroSearch,
            key: const Key('home-ask-not-home'),
            style: caption,
          ),
      ],
      if (_photoAsked && run.running)
        Text(
          l.homeAskPhotoRunning,
          key: const Key('home-ask-photo-running'),
          style: caption,
        ),
      if (result != null && agrees)
        _Verdict(
          key: const Key('home-ask-photo-agrees'),
          color: AraColors.accentConnected,
          title: '✓ ${l.homeAskPhotoAgrees}',
          detail: _compare(l, result),
        )
      else if (result != null && disagrees)
        _Verdict(
          key: const Key('home-ask-photo-disagrees'),
          color: AraColors.accentWarning,
          title: l.homeAskPhotoDisagrees,
          detail: _compare(l, result),
          next: canFindHome ? l.homeAskLostTrackHome : l.homeAskLostTrackHand,
        )
      else if (result != null)
        Text(
          poseSolveResultText(l, result),
          key: const Key('home-ask-photo-other'),
          style: caption.copyWith(color: AraColors.accentWarning),
        ),
      if (photoError != null)
        Text(
          '${l.poseCheckCouldnt}: ${failureReason(l, photoError)}',
          key: const Key('home-ask-photo-error'),
          style: caption.copyWith(color: AraColors.errorText),
        ),
      if (_error != null)
        Text(
          _error!,
          key: const Key('home-ask-error'),
          style: caption.copyWith(color: AraColors.errorText),
        ),
    ];

    final free = !_busy && !run.running && !moving;
    final buttons = <Widget>[
      if (notReadYet)
        FilledButton(
          key: const Key('home-ask-try-again'),
          style: FilledButton.styleFrom(minimumSize: _minTap),
          onPressed: () => _done(true),
          child: Text(l.homeAskTryAgain),
        )
      else if (agrees)
        FilledButton(
          key: const Key('home-ask-carry-on'),
          style: FilledButton.styleFrom(minimumSize: _minTap),
          onPressed: () => _done(true),
          child: Text(l.homeAskCarryOn(_actionWord(l, widget.action))),
        )
      else ...[
        if (disagrees && photoReady)
          FilledButton(
            key: const Key('home-ask-check-again'),
            style: FilledButton.styleFrom(minimumSize: _minTap),
            onPressed: free ? _photo : null,
            child: Text(l.homeAskCheckAgain),
          ),
        if (!disagrees)
          FilledButton(
            key: const Key('home-ask-yes'),
            style: FilledButton.styleFrom(minimumSize: _minTap),
            onPressed: free && atHome ? _yes : null,
            child: Text(l.homeAskYes),
          ),
        if (!disagrees && photoReady)
          OutlinedButton(
            key: const Key('home-ask-photo'),
            style: OutlinedButton.styleFrom(minimumSize: _minTap),
            onPressed: free ? _photo : null,
            child: Text(l.homeAskPhoto),
          ),
        if (canFindHome)
          OutlinedButton(
            key: const Key('home-ask-send-home'),
            style: OutlinedButton.styleFrom(minimumSize: _minTap),
            onPressed: free && !(m?.parked ?? false) ? _sendHome : null,
            child: Text(l.homeAskSendHome),
          ),
      ],
      TextButton(
        key: const Key('home-ask-cancel'),
        style: TextButton.styleFrom(minimumSize: _minTap),
        onPressed: () => _done(false),
        child: Text(l.homeAskCancel),
      ),
    ];

    final titleText = result != null && (agrees || disagrees)
        ? l.homeAskCheckedTitle
        : l.homeAskTitle;
    return Dialog(
      key: const Key('home-ask'),
      backgroundColor: AraColors.bgPanel,
      insetPadding: phone
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 16)
          : const EdgeInsets.all(40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: SingleChildScrollView(
          padding: EdgeInsets.all(phone ? 16 : 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 14,
            children: [
              Text(
                titleText,
                key: const Key('home-ask-title'),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
              ...lines,
              if (phone)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: buttons,
                )
              else
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: buttons,
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// "Photo: Dec +89° 57′ · Mount: Dec +89° 58′ · 1.4′ apart"; null when the
  /// check has no positions.
  static String? _compare(AppLocalizations l, PoseSolveCheckResult r) {
    final photo = r.solvedDecDegrees;
    final mount = r.mountDecDegrees;
    final sep = r.separationDegrees;
    if (photo == null || mount == null) return null;
    String dec(double d) => '${d >= 0 ? '+' : ''}${formatDegreesMinutes(d)}';
    final apart = sep == null
        ? '?'
        : sep < 1
        ? '${(sep * 60).toStringAsFixed(1)}′'
        : '${sep.round()}°';
    return l.homeAskCompare(dec(photo), dec(mount), apart);
  }
}

class _Verdict extends StatelessWidget {
  const _Verdict({
    super.key,
    required this.color,
    required this.title,
    required this.detail,
    this.next,
  });

  final Color color;
  final String title;
  final String? detail;
  final String? next;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      border: Border.all(color: color.withValues(alpha: 0.5)),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Text(
          title,
          style: TextStyle(fontWeight: FontWeight.w600, color: color),
        ),
        if (detail != null)
          Text(
            detail!,
            key: const Key('home-ask-compare'),
            style: const TextStyle(
              fontSize: 13,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        if (next != null) Text(next!, style: const TextStyle(fontSize: 13)),
      ],
    ),
  );
}

/// Item L — where the mount says it points, in one short line for the banner
/// after a connect: "Dec +89° 58′" and "Alt 40° 02′".
(String dec, String? alt) mountPointsShort(MountStatus m) {
  final d = m.declinationDegrees;
  final a = m.altitudeDegrees;
  return (
    d == null ? '—' : '${d >= 0 ? '+' : ''}${formatDegreesMinutes(d)}',
    a == null ? null : formatDegreesMinutes(a),
  );
}
