import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/equipment_device_status.dart';
import '../models/frame_histogram.dart';
import '../models/guider_status.dart';
import '../models/sequence/sequence_summary.dart';
import '../models/stats/guiding_rms.dart';
import '../models/ws_event_types.dart';
import '../services/storage_space_api.dart';
import '../util/sky_tonight.dart';
import '../widgets/imaging/histogram_strip.dart' show frameHistogramProvider;
import 'alarm/local_emergency_stop_state.dart' show emergencyStopInFlightProvider;
import 'equipment/camera_state.dart';
import 'equipment/focuser_state.dart';
import 'equipment/mount_state.dart';
import 'equipment/safety_monitor_state.dart';
import 'equipment/weather_state.dart';
import 'focus/autofocus_live_state.dart';
import 'equipment/live_reading.dart';
import 'guider/guide_step_state.dart';
import 'guider/guider_state.dart';
import 'imaging/exposure_activity_state.dart';
import 'sequencer/sequence_list_state.dart';
import 'settings/safety_policies_state.dart';
import 'settings/site_settings_state.dart';
import 'software_state.dart' show RigAway, rigAwayProvider;
import 'simple_calibration_state.dart' show simpleCalibrationProvider;
import 'simple_messages_state.dart';
import 'simple_plan_frame_state.dart';
import 'simple_run_state.dart';
import 'simple_start_state.dart';
import 'sky_atlas/tonight_sky_state.dart' show clockProvider, skyClockProvider;
import 'stats/guiding_rms_state.dart';
import 'ws/ws_providers.dart';

// Monitor (#1724): the full-screen, read-only view of the Session, in both looks.
// Every rule of the screen lives here; the screen renders [MonitorSnapshot]
// and holds no logic, timers or fetches of its own (ADR 0013).

/// How a tile or the top line is marked. A healthy tile has no dot, so any
/// dot means something changed (DESIGN.md: Monitor's exceptions).
enum MonitorStatus {
  /// All well: no dot, a grey word.
  normal,

  /// Its device works normally: no dot, the word in green.
  working,

  /// On its way between two states: a blue ring.
  changing,
  warning,
  fault,

  /// Off, parked or stale: a grey dot.
  off,
}

/// The top line's condition, the first that applies in this order (#1724).
enum MonitorVerdictKind {
  // An Emergency Stop sent from this app is on its way (#1911).
  stopping,
  linkLost,
  // The link is gone because someone shut the rig down or restarted it.
  rigShutsDown,
  rigRestarts,
  // The link is gone because the SBC gets new software.
  rigUpdates,
  // Emergency Stop's outcome, or an error: Monitor draws no pills (#1724
  // re-audit), so the top line says it.
  message,
  deviceDropped,
  // #1871 — the guider is there and its camera is not; [MonitorVerdict.text]
  // is the daemon's token for why.
  guideCameraGone,
  unsafe,
  question,
  // A device does not answer, so its tile holds the last known reading and
  // nothing here can say that all is well (#2502).
  deviceSilent,
  // The first read of the safety monitor or the weather station is not in.
  deviceReading,
  starLost,
  lowDisk,
  cooler,
  flipping,
  waitingForFlip,
  paused,
  waitingForYou,
  // The rig waits for a device that does not answer yet after its boot (#1901).
  waitingForDevice,
  waitingForDark,
  // The run ended with a failed step or on an error: its reason, until the
  // next run (the end-of-run pill fades; an app opened later had none).
  runHadErrors,
  // It gave up before its first step: the rig was not free (#1185).
  runNeverBegan,
  noPlan,
  allGood,
}

/// The gear a top line can name, as [EquipmentDeviceType] names it.
enum MonitorDevice { mount, camera, guider, focuser, safetyMonitor, weather }

class MonitorVerdict {
  const MonitorVerdict(
    this.kind,
    this.status, {
    this.device,
    this.hasTile = true,
    this.breach,
    this.question,
    this.message,
    this.freeBytes,
    this.coolerTargetC,
    this.coolerSensorC,
    this.at,
    this.target,
    this.text,
    this.turn,
  });

  final MonitorVerdictKind kind;
  final MonitorStatus status;
  final MonitorDevice? device;

  /// Whether a tile shows the [device]'s last known reading.
  final bool hasTile;

  /// The weather reading past its limit, when weather made it Unsafe.
  final ({WeatherBreach kind, double value, double limit})? breach;
  final SimpleMessage? question;

  /// A sticky message (Emergency Stop's outcome) or an error, newest first.
  final SimpleMessage? message;
  final int? freeBytes;
  final double? coolerTargetC;
  final double? coolerSensorC;

  /// Link lost: since when; waiting for dark: when the plan starts.
  final DateTime? at;
  final String? target;

  /// The daemon's own words (a pause's reason, the flip's current step).
  final String? text;

  /// [MonitorVerdictKind.waitingForYou]: the camera has to be turned (#2344).
  final CameraTurnInfo? turn;
}

/// The Now tile: what the rig is doing and the frame in hand.
class MonitorNow {
  const MonitorNow({
    required this.status,
    required this.word,
    this.target,
    this.filter,
    this.subSeconds,
    this.frameEndsAt,
    this.frameSeconds,
    this.countdownTo,
    this.instruction,
    this.frame,
    this.frames,
    this.targetSecondsLeft,
    this.filters = const [],
  });

  final MonitorStatus status;
  final MonitorNowWord word;
  final String? target;
  final String? filter;
  final double? subSeconds;

  /// The frame in hand ends then; null when no frame is exposing.
  final DateTime? frameEndsAt;
  final double? frameSeconds;

  /// A wait's end (dark, the plan's start, the meridian), counted down in
  /// place of a frame.
  final DateTime? countdownTo;

  /// The daemon's current step, for words that need it (slewing, the flip).
  final String? instruction;
  final int? frame;
  final int? frames;
  final double? targetSecondsLeft;

  /// Frames done per filter on this Target, in plan order.
  final List<({String filter, int done, int total, bool inHand})> filters;
}

enum MonitorNowWord {
  exposing,
  working,
  flipping,
  waitingForFlip,
  paused,
  waitingForYou,
  waitingToStart,
  idle,
  lastKnown,
}

enum MonitorUpKind { nextFrame, meridianFlip, nextTarget, park }

/// One Up next row; [at] null reads "then".
class MonitorUpNext {
  const MonitorUpNext(this.kind, {this.at, this.name, this.frame});
  final MonitorUpKind kind;
  final DateTime? at;
  final String? name;
  final int? frame;
}

