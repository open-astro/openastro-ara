import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/polar_align.dart';
import '../../services/polar_align_api.dart' show PolarAlignClient;
import '../../state/guider/guider_state.dart';
import '../../state/imaging/main_camera_state.dart';
import '../../state/night_mode_state.dart';
import '../../state/polar_align/polar_align_flow_state.dart';
import '../../state/polar_align/polar_align_routine_state.dart';
import '../../state/polar_align/polar_align_state.dart';
import '../../state/polar_align/polar_aligner_state.dart';
import '../../state/profile_management_state.dart';
import '../../state/settings/loaded_section.dart';
import '../../state/settings/polar_align_settings_state.dart';
import '../../state/settings/site_settings_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/friendly_error.dart';
import '../../l10n/l10n.dart';
import '../../state/stop_state.dart';
import '../fit_pane.dart';
import '../help_icon.dart';
import 'polar_advanced_row.dart';
import 'polar_accuracy.dart';
import 'polar_align_readout.dart';
import 'polar_aligner_block.dart';
import 'polar_flow.dart';
import '../settings/section_load_state.dart';
import '../equipment/mount_home_question.dart';

export 'polar_align_readout.dart';

// Type scale: body text matches the other Setup panes; the alignment
// readout is sized to read at arm's length or more from the mount.
const double _textFont = 14;
const double _smallFont = 12;
const double _heroFont = 88;
const double _axisFont = 60;
const double _hintFont = 28;
// The "Alignment quality" headline figure; the axis readout above is larger.
const double _qualityFont = 56;
const _tabular = [FontFeature.tabularFigures()];
// Side-by-side cards from here; stacked below (tablet portrait, phone). A short
// window keeps them side by side down to the narrower width.
const double _wideBreakpoint = AraBreakpoints.sideBySideWidth;
const double _shortWideBreakpoint = AraBreakpoints.sideBySideWidthShort;
// A short window (AraBreakpoints.isShort) scales the readout down so the cards
// fit a laptop screen.
const double _heroFontShort = 60;
const double _axisFontShort = 40;
const double _qualityFontShort = 40;
const double _hintFontShort = 22;
// The camera card around its image: padding, the label row, the frame status.
const double _cameraChrome = 80;

/// RA in degrees as `09h14m40s`. Pure — unit-tested.
String formatRaHms(double raDeg) {
  final totalSeconds = ((raDeg % 360) / 15 * 3600).round() % (24 * 3600);
  final h = totalSeconds ~/ 3600;
  final m = (totalSeconds % 3600) ~/ 60;
  final sec = totalSeconds % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(h)}h${two(m)}m${two(sec)}s';
}

/// Dec in degrees as `+87°10′56″`. Pure — unit-tested.
String formatDecDms(double decDeg) {
  final sign = decDeg < 0 ? '−' : '+';
  final totalSeconds = (decDeg.abs() * 3600).round();
  final d = totalSeconds ~/ 3600;
  final m = (totalSeconds % 3600) ~/ 60;
  final sec = totalSeconds % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return '$sign${two(d)}°${two(m)}′${two(sec)}″';
}

/// Milliseconds as seconds with one decimal: `1.6 s`.
String _secondsLabel(AppLocalizations l10n, num ms) => '${l10n.decimal(ms / 1000, 1)} s';

/// §45 polar-alignment panel: one screen with one next action at a time
/// ([PolarFlowStep]). Home, then Start; the three-point measurement; the
/// zooming bullseye with decoupled Az/Alt readouts fed by
/// `polar_align.progress` WS events while the user turns the bolts; Done
/// (the user's call, whenever they are happy), after which the rig sends the
/// mount Home, verifies and shows the verdict. Stop in every running step.
class PolarAlignPanel extends ConsumerStatefulWidget {
  const PolarAlignPanel({super.key});

  @override
  ConsumerState<PolarAlignPanel> createState() => _PolarAlignPanelState();
}

class _PolarAlignPanelState extends ConsumerState<PolarAlignPanel> {
  // The routine's command state, settings and frame are the shared module's
  // (polar_align_routine_state.dart); this panel renders them.
  bool get _busy => ref.watch(polarAlignActionProvider).busy;

  /// Why a start waits: it turns the mount, never under a frame of the main
  /// camera.
  String? get _cameraBusy =>
      ref.watch(rigCameraBusyProvider) ? context.l10n.shellMainCameraBusy : null;
  String? get _status => ref.watch(polarAlignActionProvider).error;
  // Null until the profile's copy is in from the rig (ADR 0015): the capture
  // settings say so, and no readout is judged against a made-up tolerance.
  PolarAlignSettings? get _settings => ref.watch(polarAlignSettingsProvider).value;
  double? get _toleranceArcmin => _settings?.targetToleranceArcmin;
  bool get _single => _settings?.loopMode == PolarAlignLoopModes.single;

  // §45.16 bolt-direction nudge: the previous frame's errors, the iteration
  // they came from, the nudge in force and the iteration it expires after.
  final _bolt = BoltNudgeTracker();
  final _exposureCtrl = TextEditingController();

  // Repaints the exposing/solving readout while a frame is in progress.
  Timer? _ticker;

  // Night mode (red filter) as of the last build: blue accents nearly vanish
  // under it, so the in-routine Stop switches to full-brightness text.
  bool _night = false;

  // A short window as of the last build: the readout figures scale down.
  bool _short = false;

  String _exposureText(double seconds) {
    final l10n = context.l10n;
    return seconds == seconds.roundToDouble() ? l10n.decimal(seconds, 1) : l10n.decimalSign('$seconds');
  }

  // The language the exposure field was filled in.
  String? _language;

