import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/calibration/calibration_models.dart'
    show DarkLibraryState;
import 'package:openastroara/models/camera_status.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/screens/simple/simple_calibration.dart'
    show
        SimpleCalibrationTab,
        SimpleCalibrationTabNotifier,
        simpleCalibrationTabProvider;
import 'package:openastroara/screens/simple/simple_shell.dart';
import 'package:openastroara/services/simple_mode_prefs_service.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/calibration/calibration_state.dart'
    show DarkLibraryStatusNotifier, darkLibraryStatusProvider;
import 'package:openastroara/state/equipment/camera_state.dart';
import 'package:openastroara/state/server_state.dart'
    show discoveredServersProvider;
import 'package:openastroara/state/settings/settings_nav.dart'
    show kLiveTabIndex;
import 'package:openastroara/state/simple_calibration_state.dart'
    show simpleLibraryNeedProvider;
import 'package:openastroara/state/simple_mode_state.dart';
import 'package:openastroara/state/simple_preflight_state.dart'
    show SimpleModeScreen, simpleShowingProvider;

// #2038: Calibration's shutter names its job. The sideways bar has no room for
// that under it, so there a tooltip says it, and a screen reader hears it.

class _MemPrefs extends SimpleModePrefsService {
  @override
  Future<bool> load() async => true;
  @override
  Future<void> save(bool enabled) async {}
}

class _StartOnLive extends SelectedTabIndexNotifier {
  @override
  int build() => kLiveTabIndex;
}

class _DarksTab extends SimpleCalibrationTabNotifier {
  @override
  SimpleCalibrationTab build() => SimpleCalibrationTab.darks;
}

class _Camera extends CameraStatusNotifier {
  @override
  Future<CameraStatus?> build() async => CameraStatus.fromJson({
    'device_id': 'c',
    'name': 'ASI2600MM',
    'state': 'connected',
  });
}

/// A library with nothing on file: every exposure and the bias to build.
class _EmptyLibrary extends DarkLibraryStatusNotifier {
  @override
  Future<DarkLibraryState?> build() async => const DarkLibraryState(
    status: 'idle',
    totalCombinations: 0,
    completedCombinations: 0,
    generatedSequenceId: null,
    entries: [],
  );
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  List<Override> extra,
  Size size,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      companionPlatformProvider.overrideWithValue(
        size.height < 600 ? TargetPlatform.iOS : TargetPlatform.linux,
      ),
      simpleModePrefsProvider.overrideWithValue(_MemPrefs()),
      simpleModeFeaturePrefsProvider.overrideWithValue(_MemPrefs()),
      discoveredServersProvider.overrideWith(
        (ref) => const Stream<AraServer>.empty(),
      ),
      selectedTabIndexProvider.overrideWith(_StartOnLive.new),
      ...extra,
    ],
  );
  addTearDown(container.dispose);
  await container.read(simpleModeProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: const SimpleShell(planetarium: SizedBox(key: Key('sky'))),
      ),
    ),
  );
  await tester.pump();
  return container;
}

// The longest caption: the Library's, which names every exposure to shoot.
final _longJob = <Override>[
  cameraStatusProvider.overrideWith(_Camera.new),
  darkLibraryStatusProvider.overrideWith(_EmptyLibrary.new),
  simpleLibraryNeedProvider.overrideWithValue((
    exposures: [30, 60, 120, 300],
    gain: 100,
    offset: null,
    temperatureC: null,
  )),
  simpleCalibrationTabProvider.overrideWith(_DarksTab.new),
];

void main() {
  for (final size in const [Size(844, 390), Size(1100, 600), Size(1280, 900)]) {
    testWidgets('in the bar at $size the shutter of Calibration names its job in a tooltip and to a '
        'screen reader, not under it (#2038)', (tester) async {
      final handle = tester.ensureSemantics();
      final container = await _pump(tester, _longJob, size);
      final shutter = find.byKey(const Key('simple-shutter'));
      final bar = tester.getRect(find.byKey(const Key('companion-side-bar')));
      container.read(simpleShowingProvider.notifier).pick(SimpleModeScreen.calibration);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(const Key('companion-side-bar'))), bar);
      expect(find.byKey(const Key('simple-calibration-shutter-caption')), findsNothing);
      const job = 'Build 30 s · 1 min · 2 min · 5 min + bias';
      expect(
        tester.widget<Tooltip>(find.ancestor(of: shutter, matching: find.byType(Tooltip))).message,
        job,
      );
      expect(tester.getSemantics(shutter).label, job);
      expect(tester.takeException(), isNull);
      handle.dispose();
    });
  }
}
