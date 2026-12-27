import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
// The draft's own bags share names with the profile sections shown here.
import '../../../models/profile_draft.dart'
    show ClearableField, EquipmentSlots, MeridianFlipBehavior;
import '../../../util/frame_naming.dart';
import '../../../util/friendly_error.dart';
import '../../../state/imaging/exposure_state.dart' show FrameKind;
import '../../../state/settings/plate_solve_settings_state.dart';
import '../../../state/settings/rig_setup_state.dart';
import '../../../state/settings/safety_policies_state.dart';
import '../../../state/settings/site_settings_state.dart';
import '../../../state/settings/storage_settings_state.dart';
import '../../../state/sky_atlas/data_manager_state.dart';
import '../../../state/sky_atlas/tonight_sky_state.dart' show clockProvider;
import '../../../models/solver_recommendation.dart';
import '../../../state/wizard_state.dart';
import '../../../theme/ara_colors.dart';
import '../wizard_form_kit.dart';
import '../wizard_review_values.dart';
import '../wizard_save.dart';
import '../../../widgets/adaptive_controls.dart';

/// Human-readable size for a package (`1.2 GB`, `340.0 MB`, `1.5 KB`). One
/// decimal place for every scaled unit (KB/MB/GB) so sizes round consistently —
/// raw bytes stay whole. A non-positive size (a malformed/absent server value)
/// floors to `0 B` rather than rendering a nonsensical negative.
String formatBytes(AppLocalizations l, int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes >= 1 << 30) return '${l.decimal(bytes / (1 << 30), 1)} GB';
  if (bytes >= 1 << 20) return '${l.decimal(bytes / (1 << 20), 1)} MB';
  if (bytes >= 1 << 10) return '${l.decimal(bytes / (1 << 10), 1)} KB';
  return '$bytes B';
}

// ── Screen 17 — Review + Save ────────────────────────────────────────────────

/// Format a double for display without floating-point noise: round to
/// [decimals] places then strip trailing zeros (`51.50000001` → `51.5`,
/// `45.0` → `45`). Used for every inline numeric field so a GPS- or
/// user-typed value never renders as `31.200000000000003`.
String formatNumber(AppLocalizations l, double v, {int decimals = 4}) {
  var s = v.toStringAsFixed(decimals);
  if (s.contains('.')) {
    s = s.replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
  }
  return l.decimalSign(s);
}

/// A duration as the user thinks of it: whole minutes when it divides evenly
/// (`5 min`), otherwise seconds (`90 s`, `0.5 s`).
String formatDuration(AppLocalizations l, Duration d) {
  final s = d.inSeconds;
  if (s >= 60 && d == Duration(minutes: d.inMinutes)) {
    return '${d.inMinutes} min';
  }
  return '${formatNumber(l, d.inMilliseconds / 1000, decimals: 3)} s';
}

/// A degrees value with the unit appended (`31.2°`).
String _deg(AppLocalizations l, double v) => '${formatNumber(l, v)}°';

/// The equipment slots the user assigned, as a comma-joined label list, or
/// "None assigned" when every slot is left empty.
String assignedEquipment(AppLocalizations l, EquipmentSlots e) {
  final labels = <String>[
    if (e.cameraDeviceId != null) l.wizardReviewSlotCamera,
    if (e.filterWheelDeviceId != null) l.wizardReviewSlotFilterWheel,
    if (e.focuserDeviceId != null) l.wizardReviewSlotFocuser,
    if (e.mountDeviceId != null) l.wizardReviewSlotMount,
    if (e.rotatorDeviceId != null) l.wizardReviewSlotRotator,
    if (e.domeDeviceId != null) l.wizardReviewSlotDome,
    if (e.observingConditionsDeviceId != null) l.wizardReviewSlotWeather,
    if (e.switchDeviceIds.isNotEmpty)
      l.wizardReviewSlotSwitches(e.switchDeviceIds.length),
    if (e.safetyMonitorDeviceId != null) l.wizardReviewSlotSafety,
    if (e.flatPanelDeviceId != null) l.wizardReviewSlotFlatPanel,
  ];
  return labels.isEmpty ? l.wizardReviewNoneAssigned : labels.join(', ');
}

