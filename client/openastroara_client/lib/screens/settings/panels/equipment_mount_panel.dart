import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../widgets/status_indicator.dart' show StatusBlink;
import '../../../models/equipment_device_status.dart';
import '../../../models/mount_status.dart';
import '../../../services/equipment_device_api.dart';
import '../../../state/equipment/mount_hold_state.dart';
import '../../../state/equipment/live_reading.dart';
import '../../../state/equipment/mount_state.dart';
import '../../../state/sequencer/sequence_list_state.dart';
import '../../../state/settings/equipment_connection_state.dart';
import '../../../state/settings/site_settings_state.dart';
import '../../simple/simple_mount_controls.dart' show SimplePointingPhase, simplePointingProvider;
import '../../simple/simple_mount_home.dart' show SimpleMountHomeSwap;
import '../../../theme/ara_colors.dart';
import '../../../util/slew_rates.dart';
import '../../../util/tracking_rate_words.dart';
import '../../../widgets/help_icon.dart';
import '../../../widgets/equipment/ask_before_gear_moves.dart';
import '../../../widgets/equipment/mount_home_question.dart';
import '../../../widgets/equipment/mount_pointing_readout.dart';
import '../../../widgets/equipment/mount_pointing_check.dart';
import '../../../widgets/equipment/pose_solve_check.dart';
import '../../../widgets/equipment/equipment_connection_card.dart';
import '../../../widgets/settings/auto_connect_row.dart';
import '../../../widgets/settings/settings_row.dart';
import '../../../util/friendly_error.dart';
import '../../../l10n/l10n.dart';
import '../../../state/stop_state.dart';
import '../../../widgets/equipment/kept_device_part.dart';
import '../../../widgets/equipment/stops_mount.dart';

/// §37.5 Mount panel. Shows the connected mount's live RA/Dec + tracking/park
/// state with tracking, park/unpark, and abort-slew controls (each gated on the
/// device's capabilities) via the shared connection card.
class EquipmentMountPanel extends ConsumerStatefulWidget {
  const EquipmentMountPanel({super.key});

  @override
  ConsumerState<EquipmentMountPanel> createState() =>
      _EquipmentMountPanelState();
}

class _EquipmentMountPanelState extends ConsumerState<EquipmentMountPanel> {
  @override
  Widget build(BuildContext context) {
    final status = ref.watch(mountProvider);
    final notifier = ref.read(mountProvider.notifier);
    // The live mount when connected — gates the manual-control section (GoTo + the
    // direction pad), which only makes sense for a connected, capable mount. A
    // held arrow keeps its pad; until a mount has answered since the app came
    // back its parts are unseen (#2502).
    final awaited =
        status is AsyncData &&
        ref.watchReading(mountProvider).old == OldReading.unread;
    final padMoves = ref.watch(mountPadMovingProvider);
    final last = padMoves || status is! AsyncLoading ? status.value : null;
    final known = padMoves ? last : status.asData?.value;
    final mount = known != null && known.isConnected ? known : null;
    // A centring that runs keeps its Cancel.
    final centring =
        ref.watch(simplePointingProvider).phase == SimplePointingPhase.centring;
    final pointed = centring ? status.value : mount;

    final page = ListView(
      padding: const EdgeInsets.all(24),
      children: [
        SettingsSectionHeader(context.l10n.wizardReviewSecConnection),
        EquipmentConnectionCard<MountStatus>(
          status: status,
          deviceType: EquipmentDeviceType.mount,
          deviceTypeLabel: context.l10n.equipmentTypeWord('mount'),
          emptyLabel: context.l10n.equipmentNone('mount'),
          onConnect: notifier.connect,
          onDisconnect: notifier.disconnect,
          onReconnect: notifier.reconnect,
          onForget: notifier.forget,
          onRetry: notifier.refresh,
          connectedBody: (context, s) => _MountBody(status: s),
          // The rig can take a Park before it has answered: a safe end.
          stop: (last) =>
              awaited && _MountBody.canPark(last)
              ? Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _MountBody(status: last).park(context, ref),
                    const _MountStop(),
                  ],
                )
              : const _MountStop(),
        ),
        AutoConnectRow(EquipmentDeviceType.mount),
        if (pointed != null)
          KeptDevicePart(
            key: const ValueKey('pointing'),
            awaited: awaited && !centring,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsSectionHeader(context.l10n.pointingLabel),
                MountPointingCheck(mount: pointed),
                const SizedBox(height: 12),
              ],
            ),
          ),
        // The press-and-hold direction pad sits between Auto-connect and the
        // Manual control section — shown whenever the mount can MoveAxis,
        // independent of GoTo (canSlew) capability.
        if (mount != null && (mount.capabilities?.canMoveAxis ?? false))
          KeptDevicePart(
            key: const ValueKey('pad'),
            awaited: awaited && !padMoves,
            child: _ManualMovePad(status: mount),
          ),
        // Manual control is the GoTo form only now that the direction pad has
        // its own section above — gate it on canSlew alone, or a MoveAxis-only
        // mount gets a "Manual control" header with nothing under it.
        // What a person typed there stays until the mount answers, but not for
        // another mount (#2502).
        if (last != null &&
            last.isConnected &&
            (last.capabilities?.canSlew ?? false))
          KeptDevicePart(
            key: const ValueKey('manual'),
            awaited: awaited && !padMoves,
            gone: mount == null,
            over: mount == null
                ? const SizedBox.shrink()
                : const DeviceReadingWheel(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsSectionHeader(context.l10n.mountPanelManualControl),
                _ManualControl(key: ValueKey(last.deviceId), status: last),
              ],
            ),
          ),
      ],
    );
    // Opened from Simple Mode, the page asks "Is the mount at Home?" itself, and
    // its bar keeps Emergency Stop; Standard has a dialog for it.
    return MountHomePlace(
      actions: const {
        MountHomeAction.park,
        MountHomeAction.home,
        MountHomeAction.goTo,
        MountHomeAction.center,
      },
      builder: (_, asked) =>
          SimpleMountHomeSwap(asked: asked, titled: true, child: page),
    );
  }
}

