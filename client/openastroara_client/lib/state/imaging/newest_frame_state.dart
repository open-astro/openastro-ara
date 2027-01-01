import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/library/live_library.dart';
import '../../models/server.dart';
import '../../models/ws_event_types.dart';
import '../../services/frames_api.dart';
import '../../util/observing_night.dart';
import '../sky_atlas/tonight_sky_state.dart' show clockProvider;
import '../rig_read.dart';
import '../saved_server_state.dart';
import '../ws/ws_providers.dart';

/// Builds a [FramesApi] for a server. Overridable in tests.
final framesApiFactoryProvider = Provider<FramesApi Function(AraServer)>(
  (ref) => FramesApi.new,
);

@immutable
class NewestFrame {
  const NewestFrame({required this.id, this.filterName, this.capturedUtc});

  final String id;
  final String? filterName;

  /// On the rig's clock, for a frame that was read from it. Null for one it
  /// just announced.
  final DateTime? capturedUtc;
}

/// The newest frame of the rig (#2502): every `frame.complete` it announces, a
/// sequence's lights included, and the last one of this night when the app
/// starts or was away. A frame of another night is not shown as the newest: it
/// says nothing of the sky or the gear of now.
class NewestFrameNotifier extends Notifier<NewestFrame?> {
  RigRead<LibraryFrameItem?>? _fromRig;

  @override
  NewestFrame? build() {
    final server = ref.watch(activeServerProvider);
    ref.listen(wsEventsProvider, (_, next) {
      final event = next.asData?.value;
      if (event == null || event.type != WsEventTypes.frameComplete) return;
      final frame = event.payloadAs(FrameCompletePayload.fromJson);
      if (frame == null || frame.frameId.isEmpty) return;
      if (!event.replayed) _fromRig?.heard(NewestFrame);
      state = NewestFrame(id: frame.frameId, filterName: frame.filterName);
    });
    if (server == null) {
      _fromRig = null;
      return null;
    }
    final api = ref.watch(framesApiFactoryProvider)(server);
    _fromRig = RigRead(
      ref,
      what: 'newest frame',
      ask: api.newest,
      show: (frame, live) {
        if (frame == null || live.isNotEmpty || frame.id == state?.id) return;
        if (!isTonight(frame.capturedUtc, ref.read(clockProvider)())) return;
        state = NewestFrame(
          id: frame.id,
          filterName: frame.filterName,
          capturedUtc: frame.capturedUtc,
        );
      },
    );
    return null;
  }

  /// Asks the rig again: the app comes back.
  Future<void> readFromRig() async => _fromRig?.again();
}

final newestFrameProvider = NotifierProvider<NewestFrameNotifier, NewestFrame?>(
  NewestFrameNotifier.new,
);
