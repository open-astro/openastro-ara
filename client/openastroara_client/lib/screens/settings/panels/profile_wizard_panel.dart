import 'package:material_ui/material_ui.dart';

import '../../../screens/wizard/wizard_shell.dart';
import '../../../theme/ara_colors.dart';
import '../../../widgets/page_with_stop.dart';

/// §37 Re-run profile wizard panel. 12h.2 wires the launcher — the wizard
/// shell itself already exists from Phase 12b.
class ProfileWizardPanel extends StatelessWidget {
  const ProfileWizardPanel({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Re-run profile wizard',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                'Sets up a new profile, step by step. To change this one, '
                'open Active profile → Manage profiles and tap its pencil.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: AraColors.textSecondary,
                ),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: () {
                  Navigator.of(context).push(
                    AraPageRoute(
                      builder: (_) => const WizardShell(),
                      fullscreenDialog: true,
                    ),
                  );
                },
                icon: const Icon(Icons.play_arrow),
                label: const Text('Open wizard'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
