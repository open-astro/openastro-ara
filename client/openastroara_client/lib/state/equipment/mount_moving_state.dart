import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/ws_event_types.dart';
import '../../util/sky_tonight.dart' show angularSeparationDeg;
import '../ws/ws_providers.dart';
import 'mount_state.dart';

/// Whether the rig says that the mount slews, whoever asked for it: Simple
/// Mode's Stop mount pill (#2500). A small correction (centring) counts only
/// once it has lasted [correction], or the pill would flicker through a plan.
class MountMovingNotifier extends Notifier<bool> {
  static const correction = Duration(seconds: 3);

  /// A move this short is a correction, in degrees.
  static const near = 2.0;

  Timer? _wait;
  var _events = 0;

  @override
  bool build() {
    ref.onDispose(() => _wait?.cancel());
    ref.listen(wsEventsProvider, (_, next) {
      final event = next.asData?.value;
      switch (event?.type) {
        case WsEventTypes.telescopeSlewStarted:
          _starts(
            event!.payloadAs(TelescopeSlewStartedPayload.fromJson),
          );
        case WsEventTypes.telescopeSlewComplete ||
            WsEventTypes.telescopeSlewAborted:
          _ends();
      }
    });
    // Events tell changes only: a slew that began before the link came up is in
    // the mount's status. With the link down nobody knows.
    ref.listen(serverLinkUpProvider, (was, up) {
      if (!up) {
        _ends();
      } else if (was == false) {
        unawaited(_read());
      }
    });
    Future.microtask(_read);
    return false;
  }

  void _starts(TelescopeSlewStartedPayload? slew) {
    _events++;
    _wait?.cancel();
    if (slew case TelescopeSlewStartedPayload(
      :final raHours?,
      :final decDegrees?,
      :final targetRaHours?,
      :final targetDecDegrees?,
    ) when angularSeparationDeg(
          raHours * 15,
          decDegrees,
          targetRaHours * 15,
          targetDecDegrees,
        ) <
        near) {
      _wait = Timer(correction, () => state = true);
      return;
    }
    state = true;
  }

  void _ends() {
    _events++;
    _wait?.cancel();
    state = false;
  }

  Future<void> _read() async {
    final api = ref.mounted ? ref.read(mountApiProvider) : null;
    if (api == null) return;
    final events = _events;
    try {
      final mount = await api.getStatus();
      // An event since then is newer.
      if (ref.mounted && events == _events && mount?.runtimeState == 'slewing') {
        state = true;
      }
    } catch (_) {
      // The next event or link tells.
    }
  }
}

final mountMovingProvider = NotifierProvider<MountMovingNotifier, bool>(
  MountMovingNotifier.new,
);

/// The controls on screen that stop the mount now: beside one of them the
/// Stop mount pill would be a second Stop.
class MountStopsOnScreen extends Notifier<Set<Object>> {
  @override
  Set<Object> build() => const {};

  void shows(Object control) {
    if (ref.mounted && !state.contains(control)) state = {...state, control};
  }

  void hides(Object control) {
    if (ref.mounted && state.contains(control)) {
      state = {...state}..remove(control);
    }
  }
}

final mountStopsOnScreenProvider =
    NotifierProvider<MountStopsOnScreen, Set<Object>>(MountStopsOnScreen.new);
