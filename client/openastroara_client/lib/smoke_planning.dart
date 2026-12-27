import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'main.dart' show OpenAstroAraApp;
import 'screens/app_shell.dart';
import 'services/client_error_log.dart';
import 'services/profile_api.dart';
import 'services/profile_cache_service.dart';
import 'state/profile_cache_state.dart';
import 'state/settings/site_settings_state.dart';
import 'state/simple_mode_state.dart';

/// Whether this is the build that CI starts to see that the Linux app runs
/// (#1202, `scripts/linux-smoke.sh`), made with `--dart-define=ARA_SMOKE=true`.
const kSmokeBuild = bool.fromEnvironment('ARA_SMOKE');

/// The app as it opens for `--smoke-planning`: the Planning tab of the real
/// shell, over a made-up site, with no rig, no launch screens and so no search
/// of the network. The app people get does not contain it (`rootFor`).
class SmokePlanning extends StatelessWidget {
  const SmokePlanning({super.key, required this.errorLog});

  final ClientErrorLog errorLog;

  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [
      clientErrorLogProvider.overrideWithValue(errorLog),
      simpleModeActiveProvider.overrideWithValue(false),
      profileCacheServiceProvider.overrideWithValue(_MadeUpSite()),
    ],
    child: const OpenAstroAraApp(home: AppShell()),
  );
}

/// What this device knows of its last profile, which the sky starts on.
class _MadeUpSite extends ProfileCacheService {
  @override
  Future<Map<String, dynamic>> load() async => {
    'active_id': 'smoke',
    'profiles': [
      {'id': 'smoke', 'name': 'Smoke'},
    ],
    'sections': {
      'smoke': {
        'site': ProfileApi.siteSettingsToJson(
          const SiteSettings(
            siteName: 'Smoke',
            latitudeDeg: 40,
            longitudeDeg: 0,
            elevationM: 100,
            timeZone: 'UTC',
            useCustomHorizon: false,
            defaultHorizonAltitudeDeg: 20,
            bortleClass: 4,
            sqmMagPerArcsec2: 0,
            typicalSeeingArcsec: 2,
            twilightDefinition: TwilightDefinition.astronomical,
            maxSequenceRuntimeMin: 0,
            softWarningAltitudeDeg: 0,
            observerName: '',
            permanentPier: false,
          ),
        ),
      },
    },
  };
}
