import 'package:flutter_test/flutter_test.dart';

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
