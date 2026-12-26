import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../models/equipment_device_status.dart';
import '../../../models/weather_status.dart';
import '../../../state/equipment/weather_state.dart';
import '../../../state/settings/equipment_connection_state.dart';
import '../../../state/settings/safety_policies_state.dart';
import '../../../theme/ara_colors.dart';
import '../../../state/settings/site_settings_state.dart';
import '../../../util/sky_tonight.dart'
    show moonPhase, sqmDerived, sunMoonAltitudeDeg;
import '../../../widgets/equipment/equipment_connection_card.dart';
import '../../../widgets/equipment/equipment_time_format.dart';
import '../../../widgets/settings/auto_connect_row.dart';
import '../../../widgets/settings/section_load_state.dart';
import '../../../widgets/settings/settings_row.dart';

/// §37.4 Weather (ObservingConditions) panel. Shows the connected device's live
/// sensor readout via the shared connection card; the §35 threshold rows below
/// stay as references to the safety policy.
class EquipmentWeatherPanel extends ConsumerWidget {
  const EquipmentWeatherPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(weatherProvider);
    // Read only: the rig's copy once it loads (ADR 0015); not loaded until.
    final policies = ref.watch(safetyPoliciesProvider).value;
    final notifier = ref.read(weatherProvider.notifier);

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        SettingsSectionHeader(context.l10n.wizardReviewSecConnection),
        EquipmentConnectionCard<WeatherStatus>(
          status: status,
          deviceType: EquipmentDeviceType.weather,
          deviceTypeLabel: context.l10n.equipmentTypeWord('weather'),
          emptyLabel: context.l10n.equipmentNone('weather'),
          onConnect: notifier.connect,
          onDisconnect: notifier.disconnect,
          onReconnect: notifier.reconnect,
          onForget: notifier.forget,
          onRetry: notifier.refresh,
          connectedBody: (context, s) => _WeatherBody(status: s),
        ),
        AutoConnectRow(EquipmentDeviceType.weather),
        SettingsSectionHeader(context.l10n.weatherPanelThresholds),
        if (policies == null)
          SectionNotLoadedRows(safetyPoliciesProvider)
        else ...[
          // Live values from the §35 safety policies — the ONE place they are
          // configured. Shown read-only here so this panel can never disagree
          // with what actually parks the rig.
          SettingsRow(
            label: context.l10n.weatherPanelTriggers,
            helpKey: 'eq.weather.triggers_safety',
            value: policies.weatherTriggersEnabled
                ? context.l10n.deviceOn
                : context.l10n.deviceOff,
            hint: context.l10n.equipmentEditStopRules,
          ),
          SettingsRow(
            label: context.l10n.weatherPanelWindMax,
            helpKey: 'eq.weather.wind_max',
            value: context.l10n.decimalSign(policies.maxWindKmh.toString()),
            hint: context.l10n.equipmentEditStopRules,
          ),
          SettingsRow(
            label: context.l10n.weatherPanelHumidityMax,
            helpKey: 'eq.weather.humidity_max',
            value: context.l10n.decimalSign(policies.maxHumidityPct.toString()),
            hint: context.l10n.equipmentEditStopRules,
          ),
          SettingsRow(
            label: context.l10n.weatherPanelDewMargin,
            helpKey: 'eq.weather.dewpoint_margin',
            value: context.l10n.decimalSign(policies.minDewDeltaC.toString()),
            hint: context.l10n.equipmentEditStopRules,
          ),
        ],
      ],
    );
  }
}

/// Live sensor readout for the connected weather station. Every sensor is
/// optional — only the ones the device implements (non-null) are shown.
class _WeatherBody extends ConsumerWidget {
  final WeatherStatus status;
  const _WeatherBody({required this.status});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // While connecting the readings are the daemon default (transient); an `error`
    // sub-state is a failed read, not "no sensors" — surface it distinctly.
    if (status.isConnecting) return Text(context.l10n.domePanelReadingSettings);
    if (status.connectionState == EquipmentConnectionState.error) {
      return Row(
        children: [
          const Icon(Icons.error_outline, color: AraColors.accentError, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(context.l10n.deviceSensorReadFailed)),
        ],
      );
    }

