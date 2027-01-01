import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../saved_server_state.dart' show activeServerProvider;
import '../settings/equipment_connection_state.dart' show EquipmentDeviceType;

/// The device providers that are read again because the app slept or got its
/// link back, and have no answer yet (#2502): what they hold is from before.
///
/// `ResumeRefreshListener` puts them in. Each goes at its own first answer, so a
/// device that stays silent holds up no other. A read that fails is no answer:
/// its notifier goes on asking, and `MissedReads` tells when it has failed.
class AwaitedAnswers
    extends Notifier<Map<ProviderListenable<Object?>, EquipmentDeviceType>> {
  /// How soon a device is asked again when its read failed just after the
  /// return, and how often, before only its slow poll does.
  static const askAgainAfter = Duration(milliseconds: 1500);
  static const _askAgain = 2;

  final _asked = <EquipmentDeviceType, int>{};
  final _next = <EquipmentDeviceType, Timer>{};

  @override
  Map<ProviderListenable<Object?>, EquipmentDeviceType> build() {
    void askNobody() => [..._next.keys].forEach(_forget);
    ref.onDispose(askNobody);
    ref.listen(activeServerProvider, (_, _) => askNobody());
    return const {};
  }

  void expect(Map<ProviderListenable<Object?>, EquipmentDeviceType> devices) {
    devices.values.forEach(_forget);
    state = {...state, ...devices};
  }

  void _forget(EquipmentDeviceType device) {
    _next.remove(device)?.cancel();
    _asked.remove(device);
  }

  /// A read of [device] failed: [read] is called soon if its answer is awaited,
  /// as the link of an app that just woke up loses a read easily.
  void failed(EquipmentDeviceType device, void Function() read) {
    final asked = _asked[device] ?? 0;
    if (!awaits(device) ||
        asked == _askAgain ||
        (_next[device]?.isActive ?? false)) {
      return;
    }
    _asked[device] = asked + 1;
    _next[device] = Timer(askAgainAfter, read);
  }

  bool awaits(EquipmentDeviceType device) => state.containsValue(device);

  /// [device] answered a read that was asked for after the return.
  void answered(EquipmentDeviceType device) {
    if (!awaits(device)) return;
    _forget(device);
    state = {...state}..removeWhere((_, type) => type == device);
  }
}

final awaitedAnswersProvider =
    NotifierProvider<
      AwaitedAnswers,
      Map<ProviderListenable<Object?>, EquipmentDeviceType>
    >(AwaitedAnswers.new);
