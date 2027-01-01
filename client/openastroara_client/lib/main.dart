import 'dart:async';
import 'dart:developer' as developer;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'l10n/l10n.dart';
import 'l10n_delegates.dart';
import 'state/app_locale_state.dart';

import 'app_version.dart';
import 'smoke_planning.dart';
import 'screens/app_shell.dart';
import 'screens/simple/simple_safety_alarm.dart';
import 'screens/simple/simple_shell.dart';
import 'state/simple_mode_state.dart';
import 'screens/first_run_screen.dart';
import 'screens/launch_profile_screen.dart';
import 'screens/offline_launch_screen.dart';
import 'util/app_licenses.dart';
import 'util/reduce_motion.dart';
import 'widgets/shutdown_window.dart';
import 'widgets/simple_snack_bar_messenger.dart';
import 'widgets/plan_offline_button.dart';
import 'services/client_error_handlers.dart';
import 'services/client_error_log.dart';
import 'util/perf_log.dart';
import 'services/window_mode.dart';
import 'state/client_gps_state.dart';
import 'state/album/album_art.dart';
import 'state/backup/backup_stream_state.dart';
import 'state/last_place_state.dart';
import 'state/launch_gate_state.dart';
import 'state/settings/migrated_sections.dart';
import 'state/sky_atlas/dso_catalog_state.dart';
import 'state/saved_server_state.dart';
import 'state/pending_profile_drafts_state.dart';
import 'theme/ara_theme.dart';
import 'widgets/sky_atlas/sky_slot.dart';
import 'widgets/flip_alert_layer.dart';
import 'widgets/resume_refresh_listener.dart';
import 'widgets/stop_under_windows.dart';
import 'widgets/window_observer.dart';
import 'widgets/night_filter.dart';
import 'widgets/newer_version.dart';
import 'widgets/night_hotkey.dart';
import 'widgets/sky_atlas/linux_planetarium_overlay.dart';
import 'widgets/adaptive_controls.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  startPerfLog();
  // #1111 — the client's own error log. Installed before runApp so the very
  // first build failure is on record; a debug app launched via `open` has
  // no stderr, and a release build would otherwise leave no trace at all.
  final errorLog = ClientErrorLog();
  ClientErrorHandlers.install(errorLog);
  unawaited(_noteLaunch(errorLog));
  registerAlbumArtLicenses();
  registerBundledAssetLicenses();
  runApp(rootFor(args, errorLog));
}

/// What the app starts with. [args] are the command line's, which the
/// desktop runners pass on; the two there are count in the smoke
/// build alone ([kSmokeBuild]). In every other build the check is a constant
/// `false`, so the compiler leaves it and [SmokePlanning] out.
@visibleForTesting
Widget rootFor(List<String> args, ClientErrorLog errorLog) =>
    kSmokeBuild && args.contains('--smoke-planning')
    ? SmokePlanning(
        errorLog: errorLog,
        alarm: args.contains('--smoke-alarm'),
      )
    : ProviderScope(
        overrides: [clientErrorLogProvider.overrideWithValue(errorLog)],
        child: const OpenAstroAraApp(),
      );

/// First entry of every run. The VM service URL is included when there is
/// one (debug/profile) — with it, a `flutter attach` or DevTools can reach a
/// debug app that was launched from Finder rather than a terminal.
Future<void> _noteLaunch(ClientErrorLog log) async {
  var vm = '';
  try {
    final info = await developer.Service.getInfo();
    if (info.serverUri != null) vm = ' vm service: ${info.serverUri}';
  } catch (_) {
    // Not available on this platform/mode — the launch line still lands.
  }
  await log.note('launch$vm');
}

