import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../services/newest_version_api.dart';
import '../state/newer_version_state.dart';
import '../state/simple_messages_state.dart';
import '../theme/ara_colors.dart';
import '../theme/ara_metrics.dart';
import '../util/open_in_browser.dart';
import 'settings/editable_field.dart';

/// Opens [kDownloadPage] in the browser, or says its address.
Future<void> openDownloadPage(BuildContext context) async {
  final notify = userNotifier(context);
  final failed = context.l10n.boxPageFailed(kDownloadPage);
  if (!await openInBrowser(Uri.parse(kDownloadPage))) {
    notify(failed, error: true);
  }
}

/// Standard's word that a newer version of the app is out (#2399): a line of its
/// own under the top bar, so it covers nothing. Simple Mode has it among its
/// messages (`SimpleNewerVersion`).
class NewerVersionBar extends ConsumerWidget {
  const NewerVersionBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = ref.watch(newerVersionProvider);
    if (version == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    return Container(
      key: const Key('newer-version'),
      padding: const EdgeInsets.only(left: AraSpace.s16, right: AraSpace.s8),
      decoration: const BoxDecoration(
        color: AraColors.bgPanel,
        border: Border(bottom: BorderSide(color: AraColors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: AraSpace.s8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    l10n.newerVersionOut(version.display),
                    style: AraText.body.copyWith(
                      color: AraColors.textSecondary,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => unawaited(openDownloadPage(context)),
                  child: Text(l10n.newerVersionPage),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: l10n.pillsDismiss,
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => unawaited(
              ref.read(versionNewsProvider.notifier).close(version),
            ),
          ),
        ],
      ),
    );
  }
}

/// A launch screen under [NewerVersionBar], for both looks: with the rig off a
/// person may never come to a shell.
class NewerVersionOver extends ConsumerWidget {
  const NewerVersionOver({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shown = ref.watch(newerVersionProvider) != null;
    return Column(
      children: [
        if (shown)
          const Material(
            color: AraColors.bgPanel,
            child: SafeArea(bottom: false, child: NewerVersionBar()),
          ),
        // Keyed: the page keeps its state when the line comes and goes.
        Expanded(
          key: const ValueKey('page'),
          child: MediaQuery.removePadding(
            context: context,
            removeTop: shown,
            child: child,
          ),
        ),
      ],
    );
  }
}

/// Settings › Software & updates: whether the app asks for a newer version.
class NewerVersionSwitch extends ConsumerWidget {
  const NewerVersionSwitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final news = ref.watch(versionNewsProvider);
    return SettingsSwitchRow(
      key: const Key('newer-version-switch'),
      label: context.l10n.newerVersionSwitch,
      helpKey: 'app.newer_version',
      value: news?.on ?? true,
      onChanged: news == null
          ? null
          : (on) => unawaited(ref.read(versionNewsProvider.notifier).setOn(on)),
    );
  }
}
