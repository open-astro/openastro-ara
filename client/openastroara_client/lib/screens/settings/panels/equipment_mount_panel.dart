import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../widgets/status_indicator.dart' show StatusBlink;
import '../../../models/equipment_device_status.dart';
import '../../../models/mount_status.dart';
import '../../../services/equipment_device_api.dart';
import '../../../state/equipment/mount_state.dart';
import '../../../state/settings/equipment_connection_state.dart';
import '../../../state/settings/site_settings_state.dart';
import '../../../theme/ara_colors.dart';
import '../../../util/slew_rates.dart';
import '../../../util/tracking_rate_words.dart';
import '../../../widgets/help_icon.dart';
import '../../../widgets/equipment/pose_solve_check.dart';
import '../../../widgets/equipment/equipment_connection_card.dart';
import '../../../widgets/settings/auto_connect_row.dart';
import '../../../widgets/settings/settings_row.dart';
import '../../../util/friendly_error.dart';
import '../../../l10n/l10n.dart';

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
    // direction pad), which only makes sense for a connected, capable mount.
    final mount = status.maybeWhen(
      data: (s) => (s != null && s.isConnected) ? s : null,
      orElse: () => null,
    );

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SettingsSectionHeader('Connection'),
        EquipmentConnectionCard<MountStatus>(
          status: status,
          deviceType: EquipmentDeviceType.mount,
          deviceTypeLabel: 'mount',
          emptyLabel: 'No mount connected.',
          onConnect: notifier.connect,
          onDisconnect: notifier.disconnect,
          onReconnect: notifier.reconnect,
          onForget: notifier.forget,
          onRetry: notifier.refresh,
          connectedBody: (context, s) => _MountBody(status: s),
        ),
        AutoConnectRow(EquipmentDeviceType.mount),
        // The press-and-hold direction pad sits between Auto-connect and the
        // Manual control section — shown whenever the mount can MoveAxis,
        // independent of GoTo (canSlew) capability.
        if (mount != null && (mount.capabilities?.canMoveAxis ?? false))
          _ManualMovePad(status: mount),
        // Manual control is the GoTo form only now that the direction pad has
        // its own section above — gate it on canSlew alone, or a MoveAxis-only
        // mount gets a "Manual control" header with nothing under it.
        if (mount != null && (mount.capabilities?.canSlew ?? false)) ...[
          const SettingsSectionHeader('Manual control'),
          _ManualControl(status: mount),
        ],
      ],
    );
  }
}

