import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/ws_event.dart';
import '../rig_read.dart';
import '../ws/ws_providers.dart';
import 'guider_calibration_state.dart';

/// §63.6 `guider.*` calibration-build WS event tokens (mirrors
/// `GuiderService.DarkLibrary` on the server). §63.8 added granular
/// `.progress` ticks (the server polls the daemon's get_dark_build_progress
/// once a second during a build), so a build can drive a real progress bar.
abstract final class GuiderBuildWsEvents {
  static const darkLibraryPrefix = 'guider.dark_library.';
  static const defectMapPrefix = 'guider.defect_map.';
  static const started = 'started';
  static const progress = 'progress';
  static const complete = 'complete';
  static const failed = 'failed';

  /// §63.17 — fired when a profile push changed the guide camera while a dark
  /// library / defect map exists (payload `{reason: "guide_camera_changed"}`).
  /// Not a build phase: it feeds the staleness banner, not the activity map.
  static const darkLibraryInvalidated = '${darkLibraryPrefix}invalidated';
}

/// Which calibration artifact a build event belongs to. Values double as the
/// state-map keys.
enum CalibrationArtifact {
  darkLibrary('dark_library'),
  defectMap('defect_map');

  const CalibrationArtifact(this.wire);

  /// Its name in the rig's build read.
  final String wire;
}

/// The live phase of one artifact's build, folded from the WS stream.
enum CalibrationBuildPhase { building, complete, failed }

/// One artifact's most recent build activity. [error] is set only for
/// [CalibrationBuildPhase.failed]; the §63.8 progress fields are set while
/// building once the first `.progress` tick arrives (null before — the bar
/// shows indeterminate until then).
class CalibrationBuildActivity {
  final CalibrationBuildPhase phase;
  final String? error;

  // §63.8 progress (1-based exposure index; frame counts within the exposure).
  final int? exposureIndex;
  final int? exposureCount;
  final int? exposureMs;
  final int? frame;
  final int? frameCount;

  const CalibrationBuildActivity({
    required this.phase,
    this.error,
    this.exposureIndex,
    this.exposureCount,
    this.exposureMs,
    this.frame,
    this.frameCount,
  });

  /// Overall build fraction 0..1 from the progress fields, or null when no
  /// tick has arrived yet (drive an indeterminate bar). Completed exposures
  /// count fully; the current exposure contributes its completed frames.
  double? get fraction {
    final ei = exposureIndex, ec = exposureCount, f = frame, fc = frameCount;
    if (ei == null || ec == null || f == null || fc == null) return null;
    if (ec <= 0 || fc <= 0) return null;
    final done = (ei - 1) * fc + f;
    return (done / (ec * fc)).clamp(0.0, 1.0);
  }
}

/// Pure fold of one WS event into the per-artifact build-activity map.
/// Returns null when the event is not a calibration-build event (so callers
/// can skip a no-op state write). Exposed for unit tests.
Map<CalibrationArtifact, CalibrationBuildActivity>? foldGuiderBuildEvent(
  Map<CalibrationArtifact, CalibrationBuildActivity> current,
  WsEvent event,
) {
  final CalibrationArtifact artifact;
  final String phaseToken;
  if (event.type.startsWith(GuiderBuildWsEvents.darkLibraryPrefix)) {
    artifact = CalibrationArtifact.darkLibrary;
    phaseToken = event.type.substring(GuiderBuildWsEvents.darkLibraryPrefix.length);
  } else if (event.type.startsWith(GuiderBuildWsEvents.defectMapPrefix)) {
    artifact = CalibrationArtifact.defectMap;
    phaseToken = event.type.substring(GuiderBuildWsEvents.defectMapPrefix.length);
  } else {
    return null;
  }
  int? readInt(String key) => (event.payload[key] as num?)?.toInt();
  final CalibrationBuildPhase phase;
  switch (phaseToken) {
    case GuiderBuildWsEvents.started:
      phase = CalibrationBuildPhase.building;
    case GuiderBuildWsEvents.progress:
      // §63.8 tick — building, with the granular position for the bar.
      return {
        ...current,
        artifact: CalibrationBuildActivity(
          phase: CalibrationBuildPhase.building,
          exposureIndex: readInt('exposure_index'),
          exposureCount: readInt('exposure_count'),
          exposureMs: readInt('exposure_ms'),
          frame: readInt('frame'),
          frameCount: readInt('frame_count'),
        ),
      };
    case GuiderBuildWsEvents.complete:
      phase = CalibrationBuildPhase.complete;
    case GuiderBuildWsEvents.failed:
      phase = CalibrationBuildPhase.failed;
    default:
      return null; // a future subtype this build of the app doesn't know
  }
  final error = phase == CalibrationBuildPhase.failed
      ? (event.payload['error'] is String ? event.payload['error'] as String : null)
      : null;
  return {
    ...current,
    artifact: CalibrationBuildActivity(phase: phase, error: error),
  };
}

