import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/discovered_device.dart';
import '../../../models/profile_draft.dart';
import '../../../services/equipment_discovery_api.dart';
import '../../../state/equipment/alpacabridge_setup_state.dart';
import '../../../state/equipment/equipment_discovery_provider.dart';
import '../../../widgets/alpacabridge_setup/alpacabridge_setup_panel.dart';
import '../../../state/saved_server_state.dart';
import '../../../state/settings/equipment_connection_state.dart';
import '../../../util/friendly_error.dart';
import '../../../l10n/l10n.dart';
import '../../../state/wizard_state.dart';
import '../../../theme/ara_colors.dart';
import '../../../state/settings/rig_setup_state.dart';
import '../wizard_form_kit.dart';
import '../wizard_rig_fields.dart';
import '../../../widgets/adaptive_controls.dart';

// The discovery factory moved to the state layer (the Switch card's fallback
// needs it); re-exported so existing importers keep working.
export '../../../state/equipment/equipment_discovery_provider.dart'
    show equipmentDiscoveryApiFactoryProvider;

/// §37.2 Screen 2 — Connect to AlpacaBridge.
///
/// The daemon runs Alpaca UDP discovery (port 32227) on its own subnet, so
/// the address field here is an optional override/record; the probe checks
/// the daemon's discovery path and reports reachability.
///
/// §68.2 — the probe runs automatically on entry, and **Next is gated on a
/// successful handshake**: a clean discovery response (even an empty device
/// list — the bridge being up matters, connected gear doesn't). When the
/// bridge isn't reachable the screen shows the install command prominently
/// with [Retry detection]; the only way past without a handshake is the
/// explicit non-standard-bridge skip, which requires an address override.
/// (Post-§68.1-removal, "handshake" means reachability — Alpaca has no
/// version endpoint by design.)
class ScreenAlpacaConnect extends ConsumerStatefulWidget {
  const ScreenAlpacaConnect({super.key});

  @override
  ConsumerState<ScreenAlpacaConnect> createState() =>
      _ScreenAlpacaConnectState();
}

/// The types the Connect probe counts (see [equipmentProbeTypes]).
const _summaryTypes = equipmentProbeTypes;

String _countNoun(EquipmentDeviceType t, int n) {
  final (one, many) = switch (t) {
    EquipmentDeviceType.camera => ('camera', 'cameras'),
    EquipmentDeviceType.mount => ('mount', 'mounts'),
    EquipmentDeviceType.focuser => ('focuser', 'focusers'),
    EquipmentDeviceType.filterWheel => ('filter wheel', 'filter wheels'),
    EquipmentDeviceType.rotator => ('rotator', 'rotators'),
    EquipmentDeviceType.flatPanel => ('flat panel', 'flat panels'),
    EquipmentDeviceType.dome => ('dome', 'domes'),
    EquipmentDeviceType.weather => ('weather device', 'weather devices'),
    EquipmentDeviceType.safetyMonitor => ('safety monitor', 'safety monitors'),
    EquipmentDeviceType.switchDevice => ('switch', 'switches'),
    EquipmentDeviceType.guider => ('guider', 'guiders'),
  };
  return '$n ${n == 1 ? one : many}';
}

/// "AlpacaBridge found — offering 2 cameras, 1 mount and 1 focuser." [found] lines
/// up with [_summaryTypes]. The daemon's driverless manual filter wheel is
/// not bridge gear, so it isn't counted.
String _summary(List<List<DiscoveredDevice>> found) {
  final parts = <String>[
    for (var i = 0; i < _summaryTypes.length; i++)
      if (found[i].where((d) => !d.isManualFilterWheel).length case final n
          when n > 0)
        _countNoun(_summaryTypes[i], n),
  ];
  if (parts.isEmpty) {
    return 'AlpacaBridge found — no devices yet. Plug in your gear and '
        'press Retry detection, or continue and add it later.';
  }
  final list = parts.length == 1
      ? parts.single
      : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
  // "Offering", not "connected": a vendor SDK slot can be advertised with no
  // hardware behind it (2026-08-10 phantom-slot fix), so each device is only
  // verified when the user connects it.
  return 'AlpacaBridge found — offering $list. Each one is checked when you '
      'connect it on the next steps.';
}

class _ScreenAlpacaConnectState extends ConsumerState<ScreenAlpacaConnect> {
  late final ProfileDraft _draft;
  String? _result;
  bool _ok = false;
  bool _testing = false;
  bool _skipped = false;
  // True when the last probe couldn't even start (no daemon connection) — a
  // different problem than "bridge unreachable", so it gets a plain banner,
  // not the install-command panel (installing a bridge wouldn't help).
  bool _noServer = false;

