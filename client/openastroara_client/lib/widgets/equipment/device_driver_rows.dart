import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../services/equipment_driver_api.dart';

/// What the rig says about a device's software: its SDK, driver, firmware and
/// serial number, each only when known.
List<(String, String)> deviceDriverRows(
  AppLocalizations l10n,
  DeviceDriver? d,
) => [
  if (d?.sdkVersion case final v?) (l10n.deviceSdk, v),
  if (d?.driverVersion case final v?) (l10n.deviceDriver, v),
  if (d?.firmware case final v?) (l10n.deviceFirmware, v),
  if (d?.serialNumber case final v?) (l10n.deviceSerialNumber, v),
];

/// [deviceDriverRows] on a device's page in the full UI; nothing while the rig
/// tells none. [type] as in [deviceDriverProvider]; another [device] there
/// (its name and whether it is connected) reads them again.
class DeviceDriverRows extends ConsumerStatefulWidget {
  const DeviceDriverRows({super.key, required this.type, required this.device});

  final String type;
  final Object? device;

  @override
  ConsumerState<DeviceDriverRows> createState() => _DeviceDriverRowsState();
}

class _DeviceDriverRowsState extends ConsumerState<DeviceDriverRows> {
  @override
  void didUpdateWidget(DeviceDriverRows old) {
    super.didUpdateWidget(old);
    if (old.device != widget.device) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.invalidate(deviceDriverProvider(widget.type));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = deviceDriverRows(
      context.l10n,
      ref.watch(deviceDriverProvider(widget.type)).value,
    );
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      key: Key('device-driver-${widget.type}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [
                Text(label),
                Expanded(child: Text(value, textAlign: TextAlign.end)),
              ],
            ),
          ),
      ],
    );
  }
}
