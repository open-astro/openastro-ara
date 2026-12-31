import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override, ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/autofocus_run.dart';
import 'package:openastroara/models/bahtinov_focus.dart';
import 'package:openastroara/models/filter_offset_calibration.dart';
import 'package:openastroara/models/guide_focus.dart';
import 'package:openastroara/models/guider_calibration_view.dart';
import 'package:openastroara/models/guider_live.dart';
import 'package:openastroara/models/guiding_assistant.dart';
import 'package:openastroara/models/guiding_tune.dart';
import 'package:openastroara/models/rotation_assist.dart';
import 'package:openastroara/services/autofocus_api.dart';
import 'package:openastroara/services/bahtinov_focus_api.dart';
import 'package:openastroara/services/filter_offset_calibration_api.dart';
import 'package:openastroara/services/guide_focus_api.dart';
import 'package:openastroara/services/guider_live_api.dart';
import 'package:openastroara/services/guiding_assistant_api.dart';
import 'package:openastroara/services/guiding_tune_api.dart';
import 'package:openastroara/services/rotation_assist_api.dart';
import 'package:openastroara/state/equipment/focuser_state.dart';
import 'package:openastroara/state/focus/autofocus_live_state.dart';
import 'package:openastroara/state/focus/bahtinov_focus_state.dart';
import 'package:openastroara/state/focus/filter_offset_calibration_state.dart';
import 'package:openastroara/state/focus/guide_focus_state.dart';
import 'package:openastroara/state/guider/guider_live_state.dart';
import 'package:openastroara/state/guider/guiding_assistant_state.dart';
import 'package:openastroara/state/guider/guiding_tune_state.dart';
import 'package:openastroara/state/rotation/rotation_assist_state.dart';
import 'package:openastroara/state/ws/ws_providers.dart';

/// The reason of a command the rig refused outlives the status checks that go
/// on by themselves (#2491).

/// What the rig does in a test, for each of the fakes below.
class _Rig {
  /// The rig refuses the next command, with these words.
  Object? refusal;

  /// It does not answer a status check.
  Object? down;

  /// Something runs on it.
  var runs = true;

  T read<T>(T status) => down == null ? status : throw down!;

  /// Every command: refused, or done.
  Future<void> command() async {
    if (refusal case final why?) throw why;
  }
}

mixin _Commands {
  _Rig get rig;
  void close() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => rig.command();
}

class _Guide with _Commands implements GuideFocusClient {
  _Guide(this.rig);
  @override
  final _Rig rig;
  @override
  Future<GuideFocusStatus> status() async =>
      rig.read(GuideFocusStatus(active: rig.runs));
}

class _Mask with _Commands implements BahtinovFocusClient {
  _Mask(this.rig);
  @override
  final _Rig rig;
  @override
  Future<BahtinovFocusStatus> status() async =>
      rig.read(BahtinovFocusStatus(active: rig.runs));
}

class _Autofocus with _Commands implements AutofocusApi {
  _Autofocus(this.rig);
  @override
  final _Rig rig;
  @override
  Future<AutofocusRun> state() async => rig.read(
    AutofocusRun(
      state: rig.runs ? AutofocusRunStates.running : AutofocusRunStates.failed,
    ),
  );
  @override
  Future<AutofocusJob> start() async {
    await rig.command();
    return const AutofocusJob(jobId: 'run', state: 'running');
  }
}

class _Offsets with _Commands implements FilterOffsetCalibrationApi {
  _Offsets(this.rig);
  @override
  final _Rig rig;
  @override
  Future<FilterOffsetCalibration?> calibration() async => rig.read(
    FilterOffsetCalibration.fromJson({
      'state': rig.runs ? 'running' : 'complete',
    }),
  );
}

class _Rotation with _Commands implements RotationAssistClient {
  _Rotation(this.rig);
  @override
  final _Rig rig;
  @override
  Future<RotationAssistStatus> status() async =>
      rig.read(RotationAssistStatus(active: rig.runs));
}

