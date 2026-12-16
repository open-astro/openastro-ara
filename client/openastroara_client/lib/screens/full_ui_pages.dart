import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/app_shell_state.dart';
import '../state/sequencer/create_imaging_run.dart';
import '../state/settings/settings_nav.dart';
import '../state/sky_atlas/tonight_sky_state.dart';
import '../widgets/page_with_stop.dart';
import 'album/sky_album_screen.dart';
import 'simple/simple_monitor_screen.dart';

// The pages the full UI shares with Simple Mode, and what each of their
// buttons opens here. [context] outlives the page: the shell's, or the root
// navigator's for a hit in the search.

/// Monitor over the full UI. The status bar under it has Emergency Stop, as on
/// every page here. A tile held opens the tab or the page that owns it.
void openFullMonitor(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  void tab(int index) =>
      container.read(selectedTabIndexProvider.notifier).select(index);
  void settings(String panel) {
    container.read(selectedSettingsPanelProvider.notifier).select(panel);
    tab(kOptionsTabIndex);
  }

  unawaited(
    Navigator.of(context).push(
      AraPageRoute<void>(
        builder: (page) => SimpleMonitorScreen(
          ownStop: false,
          onOpen: (to) {
            Navigator.of(page).pop();
            switch (to) {
              case MonitorDestination.queue:
                tab(kRunTabIndex);
              case MonitorDestination.sky:
                tab(kPlanningTabIndex);
              case MonitorDestination.guider || MonitorDestination.frameInfo:
                tab(kLiveTabIndex);
              case MonitorDestination.mount:
                settings('eq.mount');
              case MonitorDestination.safety:
                settings('eq.safety');
              case MonitorDestination.weather:
                settings('eq.weather');
              case MonitorDestination.camera:
                settings('eq.camera');
              case MonitorDestination.focuser:
                settings('eq.focuser');
            }
          },
        ),
      ),
    ),
  );
}

/// The Sky Album over the full UI. A card's action asks for the plan, as every
/// target does here. Cancel goes back to the album; a plan closes it and opens
/// the Sequence tab.
void openFullSkyAlbum(BuildContext context) {
  final messenger = ScaffoldMessenger.of(context);
  var busy = false;
  unawaited(
    Navigator.of(context).push(
      AraPageRoute<void>(
        builder: (_) => Consumer(
          builder: (page, ref, _) => SkyAlbumScreen(
            onImageTarget: (target, _) async {
              if (busy) return;
              busy = true;
              ImagingRunResult? result;
              var failed = false;
              try {
                result = await createImagingRun(
                  ref,
                  raDeg: target.raDeg,
                  decDeg: target.decDeg,
                  targetName: target.name,
                  remainingDarkHours: ref
                      .read(tonightSkyProvider)
                      .value
                      ?.where((o) => o.id == target.id)
                      .firstOrNull
                      ?.remainingHours,
                );
              } catch (e) {
                debugPrint('[album] create-run failed: $e');
                failed = true;
              }
              busy = false;
              if (result != null && !result.cancelled && page.mounted) {
                Navigator.of(page).pop();
              }
              showImagingRunFeedback(
                messenger,
                targetName: target.name,
                result: result,
                failed: failed,
              );
            },
          ),
        ),
      ),
    ),
  );
}
