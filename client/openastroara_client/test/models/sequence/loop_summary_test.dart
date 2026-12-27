import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/loop_summary.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/rig_capabilities.dart';

/// The run the planner builds for "Narrowband · Ha / OIII": a target block
/// (Loop 1 + until above horizon) holding Ha and OIII imaging loops.
Map<String, dynamic> _run() => buildImagingRunBody(
  raDeg: 10.1,
  decDeg: 41.7,
  targetName: 'NGC0205',
  exposureSeconds: 310,
  frameCount: 56,
  autofocusEveryNExposures: 23,
  startGuiding: true,
  ditherEveryNExposures: 1,
  filterPlan: const [
    FilterPlanStep(filterName: 'Ha', exposureSeconds: 310, frameCount: 56),
    FilterPlanStep(filterName: 'OIII', exposureSeconds: 310, frameCount: 56),
  ],
);

// Searches BELOW [n]: the run's root container shares the target's name.
Map<String, dynamic> _find(Map<String, dynamic> n, String name) {
  for (final c in childrenOf(n)) {
    final hit = _findOrNull(c, name);
    if (hit != null) return hit;
  }
  throw StateError('no $name');
}

Map<String, dynamic>? _findOrNull(Map<String, dynamic> n, String name) {
  if (n['Name'] == name) return n;
  for (final c in childrenOf(n)) {
    final hit = _findOrNull(c, name);
    if (hit != null) return hit;
  }
  return null;
}

void main() {
  test('an imaging loop says how many frames, how long and what fires', () {
    final ha = summarizeContainer(_find(_run(), 'Ha Imaging'));
    expect(ha.iterations, 56);
    expect(ha.exposuresPerPass, 1);
    expect(ha.totalFrames, 56);
    expect(ha.loopChip, '× 56 · 5.2 min · ≈ 4.8 h');
    // The flip is the target's, on the group that holds both filter loops.
    expect(ha.triggerChip, 'AF every 23 · dither every 1');
    final group = summarizeContainer(_find(_run(), 'Imaging'));
    expect(group.triggerChip, 'meridian flip if Auto flip is on');
    expect(group.loopChip, isNull, reason: 'the group runs once');
    expect(summarizeContainer(_find(_run(), 'OIII Imaging')).triggerChip, 'AF every 23 · dither every 1');
  });

  // #1195 — an unguided rig's loop carries the re-centre trigger; the note names
  // the threshold rather than falling back to the catalog label.
  test('a Center After Drift trigger summarises as its threshold', () {
    final run = buildImagingRunBody(
      raDeg: 83.8,
      decDeg: -5.4,
      targetName: 'M42',
      exposureSeconds: 60,
      frameCount: 10,
      rig: const RigCapabilities(focuser: true, filterWheel: true),
    );
    final loop = summarizeContainer(_find(run, 'Imaging'));
    expect(loop.triggerNotes, contains('re-centre past 10′'));
    expect(loop.triggerNotes, isNot(contains('Center After Drift')));
  });

  test('a target block loops once: no × chip, its horizon end is named', () {
    final block = summarizeContainer(_find(_run(), 'NGC0205'));
    // Loop 1 + horizon: a lone horizon condition would re-slew and re-image
    // the whole block until the target set (imaging_run_body.dart).
    expect(block.iterations, 1);
    expect(block.loopChip, isNull, reason: '"× 1" says nothing a user needs');
    expect(block.conditionChip, 'while above horizon');
    expect(
      block.exposuresPerPass,
      0,
      reason: 'the slew is NOT inside the frame loop',
    );
  });

  test(
    'the Take Exposure line names its loop, the frame count and the cadence',
    () {
      final ha = _find(_run(), 'Ha Imaging');
      expect(
        exposureRepeatLine(ha),
        'Repeats 56× in Ha Imaging (≈ 4.8 h) · AF every 23 · dither every 1',
      );
    },
  );

  // The target's one flip trigger sits on the group above the filter loops. A
  // loop that seemed to have no flip would invite a second trigger.
  test('the Take Exposure line names a meridian flip carried by a container above its loop', () {
    final run = _run();
    final block = _find(run, 'NGC0205');
    final group = _find(run, 'Imaging');
    final ha = _find(run, 'Ha Imaging');
    expect(
      exposureRepeatLine(ha, ancestors: [run, block, group]),
      'Repeats 56× in Ha Imaging (≈ 4.8 h) · AF every 23 · dither every 1 · meridian flip if Auto flip is on',
    );
    expect(exposureRepeatLine(ha, ancestors: [run, block]), isNot(contains('meridian flip')),
        reason: 'no flip above: none is named');
    // A single loop carries the flip itself: named once.
    final single = buildImagingRunBody(raDeg: 1, decDeg: 2, targetName: 'M42', exposureSeconds: 60, frameCount: 10);
    final loop = _find(single, 'Imaging');
    expect(
      'meridian flip'.allMatches(exposureRepeatLine(loop, ancestors: [single, _find(single, 'M42')])!),
      hasLength(1),
    );
  });

  test('short exposures read in seconds, long totals in hours', () {
    expect(formatSeconds(30), '30 s');
    expect(formatSeconds(300), '5 min');
    expect(formatSeconds(310), '5.2 min');
    expect(formatDuration(const Duration(seconds: 4)), '4 s',
        reason: 'a short test loop must not read "≈ 0 min"');
    expect(formatDuration(const Duration(minutes: 25)), '25 min');
    expect(formatDuration(const Duration(minutes: 289)), '4.8 h');
  });

  test('time conditions keep their seconds', () {
    String note(String type, Map<String, dynamic> fields) =>
        summarizeContainer({
          'Conditions': [
            {r'$type': 'OpenAstroAra.Sequencer.Conditions.$type, '
                'OpenAstroAra.Sequencer', ...fields},
          ],
        }).conditionNotes.single;

    expect(note('TimeSpanCondition', {'Hours': 0, 'Minutes': 0, 'Seconds': 30}),
        'for 30s', reason: 'a 30 s span must not read "for 0m"');
    expect(note('TimeSpanCondition', {'Hours': 1, 'Minutes': 30, 'Seconds': 0}),
        'for 1h 30m');
    expect(note('TimeSpanCondition', {'Hours': 0, 'Minutes': 2, 'Seconds': 15}),
        'for 2m 15s');
    expect(note('TimeCondition', {'Hours': 22, 'Minutes': 5, 'Seconds': 0}),
        'until 22:05');
    expect(note('TimeCondition', {'Hours': 22, 'Minutes': 5, 'Seconds': 9}),
        'until 22:05:09');
  });

  test('the two safety loops say what they wait on', () {
    for (final (type, words) in [
      ('SafetyMonitorCondition', 'while safe'),
      ('LoopWhileUnsafe', 'while unsafe'),
    ]) {
      final block = summarizeContainer({
        'Conditions': [
          {r'$type': 'OpenAstroAra.Sequencer.Conditions.$type, OpenAstroAra.Sequencer'},
        ],
      });
      expect(block.conditionNotes, [words]);
    }
  });
}
