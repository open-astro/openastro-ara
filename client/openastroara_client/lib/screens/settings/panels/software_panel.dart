import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app_version.dart';
import '../../../l10n/l10n.dart';
import '../../../services/box_api.dart';
import '../../../services/server_maintenance_api.dart';
import '../../../state/app_shell_state.dart' show selectedTabIndexProvider;
import '../../../state/box_state.dart';
import '../../../state/newer_version_state.dart';
import '../../../state/saved_server_state.dart';
import '../../../state/settings/settings_nav.dart' show kOptionsTabIndex;
import '../../../state/simple_mode_state.dart';
import '../../../state/software_state.dart';
import '../../../state/ws/ws_providers.dart' show serverLinkUpProvider;
import '../../../theme/ara_metrics.dart';
import '../../../version/ara_version.dart';
import '../../../widgets/box_parts.dart';
import '../../../widgets/newer_version.dart';
import '../../../widgets/status_indicator.dart';
import '../../../widgets/version_mismatch_warning.dart';

/// Settings › Software & updates: the versions of this app and of everything on
/// the rig's SBC, and one press that updates them. The one page for both looks.
///
/// The work itself is [boxSetupsProvider]'s: it goes on when this page closes.
class SoftwarePanel extends ConsumerStatefulWidget {
  const SoftwarePanel({super.key});

  @override
  ConsumerState<SoftwarePanel> createState() => _SoftwarePanelState();
}

class _SoftwarePanelState extends ConsumerState<SoftwarePanel> {
  late final SoftwareNotifier _software = ref.read(softwareProvider.notifier);

  /// Standard keeps this page alive under its other tabs, where nobody reads it.
  bool _shown = false;

  /// Outside the build, which may not change another provider.
  void _show(bool shown) {
    if (shown == _shown) return;
    _shown = shown;
    final software = _software;
    scheduleMicrotask(
      () => shown ? unawaited(software.open()) : software.close(),
    );
  }

