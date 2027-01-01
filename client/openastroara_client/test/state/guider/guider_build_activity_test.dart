import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/state/guider/guider_build_activity_state.dart';

WsEvent _ev(String type, [Map<String, dynamic> payload = const {}]) =>
    WsEvent(type: type, ts: DateTime.utc(2026, 7, 6), seq: 1, payload: payload);

void main() {
  group('foldGuiderBuildEvent', () {
    test('started → building for the right artifact only', () {
      final next = foldGuiderBuildEvent(const {}, _ev('guider.dark_library.started'))!;
      expect(next[CalibrationArtifact.darkLibrary]?.phase, CalibrationBuildPhase.building);
      expect(next.containsKey(CalibrationArtifact.defectMap), isFalse);
    });

    test('complete replaces building; the other artifact is untouched', () {
      var state = foldGuiderBuildEvent(const {}, _ev('guider.defect_map.started'))!;
      state = foldGuiderBuildEvent(state, _ev('guider.dark_library.started'))!;
      state = foldGuiderBuildEvent(state, _ev('guider.dark_library.complete'))!;
      expect(state[CalibrationArtifact.darkLibrary]?.phase, CalibrationBuildPhase.complete);
      expect(state[CalibrationArtifact.defectMap]?.phase, CalibrationBuildPhase.building,
          reason: 'defect map build still in flight');
    });

    test('failed carries the payload error', () {
      final next = foldGuiderBuildEvent(
          const {}, _ev('guider.defect_map.failed', {'error': 'camera timeout'}))!;
      final activity = next[CalibrationArtifact.defectMap]!;
      expect(activity.phase, CalibrationBuildPhase.failed);
      expect(activity.error, 'camera timeout');
    });

    test('failed with a non-string error folds with error null (never throws)', () {
      final next = foldGuiderBuildEvent(
          const {}, _ev('guider.dark_library.failed', {'error': 42}))!;
      expect(next[CalibrationArtifact.darkLibrary]?.error, isNull);
    });

    test('non-build events and unknown subtypes return null (no state churn)', () {
      expect(foldGuiderBuildEvent(const {}, _ev('guider.state')), isNull);
      expect(foldGuiderBuildEvent(const {}, _ev('diagnostics.cleared')), isNull);
      expect(foldGuiderBuildEvent(const {}, _ev('guider.dark_library.someday')), isNull,
          reason: 'a future subtype this build does not know is skipped, not misfiled');
    });

    test('invalidated is NOT a build phase — the activity fold skips it', () {
      expect(foldGuiderBuildEvent(const {}, _ev('guider.dark_library.invalidated')), isNull);
    });
  });

  group('foldDarkLibraryInvalidation', () {
    test('invalidated raises the flag', () {
      expect(
          foldDarkLibraryInvalidation(
              _ev('guider.dark_library.invalidated', {'reason': 'guide_camera_changed'})),
          isTrue);
    });

    test('a completed dark-library rebuild clears it', () {
      expect(foldDarkLibraryInvalidation(_ev('guider.dark_library.complete')), isFalse);
    });

    test('everything else is a no-op (null)', () {
      expect(foldDarkLibraryInvalidation(_ev('guider.dark_library.started')), isNull);
      expect(foldDarkLibraryInvalidation(_ev('guider.dark_library.failed')), isNull,
          reason: 'a failed rebuild does not vouch for the stale library');
      expect(foldDarkLibraryInvalidation(_ev('guider.defect_map.complete')), isNull);
      expect(foldDarkLibraryInvalidation(_ev('guider.state')), isNull);
    });
  });

  group('§63.8 progress ticks', () {
    test('progress folds into building with the granular fields', () {
      final folded = foldGuiderBuildEvent(const {}, _ev(
        'guider.dark_library.progress',
        {
          'exposure_index': 2,
          'exposure_count': 4,
          'exposure_ms': 1500,
          'frame': 3,
          'frame_count': 5,
        },
      ))![CalibrationArtifact.darkLibrary]!;
      expect(folded.phase, CalibrationBuildPhase.building);
      expect(folded.exposureIndex, 2);
      expect(folded.exposureMs, 1500);
      // 1 full exposure (5 frames) + 3 frames of the second = 8/20.
      expect(folded.fraction, closeTo(0.4, 1e-9));
    });

    test('fraction is null before the first tick (indeterminate bar)', () {
      const started = CalibrationBuildActivity(
          phase: CalibrationBuildPhase.building);
      expect(started.fraction, isNull);
    });
  });

  group('foldBuildRunning (#2502)', () {
    const building = CalibrationBuildActivity(phase: CalibrationBuildPhase.building);
    const dark = CalibrationArtifact.darkLibrary, defects = CalibrationArtifact.defectMap;
    Map<CalibrationArtifact, CalibrationBuildPhase>? phases(
            Map<CalibrationArtifact, CalibrationBuildActivity>? m) =>
        m?.map((k, v) => MapEntry(k, v.phase));

    test('a build that is over no longer builds, and one that began does', () {
      expect(phases(foldBuildRunning(const {dark: building}, 'none')), isEmpty);
      expect(phases(foldBuildRunning(const {dark: building}, 'defect_map')),
          {defects: CalibrationBuildPhase.building});
    });

    test('an older rig, the same build and a finished one change nothing', () {
      const failed = CalibrationBuildActivity(phase: CalibrationBuildPhase.failed, error: 'x');
      expect(foldBuildRunning(const {dark: building}, null), isNull);
      expect(foldBuildRunning(const {dark: building}, 'dark_library'), isNull);
      expect(foldBuildRunning(const {dark: failed}, 'none'), isNull);
    });

    test('an artifact that an event just told of stays as it is', () {
      // Started after the rig wrote its answer; the other one is over.
      expect(phases(foldBuildRunning(const {dark: building, defects: building}, 'none', live: {dark})),
          {dark: CalibrationBuildPhase.building});
      // One build at a time: the dark event ended the defect map's.
      expect(foldBuildRunning(const {dark: building}, 'defect_map', live: {dark}), isNull);
    });
  });
}
