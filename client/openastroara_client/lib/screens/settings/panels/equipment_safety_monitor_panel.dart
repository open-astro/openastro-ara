import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../models/equipment_device_status.dart';
import '../../../models/safety_monitor_status.dart';
import '../../../state/equipment/live_reading.dart';
import '../../../state/equipment/safety_monitor_state.dart';
import '../../../state/equipment/weather_state.dart';
import '../../../state/settings/equipment_connection_state.dart';
import '../../../state/settings/safety_policies_state.dart';
import '../../../theme/ara_colors.dart';
import '../../../widgets/equipment/equipment_connection_card.dart';
import '../../../widgets/equipment/kept_device_part.dart';
import '../../../widgets/equipment/equipment_time_format.dart';
import '../../../widgets/settings/auto_connect_row.dart';
import '../../../widgets/settings/section_load_state.dart';
import '../../../widgets/settings/settings_row.dart';
import '../../simple/simple_device_windows.dart' show simpleWeatherBreaches;

/// §37.4 Safety Monitor panel. Shows the device's live `is_safe` reading +
/// connection state with connect/disconnect (via the shared connection card); the
/// §35 safety-policy rows below stay as references to the profile policy.
class EquipmentSafetyMonitorPanel extends ConsumerWidget {
  const EquipmentSafetyMonitorPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Read only: the rig's copy once it loads (ADR 0015); not loaded until.
    final section = ref.watch(safetyPoliciesProvider);
    final policies = section.value;
    final status = ref.watch(safetyMonitorProvider);
    final notifier = ref.read(safetyMonitorProvider.notifier);
    final l10n = context.l10n;
    // Weather past its limits makes the rig unsafe too (the daemon's same
    // checks, §35.1), with or without a monitor. Only the rig's own copy of
    // the limits: an old one could say the wrong thing.
    final weather = ref.watch(weatherProvider).value;
    final breaches =
        section.canSave &&
            policies != null &&
            policies.weatherTriggersEnabled &&
            weather != null
        ? simpleWeatherBreaches(l10n, weather, policies)
        : const <String>[];
    final reading = ref.watchReading(safetyMonitorProvider);
    // Its reason keeps its room, unseen, until the monitor has answered (#2502).
    final awaited = status is AsyncData && reading.old == OldReading.unread;
    final monitor = awaited ? reading.last : reading.current;
    final monitorUnsafe =
        monitor != null && monitor.isConnected && !monitor.safe;

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        SettingsSectionHeader(context.l10n.wizardReviewSecConnection),
        EquipmentConnectionCard<SafetyMonitorStatus>(
          status: status,
          deviceType: EquipmentDeviceType.safetyMonitor,
          deviceTypeLabel: context.l10n.equipmentTypeWord('safetyMonitor'),
          emptyLabel: context.l10n.equipmentNone('safetyMonitor'),
          onConnect: notifier.connect,
          onDisconnect: notifier.disconnect,
          onReconnect: notifier.reconnect,
          onForget: notifier.forget,
          onRetry: notifier.refresh,
          connectedBody: (context, s) =>
              _SafetyBody(status: s, weatherUnsafe: breaches.isNotEmpty),
        ),
        if (monitorUnsafe || breaches.isNotEmpty) ...[
          KeptDevicePart(
            awaited: awaited && breaches.isEmpty,
            over: const SizedBox.shrink(),
            child: SettingsSectionHeader(l10n.deviceWhy),
          ),
          // An ASCOM safety monitor reports safe or unsafe, never why.
          if (monitorUnsafe)
            KeptDevicePart(
              awaited: awaited,
              over: const SizedBox.shrink(),
              child: _Reason(
                Icons.sensors,
                l10n.deviceMonitorNoReason(
                  monitor.name.isEmpty ? l10n.shellSafetyMonitor : monitor.name,
                ),
              ),
            ),
          for (final b in breaches)
            _Reason(Icons.air, l10n.deviceReasonSentence(b)),
        ],
        AutoConnectRow(EquipmentDeviceType.safetyMonitor),
        SettingsSectionHeader(l10n.safetyPanelBehavior),
        if (policies == null)
          SectionNotLoadedRows(safetyPoliciesProvider)
        else ...[
          SettingsRow(
            label: l10n.safetyPanelOnUnsafe,
            helpKey: 'eq.safety.on_unsafe',
            value: _unsafeActionLabel(l10n, policies.onUnsafe),
            hint: l10n.equipmentEditStopRules,
          ),
          SettingsRow(
            label: l10n.safetyPanelAutoResume,
            helpKey: 'eq.safety.auto_resume',
            value: policies.autoResumeWhenSafe ? l10n.deviceOn : l10n.deviceOff,
            hint: l10n.equipmentEditStopRules,
          ),
          SettingsRow(
            label: l10n.safetyPanelResumeDelay,
            helpKey: 'eq.safety.resume_delay',
            value: l10n.decimalSign(policies.resumeDelayMin.toString()),
            hint: l10n.equipmentEditStopRules,
          ),
        ],
      ],
    );
  }
}