class MonitorTarget {
  const MonitorTarget({
    required this.name,
    this.longName,
    required this.status,
    required this.word,
    this.imagingTo,
    this.maxAltitudeDeg,
    this.transit,
    this.moonPct,
    this.curve = const [],
    this.spanStart,
    this.spanEnd,
  });

  final String name;
  final String? longName;
  final MonitorStatus status;
  final MonitorTargetWord word;
  final DateTime? imagingTo;
  final double? maxAltitudeDeg;
  final DateTime? transit;
  final int? moonPct;

  /// Altitude over the night, evenly spaced from dark to dawn.
  final List<double> curve;
  final DateTime? spanStart;
  final DateTime? spanEnd;
}

enum MonitorTargetWord { tracking, queued, parked, lastKnown }

/// The meridian flip tile, from the run's flip field (#1597).
class MonitorFlip {
  const MonitorFlip({required this.state, this.at, this.step});

  /// `due_at`, `waiting_for_exposure`, `flipping`, `waiting_for_meridian` (the
  /// client's name for `flipping` while the pass-meridian wait runs), `auto_flip_off`,
  /// `none_tonight`; null with no active run.
  final String? state;
  final DateTime? at;

  /// While flipping: the run's current step.
  final String? step;
}

class MonitorSafety {
  const MonitorSafety({required this.status, required this.safe, this.since, this.lastKnown = false});
  final MonitorStatus status;

  /// The monitor does not answer: [safe] is no state of now.
  final bool lastKnown;

  /// Null when the monitor isn't connected.
  final bool? safe;
  final DateTime? since;
}

enum MonitorWeatherCell { cloud, skyQuality, air, dewMargin, humidity, rain, wind }

class MonitorWeather {
  const MonitorWeather({
    required this.status,
    required this.cells,
    this.windDeg,
    this.gustKmh,
    this.lastKnown = false,
  });
  final MonitorStatus status;

  /// The station does not answer: [cells] are no figures of now.
  final bool lastKnown;

  /// Only what the station reports, each with its limit when past it.
  final List<({MonitorWeatherCell cell, double value, double? overLimit})> cells;
  final double? windDeg;
  final double? gustKmh;
}

/// The "Camera and focuser" group of Conditions: only what the gear reports,
/// null (never zero) otherwise.
class MonitorRigTemps {
  const MonitorRigTemps({
    this.sensorC,
    this.sensorTargetC,
    this.coolerPowerPct,
    this.focuserC,
    this.autofocusAt,
    this.tempSinceAutofocus,
    this.lastKnown = false,
    this.cameraLastKnown = false,
  });

  /// The camera or the focuser does not answer.
  final bool lastKnown;

  /// The camera does not: for a figure that is the camera's alone.
  final bool cameraLastKnown;

  final double? sensorC;
  final double? sensorTargetC;
  final double? coolerPowerPct;
  final double? focuserC;

  /// The last autofocus (with a focuser in the rig) and the focuser's
  /// temperature change since it.
  final DateTime? autofocusAt;
  final double? tempSinceAutofocus;
}

/// Monitor's Conditions tile (#2014): the weather figures and the rig's
/// temperatures. Each group exists only when its gear is in the profile.
class MonitorConditions {
  const MonitorConditions({this.weather, this.rig});
  final MonitorWeather? weather;
  final MonitorRigTemps? rig;
}

class MonitorGuider {
  const MonitorGuider({
    required this.status,
    required this.word,
    this.rms,
    this.ra,
    this.dec,
    this.trace = const [],
    this.rmsPerFrame = const [],
    this.lastDither,
  });

  final MonitorStatus status;
  final MonitorGuiderWord word;
  final double? rms;
  final double? ra;
  final double? dec;

  /// RA and Dec error (″), oldest first.
  final List<({double ra, double dec})> trace;

  /// Total RMS (″) of the session's saved frames, oldest first, one per saved
  /// frame (`/stats/guiding`).
  final List<double> rmsPerFrame;
  final DateTime? lastDither;
}

enum MonitorGuiderWord { guiding, starLost, disconnected, cameraGone, idle, working, lastKnown }

/// One saved frame's quality, for the Last frame trends.
class MonitorFrame {
  const MonitorFrame({
    required this.id,
    this.hfr,
    this.stars,
    this.background,
    this.clippedShare,
    this.width,
    this.height,
  });

  final String id;
  final double? hfr;
  final int? stars;

  /// The frame's median, in ADU.
  final double? background;

  /// `clipped_stars / (stars + clipped_stars)` (#1723); null when not counted.
  final double? clippedShare;
  final int? width;
  final int? height;
}

class MonitorLastFrame {
  const MonitorLastFrame({this.frames = const []});

  /// This run's saved frames, oldest first, at most [kMonitorTrendFrames]:
  /// its first [kMonitorBaselineFrames] (the session start) and the latest.
  final List<MonitorFrame> frames;

  MonitorFrame? get last => frames.isEmpty ? null : frames.last;

  /// HFR up, stars down and sky background up against the session's start.
  MonitorDeviation? get hfrDeviation => monitorDeviation([for (final f in frames) ?f.hfr], higherIsWorse: true);
  MonitorDeviation? get starsDeviation =>
      monitorDeviation([for (final f in frames) ?f.stars?.toDouble()], higherIsWorse: false);
  MonitorDeviation? get backgroundDeviation =>
      monitorDeviation([for (final f in frames) ?f.background], higherIsWorse: true);
}

/// A reading against the session's own start: [start] is the median of its
/// first [kMonitorBaselineFrames] saved frames, [pct] the change of the median
/// of the last ones from it, [flagged] when it went the wrong way by
/// [kMonitorDeviationPct] or more.
class MonitorDeviation {
  const MonitorDeviation({required this.start, required this.pct, required this.flagged});
  final double start;
  final double pct;
  final bool flagged;
}

/// The saved frames the start and the current value are each the median of.
const kMonitorBaselineFrames = 3;

/// No flag before this many saved frames (the two medians must not overlap).
const kMonitorDeviationMinFrames = 6;

/// A change this big (percent) the wrong way is flagged.
const kMonitorDeviationPct = 15.0;

/// [values] oldest first, or null before [kMonitorDeviationMinFrames] values
/// or with a start of zero.
MonitorDeviation? monitorDeviation(List<double> values, {required bool higherIsWorse}) {
  if (values.length < kMonitorDeviationMinFrames) return null;
  double median(List<double> v) {
    final x = [...v]..sort();
    return x[x.length ~/ 2];
  }

  final start = median(values.sublist(0, kMonitorBaselineFrames));
  final now = median(values.sublist(values.length - kMonitorBaselineFrames));
  if (start == 0) return null;
  final pct = (now / start - 1) * 100;
  return MonitorDeviation(
    start: start,
    pct: pct,
    // A small allowance: 115 / 100 - 1 is 14.999999999999986 in doubles.
    flagged: (higherIsWorse ? pct : -pct) >= kMonitorDeviationPct - 1e-9,
  );
}

