import 'package:openastroara/services/last_rig_service.dart';

/// What the app kept of its last rig, without its file: null when no rig has
/// ever been connected.
class FakeLastRig extends LastRigService {
  FakeLastRig([this.rig]);
  final LastRig? rig;

  @override
  Future<LastRig?> load() async => rig;

  @override
  Future<void> save(LastRig rig) async {}
}