/// Stops the mount, whatever its reading says.
class _MountStop extends ConsumerWidget {
  const _MountStop();

  @override
  Widget build(BuildContext context, WidgetRef ref) => StopsMount(
    child: OutlinedButton(
      onPressed: () => unawaited(ref.read(stopProvider.notifier).mount()),
      child: Text(context.l10n.deviceStop),
    ),
  );
}

/// The connected mount's live body: RA/Dec + tracking/park/home state, with
/// tracking, park/unpark, and abort-slew controls gated on capabilities.
class _MountBody extends ConsumerWidget {
  final MountStatus status;
  const _MountBody({required this.status});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(planOnRigProvider, (_, _) {}); // known by the time of a tap
    final s = status;
    if (s.isConnecting) return Text(context.l10n.domePanelReadingSettings);
    if (s.connectionState == EquipmentConnectionState.error) {
      return Row(
        children: [
          const Icon(Icons.error_outline, color: AraColors.accentError, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(context.l10n.equipmentReadFailed('mount'))),
        ],
      );
    }
    final caps = s.capabilities;
    // The site loads itself from the rig (ADR 0015); not loaded, no rows.
    final site = ref.watch(siteSettingsProvider).value;
    final hasSite =
        site != null && (site.latitudeDeg != 0 || site.longitudeDeg != 0);
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _row(l10n.mountPanelRa, formatRaHours(s.rightAscensionHours)),
        _row(l10n.mountPanelDec, formatDecDegrees(s.declinationDegrees)),
        // Where the last slew/sync was aimed — the mount's own target
        // bookkeeping (— when none set or the mount can't report it).
        _row(l10n.mountPanelTargetRa, formatRaHours(s.targetRightAscensionHours)),
        _row(l10n.mountPanelTargetDec, formatDecDegrees(s.targetDeclinationDegrees)),
        // The observing site from the profile (set in the wizard / Options →
        // Safety → Site) — handy next to the mount's live position.
        if (hasSite) ...[
          _row(l10n.shellLatitude, _formatLatitude(l10n, site.latitudeDeg)),
          _row(
            l10n.shellLongitude,
            _formatLongitude(l10n, site.longitudeDeg),
          ),
        ],
        _row(
          l10n.deviceParked,
          s.parked ? l10n.wizardReviewYes : l10n.wizardReviewNo,
        ),
        _row(
          l10n.deviceAtHome,
          s.atHome ? l10n.wizardReviewYes : l10n.wizardReviewNo,
        ),
        // #2070 — the rig does not trust the mount's position (it may have
        // lost power): GoTo, Park and Polar Align are refused until the user
        // confirms Home (#2173: or, after an unconfirmed stop only, a Home
        // search ends at Home).
        if (s.positionUnverified) _PositionUnverified(status: s),
        if (s.isBusy)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            // DESIGN.md status rule: slewing is working (blinking green),
            // unparking is on its way between two states (blue).
            child: StatusBlink(
              on: s.runtimeState != 'unparking',
              child: Text(
                s.runtimeState == 'unparking' // l10n-ok
                    ? l10n.deviceUnparking
                    : l10n.mountPanelSlewing,
                style: TextStyle(
                  color: s.runtimeState == 'unparking'
                      ? AraColors.accentInfo
                      : AraColors.accentConnected,
                ),
              ),
            ),
          ),
        if (caps?.canSetTracking ?? false)
          Row(
            children: [
              Text(l10n.deviceTracking),
              HelpIcon(helpKey: 'eq.mount.tracking', device: s.name),
              const Spacer(),
              Switch(
                key: const Key('mount_tracking_switch'),
                value: s.tracking,
                onChanged: s.parked
                    ? null
                    : (v) => _run(
                        context,
                        ref,
                        l10n.actionSetTracking,
                        () => ref.read(mountProvider.notifier).setTracking(v),
                      ),
              ),
            ],
          ),
        // #1649 — the drive rate, when the mount offers more than one.
        if (_rates(caps) case final rates when rates.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                Text(context.l10n.deviceTrackingSpeed),
                const Spacer(),
                SegmentedButton<String>(
                  key: const Key('mount_tracking_rate'),
                  showSelectedIcon: false,
                  emptySelectionAllowed: true,
                  segments: [
                    for (final r in rates)
                      ButtonSegment(
                        value: r,
                        label: Text(trackingRateWord(context.l10n, r)),
                      ),
                  ],
                  selected: {?s.trackingRate},
                  onSelectionChanged: s.parked
                      ? null
                      : (v) {
                          if (v.isEmpty) return;
                          _run(
                            context,
                            ref,
                            l10n.actionSetTrackingSpeed,
                            () => ref
                                .read(mountProvider.notifier)
                                .setTrackingRate(v.first),
                          );
                        },
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (canPark(s)) park(context, ref),
            if ((caps?.canUnpark ?? false) && s.parked)
              OutlinedButton(
                onPressed: s.isBusy
                    ? null
                    : () => _run(
                        context,
                        ref,
                        l10n.actionUnparkIt,
                        () => ref.read(mountProvider.notifier).unpark(),
                      ),
                child: Text(l10n.polarUnpark),
              ),
            // Home slews to the mount's homing switch — disabled while parked (must
            // unpark first) or busy. Shown only when the mount supports FindHome.
            // #2173 — on while the position is unverified, as NINA allows Find
            // Home at any time: it is the way out. After a power loss or a jump
            // the user then confirms Home by eye; after an unconfirmed stop a
            // search seen to run that ends at Home trusts the position again.
            if (caps?.canFindHome ?? false)
              OutlinedButton(
                key: const Key('mount_find_home'),
                onPressed: (s.isBusy || s.parked)
                    ? null
                    : () => _move(
                        context,
                        ref,
                        GearMove.homeMount,
                        l10n.actionHomeIt,
                        ref.read(mountProvider.notifier).findHome,
                      ),
                child: Text(l10n.deviceHome),
              ),
            const _MountStop(),
          ],
        ),
      ],
    );
  }

  static bool canPark(MountStatus s) =>
      (s.capabilities?.canPark ?? false) && !s.parked;

  Widget park(BuildContext context, WidgetRef ref) => OutlinedButton(
    onPressed: status.isBusy || status.positionUnverified
        ? null
        : () => _move(
            context,
            ref,
            GearMove.parkMount,
            context.l10n.actionParkIt,
            ref.read(mountProvider.notifier).park,
          ),
    child: Text(context.l10n.devicePark),
  );

  static List<String> _rates(MountCapabilities? caps) => [
    for (final r in kTrackingRateOrder)
      if (caps?.trackingRates.contains(r) ?? false) r,
  ];

  static String _formatLatitude(AppLocalizations l10n, double v) =>
      '${l10n.decimal(v.abs(), 2)}° '
      '${v >= 0 ? l10n.shellHemiNorth : l10n.shellHemiSouth}';

  static String _formatLongitude(AppLocalizations l10n, double v) =>
      '${l10n.decimal(v.abs(), 2)}° '
      '${v >= 0 ? l10n.shellHemiEast : l10n.shellHemiWest}';

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text(value),
      ],
    ),
  );

  /// [_run] for Park and Home: asks first while a plan is on the rig. Unpark
  /// and Stop never ask.
  Future<void> _move(
    BuildContext context,
    WidgetRef ref,
    GearMove move,
    String verb,
    Future<bool> Function() action,
  ) async {
    if (await mayMoveGear(context, move) && context.mounted) {
      // Item L — refused for an unverified mount: ask "Is the mount at Home?"
      // here, then go again after a yes.
      await _run(
        context,
        ref,
        verb,
        () => retryAfterHomeQuestion(
          context,
          move == GearMove.parkMount
              ? MountHomeAction.park
              : MountHomeAction.home,
          action,
        ),
      );
    }
  }

  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    String verb,
    Future<bool> Function() action,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      final performed = await action();
      if (!performed) {
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.filterDropdownBusy)),
        );
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('${l10n.errorCouldnt(verb)}: ${failureReason(l10n, e)}'),
          backgroundColor: AraColors.accentError,
        ),
      );
    }
  }
}

