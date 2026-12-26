import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_version.dart';
import '../l10n/l10n.dart';
import '../theme/ara_colors.dart';
import '../version/ara_version.dart';

/// A short warning when the server and this app come from different X.Y release
/// lines (#2093): which of the two is the older one, and what to update. It
/// never blocks anything. With the number of a test build it only says that they
/// differ ([AraVersion.isTestBuild]). Nothing shows when [serverVersion] is
/// missing or not an Ara version (an old daemon reports `1.0.0.0`). The app's
/// side is [appVersionProvider] ([kAraAppVersion]).
class VersionMismatchWarning extends ConsumerWidget {
  const VersionMismatchWarning({
    super.key,
    required this.serverVersion,
    this.onlyOldApp = false,
  });

  /// The server's version as it reports it, e.g. `1.0.0-beta.1`.
  final String? serverVersion;

  /// On the page that updates the SBC: that one says itself what the SBC lacks.
  final bool onlyOldApp;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pair = mismatchedVersions(ref.watch(appVersionProvider), serverVersion);
    if (pair == null) {
      return const SizedBox.shrink();
    }
    final (:app, :server) = pair;
    final l10n = context.l10n;
    final text = app.isTestBuild || server.isTestBuild
        ? (onlyOldApp
              ? null
              : l10n.versionTestBuild(server.display, app.display))
        : app.olderLineThan(server)
        ? l10n.versionAppOlder(app.display, server.display)
        : onlyOldApp
        ? null
        : l10n.versionServerOlder(server.display, app.display);
    return text == null ? const SizedBox.shrink() : _Warning(text: text);
  }
}

class _Warning extends StatelessWidget {
  const _Warning({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const Key('version-mismatch-warning'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 16,
            color: AraColors.accentWarning,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: AraColors.accentWarning),
            ),
          ),
        ],
      ),
    );
  }
}