  @override
  void dispose() {
    _show(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final simple = ref.watch(simpleModeActiveProvider);
    _show(simple || ref.watch(selectedTabIndexProvider) == kOptionsTabIndex);
    final l10n = context.l10n;
    final look = BoxLook(simple: simple);
    final rig = ref.watch(activeServerProvider);
    final run = ref.watch(
      boxSetupsProvider.select((all) => all[rig?.hostname]),
    );
    final software = ref.watch(softwareProvider);
    final (left, right) = rig == null
        ? (
            [
              _Versions(look: look, software: software, rig: false),
              Text(l10n.softwareNoRig, style: look.quiet),
              const NewerVersionSwitch(),
            ],
            const <Widget>[],
          )
        : run != null && run.update && run.running
        ? _running(l10n, look, run)
        : _resting(
            l10n,
            look,
            software,
            run?.update ?? false ? run : null,
            linkUp: ref.watch(serverLinkUpProvider),
          );
    return BoxHalves(
      alignment: Alignment.topLeft,
      left: left,
      right: right,
    );
  }

  /// Nothing the person can do about it here, and pressing would not help.
  static const _waits = {
    BoxProblem.busy,
    BoxProblem.tracking,
    BoxProblem.otherUpdateRunning,
    BoxProblem.rigUnclear,
  };

  (List<Widget>, List<Widget>) _running(
    AppLocalizations l10n,
    BoxLook look,
    BoxSetup run,
  ) => (
    [
      Text(l10n.softwareUpdating, style: look.heading),
      Semantics(
        liveRegion: true,
        child: Text(
          run.puttingBack
              ? l10n.softwarePuttingBack
              : run.updatingBridge
              ? l10n.boxPartOne
              : run.step == null
              ? l10n.softwareAsking
              : run.bridgeFirst
              ? l10n.softwarePartTwo
              : l10n.boxLeaveOn,
          key: const Key('software-part'),
          style: look.body,
        ),
      ),
      if (run.puttingBack || run.bridgeFirst)
        Text(l10n.boxLeaveOn, style: look.quiet),
      if (run.silent)
        BoxHint(
          key: const Key('software-silent'),
          look: look,
          icon: run.lost ? Icons.warning_amber_rounded : Icons.sync,
          text: run.lost ? l10n.softwareLost : l10n.boxSilent,
        ),
    ],
    [BoxSteps(key: const Key('software-steps'), look: look, setup: run)],
  );

  (List<Widget>, List<Widget>) _resting(
    AppLocalizations l10n,
    BoxLook look,
    Software software,
    BoxSetup? run, {
    required bool linkUp,
  }) {
    final suite = software.suite;
    // AlpacaBridge does not answer: what it said before is no news now, neither
    // the good nor what could be done. Without Ara Server the whole SBC is
    // silent.
    final silent = software.trouble != null;
    final dead = silent && !linkUp && !software.cannotInstall;
    // Told on every device until the next update: the old versions went back.
    // Any other failure only here, to the person who pressed.
    final putBack = software.putBack;
    final onlyBridge = run?.stage == BoxStage.done && run!.trouble != null;
    final trouble = onlyBridge
        ? null
        : run?.trouble ?? (putBack == null ? null : suite?.failure);
    final failed = trouble != null || putBack != null;
    final changed = putBack != null || (run?.bridgeFirst ?? false);
    // The SBC looks at the rig itself too, and stops before it changes anything.
    final refused =
        trouble != null &&
        (!trouble.failed || !changed && _waits.contains(trouble.problem));
    // Nothing went back, so no new version is the reason: a part that was silent
    // before still is, or one that was missing does not start.
    final partSilent =
        putBack == null && trouble?.problem == BoxProblem.startFailed;
    final blocked = refused || silent ? null : software.blocked;
    final wants = software.wantsUpdate && !silent;
    final missing = suite?.missing.isNotEmpty ?? false;
    final reasons = <String>[
      if (software.cannotInstall)
        l10n.softwareCannot
      else if (dead)
        ...const []
      else if (silent)
        l10n.softwareNoAnswer
      else if (software.checkTrouble case final no?)
        ?switch (no.problem) {
          BoxProblem.clockWrong => l10n.softwareClockWrong,
          _ when !missing => l10n.softwareNoInternet,
          // Ara does not work without that part, and the way to the internet
          // may be said beside the button already.
          final problem when problem == (blocked ?? trouble)?.problem => null,
          _ => boxProblemWords(l10n, no, update: true),
        }
      else if (software.neverLooks)
        l10n.softwareChecksOff
      else if (software.oldBridge &&
          !wants &&
          !onlyBridge &&
          software.checkedAt != null &&
          !failed)
        l10n.softwareTooOld,
      if (suite != null && !silent) ...[
        for (final MapEntry(:key, :value) in suite.parts.entries)
          if (value.ahead) l10n.softwareAhead(partName(l10n, key)),
        for (final key in suite.notOnServer)
          l10n.softwareNotOnServer(partName(l10n, key)),
      ],
    ];

    final title = failed
        ? BoxTitle(
            key: const Key('software-title'),
            look: look,
            // The rig works with the old versions, or was never touched, or
            // everything but one part is as it should be.
            level: refused || partSilent || putBack == PutBack.done
                ? StatusLevel.busy
                : StatusLevel.error,
            icon: refused || partSilent || putBack == PutBack.done
                ? Icons.warning_amber_rounded
                : Icons.error_outline,
            text: refused
                ? l10n.softwareRefused
                : partSilent
                ? l10n.softwarePartSilent
                : l10n.softwareFailed,
          )
        : silent
        ? null
        : onlyBridge
        ? BoxTitle(
            key: const Key('software-title'),
            look: look,
            icon: Icons.check_circle_outline,
            text: l10n.softwareBridgeDone,
          )
        : run?.stage == BoxStage.done &&
              run!.suite?.state == BoxInstallerState.succeeded
        ? BoxTitle(
            key: const Key('software-title'),
            look: look,
            level: StatusLevel.connected,
            icon: Icons.check_circle_outline,
            text: l10n.softwareDone,
          )
        : wants
        ? BoxTitle(
            key: const Key('software-title'),
            look: look,
            icon: Icons.system_update_alt,
            text: suite != null && !suite.newer && missing
                ? l10n.softwareMissing
                : l10n.softwareReady,
          )
        : (suite?.upToDate ?? false) && ref.watch(knownNewerVersionProvider) == null
        ? BoxTitle(
            key: const Key('software-title'),
            look: look,
            level: StatusLevel.connected,
            icon: Icons.check_circle_outline,
            text: l10n.softwareUpToDate,
          )
        : null;

    final waits = _waits.contains(blocked?.problem);
    return (
      [
        ?title,
        if (onlyBridge && !silent)
          Text(l10n.softwareBridgeOnly, style: look.body),
        if (failed)
          Text(
            [
              if (trouble != null)
                switch (suite?.silentPart) {
                  final part? when partSilent => l10n.softwarePartSilentHint(
                    partName(l10n, part),
                  ),
                  _ => boxProblemWords(l10n, trouble, update: !partSilent),
                },
              if (putBack == PutBack.done) l10n.softwareBack,
              if (putBack == PutBack.failed) l10n.softwareNotBack,
            ].join(' '),
            key: const Key('software-problem'),
            style: look.body,
          ),
        if (dead && trouble?.problem != BoxProblem.noAnswer)
          BoxHint(
            key: const Key('software-silent'),
            look: look,
            icon: Icons.warning_amber_rounded,
            text: l10n.boxProblemNoAnswer,
          ),
        // Above the versions, so a phone held sideways shows it unscrolled.
        if ((wants || failed) && !onlyBridge && !software.cannotInstall) ...[
          if (blocked != null)
            BoxHint(
              key: const Key('software-blocked'),
              look: look,
              icon: Icons.front_hand_outlined,
              text: boxProblemWords(l10n, blocked, update: true),
            )
          // Its own update has no way back, so nothing here promises one.
          else if (!failed && software.oldBridge)
            BoxHint(
              look: look,
              icon: Icons.warning_amber_rounded,
              text: l10n.boxBridgeFirst,
            )
          else if (!failed)
            Text(l10n.softwareReadyHint, style: look.quiet),
          FilledButton(
            key: const Key('software-update'),
            style: look.button,
            onPressed: waits ? null : _software.update,
            child: Text(failed ? l10n.boxTryAgain : l10n.softwareUpdateNow),
          ),
        ],
      ],
      [
        _Versions(look: look, software: software),
        if (software.checking || !software.read)
          Text(l10n.softwareChecking, style: look.quiet),
        for (final reason in reasons)
          Text(
            reason,
            key: ValueKey('software-note-$reason'),
            style: look.quiet,
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('software-check'),
            style: TextButton.styleFrom(
              minimumSize: look.button.minimumSize?.resolve({}),
            ),
            onPressed: software.checking
                ? null
                : () => unawaited(_software.check()),
            child: Text(l10n.softwareCheckAgain),
          ),
        ),
        const NewerVersionSwitch(),
      ],
    );
  }
}