    final l10n = context.l10n;
    final rows = <Widget?>[
      _sensor(l10n, l10n.deviceTemperature, status.temperatureC, '°C'),
      _sensor(l10n, l10n.deviceHumidity, status.humidityPct, '%'),
      _sensor(l10n, l10n.deviceDewPoint, status.dewPointC, '°C'),
      _sensor(l10n, l10n.weatherPanelPressure, status.pressureHpa, ' hPa'),
      _sensor(l10n, l10n.deviceCloudCover, status.cloudCoverPct, '%'),
      _sensor(l10n, l10n.weatherPanelWindSpeed, status.windSpeedMs, ' m/s'),
      _sensor(l10n, l10n.weatherPanelWindGust, status.windGustMs, ' m/s'),
      _sensor(l10n, l10n.weatherPanelWindDirection, status.windDirectionDeg, '°'),
      _sensor(l10n, l10n.weatherPanelRainRate, status.rainRate, ' mm/h'),
      _sensor(l10n, l10n.weatherPanelSkyQuality, status.skyQualityMagArcsec2, ' mag/arcsec²'),
      _sensor(l10n, l10n.weatherPanelSqmTemperature, status.skyTemperatureC, '°C'),
    ].whereType<Widget>().toList();

    // SQM-derived sky metrics — pure functions of the meter reading (same
    // formulas the WeeWX SQM extension publishes), so relaying SQM alone
    // carries the whole family.
    final sqm = status.skyQualityMagArcsec2;
    if (sqm != null && sqm.isFinite) {
      final derived = sqmDerived(sqm);
      rows.addAll([
        _computed(l10n.weatherPanelNelm, l10n.decimal(derived.nelm, 2)),
        _computed(
          l10n.weatherPanelLuminance,
          l10n.decimalSign(
            '${derived.luminanceCdM2.toStringAsExponential(2)} cd/m²',
          ),
        ),
        _computed(l10n.weatherPanelNsu, l10n.decimal(derived.nsu, 2)),
      ]);
    }

    // The sun/moon rows are computed, so "no sensors" is judged before them.
    final noSensors = rows.isEmpty;

    // Computed, not station sensors: the sun/moon geometry belongs with the
    // sky conditions the observer plans around, so it rides in the same list.
    final nowUtc = DateTime.now().toUtc();
    final site = ref.watch(siteSettingsProvider).value;
    // Same guard as tonight_sky_state._rankAt: a site not loaded, or the
    // unset (0,0), would confidently report Null Island altitudes — skip the
    // rows instead.
    if (site != null && (site.latitudeDeg != 0 || site.longitudeDeg != 0)) {
      final alt = sunMoonAltitudeDeg(
        nowUtc,
        site.latitudeDeg,
        site.longitudeDeg,
      );
      rows.addAll([
        _computed(
          l10n.weatherPanelSunAltitude,
          '${l10n.decimal(alt.sunAltDeg, 1)}°',
        ),
        _computed(
          l10n.weatherPanelMoonAltitude,
          '${l10n.decimal(alt.moonAltDeg, 1)}°',
        ),
      ]);
    }
    final moon = moonPhase(nowUtc);
    rows.add(
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Text(l10n.deviceMoon),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                l10n.weatherPanelMoonLit(
                  (moon.illuminatedFraction * 100).round(),
                  l10n.moonPhaseWords(moon.phaseName).toLowerCase(),
                ),
                textAlign: TextAlign.end,
              ),
            ),
          ],
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (noSensors)
          // Computed sky rows still follow, so say what IS shown rather than
          // a bare "no sensors" that contradicts the list under it.
          Text(l10n.weatherPanelNoSensors),
        ...rows,
        if (status.capturedAt != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              l10n.equipmentUpdatedAt(formatUtcMinute(status.capturedAt!)),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary),
            ),
          ),
      ],
    );
  }

  // A computed (non-sensor) row: same layout as [_sensor], value pre-formatted.
  Widget _computed(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Text(value),
      ],
    ),
  );

  // Returns null for an unimplemented (null) sensor — or a non-finite one (a
  // driver emitting NaN/Infinity) — so it's omitted rather than rendered as "NaN".
  Widget? _sensor(
    AppLocalizations l10n,
    String label,
    double? value,
    String unit,
  ) {
    if (value == null || !value.isFinite) return null;
    final shown = value == value.roundToDouble()
        ? value.toInt().toString()
        : l10n.decimal(value, 1);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Text('$shown$unit'),
        ],
      ),
    );
  }
}
