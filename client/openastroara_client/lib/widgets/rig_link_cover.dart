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
import 'sky_atlas/over_sky.dart';

/// Gap 1 of ADR 0027: Standard's page ([child]) under Simple Mode's Connect to
/// your rig card while there is no rig to work with ([standardShowsRigCard]).
/// The page stays as it was, edits and all, dimmed and out of reach of the
/// pointer, the keyboard and a screen reader; the bars around it (devices,
/// tabs, Emergency Stop) stay usable. The card goes by itself once the link is
/// back. In offline planning, × folds it into a bar, so the plan can be made,
/// and the bar's Connect opens it again. While the SBC is being updated only
/// the bar shows, and it says that.
class RigLinkCover extends ConsumerStatefulWidget {
  const RigLinkCover({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<RigLinkCover> createState() => _RigLinkCoverState();
}

class _RigLinkCoverState extends ConsumerState<RigLinkCover> {
  bool _armed = false;
  bool _folded = false;
  bool _covered = false;

  // Has the keyboard as the card comes, so that no key of the page goes on to a
  // button: Tab goes on from here.
  final _here = FocusNode(debugLabel: 'RigLinkCover', skipTraversal: true);
  final _page = FocusNode(
    debugLabel: 'RigLinkCover page',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// What in the page had the keyboard as the card came.
  FocusNode? _left;

  @override
  void dispose() {
    _here.dispose();
    _page.dispose();
    super.dispose();
  }

  /// The card came or went: the page gives the keyboard up, and has it back
  /// unless the person took it to the bars meanwhile.
  void _moveKeyboard(bool covered) {
    if (covered == _covered) return;
    _covered = covered;
    final FocusNode? to;
    if (covered) {
      _left = _page.hasFocus ? FocusManager.instance.primaryFocus : null;
      to = _left == null ? null : _here;
    } else {
      to = _here.hasFocus ? _left : null;
      _left = null;
    }
    if (to == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && to!.context != null) to.requestFocus();
    });
  }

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
    final (:card, :covers) = _card();
    _moveKeyboard(covers);
    // Its own part for a screen reader: the card takes the page from it, not
    // the bars.
    return Semantics(
      container: true,
      child: Focus(
        focusNode: _here,
        includeSemantics: false,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Focus(
              focusNode: _page,
              includeSemantics: false,
              descendantsAreFocusable: !covers,
              child: widget.child,
            ),
            ?card,
          ],
        ),
      ),
    );
  }

  /// The card or its bar, if any, and whether it covers the page.
  ({Widget? card, bool covers}) _card() {
    const none = (card: null, covers: false);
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
      return none;
    }
    // Folding is for offline planning only, and starts over each time.
    if (!shown || !offline) _folded = false;
    if (!shown) return none;
    if (_folded || away == RigAway.updates) {
      final bar = Align(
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
      return (card: bar, covers: false);
    }
    final card = Stack(
      key: const Key('rig-link-cover'),
      fit: StackFit.expand,
      children: [
        // Holds every tap and scroll: the page under it waits for the rig.
        // On Linux the sky, a window of its own, hides for as long.
        const OverSky(
          child: ModalBarrier(color: AraColors.linkCoverDim, dismissible: false),
        ),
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
    return (card: card, covers: true);
  }
}