/// What the rig says of its builds (#2502), folded into the activity map: a
/// build that ended while the app was away is no longer building, and one that
/// began meanwhile is. An artifact in [live] was told of by an event that can be
/// newer than the answer. Null when nothing changes. Exposed for unit tests.
Map<CalibrationArtifact, CalibrationBuildActivity>? foldBuildRunning(
  Map<CalibrationArtifact, CalibrationBuildActivity> current,
  String? buildRunning, {
  Set<Object> live = const {},
}) {
  if (buildRunning == null) return null; // an older rig does not say
  bool building(CalibrationArtifact a) =>
      current[a]?.phase == CalibrationBuildPhase.building;
  final next = {...current};
  for (final artifact in CalibrationArtifact.values) {
    final runs = artifact.wire == buildRunning;
    if (runs == building(artifact) || live.contains(artifact)) continue;
    if (!runs) {
      next.remove(artifact);
    } else if (live.isEmpty) {
      // One build at a time: an event of the other one means this one is over.
      next[artifact] = const CalibrationBuildActivity(
        phase: CalibrationBuildPhase.building,
      );
    }
  }
  return mapEquals(next, current) ? null : next;
}

/// Live per-artifact calibration-build activity for the active server, folded
/// from `guider.dark_library.*` / `guider.defect_map.*` WS events. Empty until
/// the first build event; a server switch resets it (the stream provider
/// rebuilds). On a build completing, the calibration status is re-read so the
/// dialog's exists/loaded rows reflect the new artifact without a manual
/// Refresh (the §39 calibration_state refresh-on-frame.complete precedent).
class GuiderBuildActivityNotifier
    extends Notifier<Map<CalibrationArtifact, CalibrationBuildActivity>> {
  RigRead<String?>? _fromRig;

  @override
  Map<CalibrationArtifact, CalibrationBuildActivity> build() {
    final stream = ref.watch(wsEventStreamProvider);
    final api = ref.watch(guiderCalibrationApiProvider);
    if (stream == null || api == null) {
      _fromRig = null;
      return const {};
    }
    ref.listen(wsEventsProvider, (prev, next) {
      final event = next.asData?.value;
      if (event == null) return;
      final folded = foldGuiderBuildEvent(state, event);
      if (folded == null) return;
      if (!event.replayed) {
        CalibrationArtifact.values
            .where((a) => event.type.startsWith('guider.${a.wire}.'))
            .forEach(_fromRig!.heard);
      }
      state = folded;
      if (event.type.endsWith('.${GuiderBuildWsEvents.complete}') ||
          event.type.endsWith('.${GuiderBuildWsEvents.failed}')) {
        // Terminal either way: refresh so exists/loaded/counts reflect reality
        // (a failed build can still have mutated daemon state, e.g. cleared
        // darks before failing).
        _readFiles();
      }
    });
    _fromRig = RigRead(
      ref,
      what: 'guider builds',
      ask: api.getBuildRunning,
      show: (running, live) {
        final folded = foldBuildRunning(state, running, live: live);
        if (folded == null) return;
        state = folded;
        _readFiles();
      },
    );
    return const {};
  }

  /// Fire-and-forget — refresh() self-serializes.
  void _readFiles() => Future<void>.sync(
    () => ref.read(guiderCalibrationProvider.notifier).refresh(),
  ).ignore();

  /// Asks the rig again: the app comes back.
  Future<void> readFromRig() async => _fromRig?.again();
}

/// Pure fold of one WS event into the §63.17 dark-library-invalidated flag.
/// `true` on `guider.dark_library.invalidated` (the guide camera changed under
/// an existing library), `false` on `guider.dark_library.complete` (a rebuild
/// supersedes the stale library), `null` for everything else (no state write).
/// Exposed for unit tests.
bool? foldDarkLibraryInvalidation(WsEvent event) {
  if (event.type == GuiderBuildWsEvents.darkLibraryInvalidated) return true;
  if (event.type ==
      '${GuiderBuildWsEvents.darkLibraryPrefix}${GuiderBuildWsEvents.complete}') {
    return false;
  }
  return null;
}

/// §63.17 "dark library may be stale" flag: raised by
/// `guider.dark_library.invalidated`, cleared by a completed rebuild
/// (`guider.dark_library.complete`) or an explicit [dismiss]. Like the build
/// activity above it is NOT autoDispose — the event can arrive while no
/// calibration UI is open, and the banner must still show on the next open.
class GuiderDarkLibraryInvalidationNotifier extends Notifier<bool> {
  @override
  bool build() {
    final stream = ref.watch(wsEventStreamProvider);
    if (stream == null) return false;
    ref.listen(wsEventsProvider, (prev, next) {
      final event = next.asData?.value;
      if (event == null) return;
      final folded = foldDarkLibraryInvalidation(event);
      if (folded != null) state = folded;
    });
    return false;
  }

  /// User-dismissed: the banner is advisory, not a gate.
  void dismiss() => state = false;
}

/// Whether the §63.17 staleness banner should show (guide camera changed while
/// a dark library / defect map exists; no rebuild has completed since).
final guiderDarkLibraryInvalidatedProvider =
    NotifierProvider<GuiderDarkLibraryInvalidationNotifier, bool>(
  GuiderDarkLibraryInvalidationNotifier.new,
);

/// Per-artifact build activity for the §63.6 calibration dialog. Deliberately
/// **not** autoDispose: a build runs for minutes and the user will close the
/// dialog — the terminal complete/failed event must still be folded (and the
/// status refreshed) while no widget is watching.
final guiderBuildActivityProvider = NotifierProvider<
    GuiderBuildActivityNotifier,
    Map<CalibrationArtifact, CalibrationBuildActivity>>(
  GuiderBuildActivityNotifier.new,
);
