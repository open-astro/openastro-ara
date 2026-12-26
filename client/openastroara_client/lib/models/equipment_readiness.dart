import '../l10n/l10n.dart';
import '../services/camera_geometry_api.dart';
import 'tracking_calibration.dart';
import '../services/filter_wheel_names_api.dart';
import '../services/focuser_props_api.dart';
import '../services/rotator_props_api.dart';
import '../services/telescope_optics_api.dart';
import '../state/settings/equipment_connection_state.dart';
import 'discovered_device.dart';

/// §76.3 — one device card's verification state on the Wizard 2.0
/// "Your equipment" screen. Facts are READ from Alpaca and displayed, never
/// asked; a gap sends the user to the Alpaca setup page (the fact's owner)
/// rather than opening a duplicate ARA form.
enum ReadinessState {
  /// Connect + read in flight — the card shows a spinner.
  reading,

  /// Every required fact was read — ✅.
  ready,

  /// Connected and read, but at least one fact is missing — ⚠️ with the
  /// deep link + Recheck affordance.
  gaps,

  /// The assigned device wasn't on the bridge, never finished connecting, or
  /// the read failed — ⚠️ with a retry affordance.
  unreachable,
}

/// How much a missing fact matters. A [required] gap makes the card amber
/// (imaging math needs it — pixel size, focal length); an [informational] one
/// is merely noted (e.g. a focuser that doesn't report its step size — common
/// and workable).
enum FactNeed { required, informational }

/// Words for a card, in the language the page shows.
typedef CardWords = String Function(AppLocalizations l);

/// One fact successfully read from the device, ready for display
/// ("Pixel size" / "3.76 µm").
class DeviceFact {
  final CardWords label;
  final CardWords value;
  const DeviceFact(this.label, this.value);
}

/// What a device left out. [device] and [connection]: nothing could be read.
enum MissingFact {
  sensor,
  focalLength,
  aperture,
  filterNames,
  stepSize,
  device,
  connection;

  String label(AppLocalizations l) => switch (this) {
    sensor => l.wizardGapSensor,
    focalLength => l.wizardReviewRowFocalLength,
    aperture => l.wizardReviewRowAperture,
    filterNames => l.wizardEditFilterNames,
    stepSize => l.wizardReviewRowStepSize,
    device => l.wizardGapDevice,
    connection => l.wizardReviewSecConnection,
  };
}

/// One fact the device SHOULD have reported but didn't. [hint] says where to
/// fix it (usually "set it in AlpacaBridge, then Recheck").
class DeviceGap {
  final MissingFact fact;
  final FactNeed need;
  final CardWords hint;
  const DeviceGap(this.fact, this.need, this.hint);
}

/// The raw typed read results behind a card, so the screen can write the
/// facts into the ProfileDraft (the save mappers consume the draft, not the
/// display strings). Only the fields for the card's own type are set.
class DeviceFactsPayload {
  final CameraGeometry? camera;
  final TelescopeOptics? optics;
  final MountProps? mountProps;
  final FilterWheelSlots? filterWheelSlots;
  final FocuserProps? focuserProps;
  final RotatorProps? rotatorProps;

  const DeviceFactsPayload({
    this.camera,
    this.optics,
    this.mountProps,
    this.filterWheelSlots,
    this.focuserProps,
    this.rotatorProps,
  });
}

/// The full readiness picture for one assigned device slot.
class DeviceReadiness {
  final EquipmentDeviceType type;

  /// The real device name from the bridge; null when it is not known.
  final String? label;

  final ReadinessState state;
  final List<DeviceFact> facts;
  final List<DeviceGap> gaps;

  /// The Alpaca-standard browser setup page for this device, when the
  /// discovery record is known ([alpacaDeviceSetupUri]).
  final Uri? setupUri;

  /// The raw read results behind [facts], for draft application. Null until a
  /// read completes (and on unreachable cards).
  final DeviceFactsPayload? payload;

  const DeviceReadiness({
    required this.type,
    this.label,
    required this.state,
    this.facts = const [],
    this.gaps = const [],
    this.setupUri,
    this.payload,
  });

  /// True when a REQUIRED fact is missing — the ⚠️ that gates green.
  bool get hasBlockingGap =>
      gaps.any((g) => g.need == FactNeed.required) ||
      state == ReadinessState.unreachable;

