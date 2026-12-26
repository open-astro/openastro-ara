import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/l10n.dart';
import '../../services/box_api.dart';
import '../../state/box_state.dart';
import '../../state/saved_server_state.dart';
import '../../state/simple_mode_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/new_box_rows.dart';
import '../../widgets/status_indicator.dart';
import '../simple/phone_page.dart' show pageBar;

/// Sets up a new SBC: what is installed, Start, how far it is, and then the
/// new rig. The one page for both looks. Without a [box] it looks for one.
///
/// The work itself is [boxSetupsProvider]'s: it goes on when this page closes.
class SetupBoxScreen extends ConsumerStatefulWidget {
  const SetupBoxScreen({super.key, this.box});

  final FoundBox? box;

  @override
  ConsumerState<SetupBoxScreen> createState() => _SetupBoxScreenState();
}

class _SetupBoxScreenState extends ConsumerState<SetupBoxScreen> {
  late FoundBox? _box = widget.box;

  /// The search, while this page asks for it ([dispose] may not read it).
  NewBoxesNotifier? _search;

  @override
  void initState() {
    super.initState();
    if (widget.box == null) _search = ref.read(newBoxesProvider.notifier);
    Future.microtask(() {
      if (!mounted) return;
      final box = widget.box;
      box == null ? _search!.lookEverywhere(true) : _pick(box);
    });
  }

  @override
  void dispose() {
    _search?.lookEverywhere(false);
    super.dispose();
  }

  void _pick(FoundBox box) {
    _search?.lookEverywhere(false);
    setState(() => _box = box);
    unawaited(ref.read(boxSetupsProvider.notifier).open(box));
  }

  Future<void> _connect() async {
    final navigator = Navigator.of(context);
    await ref.read(boxSetupsProvider.notifier).connect(_box!);
    if (navigator.mounted) navigator.popUntil((route) => route.isFirst);
  }

  /// The SBC's own page, where it joins a Wi-Fi.
  Future<void> _wifi() async {
    final messenger = ScaffoldMessenger.of(context);
    final page = boxPage(_box!.host);
    final failed = context.l10n.boxPageFailed('$page');
    var opened = false;
    try {
      opened = await launchUrl(page, mode: LaunchMode.externalApplication);
    } on Exception {
      // Said below.
    }
    if (!opened) messenger.showSnackBar(SnackBar(content: Text(failed)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final box = _box;
    // Watched here too, so the search outlives what is under this page.
    if (box == null) ref.watch(newBoxesProvider);
    final setup = box == null
        ? null
        : ref.watch(boxSetupsProvider.select((all) => all[box.host]));
    // With no rig yet there is nowhere else to go. Beside another rig the
    // person says when.
    final goes = ref.watch(activeServerProvider) == null;
    if (box != null) {
      ref.listen(boxSetupsProvider.select((all) => all[box.host]?.stage), (
        _,
        stage,
      ) {
        if (stage == BoxStage.done && goes) unawaited(_connect());
      });
    }
    final look = _Look(simple: ref.watch(simpleModeActiveProvider));

    final (left, right) = switch (setup?.stage) {
      null when box == null => _looking(l10n, look),
      null || BoxStage.asking => ([_line(look, l10n.boxAsking(box!.label))], const <Widget>[]),
      BoxStage.ready => _ready(l10n, look, setup!),
      BoxStage.running => _running(l10n, look, setup!),
      BoxStage.done => (
        [
          _Title(
            look: look,
            level: StatusLevel.connected,
            icon: Icons.check_circle_outline,
            text: goes
                ? l10n.boxDoneConnecting
                : l10n.boxDone(box!.label),
          ),
          if (!goes)
            FilledButton(
              key: const Key('setup-box-connect'),
              style: look.button,
              onPressed: () => unawaited(_connect()),
              child: Text(l10n.simpleRigConnect),
            ),
        ],
        const <Widget>[],
      ),
      BoxStage.failed => _failed(l10n, look, setup!),
    };

    return Scaffold(
      appBar: pageBar(
        context,
        title: l10n.boxSetUpNew,
        AppBar(title: Text(l10n.boxSetUpNew)),
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, room) {
            Widget column(List<Widget> parts) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AraSpace.s12,
              children: parts,
            );
            // A phone held sideways: two halves, so nothing needs a scroll.
            final beside =
                right.isNotEmpty &&
                room.maxWidth > room.maxHeight &&
                room.maxHeight < 480 &&
                room.maxWidth >= MediaQuery.textScalerOf(context).scale(560);
            return SingleChildScrollView(
              padding: const EdgeInsets.all(AraSpace.s16),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: beside ? 840 : 480),
                  child: beside
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: AraSpace.s24,
                          children: [
                            Expanded(child: column(left)),
                            Expanded(child: column(right)),
                          ],
                        )
                      : column([...left, ...right]),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  static Widget _line(_Look look, String text, {Key? key}) =>
      Text(text, key: key, style: look.quiet);

  (List<Widget>, List<Widget>) _looking(AppLocalizations l10n, _Look look) => (
    [
      Text(l10n.boxLooking, style: look.body),
      NewBoxRows(quiet: false, onPick: _pick),
    ],
    [
      _Hint(look: look, icon: Icons.cable, text: l10n.boxLookingCable),
      _Hint(look: look, icon: Icons.wifi, text: l10n.boxLookingWifi),
    ],
  );

  (List<Widget>, List<Widget>) _ready(
    AppLocalizations l10n,
    _Look look,
    BoxSetup setup,
  ) {
    final suite = setup.suite;
    Widget part(String package, String name, String hint) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          [name, ?suite?.latest[package]].join(' '),
          style: look.body.copyWith(fontWeight: FontWeight.w600),
        ),
        Text(hint, style: look.caption),
      ],
    );
    return (
      [
        Text(setup.box.label, style: look.heading),
        Text(l10n.boxInstalls, style: look.body),
        if (setup.parts.contains(SuiteStatus.server))
          part(SuiteStatus.server, l10n.boxServerPart, l10n.boxServerHint),
        if (setup.parts.contains(SuiteStatus.guider))
          part(SuiteStatus.guider, l10n.boxGuiderPart, l10n.boxGuiderHint),
        if (setup.bridgeFirst)
          _Hint(
            look: look,
            icon: Icons.warning_amber_rounded,
            text: l10n.boxBridgeFirst,
          ),
      ],
      [
        _Hint(look: look, icon: Icons.cable, text: l10n.boxCable),
        _wifiButton(l10n, look),
        FilledButton(
          key: const Key('setup-box-start'),
          style: look.button,
          onPressed: _start,
          child: Text(l10n.boxStart),
        ),
      ],
    );
  }

