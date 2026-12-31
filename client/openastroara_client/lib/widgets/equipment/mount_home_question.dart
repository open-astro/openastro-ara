import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/mount_status.dart';
import '../../models/pose_solve_check.dart';
import '../../services/mount_pose_reason.dart';
import '../../services/refusal.dart';
import '../../state/equipment/mount_home_ask_state.dart';
import '../../state/equipment/mount_home_state.dart';
import '../../state/equipment/mount_state.dart';
import '../../state/equipment/pose_solve_check_state.dart';
import '../../state/simple_messages_state.dart';
import '../../state/simple_mode_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/friendly_error.dart';
import 'ask_before_gear_moves.dart';
import 'mount_pointing_readout.dart';
import 'pose_solve_check.dart' show poseSolveResultText;

export '../../state/equipment/mount_home_ask_state.dart' show MountHomeAction;

/// Item L — when [error] is the mount-position-unverified refusal, asks "Is
/// the mount at Home?" right where the person is (no other page): Yes
/// confirms Home, a photo can check it, Send it Home homes it, and while it
/// moves Stop stops it. True when the position is trusted now (or, just after a
/// connect, the person tries again) and the refused action may go again; false
/// for any other error or Cancel, which only closes the question.
/// Never trusts the position without the person's Yes, a Home the rig accepts
/// or a photo that agrees.
///
/// Standard asks in a dialog. Simple asks in the panel ([MountHomePlace]) that
/// the action belongs to, or in a message pill where none is open.
Future<bool> askMountHome(
  BuildContext context,
  Object error, {
  required MountHomeAction action,
}) async {
  final refusal = Refusal.mountPoseOf(error);
  if (refusal == null || !context.mounted) return false;
  final container = ProviderScope.containerOf(context, listen: false);
  final answer = container
      .read(mountHomeAskProvider.notifier)
      .ask(refusal, action);
  if (container.read(simpleModeActiveProvider)) return answer;
  final id = container.read(mountHomeAskProvider)!.id;
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => MountHomeQuestion(id: id),
    ).whenComplete(() {
      // Closed another way than by its buttons: that is a Cancel.
      if (container.read(mountHomeAskProvider)?.id == id) {
        container.read(mountHomeAskProvider.notifier).cancel();
      }
    }),
  );
  return answer;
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

