import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Size;
import 'package:openastroara/features/feature_list.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// One app, two looks (ADR 0027): every feature in `feature_list.dart` really
/// opens in Simple, in Simple on a phone, and in Full. The real app runs over
/// a fake rig, and each way in is pressed as a person would press it. Simple
/// has one layout in two shapes, so it is walked again on a phone held sideways
/// and on a tablet held upright: no size of either shape misses a feature.
void main() {
  test('the TestHarness takes only the whole name of a test as proof', () {
    // Not written as tests here: the check on the pull request reads this file.
    final source = r'''
// 'a note' is no test
@Widgets('the alarm '
    "rings", (t) async {});
@('$size: it\'s shut', () {});
'''.replaceAll('@', 'test');
    expect(testNames(source), {'the alarm rings', r"$size: it's shut"});
  });

  setUpAll(prepareLooks);

  Entry entryOf(Feature f, Look look) => switch (look) {
    Look.simple => f.simple,
    Look.phone => f.phone,
    Look.full => f.full,
  };

  Future<void> opens(
    WidgetTester tester,
    Look look,
    String title,
    String feature,
    Way way, {
    Size? size,
  }) async {
    final shell = await showLook(tester, look, FakeRig(), size: size);
    final wrong = await follow(tester, look, way);
    final stop = stopInReach();
    await closeLook(tester, shell);
    if (wrong != null) {
      fail(
        '$title has no way to "$feature".\n$wrong\n'
        'Every feature must open in both looks. Bring it back, or if '
        'it moved, correct its line in lib/features/feature_list.dart.',
      );
    }
    expect(
      stop,
      isTrue,
      reason:
          '"$feature" opens in $title, but there is no '
          'Emergency Stop on the screen. Push the page with '
          'AraPageRoute (lib/widgets/page_with_stop.dart).',
    );
  }

  for (final look in Look.values) {
    for (final feature in features) {
      switch (entryOf(feature, look)) {
        case final Way way:
          testWidgets('${look.title}: ${feature.name}', (tester) async {
            await opens(tester, look, look.title, feature.name, way);
          });
        case ByItself(:final provenBy, test: final name):
          test('${look.title}: ${feature.name} has its test', () {
            final file = File(provenBy);
            expect(
              file.existsSync() ? testNames(file.readAsStringSync()) : <String>{},
              contains(name),
              reason:
                  '"${feature.name}" opens by itself in ${look.title}, and its '
                  'line in lib/features/feature_list.dart says this test '
                  'proves it:\n$provenBy: "$name"\nNo test there has exactly '
                  'this name. Write the whole name, without its group, as it '
                  'stands in the file.',
            );
          });
        case Gap() || Allowed():
          break;
      }
    }
  }

  for (final (shape, look, size) in const [
    ('Simple on a sideways phone', Look.phone, Size(844, 390)),
    ('Simple on an upright tablet', Look.simple, Size(820, 1180)),
  ]) {
    for (final feature in features) {
      if (entryOf(feature, look) case final Way way) {
        testWidgets('$shape: ${feature.name}', (tester) async {
          await opens(tester, look, shape, feature.name, way, size: size);
        });
      }
    }
  }
}
