import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/simple_monitor_state.dart';

/// Monitor's charts, the age of its link and the gear it has seen run from
/// when the app opens, in both looks (#1724): opened later in the night, it
/// shows the frames taken before.
class MonitorTrendsListener extends ConsumerStatefulWidget {
  const MonitorTrendsListener({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<MonitorTrendsListener> createState() =>
      _MonitorTrendsListenerState();
}

class _MonitorTrendsListenerState extends ConsumerState<MonitorTrendsListener> {
  @override
  void initState() {
    super.initState();
    // Manual: a listen in build stops while a page covers the shell, and the
    // frames of that time would be missing.
    ref.listenManual(monitorTrendsProvider, (_, _) {});
    ref.listenManual(monitorLinkDownProvider, (_, _) {});
    ref.listenManual(monitorSeenConnectedProvider, (_, _) {});
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
