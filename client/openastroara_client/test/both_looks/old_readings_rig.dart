import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';

import 'fake_rig.dart';
import 'looks.dart';

/// How a reading gets old (#2502), for the tests of what the looks show then.

const _paths = {
  'camera': 'camera',
  'mount': 'telescope',
  'focuser': 'focuser',
  'filterwheel': 'filterwheel',
  'rotator': 'rotator',
  'flat': 'flatdevice',
  'weather': 'observingconditions',
  'safety': 'safetymonitor',
  'dome': 'dome',
  'guider': 'guider',
  'switch': 'switch',
};

/// How a reading gets old, and whether it is the link.
const howOld = [('with the link down', true), ('after four failed reads', false)];

String devicePath(String device) => '/api/v1/equipment/${_paths[device]}';

/// The fake rig's answers with other `runtime` values, by device.
Map<String, Object?> answersWith(Map<String, Map<String, Object?>> runtimes) {
  final all = rigAnswers();
  return {
    for (final MapEntry(key: device, value: runtime) in runtimes.entries)
      devicePath(device): {
        ...all[devicePath(device)]! as Map<String, Object?>,
        'runtime': {
          ...(all[devicePath(device)]! as Map)['runtime'] as Map<String, Object?>,
          ...runtime,
        },
      },
  };
}

/// What each window says while its reading is fresh, on [busyRig].
const deviceStates = {
  'camera': 'Cooler',
  'mount': 'Tracking',
  'focuser': 'Moving…',
  'filterwheel': 'Moving…',
  'rotator': 'Moving…',
  'flat': 'Moving…',
  'weather': 'Humidity',
  'safety': 'Safe',
  'dome': 'Moving…',
  'switch': 'Dew A',
};

/// Everything that can move does.
final busyRig = answersWith({
  'focuser': {'state': 'moving'},
  'filterwheel': {'state': 'moving'},
  'rotator': {'state': 'moving'},
  'flat': {'state': 'cover_moving'},
  'dome': {'state': 'slewing'},
  'camera': {'ccd_temperature': 5.0},
});

Finder deviceWindow(String device) => find.byKey(
  Key('simple-device-${const {'switch': 'switches'}[device] ?? device}'),
);

/// [device]'s window in Simple, its page in Standard.
Future<void> openDevice(
  WidgetTester tester,
  ProviderContainer shell,
  String device,
) async {
  shell.read(selectedSettingsPanelProvider.notifier).select('eq.$device');
  shell.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
  await settle(tester);
}

/// [time] passes, with the link's heartbeat.
Future<void> passTime(WidgetTester tester, RigLink link, Duration time) async {
  for (var s = 0; s < time.inSeconds; s += 5) {
    if (s % 20 == 0) link.send('heartbeat');
    await tester.pump(const Duration(seconds: 5));
  }
  await settle(tester);
}

/// The link drops, for longer than a line stays up at least.
Future<void> dropLink(WidgetTester tester, RigLink link) async {
  link.drop();
  await settle(tester);
  await tester.pump(const Duration(seconds: 3));
  await settle(tester);
}
