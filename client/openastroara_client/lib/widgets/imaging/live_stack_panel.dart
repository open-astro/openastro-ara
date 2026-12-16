import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../screens/simple/simple_live_stack_row.dart'
    show
        SimpleLiveStackReadout,
        simpleLiveStackReason,
        simpleLiveStackRowShown;
import '../../state/app_shell_state.dart';
import '../../state/imaging/capture_progress_state.dart';
import '../../state/imaging/live_view_state.dart';
import '../../state/settings/settings_nav.dart' show kLiveTabIndex;
import '../../state/simple_live_stack_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/friendly_error.dart';

/// The rig's Live Stack (#1787) on the full UI's Live tab, over the same
/// [simpleLiveStackProvider] as Simple Mode's Plan panel.

/// The rail's section: on or off, what the viewer shows, and Reset. The rig
/// owns the switch. Not drawn with no camera, or one the rig cannot stack and
/// the user can do nothing about.
class LiveStackPanel extends ConsumerWidget {
  const LiveStackPanel({super.key});

  /// The tabs stay built while another shows, and the rig must not be asked
  /// about a stack nobody sees (a Pi serves the pictures): without its ticker
  /// what is below stops watching and keeps what it has.
  @override
  Widget build(BuildContext context, WidgetRef ref) => TickerMode(
    enabled: _liveTabShows(ref),
    child: const _LiveStackControls(),
  );
}

bool _liveTabShows(WidgetRef ref) =>
    ref.watch(selectedTabIndexProvider) == kLiveTabIndex;

class _LiveStackControls extends ConsumerWidget {
  const _LiveStackControls();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(simpleLiveStackProvider);
    if (!simpleLiveStackRowShown(s)) return const SizedBox.shrink();
    final l10n = context.l10n;
    final stack = ref.read(simpleLiveStackProvider.notifier);
    final small = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary);
    final why = simpleLiveStackReason(
      l10n,
      s.status?.unsupported ?? s.status?.lastOutcome,
    );

    Future<void> run(Future<Object?> call, String failed) async {
      final messenger = ScaffoldMessenger.maybeOf(context);
      final e = await call;
      if (e == null) return;
      messenger?.showSnackBar(
        SnackBar(content: Text('$failed: ${failureReason(l10n, e)}')),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AraColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.simpleLiveStackTitle,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (s.supported)
                Semantics(
                  label: l10n.simpleLiveStackTitle,
                  child: Switch(
                    key: const Key('live-stack-switch'),
                    value: s.on,
                    onChanged: (on) => run(
                      stack.setOn(on),
                      on
                          ? l10n.simpleLiveStackCouldntStart
                          : l10n.simpleLiveStackCouldntStop,
                    ),
                  ),
                ),
            ],
          ),
          if (why != null) Text(why, style: small),
          if (s.on)
            Row(
              children: [
                Expanded(
                  child: SegmentedButton<SimpleLiveStackView>(
                    key: const Key('live-stack-view'),
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: SimpleLiveStackView.stack,
                        label: Text(l10n.simpleLiveStackViewStack),
                      ),
                      ButtonSegment(
                        value: SimpleLiveStackView.lastLight,
                        label: Text(l10n.simpleLiveStackViewLastLight),
                      ),
                    ],
                    selected: {s.view},
                    onSelectionChanged: (v) => stack.setView(v.single),
                  ),
                ),
                TextButton(
                  key: const Key('live-stack-reset'),
                  onPressed: () =>
                      run(stack.reset(), l10n.simpleLiveStackCouldntReset),
                  child: Text(l10n.simpleLiveStackReset),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// [viewer] with the stacked picture over it while the stack is on, chosen and
/// holds a frame, and no Live View runs.
class LiveStackViewer extends ConsumerWidget {
  const LiveStackViewer({super.key, required this.viewer});

  final Widget viewer;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Stack(
    fit: StackFit.expand,
    children: [
      viewer,
      TickerMode(enabled: _liveTabShows(ref), child: const _StackPicture()),
    ],
  );
}

class _StackPicture extends ConsumerWidget {
  const _StackPicture();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A photo of the user's own must not hide under the stack: the last frame
    // shows, until the stack is chosen again.
    ref.listen(captureProgressProvider.select((p) => p.isCapturing), (_, on) {
      if (on && simpleStackShown(ref.read(simpleLiveStackProvider))) {
        ref
            .read(simpleLiveStackProvider.notifier)
            .setView(SimpleLiveStackView.lastLight, keep: false);
      }
    });
    final s = ref.watch(simpleLiveStackProvider);
    if (!simpleStackShown(s) || ref.watch(liveViewControllerProvider)) {
      return const SizedBox.shrink();
    }
    return ColoredBox(
      color: AraColors.bgPanelAlt,
      child: Stack(
        fit: StackFit.expand,
        children: [
          InteractiveViewer(
            maxScale: 8,
            child: Image.memory(
              s.frame!.image,
              key: const Key('live-stack-frame'),
              fit: BoxFit.contain,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
          const Positioned(
            left: 0,
            right: 0,
            bottom: 12,
            child: IgnorePointer(child: Center(child: SimpleLiveStackReadout())),
          ),
        ],
      ),
    );
  }
}