/// Tonight's timeline.
class MonitorNight {
  const MonitorNight({this.dark = NightDark.noSite, this.darkStart, this.darkEnd, this.blocks = const [], this.flipAt, this.parkAt, this.imagedSeconds = 0});
  final NightDark dark;
  final DateTime? darkStart;
  final DateTime? darkEnd;
  final List<({String name, DateTime start, DateTime end, double? progress})> blocks;
  final DateTime? flipAt;
  final DateTime? parkAt;
  final double imagedSeconds;
}

class MonitorSnapshot {
  const MonitorSnapshot({
    required this.asOf,
    required this.verdict,
    required this.now,
    this.frozenSince,
    this.upNext = const [],
    this.target,
    required this.flip,
    this.safety,
    this.conditions,
    this.guider,
    required this.lastFrame,
    required this.night,
  });

  /// When the numbers were read: countdowns count from here, so they stop
  /// while the link is lost.
  final DateTime asOf;

  /// The link to the rig was lost then: every number is the last known.
  final DateTime? frozenSince;
  final MonitorVerdict verdict;
  final MonitorNow now;
  final List<MonitorUpNext> upNext;

  final MonitorTarget? target;
  final MonitorFlip flip;

  /// Null when the profile has none: no tile.
  final MonitorSafety? safety;

  /// Null when neither the weather nor the camera and focuser report.
  final MonitorConditions? conditions;
  final MonitorGuider? guider;
  final MonitorLastFrame lastFrame;
  final MonitorNight night;

  bool get frozen => frozenSince != null;
}

/// Trends keep this many saved frames of the current run, its first ones
/// included.
const kMonitorTrendFrames = 200;

/// The cooler warns once the sensor has been this far from its target...
const kMonitorCoolerMarginC = 1.0;

/// ...for this long in a row.
const kMonitorCoolerHold = Duration(minutes: 5);

/// Monitor is on screen: the message pills over pushed pages stay off, as
/// its top line carries the most important message and its question.
class MonitorShowing extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool on) {
    // Set a microtask late: the scope may be gone (a closing test).
    if (ref.mounted) state = on;
  }
}

final monitorShowingProvider = NotifierProvider<MonitorShowing, bool>(MonitorShowing.new);

/// Monitor's clock: one tick a second while Monitor shows.
class MonitorClock extends Notifier<DateTime> {
  @override
  DateTime build() {
    final now = ref.watch(clockProvider);
    final timer = Timer.periodic(const Duration(seconds: 1), (_) => state = now());
    ref.onDispose(timer.cancel);
    return now();
  }
}

final monitorClockProvider = NotifierProvider.autoDispose<MonitorClock, DateTime>(MonitorClock.new);

/// When the link to the rig went down; null while it is up.
class MonitorLinkDown extends Notifier<DateTime?> {
  @override
  DateTime? build() =>
      ref.watch(serverLinkUpProvider) ? null : stateOrNull ?? ref.read(clockProvider)();
}

final monitorLinkDownProvider = NotifierProvider<MonitorLinkDown, DateTime?>(MonitorLinkDown.new);

/// The run Monitor shows: the picked sequence's, else the one at work on the
/// rig. In the full UI a run goes on while another sequence is open. Simple
/// Mode's own calibration run is no night and stays out.
final monitorRunProvider = Provider.autoDispose<SequenceRunStateInfo?>((ref) {
  final picked = ref.watch(sequenceRunStateProvider).value;
  if (picked?.state?.isActive ?? false) return picked;
  final calibration = ref.watch(simpleCalibrationProvider)?.sequenceId;
  final other = ref.watch(
    rigRunsProvider.select(
      (runs) => runs.entries
          .where(
            (r) =>
                r.value.isActive &&
                r.key != picked?.sequenceId &&
                r.key != calibration,
          )
          .firstOrNull
          ?.key,
    ),
  );
  return other == null ? picked : ref.watch(rigRunProvider(other)).value ?? picked;
});

/// The gear seen connected since the app opened: only these count as
/// dropped when they disconnect. [MonitorTrendsListener] keeps it alive.
class MonitorSeenConnected extends Notifier<Set<MonitorDevice>> {
  @override
  Set<MonitorDevice> build() {
    bool up(EquipmentDeviceStatus? d) => d?.connectionState == EquipmentConnectionState.connected;
    final now = {
      if (up(ref.watch(mountProvider).value)) MonitorDevice.mount,
      if (up(ref.watch(cameraStatusProvider).value)) MonitorDevice.camera,
      if (ref.watch(guiderStatusProvider).value?.isConnected ?? false) MonitorDevice.guider,
      if (up(ref.watch(focuserProvider).value)) MonitorDevice.focuser,
      if (up(ref.watch(safetyMonitorProvider).value)) MonitorDevice.safetyMonitor,
      if (up(ref.watch(weatherProvider).value)) MonitorDevice.weather,
    };
    final before = stateOrNull ?? const {};
    return before.containsAll(now) ? before : {...before, ...now};
  }
}

final monitorSeenConnectedProvider =
    NotifierProvider<MonitorSeenConnected, Set<MonitorDevice>>(MonitorSeenConnected.new);

/// Since when, during a run, the sensor has been more than
/// [kMonitorCoolerMarginC] from its target; null while it holds.
class MonitorCoolerOff extends Notifier<DateTime?> {
  @override
  DateTime? build() {
    final cam = ref.watch(cameraStatusProvider).value;
    final active = ref.watch(monitorRunProvider.select((s) => s?.state?.isActive ?? false));
    final ccd = cam?.ccdTemperature, target = cam?.coolerSetpointC;
    final off = active &&
        cam != null &&
        cam.coolerOn &&
        ccd != null &&
        target != null &&
        (ccd - target).abs() > kMonitorCoolerMarginC;
    return off ? stateOrNull ?? ref.read(clockProvider)() : null;
  }
}

final monitorCoolerOffProvider = NotifierProvider<MonitorCoolerOff, DateTime?>(MonitorCoolerOff.new);

/// The current run's saved frames and their quality, from when the app
/// opens (so a Monitor opened mid-run takes its session start from there):
/// one per `frame.complete`, filled in again on its `frame.analyzed`. A new
/// run starts over. [MonitorTrendsListener] keeps it alive in both looks.
class MonitorTrends extends Notifier<List<MonitorFrame>> {
  String? _runId;