/// The connected mount's live body: RA/Dec + tracking/park/home state, with
/// tracking, park/unpark, and abort-slew controls gated on capabilities.
class _MountBody extends ConsumerWidget {
  final MountStatus status;
  const _MountBody({required this.status});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = status;
    if (s.isConnecting) return const Text('Reading…');
    if (s.connectionState == EquipmentConnectionState.error) {
      return const Row(
        children: [
          Icon(Icons.error_outline, color: AraColors.accentError, size: 20),
          SizedBox(width: 8),
          Expanded(child: Text('Mount read failed — check the device.')),
        ],
      );
    }
    final caps = s.capabilities;
    // The site loads itself from the rig (ADR 0015); not loaded, no rows.
    final site = ref.watch(siteSettingsProvider).value;
    final hasSite =
        site != null && (site.latitudeDeg != 0 || site.longitudeDeg != 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _row('RA (Right Ascension)', formatRaHours(s.rightAscensionHours)),
        _row('Dec (Declination)', formatDecDegrees(s.declinationDegrees)),
        // Where the last slew/sync was aimed — the mount's own target
        // bookkeeping (— when none set or the mount can't report it).
        _row('Target RA', formatRaHours(s.targetRightAscensionHours)),
        _row('Target Dec', formatDecDegrees(s.targetDeclinationDegrees)),
        // The observing site from the profile (set in the wizard / Options →
        // Safety → Site) — handy next to the mount's live position.
        if (hasSite) ...[
          _row('Latitude', _formatLatitude(site.latitudeDeg)),
          _row('Longitude', _formatLongitude(site.longitudeDeg)),
        ],
        _row('Parked', s.parked ? 'Yes' : 'No'),
        _row('At home', s.atHome ? 'Yes' : 'No'),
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
                s.runtimeState == 'unparking' ? 'Unparking…' : 'Slewing…',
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
              const Text('Tracking'),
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
                        'set tracking',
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
                            'set the tracking speed',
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
            if ((caps?.canPark ?? false) && !s.parked)
              OutlinedButton(
                onPressed: s.isBusy || s.positionUnverified
                    ? null
                    : () => _run(
                        context,
                        ref,
                        'park',
                        () => ref.read(mountProvider.notifier).park(),
                      ),
                child: const Text('Park'),
              ),
            if ((caps?.canUnpark ?? false) && s.parked)
              OutlinedButton(
                onPressed: s.isBusy
                    ? null
                    : () => _run(
                        context,
                        ref,
                        'unpark',
                        () => ref.read(mountProvider.notifier).unpark(),
                      ),
                child: const Text('Unpark'),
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
                    : () => _run(
                        context,
                        ref,
                        'home',
                        () => ref.read(mountProvider.notifier).findHome(),
                      ),
                child: const Text('Home'),
              ),
            OutlinedButton(
              onPressed: () => _run(
                context,
                ref,
                'stop',
                () => ref.read(mountProvider.notifier).abortSlew(),
              ),
              child: const Text('Stop'),
            ),
          ],
        ),
      ],
    );
  }

  static List<String> _rates(MountCapabilities? caps) => [
    for (final r in kTrackingRateOrder)
      if (caps?.trackingRates.contains(r) ?? false) r,
  ];

  static String _formatLatitude(double v) =>
      '${v.abs().toStringAsFixed(2)}° ${v >= 0 ? 'N' : 'S'}';

  static String _formatLongitude(double v) =>
      '${v.abs().toStringAsFixed(2)}° ${v >= 0 ? 'E' : 'W'}';

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text(value),
      ],
    ),
  );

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
          const SnackBar(content: Text('Another action is still in progress.')),
        );
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text("Couldn't $verb: ${failureReason(l10n, e)}"),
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
  const _ManualControl({required this.status});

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
    return Row(
      children: [
        SizedBox(
          width: 110,
          child: TextField(
            controller: _ra,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              isDense: true,
              labelText: 'RA (h)',
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 110,
          child: TextField(
            controller: _dec,
            keyboardType: const TextInputType.numberWithOptions(
              signed: true,
              decimal: true,
            ),
            decoration: const InputDecoration(
              isDense: true,
              labelText: 'Dec (°)',
            ),
          ),
        ),
        const SizedBox(width: 12),
        FilledButton(
          onPressed: busy ? null : _dispatchGoTo,
          child: const Text('GoTo'),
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
    final ra = double.tryParse(_ra.text.trim());
    final dec = double.tryParse(_dec.text.trim());
    if (ra == null ||
        dec == null ||
        ra < 0 ||
        ra >= 24 ||
        dec < -90 ||
        dec > 90) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Enter RA 0–24 h and Dec −90 to 90°.')),
      );
      return;
    }
    final l10n = context.l10n;
    try {
      final performed = await _slew(ra, dec);
      if (!performed) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Another action is still in progress.')),
        );
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text("Couldn't slew: ${failureReason(l10n, e)}"),
          backgroundColor: AraColors.accentError,
        ),
      );
    }
  }

  /// A slew the daemon refuses because a run is in progress is put to the
  /// user: slewing now stops guiding and parks the run. Yes repeats it forced;
  /// No leaves the run alone (and counts as performed: nothing else is wrong).
  Future<bool> _slew(double ra, double dec) async {
    final mount = ref.read(mountProvider.notifier);
    try {
      return await mount.slewTo(ra, dec);
    } catch (e) {
      if (!isRunInProgressRefusal(e) || !mounted) rethrow;
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('A run is in progress'),
          content: const Text(
            'Slewing now stops guiding and pauses the run; it waits for you '
            'to resume it afterwards.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Leave the run'),
            ),
            FilledButton(
              key: const Key('mount-goto-anyway'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Slew anyway'),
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

  static const int _primary = 0; // RA / Azimuth (E/W)
  static const int _secondary = 1; // Dec / Altitude (N/S)

  @override
  void initState() {
    super.initState();
    _rateOptions = buildSlewRateOptionsFromBands(
      widget.status.capabilities?.padRateBands ?? const [],
    );
    _rate = defaultSlewRate(_rateOptions);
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
    final busy = widget.status.isBusy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_rateOptions.isNotEmpty)
          _speedPicker(_rateOptions)
        else
          const Text(
            'This mount reports no manual slew rates.',
            style: TextStyle(color: AraColors.textSecondary),
          ),
        const SizedBox(height: 10),
        _directionPad(disabled: busy || _rate == null),
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  'Hold a direction to move; release to stop. Centre stops all motion.',
                  style: TextStyle(
                    color: AraColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ),
              HelpIcon(helpKey: 'eq.mount.manual_move'),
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
        const Text('Speed'),
        for (final o in options)
          ChoiceChip(
            label: Text(o.label),
            selected: _rate == o.rateDegPerSec,
            onSelected: (_) => setState(() => _rate = o.rateDegPerSec),
          ),
      ],
    );
  }

  Widget _directionPad({required bool disabled}) {
    Widget pad(IconData icon, List<(int, double)> moves) => _HoldButton(
      icon: icon,
      enabled: !disabled,
      onStart: () => _start(moves),
      onStop: () => _stop(moves.map((m) => m.$1).toSet()),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            pad(Icons.north_west, [(_secondary, 1), (_primary, -1)]),
            pad(Icons.north, [(_secondary, 1)]),
            pad(Icons.north_east, [(_secondary, 1), (_primary, 1)]),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            pad(Icons.west, [(_primary, -1)]),
            _stopButton(),
            pad(Icons.east, [(_primary, 1)]),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            pad(Icons.south_west, [(_secondary, -1), (_primary, -1)]),
            pad(Icons.south, [(_secondary, -1)]),
            pad(Icons.south_east, [(_secondary, -1), (_primary, 1)]),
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
        onPressed: () => ref.read(mountProvider.notifier).abortSlew(),
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.zero,
          shape: const CircleBorder(),
        ),
        child: const Icon(Icons.stop, color: AraColors.accentError),
      ),
    ),
  );

  void _start(List<(int, double)> moves) {
    final rate = _rate;
    if (rate == null) return;
    for (final (axis, sign) in moves) {
      _dispatchAxis(axis, sign * rate);
    }
  }

  void _stop(Set<int> axes) {
    for (final axis in axes) {
      _dispatchAxis(axis, 0);
    }
  }

  // Fire-and-forget one MoveAxis. The whole point is to not await (a release must
  // not block the UI), so the returned Future's errors are caught here — both the
  // synchronous `ref.read` (which can throw if the provider is deactivating during
  // teardown) and the async HTTP send (e.g. a momentary network drop on release).
  // A genuinely lost stop is covered by the deadman: the centre Stop / AbortSlew
  // halts all axes. (A server-side MoveAxis watchdog that auto-stops on a lost
  // heartbeat is a possible future hardening — tracked separately.)
  //
  // #1071 — a START the daemon refuses (409: not connected, or no usable rate for
  // the axis yet — the first seconds after connect, or a mount whose AxisRates
  // never answered; 400: an axis/rate it will not take) is shown once per press
  // so the pad never looks silently dead. Stop legs (rate 0) stay silent: their
  // backstop is Stop/AbortSlew, and a toast on every release would be noise.
  void _dispatchAxis(int axis, double rate) {
    try {
      ref
          .read(mountProvider.notifier)
          .moveAxis(axis: axis, rate: rate)
          .catchError((Object e) {
        if (rate != 0 && mounted) _showNudgeRefusal(e);
        return false;
      });
    } catch (_) {
      // ref.read threw during teardown — nothing to do; Stop/AbortSlew is the backstop.
    }
  }

  // One toast per press: a diagonal press issues two starts (both axes) and
  // a rapid repeat press re-issues one, each refused with the same sentence —
  // an identical message while one is showing is dropped.
  String? _shownRefusal;
  void _showNudgeRefusal(Object e) {
    final text = "Couldn't nudge the mount: ${failureReason(context.l10n, e)}";
    if (_shownRefusal == text) return;
    _shownRefusal = text;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(
          content: Text(text),
          backgroundColor: AraColors.accentError,
        ))
        .closed
        .then((_) {
      if (_shownRefusal == text) _shownRefusal = null;
    });
  }
}