  void _start() =>
      unawaited(ref.read(boxSetupsProvider.notifier).start(_box!));

  Widget _wifiButton(AppLocalizations l10n, _Look look) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton(
      key: const Key('setup-box-wifi'),
      style: TextButton.styleFrom(minimumSize: look.button.minimumSize?.resolve({})),
      onPressed: _wifi,
      child: Text(l10n.boxUseWifi),
    ),
  );

  (List<Widget>, List<Widget>) _running(
    AppLocalizations l10n,
    _Look look,
    BoxSetup setup,
  ) {
    final now = setup.updatingBridge
        ? 0
        : setup.step == null
        ? 1
        : setup.step!.index + 1;
    final parts = switch ((
      setup.parts.contains(SuiteStatus.server),
      setup.parts.contains(SuiteStatus.guider),
    )) {
      (true, true) => 'both',
      (true, false) => 'server',
      (false, true) => 'guider',
      (false, false) => 'none',
    };
    final steps = [
      l10n.boxStepBridge,
      l10n.boxStepCheck,
      l10n.boxStepDownload,
      l10n.boxStepPrepare,
      l10n.boxStepInstall,
      l10n.boxStepStart,
      l10n.boxStepVerify,
    ];
    return (
      [
        Text(setup.box.label, style: look.heading),
        Semantics(
          liveRegion: true,
          child: Text(
            setup.updatingBridge
                ? l10n.boxPartOne
                : setup.bridgeFirst
                ? l10n.boxPartTwo(parts)
                : l10n.boxInstalling(parts),
            key: const Key('setup-box-part'),
            style: look.body,
          ),
        ),
        _line(look, l10n.boxLeaveOn),
        if (setup.silent)
          _Hint(
            key: const Key('setup-box-silent'),
            look: look,
            icon: Icons.sync,
            text: l10n.boxSilent,
          ),
      ],
      [
        Column(
          key: const Key('setup-box-steps'),
          spacing: AraSpace.s8,
          children: [
            for (final (i, name) in steps.indexed)
              if (i > 0 || setup.bridgeFirst)
                _Step(look: look, name: name, done: i < now, runs: i == now),
          ],
        ),
      ],
    );
  }

  (List<Widget>, List<Widget>) _failed(
    AppLocalizations l10n,
    _Look look,
    BoxSetup setup,
  ) {
    final trouble = setup.trouble!;
    return (
      [
        Text(setup.box.label, style: look.heading),
        _Title(
          look: look,
          level: trouble.failed ? StatusLevel.error : StatusLevel.busy,
          icon: trouble.failed
              ? Icons.error_outline
              : Icons.warning_amber_rounded,
          text: trouble.failed ? l10n.boxNotFinished : l10n.boxNotInstalled,
        ),
        Text(
          boxProblemWords(l10n, trouble),
          key: const Key('setup-box-problem'),
          style: look.body,
        ),
      ],
      [
        if (_needsInternet.contains(trouble.problem)) _wifiButton(l10n, look),
        FilledButton(
          key: const Key('setup-box-again'),
          style: look.button,
          onPressed: () => unawaited(
            ref.read(boxSetupsProvider.notifier).tryAgain(_box!),
          ),
          child: Text(l10n.boxTryAgain),
        ),
      ],
    );
  }

  static const _needsInternet = {
    BoxProblem.noInternet,
    BoxProblem.serverUnreachable,
    BoxProblem.clockWrong,
  };
}

