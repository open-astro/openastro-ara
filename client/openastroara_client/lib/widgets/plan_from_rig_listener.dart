import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/ws_event_types.dart';
import '../services/ws_event_stream.dart';
import '../state/saved_server_state.dart';
import '../state/sequencer/sequence_list_state.dart';
import '../state/simple_run_state.dart';
import '../state/ws/ws_providers.dart';

/// Record 0010 — the list of the night is the rig's. Both looks read it when
/// they open, when the rig answers again, when another rig is chosen, and when
/// another device starts it or changes it: Monitor and Standard's Sequence tab
/// name its targets and frames too.
///
/// Standard opens the plan by itself only while the rig runs it: its Create Run
/// adds to what is open, so a list that waits is not opened unasked.
class PlanFromRigListener extends ConsumerStatefulWidget {
  const PlanFromRigListener({
    super.key,
    required this.child,
    required this.openWaiting,
  });

  final Widget child;

  /// Simple: a list that is not started is opened too.
  final bool openWaiting;

  @override
  ConsumerState<PlanFromRigListener> createState() =>
      _PlanFromRigListenerState();
}

class _PlanFromRigListenerState extends ConsumerState<PlanFromRigListener> {
  @override
  void initState() {
    super.initState();
    _read();
    ref.listenManual(wsConnectionStateProvider, (was, now) {
      if (now.value == WsConnectionState.connected &&
          was?.value != WsConnectionState.connected) {
        _read();
      }
    });
    ref.listenManual(activeServerProvider, (was, now) {
      if (was != null && now != null && was != now) _read();
    });
    ref.listenManual(wsEventsProvider, (_, next) {
      final type = next.value?.type;
      if (type == WsEventTypes.sequenceRunItemsChanged ||
          (type == WsEventTypes.sequenceStarted &&
              (next.value!.payload['sequence_id'] !=
                      ref.read(simpleRunProvider).sequenceId ||
                  // Known as a list that waits, and not open.
                  ref.read(selectedSequenceIdProvider) == null))) {
        _read();
      }
    });
  }

  void _read() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    unawaited(
      ref
          .read(simpleRunProvider.notifier)
          .readFromRig(openWaiting: widget.openWaiting),
    );
  });

  @override
  Widget build(BuildContext context) => widget.child;
}
