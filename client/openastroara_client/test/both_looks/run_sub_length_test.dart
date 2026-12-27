import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/filter_set_state.dart';

import '../support/fake_section_rig.dart' show rigDefaults;
import 'fake_rig.dart';
import 'looks.dart';

/// Standard's Run tab right after the app starts: Tonight's Sky and the plan
/// chooser, which read the filters and the camera, were not open yet (#1532).
Map<String, Object?> _rig(double seconds) => {
  '/api/v1/profile/optics': {
    ...rigDefaults['optics']!,
    'focal_length_mm': 447,
    'pixel_size_um': 3.76,
    'aperture_mm': 91,
    'sensor_width_px': 6248,
    'sensor_height_px': 4176,
  },
  // Its own read noise: a typical camera's would call no sub too short.
  '/api/v1/profile/camera-electronics': {
    ...rigDefaults['camera-electronics']!,
    'read_noise_e': 3.5,
  },
  '/api/v1/profile/filter-set': {
    'filters': [
      {'name': 'L', 'kind': 'l', 'bandwidth_nm': 100},
      {'name': 'Ha', 'kind': 'ha', 'bandwidth_nm': 7},
    ],
  },
  '/api/v1/sequences/run': {
    'id': 'run',
    'name': 'Horsehead',
    'body': {
      r'$type':
          'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
      'Name': 'Horsehead',
      'Items': [
        {
          r'$type':
              'OpenAstroAra.Sequencer.SequenceItem.FilterWheel.SwitchFilter, OpenAstroAra.Sequencer',
          'Filter': {'_name': 'Ha', '_position': 1},
        },
        {
          r'$type':
              'OpenAstroAra.Sequencer.SequenceItem.Imaging.TakeExposure, OpenAstroAra.Sequencer',
          'ExposureTime': seconds,
          'ImageType': 'LIGHT',
        },
      ],
    },
  },
};

void main() {
  setUpAll(prepareLooks);

  testWidgets("in Standard the Run tab says after a start that a sub is too short, and Show and Apply mend it", (tester) async {
    // The default exposure of the rig: never the default's own line.
    final shell = await showLook(tester, Look.full, FakeRig(_rig(5)));
    expect(shell.read(filterSetProvider).value, isNull, reason: 'precondition');
    shell.read(selectedSequenceIdProvider.notifier).select('run');
    await settle(tester);
    await settle(tester);
    expect(
      find.text('Ha: 5 s is short for this sky and adds noise.').hitTestable(),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('sub-length-show')));
    await settle(tester);
    await tester.ensureVisible(find.text('Apply'));
    await tester.tap(find.text('Apply'));
    await settle(tester);
    expect(find.byKey(const Key('sub-length-strip')), findsNothing);
    await closeLook(tester, shell);
  });
}