/// §76.2 Screen 5 — final review. A read-only, section-grouped summary of what
/// Save will write: the rig's live settings (a new profile starts as a copy of
/// them) with the wizard's choices on top. Each section with a wizard screen
/// has an "Edit" that jumps back to it. The Save itself is the shell's
/// bottom-nav "Save Profile" button, and it never waits for this page's read.
class ScreenReview extends ConsumerWidget {
  const ScreenReview({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final draft = ref.watch(wizardControllerProvider).draft;
    void edit(int step) =>
        ref.read(wizardControllerProvider.notifier).jumpTo(step);

    // An edit has read the profile already; its own copy is the one Save
    // compares with.
    final session = ref.watch(wizardControllerProvider).edit;
    final read = session == null
        ? ref.watch(wizardBaseProvider)
        : AsyncData<WizardBase?>(session.saved);
    // The first read and a second try alike: until it answers, only what the
    // user chose is known.
    final loading = read.isLoading;
    final failed = !loading && read.hasError;
    final base = loading || failed ? null : read.value;
    final noRig = !loading && !failed && base == null;
    final v = session != null
        ? ReviewValues.of(session.result)
        : base == null
        ? ReviewValues.chosen(draft)
        : ReviewValues.saved(base, draft);
    final plan = session?.plan();
    final gearUnknown = session != null && session.gear == null;

    // A null value is one the user did not choose and the rig has not told.
    final unknown = loading ? _reading : l.wizardReviewAraDefault;
    String say<T>(T? value, String Function(T) text) =>
        value == null ? unknown : text(value);
    String yesNo(bool? value) =>
        say(value, (b) => b ? l.wizardReviewYes : l.wizardReviewNo);
    // 0 in the profile means nobody and no device gave the number yet.
    String fact(double? value, String Function(double) text) =>
        say(value, (n) => n > 0 ? text(n) : l.wizardReviewNotKnown);
    // -1 leaves the camera's own setting alone.
    String cameras(int n) => n < 0 ? l.wizardReviewCameraOwn : '$n';
    String backlash(int? value) => say(
      value,
      (n) => n == 0 ? l.wizardReviewBacklashNone : l.wizardReviewSteps(n),
    );
    String named(String? value) =>
        say(value, (t) => t.trim().isEmpty ? l.wizardReviewAraPicks : t.trim());

    // The one thing Ara cannot fill in by itself: 0°, 0° is "no location" (as
    // in Settings). Half of one stands out too, unless the rig has a place.
    final nowhere = v.latitudeDeg == 0 && v.longitudeDeg == 0;
    final rigSite = base?.site;
    final rigHasPlace = rigSite != null &&
        (rigSite.latitudeDeg != 0 || rigSite.longitudeDeg != 0);
    _Row place(String label, double? chosen, double? value) =>
        nowhere || (!loading && !failed && chosen == null && !rigHasPlace)
        ? _Row(label, l.shellNotSet, missing: true)
        : _Row(label, failed && value == null
              ? l.wizardReviewNotKnown
              : say(value, (n) => _deg(l, n)));

    final slots = draft.equipment;
    final m = draft.mount;
    final r = draft.rotator;
    final g = draft.guider;
    final focal = v.focalLengthMm ?? 0;
    final aperture = v.apertureMm ?? 0;
    final focuserStep = draft.focuser.stepSizeMicrons;
    // Null: a rig too old to keep these, so the page does not promise them.
    final rig = v.rigSetup;
    // A null in the rig's own copy says something; without it nobody knows.
    final rigKnown = session != null || base != null;
    String rigSays(String? value, String field, String none) =>
        value ??
        (rigKnown || draft.clearedFields.contains(field) ? none : unknown);
    final hasRotator = slots.rotatorDeviceId != null || gearUnknown ||
        (session != null && (rig?.hasRotatorLimits ?? false));
    final rotator = [
      if (rig case RigSetup(:final rotatorMinDeg, :final rotatorMaxDeg))
        _Row(l.wizardReviewRowRange, rigSays(
          rotatorMinDeg != null && rotatorMaxDeg != null
              ? '${_deg(l, rotatorMinDeg)} – ${_deg(l, rotatorMaxDeg)}'
              : null,
          ClearableField.rotatorLimits,
          l.rigRotatorNoLimits,
        )),
      if (r.stepDeg case final n?) _Row(l.wizardReviewRowStepSize, _deg(l, n)),
      if (r.reverse case final reverse?) _Row(l.wizardReviewRowReversed, yesNo(reverse)),
    ];

    return WizardScreenScaffold(
      step: 5,
      intro: session == null
          ? l.wizardReviewIntro
          : session.unfinished || !plan!.isEmpty
          ? l.wizardEditChangedIntro
          : l.wizardEditReviewIntro,
      children: [
        if (plan != null && plan.gear.connect.isNotEmpty)
          _Note(l.wizardEditNewGear(
            [for (final d in plan.gear.connect) d.name].join(', '),
          )),
        if (noRig) _Note(l.wizardReviewNoRig),
        if (failed)
          _Note(
            l.wizardReviewReadFailed,
            onTryAgain: () => ref.invalidate(wizardBaseProvider),
          ),
        _ReviewSection(title: l.wizardReviewSecBasics, step: 1, onEdit: edit, rows: [
          _Row(l.wizardReviewRowName, wizardProfileName(draft)),
          if (v.siteName?.trim().isEmpty != true)
            _Row(l.wizardReviewRowSiteName, say(v.siteName, (t) => t)),
          place(l.wizardReviewRowLatitude, draft.latitudeDeg, v.latitudeDeg),
          place(l.wizardReviewRowLongitude, draft.longitudeDeg, v.longitudeDeg),
          _Row(l.wizardReviewRowAltitude, say(v.elevationM, (n) => '${formatNumber(l, n)} m')),
          if (v.timeZone?.trim().isEmpty != true)
            _Row(l.wizardReviewRowTimeZone, say(v.timeZone, (t) => t)),
        ]),
        // AlpacaBridge address is set on step 2 (connect); device assignment on
        // step 3 — keep them as separate Edit targets so each jumps to its own
        // screen.
        _ReviewSection(title: l.wizardReviewSecConnection, step: 2, onEdit: edit, rows: [
          _Row('AlpacaBridge', rig?.bridgeAddress ??
              (draft.alpacaBridgeFound
                  ? l.wizardReviewBridgeFound
                  : l.wizardReviewBridgeLater)),
        ]),
        _ReviewSection(title: l.wizardReviewSecEquipment, step: 3, onEdit: edit, rows: [
          _Row(l.wizardReviewRowAssigned,
              gearUnknown ? l.wizardEditGearKept : assignedEquipment(l, slots)),
        ]),
        _ReviewSection(title: l.wizardReviewSecTelescope, step: 3, onEdit: edit, rows: [
          if (v.telescopeName?.trim() case final name? when name.isNotEmpty)
            _Row(l.wizardReviewRowName, name),
          _Row(l.wizardReviewRowFocalLength, fact(v.focalLengthMm, (n) => '${formatNumber(l, n)} mm')),
          _Row(l.wizardReviewRowAperture, fact(v.apertureMm, (n) => '${formatNumber(l, n)} mm')),
          _Row(l.wizardReviewRowReducer, say(v.reducerFactor, (n) => switch (n) {
            1 => l.wizardReviewNone,
            _ when focal > 0 => '${formatNumber(l, n)}× → ${(focal * n).toStringAsFixed(0)} mm',
            _ => '${formatNumber(l, n)}×',
          })),
          // What the camera sees, so with the reducer in it.
          if (focal > 0 && aperture > 0)
            _Row(l.wizardReviewRowFocalRatio,
                'f/${l.decimal(focal * (v.reducerFactor ?? 1) / aperture, 1)}'),
        ]),
        _ReviewSection(title: l.wizardReviewSecCamera, step: 3, onEdit: edit, rows: [
          _Row(l.wizardReviewRowCooling, say(v.coolerTargetC, (n) => '${formatNumber(l, n)} °C')),
          _Row(l.wizardReviewRowWarmup, yesNo(v.warmup)),
          _Row(l.wizardReviewRowGain, say(v.gain, cameras)),
          _Row(l.wizardReviewRowOffset, say(v.offset, cameras)),
          _Row(l.wizardReviewRowBinning, say(v.bin, (n) => '$n×$n')),
          _Row(l.wizardReviewRowPixelSize, fact(v.pixelSizeUm, (n) => '${formatNumber(l, n)} µm')),
          if (v.readNoiseE case final n? when n > 0)
            _Row(l.wizardReviewRowReadNoise, '${formatNumber(l, n)} e⁻'),
          if (v.peakQe case final n? when n > 0)
            _Row(l.wizardReviewRowPeakQe, '${formatNumber(l, n * 100)} %'),
        ]),
        if (slots.filterWheelDeviceId != null || gearUnknown)
          _ReviewSection(title: l.wizardReviewSecFilterWheel, step: 3, onEdit: edit, rows: [
            _Row(l.wizardReviewRowFilters, say(v.filterNames,
                (names) => names.isEmpty ? l.wizardReviewFiltersNone : names.join(', '))),
          ]),
        _ReviewSection(title: l.wizardReviewSecFocuser, step: 3, onEdit: edit, rows: [
          if (focuserStep != null && focuserStep > 0)
            _Row(l.wizardReviewRowStepSize, '${formatNumber(l, focuserStep)} µm')
          else if (session == null && slots.focuserDeviceId != null)
            _Row(l.wizardReviewRowStepSize, l.wizardReviewStepSizeNotReported),
          _Row(l.wizardReviewRowBacklashIn, backlash(v.backlashIn)),
          _Row(l.wizardReviewRowBacklashOut, backlash(v.backlashOut)),
        ]),
        _ReviewSection(title: l.wizardReviewSecMount, step: 3, onEdit: edit, rows: [
          if (m.name?.trim() case final name? when name.isNotEmpty)
            _Row(l.wizardReviewRowName, name),
          if (m.slewRateDegPerSec case final n?)
            _Row(l.wizardReviewRowSlewRate, '${formatNumber(l, n)} °/s'),
          _Row(l.wizardReviewRowFlip, switch ((v.flip, v.stopBeforeMeridianMin)) {
            (MeridianFlipBehavior.auto, _) => l.wizardReviewFlipAuto,
            (MeridianFlipBehavior.prompt, final n?) => l.wizardReviewFlipStops(n),
            (MeridianFlipBehavior.prompt, null) => l.wizardReviewFlipPrompt,
            (MeridianFlipBehavior.never, _) => l.wizardReviewFlipPast,
            (null, _) => unknown,
          }),
          if (rig != null)
            _Row(l.wizardReviewRowSettle, rigSays(
              switch (rig.slewSettleSeconds) {
                final n? => l.rigSettleSeconds(n),
                null => null,
              },
              ClearableField.settleTimeAfterSlew,
              l.rigSettleDefault,
            )),
        ]),
        if (hasRotator && rotator.isNotEmpty)
          _ReviewSection(title: l.wizardReviewSecRotator, step: 3, onEdit: edit, rows: rotator),
        _ReviewSection(title: l.wizardReviewSecGuider, step: 4, onEdit: edit, rows: [
          _Row(l.wizardReviewRowGuiderAddress, say(v.guiderAddress, (t) => t)),
          _Row(l.wizardReviewRowDither, l.wizardReviewDitherPx(formatNumber(l, g.ditherMainPx))),
          _Row(l.wizardReviewRowSettleTolerance, '${formatNumber(l, g.settleArcsec)} arcsec'),
        ]),
        // §36.10 — the star database(s) this rig needs, from the optics above
        // (and the guide camera, which solves polar-alignment frames). Chosen
        // here and downloaded on the rig after Save, so setup stays 5 screens.
        const _SolverDatabaseSection(),
        _ReviewSection(title: l.wizardReviewSecPlateSolving, step: null, onEdit: edit, rows: [
          _Row(l.wizardReviewRowSolver, switch (v.solverEngine) {
            PlateSolveEngine.astrometryNet => 'astrometry.net',
            PlateSolveEngine.platesolve2 => 'PlateSolve 2',
            // Null: only the path is known here.
            PlateSolveEngine.astap || null => say(v.solverPath, (path) =>
                const {'', bundledSolverPath}.contains(path.trim()) ? l.wizardReviewBuiltIn : path.trim()),
          }),
          _Row(l.wizardReviewRowStarDatabase, say(v.starDatabasePath, (path) =>
              const {'', bundledStarDatabasePath}.contains(path.trim())
              ? l.wizardReviewStandardFolder
              : path.trim())),
          _Row(l.wizardReviewRowSearchRadius, say(v.searchRadiusDeg, (n) => _deg(l, n))),
          _Row(l.wizardReviewRowDownsample, say(v.downsample, (n) => n == 0 ? l.wizardReviewAutomatic : '$n×')),
        ]),
        _ReviewSection(title: l.wizardReviewSecAutofocus, step: null, onEdit: edit, rows: [
          _Row(l.wizardReviewRowExposure, say(v.focusExposureSec, (n) => '$n s')),
          // The sweep takes this many steps to either side (2 × steps + 1 frames).
          _Row(l.wizardReviewRowFocusSteps, say(v.focusSteps, l.wizardReviewStepsEachSide)),
          _Row(l.wizardReviewRowStepSize, switch ((v.focusStepSizeAuto, v.focusStepSize)) {
            (true, _) => l.wizardReviewAutomatic,
            (false, final n?) => l.wizardReviewSteps(n),
            _ => unknown,
          }),
          _Row(l.wizardReviewRowAfterFilterChange, yesNo(v.focusAfterFilterChange)),
        ]),
        _ReviewSection(title: l.wizardReviewSecFileSaving, step: null, onEdit: edit, rows: [
          _Row(l.wizardReviewRowFolder, named(v.saveDirectory)),
          _Row(l.wizardReviewRowFormat, say(v.fileFormat, (f) => f.name.toUpperCase())),
          _Row(l.wizardReviewRowCompression, switch ((v.fileFormat, v.compression)) {
            (StorageFileFormat.fits, _) => l.wizardReviewCompressionFits,
            (StorageFileFormat.xisf, StorageCompression.zstd) => l.wizardReviewCompressionOn,
            (StorageFileFormat.xisf, StorageCompression.off) => l.wizardReviewCompressionOff,
            _ => unknown,
          }),
          _Row(l.wizardReviewRowFileNames, say(v.filenameTemplate, (template) {
            final example = previewSegments(
              template,
              NamingPreviewContext(captured: ref.read(clockProvider)()),
              extension: '.${(v.fileFormat ?? StorageFileFormat.fits).wire}',
            );
            return example.isEmpty
                ? l.wizardReviewAraPicks
                : l.wizardReviewFileNameExample(example.join(' / '));
          })),
        ]),
        _ReviewSection(title: l.wizardReviewSecImaging, step: null, onEdit: edit, rows: [
          _Row(l.wizardReviewRowExposure, say(v.exposure, (d) => formatDuration(l, d))),
          _Row(l.wizardReviewRowFrameType, say(v.frameKind, (k) => switch (k) {
            FrameKind.light => l.wizardReviewFrameLight,
            FrameKind.dark => l.wizardReviewFrameDark,
            FrameKind.bias => l.wizardReviewFrameBias,
            FrameKind.flat => l.wizardReviewFrameFlat,
          })),
        ]),
        _ReviewSection(title: l.wizardReviewSecSafety, step: null, onEdit: edit, rows: [
          _Row(l.wizardReviewRowUnsafe, say(v.onUnsafe, (a) => switch (a) {
            UnsafeAction.pauseAndPark => l.wizardReviewUnsafePause,
            UnsafeAction.parkOnly => l.wizardReviewUnsafePark,
            UnsafeAction.abortAndPark => l.wizardReviewUnsafeAbort,
            UnsafeAction.ignore => l.wizardReviewUnsafeIgnore,
          })),
          // Only a paused plan resumes.
          if (v.onUnsafe == null || v.onUnsafe == UnsafeAction.pauseAndPark)
            _Row(l.wizardReviewRowSafeAgain, switch ((v.autoResume, v.resumeDelayMin)) {
              (false, _) => l.wizardReviewStayPaused,
              (true, final n?) => l.wizardReviewResumeAfter(n),
              _ => unknown,
            }),
        ]),
        _ReviewSection(title: l.wizardReviewSecSite, step: null, onEdit: edit, rows: [
          _Row(l.wizardReviewRowHorizon, v.ownHorizon == true
              ? l.wizardReviewOwnHorizon
              : say(v.horizonDeg, (n) => _deg(l, n))),
          _Row(l.wizardReviewRowTwilight, say(v.twilight, (t) => switch (t) {
            TwilightDefinition.civil => l.wizardReviewTwilightCivil,
            TwilightDefinition.nautical => l.wizardReviewTwilightNautical,
            TwilightDefinition.astronomical => l.wizardReviewTwilightAstronomical,
          })),
        ]),
      ],
    );
  }
}

/// Stands in for a value while the rig is being read.
const _reading = '…';

/// A sentence above the summary about where the values come from, with a way
/// to read the rig again when that failed.
class _Note extends StatelessWidget {
  const _Note(this.text, {this.onTryAgain});