/// #2070 — the rig does not trust the mount's reported position (a mount
/// without absolute encoders reports Home wherever it points after a power
/// loss). The confirmation shows once the mount reports Home, and asks first.
class _PositionUnverified extends ConsumerWidget {
  final MountStatus status;
  const _PositionUnverified({required this.status});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Padding(
      key: const Key('mount_position_unverified'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.warning_amber,
                color: AraColors.accentError,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.mountPositionUnverifiedTitle,
                  style: const TextStyle(color: AraColors.errorText),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            status.positionUnverifiedByStop
                ? l10n.mountPositionStopUnconfirmedBody
                : l10n.mountPositionUnverifiedBody,
          ),
          const SizedBox(height: 8),
          // Item L — where the mount says it points, as the Home question
          // shows it.
          const MountPointingReadout(),
          const SizedBox(height: 4),
          if (status.atHome)
            OutlinedButton(
              key: const Key('mount_confirm_home'),
              onPressed: () => _confirm(context, ref),
              child: Text(l10n.mountConfirmAtHome),
            )
          else
            // #2173 — Home is the way out on a mount that can find Home (then an
            // eye check, unless only the stop was unconfirmed or the driver says
            // its Home is a sensor search); one that cannot is sent to its hand
            // controller's search.
            Text(
              (status.capabilities?.canFindHome ?? false)
                  ? (status.positionUnverifiedByStop
                        ? l10n.mountPositionStopUnconfirmedPressHome
                        : (status.capabilities?.homeIsSensorSearch ?? false)
                        ? l10n.mountPositionSensorSearchPressHome
                        : l10n.mountPositionUnverifiedPressHome)
                  : l10n.mountPositionUnverifiedRunZeroSearch,
            ),
          // #2173 — or a plate solve, which moves nothing.
          const PoseSolveCheck(),
        ],
      ),
    );
  }

  Future<void> _confirm(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.mountPositionUnverifiedTitle),
        content: Text(l10n.mountConfirmAtHomeQuestion),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.deviceCancel),
          ),
          TextButton(
            key: const Key('mount_confirm_home_yes'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.mountConfirmAtHomeYes),
          ),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await ref.read(mountProvider.notifier).confirmHome();
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${l10n.mountCouldntConfirmHome}: ${failureReason(l10n, e)}',
          ),
          backgroundColor: AraColors.accentError,
        ),
      );
    }
  }
}