class _Guider with _Commands implements GuiderLiveClient {
  _Guider(this.rig);
  @override
  final _Rig rig;
  @override
  Future<GuiderLive> getLive() async => rig.read(
    GuiderLive(connected: true, appState: rig.runs ? app : 'Guiding'),
  );
  var app = 'Looping';
  @override
  Future<Uint8List?> getFrame() async => Uint8List(1);
  @override
  Future<GuiderCalibrationView> getCalibration() async =>
      GuiderCalibrationView.disconnected;
}

class _Finder extends _Guider {
  _Finder(super.rig);
  @override
  Future<void> loop() async => app = 'Looping';
  @override
  Future<void> findStar() async => throw 'No star is bright enough.';
}

class _Tune with _Commands implements GuidingTuneClient {
  _Tune(this.rig);
  @override
  final _Rig rig;
  @override
  Future<GuidingTune> get() async =>
      rig.read(GuidingTune(state: rig.runs ? 'calibrating' : 'done'));
  @override
  Future<GuidingTune> undo() async {
    await rig.command();
    return GuidingTune.empty;
  }
}

class _Assistant with _Commands implements GuidingAssistantClient {
  _Assistant(this.rig);
  @override
  final _Rig rig;
  @override
  Future<GuidingAssistantStatus> getStatus() async => rig.read(
    GuidingAssistantStatus(
      connected: true,
      state: rig.runs ? 'measuring' : 'done',
    ),
  );
  @override
  Future<List<String>> apply(List<String> which) async {
    await rig.command();
    return which;
  }
}

typedef _Tool = ({
  String name,
  Override Function(_Rig rig) on,
  ProviderListenable<Object?> error,
  Future<void> Function(ProviderContainer c) check,
  Future<void> Function(ProviderContainer c) command,
});

final _tools = <_Tool>[
  (
    name: 'focus of the guide camera',
    on: (rig) => guideFocusApiProvider.overrideWithValue(_Guide(rig)),
    error: guideFocusProvider.select((s) => s.error),
    check: (c) => c.read(guideFocusProvider.notifier).refresh(),
    command: (c) => c.read(guideFocusProvider.notifier).stop(),
  ),
  (
    name: 'focus with a Bahtinov mask',
    on: (rig) => bahtinovFocusApiProvider.overrideWithValue(_Mask(rig)),
    error: bahtinovFocusProvider.select((s) => s.error),
    check: (c) => c.read(bahtinovFocusProvider.notifier).refresh(),
    command: (c) => c.read(bahtinovFocusProvider.notifier).stop(),
  ),
  (
    name: 'a star picked for the Bahtinov mask',
    on: (rig) => bahtinovFocusApiProvider.overrideWithValue(_Mask(rig)),
    error: bahtinovFocusProvider.select((s) => s.error),
    check: (c) => c.read(bahtinovFocusProvider.notifier).refresh(),
    command: (c) => c.read(bahtinovFocusProvider.notifier).pick(1, 2),
  ),
  (
    name: 'autofocus',
    on: (rig) => autofocusApiProvider.overrideWithValue(_Autofocus(rig)),
    error: autofocusLiveProvider.select((s) => s.error),
    check: (c) => c.read(autofocusLiveProvider.notifier).refresh(),
    // Its Cancel is a Stop: that one leaves a message instead (#2500).
    command: (c) => c.read(autofocusLiveProvider.notifier).start(),
  ),
  (
    name: 'filter offsets',
    on: (rig) =>
        filterOffsetCalibrationApiProvider.overrideWithValue(_Offsets(rig)),
    error: filterOffsetCalibrationProvider.select((s) => s.error),
    check: (c) => c.read(filterOffsetCalibrationProvider.notifier).refresh(),
    command: (c) => c.read(filterOffsetCalibrationProvider.notifier).cancel(),
  ),
  (
    name: 'turning the camera',
    on: (rig) => rotationAssistApiProvider.overrideWithValue(_Rotation(rig)),
    error: rotationAssistProvider.select((s) => s.error),
    check: (c) => c.read(rotationAssistProvider.notifier).refresh(),
    command: (c) => c.read(rotationAssistProvider.notifier).stop(),
  ),
  (
    name: 'the guide camera',
    on: (rig) => guiderLiveApiProvider.overrideWithValue(_Guider(rig)),
    error: guiderLiveProvider.select((s) => s.error),
    check: (c) => c.read(guiderLiveProvider.notifier).refresh(),
    command: (c) => c.read(guiderLiveProvider.notifier).deselectStar(),
  ),
  (
    name: 'the Guiding step',
    on: (rig) => guidingTuneApiProvider.overrideWithValue(_Tune(rig)),
    error: guidingTuneProvider.select((s) => s.error),
    check: (c) => c.read(guidingTuneProvider.notifier).refresh(),
    command: (c) => c.read(guidingTuneProvider.notifier).undo(),
  ),
  (
    name: 'the Guiding Assistant',
    on: (rig) => guidingAssistantApiProvider.overrideWithValue(_Assistant(rig)),
    error: guidingAssistantProvider.select((s) => s.error),
    check: (c) => c.read(guidingAssistantProvider.notifier).refresh(),
    command: (c) => c.read(guidingAssistantProvider.notifier).apply(['ra']),
  ),
];

