import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/simple_start_hour.dart';

import '../support/settings_values.dart';

/// The rules of the start hour (#2501), one line each. The site is unset, so a
/// night ends at 06:00.
void main() {
  DateTime at(int day, int hour, [int minute = 0]) => DateTime(2026, 12, day, hour, minute);
  final noon = at(16, 12);
  final dark = at(16, 18, 14);
  final nine = at(16, 21);
  final eleven = at(16, 23);
  const none = SimpleStartHour();
  final onRig = SimpleStartHour(onRig: nine);
  final picked = none.picked(nine, noon);

  for (final (name, got, rig, pick) in [
    ('a pick stays beside the hour on the rig', onRig.picked(eleven, noon), nine, (at: eleven, made: noon)),
    ('an hour the rig took is no pick any more', picked.written(nine, picked.pick), nine, null),
    ('a pick made during the write stays', none.picked(eleven, noon).written(nine, picked.pick), nine, (at: eleven, made: noon)),
    ('now stays a pick, as the rig has no step for it', onRig.picked(null, noon).written(null, (at: null, made: noon)), null, (at: null, made: noon)),
    ('a read of the same hour keeps the pick', onRig.picked(null, noon).readBack(nine, noon), nine, (at: null, made: noon)),
    ('a read of the same hour keeps its day', SimpleStartHour(onRig: at(17, 21)).readBack(nine, noon), at(17, 21), null),
    ('a read of another hour ends the pick', onRig.picked(null, noon).readBack(eleven, noon), eleven, null),
    ('a read of no hour ends the pick', onRig.picked(eleven, noon).readBack(null, noon), null, null),
    ('the hour on the rig goes on to the next list as its pick', onRig.forNextList(), null, (at: nine, made: nine)),
    ('a pick goes on to the next list', onRig.picked(null, noon).forNextList(), null, (at: null, made: noon)),
    ('a start ends the pick', onRig.picked(null, noon).started(), nine, null),
  ]) {
    test('start hour, what changes it: $name', () => expect((got.onRig, got.pick), (rig, pick)));
  }

  const site = TestSiteSettings();
  for (final (name, hour, now, lights, known, begins) in [
    ('nothing picked is dark', none, noon, true, true, SimpleStartsAt(dark)),
    ('nothing picked and no site is not known', none, noon, true, false, const SimpleDarkNotKnown()),
    ('nothing picked in the dark is now', none, at(16, 20), true, true, const SimpleStartsNow()),
    ('the hour on the rig comes before dark', onRig, noon, true, true, SimpleStartsAt(nine)),
    ('a pick comes before the hour on the rig', onRig.picked(eleven, noon), noon, true, true, SimpleStartsAt(eleven)),
    ('now needs no site', none.picked(null, noon), noon, true, false, const SimpleStartsNow()),
    ('an hour needs no site', picked, noon, true, false, SimpleStartsAt(nine)),
    ('an hour that passed is now', onRig, at(16, 22), true, true, const SimpleStartsNow()),
    ('an hour that passed is nothing after its night', onRig, at(17, 12), true, false, const SimpleDarkNotKnown()),
    ('a pick of now is nothing after its night', none.picked(null, noon), at(17, 12), true, false, const SimpleDarkNotKnown()),
    ('calibration frames alone need no dark', none, noon, false, true, const SimpleStartsNow()),
    ('calibration frames alone need no site', none, noon, false, false, const SimpleStartsNow()),
    ('calibration frames alone drop the dark of their targets', SimpleStartHour(onRig: dark), noon, false, true, const SimpleStartsNow()),
    ('calibration frames alone keep a picked hour', picked, noon, false, true, SimpleStartsAt(nine)),
    ('calibration frames alone keep a picked dark', none.picked(dark, noon), noon, false, true, SimpleStartsAt(dark)),
  ]) {
    test('start hour, when a start begins: $name', () {
      expect(
        hour.when(
          site: known ? site : null,
          dark: known && now.isBefore(dark) ? dark : null,
          now: now,
          lights: lights,
        ),
        begins,
      );
    });
  }
}