  DeviceReadiness copyWith({
    ReadinessState? state,
    List<DeviceFact>? facts,
    List<DeviceGap>? gaps,
    String? label,
    Uri? setupUri,
  }) =>
      DeviceReadiness(
        type: type,
        label: label ?? this.label,
        state: state ?? this.state,
        facts: facts ?? this.facts,
        gaps: gaps ?? this.gaps,
        setupUri: setupUri ?? this.setupUri,
        payload: payload,
      );
}

/// The device's browser setup page per the ASCOM Alpaca spec
/// (`/setup/v1/{device_type}/{device_number}/setup`) — spec-mandated on every
/// conformant server, so the wizard's "fix it in AlpacaBridge" deep link works
/// against AlpacaBridge and third-party servers alike.
Uri alpacaDeviceSetupUri(DiscoveredDevice d) => Uri(
      scheme: d.useHttps ? 'https' : 'http',
      host: d.ipAddress.isNotEmpty ? d.ipAddress : d.hostName,
      port: d.ipPort,
      path:
          '/setup/v1/${DiscoveredDevice.pathSegmentFor(d.deviceType)}/${d.alpacaDeviceNumber}/setup',
    );

/// Trim a double for display: "3.76", "530", "2.9".
String _num(double v) {
  final s = v.toStringAsFixed(2);
  return s.replaceFirst(RegExp(r'\.?0+$'), '');
}

/// §76.3 classifiers — pure result → (facts, gaps) rules, one per fact-bearing
/// device type. Each takes the API read result where `null` means "connected
/// but reported nothing usable" (transport failures never reach a classifier —
/// the notifier maps those to [ReadinessState.unreachable]).
abstract final class ReadinessRules {
  static DeviceReadiness camera(String? label, Uri? setupUri, CameraGeometry? g) {
    if (g == null) {
      return DeviceReadiness(
        type: EquipmentDeviceType.camera,
        label: label,
        state: ReadinessState.gaps,
        setupUri: setupUri,
        payload: const DeviceFactsPayload(),
        gaps: [
          DeviceGap(MissingFact.sensor, FactNeed.required,
              (l) => l.wizardGapSensorHint),
        ],
      );
    }
    return DeviceReadiness(
      type: EquipmentDeviceType.camera,
      label: label,
      state: ReadinessState.ready,
      setupUri: setupUri,
      payload: DeviceFactsPayload(camera: g),
      facts: [
        DeviceFact((l) => l.wizardReviewRowPixelSize,
            (l) => '${l.decimalSign(_num(g.pixelSizeUm))} µm'),
        DeviceFact((l) => l.monitorSensor,
            (_) => '${g.sensorWidthPx}×${g.sensorHeightPx}'),
        if (g.maxBin > 1)
          DeviceFact((l) => l.wizardReviewRowBinning,
              (l) => l.wizardFactBinning('${g.maxBin}×${g.maxBin}')),
      ],
    );
  }

  static DeviceReadiness mount(String? label, Uri? setupUri,
      TelescopeOptics? optics, MountProps? props,
      {TrackingCalibration? tracking}) {
    final facts = <DeviceFact>[];
    final gaps = <DeviceGap>[];
    final fl = optics?.focalLengthMm;
    final ap = optics?.apertureMm;
    if (fl != null) {
      facts.add(DeviceFact((l) => l.wizardReviewRowFocalLength,
          (l) => '${l.decimalSign(_num(fl))} mm'));
    } else {
      gaps.add(DeviceGap(MissingFact.focalLength, FactNeed.required,
          (l) => l.wizardGapOpticsHint));
    }
    if (ap != null) {
      facts.add(DeviceFact((l) => l.wizardReviewRowAperture,
          (l) => '${l.decimalSign(_num(ap))} mm'));
    } else {
      gaps.add(DeviceGap(MissingFact.aperture, FactNeed.required,
          (l) => l.wizardGapOpticsHint));
    }
    final rate = props?.maxSlewRateDegPerSec;
    if (rate != null) {
      facts.add(DeviceFact((l) => l.wizardFactSlewRate,
          (l) => '${l.decimalSign(_num(rate))}°/s'));
    }
    // #1264 — the mount's spec sheet (AlpacaBridge #815): the tracking prior
    // an unguided run starts from. A fact when the bridge ships one; no gap
    // when it does not — a gap would amber every mount card while no bridge
    // build ships sheets yet, and Settings → Imaging → Unguided already says
    // "No spec sheet for this mount".
    if (props?.specs case final sheet?) {
      facts.add(DeviceFact((l) => l.wizardFactSpecSheet, sheet.trackingFact));
    }
    // #1264 — the unguided exposure ceiling the last Tracking Probe found (or
    // the prior it kept). Informational: a guided rig never needs it, and an
    // unguided one measures it on its first run, so its absence is no gap.
    if (tracking != null) {
      final when = formatCalibrationDate(tracking.measuredUtc);
      facts.add(DeviceFact((l) => l.wizardFactCeiling, (l) {
        final seconds =
            l.decimalSign(formatExposureSeconds(tracking.ceilingSeconds));
        return tracking.measured
            ? l.wizardFactCeilingMeasured(seconds, when)
            : l.wizardFactCeilingPrior(seconds, when);
      }));
    }
    return DeviceReadiness(
      type: EquipmentDeviceType.mount,
      label: props?.name ?? label,
      state: gaps.isEmpty ? ReadinessState.ready : ReadinessState.gaps,
      setupUri: setupUri,
      payload: DeviceFactsPayload(optics: optics, mountProps: props),
      facts: facts,
      gaps: gaps,
    );
  }