  @override
  void initState() {
    super.initState();
    _bolt.track(ref.read(polarAlignLiveProvider)); // the first frame is the nudge baseline
    WidgetsBinding.instance.addPostFrameCallback((_) => _hydrate());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = context.l10n.localeName;
    if (language == _language) return;
    _language = language;
    if (ref.read(polarAlignSettingsProvider).value case final settings?) {
      _exposureCtrl.text = _exposureText(settings.exposureSeconds);
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _exposureCtrl.dispose();
    super.dispose();
  }

  void _syncTicker(bool frameInProgress) {
    if (frameInProgress && _ticker == null) {
      _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (mounted) setState(() {});
      });
    } else if (!frameInProgress && _ticker != null) {
      _ticker!.cancel();
      _ticker = null;
    }
  }

  /// Seed the live view and settings from REST on open (the WS resume may
  /// have skipped past routine events fired before this client connected).
  Future<void> _hydrate() {
    _loadSettings();
    return ref.read(polarAlignFrameProvider.notifier).hydrate();
  }

  /// The profile's copy from the rig, again (ADR 0015: a failure is kept and
  /// shown with Retry; nothing falls back to a default).
  void _loadSettings() {
    final api = ref.read(profileApiProvider);
    if (api != null) ref.read(polarAlignSettingsProvider.notifier).load(api);
  }

  // [action] is a verb phrase completing "Couldn't <action>".
  Future<bool> _run(String action, Future<void> Function(PolarAlignClient api) op) {
    final l10n = context.l10n;
    return ref
        .read(polarAlignActionProvider.notifier)
        // Item L — a start refused for an unverified mount asks "Is the mount at Home?" here.
        .run((api) => retryAfterHomeQuestion(context, MountHomeAction.polarAlign, () => op(api)),
            describe: (e) => friendlyError(l10n, e, action: action));
  }

  /// Persist [change] on the rig's copy of the profile section; the module
  /// rolls a failed save back, refuses one that was never loaded, and reloads
  /// the rig's copy on a 412 (this panel has no Reload of its own).
  void _saveSettings(PolarAlignSettings Function(PolarAlignSettings) change) {
    final l10n = context.l10n;
    ref.read(polarAlignActionProvider.notifier).run(
          (_) => ref.read(polarAlignSettingsProvider.notifier).changeAndSave(change),
          describe: (e) => e is SectionNotLoadedException || e is SectionConflictException
              ? e.toString()
              : friendlyError(l10n, e, action: l10n.polarActionSave),
        );
  }

  void _commitExposure() {
    final settings = ref.read(polarAlignSettingsProvider).value;
    if (settings == null) return; // the field shows only once loaded
    final value = context.l10n.readNumber(_exposureCtrl.text);
    if (!polarExposureValid(value)) {
      ref.read(polarAlignActionProvider.notifier).fail(context.l10n.polarExposureRange);
      _exposureCtrl.text = _exposureText(settings.exposureSeconds);
      return;
    }
    if (value == settings.exposureSeconds) return;
    _saveSettings((s) => s.copyWith(exposureSeconds: value));
  }

  void _showFullFrame(Uint8List jpeg) {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: InteractiveViewer(
          maxScale: 8,
          // Only the picture follows the live frame, so the zoom stays.
          child: Consumer(
            builder: (_, ref, _) =>
                Image.memory(ref.watch(polarAlignFrameProvider) ?? jpeg, gaplessPlayback: true),
          ),
        ),
      ),
    );
  }

  /// Facing the south celestial pole: east and west swap sides on screen.
  bool get _southern => (ref.watch(siteSettingsProvider).value?.latitudeDeg ?? 0) < 0;

  /// #2083 the azimuth readout's convention, and NINA's figure for it.
  String _azimuthNote(double? az) {
    final l10n = context.l10n;
    final nina = ninaAzimuthArcmin(az, ref.watch(siteSettingsProvider).value?.latitudeDeg);
    return nina == null ? l10n.polarAzimuthArc : '${l10n.polarAzimuthArc} · ${l10n.polarAzimuthNina(formatArcmin(l10n, nina))}';
  }

  @override
  Widget build(BuildContext context) {
    final live = ref.watch(polarAlignLiveProvider);
    final api = ref.watch(polarAlignApiProvider);
    _syncTicker(live.frameInProgress);
    // §45.16 the bolt-direction nudge is tracked on each state change, not
    // in build: it mutates the baseline fields.
    ref.listen(polarAlignLiveProvider, (prev, next) => setState(() => _bolt.track(next)));
    // Kept alive while the panel is open, so every finished frame is fetched.
    ref.watch(polarAlignFrameProvider);
    // The field follows what the rig uses: the first read, and a failed save's rollback.
    ref.listen(polarAlignSettingsProvider, (_, next) {
      if (next.value case final settings?) {
        _exposureCtrl.text = _exposureText(settings.exposureSeconds);
      }
    });
    final night = switch (ref.watch(nightModeProvider)) {
      AsyncData(:final value) => value,
      _ => false,
    };
    // Night mode's red filter keeps only luminance, so the zone hues (and
    // their tints) would be the dimmest things on screen. Draw them at full
    // brightness instead; the words (Excellent, Raise, …) carry the meaning.
    // Numbers that count no more, or are too rough to rate, have no zone.
    final color = live.shifted || live.measurementCameraMoves
        ? AraColors.textSecondary
        : night
        ? AraColors.textPrimary
        : zoneColor(live.totalErrorArcmin);
    _night = night;
    _short = AraBreakpoints.isShort(context);

    // Always-on panel: the live bullseye + Az/Alt/Total readout stay visible
    // on the page (like the equipment chips) instead of hiding behind a
    // collapse — polar alignment is a hands-on, eyes-on process.
    // The body fills the height the pane leaves (FitPane), so the camera and
    // the bullseye grow with the window.
    return Container(
      padding: EdgeInsets.all(_short ? 12 : 16),
      decoration: BoxDecoration(
        color: AraColors.bgPanel,
        borderRadius: BorderRadius.circular(12),
      ),
      child: FitColumn(
        children: [
          // A short window drops the title while the routine runs (the Setup
          // checklist names the step) so the camera and bullseye keep the room.
          if (!(_short && live.isActive)) ...[
            Row(
              children: [
                const SizedBox.square(dimension: 22, child: CustomPaint(painter: PolarScopeIconPainter())),
                const SizedBox(width: 10),
                Flexible(child: Text(context.l10n.homeAskActionPolarAlign, style: Theme.of(context).textTheme.titleLarge)),
                const SizedBox(width: 4),
                const HelpIcon(helpKey: 'setup.polar_align.flow'),
              ],
            ),
            const SizedBox(height: 12),
          ],
          // #1971 the shared Polar Aligner module, placed with no other layout change.
          if (polarAlignerShown(ref.watch(polarAlignerProvider))) ...[
            const PolarAlignerBlock(),
            SizedBox(height: _short ? 8 : 12),
          ],
          FitFill(child: _body(live, api == null, color)),
        ],
      ),
    );
  }

  Widget _body(PolarAlignLive live, bool noServer, Color color) {
    if (noServer) {
      return Text(context.l10n.polarConnectFirst, style: const TextStyle(color: AraColors.textSecondary));
    }
    return switch (polarFlowStep(live)) {
      PolarFlowStep.ready => _readyBody(live),
      PolarFlowStep.adjusting => _adjustBody(live, color),
      PolarFlowStep.measuring || PolarFlowStep.goingHome || PolarFlowStep.checking => _workingBody(live),
      PolarFlowStep.returningHome || PolarFlowStep.result => _verdictBody(live),
    };
  }

  Future<void> _start() => _run(context.l10n.polarActionStart, (api) => api.start());

  void _stop() => ref
      .read(polarAlignActionProvider.notifier)
      .stop(ref.read(stopProvider.notifier).polarAlign);

  /// Stop, in every running step: secondary, and never waiting on another call.
  Widget _stopButton() => TextButton(
        key: const Key('polar-align-stop'),
        style: _night ? TextButton.styleFrom(foregroundColor: AraColors.textPrimary) : null,
        onPressed: _stop,
        child: Text(context.l10n.polarStop),
      );

  /// A step's content in one calm column, centred under the title.
  Widget _centred(List<Widget> children, {double maxWidth = 520}) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      );

  /// No run: what the last one left to say, then Home or Start. The capture
  /// settings and the knobs sit under them, out of the way.
  Widget _readyBody(PolarAlignLive live) {
    final note = polarReadyNote(context.l10n, live);
    return _centred([
      if (note != null) ...[
        _callout(
          note.text,
          note.error ? AraColors.accentError : AraColors.textSecondary,
          note.error ? Icons.error_outline : Icons.history,
          key: const Key('polar-align-ready-note'),
        ),
        const SizedBox(height: 12),
      ],
      if (_status != null) ...[
        _callout(_status!, AraColors.accentError, Icons.error_outline, key: const Key('polar-align-action-error')),
        const SizedBox(height: 12),
      ],
      SizedBox(height: _short ? 8 : 24),
      ..._startModeChoice(),
      // One button of a hand's width, not a bar across the pane.
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: PolarReadyControl(
            primaryStyle: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            startBlocked: _cameraBusy,
          ),
        ),
      ),
      SizedBox(height: _short ? 16 : 32),
      Center(child: _captureSettings()),
      const SizedBox(height: 8),
      // #1736 the routine's knobs, collapsed.
      const PolarAdvancedRow(),
    ]);
  }

  /// Where the run starts, the profile's last choice selected: From Home
  /// (the pole in view) or From here (any clear sky; the rig checks its turn
  /// first). Saved on change; nothing until the profile is in (ADR 0015).
  List<Widget> _startModeChoice() {
    final settings = ref.watch(polarAlignSettingsProvider).value;
    if (settings == null) return const [];
    final l10n = context.l10n;
    final here = settings.startMode == PolarAlignStartModes.here;
    final southern = (ref.watch(siteSettingsProvider).value?.latitudeDeg ?? 0) < 0;
    return [
      Center(
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(l10n.paHereModeLabel, style: const TextStyle(fontSize: _textFont, color: AraColors.textSecondary)),
            SegmentedButton<String>(
              key: const Key('polar-align-start-mode'),
              showSelectedIcon: false,
              style: const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 44))),
              segments: [
                ButtonSegment(
                  value: PolarAlignStartModes.home,
                  label: Text(l10n.paHereModeHome),
                  icon: const Icon(Icons.home_outlined),
                ),
                ButtonSegment(
                  value: PolarAlignStartModes.here,
                  label: Text(l10n.paHereModeHere),
                  icon: const Icon(Icons.my_location),
                ),
              ],
              selected: {settings.startMode},
              onSelectionChanged: (selection) =>
                  _saveSettings((s) => s.copyWith(startMode: selection.first)),
            ),
          ],
        ),
      ),
      if (here) ...[
        const SizedBox(height: 8),
        Text(
          southern ? l10n.paHerePointSouth : l10n.paHerePointNorth,
          key: const Key('polar-align-start-here-hint'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: _textFont, color: AraColors.textSecondary),
        ),
      ],
      const SizedBox(height: 12),
    ];
  }

  /// A step that only needs watching (the measurement, the mount going Home,
  /// the verify solves): the camera, one calm line and Stop.
  Widget _workingBody(PolarAlignLive live) {
    final cameraLost = polarCameraLostText(context.l10n, live, ref.watch(guiderStatusProvider).value);
    // Centred in the height the camera gives the card beside it.
    final card = _card(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 24),
            PolarWorkingLine(
              polarFlowLine(context.l10n, live) ?? '',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
            ),
            // P1 the run turns less than the setting: say so.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: PolarSpreadNote(live: live),
            ),
            if (cameraLost != null)
              _callout(cameraLost, AraColors.accentError, Icons.videocam_off_outlined,
                  key: const Key('polar-align-camera-lost')),
            if (_status != null) ...[
              const SizedBox(height: 12),
              _callout(_status!, AraColors.accentError, Icons.error_outline),
            ],
            const SizedBox(height: 24),
            _stopButton(),
          ],
        ),
      ),
    );
    return FitBand(builder: (context, width, height) {
      if (width < (_short ? _shortWideBreakpoint : _wideBreakpoint)) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [_cameraCard(live, imageHeight: 240), const SizedBox(height: 12), card],
        );
      }
      // Camera card left with ~55% of the width, the line beside it. The
      // camera takes the height the window leaves, up to a 4:3 frame.
      final cameraWidth = (width - 12) * 11 / 20;
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: math.min(height, cameraWidth * 0.75 + _cameraChrome)),
          child: FitRow(flex: const [11, 9], spacing: 12, children: [_cameraCard(live), card]),
        ),
      );
    });
  }

  /// The verdict: under a quiet Returning Home… while the mount is on its
  /// way back, then with Done and Adjust again.
  Widget _verdictBody(PolarAlignLive live) {
    final l10n = context.l10n;
    final returning = polarFlowStep(live) == PolarFlowStep.returningHome;
    return SingleChildScrollView(
      child: _centred(maxWidth: 560, [
        _card(
          padding: EdgeInsets.symmetric(horizontal: 24, vertical: _short ? 20 : 36),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              PolarVerdictView(result: live.checkResult!),
              // P4 the repeat test's spread; P5 the guiding drift beside the result.
              PolarPrecisionView(live: live, fontSize: 16),
              if (live.driftCheck case final drift? when !returning) PolarDriftCheckView(drift: drift, fontSize: 16),
            ],
          ),
        ),
        if (_status != null) ...[
          const SizedBox(height: 12),
          _callout(_status!, AraColors.accentError, Icons.error_outline),
        ],
        SizedBox(height: _short ? 12 : 24),
        if (returning) ...[
          PolarWorkingLine(
            polarFlowLine(l10n, live) ?? l10n.polarReturningHome,
            style: const TextStyle(fontSize: _textFont, color: AraColors.textSecondary),
          ),
          const SizedBox(height: 8),
          Center(child: _stopButton()),
        ] else
          Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Tooltip(
                message: _cameraBusy ?? '',
                child: TextButton(
                  key: const Key('polar-align-adjust-again'),
                  onPressed: _busy || _cameraBusy != null ? null : _start,
                  child: Text(l10n.polarAdjustAgain),
                ),
              ),
              PolarMeasurePrecisionButton(blocked: _cameraBusy),
              FilledButton(
                key: const Key('polar-align-result-done'),
                onPressed: () => ref.read(polarAlignLiveProvider.notifier).dismissResult(),
                child: Text(l10n.polarDone),
              ),
            ],
          ),
      ]),
    );
  }

  Widget _adjustBody(PolarAlignLive live, Color color) {
    final cameraLost = polarCameraLostText(context.l10n, live, ref.watch(guiderStatusProvider).value);
    // #2072 inside the tolerance, but not with twice its 1σ: the screen says the
    // measurement cannot confirm it. Done never waits: it is the user's call.
    final unconfirmed = live.shifted
        ? null
        : polarUnconfirmedText(context.l10n, live.totalErrorArcmin, live.totalSigmaArcmin, _toleranceArcmin);
    return FitColumn(
      children: [
        if (live.shifted) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AraColors.accentBusy.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: PolarShiftNotice(
              style: const TextStyle(fontSize: _textFont, height: 1.3),
              beside: MediaQuery.sizeOf(context).width >= AraBreakpoints.sideBySide(context),
              onMeasureAgain:
                  _busy ? null : () => _run(context.l10n.polarActionMeasureAgain, (api) => api.measureAgain()),
            ),
          ),
          SizedBox(height: _short ? 8 : 12),
        ] else if (polarInitialErrorText(context.l10n, live.initialErrorArcmin) case final warning?) ...[
          _callout(
            warning,
            AraColors.accentBusy,
            Icons.warning_amber_outlined,
            key: const Key('polar-align-initial-error'),
          ),
          SizedBox(height: _short ? 8 : 12),
        ],
        // #1871 — no guide camera: the sky and the focus are not why.
        if (cameraLost != null) ...[
          _callout(cameraLost, AraColors.accentError, Icons.videocam_off_outlined,
              key: const Key('polar-align-camera-lost')),
          SizedBox(height: _short ? 8 : 12),
        ] else if (live.phase == PolarAlignStates.paused) ...[
          _callout(
            context.l10n.polarNoSolveRetrying,
            AraColors.accentBusy,
            Icons.cloud_outlined,
            key: const Key('polar-align-paused-banner'),
          ),
          SizedBox(height: _short ? 8 : 12),
        ] else if (live.consecutiveSolveFailures > 0) ...[
          _callout(
            context.l10n.polarNoSolveCount(live.consecutiveSolveFailures),
            AraColors.accentBusy,
            Icons.cloud_outlined,
            key: const Key('polar-align-retry-banner'),
          ),
          SizedBox(height: _short ? 8 : 12),
        ],
        FitFill(child: FitBand(builder: (context, width, height) {
          if (_short && width >= _shortWideBreakpoint) {
            // A laptop screen: camera and bullseye fill the band, the numbers
            // run in one strip beneath them.
            return FitColumn(children: [
              FitFill(
                child: FitRow(
                  flex: const [11, 9],
                  spacing: 12,
                  children: [
                    _cameraCard(live),
                    _alignmentCard(live, color, fill: true, readout: false),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _readoutStrip(live, color),
            ]);
          }
          if (width >= _wideBreakpoint) {
            // Both columns share the height the window leaves, so the card
            // edges line up: the camera image and the bullseye take what the
            // readouts don't need.
            return FitRow(
              flex: const [11, 9],
              spacing: 12,
              children: [
                FitColumn(children: [
                  FitFill(child: _cameraCard(live)),
                  if (!live.shifted) ...[
                    const SizedBox(height: 12),
                    _meaningCard(live, color),
                  ],
                ]),
                _alignmentCard(live, color, fill: true),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _cameraCard(live, imageHeight: 240),
              const SizedBox(height: 12),
              _alignmentCard(live, color),
              if (!live.shifted) ...[
                const SizedBox(height: 12),
                _meaningCard(live, color),
              ],
            ],
          );
        })),
        if (_status != null) ...[
          const SizedBox(height: 12),
          _callout(_status!, AraColors.accentError, Icons.error_outline),
        ],
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 12,
          children: [
            _captureSettings(),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _stopButton(),
                if (_single)
                  FilledButton.tonalIcon(
                    key: const Key('polar-align-take-frame'),
                    onPressed: _busy || live.frameInProgress
                        ? null
                        : () => _run(context.l10n.polarActionCapture, (api) => api.requestCapture()),
                    icon: const Icon(Icons.camera),
                    label: Text(context.l10n.polarTakeFrame),
                  ),
                FilledButton(
                  key: const Key('polar-align-done'),
                  onPressed: _busy ? null : () => _run(context.l10n.polarActionComplete, (api) => api.complete()),
                  child: Text(context.l10n.polarDone),
                ),
              ],
            ),
          ],
        ),
        if (unconfirmed != null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              unconfirmed,
              key: const Key('polar-align-unconfirmed'),
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: _smallFont, color: AraColors.accentBusy, height: 1.3),
            ),
          ),
        ],
      ],
    );
  }

  /// Bullseye, the total error as the one large figure, then Altitude and
  /// Azimuth side by side, each with the knob direction that closes it.
  /// [fill]: the card is stretched to its row's height and the bullseye
  /// centers in the spare room. [readout] false leaves the numbers to
  /// [_readoutStrip].
  Widget _alignmentCard(PolarAlignLive live, Color color, {bool fill = false, bool readout = true}) {
    final range = bullseyeRangeArcmin(live.totalErrorArcmin);
    final reticle = nearPoleReticle(live.totalErrorArcmin);
    final ring = reticle
        ? context.l10n.polarReticle(range.toStringAsFixed(0))
        : context.l10n.polarRing(range >= 60 ? '${(range / 60).toStringAsFixed(0)}°' : '${range.toStringAsFixed(0)}′');
    // Square, as large as the spare room allows up to a size that still reads
    // as an instrument rather than a poster.
    final bullseye = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560, maxHeight: 560),
      child: AspectRatio(
        aspectRatio: 1,
        child: CustomPaint(
          painter: BullseyePainter(
            dotFraction: bullseyeDotFraction(live.azErrorArcmin, live.altErrorArcmin, range, southern: _southern),
            zoneColor: color,
            reticle: reticle,
          ),
        ),
      ),
    );
    final body = [
          Row(
            children: [
              _sectionLabel(context.l10n.polarAlignmentHeader),
              const Spacer(),
              // The reticle label is the long one: scale it down in a narrow
              // column rather than overflow the header.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(ring,
                      key: const Key('polar-align-ring'),
                      style: const TextStyle(fontSize: _smallFont, color: AraColors.textSecondary, fontFeatures: _tabular)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (fill)
            FitFill(
              child: FitBand(
                builder: (context, width, height) => SizedBox(
                  height: math.max(height, _short ? 120.0 : 160.0),
                  child: Center(child: bullseye),
                ),
              ),
            )
          else
            bullseye,
          if (readout) ...[
          const SizedBox(height: 16),
          Column(
            key: const Key('polar-align-readout'),
            children: [
              _sectionLabel(context.l10n.polarTotalError),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  // #2072 the total with its 1σ: "+0.2′ ± 1.1′".
                  live.totalSigmaArcmin == null
                      ? formatArcmin(context.l10n, live.totalErrorArcmin)
                      : polarErrorWithSigmaText(context.l10n, formatArcmin(context.l10n, live.totalErrorArcmin), live.totalSigmaArcmin),
                  key: const Key('polar-align-total'),
                  style: TextStyle(
                    fontSize: _short ? _heroFontShort : _heroFont,
                    fontWeight: FontWeight.w300,
                    height: 1.05,
                    color: color,
                    fontFeatures: _tabular,
                  ),
                ),
              ),
              // P3 no σ from the rig: the number is not shown as exact.
              if (live.totalErrorArcmin != null && live.totalSigmaArcmin == null)
                Text(context.l10n.paAccuracyUnknownShort,
                    key: const Key('polar-accuracy-unknown'),
                    style: const TextStyle(fontSize: _smallFont, color: AraColors.textSecondary)),
              const SizedBox(height: 20),
              const Divider(height: 1, color: AraColors.frameDivider),
              const SizedBox(height: 18),
              PolarStale(
                live: live,
                child: IntrinsicHeight(
                  child: Row(
                    children: [
                      Expanded(child: _axisStat(context.l10n.polarAltitude, live.altErrorArcmin, live.altSigmaArcmin, polarAltHint(context.l10n, live.altErrorArcmin), color)),
                      const VerticalDivider(width: 1, color: AraColors.frameDivider),
                      Expanded(child: _axisStat(context.l10n.polarAzimuth, live.azErrorArcmin, live.azSigmaArcmin, polarAzHint(context.l10n, live.azErrorArcmin, southern: _southern), color, note: _azimuthNote(live.azErrorArcmin))),
                    ],
                  ),
                ),
              ),
              if (_bolt.nudge case final nudge?) ...[
                const SizedBox(height: 12),
                _nudgeLine(nudge),
              ],
              ..._readoutCaution(live),
              const SizedBox(height: 12),
              // #2072 what this number measures, so it can be set beside the guiding residual.
              Text(
                context.l10n.polarReadoutMeasures,
                key: const Key('polar-align-readout-measures'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: _smallFont, color: AraColors.textSecondary, height: 1.3),
              ),
            ],
          ),
          ],
    ];
    // Filling: the bullseye takes the card's spare height (FitRow/FitPane).
    return _card(child: fill ? FitColumn(children: body) : Column(children: body));
  }

  /// A short window's readout: the total error with its verdict, then the two
  /// axes with their knob directions, in one row.
  Widget _readoutStrip(PolarAlignLive live, Color color) {
    final total = live.totalErrorArcmin;
    // #2072 rated on the error plus twice its 1σ.
    final rating = total == null || live.shifted || live.measurementCameraMoves ? null : polarErrorRating(polarRatedArcmin(total, live.totalSigmaArcmin), context.l10n);
    final row = Row(
        key: const Key('polar-align-readout'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              children: [
                _sectionLabel(context.l10n.polarTotalError),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    total == null || live.totalSigmaArcmin == null
                        ? formatArcmin(context.l10n, total)
                        : polarErrorWithSigmaText(context.l10n, formatArcmin(context.l10n, total), live.totalSigmaArcmin),
                    key: const Key('polar-align-total'),
                    style: TextStyle(
                      fontSize: _axisFontShort,
                      fontWeight: FontWeight.w300,
                      height: 1.1,
                      color: color,
                      fontFeatures: _tabular,
                    ),
                  ),
                ),
                // P3 no σ from the rig: the number is not shown as exact.
                if (total != null && live.totalSigmaArcmin == null)
                  Text(context.l10n.paAccuracyUnknownShort,
                      key: const Key('polar-accuracy-unknown'),
                      style: const TextStyle(fontSize: _smallFont, color: AraColors.textSecondary)),
                if (rating != null) ...[
                  const SizedBox(height: 10),
                  Text(rating.$1, style: TextStyle(fontSize: _hintFontShort, fontWeight: FontWeight.w700, color: color)),
                ],
              ],
            ),
          ),
          Expanded(child: _axisStat(context.l10n.polarAltitude, live.altErrorArcmin, live.altSigmaArcmin, polarAltHint(context.l10n, live.altErrorArcmin), color)),
          Expanded(child: _axisStat(context.l10n.polarAzimuth, live.azErrorArcmin, live.azSigmaArcmin, polarAzHint(context.l10n, live.azErrorArcmin, southern: _southern), color, note: _azimuthNote(live.azErrorArcmin))),
        ],
      );
    return _card(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        children: [
          PolarStale(live: live, child: row),
          if (_bolt.nudge case final nudge?) ...[
            const SizedBox(height: 8),
            _nudgeLine(nudge),
          ],
          ..._readoutCaution(live),
        ],
      ),
    );
  }

  /// #2072 the readout's caution, amber, while the live readout runs: the
  /// camera sits where it reads the altitude bolt poorly. #2082 a measurement
  /// whose point stayed scattered after its retake says so too.
  List<Widget> _readoutCaution(PolarAlignLive live) => [
        // P3 whether the smoothed readout has settled; in Single, what to do.
        if (polarSteadyText(context.l10n, live, single: _single) != null) ...[
          const SizedBox(height: 12),
          Center(child: PolarSteadyIndicator(live: live, single: _single, fontSize: _smallFont)),
        ],
        if (live.readoutCaution == PolarAlignReadoutCautions.altitudeWeak &&
            (live.phase == PolarAlignStates.adjusting || live.phase == PolarAlignStates.paused)) ...[
          const SizedBox(height: 12),
          _callout(context.l10n.polarReadoutCautionAltitudeWeak, AraColors.accentBusy, Icons.warning_amber_outlined,
              key: const Key('polar-align-readout-caution')),
        ],
        if (live.measurementNoisy &&
            !live.shifted &&
            (live.phase == PolarAlignStates.adjusting || live.phase == PolarAlignStates.paused)) ...[
          const SizedBox(height: 12),
          _callout(context.l10n.polarNoisyMeasurement, AraColors.accentBusy, Icons.grain,
              key: const Key('polar-align-noisy')),
        ],
        if (live.measurementCameraMoves &&
            !live.shifted &&
            (live.phase == PolarAlignStates.adjusting || live.phase == PolarAlignStates.paused)) ...[
          const SizedBox(height: 12),
          _callout(context.l10n.polarCameraMovesReadout, AraColors.accentBusy, Icons.warning_amber_outlined,
              key: const Key('polar-align-camera-moves')),
        ],
      ];

  /// §45.16 the bolt-direction nudge, amber, under the knob directions.
  Widget _nudgeLine(bool altitude) => Row(
        key: const Key('polar-align-nudge'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.u_turn_left, size: 18, color: AraColors.accentBusy),
          const SizedBox(width: 8),
          Expanded(
            child: Text(altitude ? context.l10n.polarHintAltitudeWorse : context.l10n.polarHintAzimuthWorse,
                style: const TextStyle(fontSize: _smallFont, color: AraColors.accentBusy, height: 1.3)),
          ),
        ],
      );

  /// The total error translated for people who don't think in arcminutes:
  /// arcseconds, a plain-English verdict, worst-case star drift over a
  /// 5-minute exposure, and a Moon-width comparison.
  Widget _meaningCard(PolarAlignLive live, Color color) {
    final total = live.totalErrorArcmin;
    final offset = total == null ? null : formatPoleOffset(total, context.l10n);
    // #2072 rated on the error plus twice its 1σ: "0.2′ ± 1.3′" is not Excellent.
    final rated = total == null ? null : polarRatedArcmin(total, live.totalSigmaArcmin);
    final rating = rated == null ? null : polarErrorRating(rated, context.l10n);
    final drift = total == null ? null : maxDriftArcsec(total, 300);
    return _card(
      key: const Key('polar-align-meaning'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionLabel(context.l10n.polarQualityHeader),
          const SizedBox(height: 12),
          // Distance from the pole on the left, the verdict on the right.
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        offset?.$1 ?? '—',
                        style: TextStyle(
                            fontSize: _short ? _qualityFontShort : _qualityFont, fontWeight: FontWeight.w600, height: 1.1, fontFeatures: _tabular),
                      ),
                    ),
                    Text(
                      // P3 the distance with its 1σ, never a bare number.
                      offset == null
                          ? context.l10n.polarWaitingSolve
                          : '${offset.$2} · ${live.totalSigmaArcmin == null ? context.l10n.paAccuracyUnknownShort : '± ${formatPoleOffset(live.totalSigmaArcmin!, context.l10n).$1}'}',
                      style: const TextStyle(fontSize: 16, color: AraColors.textSecondary),
                    ),
                  ],
                ),
              ),
              if (rating != null) ...[
                const SizedBox(width: 16),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(polarErrorRatingIcon(rated!), size: 34, color: color),
                          const SizedBox(width: 10),
                          Text(rating.$1,
                              style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700, color: color)),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (rating != null) ...[
            const SizedBox(height: 14),
            Text(rating.$2, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w500)),
          ],
          const SizedBox(height: 18),
          const Divider(height: 1, color: AraColors.frameDivider),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _fact(
                  context.l10n.polarStarDrift,
                  drift == null
                      ? '—'
                      : context.l10n.polarDriftUpTo('${context.l10n.decimal(drift, drift < 10 ? 1 : 0)}″'),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: _fact(context.l10n.polarMoonCompare, total == null ? '—' : moonWidthComparison(context.l10n, total)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            context.l10n.polarUnitsNote,
            style: const TextStyle(fontSize: 13, color: AraColors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _fact(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: _textFont, color: AraColors.textSecondary)),
        const SizedBox(height: 4),
        Text(value,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600, fontFeatures: _tabular)),
      ],
    );
  }

  /// [note]: after the label, on its line (#2083: the azimuth's convention).
  Widget _axisStat(String label, double? value, double? sigma, (IconData, String) hint, Color color, {String? note}) {
    return Column(
      children: [
        if (note == null)
          Text(label, style: const TextStyle(fontSize: 16, color: AraColors.textSecondary))
        else
          // One line, scaled down in a narrow column: no room is taken from the readout.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text('$label · $note',
                key: const Key('polar-align-azimuth-note'),
                style: const TextStyle(fontSize: 16, color: AraColors.textSecondary)),
          ),
        const SizedBox(height: 2),
        // Scale down rather than overflow in a narrow (phone/tablet) column.
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            formatArcmin(context.l10n, value),
            style: TextStyle(
                fontSize: _short ? _axisFontShort : _axisFont, fontWeight: FontWeight.w600, height: 1.1, fontFeatures: _tabular),
          ),
        ),
        // P3 the axis's own 1σ, so the number never reads as exact.
        if (value != null)
          Text(
            sigma == null ? context.l10n.paAccuracyUnknownShort : '± ${formatSigmaArcmin(context.l10n, sigma)}',
            style: const TextStyle(fontSize: _smallFont, color: AraColors.textSecondary, fontFeatures: _tabular),
          ),
        const SizedBox(height: 10),
        // The knob direction as a bold tinted capsule — the thing to act on,
        // readable from the mount with less-than-perfect eyesight.
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: _short ? 4 : 8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(hint.$1, size: (_short ? _hintFontShort : _hintFont) + 4, color: color),
                const SizedBox(width: 8),
                Text(hint.$2, style: TextStyle(fontSize: _short ? _hintFontShort : _hintFont, fontWeight: FontWeight.w700, color: color)),
              ],
            ),
          ),
        ),
      ],
    );
  }



  /// Exposure box + Loop/Single switch. Saved to the profile; a running
  /// routine picks the change up on its next frame.
  Widget _captureSettings() {
    final loaded = ref.watch(polarAlignSettingsProvider);
    final settings = loaded.value;
    if (settings == null) {
      return SectionNotLoaded(section: loaded, padding: EdgeInsets.zero, onRetry: _loadSettings);
    }
    // One literal names both the visible label and the field for a screen reader.
    final exposureLabel = Text(
      context.l10n.polarExposure,
      style: const TextStyle(fontSize: _textFont, color: AraColors.textSecondary),
    );
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            exposureLabel,
            const SizedBox(width: 8),
            SizedBox(
              width: 96,
              child: Semantics(
                label: exposureLabel.data,
                child: TextField(
                  key: const Key('polar-align-exposure'),
                  controller: _exposureCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    isDense: true,
                    suffixText: 's', // l10n-ok
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _commitExposure(),
                  onTapOutside: (_) {
                    FocusScope.of(context).unfocus();
                    _commitExposure();
                  },
                ),
              ),
            ),
          ],
        ),
        SegmentedButton<String>(
          key: const Key('polar-align-mode'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: PolarAlignLoopModes.loop,
              label: Text(context.l10n.polarLoop),
              icon: const Icon(Icons.loop),
            ),
            ButtonSegment(
              value: PolarAlignLoopModes.single,
              label: Text(context.l10n.polarSingle),
              icon: const Icon(Icons.camera),
            ),
          ],
          selected: {settings.loopMode},
          onSelectionChanged: (selection) =>
              _saveSettings((s) => s.copyWith(loopMode: selection.first)),
        ),
      ],
    );
  }

  /// The guide camera's latest frame in a card, with the frame status under
  /// it. Tap the image to open it full size with zoom (focus, star shapes).
  /// [imageHeight] null: the image takes the card's spare height (the card
  /// needs a bounded height).
  Widget _cameraCard(PolarAlignLive live, {double? imageHeight}) {
    // #2082 the profile's camera set to main.
    final mainCamera = live.usesMainCamera;
    // The main camera's snapshot has no preview endpoint: the card shows the solve readout only.
    final jpeg = mainCamera ? null : ref.watch(polarAlignFrameProvider);
    final fill = imageHeight == null;
    final body = [
          Row(
            children: [
              _sectionLabel(mainCamera ? context.l10n.polarKnobCameraMain : context.l10n.polarKnobCameraGuide),
              const Spacer(),
              if (jpeg != null)
                Text(context.l10n.polarTapEnlarge,
                    style: const TextStyle(fontSize: _smallFont, color: AraColors.textSecondary)),
            ],
          ),
          const SizedBox(height: 10),
          _imageSlot(
            imageHeight,
            jpeg == null
                ? DecoratedBox(
                    decoration: BoxDecoration(
                      color: AraColors.frameDim,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.photo_camera_outlined, size: 28, color: AraColors.textDisabled),
                          const SizedBox(height: 8),
                          Text(mainCamera ? context.l10n.paNoPreview : context.l10n.bahtinovFrameWaiting,
                              style: const TextStyle(fontSize: _textFont, color: AraColors.textSecondary)),
                        ],
                      ),
                    ),
                  )
                // Rounded on the image itself, so a frame narrower than the
                // card is not boxed in black bars. FittedBox, not Center: the
                // frame scales UP to the card too (it sat at its own pixel
                // size in a big empty card at 4K).
                : FittedBox(
                    child: GestureDetector(
                      key: const Key('polar-align-live-view'),
                      onTap: () => _showFullFrame(jpeg),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(jpeg, gaplessPlayback: true, fit: BoxFit.contain),
                      ),
                    ),
                  ),
          ),
          _frameStatus(live),
    ];
    return _card(
      padding: const EdgeInsets.all(12),
      child: fill
          ? FitColumn(children: body)
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body),
    );
  }

  /// The camera image at [height], or taking the card's spare height (never
  /// under a size that still shows stars).
  Widget _imageSlot(double? height, Widget image) => height != null
      ? SizedBox(height: height, child: image)
      : FitFill(
          child: FitBand(
            builder: (context, width, h) =>
                SizedBox(height: math.max(h, _short ? 120.0 : 150.0), child: image),
          ),
        );

  /// The frame in progress (exposing → downloading/solving, with elapsed
  /// time) and the last finished frame's timings + solved pointing.
  Widget _frameStatus(PolarAlignLive live) {
    const style = TextStyle(fontSize: _smallFont, color: AraColors.textSecondary, fontFeatures: _tabular);
    final children = <Widget>[];
    final started = live.frameStartedAt;
    if (started != null) {
      final elapsed = DateTime.now().difference(started).inMilliseconds / 1000.0;
      final exposure = live.frameExposureSeconds ?? 0;
      final exposing = elapsed < exposure;
      children.add(ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: LinearProgressIndicator(
          value: exposing && exposure > 0 ? elapsed / exposure : null,
          minHeight: 2,
        ),
      ));
      children.add(const SizedBox(height: 6));
      children.add(Text(
        exposing
            ? context.l10n.polarFrameExposing(context.l10n.decimal(elapsed, 1), context.l10n.decimal(exposure, 1))
            : context.l10n.polarFrameSolving(context.l10n.decimal(elapsed, 1)),
        key: const Key('polar-align-frame-progress'),
        style: style,
      ));
    }
    final last = live.lastFrame;
    final exposure = last == null ? '' : _secondsLabel(context.l10n, last.exposureSeconds * 1000);
    final capture = last == null ? '' : _secondsLabel(context.l10n, last.captureMs);
    final solve = last?.solveMs == null ? '—' : _secondsLabel(context.l10n, last!.solveMs!);
    final pointing = last == null || !last.solved || last.raDeg == null || last.decDeg == null
        ? null
        : context.l10n.polarFramePointing(formatRaHms(last.raDeg!), formatDecDms(last.decDeg!));
    if (last != null && _short) {
      // A short window: timings and pointing on one line, so the image keeps
      // the card's height.
      children.add(Text(
        '${context.l10n.polarFrameTimes(exposure, capture, solve)} · '
        '${pointing ?? context.l10n.polarFrameNotSolved}',
        key: const Key('polar-align-last-frame'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: last.solved ? style : style.copyWith(color: AraColors.accentBusy),
      ));
    } else if (last != null) {
      children.add(Text(
        context.l10n.polarLastFrame(exposure, capture, solve),
        key: const Key('polar-align-last-frame'),
        style: style,
      ));
      children.add(Text(
        pointing == null ? context.l10n.polarDidNotSolve : context.l10n.polarSolvedAt(pointing),
        key: const Key('polar-align-last-solve'),
        style: last.solved ? style : style.copyWith(color: AraColors.accentBusy),
      ));
    }
    if (children.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  Widget _card({Key? key, required Widget child, EdgeInsets padding = const EdgeInsets.all(16)}) {
    return Container(
      key: key,
      padding: padding,
      decoration: BoxDecoration(
        color: AraColors.bgPanelAlt,
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }

  Widget _sectionLabel(String text) {
    return Text(
      text.toUpperCase(),
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.8,
        color: AraColors.textSecondary,
      ),
    );
  }

  /// Tinted inline notice: icon + message on a soft background.
  Widget _callout(String text, Color tint, IconData icon, {Key? key}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: tint),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, key: key, style: TextStyle(fontSize: _textFont, color: tint)),
          ),
        ],
      ),
    );
  }

}

/// Header icon: a polar-scope reticle (three rings + crosshair) with a green
/// dot on the pole.
class PolarScopeIconPainter extends CustomPainter {
  const PolarScopeIconPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 0.5;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = AraColors.textSecondary;
    for (final f in const [1.0, 2 / 3, 1 / 3]) {
      canvas.drawCircle(center, radius * f, line);
    }
    canvas.drawLine(center - Offset(radius, 0), center + Offset(radius, 0), line);
    canvas.drawLine(center - Offset(0, radius), center + Offset(0, radius), line);
    canvas.drawCircle(center, radius * 0.16, Paint()..color = AraColors.accentConnected);
  }

  @override
  bool shouldRepaint(PolarScopeIconPainter oldDelegate) => false;
}

