import 'dart:async';

import 'package:openastroara/models/guide_darks.dart';
import 'package:openastroara/services/guide_darks_api.dart';

/// A guide darks daemon in memory: Build waits for the cap (or, with
/// [cover] `device`, runs at once), Continue runs, Stop stops. [calls] lists
/// what was asked.
class FakeGuideDarks implements GuideDarksClient {
  FakeGuideDarks({
    this.cover = 'ask',
    this.missing = true,
    this.sets = const [],
    this.buildThrows = false,
    this.choices,
    this.binnings = const [1, 2],
  });

  final String cover;
  bool missing;
  List<GuideDarkSet> sets;
  bool buildThrows;
  GuideDarksChoices? choices;
  List<int> binnings;
  String state = 'idle';

  /// A server from before guide darks.
  bool tooOld = false;
  String? message;
  String? messageReason;
  String? missingReason;
  String? stopping;

  /// Stop answers once this is done; else at once.
  Completer<void>? stopAnswers;

  /// What Continue ends with instead of an answer.
  Object? continueThrows;

  /// What a read ends with instead of an answer.
  Object? getThrows;

  /// What Stop ends with instead of an answer.
  Object? stopThrows;
  GuideDarksProgress? progress;
  GuideDarksLoaded? loaded;
  GuideDarksChoice? asked;
  final calls = <String>[];

  GuideDarks get _now => GuideDarks(
    state: state,
    cover: cover,
    binnings: asked?.binnings ?? binnings,
    exposureMinMs: asked?.minMs ?? 500,
    exposureMaxMs: asked?.maxMs ?? 4000,
    estimateSec: 225,
    missing: missing,
    sets: sets,
    step: state == 'building' ? 1 : 0,
    steps: state == 'building' ? 2 : 0,
    startedAt: state == 'building' ? DateTime.now() : null,
    message: message,
    messageReason: messageReason,
    missingReason: missingReason,
    stopping: stopping,
    progress: progress,
    loaded: loaded,
    choices: choices,
  );

  @override
  Future<GuideDarks> get() async {
    if (tooOld) throw const GuideDarksUnsupported();
    if (getThrows case final error?) throw error;
    return _now;
  }

  @override
  Future<GuideDarks> build([GuideDarksChoice? choice]) async {
    calls.add('build');
    asked = choice;
    if (buildThrows) throw Exception('Connect the guider first.');
    state = cover == 'device' ? 'building' : 'waiting_cap';
    return _now;
  }

  @override
  Future<GuideDarks> continueBuild() async {
    calls.add('continue');
    if (continueThrows case final error?) throw error;
    state = 'building';
    return _now;
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    await stopAnswers?.future;
    if (stopThrows case final error?) throw error;
    state = 'stopped';
  }

  @override
  Future<void> capIsOff() async => calls.add('cap off');

  @override
  void close() {}
}