  static DeviceReadiness filterWheel(
      String? label, Uri? setupUri, FilterWheelSlots? slots) {
    final list = slots?.slots ?? const <FilterWheelSlot>[];
    final named = list.where((s) => s.name.trim().isNotEmpty).toList();
    if (named.isEmpty) {
      return DeviceReadiness(
        type: EquipmentDeviceType.filterWheel,
        label: label,
        state: ReadinessState.gaps,
        setupUri: setupUri,
        payload: DeviceFactsPayload(filterWheelSlots: slots),
        gaps: [
          DeviceGap(
              MissingFact.filterNames,
              FactNeed.required,
              (l) => slots == null
                  ? l.wizardGapNoSlots
                  : l.wizardGapNoNames),
        ],
      );
    }
    final anyOffset = named.any((s) => s.focusOffset != 0);
    return DeviceReadiness(
      type: EquipmentDeviceType.filterWheel,
      label: label,
      state: ReadinessState.ready,
      setupUri: setupUri,
      payload: DeviceFactsPayload(filterWheelSlots: slots),
      facts: [
        DeviceFact((l) => l.wizardReviewRowFilters,
            (_) => named.map((s) => s.name.trim()).join(' · ')),
        if (anyOffset)
          DeviceFact(
              (l) => l.focusOffsetsTitle, (l) => l.wizardFactOffsetsRead),
      ],
    );
  }

  static DeviceReadiness focuser(
      String? label, Uri? setupUri, FocuserProps? props) {
    final facts = <DeviceFact>[];
    final gaps = <DeviceGap>[];
    final um = props?.stepSizeUm;
    if (um != null) {
      facts.add(DeviceFact((l) => l.wizardReviewRowStepSize,
          (l) => l.wizardFactStepMicrons(l.decimalSign(_num(um)))));
    } else {
      // Most focusers (e.g. the ZWO EAF) don't report it — workable, autofocus
      // operates in steps; the µm figure only refines seeding.
      gaps.add(DeviceGap(MissingFact.stepSize, FactNeed.informational,
          (l) => l.wizardGapFocuserStep));
    }
    facts.add(DeviceFact(
        (l) => l.wizardFactTempComp,
        (l) => (props?.canTempComp ?? false)
            ? l.wizardFactAvailable
            : l.wizardFactNotAvailable));
    return DeviceReadiness(
      type: EquipmentDeviceType.focuser,
      label: label,
      state: ReadinessState.ready,
      setupUri: setupUri,
      payload: DeviceFactsPayload(focuserProps: props),
      facts: facts,
      gaps: gaps,
    );
  }

  static DeviceReadiness rotator(
      String? label, Uri? setupUri, RotatorProps? props) {
    final facts = <DeviceFact>[];
    final gaps = <DeviceGap>[];
    final step = props?.stepDeg;
    if (step != null) {
      facts.add(DeviceFact((l) => l.wizardReviewRowStepSize,
          (l) => '${l.decimalSign(_num(step))}°'));
    } else {
      gaps.add(DeviceGap(MissingFact.stepSize, FactNeed.informational,
          (l) => l.wizardGapRotatorStep));
    }
    if (props?.canReverse ?? false) {
      facts.add(DeviceFact(
          (l) => l.deviceReverse,
          (l) => (props?.reverse ?? false)
              ? l.wizardFactOn
              : l.wizardFactOff));
    }
    return DeviceReadiness(
      type: EquipmentDeviceType.rotator,
      label: label,
      state: ReadinessState.ready,
      setupUri: setupUri,
      payload: DeviceFactsPayload(rotatorProps: props),
      facts: facts,
      gaps: gaps,
    );
  }
}