  @override
  List<MonitorFrame> build() {
    // Only a run at work: the picked sequence's last one may show again when
    // another run ends.
    ref.listen(
        monitorRunProvider.select(
          (s) => (s?.state?.isActive ?? false) ? s!.runId : null,
        ), (_, run) {
      if (run != null && run.isNotEmpty && run != _runId) {
        _runId = run;
        state = const [];
      }
    });
    ref.listen(wsEventsProvider, (_, next) {
      final e = next.asData?.value;
      final id = switch (e?.type) {
        WsEventTypes.frameComplete => e!.payloadAs(FrameCompletePayload.fromJson)?.frameId,
        WsEventTypes.frameAnalyzed => e!.payloadAs(FrameAnalyzedPayload.fromJson)?.frameId,
        _ => null,
      };
      if (id == null || id.isEmpty) return;
      // Only a run's frames: a shot or Live View is not the night's trend.
      final active = ref.read(monitorRunProvider)?.state?.isActive ?? false;
      if (active) unawaited(_read(id));
    });
    return const [];
  }

  Future<void> _read(String id) async {
    try {
      final sub = ref.listen(frameHistogramProvider(id).future, (_, _) {});
      final FrameHistogram h;
      try {
        h = await sub.read();
      } finally {
        sub.close();
      }
      final stars = h.stars, clipped = h.clippedStars;
      // The guiding series gains this frame's point (reused client, ADR 0013).
      // A read that fails keeps the series it has.
      if (ref.mounted) {
        unawaited(
          ref
              .read(guidingRmsProvider.notifier)
              .refresh()
              .catchError((Object _) {}),
        );
      }
      add(MonitorFrame(
        id: id,
        hfr: h.hfr,
        stars: stars,
        background: h.median,
        clippedShare: monitorClippedShare(stars, clipped),
        width: h.width,
        height: h.height,
      ));
    } catch (_) {
      // A frame that can't be read leaves no point; the next one will.
    }
  }

  /// One frame, replacing an earlier read of the same frame.
  void add(MonitorFrame f) {
    final i = state.indexWhere((x) => x.id == f.id);
    final next = [...state];
    i >= 0 ? next[i] = f : next.add(f);
    // The first frames stay: they are the start the flags compare with.
    state = next.length > kMonitorTrendFrames
        ? [
            ...next.take(kMonitorBaselineFrames),
            ...next.skip(
              next.length - kMonitorTrendFrames + kMonitorBaselineFrames,
            ),
          ]
        : next;
  }
}

final monitorTrendsProvider = NotifierProvider<MonitorTrends, List<MonitorFrame>>(MonitorTrends.new);

/// The share of a frame's stars that clipped (#1723): null when the daemon
/// didn't count them, 0 with no stars at all.
double? monitorClippedShare(int? stars, int? clipped) {
  if (clipped == null) return null;
  final all = (stars ?? 0) + clipped;
  return all == 0 ? 0 : clipped / all;
}

/// The snapshot Monitor renders. While the link is lost it keeps the last
/// live one, frozen, with the age on the top line.
class MonitorState extends Notifier<MonitorSnapshot> {
  Object? _darkKey;
  (NightDark, DateTime?, DateTime?)? _dark;
  Object? _curveKey;
  ({List<double> curve, double? max, DateTime? transit})? _curve;

  @override
  MonitorSnapshot build() {
    final now = ref.watch(monitorClockProvider);
    final down = ref.watch(monitorLinkDownProvider);
    // Opened while the link is down: the last values the client holds.
    final last = down == null ? null : stateOrNull ?? _live(now, down);
    if (down != null && last != null) {
      final since = last.frozenSince ?? down;
      // Messages are this device's own: a failed Stop still shows with the link
      // lost (re-audit 3).
      final failed = ref.watch(simpleMessagesProvider).where(monitorFailedSticky).firstOrNull;
      return MonitorSnapshot(
        asOf: last.asOf,
        frozenSince: since,
        verdict: ref.watch(emergencyStopInFlightProvider)
            ? _stopping
            : failed != null
            ? monitorMessageVerdict(failed)
            : switch (ref.watch(rigAwayProvider)) {
                null => MonitorVerdict(MonitorVerdictKind.linkLost, MonitorStatus.fault, at: since),
                // Not known yet whether anything is wrong.
                RigAway.asks => last.verdict,
                final away => MonitorVerdict(
                    switch (away) {
                      RigAway.restarts => MonitorVerdictKind.rigRestarts,
                      RigAway.updates => MonitorVerdictKind.rigUpdates,
                      _ => MonitorVerdictKind.rigShutsDown,
                    },
                    MonitorStatus.changing,
                  ),
              },
        now: last.now,
        upNext: last.upNext,
        target: last.target,
        flip: last.flip,
        safety: last.safety,
        conditions: last.conditions,
        guider: last.guider,
        lastFrame: last.lastFrame,
        night: last.night,
      );
    }
    return _live(now, down);
  }