/// A failure in the [words] of the panel that shows it. When that panel was
/// closed while the question waited, a message says it too.
String Function(Object error) failureOfPanel(
  BuildContext context,
  String Function(Object error) words, {
  SimpleStatusOrigin? origin,
}) {
  final notify = userNotifier(context, origin: origin);
  return (error) {
    final text = words(error);
    if (!context.mounted) notify(text, error: true);
    return text;
  };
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

/// One of the question's buttons.
class MountHomeButton {
  const MountHomeButton(
    this.id,
    this.label,
    this.onPressed, {
    this.main = false,
    this.stop = false,
  });

  /// Its key.
  final String id;
  final String label;
  final VoidCallback? onPressed;

  /// An answer, not a way to one: filled.
  final bool main;

  /// It stops the mount: in red.
  final bool stop;

  static const _minTap = Size(64, 44);

  Widget filled() => FilledButton(
    key: Key(id),
    style: FilledButton.styleFrom(
      minimumSize: _minTap,
      backgroundColor: stop ? AraColors.emergencyStop : null,
      foregroundColor: stop ? AraColors.onEmergencyStop : null,
    ),
    onPressed: onPressed,
    child: Text(label),
  );

  Widget outlined() => OutlinedButton(
    key: Key(id),
    style: OutlinedButton.styleFrom(minimumSize: _minTap),
    onPressed: onPressed,
    child: Text(label),
  );
}

/// What the open question says and offers now, the same for the dialog, the
/// panels and the pill.
class MountHomeFace {
  MountHomeFace._(this._l, this._asked, this._mount, this._run, this._homing)
    : _reason = _asked.refusal.mountPoseReason;

  /// [read]: a widget's `ref.watch`, or `ref.read`. [stopFailed] tells why a
  /// stop failed after the question went.
  static MountHomeFace of(
    T Function<T>(ProviderListenable<T> provider) read,
    MountHomeAskNotifier notifier,
    AppLocalizations l,
    MountHomeAsked asked, {
    required ValueChanged<String> stopFailed,
    required VoidCallback onSendHome,
  }) {
    final face = MountHomeFace._(
      l,
      asked,
      read(mountProvider).value,
      read(poseSolveCheckProvider),
      read(mountHomeProvider),
    );
    final photoReady = switch (read(poseSolveAvailabilityProvider)) {
      AsyncData(:final value) => value?.available ?? false,
      AsyncLoading() || AsyncError() => false,
    };
    face._buttons = face._offer(
      notifier,
      photoReady: photoReady,
      stopFailed: stopFailed,
      onSendHome: onSendHome,
    );
    return face;
  }

  final AppLocalizations _l;
  final MountHomeAsked _asked;
  final MountStatus? _mount;
  final PoseSolveCheckRun _run;
  final bool _homing;
  final MountPoseReason? _reason;
  late final List<MountHomeButton> _buttons;

  bool get _canFindHome => _mount?.capabilities?.canFindHome ?? false;
  bool get _atHome => _mount?.atHome ?? false;
  bool get _notReadYet => _reason == MountPoseReason.notReadYet;

  /// A Home the rig trusts by itself: wait for it rather than ask.
  bool get _homeTrusts =>
      _reason?.homeAloneTrusts(
        homeIsSensorSearch:
            _asked.refusal.homeIsSensorSearch ||
            (_mount?.capabilities?.homeIsSensorSearch ?? false),
      ) ??
      false;

  /// The mount moves, so the question offers Stop.
  bool get moving => _homing || (_mount?.isBusy ?? false);

  PoseSolveCheckResult? get _result =>
      _asked.photoAsked && !_run.running ? _run.result : null;
  Object? get _photoError =>
      _asked.photoAsked && !_run.running ? _run.error : null;
  bool get _agrees => _result?.outcome == PoseSolveOutcome.trusted;
  bool get _disagrees => switch (_result?.outcome) {
    PoseSolveOutcome.mismatch ||
    PoseSolveOutcome.pierSideDisagrees ||
    PoseSolveOutcome.pierSideUnknown ||
    PoseSolveOutcome.syncNotTaken => true,
    _ => false,
  };

  String get title =>
      _agrees || _disagrees ? _l.homeAskCheckedTitle : _l.homeAskTitle;

  List<MountHomeButton> _offer(
    MountHomeAskNotifier ask, {
    required bool photoReady,
    required ValueChanged<String> stopFailed,
    required VoidCallback onSendHome,
  }) {
    final l = _l;
    Future<void> stop() async {
      final failed = await ask.stop();
      if (failed != null) stopFailed(_failureText(l, failed));
    }

    final stopIt = MountHomeButton(
      'home-ask-stop',
      l.padStopMount,
      stop,
      main: true,
      stop: true,
    );
    if (_asked.planAsked && !moving) {
      return [
        MountHomeButton(
          'home-ask-home-anyway',
          l.deviceHomeAnyway,
          ask.sendHome,
          main: true,
        ),
      ];
    }
    final free = !_asked.busy && !_run.running && !moving;
    return [
      if (_notReadYet)
        MountHomeButton(
          'home-ask-try-again',
          l.homeAskTryAgain,
          ask.carryOn,
          main: true,
        )
      else if (_agrees)
        MountHomeButton(
          'home-ask-carry-on',
          l.homeAskCarryOn(_actionWord(l, _asked.action)),
          ask.carryOn,
          main: true,
        )
      else ...[
        if (_disagrees && photoReady)
          MountHomeButton(
            'home-ask-check-again',
            l.homeAskCheckAgain,
            free ? ask.photo : null,
            main: true,
          ),
        if (!_disagrees)
          MountHomeButton(
            'home-ask-yes',
            l.homeAskYes,
            free && _atHome ? ask.yes : null,
            main: true,
          ),
        if (!_disagrees && photoReady)
          MountHomeButton(
            'home-ask-photo',
            l.homeAskPhoto,
            free ? ask.photo : null,
          ),
        // What starts the move also stops it, in the same place.
        if (_canFindHome && !moving)
          MountHomeButton(
            'home-ask-send-home',
            l.homeAskSendHome,
            free && !(_mount?.parked ?? false) ? onSendHome : null,
          ),
      ],
      if (moving) stopIt,
    ];
  }

  /// Every button but Cancel, for a dialog.
  List<MountHomeButton> get buttons => _buttons;

  /// The one main button of a panel: Stop while the mount moves, else the next
  /// step. Null: Ara can do nothing for it, only the hand controller can.
  MountHomeButton? get mainButton =>
      _buttons.where((b) => b.stop).firstOrNull ??
      _buttons.where((b) => b.main && b.onPressed != null).firstOrNull ??
      _buttons.where((b) => b.onPressed != null).lastOrNull ??
      _buttons.firstOrNull;

  /// The other ways on, for a panel. None while the mount moves.
  List<MountHomeButton> get otherButtons => moving
      ? const []
      : [
          for (final b in _buttons)
            if (b.onPressed != null && b.id != mainButton?.id) b,
        ];

  /// Where it stands while the mount moves or has moved; null: nothing to say.
  (String, Color?, String)? get _progress {
    if (_asked.stopping && moving) {
      return (_l.estopStopping, null, 'home-ask-stopping');
    }
    if (moving || (_asked.sentHome && _atHome && _homeTrusts)) {
      return _homing || _asked.sentHome
          ? (_l.homeAskGoingHome, null, 'home-ask-going')
          : null;
    }
    if (_notReadYet || _agrees || _disagrees) return null;
    if (_asked.planAsked) {
      return (
        _l.devicePlanRunningHomeAnyway,
        AraColors.accentBusy,
        'home-ask-plan-runs',
      );
    }
    if (_atHome) {
      return _asked.sentHome
          ? (_l.homeAskAtHomeNow, null, 'home-ask-at-home-now')
          : null;
    }
    return (
      _canFindHome
          ? _l.homeAskSayNotHome
          : _l.mountPositionUnverifiedRunZeroSearch,
      null,
      'home-ask-not-home',
    );
  }

  static String _failureText(AppLocalizations l, MountHomeFailure failure) {
    final what = switch (failure.tried) {
      MountHomeTry.yes => l.mountCouldntConfirmHome,
      MountHomeTry.sendHome => null,
      MountHomeTry.stop => l.errorCouldnt(l.polarActionStopMount),
    };
    final why = switch (failure.error) {
      final error? => failureReason(l, error),
      null when failure.tried == MountHomeTry.stop => l.shellRigNotConnected,
      null => l.filterDropdownBusy,
    };
    return what == null ? why : '$what: $why';
  }

  String? get _failed => switch (_asked.failure) {
    final failure? => _failureText(_l, failure),
    null => null,
  };

  String? get _photoFailed => switch (_photoError) {
    final error? => '${_l.poseCheckCouldnt}: ${failureReason(_l, error)}',
    null => null,
  };

  /// The question in one text, for a pill: what matters now.
  String get words {
    final l = _l;
    final result = _result;
    return [
      ?_failed,
      if (_asked.photoAsked && _run.running)
        l.homeAskPhotoRunning
      else if (_agrees)
        l.homeAskPhotoAgrees
      else if (_disagrees)
        '${l.homeAskPhotoDisagrees}. '
            '${_canFindHome ? l.homeAskLostTrackHome : l.homeAskLostTrackHand}'
      else ...[
        if (result != null) poseSolveResultText(l, result),
        ?_photoFailed,
        // Before anything was tried, why it asks.
        if (!moving && !_asked.sentHome && !_asked.planAsked)
          mountHomeWhy(l, _reason),
      ],
      ?_progress?.$1,
    ].join(' ');
  }

  /// The question's lines, for a dialog or a panel.
  List<Widget> lines({
    required bool compact,
    TextStyle body = const TextStyle(fontSize: 14, height: 1.5),
    TextStyle caption = const TextStyle(
      fontSize: 13,
      height: 1.5,
      color: AraColors.textSecondary,
    ),
  }) {
    final l = _l;
    final result = _result;
    return [
      if (!_agrees && !_disagrees)
        Text(
          mountHomeWhy(l, _reason),
          key: const Key('home-ask-why'),
          style: body,
        )
      else if (_agrees)
        Text(l.homeAskPhotoTook, style: body),
      if (!_notReadYet) MountPointingReadout(compact: compact),
      if (_progress case (final text, final color, final key)?)
        Text(
          text,
          key: Key(key),
          style: color == null ? caption : caption.copyWith(color: color),
        ),
      if (_asked.photoAsked && _run.running)
        Text(
          l.homeAskPhotoRunning,
          key: const Key('home-ask-photo-running'),
          style: caption,
        ),
      if (result != null && _agrees)
        _Verdict(
          key: const Key('home-ask-photo-agrees'),
          color: AraColors.accentConnected,
          title: '✓ ${l.homeAskPhotoAgrees}',
          detail: _compare(l, result),
        )
      else if (result != null && _disagrees)
        _Verdict(
          key: const Key('home-ask-photo-disagrees'),
          color: AraColors.accentWarning,
          title: l.homeAskPhotoDisagrees,
          detail: _compare(l, result),
          next: _canFindHome ? l.homeAskLostTrackHome : l.homeAskLostTrackHand,
        )
      else if (result != null)
        Text(
          poseSolveResultText(l, result),
          key: const Key('home-ask-photo-other'),
          style: caption.copyWith(color: AraColors.accentWarning),
        ),
      if (_photoFailed case final text?)
        Text(
          text,
          key: const Key('home-ask-photo-error'),
          style: caption.copyWith(color: AraColors.errorText),
        ),
      if (_failed case final text?)
        _Failure(
          text,
          key: const Key('home-ask-error'),
          style: caption.copyWith(color: AraColors.errorText),
        ),
    ];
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
        ? '${l.decimal(sep * 60, 1)}′'
        : '${sep.round()}°';
    return l.homeAskCompare(dec(photo), dec(mount), apart);
  }
}

/// A place that shows an open question about one of [actions] itself, in Simple
/// Mode: [builder] gets it, or null. While no place on screen can, the question
/// is a message pill.
class MountHomePlace extends ConsumerStatefulWidget {
  const MountHomePlace({
    super.key,
    required this.actions,
    required this.builder,
  });

  final Set<MountHomeAction> actions;
  final Widget Function(BuildContext context, MountHomeAsked? asked) builder;

  @override
  ConsumerState<MountHomePlace> createState() => _MountHomePlaceState();
}

class _MountHomePlaceState extends ConsumerState<MountHomePlace> {
  late final MountHomePlaces _places = ref.read(
    mountHomePlacesProvider.notifier,
  );
  bool _seen = false;

  @override
  void initState() {
    super.initState();
    _places;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Not under another page, and not a panel that waits behind another one.
    _seen =
        (ModalRoute.isCurrentOf(context) ?? true) && Visibility.of(context);
    _tell();
  }

  @override
  void didUpdateWidget(MountHomePlace old) {
    super.didUpdateWidget(old);
    if (!setEquals(old.actions, widget.actions)) _tell();
  }

  // A frame late: a provider cannot change while the tree builds.
  void _tell() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    _seen && widget.actions.isNotEmpty
        ? _places.open(this, widget.actions)
        : _places.close(this);
  });

  @override
  void dispose() {
    final places = _places;
    WidgetsBinding.instance.addPostFrameCallback((_) => places.close(this));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final asked = ref.watch(
      mountHomeAskProvider.select(
        (a) => a != null && widget.actions.contains(a.action) ? a : null,
      ),
    );
    return widget.builder(
      context,
      ref.watch(simpleModeActiveProvider) ? asked : null,
    );
  }
}

