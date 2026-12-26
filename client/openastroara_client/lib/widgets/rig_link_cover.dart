import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/simple/simple_rig_card.dart';
import '../services/ws_event_stream.dart' show WsConnectionState;
import '../state/app_shell_state.dart' show selectedTabIndexProvider;
import '../state/box_state.dart' show boxSetupsProvider;
import '../state/launch_gate_state.dart';
import '../state/saved_server_state.dart';
import '../state/settings/settings_nav.dart';
import '../state/software_state.dart';
import '../state/ws/ws_providers.dart';
import '../theme/ara_colors.dart';
import '../theme/ara_metrics.dart';

/// Gap 1 of ADR 0027: Standard's page under Simple Mode's Connect to your rig
/// card while there is no rig to work with ([standardShowsRigCard]). The page
/// stays as it was, edits and all, dimmed and out of reach; the bars around it
/// (devices, tabs, Emergency Stop) stay usable. The card goes by itself once
/// the link is back. In offline planning, × folds it into a bar, so the plan
/// can be made, and the bar's Connect opens it again. While the SBC is being
/// updated only the bar shows, and it says that.
class RigLinkCover extends ConsumerStatefulWidget {
  const RigLinkCover({super.key});

  @override
  ConsumerState<RigLinkCover> createState() => _RigLinkCoverState();
}

class _RigLinkCoverState extends ConsumerState<RigLinkCover> {
  bool _armed = false;
  bool _folded = false;

  bool _pageWorks(RigAway? away) {
    final host = ref.watch(activeServerProvider)?.hostname;
    return away == RigAway.updates ||
        ref.watch(
          boxSetupsProvider.select((all) => all[host]?.update ?? false),
        ) ||
        ref.watch(
          softwareProvider.select(
            (s) => s.putBack != null || s.read && s.trouble == null,
          ),
        );
  }

  @override
  Widget build(BuildContext context) {
    final offline = ref.watch(offlineModeProvider);
    final hasServer = ref.watch(activeServerProvider) != null;
    final state = ref.watch(wsConnectionStateProvider).value;
    final linkUp = ref.watch(serverLinkUpProvider);
    // Armed once the link was up, or its first try failed: never while a
    // fresh shell is still dialling.
    if (linkUp ||
        state == WsConnectionState.reconnecting ||
        state == WsConnectionState.disconnected) {
      _armed = true;
    }
    final away = ref.watch(rigAwayProvider);
    final shown = standardShowsRigCard(
      offline: offline,
      hasServer: hasServer,
      linkUp: linkUp,
      armed: _armed,
      leaving: away != null && away != RigAway.updates,
      takenOver: state == WsConnectionState.takenOver,
    );
    // The page that updates the SBC works without Ara Server, for as long as
    // AlpacaBridge answers there or an update has something to say.
    if (ref.watch(selectedTabIndexProvider) == kOptionsTabIndex &&
        ref.watch(selectedSettingsPanelProvider) == 'app.updates' &&
        _pageWorks(away)) {
      return const SizedBox.shrink();
    }
    // Folding is for offline planning only, and starts over each time.
    if (!shown || !offline) _folded = false;
    if (!shown) return const SizedBox.shrink();
    if (_folded || away == RigAway.updates) {
      return Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.all(AraSpace.s12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SimpleRigBar(
              key: const Key('rig-link-cover-bar'),
              onOpen: () => setState(() => _folded = false),
            ),
          ),
        ),
      );
    }
    return Stack(
      key: const Key('rig-link-cover'),
      fit: StackFit.expand,
      children: [
        // Holds every tap and scroll: the page under it waits for the rig.
        const ModalBarrier(color: AraColors.linkCoverDim, dismissible: false),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(AraSpace.s16),
            child: SimpleRigCard(
              onClose: offline ? () => setState(() => _folded = true) : null,
            ),
          ),
        ),
      ],
    );
  }
}