/// §37.5 manual control: a GoTo (slew to RA/Dec) plus a press-and-hold 8-way
/// direction pad with a speed picker. Primary axis = RA/Az (E/W), secondary =
/// Dec/Alt (N/S); corners drive both. Each part is gated on the mount's caps.
class _ManualControl extends ConsumerStatefulWidget {
  final MountStatus status;
  const _ManualControl({super.key, required this.status});

  @override
  ConsumerState<_ManualControl> createState() => _ManualControlState();
}

class _ManualControlState extends ConsumerState<_ManualControl> {
  final _ra = TextEditingController();
  final _dec = TextEditingController();

  @override
  void dispose() {
    _ra.dispose();
    _dec.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final busy = widget.status.isBusy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [if (widget.status.capabilities?.canSlew ?? false) _goTo(busy)],
    );
  }

  Widget _goTo(bool busy) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 140,
          child: TextField(
            controller: _ra,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              isDense: true,
              labelText: context.l10n.mountPanelRaField,
            ),
          ),
        ),
        SizedBox(
          width: 140,
          child: TextField(
            controller: _dec,
            keyboardType: const TextInputType.numberWithOptions(
              signed: true,
              decimal: true,
            ),
            decoration: InputDecoration(
              isDense: true,
              labelText: context.l10n.mountPanelDecField,
            ),
          ),
        ),
        FilledButton(
          onPressed: busy ? null : _dispatchGoTo,
          child: Text(context.l10n.mountPanelGoTo),
        ),
        HelpIcon(
          helpKey: 'eq.mount.goto',
          device: ref.watch(mountProvider).value?.name,
        ),
      ],
    );
  }

  Future<void> _dispatchGoTo() async {
    final messenger = ScaffoldMessenger.of(context);
    final ra = context.l10n.readNumber(_ra.text);
    final dec = context.l10n.readNumber(_dec.text);
    if (ra == null ||
        dec == null ||
        ra < 0 ||
        ra >= 24 ||
        dec < -90 ||
        dec > 90) {
      messenger.showSnackBar(
        SnackBar(content: Text(context.l10n.mountPanelEnterRaDec)),
      );
      return;
    }
    final l10n = context.l10n;
    final mount = ref.read(mountProvider.notifier);
    try {
      // Item L — refused for an unverified mount: ask here, then go again.
      final performed = await retryAfterHomeQuestion(
        context,
        MountHomeAction.goTo,
        () => _slew(mount, ra, dec),
      );
      if (!performed) {
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.filterDropdownBusy)),
        );
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${l10n.errorCouldnt(l10n.actionSlewIt)}: ${failureReason(l10n, e)}',
          ),
          backgroundColor: AraColors.accentError,
        ),
      );
    }
  }

  /// A slew the daemon refuses because a run is in progress is put to the
  /// user: slewing now stops guiding and parks the run. Yes repeats it forced;
  /// No leaves the run alone (and counts as performed: nothing else is wrong).
  Future<bool> _slew(MountNotifier mount, double ra, double dec) async {
    try {
      return await mount.slewTo(ra, dec);
    } catch (e) {
      if (!isRunInProgressRefusal(e) || !mounted) rethrow;
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.mountPanelRunTitle),
          content: Text(context.l10n.mountPanelRunBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(context.l10n.mountPanelLeaveRun),
            ),
            FilledButton(
              key: const Key('mount-goto-anyway'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(context.l10n.mountPanelSlewAnyway),
            ),
          ],
        ),
      );
      if (go != true) return true;
      return await mount.slewTo(ra, dec, force: true);
    }
  }
}

