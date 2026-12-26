import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/discovered_device.dart';
import 'package:openastroara/models/equipment_readiness.dart';
import 'package:openastroara/models/tracking_calibration.dart';
import 'package:openastroara/models/mount_spec_sheet.dart';
import 'package:openastroara/services/camera_geometry_api.dart';
import 'package:openastroara/services/filter_wheel_names_api.dart';
import 'package:openastroara/services/focuser_props_api.dart';
import 'package:openastroara/services/rotator_props_api.dart';
import 'package:openastroara/services/telescope_optics_api.dart';
import 'package:openastroara/state/settings/equipment_connection_state.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  group('alpacaDeviceSetupUri', () {
    test('builds the Alpaca-standard per-device setup page', () {
      final uri = alpacaDeviceSetupUri(const DiscoveredDevice(
        uniqueId: 'u1',
        name: 'ZWO EFW',
        deviceType: EquipmentDeviceType.filterWheel,
        hostName: 'rc91.lan',
        ipAddress: '192.168.8.118',
        ipPort: 11111,
        alpacaDeviceNumber: 2,
        useHttps: false,
      ));
      expect(uri.toString(),
          'http://192.168.8.118:11111/setup/v1/filterwheel/2/setup');
    });

    test('falls back to hostName and honors https', () {
      final uri = alpacaDeviceSetupUri(const DiscoveredDevice(
        uniqueId: 'u1',
        name: 'Mount',
        deviceType: EquipmentDeviceType.mount,
        hostName: 'rc91.lan',
        ipAddress: '',
        ipPort: 443,
        alpacaDeviceNumber: 0,
        useHttps: true,
      ));
      expect(uri.toString(), 'https://rc91.lan/setup/v1/telescope/0/setup');
    });
  });

  group('ReadinessRules.camera', () {
    test('a reporting camera is ready with pixel size + sensor facts', () {
      final r = ReadinessRules.camera(
          'ASI2600MM',
          null,
          const CameraGeometry(
              sensorWidthPx: 6248,
              sensorHeightPx: 4176,
              pixelSizeUm: 3.76,
              maxBin: 4));
      expect(r.state, ReadinessState.ready);
      expect(r.hasBlockingGap, isFalse);
      expect(r.facts.map((f) => f.value(en)),
          containsAll(['3.76 µm', '6248×4176', 'up to 4×4']));
    });

    test('no usable sensor is a REQUIRED gap, not ready', () {
      final r = ReadinessRules.camera('ASI2600MM', null, null);
      expect(r.state, ReadinessState.gaps);
      expect(r.hasBlockingGap, isTrue);
    });
  });

  group('ReadinessRules.mount', () {
    test('optics reported → ready, name comes from mount props', () {
      final r = ReadinessRules.mount(
          'generic',
          null,
          const TelescopeOptics(focalLengthMm: 530, apertureMm: 106),
          const MountProps(name: 'iOptron CEM70', maxSlewRateDegPerSec: 4));
      expect(r.state, ReadinessState.ready);
      expect(r.label, 'iOptron CEM70');
      expect(r.facts.map((f) => f.value(en)),
          containsAll(['530 mm', '106 mm', '4°/s']));
    });

    test('#1264 the spec sheet is a fact when the bridge ships one, and silent when not', () {
      const optics = TelescopeOptics(focalLengthMm: 530, apertureMm: 106);
      final withSheet = ReadinessRules.mount('EQM-35', null, optics,
          const MountProps(name: 'EQM-35', specs: MountSpecSheet(model: 'EQM-35 Pro', source: 'manufacturer', wormPeriodS: 638, periodicErrorPpArcsec: 25)));
      expect(withSheet.state, ReadinessState.ready);
      expect(withSheet.facts.singleWhere((f) => f.label(en) == 'Spec sheet').value(en),
          'Periodic error 25″ p-p over 638 s · manufacturer');
      final without = ReadinessRules.mount('EQM-35', null, optics, const MountProps(name: 'EQM-35'));
      expect(without.state, ReadinessState.ready, reason: 'no sheet is no gap: the Unguided panel says so instead');
      expect(without.gaps, isEmpty);
      expect(without.facts.where((f) => f.label(en) == 'Spec sheet'), isEmpty);
    });

    test('#1264 a stored tracking ceiling is an informational fact; none is no gap', () {
      final bare = ReadinessRules.mount('CEM70', null,
          const TelescopeOptics(focalLengthMm: 530, apertureMm: 106), const MountProps());
      expect(bare.facts.map((f) => f.label(en)), isNot(contains('Unguided ceiling')));
      expect(bare.gaps, isEmpty);

      final r = ReadinessRules.mount(
          'CEM70',
          null,
          const TelescopeOptics(focalLengthMm: 530, apertureMm: 106),
          const MountProps(),
          tracking: TrackingCalibration(
              ceilingSeconds: 45, measuredUtc: DateTime.utc(2026, 10, 11, 23), source: 'measured'));
      expect(r.state, ReadinessState.ready);
      final fact = r.facts.singleWhere((f) => f.label(en) == 'Unguided ceiling');
      expect(fact.value(en), startsWith('45 s · measured 2026-10-1'));
    });

    test('missing focal length is a required gap even with aperture', () {
      final r = ReadinessRules.mount('CEM70', null,
          const TelescopeOptics(apertureMm: 106), const MountProps());
      expect(r.state, ReadinessState.gaps);
      expect(r.hasBlockingGap, isTrue);
      expect(r.gaps.map((g) => g.fact), [MissingFact.focalLength]);
    });
  });

  group('ReadinessRules.filterWheel', () {
    test('named slots → ready with a filters fact', () {
      final r = ReadinessRules.filterWheel(
          'EFW',
          null,
          const FilterWheelSlots([
            FilterWheelSlot(name: 'L', focusOffset: 0),
            FilterWheelSlot(name: 'Hα', focusOffset: 20),
          ]));
      expect(r.state, ReadinessState.ready);
      expect(r.facts.first.value(en), 'L · Hα');
      expect(r.facts.map((f) => f.label(en)), contains('Focus offsets'));
    });

    test('all-unnamed slots are a required gap', () {
      final r = ReadinessRules.filterWheel(
          'EFW',
          null,
          const FilterWheelSlots(
              [FilterWheelSlot(name: '  ', focusOffset: 0)]));
      expect(r.state, ReadinessState.gaps);
      expect(r.hasBlockingGap, isTrue);
    });
  });

  group('ReadinessRules.focuser / rotator — unreported props stay workable',
      () {
    test('EAF-style focuser without step size is ready + informational gap',
        () {
      final r = ReadinessRules.focuser(
          'ZWO EAF', null, const FocuserProps(canTempComp: false));
      expect(r.state, ReadinessState.ready);
      expect(r.hasBlockingGap, isFalse);
      expect(r.gaps.single.need, FactNeed.informational);
    });

    test('CAA-style rotator shows the driver-owned reverse state as a fact',
        () {
      final r = ReadinessRules.rotator('ZWO CAA', null,
          const RotatorProps(canReverse: true, reverse: true));
      expect(r.state, ReadinessState.ready);
      expect(
          r.facts.any((f) => f.label(en) == 'Reverse' && f.value(en) == 'on'), isTrue);
    });
  });

  test('what a device said and left out reads in Brazilian Portuguese (#1751)', () {
    final pt = lookupAppLocalizations(const Locale('pt', 'BR'));
    List<String> lines(DeviceReadiness r) => [
      for (final f in r.facts) '${f.label(pt)}: ${f.value(pt)}',
      for (final g in r.gaps) '${g.fact.label(pt)} — ${g.hint(pt)}',
    ];
    // Noon on the rig is the same day everywhere the test may run.
    final day = DateTime.utc(2026, 10, 11, 12);
    const optics = TelescopeOptics(focalLengthMm: 530.5, apertureMm: 106);
    expect(
      lines(
        ReadinessRules.mount(
          null,
          null,
          optics,
          const MountProps(
            maxSlewRateDegPerSec: 4.5,
            specs: MountSpecSheet(
              source: 'manufacturer',
              wormPeriodS: 638,
              periodicErrorPpArcsec: 12.5,
            ),
          ),
          tracking: TrackingCalibration(
            ceilingSeconds: 150,
            measuredUtc: day,
            source: 'measured',
          ),
        ),
      ),
      [
        'Distância focal: 530,5 mm',
        'Abertura: 106 mm',
        'Velocidade máxima de movimento: 4,5°/s',
        'Ficha técnica: Erro periódico de 12,5″ p-p em 638 s · fabricante',
        'Limite sem guiagem: 2,5 min · medido em ${formatCalibrationDate(day)}',
      ],
    );
    expect(
      lines(
        ReadinessRules.mount(
          null,
          null,
          optics,
          null,
          tracking: TrackingCalibration(
            ceilingSeconds: 45,
            measuredUtc: day,
            source: 'prior',
          ),
        ),
      ).last,
      'Limite sem guiagem: 45 s · valor anterior mantido em ${formatCalibrationDate(day)}',
    );
    expect(
      lines(
        ReadinessRules.filterWheel(
          null,
          null,
          const FilterWheelSlots([FilterWheelSlot(name: 'L', focusOffset: 20)]),
        ),
      ),
      ['Filtros: L', 'Offsets de foco: lidos da roda de filtros'],
    );
    expect(
      lines(
        ReadinessRules.filterWheel(
          null,
          null,
          const FilterWheelSlots([FilterWheelSlot(name: '', focusOffset: 0)]),
        ),
      ),
      ['Nomes dos filtros — Nenhuma posição tem nome. Defina os nomes no AlpacaBridge e toque em Verificar de novo.'],
    );
    expect(
      lines(
        ReadinessRules.focuser(
          null,
          null,
          const FocuserProps(stepSizeUm: 1.25, canTempComp: true),
        ),
      ),
      ['Tamanho do passo: 1,25 µm/passo', 'Compensação de temperatura: disponível'],
    );
    expect(
      lines(
        ReadinessRules.rotator(
          null,
          null,
          const RotatorProps(stepDeg: 0.02, canReverse: true, reverse: true),
        ),
      ),
      ['Tamanho do passo: 0,02°', 'Inverter: ligado'],
    );
    expect(
      lines(ReadinessRules.rotator(null, null, const RotatorProps(canReverse: true, reverse: false))),
      ['Inverter: desligado', 'Tamanho do passo — Não informado (é comum — ex.: ZWO CAA).'],
    );
  });
}