/// The connected device's live body: a Safe/Unsafe indicator (or a distinct
/// message for the connecting / error sub-states) + the last-transition time.
class _SafetyBody extends StatelessWidget {
  final SafetyMonitorStatus status;

  /// The weather is past its limits: the rig is unsafe, whatever the monitor
  /// reads.
  final bool weatherUnsafe;
  const _SafetyBody({required this.status, required this.weatherUnsafe});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final at = status.lastTransitionAt;
    final connected =
        status.connectionState == EquipmentConnectionState.connected;
    // The time is the monitor's; the rig keeps none for the weather.
    final since = connected && status.safe && weatherUnsafe
        ? l10n.deviceMonitorReadsSafe(
            status.name.isEmpty ? l10n.shellSafetyMonitor : status.name,
          )
        : at == null
        ? null
        : connected && !status.safe
        ? l10n.deviceUnsafeSince(formatUtcMinute(at))
        : l10n.deviceSafetyLastChange(formatUtcMinute(at));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // is_safe is only meaningful once connected; while connecting it's the
        // daemon default (transient), and `error` is a failed read, not a flag.
        switch (status.connectionState) {
          EquipmentConnectionState.connected => _SafeIndicator(
            safe: status.safe && !weatherUnsafe,
          ),
          EquipmentConnectionState.error => Row(
            children: [
              const Icon(Icons.error_outline, color: AraColors.accentError, size: 20),
              const SizedBox(width: 8),
              Expanded(child: Text(context.l10n.deviceSensorReadFailed)),
            ],
          ),
          _ => Text(context.l10n.domePanelReadingSettings),
        },
        if (since != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              since,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary),
            ),
          ),
      ],
    );
  }
}

/// One reason the rig is unsafe.
class _Reason extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Reason(this.icon, this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: AraColors.accentWarning),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

class _SafeIndicator extends StatelessWidget {
  final bool safe;
  const _SafeIndicator({required this.safe});

  @override
  Widget build(BuildContext context) {
    final (color, icon, text) = safe
        ? (AraColors.accentConnected, Icons.check_circle, context.l10n.deviceSafe)
        : (AraColors.accentError, Icons.warning_amber_rounded, context.l10n.deviceUnsafe);
    return Row(
      children: [
        Icon(icon, color: color, size: 22),
        const SizedBox(width: 8),
        Text(
          text,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

/// What the rig does when it turns unsafe, as the page When to stop has it.
String _unsafeActionLabel(AppLocalizations l10n, UnsafeAction action) =>
    switch (action) {
      UnsafeAction.pauseAndPark => l10n.safetyPanelPauseAndPark,
      UnsafeAction.parkOnly => l10n.safetyPanelParkOnly,
      UnsafeAction.abortAndPark => l10n.safetyPanelAbortAndPark,
      UnsafeAction.ignore => l10n.safetyPanelIgnore,
    };