/// §37.5 manual move: a press-and-hold 8-way direction pad with a speed
/// picker. Primary axis = RA/Az (E/W), secondary = Dec/Alt (N/S); corners
/// drive both. Gated on the mount's canMoveAxis and rendered between
/// Auto-connect on boot and the Manual control section — available right
/// after connect, independent of the GoTo (canSlew) capability.
class _ManualMovePad extends ConsumerStatefulWidget {
  final MountStatus status;
  const _ManualMovePad({required this.status});

  @override
  ConsumerState<_ManualMovePad> createState() => _ManualMovePadState();
}

class _ManualMovePadState extends ConsumerState<_ManualMovePad> {
  double? _rate;
  // Slew-speed options, built from the mount's reported rate bands (#1126):
  // the driver's own ladder when every band is a discrete step, else
  // percentage presets of the max (1/5/10/25/50/100%) from the band's minimum
  // up (#1085). Every option lies inside a band, so the default never asks
  // for a rate the daemon refuses.
  List<SlewRateOption> _rateOptions = const [];

  late final MountHold _hold;

  @override
  void initState() {
    super.initState();
    _rateOptions = buildSlewRateOptionsFromBands(
      widget.status.capabilities?.padRateBands ?? const [],
    );
    _rate = defaultSlewRate(_rateOptions);
    _hold = MountHold(
      ref,
      onChanged: () {
        if (mounted) setState(() {});
      },
      onRefused: (e) =>
          _say(
        '${context.l10n.errorCouldnt(context.l10n.actionNudgeMount)}: '
        '${failureReason(context.l10n, e)}',
      ),
    );
  }

  @override
  void dispose() {
    _hold.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_ManualMovePad old) {
    super.didUpdateWidget(old);
    // If the panel rebuilds for a mount with a different rate set (e.g. disconnect
    // then reconnect to different hardware), re-seed _rate — otherwise it holds the
    // old mount's value: no chip shows selected and a nudge sends a stale rate the
    // new driver may reject or clamp with no feedback.
    final oldBands =
        old.status.capabilities?.padRateBands ?? const <SlewRateBand>[];
    final newBands =
        widget.status.capabilities?.padRateBands ?? const <SlewRateBand>[];
    if (!_sameBands(oldBands, newBands)) {
      _rateOptions = buildSlewRateOptionsFromBands(newBands);
      _rate = defaultSlewRate(_rateOptions);
    }
  }

