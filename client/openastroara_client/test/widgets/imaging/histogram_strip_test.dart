import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/models/frame_histogram.dart';
import 'package:openastroara/state/imaging/last_frame_state.dart';
import 'package:openastroara/widgets/imaging/histogram_curve.dart';
import 'package:openastroara/widgets/imaging/histogram_strip.dart';

void main() {
  testWidgets('the last frame shows its curve over its numbers, at any width', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        frameHistogramProvider.overrideWith(
          (ref, id) async => FrameHistogram.fromJson({
            'bins': [0, 4, 100, 9, 1],
            'median': 880,
          }),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: Align(
              child: SizedBox(width: 240, child: HistogramStrip()),
            ),
          ),
        ),
      ),
    );
    expect(find.byType(HistogramCurve), findsNothing, reason: 'no frame yet');
    container.read(lastCapturedFrameIdProvider.notifier).set('f1');
    await tester.pumpAndSettle();
    final curve = find.byType(HistogramCurve);
    expect(tester.widget<HistogramCurve>(curve).bins, [0, 4, 100, 9, 1]);
    expect(tester.getSize(curve).height, 48);
    expect(
      tester.getBottomLeft(curve).dy,
      lessThan(tester.getTopLeft(find.text('880.00')).dy),
    );
  });
}