/// Why it did not work, and what to do, in the app's own words.
String boxProblemWords(AppLocalizations l10n, BoxTrouble trouble) =>
    switch (trouble.problem) {
      BoxProblem.busy => l10n.boxProblemBusy,
      BoxProblem.tracking => l10n.boxProblemTracking,
      BoxProblem.otherUpdateRunning => l10n.boxProblemOtherUpdate,
      BoxProblem.notOnServer => l10n.boxProblemNotOnServer,
      BoxProblem.noInternet => l10n.boxProblemNoInternet,
      BoxProblem.serverUnreachable => l10n.boxProblemUnreachable,
      BoxProblem.clockWrong => l10n.boxProblemClock,
      BoxProblem.notEnoughSpace => l10n.boxProblemSpace,
      BoxProblem.aptRefused => l10n.boxProblemApt,
      BoxProblem.startFailed => l10n.boxProblemStart,
      BoxProblem.interrupted => l10n.boxProblemInterrupted,
      BoxProblem.internal => l10n.boxProblemInternal,
      BoxProblem.noAnswer => l10n.boxProblemNoAnswer,
      BoxProblem.bridgeTooOld => l10n.boxProblemBridgeOld,
      BoxProblem.bridgeUpdateFailed => l10n.boxProblemBridgeUpdate,
      BoxProblem.bridgeRefused => l10n.boxProblemBridgeRefused,
      BoxProblem.cannotInstall => l10n.boxProblemCannot,
      BoxProblem.araSilent ||
      BoxProblem.nothingMissing => l10n.boxProblemSilent,
      BoxProblem.unknown => switch (trouble.words) {
        final words? => l10n.boxProblemUnknown(words),
        null => l10n.boxProblemInternal,
      },
    };

/// The sizes of the look on screen (DESIGN.md, the Two Densities Rule).
class _Look {
  _Look({required bool simple})
    : heading = simple ? kSimpleHeading : AraText.title,
      body = simple ? kSimpleText : AraText.body,
      caption = simple ? kSimpleCaption : AraText.caption,
      button = FilledButton.styleFrom(minimumSize: Size(0, simple ? 44 : 40));

  final TextStyle heading;
  final TextStyle body;
  final TextStyle caption;
  final ButtonStyle button;

  TextStyle get quiet => body.copyWith(color: AraColors.textSecondary);
}

/// What the person can do for the SBC, with its picture.
class _Hint extends StatelessWidget {
  const _Hint({
    super.key,
    required this.look,
    required this.icon,
    required this.text,
  });

  final _Look look;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: AraSpace.s12,
    children: [
      Icon(icon, size: 20, color: AraColors.textSecondary),
      Expanded(child: Text(text, style: look.quiet)),
    ],
  );
}

/// How it ended: icon, colour and words together.
class _Title extends StatelessWidget {
  const _Title({
    required this.look,
    required this.level,
    required this.icon,
    required this.text,
  });

  final _Look look;
  final StatusLevel level;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Row(
      spacing: AraSpace.s12,
      children: [
        Icon(icon, size: 24, color: level.color),
        Expanded(child: Text(text, style: look.heading)),
      ],
    ),
  );
}

/// One line of the list of steps: grey to come, a blue ring now, green done.
class _Step extends StatelessWidget {
  const _Step({
    required this.look,
    required this.name,
    required this.done,
    required this.runs,
  });

  final _Look look;
  final String name;
  final bool done;
  final bool runs;

  @override
  Widget build(BuildContext context) => Semantics(
    value: done
        ? context.l10n.boxStepDone
        : runs
        ? context.l10n.boxStepNow
        : null,
    child: MergeSemantics(
      child: Row(
        spacing: AraSpace.s12,
        children: [
          StatusDot.of(
            done
                ? StatusLevel.connected
                : runs
                ? StatusLevel.changing
                : StatusLevel.disconnected,
          ),
          Expanded(
            child: Text(
              name,
              style: runs
                  ? look.body.copyWith(fontWeight: FontWeight.w600)
                  : done
                  ? look.body
                  : look.quiet,
            ),
          ),
        ],
      ),
    ),
  );
}
