import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../state/preflight/preflight_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/help_dialog.dart';
import '../../widgets/page_with_stop.dart';
import '../../widgets/preflight/pre_sleep_check.dart';
import 'phone_page.dart' show pageBar;
import 'simple_rig_storage.dart' show SimpleHostedText;

/// What the full UI shows and Simple Mode only links to (record 0027 rule 5),
/// each as a page over it: the pre-flight check, read anew each time it opens.
Future<void> openPreSleepPage(BuildContext context) {
  // Read earlier? Then not again from then: a person goes to bed on this.
  ProviderScope.containerOf(
    context,
    listen: false,
  ).invalidate(preflightChecklistProvider);
  return _open(context, (l) => l.preSleepTitle, [
    Builder(
      builder: (context) => Text(
        context.l10n.preSleepHint,
        style: kSimpleText.copyWith(color: AraColors.textSecondary),
      ),
    ),
    const SizedBox(height: AraSpace.s16),
    const PreSleepCheck(),
  ]);
}

/// The full UI's help window, as a page.
Future<void> openHelpPage(BuildContext context) =>
    _open(context, (l) => l.helpTitle, const [
      HelpBody(),
      SizedBox(height: AraSpace.s16),
      CopyDiagnosticsButton(),
    ]);

Future<void> _open(
  BuildContext context,
  String Function(AppLocalizations) title,
  List<Widget> children,
) => Navigator.of(context).push(
  AraPageRoute<void>(
    builder: (_) => Builder(builder: (context) => Scaffold(
      appBar: pageBar(
        context,
        title: title(context.l10n),
        AppBar(title: Text(title(context.l10n))),
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AraSpace.s16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: SimpleHostedText(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: children,
                ),
              ),
            ),
          ),
        ),
      ),
    )),
  ),
);
