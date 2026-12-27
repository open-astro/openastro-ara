import 'dart:io';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/guiding/frame_guiding.dart';
import 'package:openastroara/models/guiding_assistant.dart';
import 'package:openastroara/screens/simple/simple_mount_controls.dart';
import 'package:openastroara/screens/simple/simple_plan_sideways.dart';
import 'package:openastroara/screens/simple/simple_preview_panel.dart';
import 'package:openastroara/screens/wizard/screens/screen_data_and_review.dart';
import 'package:openastroara/services/refusal.dart' show Refusal, RefusalCause;
import 'package:openastroara/services/storage_devices_api.dart';
import 'package:openastroara/state/polar_align/polar_align_routine_state.dart' show polarKnobText;
import 'package:openastroara/util/friendly_error.dart';
import 'package:openastroara/widgets/equipment/switch_port_layout.dart';
import 'package:openastroara/widgets/guider/frame_guiding_lines.dart';
import 'package:openastroara/widgets/guider/guide_darks_view.dart';
import 'package:openastroara/widgets/guider/guide_suggestion_text.dart';
import 'package:openastroara/widgets/stats/guide_stats_charts.dart';

/// Where every figure a person reads has the language's decimal sign: all of Simple, and what both looks share with
/// texts in Portuguese. The pages of Standard that are still English keep their point.
const _files = [
  'lib/screens/simple',
  'lib/screens/stats',
  'lib/screens/tabs/imaging_tab.dart',
  'lib/screens/library',
  'lib/screens/settings/panels/equipment_rotator_panel.dart',
  'lib/widgets/guider',
  'lib/widgets/equipment',
  'lib/widgets/focus',
  'lib/widgets/library',
  'lib/widgets/support',
  'lib/util/friendly_error.dart',
  'lib/models/guider_status.dart',
  'lib/state/rotation',
  'lib/services/storage_devices_api.dart',
  'lib/widgets/imaging/capture_progress_card.dart',
  'lib/widgets/imaging/exposure_controls_panel.dart',
  'lib/widgets/imaging/exposure_timer_banner.dart',
  'lib/widgets/imaging/solve_panel.dart',
  'lib/widgets/imaging/polar_advanced_row.dart',
  'lib/widgets/imaging/polar_align_panel.dart',
  'lib/state/polar_align/polar_align_routine_state.dart',
  'lib/widgets/sky_atlas/optimal_sub_calculator_dialog.dart',
  'lib/widgets/sky_atlas/rotation_assist_panel.dart',
  'lib/widgets/sky_atlas/rotation_overlay.dart',
  'lib/widgets/sky_atlas/target_why.dart',
  'lib/widgets/stats/guide_stats_charts.dart',
  'lib/widgets/stats/guiding_night_section.dart',
];

void main() {
  test('no figure in Simple is written with a fixed decimal point (#1751)', () {
    // Zero decimals have no point. `l10n-ok` marks one nobody reads: a value the code reads back, or one for the rig.
    final figure = RegExp(r'\.toStringAs(Fixed|Precision)\((?!\s*0\s*\))');
    // The guiding strip writes its figures with a point, for both looks.
    final guiding = RegExp(r'(?<!decimalSign\()GuidingStrip\.fmt\(');
    final fixed = [
      for (final path in _files)
        for (final file in FileSystemEntity.isDirectorySync(path)
            ? Directory(path).listSync(recursive: true).whereType<File>()
            : [File(path)])
          if (file.path.endsWith('.dart'))
            for (final (i, line) in file.readAsLinesSync().indexed)
              if ((figure.hasMatch(line) || guiding.hasMatch(line)) && !line.contains('l10n-ok'))
                '${file.path}:${i + 1} ${line.trim()}',
    ];
    expect(fixed, isEmpty, reason: 'Show a figure with l10n.decimal(value, digits).');
  });

  test('the figures of the shared helpers have a comma in Brazilian Portuguese and a point in English (#1751)', () {
    String refusal(AppLocalizations l, RefusalCause cause, Map<String, dynamic> parameters) =>
        failureReason(l, Refusal(cause: cause, reason: 'x', detail: 'x', parameters: parameters));
    List<String> figures(AppLocalizations l) => [
      simpleSeparation(l, 2.44),
      simpleSeparation(l, 90),
      simpleMemory(l, 1610612736),
      simpleFree(l, 5583457485),
      sideSecondsText(l, 0.5),
      formatExposure(l, const Duration(milliseconds: 500)),
      formatNumber(l, 31.2),
      formatDuration(l, const Duration(milliseconds: 500)),
      formatBytes(l, 1610612736),
      formatSwitchValue(l, 12.5),
      const StorageDevice(
        path: '/dev/sda1',
        removable: true,
        isSystemDisk: false,
        isAraStore: false,
        sizeBytes: 1500000000,
      ).sizeText(l),
      guideDarksRange(l, 500, 4000),
      polarKnobText(l, 0.5),
      for (final s in const GuidingAssistantRecommendations(
        exposureSec: 1.5,
        exposureMaxSec: 2.5,
        minMoveRaPx: 0.15,
        minMoveDecPx: 0.2,
      ).suggestions)
        guideSuggestionValue(l, s),
      GuideTimelinePainter.marks(l, 0.5, '″').first.$2,
      const GuiderStatus(
        name: 'Guider',
        connectionState: GuiderConnectionState.connected,
        runtimeState: GuiderRuntimeState.calibrating,
        calibrationDirection: 'N',
        calibrationDistancePx: 11.9,
        calibrationTargetPx: 25.5,
      ).calibrationText(l)!,
      frameGuidingLines(l, const FrameGuiding(raRms: 0.41, decRms: 0.52, totalRms: 0.66, peak: 1.25)).first,
      refusal(l, RefusalCause.aboveClearanceLimit, {'altitude_deg': 81.25, 'limit_deg': 80.5}),
      refusal(l, RefusalCause.storageFull, {'free_gb': 1.5}),
      refusal(l, RefusalCause.counterweightLimit, {
        'hour_angle_hours': 1.5,
        'counterweight_angle_deg': 20,
        'limit_deg': 15,
      }),
    ];
    final en = figures(lookupAppLocalizations(const Locale('en')));
    final pt = figures(lookupAppLocalizations(const Locale('pt', 'BR')));
    for (final (i, english) in en.indexed) {
      expect(english, contains(RegExp(r'\d\.\d')), reason: '$i');
      expect(english, isNot(contains(RegExp(r'\d,\d'))), reason: '$i');
      expect(pt[i], contains(RegExp(r'\d,\d')), reason: '$i');
      expect(pt[i], isNot(contains(RegExp(r'\d\.\d'))), reason: '$i');
    }
  });
}