  final String text;
  final VoidCallback? onTryAgain;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(text,
              style: const TextStyle(color: AraColors.accentWarning)),
        ),
        if (onTryAgain != null)
          TextButton.icon(
            key: const ValueKey('review-try-again'),
            onPressed: onTryAgain,
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(context.l10n.wizardReviewTryAgain),
          ),
      ],
    ),
  );
}

/// One label and its value. [missing]: a location nobody gave. Ara has none to
/// use instead, so it stands out.
class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.missing = false});

  final String label;
  final String value;
  final bool missing;

  static const _labelWidth = 180.0;

  @override
  Widget build(BuildContext context) {
    final name = Text(label,
        style: const TextStyle(color: AraColors.textSecondary));
    final reading = value == _reading;
    final said = Text(
      value,
      semanticsLabel: reading ? context.l10n.settingsSectionLoading : null,
      style: missing
          ? const TextStyle(color: AraColors.accentWarning)
          : reading
          ? const TextStyle(color: AraColors.textSecondary)
          : null,
    );
    final shown = missing
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.location_off,
                  size: 18, color: AraColors.accentWarning),
              const SizedBox(width: 6),
              Expanded(child: said),
            ],
          )
        : said;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        // The value beside its label where both have room, under it on a phone
        // and with large letters: a folder needs the width.
        child: LayoutBuilder(
          builder: (context, box) {
            final labelWidth = MediaQuery.textScalerOf(context).scale(_labelWidth);
            return box.maxWidth < labelWidth * 2.2
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [name, shown],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: labelWidth, child: name),
                      const SizedBox(width: 12),
                      Expanded(child: shown),
                    ],
                  );
          },
        ),
      ),
    );
  }
}