/// The planetarium renders in the platform's native webview (`webview_all`), which
/// the OS tears down with the process — so there's no CEF/Chromium subprocess tree
/// to shut down on exit, and the app needs no exit-lifecycle hook.
///
/// Deliberately a [StatelessWidget] with nothing to watch (#1111): a rebuild
/// here rebuilds `MaterialApp` → `WidgetsApp` → Navigator with whatever theme
/// object it is handed, so the root must not depend on anything that changes
/// at runtime. Night mode is applied by [NightFilter] inside `builder`, the
/// hotkey by [NightHotkey] around `home`, and the GPS loop is kept alive from
/// `_RootRouter` with a listen, never a watch.
class OpenAstroAraApp extends StatelessWidget {
  /// [home] replaces the launch router; tests use it to put a plain page under
  /// the real root (theme, night filter, hotkey) without the router's providers.
  const OpenAstroAraApp({super.key, this.home});

  /// For tests and [SmokePlanning] only; the app people get always routes
  /// through `_RootRouter`.
  final Widget? home;

  @override
  Widget build(BuildContext context) {
    final app = MaterialApp(
      title: 'OpenAstro Ara',
      theme: araTheme,
      // The device's language where Ara has it (lib/l10n), English otherwise.
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      localeListResolutionCallback: appLocaleFor,
      // The diagonal DEBUG ribbon overlaps top-right app-bar actions (e.g. the
      // first-run Rescan button); it adds nothing for users, so hide it.
      debugShowCheckedModeBanner: false,
      showPerformanceOverlay: kAraPerf,
      // The Linux planetarium overlay subscribes to this so the native GTK
      // webview hides when a route is pushed over the shell (no-op elsewhere).
      navigatorObservers: [
        planetariumRouteObserver,
        popupOnTopObserver,
        windowObserver,
      ],
      // Up to ShutdownSystemEvents, which tells the system.
      onNavigationNotification: (_) => false,
      // Always the same widget type above the Navigator, on or off — see
      // NightFilter for why the Navigator's parent must never change.
      // The language pick overrides below MaterialApp, so a change never
      // rebuilds the root; with no pick the override keeps the device's.
      builder: (context, child) => ReduceMotionScope(
        child: NightFilter(
          child: Consumer(
            builder: (context, ref, _) => Localizations.override(
              context: context,
              locale: ref.watch(appLocaleProvider),
              // The safety alarm of either look, and Simple Mode's message
              // pills, over every screen; every snackbar there is a pill.
              child: SimpleScaffoldMessenger(
                child: ResumeRefreshListener(
                  child: SafetyAlarmLayer(
                    // Under the safety alarm, which has an Emergency Stop itself.
                    child: StopUnderWindows(
                      // Over the Navigator, in both shells.
                      child: FlipAlertLayer(
                        child: child ?? const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      home: KeepsFullSize(
        child: NightHotkey(child: home ?? const _RootRouter()),
      ),
    );
    return ShutdownSystemEvents(child: app);
  }
}

/// §30.1 launch sequence: FirstRunScreen (the network scan — no address is
/// stored, #1129; the last rig, kept by name, connects on its own, ALP-4890) →
/// the LaunchProfileScreen profile box (§30.2/§30.3; skipped on a session's
/// first entry when the rig has an active profile) → AppShell once the user
/// clicks [Image] or the launch gate passes on its own. "Plan offline"
/// (§2 — the client is a planning workstation, not a thin viewer) bypasses both
/// gates and enters the shell with no server for the session.
class _RootRouter extends ConsumerWidget {
  const _RootRouter();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Materialize the §44 backup-stream controller at the root so a
    // persisted-enabled stream resumes at launch without the user having to
    // open Settings → Storage first (listen, not watch — per-frame sync
    // counters must not rebuild the whole app).
    ref.listen(backupStreamProvider, (previous, next) {});
    // Native window title: "OpenAstro Ara 0.0.1a" — the runners' build-time
    // titles carry no version, so stamp it as soon as PackageInfo resolves.
    ref.listen(appDisplayVersionProvider, (previous, next) {
      final version = next.asData?.value;
      if (version != null) {
        unawaited(ref.read(windowModeProvider).setTitle('$kAppName $version'));
      }
    });
    // Materialize the DSO-catalog mirror sync (fetch-on-connect) at the root
    // so offline planning has the full catalog after any connected session.
    ref.listen(dsoCatalogSyncProvider, (previous, next) {});
    // §31 — keep the "GPS on this computer" loop alive for the app's lifetime
    // (a no-op while the pref is off). A LISTEN: it used to be a watch in the
    // app root, and every sync (busy on, busy off) rebuilt MaterialApp and
    // re-themed the whole tree (#1111).
    ref.listen(clientGpsProvider, (previous, next) {});
    // §2 / #1137 — apply profiles the wizard saved offline when a server connects.
    ref.listen(pendingProfileDraftReplayProvider, (previous, next) {});
    // #1137 — a different server mid-session re-arms the launch gate: the
    // profile box, the cache seed and the gear hydration belong to the old rig.
    ref.listen(launchGateRearmProvider, (previous, next) {});
    ref.listen(migratedSectionsResetProvider, (previous, next) {});
    // Each look opens where it was left, after a switch and a restart.
    ref.listen(lastPlaceProvider, (previous, next) {});
    // ALP-4890 — a relaunch enters on the rig's active profile.
    ref.listen(launchAutoEnterProvider, (previous, next) {});
    final saved = ref.watch(savedServersProvider);
    final gatePassed = ref.watch(profileGatePassedProvider);
    final offline = ref.watch(offlineModeProvider);
    // §30 — the shell's Launchpad action asks for the SERVER chooser, not just
    // the profile box: with servers saved the flow would otherwise resume one
    // step in, and "back to the launchpad" should mean screen one.
    final serverChooserRequested = ref.watch(serverChooserRequestedProvider);
    // ALP-4810 — the look this computer chose (a phone: Simple Mode) picks the shell.
    final shell = shellFor(simple: ref.watch(simpleModeActiveProvider));
    final Widget routed = saved.when(
      data: (servers) => offline
          // Offline still gets a profile step: pick which CACHED profile to
          // plan with (seeding the settings notifiers) before the shell.
          ? (gatePassed ? shell : const OfflineLaunchScreen())
          : servers.isEmpty || serverChooserRequested
          ? const FirstRunScreen()
          : gatePassed
          ? shell
          : const LaunchProfileScreen(),
      loading: () =>
          const Scaffold(body: Center(child: AdaptiveProgressIndicator())),
      error: (e, st) {
        // Log internal details for debug; UI shows a generic message so
        // exception text can't leak into the user-facing surface.
        developer.log(
          'Failed to load the session rig list',
          name: 'openastroara.saved_servers',
          error: e,
          stackTrace: st,
        );
        // A storage-read failure must not dead-end the app — offline planning
        // stays reachable from here too (§2: offline is never blocked).
        return Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Something went wrong starting up. Please try again.',
                  ),
                  const SizedBox(height: 12),
                  // Self-gated on a cached profile existing.
                  const PlanOfflineButton(),
                ],
              ),
            ),
          ),
        );
      },
    );
    // The launchpad (server connect + profile box) runs in a compact window;
    // the shell maximizes it. Derived from the WIDGET the router actually
    // chose — not a hand-copied predicate that could drift from the branches
    // above (review #846). Post-frame + idempotent, so it's a no-op until the
    // routed-to surface really changes.
    final inShell = isShell(routed);
    final windowMode = ref.read(windowModeProvider);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => windowMode.set(
        inShell ? WindowMode.workstation : WindowMode.launchpad,
      ),
    );
    // The app's one sky page loads under the launch screens, and moves into the
    // shell when it opens.
    if (inShell) return routed;
    return Stack(
      fit: StackFit.expand,
      children: [
        const ParkedSky(),
        NewerVersionOver(child: routed),
      ],
    );
  }
}

/// The shell the router shows once the launch gate passes: Simple Mode's
/// image-first shell or the full UI.
@visibleForTesting
Widget shellFor({required bool simple}) =>
    simple ? const SimpleShell() : const AppShell();

/// Whether [routed] is a shell (either one), which maximizes the window.
@visibleForTesting
bool isShell(Widget routed) => routed is AppShell || routed is SimpleShell;
