import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/ws_event_types.dart';
import '../../services/ws_event_stream.dart';
import '../ws/ws_providers.dart';

/// The exposure the daemon's camera is running RIGHT NOW, whoever asked for
/// it — Take One, a sequence light/flat/dark, the Smart Focus probe, a
/// plate-solve capture. Fed from the `camera.exposure_started` /
/// `camera.exposure_complete` / `camera.exposure_failed` WS events the daemon
/// publishes from its one shared capture core, so the Live tab can show a
/// timer for every exposure, not only the ones this client started.
class ExposureActivity {
  final String frameId;
  final Duration exposure;
  /// Stamped on the CLIENT clock when the started event arrived — the two
  /// machines' clocks can disagree by seconds (the Pi syncs from the client,
  /// §31), and a countdown that starts at −4 s or jumps to done reads as a
  /// bug. The WS hop adds a few tens of ms at most.
  final DateTime startedAt;
  /// `light` / `flat` / `dark` / `bias` for a catalogued frame, `analysis`
  /// (an autofocus probe) or `plate-solve` for the unpersisted captures.
  final String kind;
  final String? filterName;
  /// The rig told of this start again after a lost link: it lies somewhere in
  /// the time the link was down, and [startedAt] is only when the word came.
  final bool replayed;

  const ExposureActivity({
    required this.frameId,
    required this.exposure,
    required this.startedAt,
    required this.kind,
    this.filterName,
    this.replayed = false,
  });

  Duration elapsed(DateTime now) {
    final d = now.difference(startedAt);
    return d.isNegative ? Duration.zero : d;
  }

  Duration remaining(DateTime now) {
    final r = exposure - elapsed(now);
    return r.isNegative ? Duration.zero : r;
  }

  /// 0..1 of the exposure itself (the download that follows is open-ended).
  double progress(DateTime now) {
    if (exposure <= Duration.zero) return 1;
    return (elapsed(now).inMilliseconds / exposure.inMilliseconds)
        .clamp(0.0, 1.0);
  }

  /// The shutter should have closed: the daemon is reading the sensor out
  /// and (for a stored frame) writing the FITS. Inferred from the clock —
  /// the daemon's complete event only fires once the pixels are downloaded.
  bool isDownloading(DateTime now) => elapsed(now) >= exposure;

  /// Human label for the kind, matching the client's existing frame-type
  /// vocabulary.
  String kindLabel(AppLocalizations l10n) => switch (kind) {
        'light' || 'snapshot' => l10n.wizardReviewFrameLight,
        'flat' => l10n.wizardReviewFrameFlat,
        'dark' || 'darkflat' => l10n.wizardReviewFrameDark,
        'bias' => l10n.wizardReviewFrameBias,
        'analysis' => l10n.exposureFocusProbe,
        'plate-solve' => l10n.exposurePlateSolve,
        _ => kind,
      };

  @override
  bool operator ==(Object other) =>
      other is ExposureActivity &&
      other.frameId == frameId &&
      other.exposure == exposure &&
      other.startedAt == startedAt &&
      other.kind == kind &&
      other.filterName == filterName &&
      other.replayed == replayed;

  @override
  int get hashCode =>
      Object.hash(frameId, exposure, startedAt, kind, filterName, replayed);
}

/// How long past the announced exposure the activity may linger with no
/// complete/failed event before it is dropped as stale: a download on a slow
/// bridge is tens of seconds, a WS reconnect gap can swallow the complete
/// event entirely, and a timer that never ends is worse than one that ends a
/// little early.
const Duration kExposureActivityGrace = Duration(minutes: 2);

class ExposureActivityNotifier extends Notifier<ExposureActivity?> {
  Timer? _watchdog;

  /// frame.complete is the belt to exposure_complete's braces: if the complete
  /// event was lost the catalogued frame still closes the timer. Only for THIS
  /// exposure's id, for all three: a stale frame registering late (the §28.8
  /// orphan scan) or a late failed for an earlier exposure must not kill a
  /// live timer.
  void _endIfCurrent(String? id) {
    final current = state;
    if (current != null && id == current.frameId) _end();
  }

  @override
  ExposureActivity? build() {
    ref.onDispose(() => _watchdog?.cancel());
    ref.listen(wsEventsProvider, (prev, next) {
      final event = next.asData?.value;
      if (event == null) return;
      // Only the fromJson calls sit in a try, so a TypeError raised by _begin
      // or _end is not swallowed as a malformed payload.
      switch (event.type) {
        case WsEventTypes.cameraExposureStarted:
          final CameraExposureStartedPayload p;
          try {
            p = CameraExposureStartedPayload.fromJson(event.payload);
          } on TypeError {
            return;
          }
          if (p.frameId.isEmpty) return;
          final filter = p.filterName;
          _begin(ExposureActivity(
            frameId: p.frameId,
            exposure: Duration(milliseconds: (p.exposureSec * 1000).round()),
            startedAt: clock.now(),
            kind: p.kind.isNotEmpty ? p.kind : 'light',
            filterName: filter != null && filter.isNotEmpty ? filter : null,
            replayed: event.replayed,
          ));
        case WsEventTypes.cameraExposureComplete:
          final String id;
          try {
            id = CameraExposureCompletePayload.fromJson(event.payload).frameId;
          } on TypeError {
            return;
          }
          _endIfCurrent(id);
        case WsEventTypes.cameraExposureFailed:
          final String id;
          try {
            id = CameraExposureFailedPayload.fromJson(event.payload).frameId;
          } on TypeError {
            return;
          }
          _endIfCurrent(id);
        case WsEventTypes.frameComplete:
          _endIfCurrent(event.payloadAs(FrameCompletePayload.fromJson)?.frameId);
      }
    });
    // A dropped link means we may never hear the complete event; a frozen
    // "Exposing" over a reconnecting client is misleading, so clear it and let
    // the next started event (or the watchdog) take over.
    ref.listen(wsConnectionStateProvider, (prev, next) {
      final s = next.asData?.value;
      if (s != null && s != WsConnectionState.connected) _end();
    });
    return null;
  }

  void _begin(ExposureActivity activity) {
    _watchdog?.cancel();
    state = activity;
    _watchdog = Timer(activity.exposure + kExposureActivityGrace, () {
      if (state?.frameId == activity.frameId) state = null;
    });
  }

  /// The user cancelled from this client (the abort POST was accepted): drop
  /// the timer now rather than wait for the daemon's failed event.
  void endLocally() => _end();

  void _end() {
    _watchdog?.cancel();
    _watchdog = null;
    state = null;
  }
}

final exposureActivityProvider =
    NotifierProvider<ExposureActivityNotifier, ExposureActivity?>(
        ExposureActivityNotifier.new);
