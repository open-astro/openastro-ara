import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart' show FilterPlanStep;
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/screens/simple/phone_sheet.dart';
import 'package:openastroara/screens/simple/simple_live_stack_row.dart';
import 'package:openastroara/screens/simple/simple_preview_panel.dart';
import 'package:openastroara/state/simple_calibration_state.dart';
import 'package:openastroara/state/simple_run_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// Preview, Info and Calibration on a phone held sideways: what the panel is
/// for is in view without a scroll, and turning the phone loses nothing.

const _sideways = Size(844, 390);
const _upright = Size(390, 844);

const _matching = '/api/v1/calibration/sessions/night/matching-flats';
const _solvePath = '/api/v1/platesolve/frames/frame/solve';
const _darksPath = '/api/v1/calibration/dark-library/status';
const _stackPath = '/api/v1/equipment/camera/live-stack';

/// A guider that is connected and not guiding.
const _idleGuider = {
  '/api/v1/equipment/guider': {
    'device_id': 'guide',
    'name': 'OpenAstro Guider',
    'state': 'connected',
    'runtime': {'state': 'stopped'},
  },
};

const _plan = [
  FilterPlanStep(filterName: 'L', exposureSeconds: 60, frameCount: 9),
  FilterPlanStep(filterName: 'Ha', exposureSeconds: 180, frameCount: 9),
];

final _day = DateTime.utc(2026, 11, 10, 12).toIso8601String();

/// A night whose [filters] have so many flats each.
Map<String, Object?> _night(Map<String, int> filters) {
  final night = {
    'id': 'night',
    'target_name': 'Orion Nebula',
    'session_start_utc': _day,
    'session_end_utc': _day,
    'light_frame_count': 90,
    'matching_flats_available': !filters.containsValue(0),
    'filters_used': [
      for (final MapEntry(key: name, value: flats) in filters.entries)
        {
          'filter_name': name,
          'light_frame_count': 30,
          'matching_flat_frames': flats,
          if (flats > 0) 'matching_flats_newest_utc': _day,
        },
    ],
  };
  return {
    '/api/v1/calibration/sessions': {
      'items': [night],
      'has_more': false,
    },
    '/api/v1/calibration/sessions/night': night,
  };
}

final _library = {
  _darksPath: {
    'status': 'idle',
    'camera': 'ASI2600MC',
    'entries': [
      {
        'id': 'd',
        'exposure_seconds': 60,
        'gain': 100,
        'temperature_c': -10,
        'frame_count': 30,
        'captured_utc': DateTime.now().toUtc().toIso8601String(),
      },
    ],
    'bias_entries': <Object?>[],
  },
};

Map<String, Object?> _guideFiles({required bool built}) => {
  '/api/v1/equipment/guider/darklibrary/status': {
    'connected': true,
    'status': {
      'dark_library_exists': built,
      'defect_map_exists': built,
      'dark_library_loaded': built,
      'defect_map_loaded': false,
      if (built) 'dark_min_exposure_seconds_loaded': 1,
      if (built) 'dark_max_exposure_seconds_loaded': 5,
    },
  },
};

/// The calibration run Simple started, as the rig reports it.
class _Started extends SimpleCalibrationNotifier {
  @override
  SimpleCalibrationRun? build() => (sequenceId: 'cal', total: 48);
}

class _Running extends SimpleCalibrationRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => const SequenceRunStateInfo(
    sequenceId: 'cal',
    state: SequenceRunState.running,
    framesCaptured: 12,
  );
}

Future<ProviderContainer> _phone(
  WidgetTester tester,
  FakeRig rig, {
  Size size = _sideways,
  double text = 1,
  List<Object> overrides = const [],
}) {
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  return showLook(tester, Look.phone, rig, size: size, overrides: overrides);
}

Finder _key(String key) => find.byKey(Key(key));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key).first);
  await tester.pump();
  await tester.tap(_key(key).first);
  await settle(tester);
}

Future<void> _calibration(WidgetTester tester, [String? tab]) async {
  // With large text the bar scrolls: back to the menu button at its top.
  await tester.ensureVisible(_key('companion-menu-button'));
  await tester.pump();
  await tapInPhoneMenu(tester, 'companion-section-calibration');
  if (tab != null) await _tap(tester, 'simple-calibration-tab-$tab');
}