/// A section's title with [beside] at the end of its line, or under it where
/// the two do not fit side by side.
class _Heading extends StatelessWidget {
  const _Heading(this.title, {required this.beside});

  final String title;
  final Widget beside;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        beside,
      ],
    ),
  );
}

/// One titled block in the review list: a header with an Edit-jump button, a
/// "skipped" hint when the matching screen was skipped, then label/value rows.
/// [step] is null for §76 sections with no wizard screen anymore (the values
/// are edited post-save in Options) — no Edit button.
class _ReviewSection extends ConsumerWidget {
  const _ReviewSection({
    required this.title,
    required this.step,
    required this.rows,
    required this.onEdit,
  });

  final String title;
  final int? step;
  final List<_Row> rows;
  final void Function(int step) onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wasSkipped = ref.watch(wizardControllerProvider
        .select((s) => s.draft.skippedScreens.contains(step)));
    final editing = ref.watch(
      wizardControllerProvider.select((s) => s.edit != null),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Heading(
            title,
            beside: step != null
                ? TextButton.icon(
                    onPressed: () => onEdit(step!),
                    icon: const Icon(Icons.edit, size: 16),
                    label: Text(context.l10n.wizardReviewEdit),
                  )
                : Text(editing
                        ? context.l10n.wizardEditInSettings
                        : context.l10n.wizardReviewDefaultsLater,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: AraColors.textSecondary)),
          ),
          if (wasSkipped)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(context.l10n.wizardReviewSkipped,
                  style: const TextStyle(
                      color: AraColors.accentBusy, fontSize: 12)),
            ),
          const Divider(height: 8),
          ...rows,
        ],
      ),
    );
  }
}

