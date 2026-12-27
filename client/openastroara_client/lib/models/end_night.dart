import 'ws_event_types.dart';

/// The step tokens of End Night the app tells apart; the others only have
/// words (`shutdownStepLabel`).
abstract final class EndNightSteps {
  static const abortRun = 'abort_run';
  static const stopGuiding = 'stop_guiding';
  static const findHome = 'find_home';
  static const parkMount = 'park_mount';
  static const stopTracking = 'stop_tracking';
  static const disconnectDevices = 'disconnect_devices';
  static const warmCooler = 'warm_cooler';
  static const disconnectCamera = 'disconnect_camera';
  static const notify = 'notify';
  static const hostPoweroff = 'host_poweroff';
  static const hostRestart = 'host_restart';
}

/// What the mount does before the rig's computer goes down, chosen by the
/// person every time. [name] is the wire spelling.
enum ShutdownMount { leave, home, park }

/// What the rig's computer does once the rig's steps are done, chosen by the
/// person every time.
enum ShutdownThen { shutDown, restart, keepOn }

enum EndNightStepState {
  pending,
  running,
  done,
  skipped,
  failed;

  static EndNightStepState fromWire(Object? token) =>
      values.where((s) => s.name == token).firstOrNull ?? pending;
}

class EndNightStep {
  const EndNightStep(this.id, this.state);
  final String id;
  final EndNightStepState state;
}

/// `GET /api/v1/end-night/status`: the rig's one way to shut its computer down
/// (#1901), kept current by `end_night.progress`.
class EndNightStatus {
  const EndNightStatus({
    this.state = 'idle',
    this.runId,
    this.cancellable = false,
    this.cancelRequested = false,
    this.steps = const [],
    this.hostActions,
    this.warmMinutesLeft,
    this.shutDownHost = true,
  });

  factory EndNightStatus.fromJson(Map<String, dynamic> json) => EndNightStatus(
    state: json['state'] as String? ?? 'idle',
    runId: json['run_id'] as String?,
    cancellable: json['cancellable'] == true,
    cancelRequested: json['cancel_requested'] == true,
    steps: [
      for (final s in json['steps'] as List? ?? const [])
        if (s is Map && s['id'] is String)
          EndNightStep(s['id'] as String, EndNightStepState.fromWire(s['state'])),
    ],
    hostActions: (json['host_actions'] as List?)?.whereType<String>().toSet(),
    warmMinutesLeft: (json['warm_minutes_left'] as num?)?.toInt(),
    shutDownHost: json['shut_down_host'] != false,
  );

  /// idle · running · complete · cancelled · stopped (it ended by itself, the
  /// computer stays on)
  final String state;
  final String? runId;
  final bool cancellable;
  final bool cancelRequested;
  final List<EndNightStep> steps;

  /// What the rig's computer can do from here: `shut_down`, `restart`. Null
  /// from an older daemon, which does not know the mount choice either: it
  /// would send the mount Home and park it without being asked.
  final Set<String>? hostActions;

  /// About how long the camera's warm-up still takes, at most. Null while none
  /// runs, and from an older daemon.
  final int? warmMinutesLeft;

  /// False for a restart, for a run that leaves the computer on, and before the
  /// first run.
  final bool shutDownHost;

  bool get isRunning => state == 'running';

  EndNightStepState? stateOf(String id) =>
      steps.where((s) => s.id == id).firstOrNull?.state;

  /// How this run ends for the computer.
  ShutdownThen get then => stateOf(EndNightSteps.hostRestart) != null
      ? ShutdownThen.restart
      : runId != null && !shutDownHost
      ? ShutdownThen.keepOn
      : ShutdownThen.shutDown;

  /// What may be started, the usual one first. The computer can always stay on,
  /// but an older rig ([hostActions] null) would move the mount unasked.
  List<ShutdownThen> get choices => switch (hostActions) {
    null => const [],
    final can => [
      if (can.contains('shut_down')) ShutdownThen.shutDown,
      if (can.contains('restart')) ShutdownThen.restart,
      ShutdownThen.keepOn,
    ],
  };

  EndNightStepState? get _hostStep =>
      stateOf(EndNightSteps.hostRestart) ?? stateOf(EndNightSteps.hostPoweroff);

  /// The computer is going down, and nothing calls it back.
  bool get hostGoesDown =>
      _hostStep == EndNightStepState.done ||
      (_hostStep == EndNightStepState.running && !cancellable);

  /// It ended, and the computer stays on although it should have gone down.
  bool get hostStaysOnUnasked =>
      state == 'stopped' || _hostStep == EndNightStepState.failed;

  EndNightStatus copyWith({
    String? state,
    bool? cancellable,
    bool? cancelRequested,
    List<EndNightStep>? steps,
  }) => EndNightStatus(
    state: state ?? this.state,
    runId: runId,
    cancellable: cancellable ?? this.cancellable,
    cancelRequested: cancelRequested ?? this.cancelRequested,
    steps: steps ?? this.steps,
    hostActions: hostActions,
    warmMinutesLeft: warmMinutesLeft,
    shutDownHost: shutDownHost,
  );

  /// This status with one event of the same run folded in.
  EndNightStatus heard(EndNightProgressPayload event) => copyWith(
    state: event.state,
    cancellable: event.cancellable,
    steps: [
      for (final s in steps)
        s.id == event.step
            ? EndNightStep(s.id, EndNightStepState.fromWire(event.stepState))
            : s,
    ],
  );
}