  MonitorSnapshot _live(DateTime now, DateTime? down) {
    ref.watch(guiderPollProvider);
    final info = ref.watch(monitorRunProvider);
    final run = ref.watch(simpleRunProvider);
    // The tiles keep an old reading's figures; what is so now comes from
    // [LiveReading.current] alone.
    final camRead = ref.watchReading(cameraStatusProvider);
    final mountRead = ref.watchReading(mountProvider);
    final focuserRead = ref.watchReading(focuserProvider);
    final guiderRead = ref.watchReading(guiderStatusProvider);
    final safetyRead = ref.watchReading(safetyMonitorProvider);
    final weatherRead = ref.watchReading(weatherProvider);
    final cam = camRead.last;
    final mount = mountRead.last;
    final focuser = focuserRead.last;
    final guider = guiderRead.last;
    final safetyMon = safetyRead.last;
    final weatherSt = weatherRead.last;
    // Null until the rig's copy is in: no limits, no breaches (ADR 0015).
    final policies = ref.watch(safetyPoliciesProvider).value;
    final messages = ref.watch(simpleMessagesProvider);
    final storage = ref.watch(storageSpaceProvider).value;
    final coolerOff = ref.watch(monitorCoolerOffProvider);
    final trends = ref.watch(monitorTrendsProvider);
    // Null until the rig's copy (or the offline cache's) is in: no dark, no curve.
    final site = ref.watch(siteSettingsProvider).value;
    final guidingRms = ref.watch(guidingRmsProvider).value;
    ref.watch(skyClockProvider);

    final active = info?.state?.isActive ?? false;
    final paused = info?.state == SequenceRunState.paused;
    final awaitingUser = info?.state == SequenceRunState.pausedAwaitingUser;
    final waitLeft = active ? info?.meridianWaitLeft : null;
    // The daemon says `flipping` for the whole flip trigger, the pass-meridian wait included; while that wait runs the mount stands still.
    final flipping = active && info?.meridianFlip?.state == 'flipping' && waitLeft == null;
    final startAt = run.started && !active ? simpleStartAhead(run.sequenceId, run.startAt, info, now) : null;
    final ours = run.sequenceId != null && info?.sequenceId == run.sequenceId;
    final targets = ours || (!run.started && !active) ? run.targets : const <SimpleTarget>[];
    final captured = info?.framesCaptured ?? 0;
    final at = simpleProgress(
      targets,
      captured,
      block: ours ? info?.currentBlockName : null,
      done: ours ? ref.watch(simplePlanFramesProvider).value : null,
    );
    final progress = at.rows;
    final cur = targets.isEmpty ? -1 : at.current;
    final target = cur < 0 ? null : targets[cur];
    final done = cur < 0 ? const <int>[] : progress[cur];
    double leftOn(int i) => [
          for (var r = 0; r < targets[i].steps.length; r++)
            (targets[i].steps[r].frameCount - progress[i][r]) * targets[i].steps[r].exposureSeconds,
        ].fold(0.0, (a, b) => a + b);
    double doneOn(int i) => [
          for (var r = 0; r < targets[i].steps.length; r++) progress[i][r] * targets[i].steps[r].exposureSeconds,
        ].fold(0.0, (a, b) => a + b);

    // The frame in hand and when it ends (#1755, #1911).
    // Only the plan's own frame counts: the camera also takes pictures to centre
    // on, to focus with and to check.
    final shot = ref.watch(exposureActivityProvider.select((s) => s?.kind));
    final text = info?.currentInstructionDescription;
    final imaging = active &&
        !paused &&
        !awaitingUser &&
        simpleTakesFrame(text, shot);
    final inHand = target == null ? null : simpleFrameInHand(target, done, text);
    final step = inHand?.step ?? -1;
    final sub = inHand?.seconds;
    final end = imaging && sub != null && simpleTakesFrame(text, shot, light: true) ? ref.watch(lightFrameEndProvider(sub)) : null;
    final frameEndsAt = end != null && end.isAfter(now) ? end : null;
    final exposing = imaging && (frameEndsAt != null || camRead.current?.runtimeState == 'exposing');

    // Gear: a tile for what the profile has (the daemon reports a device
    // only when its slot is filled), red when it has dropped.
    // Dropped: in error, or disconnected after it was connected this
    // session. Not yet connected tonight is off, not a fault.
    final seen = ref.watch(monitorSeenConnectedProvider);
    bool dropped(MonitorDevice which, EquipmentDeviceStatus? d) =>
        d != null &&
        (d.connectionState == EquipmentConnectionState.error ||
            (d.connectionState == EquipmentConnectionState.disconnected && seen.contains(which)));
    final guiderNow = guiderRead.current;
    final guiderDropped = guiderNow != null &&
        (guiderNow.connectionState == GuiderConnectionState.error ||
            (guiderNow.connectionState == GuiderConnectionState.disconnected && seen.contains(MonitorDevice.guider)));
    final droppedDevice = dropped(MonitorDevice.mount, mountRead.current)
        ? MonitorDevice.mount
        : dropped(MonitorDevice.camera, camRead.current)
        ? MonitorDevice.camera
        : guiderDropped
        ? MonitorDevice.guider
        : dropped(MonitorDevice.focuser, focuserRead.current)
        ? MonitorDevice.focuser
        : dropped(MonitorDevice.safetyMonitor, safetyRead.current)
        ? MonitorDevice.safetyMonitor
        : dropped(MonitorDevice.weather, weatherRead.current)
        ? MonitorDevice.weather
        : null;
    // What says whether the rig is safe leads; the rest waits behind the
    // warnings that are known to be true.
    final safetyReads = [(MonitorDevice.safetyMonitor, safetyRead), (MonitorDevice.weather, weatherRead)];
    final silentSafety = safetyReads.where((r) => r.$2.silent).firstOrNull;
    final unreadSafety = safetyReads.where((r) => r.$2.reading).firstOrNull;
    final silentDevice = [
      (MonitorDevice.mount, mountRead),
      (MonitorDevice.camera, camRead),
      (MonitorDevice.guider, guiderRead),
      (MonitorDevice.focuser, focuserRead),
    ].where((r) => r.$2.silent).firstOrNull;
    MonitorVerdict silent((MonitorDevice, LiveReading<Object>) r) =>
        MonitorVerdict(MonitorVerdictKind.deviceSilent, MonitorStatus.warning, device: r.$1, hasTile: r.$2.last != null);
    final waitingDevice = [
      if (mount?.isWaiting ?? false) MonitorDevice.mount,
      if (cam?.isWaiting ?? false) MonitorDevice.camera,
      if (guider?.connectionState == GuiderConnectionState.waiting) MonitorDevice.guider,
      if (focuser?.isWaiting ?? false) MonitorDevice.focuser,
      if (safetyMon?.isWaiting ?? false) MonitorDevice.safetyMonitor,
      if (weatherSt?.isWaiting ?? false) MonitorDevice.weather,
    ].firstOrNull;

    final weatherNow = weatherRead.current;
    final breaches = weatherNow != null && weatherNow.isConnected && policies != null && policies.weatherTriggersEnabled
        ? weatherBreaches(weatherNow, policies)
        : const <({WeatherBreach kind, double value, double limit})>[];
    final safetyNow = safetyRead.current;
    final unsafeMonitor = safetyNow != null && safetyNow.isConnected && !safetyNow.safe;
    final question = messages.where((m) => m.kind == SimpleMessageKind.question).firstOrNull;
    // Newest first: the list is kept that way.
    // A failure that waits to be read (a stop that failed or never reached
    // the rig) leads; a stop that went through, or a passing error, waits
    // behind a dropped device and Unsafe: a summary left up all night must not
    // hide them (re-audit 3, 4).
    final failed = messages.where(monitorFailedSticky).firstOrNull;
    final error = messages
        .where((m) => !m.fromRig && !monitorFailedSticky(m) && (m.sticky || m.kind == SimpleMessageKind.error))
        .firstOrNull;
    // The rig's notices stay until they are read, so anything wrong now, and a
    // plan that waits for the person, goes first.
    final notice = messages.where((m) => m.fromRig).firstOrNull;
    final starLost = guiderNow != null && guiderNow.isConnected && guiderNow.runtimeState == GuiderRuntimeState.starLost;

    // Low disk: the Queue's frames left need more than the drive has free,
    // at two bytes a pixel of the last frame's size.
    final lastDims = trends.lastWhere((f) => f.width != null && f.height != null, orElse: () => const MonitorFrame(id: ''));
    final framesLeft = [
      for (var i = 0; i < targets.length; i++)
        for (var r = 0; r < targets[i].steps.length; r++) targets[i].steps[r].frameCount - progress[i][r],
    ].fold(0, (a, b) => a + b);
    final free = storage?.freeBytes;
    final lowDisk = free != null &&
        lastDims.width != null &&
        free < framesLeft * lastDims.width! * lastDims.height! * 2;
    final cooler = camRead.old == null && coolerOff != null && now.difference(coolerOff) >= kMonitorCoolerHold;

    final verdict = ref.watch(emergencyStopInFlightProvider)
        ? _stopping
        : failed != null
        ? monitorMessageVerdict(failed)
        : droppedDevice != null
        ? MonitorVerdict(MonitorVerdictKind.deviceDropped, MonitorStatus.fault, device: droppedDevice)
        : guiderNow?.cameraGone ?? false
        ? MonitorVerdict(MonitorVerdictKind.guideCameraGone, MonitorStatus.fault, text: guiderNow!.guideCameraLost)
        : unsafeMonitor || breaches.isNotEmpty
        ? MonitorVerdict(MonitorVerdictKind.unsafe, MonitorStatus.warning, breach: breaches.firstOrNull)
        : error != null
        ? monitorMessageVerdict(error)
        : question != null
        ? MonitorVerdict(MonitorVerdictKind.question, MonitorStatus.warning, question: question)
        : silentSafety != null
        ? silent(silentSafety)
        : starLost
        ? const MonitorVerdict(MonitorVerdictKind.starLost, MonitorStatus.warning)
        : lowDisk
        ? MonitorVerdict(MonitorVerdictKind.lowDisk, MonitorStatus.warning, freeBytes: free)
        : cooler
        ? MonitorVerdict(MonitorVerdictKind.cooler, MonitorStatus.warning,
            coolerTargetC: cam?.coolerSetpointC, coolerSensorC: cam?.ccdTemperature)
        : silentDevice != null
        ? silent(silentDevice)
        : flipping
        ? MonitorVerdict(MonitorVerdictKind.flipping, MonitorStatus.normal, text: info?.currentInstructionDescription)
        : waitLeft != null
        ? MonitorVerdict(MonitorVerdictKind.waitingForFlip, MonitorStatus.changing,
            at: now.add(Duration(seconds: waitLeft)))
        : paused
        ? MonitorVerdict(MonitorVerdictKind.paused, MonitorStatus.changing, text: info?.reasonText)
        : awaitingUser
        ? MonitorVerdict(MonitorVerdictKind.waitingForYou, MonitorStatus.warning,
            text: info?.reasonText, turn: info?.cameraTurn)
        : notice != null
        ? monitorMessageVerdict(notice)
        // 2026-12-03 — the run ended with a failed step or on an error: its
        // reason stays on the top line until the next run, not "no plan".
        : startAt == null && simpleRunEndedWithErrors(info)
        ? MonitorVerdict(simpleRunNeverBegan(info) ? MonitorVerdictKind.runNeverBegan : MonitorVerdictKind.runHadErrors,
            MonitorStatus.fault, text: info!.reasonText)
        // #1901 — it can last all night (a device that stays off), so it hides
        // neither what went wrong nor a plan that runs.
        : waitingDevice != null && !active
        ? MonitorVerdict(MonitorVerdictKind.waitingForDevice, MonitorStatus.changing, device: waitingDevice)
        : startAt != null
        ? MonitorVerdict(MonitorVerdictKind.waitingForDark, MonitorStatus.changing, at: startAt)
        : unreadSafety != null
        ? MonitorVerdict(MonitorVerdictKind.deviceReading, MonitorStatus.changing, device: unreadSafety.$1)
        : !active
        ? const MonitorVerdict(MonitorVerdictKind.noPlan, MonitorStatus.normal)
        : MonitorVerdict(MonitorVerdictKind.allGood, MonitorStatus.normal,
            target: target?.tag ?? target?.name ?? info?.currentTargetName);

    // Now.
    final filters = target == null
        ? const <({String filter, int done, int total, bool inHand})>[]
        : [
            for (var r = 0; r < target.steps.length; r++)
              (filter: target.steps[r].filterName, done: done[r], total: target.steps[r].frameCount, inHand: active && r == step),
          ];
    final (word, nowStatus) = flipping
        ? (MonitorNowWord.flipping, MonitorStatus.working)
        : waitLeft != null
        ? (MonitorNowWord.waitingForFlip, MonitorStatus.changing)
        : paused
        ? (MonitorNowWord.paused, MonitorStatus.changing)
        : awaitingUser
        ? (MonitorNowWord.waitingForYou, MonitorStatus.warning)
        : exposing
        ? (MonitorNowWord.exposing, MonitorStatus.working)
        : active
        ? (MonitorNowWord.working, MonitorStatus.working)
        : startAt != null
        ? (MonitorNowWord.waitingToStart, MonitorStatus.changing)
        : (MonitorNowWord.idle, MonitorStatus.off);
    final nowTile = MonitorNow(
      status: nowStatus,
      word: word,
      target: target?.tag ?? target?.name ?? info?.currentTargetName,
      filter: step < 0 ? null : _name(target!.steps[step].filterName),
      subSeconds: sub,
      frameEndsAt: frameEndsAt,
      frameSeconds: frameEndsAt == null ? null : sub,
      countdownTo: waitLeft != null ? now.add(Duration(seconds: waitLeft)) : startAt,
      // The top line has the camera's turn in the app's own words.
      instruction: info?.cameraTurn == null ? info?.currentInstructionDescription : null,
      frame: target == null ? null : active ? inHand?.frame : done.fold<int>(0, (a, b) => a + b),
      frames: target == null ? null : simplePlanTotal(target.steps),
      targetSecondsLeft: cur < 0 ? null : leftOn(cur),
      filters: filters,
    );

    // Up next, and the times the timeline shares.
    final flipInfo = active ? info?.meridianFlip : null;
    final flipAt = flipInfo?.state == 'due_at' ? flipInfo?.expectedUtc?.toLocal() : null;
    final runLeft = info?.estimatedRemainingSeconds;
    final parkAt = active && ours && run.parks && runLeft != null ? now.add(Duration(seconds: runLeft.round())) : null;
    final upNext = <MonitorUpNext>[];
    if (active && target != null) {
      final nextFrame = done.fold<int>(0, (a, b) => a + b) + 2;
      if (nextFrame <= simplePlanTotal(target.steps)) {
        final nextStep = simpleCurrentStep(target, [
          for (var r = 0; r < done.length; r++) r == step ? done[r] + 1 : done[r],
        ]);
        if (nextStep >= 0) {
          upNext.add(MonitorUpNext(MonitorUpKind.nextFrame,
              at: frameEndsAt, frame: nextFrame, name: _name(target.steps[nextStep].filterName)));
        }
      }
      if (flipAt != null) upNext.add(MonitorUpNext(MonitorUpKind.meridianFlip, at: flipAt));
      if (cur + 1 < targets.length) {
        final next = targets[cur + 1];
        upNext.add(MonitorUpNext(MonitorUpKind.nextTarget,
            name: next.tag ?? next.name, at: now.add(Duration(seconds: leftOn(cur).round()))));
      }
      if (ours && run.parks) upNext.add(MonitorUpNext(MonitorUpKind.park, at: parkAt));
      // Known times in order; a "then" row stays right after the row before it.
      final timed = upNext.where((u) => u.at != null).toList()..sort((a, b) => a.at!.compareTo(b.at!));
      for (var i = 0; i < upNext.length; i++) {
        if (upNext[i].at == null) timed.insert(i == 0 ? 0 : timed.indexOf(upNext[i - 1]) + 1, upNext[i]);
      }
      upNext
        ..clear()
        ..addAll(timed);
    }

    // Tonight's dark, for the timeline and the altitude curve.
    // Worked out once a minute, not on every 1 s tick (a minute-by-minute
    // sun scan).
    final darkKey = (site, now.millisecondsSinceEpoch ~/ 60000);
    if (darkKey != _darkKey) {
      _darkKey = darkKey;
      final dark = darkOfNight(site, now);
      // Else it is the dark of another night.
      final span = dark == NightDark.never ? null : darkSpan(site, now);
      _dark = (dark, span?.start?.toLocal(), span?.end?.toLocal());
    }
    final (dark, darkStart, darkEnd) = _dark!;

    // Target.
    MonitorTarget? targetTile;
    if (target != null) {
      // The curve changes only with the Target or the night.
      final curveKey = (target.raDeg, target.decDeg, site?.latitudeDeg, site?.longitudeDeg, darkStart, darkEnd);
      if (curveKey != _curveKey) {
        _curveKey = curveKey;
        final track = site == null || darkStart == null || darkEnd == null
            ? null
            : targetTrack(
                site, target.raDeg, target.decDeg,
                from: darkStart, to: darkEnd, intervals: 48,
              );
        _curve = (
          curve: track?.samples.map((sample) => sample.altitudeDeg).toList() ?? [],
          max: track?.peak?.altitudeDeg,
          transit: track?.peak?.utc.toLocal(),
        );
      }
      final (:curve, max: maxAlt, :transit) = _curve!;
      final spent = doneOn(cur);
      targetTile = MonitorTarget(
        name: target.tag ?? target.name,
        longName: target.tag == null || _sameName(target.tag!, target.name) ? null : target.name,
        status: mountRead.lastKnown || (mount?.parked ?? false)
            ? MonitorStatus.off
            : active && (mount?.tracking ?? false)
            ? MonitorStatus.working
            : MonitorStatus.normal,
        word: mountRead.lastKnown
            ? MonitorTargetWord.lastKnown
            : mount?.parked ?? false
            ? MonitorTargetWord.parked
            : active && (mount?.tracking ?? false)
            ? MonitorTargetWord.tracking
            : MonitorTargetWord.queued,
        imagingTo: active ? now.add(Duration(seconds: leftOn(cur).round())) : null,
        maxAltitudeDeg: maxAlt,
        transit: transit,
        moonPct: (moonPhase(now.toUtc()).illuminatedFraction * 100).round(),
        curve: curve,
        spanStart: active ? now.subtract(Duration(seconds: spent.round())) : null,
        spanEnd: active ? now.add(Duration(seconds: leftOn(cur).round())) : null,
      );
    }

    // Safety, weather and the guider: a tile only for gear in the profile.
    final safety = safetyMon == null
        ? null
        : MonitorSafety(
            lastKnown: safetyRead.lastKnown,
            status: safetyRead.lastKnown
                ? MonitorStatus.off
                : !safetyMon.isConnected
                ? (dropped(MonitorDevice.safetyMonitor, safetyMon) ? MonitorStatus.fault : MonitorStatus.off)
                : safetyMon.safe
                ? MonitorStatus.normal
                : MonitorStatus.warning,
            safe: safetyMon.isConnected ? safetyMon.safe : null,
            since: safetyMon.lastTransitionAt?.toLocal(),
          );
    MonitorWeather? weather;
    if (weatherSt != null) {
      double? over(WeatherBreach k) => breaches.where((b) => b.kind == k).firstOrNull?.limit;
      final w = weatherSt;
      final t = w.temperatureC, dew = w.dewPointC;
      final windKmh = w.windSpeedMs == null ? null : w.windSpeedMs! * 3.6;
      bool ok(double? v) => v != null && v.isFinite;
      weather = MonitorWeather(
        status: weatherRead.lastKnown
            ? MonitorStatus.off
            : !w.isConnected
            ? (dropped(MonitorDevice.weather, w) ? MonitorStatus.fault : MonitorStatus.off)
            : breaches.isNotEmpty
            ? MonitorStatus.warning
            : MonitorStatus.normal,
        cells: [
          if (ok(w.cloudCoverPct)) (cell: MonitorWeatherCell.cloud, value: w.cloudCoverPct!, overLimit: null),
          if (ok(w.skyQualityMagArcsec2))
            (cell: MonitorWeatherCell.skyQuality, value: w.skyQualityMagArcsec2!, overLimit: null),
          if (ok(t)) (cell: MonitorWeatherCell.air, value: t!, overLimit: null),
          if (ok(t) && ok(dew))
            (cell: MonitorWeatherCell.dewMargin, value: t! - dew!, overLimit: over(WeatherBreach.dewMargin)),
          if (ok(w.humidityPct))
            (cell: MonitorWeatherCell.humidity, value: w.humidityPct!, overLimit: over(WeatherBreach.humidity)),
          if (ok(w.rainRate)) (cell: MonitorWeatherCell.rain, value: w.rainRate!, overLimit: null),
          if (ok(windKmh)) (cell: MonitorWeatherCell.wind, value: windKmh!, overLimit: over(WeatherBreach.wind)),
        ],
        lastKnown: weatherRead.lastKnown,
        windDeg: w.windDirectionDeg,
        gustKmh: w.windGustMs == null ? null : w.windGustMs! * 3.6,
      );
    }
    MonitorGuider? guiderTile;
    if (guider != null) {
      final steps = ref.watch(guideStepsProvider);
      final markers = ref.watch(guideMarkersProvider);
      final (gWord, gStatus) = guiderRead.lastKnown
          ? (MonitorGuiderWord.lastKnown, MonitorStatus.off)
          : guiderDropped
          ? (MonitorGuiderWord.disconnected, MonitorStatus.fault)
          : !guider.isConnected
          ? (MonitorGuiderWord.disconnected, MonitorStatus.off)
          : guider.cameraGone
          ? (MonitorGuiderWord.cameraGone, MonitorStatus.fault)
          : starLost
          ? (MonitorGuiderWord.starLost, MonitorStatus.warning)
          : guider.isCorrecting
          ? (MonitorGuiderWord.guiding, MonitorStatus.working)
          : guider.isBusy
          ? (MonitorGuiderWord.working, MonitorStatus.changing)
          : (MonitorGuiderWord.idle, MonitorStatus.normal);
      // The phase can still say guiding for a moment after the camera went.
      final corrects = guider.isCorrecting && !guider.cameraGone;
      guiderTile = MonitorGuider(
        status: gStatus,
        word: gWord,
        rms: corrects ? guider.rmsTotalArcsec : null,
        ra: corrects ? guider.rmsRaArcsec : null,
        dec: corrects ? guider.rmsDecArcsec : null,
        trace: [
          for (final s in steps.length > 100 ? steps.sublist(steps.length - 100) : steps)
            if (s.raArcsec != null && s.decArcsec != null) (ra: s.raArcsec!, dec: s.decArcsec!),
        ],
        rmsPerFrame: _rmsPerFrame(guidingRms, trends.length, info?.startedUtc),
        lastDither: markers.where((m) => m.kind == GuideMarkerKind.dithered).lastOrNull?.at.toLocal(),
      );
    }

    // Last frame, and the camera and focuser group of Conditions.
    final af = ref.watch(autofocusLiveProvider).run;
    final afTemp = af.focuserTemperatureC, liveTemp = focuser?.temperature;
    final lastFrame = MonitorLastFrame(frames: trends);
    final rig = MonitorRigTemps(
      sensorC: cam?.ccdTemperature,
      sensorTargetC: cam?.coolerOn ?? false ? cam?.coolerSetpointC : null,
      coolerPowerPct: cam?.coolerPowerPct,
      focuserC: liveTemp,
      autofocusAt: focuser == null ? null : af.completedUtc?.toLocal(),
      tempSinceAutofocus: focuser == null || afTemp == null || liveTemp == null
          ? null
          : liveTemp - afTemp,
      lastKnown: camRead.lastKnown || focuserRead.lastKnown,
      cameraLastKnown: camRead.lastKnown,
    );
    final hasRig =
        rig.sensorC != null ||
        rig.coolerPowerPct != null ||
        rig.focuserC != null ||
        rig.autofocusAt != null;
    final conditions = weather == null && !hasRig
        ? null
        : MonitorConditions(weather: weather, rig: hasRig ? rig : null);

    // Tonight.
    final blocks = <({String name, DateTime start, DateTime end, double? progress})>[];
    if (targets.isNotEmpty) {
      // Finished targets end where their time ran out; the rest follow on.
      var t = now.subtract(Duration(seconds: [for (var i = 0; i <= math.max(cur, 0); i++) doneOn(i)].fold(0.0, (a, b) => a + b).round()));
      for (var i = 0; i < targets.length; i++) {
        final len = Duration(seconds: (doneOn(i) + leftOn(i)).round());
        final total = simplePlanTotal(targets[i].steps);
        blocks.add((
          name: targets[i].tag ?? targets[i].name,
          start: t,
          end: t.add(len),
          progress: i == cur && active && total > 0 ? progress[i].fold<int>(0, (a, b) => a + b) / total : null,
        ));
        t = t.add(len);
      }
    }
    final night = MonitorNight(
      dark: dark,
      darkStart: darkStart,
      darkEnd: darkEnd,
      blocks: blocks,
      flipAt: flipAt,
      parkAt: parkAt,
      imagedSeconds: [for (var i = 0; i < targets.length; i++) doneOn(i)].fold(0.0, (a, b) => a + b),
    );

    return MonitorSnapshot(
      asOf: now,
      verdict: verdict,
      now: nowTile,
      upNext: upNext.take(5).toList(),
      target: targetTile,
      flip: MonitorFlip(
        state: flipInfo?.state == 'flipping' && waitLeft != null ? 'waiting_for_meridian' : flipInfo?.state,
        // The wait counts down on its own; the daemon sends no expected time while it runs.
        at: waitLeft != null && flipInfo?.state == 'flipping' ? now.add(Duration(seconds: waitLeft)) : flipInfo?.expectedUtc?.toLocal(),
        step: flipping ? info?.currentInstructionDescription : null,
      ),
      safety: safety,
      conditions: conditions,
      guider: guiderTile,
      lastFrame: lastFrame,
      night: night,
    );
  }
}

