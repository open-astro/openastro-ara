import 'package:material_ui/material_ui.dart';

import '../widgets/auto_flats_prompt_listener.dart';
import '../widgets/companion_resume_refresh_listener.dart';
import '../widgets/companion_time_offer_listener.dart';
import '../widgets/connection_policy_listener.dart';
import '../widgets/cooling_fan_prompt_listener.dart';
import '../widgets/equipment/mount_home_connect_banner.dart';
import '../widgets/equipment/mount_pointing_check.dart';
import '../widgets/guiding_assistant_tip_listener.dart';
import '../widgets/manual_filter_swap_listener.dart';
import '../widgets/monitor_trends_listener.dart';
import '../widgets/pending_profile_replay_listener.dart';
import '../widgets/plan_from_rig_listener.dart';
import '../widgets/preference_sync_listener.dart';
import '../widgets/preflight_checklist_listener.dart';
import '../widgets/rig_prompts_listener.dart';
import '../widgets/session_ended_summary_listener.dart';
import '../widgets/stop_mount_overlay.dart';
import '../widgets/time_sync_on_connect.dart';

/// The always-alive listeners every shell must host, whatever is showing —
/// moved out of AppShell unchanged so SimpleShell gets the same modals,
/// alarms and overlays.
class ShellListeners extends StatelessWidget {
  const ShellListeners({super.key, required this.child, this.quiet = false});

  final Widget child;

  /// Simple Mode: the listeners that only inform stay off screen (no popups).
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    // §27 — daemon-initiated connection-policy modals (takeover request /
    // session transferred) listen here, at the always-alive shell level.
    // §48 — the "capture calibration tonight?" prompt nests inside for the
    // same reason: it must fire no matter which tab is showing.
    return PlanFromRigListener(openWaiting: quiet, child: PendingProfileReplayListener(
      // §58.14 / #1138 — the bedtime card: the pre-sleep checklist, once per
      // night after dark with a sequence running, whatever tab is showing.
      child: PreflightChecklistListener(
        quiet: quiet,
        // §58.13 / #1138 — the morning card: a run that ended while nobody was
        // watching is summarised once on reconnect, whatever tab is showing.
        child: SessionEndedSummaryListener(
          quiet: quiet,
          // #1298 — the manual filter wheel's "install the X filter" prompt
          // must reach the user on whatever tab is showing.
          child: ManualFilterSwapListener(
            child: ConnectionPolicyListener(
              // §31.1 — push this device's clock on every transition into
              // connected (no-ops when the daemon already holds a fresh,
              // trustworthy sync).
              child: TimeSyncOnConnectListener(
                // §41.1 / §41.3 — Companion Mode only: the phone's location and
                // time offer, and the REST snapshot re-read on resume.
                child: CompanionTimeOfferListener(
                  child: CompanionResumeRefreshListener(
                    child: AutoFlatsPromptListener(
                      // §57 — the Stop Mount panic overlay surfaces over every
                      // tab while the daemon reports an autonomous slew.
                      child: StopMountListener(
                        quiet: quiet,
                        child: CoolingFanPromptListener(
                          quiet: quiet,
                          // #1644 — keeps multi-device preference sync alive.
                          child: PreferenceSyncListener(
                            // #1846 — the rig's live warnings over every tab;
                            // Simple Mode has them as pills.
                            child: MonitorTrendsListener(
                              // Item L — "Is the mount at Home?" once after
                              // it connects saying Home, in both looks.
                              child: MountHomeConnectBanner(
                              // The Guiding Assistant's tips (focus the
                              // guide scope…), once per run, in both looks.
                              child: GuidingAssistantTipListener(
                                child: quiet
                                    ? child
                                    : RigPromptsListener(
                                        child: MountPointingListener(
                                          child: child,
                                        ),
                                      ),
                              ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ));
  }
}