/// Standard's dialog of the question [id]; it goes when that one is over.
class MountHomeQuestion extends ConsumerStatefulWidget {
  const MountHomeQuestion({super.key, required this.id});

  final int id;

  @override
  ConsumerState<MountHomeQuestion> createState() => _MountHomeQuestionState();
}

class _MountHomeQuestionState extends ConsumerState<MountHomeQuestion> {
  /// Widths below this are a phone: two-line readout, stacked buttons.
  static const _phoneWidth = 600.0;

  /// The question as it last was, for while the dialog fades.
  MountHomeAsked? _last;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final id = widget.id;
    ref.listen(mountHomeAskProvider.select((a) => a?.id == id), (_, open) {
      final route = ModalRoute.of(context);
      if (open || route == null || !route.isActive) return;
      // Another dialog may stand over it (the running plan's question).
      route.isCurrent
          ? Navigator.of(context).pop()
          : Navigator.of(context).removeRoute(route);
    });
    final now = ref.watch(mountHomeAskProvider);
    final asked = _last = now?.id == id ? now : _last;
    if (asked == null) return const SizedBox.shrink();
    final notifier = ref.read(mountHomeAskProvider.notifier);
    final notify = userNotifier(context);
    final messenger = ScaffoldMessenger.of(context);
    final face = MountHomeFace.of(
      ref.watch,
      notifier,
      l,
      asked,
      stopFailed: (why) {
        // Before what a closed question says, not after it: the mount moves.
        messenger.clearSnackBars();
        notify(
          why,
          error: true,
          snackBarDuration: const Duration(seconds: 10),
        );
      },
      onSendHome: () async {
        if (await mayMoveGear(context, GearMove.homeMount) && context.mounted) {
          await notifier.sendHome();
        }
      },
    );
    final phone = MediaQuery.sizeOf(context).width < _phoneWidth;
    final buttons = <Widget>[
      for (final b in face.buttons) b.main ? b.filled() : b.outlined(),
      TextButton(
        key: const Key('home-ask-cancel'),
        style: TextButton.styleFrom(minimumSize: MountHomeButton._minTap),
        onPressed: notifier.cancel,
        child: Text(l.homeAskCancel),
      ),
    ];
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
                face.title,
                key: const Key('home-ask-title'),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
              ...face.lines(compact: phone),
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
}

/// Why the last press did not work. Read out and scrolled to as it appears: a
/// stop that failed must not be missed.
class _Failure extends StatefulWidget {
  const _Failure(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<_Failure> createState() => _FailureState();
}

class _FailureState extends State<_Failure> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(Scrollable.ensureVisible(context));
    });
  }

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(widget.text, style: widget.style),
  );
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
