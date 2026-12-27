import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/sequence_api.dart';
import 'package:openastroara/state/alarm/flip_alert_state.dart';
import 'package:openastroara/state/alarm/safety_alarm_state.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

class RecordingPlayer implements SafetyAlarmPlayer {
  final calls = <String>[];
  bool get ringing => calls.isNotEmpty && calls.last.startsWith('play');
  @override
  Future<void> playLoop(String assetPath) async => calls.add('play $assetPath');
  @override
  Future<void> stop() async => calls.add('stop');
  @override
  void dispose() {}
}

class RecordingHaptics implements SafetyAlarmHaptics {
  bool on = false;
  @override
  void start() => on = true;
  @override
  void stop() => on = false;
}

class _Prefs extends SafetyAlarmPrefsService {
  @override
  Future<({int delaySec, String tone})> load() async => (delaySec: 5, tone: 'beeps');
  @override
  Future<void> save({required int delaySec, required String tone}) async {}
}

class _LinkUp extends Notifier<bool> {
  _LinkUp(this.initial);
  final bool initial;
  @override
  bool build() => initial;
  void set(bool up) => state = up;
}

/// The sequence routes the flip alert uses; anything else is a test mistake.
class FlipSequences implements SequenceClient {
  List<SequenceListItem> items = const [];
  Map<String, SequenceRunStateInfo> runs = {};
  final stops = <String>[];
  int lists = 0;

  /// Held until completed, when set.
  Completer<void>? listGate;
  Completer<void>? stopGate;
  Object? stopError;

  @override
  Future<SequencePage> list({int limit = 50, String? cursor}) async {
    lists++;
    await listGate?.future;
    return SequencePage(items: items);
  }

  @override
  Future<SequenceRunStateInfo?> getRunState(String id) async => runs[id];

  @override
  Future<String> stop(String id) async {
    stops.add(id);
    await stopGate?.future;
    if (stopError case final e?) throw e;
    return 'op';
  }

  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

class FlipMount extends MountNotifier {
  final commands = <String>[];
  Object? error;
  bool taken = true;
  @override
  Future<MountStatus?> build() async => null;
  Future<bool> _take(String command) async {
    commands.add(command);
    if (error case final e?) throw e;
    return taken;
  }

  @override
  Future<bool> setTracking(bool enabled) => _take('tracking:$enabled');
  @override
  Future<bool> park() => _take('park');
}

/// Everything the flip alert listens to, faked.
class FlipRig {
  FlipRig({bool linkUp = true, this.companion = false, this.simple = false, RecordingPlayer? player})
    : player = player ?? RecordingPlayer(),
      _link = NotifierProvider(() => _LinkUp(linkUp));

  final bool companion;
  final bool simple;
  final events = StreamController<WsEvent>.broadcast();
  final sequences = FlipSequences();
  final RecordingPlayer player;
  final haptics = RecordingHaptics();
  final mount = FlipMount();
  final NotifierProvider<_LinkUp, bool> _link;
  var _seq = 0;

  List<Override> get overrides => [
    wsEventsProvider.overrideWith((ref) => events.stream),
    serverLinkUpProvider.overrideWith((ref) => ref.watch(_link)),
    sequenceApiProvider.overrideWithValue(sequences),
    safetyAlarmPrefsProvider.overrideWithValue(_Prefs()),
    flipAlertPlayerProvider.overrideWithValue(() => player),
    flipAlertHapticsProvider.overrideWithValue(haptics),
    safetyAlarmHapticsProvider.overrideWithValue(RecordingHaptics()),
    companionModeProvider.overrideWithValue(companion),
    simpleModeActiveProvider.overrideWithValue(simple),
    mountProvider.overrideWith(() => mount),
  ];

  void link(ProviderContainer c, bool up) => c.read(_link.notifier).set(up);

  void send(String type, [Map<String, dynamic> payload = const {}, bool replayed = false]) => events.add(
    WsEvent(type: type, ts: DateTime.utc(2026, 12, 16, 2, 44), seq: _seq++, payload: payload, replayed: replayed),
  );

  /// A run frame as the daemon sends it.
  void frame({
    String id = 'seq-1',
    String run = 'run-1',
    bool flag = true,
    int? left = 636,
    String state = 'running',
    String type = 'sequence.progress',
    bool replayed = false,
  }) => send(type, {
    'sequence_id': id,
    'run_id': run,
    'state': state,
    'reason_code': left == null ? null : 'meridian',
    'meridian_wait_seconds_left': left,
    'meridian_flip_unconfirmed': flag,
  }, replayed);

  /// The rig runs [id]; a client that connects now reads this.
  void runs(String id, {String run = 'run-1', bool flag = true, int? left}) {
    sequences.items = [
      const SequenceListItem(id: 'other'),
      SequenceListItem(id: id, currentRunState: SequenceRunState.running),
    ];
    sequences.runs = {
      id: SequenceRunStateInfo(
        sequenceId: id,
        runId: run,
        state: SequenceRunState.running,
        reasonCode: 'meridian',
        meridianWaitSecondsLeft: left,
        meridianFlipUnconfirmed: flag,
      ),
    };
  }
}