/// All of [what] is inside the open sheet, clear of the buttons at its foot.
void _expectWhole(WidgetTester tester, Finder what, {Finder? over}) {
  final sheet = tester.getRect(_key('phone-sheet'));
  final at = tester.getRect(what);
  final foot = over == null ? sheet.bottom : tester.getRect(over).top;
  final head = tester.getRect(_key('phone-sheet-title')).bottom;
  expect(at.top, greaterThanOrEqualTo(head), reason: '$what: $at in $sheet');
  expect(at.bottom, lessThanOrEqualTo(foot + 0.1), reason: '$what: $at in $sheet');
}

Future<void> _turn(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  await settle(tester);
}

void main() {
  setUpAll(prepareLooks);

  testWidgets('on a phone sideways every row of Preview shows without a scroll, with Main and Guide beside the name', (tester) async {
    final shell = await _phone(tester, FakeRig(_idleGuider));
    await _tap(tester, 'simple-settings');
    for (final id in ['simple-shots-single', 'simple-exposure', 'simple-gain', 'simple-filter', 'simple-offset-binning']) {
      _expectWhole(tester, _key(id));
      expect(tester.getSize(_key(id)).height, greaterThanOrEqualTo(44), reason: id);
    }
    final title = tester.getRect(_key('phone-sheet-title'));
    for (final id in ['main', 'guide']) {
      final pick = tester.getRect(_key('simple-preview-camera-$id'));
      expect(pick.center.dy, closeTo(title.center.dy, 2), reason: id);
      expect(pick.height, greaterThanOrEqualTo(44), reason: id);
    }

    await tester.tap(_key('simple-preview-camera-guide'));
    await settle(tester);
    expect(shell.read(previewCameraProvider), PreviewCamera.guide);
    expect(_key('simple-exposure'), findsNothing);
    _expectWhole(tester, _key('simple-guider-gain'));
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways Guide beside the name says why while the guider guides', (tester) async {
    final shell = await _phone(tester, FakeRig());
    await _tap(tester, 'simple-settings');
    final name = find.descendant(
      of: _key('simple-preview-camera-guide'),
      matching: find.byType(Text),
    );
    expect(name, findsOneWidget, reason: 'its name alone: no line of its own for why');
    final before = find.textContaining('uiding').evaluate().length;
    await tester.tap(_key('simple-preview-camera-guide'));
    await settle(tester);
    expect(shell.read(previewCameraProvider), PreviewCamera.main);
    expect(find.textContaining('uiding').evaluate().length, greaterThan(before));
    await closeLook(tester, shell);
  });

  testWidgets("on a phone sideways Preview's Loop is picked beside its name", (tester) async {
    final shell = await _phone(tester, FakeRig());
    await _tap(tester, 'simple-settings');
    await tester.tap(_key('simple-shots-loop'));
    await settle(tester);
    expect(shell.read(previewShotProvider), PreviewShot.loop);
    await closeLook(tester, shell);
  });

  for (final (row, open) in [('simple-filter', 'simple-wheel-android'), ('simple-offset-binning', 'simple-binning-2')]) {
    testWidgets('on a phone sideways what $row opens comes into view by itself', (tester) async {
      final shell = await _phone(tester, FakeRig());
      await _tap(tester, 'simple-settings');
      await tester.tap(_key(row));
      await settle(tester);
      _expectWhole(tester, _key(open));
      expect(_key(row).hitTestable(), findsOneWidget, reason: 'the row that folds it again');
      await closeLook(tester, shell);
    });
  }

  testWidgets("Preview's open rows and Calibration's picks stay when the phone turns", (tester) async {
    final shell = await _phone(
      tester,
      FakeRig({..._idleGuider, ..._night({'L': 30}), ..._library}),
      size: _upright,
    );
    shell.read(simpleRunPlanProvider.notifier).load(_plan);
    await _tap(tester, 'simple-settings');
    await _tap(tester, 'simple-offset-binning');
    for (final size in [_sideways, _upright]) {
      await _turn(tester, size);
      expect(_key('simple-offset'), findsOneWidget, reason: '$size');
    }

    await _calibration(tester, 'darks');
    await _tap(tester, 'simple-calibration-exposure-600');
    await _turn(tester, _sideways);
    expect(find.textContaining('10 min'), findsOneWidget, reason: 'the row says what is picked');
    await _tap(tester, 'simple-calibration-build');
    expect(tester.widget<FilterChip>(_key('simple-calibration-exposure-600')).selected, isTrue);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways Flats shows each filter and both buttons without a scroll', (tester) async {
    final rig = FakeRig(_night({'L': 30, 'Ha': 1, 'OIII': 0}));
    final shell = await _phone(tester, rig);
    await _calibration(tester);
    final shoot = _key('simple-calibration-shoot-flats');
    for (final id in ['tab-guide', 'light-sky', 'flat-L', 'flat-Ha', 'flat-OIII']) {
      _expectWhole(tester, _key('simple-calibration-$id'), over: shoot);
    }
    Finder inCell(String filter, String text) =>
        find.descendant(of: _key('simple-calibration-flat-$filter'), matching: find.text(text));
    expect(inCell('L', '30 flats'), findsOneWidget);
    expect(inCell('Ha', '1 flat'), findsOneWidget);
    expect(inCell('OIII', 'Missing'), findsOneWidget);

    await tester.tap(shoot);
    await settle(tester);
    expect((rig.sent[_matching]! as Map)['include_covered_filters'], isFalse);
    await tester.tap(_key('simple-calibration-reshoot-flats'));
    await settle(tester);
    expect((rig.sent[_matching]! as Map)['include_covered_filters'], isTrue);
    await closeLook(tester, shell);
  });

  for (final (way, size) in [('sideways', _sideways), ('upright', _upright)]) {
    testWidgets('on a phone $way Twilight sky says under the choice that the telescope will move', (tester) async {
      final shell = await _phone(tester, FakeRig(_night({'L': 30, 'OIII': 0})), size: size);
      await _calibration(tester);
      final note = find.textContaining('The telescope moves then');
      expect(note, findsNothing, reason: 'a panel moves nothing');
      await _tap(tester, 'simple-calibration-light-sky');
      expect(note.hitTestable(), findsOneWidget, reason: 'in view without a scroll');
      if (size == _sideways) {
        final (top, bottom) = (tester.getTopLeft(note).dy, tester.getBottomLeft(note).dy);
        expect(top, greaterThanOrEqualTo(tester.getBottomLeft(_key('simple-calibration-light-sky')).dy), reason: 'under the choice');
        expect(bottom, lessThanOrEqualTo(tester.getTopLeft(_key('simple-calibration-flat-L')).dy), reason: 'more filters would push it out of view');
      }
      await closeLook(tester, shell);
    });
  }

  for (final (way, size) in [('sideways', _sideways), ('upright', _upright)]) {
    testWidgets('on a phone $way Calibration stops its own run under the word Stop only, and shows its progress', (tester) async {
      final rig = FakeRig(_night({'L': 30, 'OIII': 0}));
      final shell = await _phone(tester, rig, size: size, overrides: [
        simpleCalibrationProvider.overrideWith(_Started.new),
        simpleCalibrationRunStateProvider.overrideWith(_Running.new),
      ]);
      await _calibration(tester);
      expect(find.text('Calibration frames · 12 of 48'), findsOneWidget);
      expect(_key('simple-calibration-shoot-flats'), findsNothing, reason: 'it would stop the run under another name');
      final stop = _key('simple-calibration-panel-stop');
      expect(find.descendant(of: stop, matching: find.text('Stop calibration')), findsOneWidget);
      await _tap(tester, 'simple-calibration-panel-stop');
      expect(rig.told, contains(contains('/cal/')));
      await closeLook(tester, shell);
    });
  }

  testWidgets('on a phone sideways Darks says what the plan needs, and opens what is on file and what to build', (tester) async {
    final shell = await _phone(tester, FakeRig({..._night({'L': 30}), ..._library}));
    shell.read(simpleRunPlanProvider.notifier).load(_plan);
    await _calibration(tester, 'darks');
    final build = _key('simple-calibration-build-library');
    _expectWhole(tester, _key('simple-calibration-library-cover'), over: build);
    _expectWhole(tester, _key('simple-calibration-on-file'), over: build);
    expect(find.text('Darks 1 · Bias 0'), findsOneWidget);
    expect(_key('simple-calibration-queue-library').hitTestable(), findsOneWidget);
    expect(_key('simple-calibration-exposure-60'), findsNothing);

    await _tap(tester, 'simple-calibration-on-file');
    expect(find.text('ASI2600MC · reused for months').hitTestable(), findsOneWidget);
    await _tap(tester, 'simple-calibration-on-file');
    await _tap(tester, 'simple-calibration-build');
    expect(_key('simple-calibration-exposure-60').hitTestable(), findsOneWidget);
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways the guide camera has each set on one card, and Delete still asks', (tester) async {
    final rig = FakeRig({..._idleGuider, ..._guideFiles(built: true)});
    final shell = await _phone(tester, rig);
    await _calibration(tester, 'guide');
    for (final id in ['darks-use-switch', 'build-darks', 'delete-darks', 'defects-use-switch']) {
      _expectWhole(tester, _key('simple-calibration-guide-$id'));
    }
    final told = rig.told.length;
    await tester.tap(_key('simple-calibration-guide-delete-darks'));
    await settle(tester);
    expect(find.text('Delete the dark library?'), findsOneWidget);
    expect(rig.told.length, told, reason: 'nothing is deleted before the answer');
    await closeLook(tester, shell);
  });

  testWidgets('on a phone sideways a solve shows all its figures, and the histogram makes room', (tester) async {
    final rig = FakeRig()
      ..replies[_solvePath] = const {
        'success': true,
        'ra': 5.588,
        'dec': -5.39,
        'orientation': 12.4,
        'pixel_scale': 1.55,
      };
    final shell = await _phone(tester, rig);
    await tapInPhoneMenu(tester, 'simple-info');
    await _tap(tester, 'simple-solve-frame');
    expect(find.textContaining('Solved'), findsOneWidget);
    final button = _key('simple-solve-frame');
    for (final figure in ['12.4°', '1.55″/px']) {
      _expectWhole(tester, find.text(figure), over: button);
    }
    expect(_key('simple-histogram').hitTestable(), findsNothing);
    await closeLook(tester, shell);
  });

  testWidgets('sideways Live Stack has its view and Reset on one line, only while it runs', (tester) async {
    final rig = FakeRig();
    final shell = await _phone(tester, rig);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: shell,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const Scaffold(
            body: Align(
              child: SizedBox(
                width: 300,
                child: PhoneLook(sideways: true, child: SimpleLiveStackRow()),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    expect(_key('simple-live-stack-switch'), findsWidgets);
    expect(_key('simple-live-stack-reset'), findsNothing);

    rig.answers[_stackPath] = {'enabled': true};
    await tester.tap(_key('simple-live-stack-switch').first);
    await settle(tester);
    expect(rig.told, contains('$_stackPath/start'));
    final reset = tester.getRect(_key('simple-live-stack-reset'));
    final last = tester.getRect(_key('simple-live-stack-view-last'));
    expect(reset.center.dy, closeTo(last.center.dy, 1));
    expect(reset.left - last.right, greaterThanOrEqualTo(8), reason: 'Reset empties the stack');
    await closeLook(tester, shell);
  });

  for (final (size, text) in const [
    (Size(667, 375), 1.0),
    (Size(800, 360), 1.0),
    (Size(956, 440), 1.0),
    (_sideways, 1.3),
    (_sideways, 2.0),
  ]) {
    testWidgets('Preview, Info and Calibration cut no word on a phone ${size.width.toInt()}x${size.height.toInt()} at ${text}x text', (tester) async {
      final shell = await _phone(
        tester,
        FakeRig({
          ..._idleGuider,
          ..._night({'Luminance': 30, 'Ha 3nm': 0, 'OIII 3nm': 0, 'SII': 0}),
          ..._library,
          ..._guideFiles(built: true),
        }),
        size: size,
        text: text,
      );
      shell.read(simpleRunPlanProvider.notifier).load(_plan);
      void whole(String where) {
        expect(tester.takeException(), isNull, reason: where);
        final words = find.descendant(of: _key('phone-sheet'), matching: find.byType(RichText));
        expect(words, findsWidgets, reason: where);
        for (final p in tester.renderObjectList<RenderParagraph>(words)) {
          final said = p.text.toPlainText();
          expect(p.didExceedMaxLines, isFalse, reason: '$where: $said');
          // No word is wider than the room its text got.
          expect(p.getMinIntrinsicWidth(double.infinity), lessThanOrEqualTo(p.size.width + 0.5), reason: '$where: $said');
        }
      }

      await _tap(tester, 'simple-settings');
      whole('Preview');
      await _tap(tester, 'simple-offset-binning');
      whole('Offset and binning');
      await _tap(tester, 'simple-preview-camera-guide');
      whole('Preview, Guide');
      await _tap(tester, 'simple-preview-camera-main');
      await _calibration(tester);
      for (final tab in ['flats', 'guide', 'darks']) {
        await _tap(tester, 'simple-calibration-tab-$tab');
        whole(tab);
      }
      await _tap(tester, 'simple-calibration-on-file');
      whole('on file');
      await _tap(tester, 'simple-calibration-on-file');
      await _tap(tester, 'simple-calibration-build');
      whole('to build');
      await _tap(tester, 'phone-sheet-close');
      await tester.ensureVisible(_key('companion-menu-button'));
      await tester.pump();
      await tapInPhoneMenu(tester, 'simple-info');
      whole('Info');
      await closeLook(tester, shell);
    });
  }
}