  /// A saved profile is being edited: this step only looks, and holds nobody.
  late final bool _editing;

  /// The probe or the skip lets the user go on; a bad address still holds.
  bool _open = false;

  /// What stands in the address field cannot be used; the draft keeps the last
  /// good one.
  bool _badAddress = false;

  /// The address on the rig when the user first typed over it, so the field is
  /// not built anew under their hands.
  ({String? address})? _typedOver;

  @override
  void initState() {
    super.initState();
    final wizard = ref.read(wizardControllerProvider);
    _draft = wizard.draft;
    _editing = wizard.edit != null;
    // Gate Next until the handshake (or the skip) succeeds, and auto-run the
    // probe so the happy path unblocks with zero clicks. Both touch providers,
    // so they run post-frame — a provider can't be modified mid-build. Accepted
    // consequence: the very first frame renders with Next enabled (the shell's
    // navigation reset marks steps valid synchronously); a human can't click
    // within that frame, and the probe re-gates immediately after it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _setValid(false);
      _test();
    });
  }

  void _setValid(bool valid) {
    _open = valid;
    ref
        .read(wizardStepValidProvider.notifier)
        .setValid((valid || _editing) && !_badAddress);
  }

  static const _addressField = ClearableField.alpacaBridgeAddress;

  /// The profile's address as this step leaves it: the typed one, or the one
  /// on the rig when nobody touched it.
  String? get _address =>
      _draft.alpacaBridgeAddress ??
      (_draft.clearedFields.contains(_addressField) ? null : _savedAddress);

  String? get _savedAddress => switch (_typedOver) {
    (:final address) => address,
    _ when _editing => null, // in the draft from the start
    null => ref.read(wizardRigValuesProvider).value?.setup?.bridgeAddress,
  };

  void _addressTyped(String text) => setState(() {
    _typedOver ??= (address: _savedAddress);
    _badAddress = !bridgeAddressAllowed(text);
    if (!_badAddress) {
      final typed = text.trim();
      _draft.alpacaBridgeAddress = typed.isEmpty ? null : typed;
      typed.isEmpty
          ? _draft.clearedFields.add(_addressField)
          : _draft.clearedFields.remove(_addressField);
    }
    // A granted skip is contingent on the address it skipped TO: without one
    // it is revoked and Next is gated again (unless the handshake itself has
    // succeeded, which stands on its own).
    if (_skipped && !_hasAddressOverride) {
      _skipped = false;
      _open = _ok;
    }
    _setValid(_open);
  });

  Future<void> _test() async {
    _draft.alpacaBridgeFound = false;
    final server = ref.read(activeServerProvider);
    if (server == null) {
      setState(() {
        _ok = false;
        _noServer = true;
        _result = 'Connect to your rig to look for equipment.';
      });
      // Same re-gate as the failure paths below (a retry can land here after
      // an earlier success if the active server was removed meanwhile).
      _setValid(_skipped);
      return;
    }
    setState(() {
      _testing = true;
      _noServer = false;
      _result = null;
    });
    // One-shot client per probe — close it (each instance owns its own Dio;
    // the auto-run-on-entry + retry cadence would otherwise stack leaked pools).
    final api = ref.read(equipmentDiscoveryApiFactoryProvider)(server);
    try {
      // Probe every Alpaca device type at once. Camera is the handshake: a
      // clean response (even an empty list) means the AlpacaBridge path is
      // reachable. The other types only feed the summary, so one failing
      // type doesn't hide the bridge.
      final camera =
          api.discover(EquipmentDeviceType.camera, forceRefresh: true);
      final others = [
        for (final t in _summaryTypes.skip(1))
          api
              .discover(t, forceRefresh: true)
              .catchError((Object e) {
            debugPrint('[wizard] discovery of $t failed, left out of the '
                'summary: $e');
            return const <DiscoveredDevice>[];
          }),
      ];
      final found = [await camera, ...await Future.wait(others)];
      // An empty answer is also what the rig sends when no bridge answered it,
      // and its own manual wheel needs none: only a real device proves one.
      _draft.alpacaBridgeFound = found.any(
        (devices) => devices.any((d) => !d.isManualFilterWheel),
      );
      if (!mounted) return;
      setState(() {
        _ok = true;
        _result = _summary(found);
      });
      _setValid(true); // §68.2 — handshake succeeded, Next unblocks
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() {
        _ok = false;
        _result =
            '${e.message ?? 'network error'} '
            '(${e.response?.statusCode ?? 'no response'})';
      });
      // Re-gate on EVERY failure, not just the initial one: a retry that fails
      // after an earlier success (bridge power-cycled) must re-lock Next — a
      // still-granted non-standard-bridge skip stands on its own.
      _setValid(_skipped);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _ok = false;
        _result = friendlyError(context.l10n, e, action: context.l10n.actionLookForEquipment);
      });
      _setValid(_skipped);
    } finally {
      api.close();
      if (mounted) setState(() => _testing = false);
    }
  }

  // §68.2 — the only way past Screen 2 without a handshake: an explicit skip
  // for a non-standard bridge install, which requires the address override to
  // be filled in (there's nothing to skip TO otherwise).
  void _skip() {
    setState(() => _skipped = true);
    _setValid(true);
  }

  bool get _hasAddressOverride => !_badAddress && _address != null;

  @override
  Widget build(BuildContext context) {
    final failed = _result != null && !_ok && !_testing && !_noServer;
    final noServer = _result != null && !_testing && _noServer;
    final busy = ref.watch(foundDevicesBusyProvider);
    final rig = _editing ? null : ref.watch(wizardRigValuesProvider).value;
    final setup = _editing
        ? ref.watch(wizardControllerProvider).edit?.saved.rigSetup
        : rig?.setup;
    final tooOld = setup == null && (_editing || rig != null);
    return WizardScreenScaffold(
      step: 2,
      intro: context.l10n.wizardDiscoveryIntro,
      children: [
        // A rig too old to keep an address: an edit has none to change. A new
        // profile can still be set up past a bridge Ara did not find.
        if (!_editing || !tooOld)
          WizardTextField(
            key: ValueKey(('bridge-address', _savedAddress)),
            label: context.l10n.wizardDiscoveryAddressLabel,
            initialValue: _address,
            hint: context.l10n.wizardDiscoveryAddressHint,
            helperText: tooOld ? context.l10n.rigSetupTooOld : null,
            errorText: _badAddress ? context.l10n.rigBridgeBad : null,
            onChanged: _addressTyped,
          )
        else
          WizardNote(context.l10n.rigSetupTooOld),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonalIcon(
            onPressed: _testing || busy || _badAddress
                ? null
                : () {
                    // The Found list reads the bridge again with the probe.
                    ref.read(foundDevicesProvider.notifier).redetect();
                    _test();
                  },
            icon: _testing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: AdaptiveProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.wifi_tethering, size: 18),
            label: Text(_testing ? context.l10n.wizardDiscoveryDetecting : context.l10n.wizardDiscoveryRetryDetection),
          ),
        ),
        if (_ok && _result != null) ...[
          const SizedBox(height: 16),
          // HIG-style inline status: icon + color + text (never color alone),
          // leading icon top-aligned with the first text line.
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AraColors.accentConnected.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: AraColors.accentConnected),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.check_circle,
                    size: 18, color: AraColors.accentConnected),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(_result!,
                      style: Theme.of(context).textTheme.bodySmall),
                ),
              ],
            ),
          ),
        ],
        // The add-your-devices panel (#1580): hidden while the bridge itself is unreachable.
        if (!failed && !noServer)
          const AlpacaBridgeSetupPanel(showRetry: false),
        if (noServer) ...[
          const SizedBox(height: 16),
          // Not a bridge problem — no daemon connection at all, so the install
          // command would be a red herring. Plain banner, no skip.
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AraColors.accentError.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: AraColors.accentError),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.error_outline,
                    size: 18, color: AraColors.accentError),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(_result!,
                      style: Theme.of(context).textTheme.bodySmall),
                ),
              ],
            ),
          ),
        ],
        if (failed) ...[
          const SizedBox(height: 16),
          // §68.2 — the prominent missing-bridge panel (playbook wording).
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AraColors.accentError.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: AraColors.accentError),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.error_outline,
                        size: 18, color: AraColors.accentError),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(context.l10n.wizardDiscoveryNotDetected,
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  context.l10n.wizardDiscoveryNotDetectedBody,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: AraColors.bgPrimary,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    'sudo apt install alpaca-bridge', // l10n-ok
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(fontFamily: 'monospace'),
                  ),
                ),
                const SizedBox(height: 6),
                Text(context.l10n.wizardDiscoveryDetails('$_result'),
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: AraColors.textSecondary)),
                const SizedBox(height: 8),
                // Non-standard install escape hatch: needs the address override
                // filled in — there's nothing to skip TO otherwise.
                if (!_editing) Align(
                  alignment: Alignment.centerLeft,
                  child: Tooltip(
                    message: _hasAddressOverride
                        ? context.l10n.wizardDiscoverySkipTipOn
                        : context.l10n.wizardDiscoverySkipTipOff,
                    child: TextButton(
                      onPressed:
                          _hasAddressOverride && !_skipped ? _skip : null,
                      child: Text(_skipped
                          ? context.l10n.wizardDiscoverySkipped
                          : context.l10n.wizardDiscoverySkip),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Result of [DiscoverySheet]: a chosen device, or an explicit "— None".
/// Shared by the §76 "Your equipment" screen's Choose/Change affordances.
class DeviceChoice {
  final DiscoveredDevice? device; // null = "— None"
  const DeviceChoice(this.device);
}

class DiscoverySheet extends StatefulWidget {
  final String slotLabel;
  final EquipmentDeviceType type;
  final EquipmentDiscoveryApi? api;

  const DiscoverySheet({
    super.key,
    required this.slotLabel,
    required this.type,
    required this.api,
  });

  @override
  State<DiscoverySheet> createState() => _DiscoverySheetState();
}

class _DiscoverySheetState extends State<DiscoverySheet> {
  late Future<List<DiscoveredDevice>> _future;

  @override
  void initState() {
    super.initState();
    _future = _run();
  }

  Future<List<DiscoveredDevice>> _run() {
    final api = widget.api;
    if (api == null) {
      return Future.error(const _NoRig());
    }
    return api.discover(widget.type, forceRefresh: true);
  }

  void _rescan() => setState(() => _future = _run());

  // Height for the discovered-device list: cap at 300 but shrink on short
  // screens (e.g. a phone in landscape) so the sheet never overflows. Returns
  // a double directly — no clamp()/toDouble() round-trip.
  static const double _minListHeight = 180;
  static const double _maxListHeight = 300;

  double _listHeight(BuildContext context) {
    final desired = MediaQuery.of(context).size.height * 0.45;
    if (desired < _minListHeight) return _minListHeight;
    if (desired > _maxListHeight) return _maxListHeight;
    return desired;
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                      context.l10n.wizardDiscoveryChoose(widget.slotLabel),
                      style: Theme.of(context).textTheme.titleMedium),
                ),
                IconButton(
                  tooltip: context.l10n.wizardDiscoveryRescan,
                  onPressed: _rescan,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.block, color: AraColors.textSecondary),
              title: Text(context.l10n.wizardDiscoveryNone),
              subtitle: Text(context.l10n.wizardDiscoveryNoneNote),
              onTap: () => Navigator.of(context).pop(const DeviceChoice(null)),
            ),
            const Divider(height: 1, color: AraColors.border),
            SizedBox(
              height: _listHeight(context),
              child: FutureBuilder<List<DiscoveredDevice>>(
                future: _future,
                builder: (context, snap) {
                  if (snap.connectionState == ConnectionState.waiting) {
                    return const Center(child: AdaptiveProgressIndicator());
                  }
                  if (snap.hasError) {
                    return _SheetMessage(
                      icon: Icons.error_outline,
                      color: AraColors.accentError,
                      title: context.l10n.wizardDiscoveryFailed,
                      detail: switch (snap.error!) {
                        _NoRig() => context.l10n.wizardDiscoveryNoRig,
                        final e => failureReason(context.l10n, e),
                      },
                      onRetry: _rescan,
                    );
                  }
                  final devices = snap.data ?? const <DiscoveredDevice>[];
                  if (devices.isEmpty) {
                    return _SheetMessage(
                      icon: Icons.search_off,
                      color: AraColors.textDisabled,
                      title: context.l10n.wizardDiscoveryNoDevices,
                      detail: context.l10n.wizardDiscoveryNoDevicesDetail,
                      onRetry: _rescan,
                    );
                  }
                  return ListView.separated(
                    itemCount: devices.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, color: AraColors.border),
                    itemBuilder: (_, i) {
                      final d = devices[i];
                      final scheme = d.useHttps ? 'https' : 'http';
                      final host =
                          d.hostName.isNotEmpty ? d.hostName : d.ipAddress;
                      return ListTile(
                        title: Text(d.name),
                        subtitle: Text(
                          context.l10n.wizardDiscoveryDeviceLine(
                            '$scheme://$host:${d.ipPort}',
                            d.alpacaDeviceNumber,
                          ),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: AraColors.textSecondary,
                              ),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).pop(DeviceChoice(d)),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The list was opened with no rig to ask.
class _NoRig {
  const _NoRig();
}

class _SheetMessage extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String detail;
  final VoidCallback onRetry;

  const _SheetMessage({
    required this.icon,
    required this.color,
    required this.title,
    required this.detail,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 44, color: color),
          const SizedBox(height: 12),
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(detail,
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: AraColors.textSecondary)),
          ),
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh, size: 16),
            label: Text(context.l10n.wizardDiscoveryRescan),
          ),
        ],
      ),
    );
  }
}