/// What a person calls a package.
String partName(AppLocalizations l10n, String package) => switch (package) {
  SuiteStatus.server => l10n.boxServerPart,
  SuiteStatus.guider => l10n.boxGuiderPart,
  SuiteStatus.bridge => 'AlpacaBridge', // l10n-ok
  _ => package,
};

/// The version of every part, and the newer one where there is one.
class _Versions extends ConsumerWidget {
  const _Versions({
    required this.look,
    required this.software,
    this.rig = true,
  });

  final BoxLook look;
  final Software software;
  final bool rig;

  /// `0.9.0~beta1` as people see it; a nightly build's own spelling stays.
  static String _shown(String version) =>
      AraVersion.tryParse(version)?.display ?? version;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final parts = software.suite?.parts ?? const <String, SuitePart>{};
    // An SBC whose AlpacaBridge can't list them: what Ara Server says.
    final said = rig ? ref.watch(daemonVersionsProvider).value : null;
    final bridge = said?.alpacaServers
        .where((s) => s.manufacturer == 'OpenAstro.net')
        .firstOrNull
        ?.version;
    Widget row(String name, String? version, {String? newer}) => MergeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AraSpace.s12,
        children: [
          Expanded(flex: 3, child: Text(name, style: look.body)),
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  version ?? '—',
                  textAlign: TextAlign.right,
                  style: look.quiet,
                ),
                if (newer != null)
                  Text(
                    l10n.softwareNew(newer),
                    textAlign: TextAlign.right,
                    style: look.caption.copyWith(fontWeight: FontWeight.w600),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    Widget part(String package, String? otherwise) {
      final known = package == SuiteStatus.bridge && software.oldBridge
          ? software.bridge!.part
          : parts[package];
      final missing =
          known?.installed == null &&
          (software.suite?.missing.contains(package) ?? false);
      final version = known?.installed ?? (missing ? null : otherwise);
      return row(
        partName(l10n, package),
        missing
            ? l10n.softwareNotInstalled
            : version == null
            ? null
            : _shown(version),
        newer: (known?.newer ?? false) || missing
            ? switch (known?.latest) {
                final latest? => _shown(latest),
                null => null,
              }
            : null,
      );
    }

    final server = said?.daemonVersion ?? parts[SuiteStatus.server]?.installed;
    return Column(
      key: const Key('software-versions'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        row(
          l10n.shellThisApp,
          ref.watch(appDisplayVersionProvider).value,
          newer: ref.watch(knownNewerVersionProvider)?.display,
        ),
        if (rig) ...[
          part(SuiteStatus.server, said?.daemonVersion),
          part(SuiteStatus.guider, said?.guiderVersion),
          part(SuiteStatus.bridge, bridge),
          // Whether the SBC is the older one is what this page says anyway.
          VersionMismatchWarning(
            serverVersion: server,
            onlyOldApp: true,
          ),
        ],
      ],
    );
  }
}
