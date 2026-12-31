import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../screens/simple/companion_portrait_shell.dart'
    show simpleSideways, kSideBarWidth;
import '../../screens/simple/simple_shell.dart' show simpleRailScale;
import '../../state/equipment/mount_home_ask_state.dart';
import '../../state/equipment/mount_state.dart';
import '../../state/rig_prompts_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/friendly_error.dart';
import '../sky_atlas/over_sky.dart';
import 'mount_home_question.dart' show mountPointsShort;

/// Item L — right after the mount connects saying Home (its position then
/// unverified), a banner over whatever shows, in both looks, asks once: "Is
/// it at Home?" Yes confirms Home; Not sure closes it for this connection. It
/// never blocks: the page under it works. The Prompt module
/// ([RigPromptKind.mountHomeOnConnect]) says when it shows and runs its Yes
/// (ADR 0021); this widget only draws it. Self-contained: to drop it, remove
/// this widget from `ShellListeners` and the kind from the module.
class MountHomeConnectBanner extends ConsumerStatefulWidget {
  const MountHomeConnectBanner({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<MountHomeConnectBanner> createState() =>
      _MountHomeConnectBannerState();
}

class _MountHomeConnectBannerState
    extends ConsumerState<MountHomeConnectBanner> {
  bool _busy = false;
  String? _error;

  static const _minTap = Size(64, 44);

  Future<void> _yes(RigPrompt prompt) async {
    final l = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(rigPromptsProvider.notifier).confirmHome(prompt);
    } catch (e) {
      if (mounted) {
        _error = '${l.mountCouldntConfirmHome}: ${failureReason(l, e)}';
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final prompt = ref.watch(
      rigPromptsProvider.select(
        (open) => open
            .where((p) => p.kind == RigPromptKind.mountHomeOnConnect)
            .firstOrNull,
      ),
    );
    // A refused move asks the same thing, and has its own Stop: never both.
    final asked = ref.watch(mountHomeAskProvider.select((a) => a != null));
    final side = simpleSideways(context, ref);
    // Always a Stack, so the page under it keeps its state when it comes.
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        if (prompt != null && !asked)
          Positioned(
            top: 64,
            left: 12,
            // A phone held sideways has its bar with STOP down the right.
            right: side
                ? 12 + kSideBarWidth * simpleRailScale(context) + 8
                : 12,
            // Low as it is, it ends over the keyboard and scrolls.
            bottom: side ? 8 + MediaQuery.viewInsetsOf(context).bottom : null,
            child: SafeArea(
              bottom: side,
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: OverSky(child: _banner(context, prompt, side: side)),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _banner(
    BuildContext context,
    RigPrompt prompt, {
    required bool side,
  }) {
    final l = context.l10n;
    final m = ref.watch(mountProvider).value;
    final (dec, alt) = m == null ? ('—', null) : mountPointsShort(m);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    // Beside the sideways bar large words need the buttons' room too.
    final phone =
        MediaQuery.sizeOf(context).width < 600 || (side && scale > 1.3);
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Text(
          l.homeAskConnectTitle,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        Text(
          alt == null
              ? l.homeAskConnectBodyNoAlt(dec)
              : l.homeAskConnectBody(dec, alt),
          key: const Key('home-connect-body'),
          style: const TextStyle(
            fontSize: 13,
            color: AraColors.textSecondary,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        if (_error != null)
          Text(
            _error!,
            key: const Key('home-connect-error'),
            style: const TextStyle(fontSize: 13, color: AraColors.errorText),
          ),
      ],
    );
    final buttons = [
      FilledButton(
        key: const Key('home-connect-yes'),
        style: FilledButton.styleFrom(minimumSize: _minTap),
        onPressed: _busy ? null : () => _yes(prompt),
        child: Text(l.homeAskYes),
      ),
      TextButton(
        key: const Key('home-connect-not-sure'),
        style: TextButton.styleFrom(minimumSize: _minTap),
        onPressed: () => ref.read(rigPromptsProvider.notifier).close(prompt),
        child: Text(l.homeAskNotSure),
      ),
    ];
    const icon = Icon(Icons.home_outlined, color: AraColors.accentBusy);
    final asks = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        icon,
        Expanded(child: words),
      ],
    );
    final answers = Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 8,
      children: buttons,
    );
    Widget stacked(Widget top) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      children: [top, answers],
    );
    final card = phone
        ? stacked(asks)
        : Row(
            spacing: 12,
            children: [
              icon,
              Expanded(child: words),
              ...buttons,
            ],
          );
    return Material(
      key: const Key('home-connect-banner'),
      color: AraColors.bgPanel,
      elevation: 6,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: !side
            ? card
            : LayoutBuilder(
                // The words scroll and the buttons stay in view; over the
                // keyboard there is only room to scroll all of it.
                builder: (context, room) => phone && room.maxHeight > 110 * scale
                    ? stacked(
                        Flexible(child: SingleChildScrollView(child: asks)),
                      )
                    : SingleChildScrollView(child: card),
              ),
      ),
    );
  }
}
