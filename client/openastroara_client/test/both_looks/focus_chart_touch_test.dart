import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/features/feature_list.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// One dot of a focus run: its position and HFR, and the part of the run that
/// measured it.
typedef _Dot = ({int at, double hfr, String phase, bool kept});

_Dot _dot(int at, double hfr, {String phase = 'fine', bool kept = true}) =>
    (at: at, hfr: hfr, phase: phase, kept: kept);

/// A focus run in progress, as the rig answers for it.
Map<String, Object?> _run(List<_Dot> dots) => {
  '/api/v1/autofocus/state': {
    'state': 'running',
    'mode': 'classic',
    'phase': 'sweep',
    'trigger': 'manual',
    'total_steps': 9,
    'completed_steps': dots.length,
    'probes': [
      for (final (i, d) in dots.indexed)
        {'index': i + 1, 'phase': d.phase, 'position': d.at, 'hfr': d.hfr, 'stars': 40, 'kept': d.kept},
    ],
  },
};

/// The part of the chart that draws: a private widget of the chart library.
final _drawn = find.byWidgetPredicate((w) => '${w.runtimeType}' == 'LineChartLeaf');

/// What the label over the touched dot says, or null when there is none.
String? _label(WidgetTester tester) {
  final LineChartData data = (tester.widget(_drawn) as dynamic).data;
  return [
    for (final shown in data.showingTooltipIndicators)
      for (final item in data.lineTouchData.touchTooltipData.getTooltipItems(shown.showingSpots)) item!.text,
  ].firstOrNull;
}

final _three = [_dot(9800, 2.4), _dot(10000, 1.5), _dot(10200, 2.5)];
final _coarse = [for (final d in _three) _dot(d.at, d.hfr, phase: 'coarse')];

void main() {
  setUpAll(prepareLooks);

  // Simple held sideways draws its own curve, which takes no touch.
  for (final look in [Look.phone, Look.full]) {
    for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
      /// Focus with [first] on the chart and the pointer on the dot at 10000.
      Future<(FakeRig, Future<void> Function())> point(WidgetTester tester, List<_Dot> first) async {
        final rig = FakeRig(_run(first));
        final shell = await showLook(tester, look, rig);
        final way = look == Look.full ? ['Checklist', 'Smart Focus'] : ['section:focus'];
        expect(await follow(tester, look, Way(way, shows: 'HFR (px)')), isNull);
        await tester.ensureVisible(_drawn);
        await tester.pump();
        final box = tester.getRect(_drawn);
        final axis = tester.widget<LineChart>(find.byType(LineChart)).data;
        final dot = Offset(box.left + (10000 - axis.minX) / (axis.maxX - axis.minX) * box.width, box.center.dy);
        final pointer = await tester.createGesture(kind: kind);
        if (kind == PointerDeviceKind.mouse) {
          await pointer.addPointer(location: Offset.zero);
          await pointer.moveTo(dot);
        } else {
          await pointer.down(dot);
        }
        await tester.pump(const Duration(milliseconds: 200));
        return (rig, () async {
          kind == PointerDeviceKind.mouse ? await pointer.removePointer() : await pointer.up();
          await closeLook(tester, shell);
        });
      }

      Future<void> answer(WidgetTester tester, FakeRig rig, List<_Dot> dots) async {
        rig.answers.addAll(_run(dots));
        await tester.pump(const Duration(seconds: 3));
        await settle(tester);
      }

      for (final (what, before, after) in [
        ('the sweep starts again with one dot', _three, [_dot(10000, 1.6)]),
        ('the sweep takes over from the coarse search', _coarse, [..._coarse, _dot(9900, 1.8)]),
        ('a shot with too few stars adds a hollow dot', _three, [..._three, _dot(10300, 3, kept: false)]),
      ]) {
        testWidgets('${look.title}: the focus chart keeps drawing under a resting ${kind.name} when $what', (tester) async {
          final (rig, close) = await point(tester, before);
          expect(_label(tester), startsWith('10000 · HFR 1.50'));
          await answer(tester, rig, after);
          expect(tester.takeException(), isNull);
          await close();
        });
      }

      testWidgets('${look.title}: the focus chart under a resting ${kind.name} never labels a dot that is gone', (tester) async {
        final (rig, close) = await point(tester, _three);
        await answer(tester, rig, [_dot(9800, 2.2), _dot(10000, 1.3), _dot(10200, 2.3)]);
        expect(tester.takeException(), isNull);
        // A resting mouse reads the new dot; a held finger gets its label at the next touch.
        expect(_label(tester), kind == PointerDeviceKind.mouse ? '10000 · HFR 1.30' : isNull);
        await close();
      });

      testWidgets('${look.title}: the focus chart keeps its label under a resting ${kind.name} while the dots stay the same', (
        tester,
      ) async {
        final (rig, close) = await point(tester, _three);
        await answer(tester, rig, [..._three]);
        expect(_label(tester), '10000 · HFR 1.50');
        await close();
      });
    }
  }
}