/// A press-and-hold button: fires [onStart] on pointer-down and [onStop] on
/// pointer-up/cancel (and on dispose mid-hold), so a held direction moves the
/// mount and releasing — or the widget going away — always stops it.
class _HoldButton extends StatefulWidget {
  final IconData icon;
  final bool enabled;
  final VoidCallback onStart;
  final VoidCallback onStop;
  const _HoldButton({
    required this.icon,
    required this.enabled,
    required this.onStart,
    required this.onStop,
  });

  @override
  State<_HoldButton> createState() => _HoldButtonState();
}

class _HoldButtonState extends State<_HoldButton> {
  bool _held = false;

  void _down() {
    if (!widget.enabled || _held) return;
    setState(() => _held = true);
    widget.onStart();
  }

  void _up() {
    if (!_held) return;
    setState(() => _held = false);
    widget.onStop();
  }

  @override
  void didUpdateWidget(_HoldButton old) {
    super.didUpdateWidget(old);
    // If the button becomes disabled WHILE physically held — e.g. the mount goes busy from another
    // source (a sequence step, a GoTo) and the parent rebuilds with enabled=false — stop the axis.
    // Without this the icon greys out but the move keeps running until the user releases.
    if (!widget.enabled && _held) _up();
  }

  @override
  void dispose() {
    // Stop the axis if torn down mid-hold. onStop → _dispatchAxis reads the provider, which may
    // already be deactivating during teardown; _dispatchAxis's try/catch is what makes that safe, so
    // that catch must not be removed. (Stop/AbortSlew is still the deadman if this ever no-ops.)
    if (_held) widget.onStop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(4),
      child: Listener(
        onPointerDown: (_) => _down(),
        onPointerUp: (_) => _up(),
        onPointerCancel: (_) => _up(),
        child: Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: _held
                ? AraColors.accentBusy.withValues(alpha: 0.25)
                : AraColors.bgPanel,
            border: Border.all(color: AraColors.border),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            widget.icon,
            color: widget.enabled ? null : AraColors.textDisabled,
          ),
        ),
      ),
    );
  }
}
