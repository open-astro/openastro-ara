import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../state/equipment/mount_state.dart';
import '../../state/rig_prompts_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/friendly_error.dart';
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
    // Always a Stack, so the page under it keeps its state when it comes.
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        if (prompt != null)
          Positioned(
            top: 64,
            left: 12,
            right: 12,
            child: SafeArea(
              bottom: false,
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: _banner(context, prompt),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _banner(BuildContext context, RigPrompt prompt) {
    final l = context.l10n;
    final m = ref.watch(mountProvider).value;
    final (dec, alt) = m == null ? ('—', null) : mountPointsShort(m);
    final phone = MediaQuery.sizeOf(context).width < 600;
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
    return Material(
      key: const Key('home-connect-banner'),
      color: AraColors.bgPanel,
      elevation: 6,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: phone
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                spacing: 10,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 12,
                    children: [
                      icon,
                      Expanded(child: words),
                    ],
                  ),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: buttons,
                  ),
                ],
              )
            : Row(
                spacing: 12,
                children: [
                  icon,
                  Expanded(child: words),
                  ...buttons,
                ],
              ),
      ),
    );
  }
}