/// §36.10 — asks the daemon which ASTAP database(s) the draft's optics need and
/// offers to download them after Save. One pick per camera whose field is
/// known (imaging, guide), deduplicated; a field below the solver's floor is
/// reported as "cannot plate-solve" instead of a download. The choice lives
/// on the draft (`plateSolve.solverDatabasePackageIds`) so Save can queue it.
class _SolverDatabaseSection extends ConsumerStatefulWidget {
  const _SolverDatabaseSection();

  @override
  ConsumerState<_SolverDatabaseSection> createState() => _SolverDatabaseSectionState();
}

class _SolverDatabaseSectionState extends ConsumerState<_SolverDatabaseSection> {
  SolverRecommendation? _rec;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final api = ref.read(dataManagerApiProvider);
    final wizard = ref.read(wizardControllerProvider);
    final draft = wizard.draft;
    // An edit asks for a download only when the optics or a camera changed.
    // What an earlier look found may be for other optics: Save queues none of it.
    if (wizard.edit case final edit?) {
      draft.plateSolve.solverDatabasePackageIds = const [];
      await edit.guideCameraRead;
      if (!mounted) return;
      if (!edit.databaseChosen) {
        draft.plateSolve.downloadSolverDatabase = edit.plan().changesView;
      }
    }
    if (api == null) {
      // Same rule as the error branch: nothing from an earlier visit may be queued.
      draft.plateSolve.solverDatabasePackageIds = const [];
      setState(() {
        _loading = false;
        _error = context.l10n.wizardReviewSolverNoRig;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final t = draft.telescope;
      final c = draft.camera;
      final g = draft.guider;
      final rec = await api.solverRecommendation(SolverRecommendationRequest(
        focalLengthMm: t.focalLengthMm,
        reducerFactor: t.reducerFactor,
        sensorWidthPx: c.sensorWidthPx,
        sensorHeightPx: c.sensorHeightPx,
        pixelSizeUm: c.pixelSizeMicrons,
        guideFocalLengthMm: g.guideFocalLengthMm?.toDouble(),
        guidePixelSizeUm: g.guidePixelSizeUm,
        // No guide sensor here: the profile never holds it, the daemon reads
        // it from the connected guider.
        guideSetupType: g.setupType,
      ));
      if (!mounted) return;
      final ids = rec.packages
          .where((p) => p.packageId != null && !p.isInstalled)
          .map((p) => p.packageId!)
          .toSet()
          .toList();
      // The draft remembers what Save should queue; a re-run of this screen
      // recomputes it from the latest optics.
      draft.plateSolve.solverDatabasePackageIds = ids;
      setState(() {
        _rec = rec;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      // A failed recheck must not leave ids from an earlier visit (the optics
      // may have changed since): Save queues nothing until a recheck succeeds.
      draft.plateSolve.solverDatabasePackageIds = const [];
      setState(() {
        _loading = false;
        _error = friendlyError(context.l10n, e, action: context.l10n.actionStarDatabase);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final draft = ref.watch(wizardControllerProvider).draft;
    final rec = _rec;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Heading(
            context.l10n.wizardReviewSolverTitle,
            beside: TextButton.icon(
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(context.l10n.wizardReviewRecheck),
            ),
          ),
          const SizedBox(height: 4),
          if (_loading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                const SizedBox(width: 16, height: 16, child: AdaptiveProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 8),
                Expanded(child: Text(context.l10n.wizardReviewSolverWorking)),
              ]),
            )
          else if (_error != null)
            Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error))
          else if (rec != null) ...[
            if (rec.packages.isEmpty)
              Text(rec.reason, style: theme.textTheme.bodySmall)
            else
              for (final p in rec.packages) _pickRow(context, p),
            if (rec.packages.any((p) => p.packageId != null && !p.isInstalled))
              CheckboxListTile(
                key: const ValueKey('review-solver-db-download'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: draft.plateSolve.downloadSolverDatabase,
                onChanged: (v) => setState(() {
                  draft.plateSolve.downloadSolverDatabase = v ?? true;
                  ref.read(wizardControllerProvider).edit?.databaseChosen = true;
                }),
                title: Text(
                  context.l10n.wizardReviewSolverDownload(
                    formatBytes(context.l10n, rec.packages.where((p) => p.packageId != null && !p.isInstalled).fold<int>(0, (s, p) => s + p.sizeBytes)),
                  ),
                ),
                subtitle: Text(context.l10n.wizardReviewSolverDownloadNote),
              ),
          ],
        ],
      ),
    );
  }

  Widget _pickRow(BuildContext context, SolverDatabasePick p) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final role = p.role == 'guide camera' ? l.wizardReviewRoleGuideCamera : l.wizardReviewRoleCamera;
    final field = l.wizardReviewSolverField(role, l.decimal(p.fovDeg, 2), p.band);
    if (p.tooNarrow) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.warning_amber_rounded, size: 18, color: AraColors.accentError),
          const SizedBox(width: 8),
          Expanded(
            child: Text(l.wizardReviewSolverTooNarrow(field, p.reason),
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
          ),
        ]),
      );
    }
    final status = p.isInstalled ? l.wizardReviewAlreadyOnRig : formatBytes(l, p.sizeBytes);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(p.isInstalled ? Icons.check_circle_outline : Icons.download_outlined, size: 18, color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text('$field → ${p.packageName ?? p.packageId} ($status)',
              style: theme.textTheme.bodySmall),
        ),
      ]),
    );
  }
}
