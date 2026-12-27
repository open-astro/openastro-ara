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
  });

  final String cover;
  bool missing;
  List<GuideDarkSet> sets;
  bool buildThrows;
  String state = 'idle';
  String? message;
  final calls = <String>[];

  GuideDarks get _now => GuideDarks(
    state: state,
    cover: cover,
    binnings: const [1, 2],
    exposureMinMs: 500,
    exposureMaxMs: 4000,
    estimateSec: 225,
    missing: missing,
    sets: sets,
    step: state == 'building' ? 1 : 0,
    steps: state == 'building' ? 2 : 0,
    startedAt: state == 'building' ? DateTime.now() : null,
    message: message,
  );

  @override
  Future<GuideDarks> get() async => _now;

  @override
  Future<GuideDarks> build() async {
    calls.add('build');
    if (buildThrows) throw Exception('Connect the guider first.');
    state = cover == 'device' ? 'building' : 'waiting_cap';
    return _now;
  }

  @override
  Future<GuideDarks> continueBuild() async {
    calls.add('continue');
    state = 'building';
    return _now;
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    state = 'stopped';
  }

  @override
  void close() {}
}
