import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../settings/equipment_connection_state.dart' show EquipmentDeviceType;

/// The device providers that are read again because the app slept or got its
/// link back, and have no answer yet (#2502): what they hold is from before.
///
/// `ResumeRefreshListener` puts them in. Each goes at its own first answer, so a
/// device that stays silent holds up no other. A read that fails is no answer:
/// its notifier goes on asking, and `MissedReads` tells when it has failed.
class AwaitedAnswers
    extends Notifier<Map<ProviderListenable<Object?>, EquipmentDeviceType>> {
  @override
  Map<ProviderListenable<Object?>, EquipmentDeviceType> build() => const {};

  void expect(Map<ProviderListenable<Object?>, EquipmentDeviceType> devices) =>
      state = {...state, ...devices};

  bool awaits(EquipmentDeviceType device) => state.containsValue(device);

  /// [device] answered a read that was asked for after the return.
  void answered(EquipmentDeviceType device) {
    if (!awaits(device)) return;
    state = {...state}..removeWhere((_, type) => type == device);
  }
}

final awaitedAnswersProvider =
    NotifierProvider<
      AwaitedAnswers,
      Map<ProviderListenable<Object?>, EquipmentDeviceType>
    >(AwaitedAnswers.new);