final monitorProvider = NotifierProvider.autoDispose<MonitorState, MonitorSnapshot>(MonitorState.new);

const _stopping = MonitorVerdict(MonitorVerdictKind.stopping, MonitorStatus.changing);

/// A sticky failure: a stop that failed a rung or never reached the rig.
bool monitorFailedSticky(SimpleMessage m) => m.sticky && m.kind == SimpleMessageKind.error && !m.fromRig;

/// A message on the top line: red for an error, amber otherwise.
MonitorVerdict monitorMessageVerdict(SimpleMessage m) => MonitorVerdict(MonitorVerdictKind.message,
    m.kind == SimpleMessageKind.error ? MonitorStatus.fault : MonitorStatus.warning,
    message: m);

/// A filter name, or null for the camera with none (a plan row can hold '').
String? _name(String s) => s.trim().isEmpty ? null : s;

/// "NGC 1269" and "NGC1269" are one name.
bool _sameName(String a, String b) => a.replaceAll(RegExp(r'\s'), '') == b.replaceAll(RegExp(r'\s'), '');

/// One point per saved frame: the last [frames] samples since the run
/// [started], all of them when it is not known (both end at the newest frame;
/// the series holds every night's).
/// shortcut: a frame the guider left no sample for shifts the match by one,
/// upgrade when MonitorFrame carries its capture time.
List<double> _rmsPerFrame(
  GuidingRmsSeries? series,
  int frames,
  DateTime? started,
) {
  final all = [
    for (final p in series?.samples ?? const <GuidingRmsPoint>[])
      if (started == null ||
          (p.timestamp != null && !p.timestamp!.isBefore(started)))
        p.rmsArcsec,
  ];
  return frames == 0
      ? const []
      : all.length > frames
      ? all.sublist(all.length - frames)
      : all;
}