  static bool _sameBands(List<SlewRateBand> a, List<SlewRateBand> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final blocker = watchMountHoldBlocker(ref, context.l10n, widget.status);
    final rate = blocker == null ? _rate : null;
    // Locked while held (a plan started, the mount parked): stop at once.
    if (rate == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _hold.release());
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_rateOptions.isNotEmpty)
          _speedPicker(_rateOptions)
        else
          Text(
            context.l10n.mountPanelNoRates,
            style: const TextStyle(color: AraColors.textSecondary),
          ),
        const SizedBox(height: 10),
        _directionPad(rate),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  blocker ??
                      context.l10n.mountPanelPadHint,
                  key: const Key('mount_pad_hint'),
                  style: const TextStyle(
                    color: AraColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ),
              const HelpIcon(helpKey: 'eq.mount.manual_move'),
            ],
          ),
        ),
      ],
    );
  }

  // Speed buttons: one ChoiceChip per slew-rate option (percentage presets of
  // the max, from the band's minimum up, for a mount reporting one continuous
  // band; the driver's own ladder for discrete steps, #1085/#1126). The
  // selected rate is what the direction pad sends at press time; it defaults
  // to the middle option, so a fresh connect never lurches at full speed.
  Widget _speedPicker(List<SlewRateOption> options) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(context.l10n.padSpeed),
        for (final o in options)
          ChoiceChip(
            label: Text(context.l10n.decimalSign(o.label)),
            selected: _rate == o.rateDegPerSec,
            onSelected: (_) => setState(() => _rate = o.rateDegPerSec),
          ),
      ],
    );
  }

  void _press(String direction, double rate) {
    // Before the mount reports it: Sync must never write an old solve.
    ref.read(simplePointingProvider.notifier).moved();
    _hold.press(direction, rate);
  }

  /// The arrows send [rate]; null: they are off. Stop never is.
  Widget _directionPad(double? rate) {
    Widget pad(IconData icon, String direction) => _HoldButton(
      icon: icon,
      hold: _hold,
      direction: direction,
      onPress: rate == null ? null : () => _press(direction, rate),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            pad(Icons.north_west, 'nw'),
            pad(Icons.north, 'n'),
            pad(Icons.north_east, 'ne'),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            pad(Icons.west, 'w'),
            _stopButton(),
            pad(Icons.east, 'e'),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            pad(Icons.south_west, 'sw'),
            pad(Icons.south, 's'),
            pad(Icons.south_east, 'se'),
          ],
        ),
      ],
    );
  }

  Widget _stopButton() => Padding(
    padding: const EdgeInsets.all(4),
    child: SizedBox(
      width: 52,
      height: 52,
      child: OutlinedButton(
        onPressed: _hold.stopAll,
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.zero,
          shape: const CircleBorder(),
        ),
        child: const Icon(Icons.stop, color: AraColors.accentError),
      ),
    ),
  );

  // One toast at a time: a rapid repeat press is refused with the same
  // sentence, and an identical message while one is showing is dropped.
  String? _shown;
  void _say(String text) {
    if (!mounted || _shown == text) return;
    _shown = text;
    ScaffoldMessenger.of(context)
        .showSnackBar(
          SnackBar(content: Text(text), backgroundColor: AraColors.accentError),
        )
        .closed
        .then((_) {
          if (_shown == text) _shown = null;
        });
  }
}

/// One arrow, drawn; [MountArrow] says when a press starts and ends.
class _HoldButton extends StatelessWidget {
  final IconData icon;
  final MountHold hold;
  final String direction;

  /// Null: the arrow is off.
  final VoidCallback? onPress;
  const _HoldButton({
    required this.icon,
    required this.hold,
    required this.direction,
    required this.onPress,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(4),
      child: MountArrow(
        hold: hold,
        direction: direction,
        onPress: onPress,
        child: Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: hold.held == direction
                ? AraColors.accentBusy.withValues(alpha: 0.25)
                : AraColors.bgPanel,
            border: Border.all(color: AraColors.border),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            icon,
            color: onPress != null ? null : AraColors.textDisabled,
          ),
        ),
      ),
    );
  }
}