void main() {
  for (final tool in _tools) {
    late _Rig rig;
    late ProviderContainer c;
    late Object? Function() error;

    Future<void> open() async {
      rig = _Rig();
      c = ProviderContainer(
        overrides: [tool.on(rig), wsEventStreamProvider.overrideWithValue(null)],
      );
      addTearDown(c.dispose);
      error = c.listen(tool.error, (_, _) {}).read;
      await pumpEventQueue();
      expect(error(), isNull);
    }

    test('${tool.name}: the reason of a refused command stays over the next status checks', () async {
      await open();
      rig.refusal = 'The camera is busy.';
      await tool.command(c);
      expect(error(), 'The camera is busy.');
      for (var i = 0; i < 2; i++) {
        await tool.check(c);
        await pumpEventQueue();
        expect(error(), 'The camera is busy.');
      }
      rig.refusal = null;
      await tool.command(c);
      await pumpEventQueue();
      expect(error(), isNull, reason: 'the next command went through');
    });

    test('${tool.name}: a good status check clears what a check before it said, and only that', () async {
      await open();
      rig.down = 'No answer.';
      await tool.check(c);
      expect(error(), 'No answer.');
      rig.refusal = 'The camera is busy.';
      await tool.command(c);
      expect(error(), 'The camera is busy.', reason: 'the person asked for it');
      rig.down = null;
      await tool.check(c);
      await pumpEventQueue();
      expect(error(), 'The camera is busy.');
      rig.down = 'No answer.';
      rig.refusal = null;
      await tool.command(c);
      await tool.check(c);
      expect(error(), 'No answer.');
      rig.down = null;
      await tool.check(c);
      expect(error(), isNull);
    });

    test('${tool.name}: the reason goes once the rig is past what it was about', () async {
      await open();
      rig.refusal = 'The camera is busy.';
      await tool.command(c);
      rig.runs = false;
      await tool.check(c);
      await pumpEventQueue();
      expect(error(), isNull);
    });
  }

  test("a star that was not found is told on, though the guider's loop began for it", () async {
    final guider = _Finder(_Rig())..app = 'Stopped';
    final c = ProviderContainer(
      overrides: [guiderLiveApiProvider.overrideWithValue(guider)],
    );
    addTearDown(c.dispose);
    final live = c.listen(guiderLiveProvider, (_, _) {});
    await pumpEventQueue();
    await c.read(guiderLiveProvider.notifier).findStar();
    for (var i = 0; i < 2; i++) {
      await c.read(guiderLiveProvider.notifier).refresh();
      expect(live.read().live.isLooping, isTrue);
      expect(live.read().error, 'No star is bright enough.');
      expect(live.read().findStarFailed, isTrue);
    }
  });
}
