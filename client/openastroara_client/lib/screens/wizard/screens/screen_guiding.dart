import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../models/profile_draft.dart';
import '../../../state/guider/guider_equipment_state.dart';
import '../../../state/guider/guider_state.dart';
import '../../../state/profile_management_state.dart';
import '../../../state/wizard/profile_edit.dart';
import '../../../state/wizard_state.dart';
import '../../../theme/ara_colors.dart';
import '../../../util/guide_optics.dart';
import '../../../util/host_port.dart';
import '../../../state/guider/guider_choice_state.dart';
import '../../../widgets/profile/profile_import_flow.dart'
    show friendlyDaemonError;
import '../wizard_form_kit.dart';
import '../wizard_save.dart' show resolveGuiderSetupType;
import '../../../widgets/adaptive_controls.dart';

// ── shared parse helpers (same guards as the other wizard screens) ──────────

/// As [_assignDouble], for a whole number.
void _assignInt(
  AppLocalizations l10n,
  String raw,
  void Function(int?) set,
) {
  final v = l10n.readWhole(raw);
  if (v != null || raw.trim().isEmpty) set(v);
}

/// Assign a parsed double to the draft: clear on empty, but KEEP the prior
/// value on partial/invalid input (a lone "-" or "1." mid-keystroke) instead
/// of nulling it. Mirrors the guard in screen_profile_basics.dart.
void _assignDouble(
  AppLocalizations l10n,
  String raw,
  void Function(double?) set,
) {
  if (raw.trim().isEmpty) {
    set(null);
    return;
  }
  final v = l10n.readNumber(raw);
  if (v != null) set(v);
}

ProfileDraft _draftOf(WidgetRef ref) =>
    ref.read(wizardControllerProvider).draft;

/// The daemon's standard dark-exposure duration list (10 ms … 15 s), shared
/// with the §63.17 Setup-tab darks pane so the wizard's range picker and the
/// rebuild UI can never drift on the allowed steps.
const List<int> kGuideExposuresMs = [
  10, 20, 50, 100, 200, 500, 1000, 1500, 2000, 2500, 3000, //
  3500, 4000, 4500, 5000, 6000, 7000, 8000, 9000, 10000, 15000,
];

/// OpenAstro Guider's exposure label format: "0.05 s", "1.0 s", "15.0 s".
String guideExposureLabel(int ms) => ms < 1000
    ? '${(ms / 1000).toStringAsFixed(2)} s'
    : '${(ms / 1000).toStringAsFixed(1)} s';

/// The guiding step needs a guide-camera pick: the base profile names none,
/// the draft has none, and the guider offers cameras to pick from. A fresh
/// guider has no camera of its own, so a blank pick saves a profile whose
/// guiding, guide focus and polar alignment can never work. Offline (base
/// unread, no choices) never blocks. Pure — unit-tested.
bool guideCameraPickNeeded({
  required bool baseLoaded,
  required String? baseCamera,
  required String? draftCamera,
  required List<String>? cameraChoices,
}) {
  if (!baseLoaded || (baseCamera?.trim().isNotEmpty ?? false)) return false;
  if (draftCamera?.trim().isNotEmpty ?? false) return false;
  return cameraChoices != null && cameraChoices.isNotEmpty;
}

/// §76.2 Screen 4 — Guiding: the wizard's only REAL guiding decisions (guide
/// scope vs OAG, the guide exposure range, build-darks-now), with everything
/// tunable-but-defaultable in an Advanced disclosure. The exposure range is
/// one choice with two consumers — dark-library coverage AND the guider's
/// exposure bounds — so they cannot disagree (fast mounts want 0.5–2 s,
/// slower mounts want longer; the wizard must not guess).
class ScreenGuider extends ConsumerStatefulWidget {
  const ScreenGuider({super.key});
  @override
  ConsumerState<ScreenGuider> createState() => _ScreenGuiderState();
}

class _ScreenGuiderState extends ConsumerState<ScreenGuider> {
  late final GuiderSettings _g = _draftOf(ref).guider;

  /// The saved profile being edited: its values are known, and nothing here is
  /// filled in unless the user picks another guide camera.
  late final ProfileEditSession? _edit = ref.read(wizardControllerProvider).edit;

  // §63.19 — base-profile values the guide-setup UI must agree with the save
  // mapper about: new wizard profiles clone the active profile, so an
  // untouched dropdown means "keep the base setup type", and the OAG
  // focal-length preview must use the same reducer factor the save uses.
  // Nulls (offline / not yet loaded) fall back to guide_scope / 1.0 — the
  // same fallbacks applyDraftToPhd2 applies when the base is unavailable.
  String? _baseSetupType;
  double? _baseReducerFactor;
  // The base profile's guide-camera choice string: [_cameraEndpoint] falls
  // back to it when the picker is untouched this session (null draft), so the
  // mount/rotator server restriction holds without re-picking the camera
  // (review r4 — a cross-server pick would silently no-op on Save).
  String? _baseGuiderCamera;
  // True once the base profile was read: only then is "no base camera" known
  // rather than "offline", and only then does the camera gate apply.
  bool _baseLoaded = false;

  bool _testing = false;
  String? _testStatus;
  bool _testOk = false;

  // §76.1 pixel-size autofill bookkeeping: true when the shown value came off
  // the Alpaca driver (displayed as a read fact; the Advanced manual field
  // hides).
  bool _pixelSizeFromDriver = false;

  // Bumped when the saved pixel size comes back, so its field shows it.
  int _pixelFill = 0;

  @override
  void initState() {
    super.initState();
    // Re-derive the range gate from the persisted draft on every mount
    // (review r1): the controller resets step validity to true on ANY
    // navigation and Back is unguarded, so without this a Back → Next hop
    // would carry an inverted range straight past Next. Post-frame because
    // providers can't be written mid-build (same pattern as the §68.2
    // connect screen).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _setRange();
    });
    if (_edit?.saved case final saved?) {
      // [_baseLoaded] stays false: a saved profile without a guide camera may
      // stay without one.
      _baseSetupType = saved.guider.guiderSetupType;
      _baseReducerFactor = saved.optics.reducerFactor;
      _baseGuiderCamera = saved.guider.guiderCamera.isEmpty
          ? null
          : saved.guider.guiderCamera;
    } else {
      unawaited(_loadBaseGuideSetup());
    }
    // A guide camera may already be chosen (draft re-entry / base profile) —
    // try the pixel-size read for it on entry.
    final cam = _g.guiderCamera;
    if (_edit == null && cam != null && cam.isNotEmpty) {
      unawaited(_autofillPixelSize(cam));
    }
    // Populate the real Alpaca device names on entry so the pickers open with
    // actual cameras/mounts instead of the guider's generic driver labels.
    unawaited(_sweepAlpaca());
  }

  // Real device names, keyed "host:port|type/N": the guider choice module's,
  // shared with the §63.17 setup wizard (ADR 0013 rule 4).
  Map<String, String> get _alpacaNames =>
      ref.watch(guiderAlpacaDevicesProvider).names;
  bool _sweeping = false;

  /// Name the devices behind every Alpaca server known: the ones the daemon's
  /// choice strings name, plus a daemon-side discovery sweep (§63.20) so
  /// cameras on servers the guider isn't pointed at yet are pickable.
  /// Best-effort: failures leave generic labels.
  Future<void> _sweepAlpaca() async {
    final devices = ref.read(guiderAlpacaDevicesProvider.notifier);
    await devices.resolve(
        choiceEndpoints(ref.read(guiderEquipmentProvider).value?.choices),
        fresh: true);
    try {
      await devices.discover();
    } catch (_) {
      // No daemon / discovery unavailable: choice-string endpoints remain.
    }
  }

  /// Refresh-choices button action: re-read the daemon's lists AND re-sweep
  /// the network for Alpaca devices, so the tap always has a visible effect.
  Future<void> _refreshAll() async {
    setState(() => _sweeping = true);
    try {
      await ref.read(guiderEquipmentProvider.notifier).refresh();
      await _sweepAlpaca();
    } finally {
      if (mounted) setState(() => _sweeping = false);
    }
  }

  /// The selected guide camera's Alpaca server ("host:port"), or null — the
  /// guider has ONE Alpaca server per profile, derived from the camera, so
  /// mount/rotator pickers only offer devices on that server. Falls back to
  /// the BASE profile's camera when the picker is untouched this session
  /// (review r4): the restriction must hold for a user who only came to add
  /// a mount/rotator.
  String? get _cameraEndpoint {
    final choice = (_g.guiderCamera?.isNotEmpty ?? false)
        ? _g.guiderCamera!
        : (_baseGuiderCamera ?? '');
    final e = parseAlpacaChoiceEndpoint(choice);
    return e == null ? null : '${e.host}:${e.port}';
  }

  bool get _cameraPickNeeded => guideCameraPickNeeded(
        baseLoaded: _baseLoaded,
        baseCamera: _baseGuiderCamera,
        draftCamera: _g.guiderCamera,
        cameraChoices: ref.read(guiderEquipmentProvider).value?.choices?.cameras,
      );

  /// The effective Guide Camera (the pick, else the base profile's) is the
  /// Main Camera the user assigned: the daemon refuses that at Save.
  bool get _guideIsMainCamera {
    final d = _draftOf(ref);
    // Saved that way: an edit that left both cameras alone is not held up.
    if (_edit?.camerasUntouched ?? false) return false;
    final id = d.equipment.cameraDeviceId;
    if (id == null) return false;
    final pick = (_g.guiderCamera?.isNotEmpty ?? false)
        ? _g.guiderCamera
        : _baseGuiderCamera;
    return guideCameraIsMainCamera(pick, d.deviceEndpoints[id] ?? const []);
  }

  /// The number fields whose text cannot be read.
  final _badFields = <Object>{};

  // A field that goes away reports from its dispose, where no provider may
  // change.
  void _fieldError(Object field, bool bad) => scheduleMicrotask(() {
    if (!mounted) return;
    bad ? _badFields.add(field) : _badFields.remove(field);
    _publishValid();
  });

  /// Publish the step's validity to the shell's Next gate: an unreadable
  /// number, an inverted exposure range, a missing guide camera or a Guide
  /// Camera that is the Main Camera all hold Next.
  void _publishValid() {
    ref.read(wizardStepValidProvider.notifier).setValid(
        _badFields.isEmpty &&
            _g.darkMinExposureMs <= _g.darkMaxExposureMs &&
            !_cameraPickNeeded &&
            !_guideIsMainCamera);
  }

  /// Shared picker over daemon choice strings + synthesized Alpaca devices,
  /// labeled with real device names. Blank = keep the base profile's pick
  /// ([blankLabel] says what that is).
  ///
  /// [onPick] receives the RAW selection — '' for the blank entry — because
  /// the draft fields distinguish '' (explicit "keep guider's current",
  /// clears a stored override on Save) from null (untouched, keeps the base
  /// profile's value). Collapsing '' to null here made the blank entry a
  /// no-op for mount/aux/rotator (review r3); each call site owns the map.
  /// The guide mount the user picked, else the one mount on the guide
  /// camera's Alpaca server (most rigs have one): setup fills it in, so the
  /// guider is never left with no mount to pulse. Written into the draft so
  /// Save keeps it.
  String? _guideMountOrOnly() {
    final picked = _g.guiderMount;
    if (picked != null && picked.isNotEmpty &&
        picked.trim() != 'Alpaca Mount') {
      return picked;
    }
    if (_edit?.guideCameraUntouched ?? false) return picked;
    final only = onlyAlpacaChoiceOn(
        'telescope', 'Mount', _alpacaNames, _cameraEndpoint);
    if (only != null) {
      _g.guiderMount = only;
      _edit?.guideMountFilled = only;
    }
    return only ?? picked;
  }

  Widget _choicePicker({
    required String label,
    required String? current,
    required List<String> options,
    required String alpacaType,
    required void Function(String) onPick,
    String blankLabel = "(keep guider's current)",
    String? helperText,
  }) {
    final values = <String>{
      '',
      ...options,
      if (current != null && current.isNotEmpty) current,
    };
    return WizardDropdown<String>(
      label: label,
      helperText: helperText,
      value: values.contains(current ?? '') ? (current ?? '') : '',
      entries: [
        for (final v in values)
          DropdownMenuEntry(
              value: v,
              label: v.isEmpty
                  ? blankLabel
                  : friendlyAlpacaChoiceLabel(v, alpacaType, _alpacaNames)),
      ],
      onChanged: (v) {
        if (v != null) onPick(v);
      },
    );
  }

  Future<void> _loadBaseGuideSetup() async {
    final api = ref.read(profileApiProvider);
    if (api == null) return;
    try {
      final phd2 = await api.getPhd2Settings();
      final optics = await api.getOptics();
      if (!mounted) return;
      setState(() {
        _baseSetupType = phd2.guiderSetupType;
        _baseReducerFactor = optics.reducerFactor;
        _baseGuiderCamera =
            phd2.guiderCamera.isEmpty ? null : phd2.guiderCamera;
        _baseLoaded = true;
      });
      _publishValid();
    } catch (_) {
      // Offline / no daemon — keep the guide_scope / 1.0 fallbacks.
    }
  }

  /// §76.1 — the guide camera's pixel size is a DEVICE fact: read it off the
  /// camera's Alpaca driver (daemon-relayed, §63.20 endpoint) instead of
  /// asking. Best-effort; a failure leaves the Advanced manual field in play.
  ///
  /// In an edit it goes on after this step is left, and fills only an empty
  /// size: the old one is the old camera's, and a typed one is the user's.
  Future<void> _autofillPixelSize(String cameraChoice) async {
    final endpoint = parseAlpacaChoiceEndpoint(cameraChoice);
    if (endpoint == null) return;
    final api = ref.read(guiderEquipmentApiProvider);
    if (api == null) return;
    try {
      final size = await api.getAlpacaCameraPixelSize(
        host: endpoint.host,
        port: endpoint.port,
        device: endpoint.device,
      );
      if (size == null || size <= 0) return;
      if (_edit == null ? !mounted : _g.guidePixelSizeUm != null) return;
      // Another camera was picked while this one was asked.
      if (_g.guiderCamera != cameraChoice) return;
      _g.guidePixelSizeUm = size;
      if (mounted) setState(() => _pixelSizeFromDriver = true);
    } catch (_) {
      // Manual entry remains — the field never blocks on the driver.
    }
  }

  /// Ask the DAEMON to reach the guider at the entered host:port — the
  /// connection under test is server→OpenAstro Guider (the SBC's network), not this
  /// client's. POST /equipment/guider/connect is 202-accepted; poll the
  /// status until the link resolves.
  Future<void> _testConnection() async {
    final api = ref.read(guiderApiProvider);
    if (api == null) {
      setState(() => _testStatus =
          'Not connected to a server — the server is what talks to OpenAstro Guider.');
      return;
    }
    // Same parser as the save mapper (applyDraftToPhd2) so the tested target
    // and the saved target can't drift — incl. IPv6 literal handling.
    final parsed = parseHostPort(_g.hostPort);
    final host = parsed.host ?? 'localhost';
    final port = parsed.port ?? 4400;
    setState(() {
      _testing = true;
      _testOk = false;
      _testStatus = null;
    });
    try {
      await api.connect(host: host, port: port);
      // The connect is async on the daemon — poll briefly for the outcome.
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!mounted) return;
        final status = await api.getStatus();
        if (status?.isConnected ?? false) {
          setState(() {
            _testOk = true;
            _testStatus = 'Connected to ${status!.name} at $host:$port.';
          });
          return;
        }
      }
      if (!mounted) return;
      setState(() => _testStatus =
          'No OpenAstro Guider answered at $host:$port within 10 s. Check that OpenAstro Guider is '
          'running on that machine and its server is enabled '
          '(Tools → Enable Server).');
    } catch (e) {
      if (!mounted) return;
      setState(() => _testStatus =
          friendlyDaemonError(e, fallback: "Couldn't reach OpenAstro Guider at $host:$port"));
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  /// Publish range sanity to the shell's Next gate. Dropdown steps make an
  /// inverted range user-reachable (pick shortest > longest), and it would
  /// silently corrupt BOTH consumers (darks coverage + guider bounds).
  void _setRange({int? minMs, int? maxMs}) {
    setState(() {
      if (minMs != null) _g.darkMinExposureMs = minMs;
      if (maxMs != null) _g.darkMaxExposureMs = maxMs;
    });
    _publishValid();
  }

  /// The steps to choose from; a saved value between them (set in Settings) is
  /// offered too, so an edit shows what the profile holds.
  List<int> _exposures(int now) => _edit == null || kGuideExposuresMs.contains(now)
      ? kGuideExposuresMs
      : ([...kGuideExposuresMs, now]..sort());

  @override
  Widget build(BuildContext context) {
    // Choices arriving (or vanishing) can flip the camera gate.
    ref.listen(guiderEquipmentProvider, (_, _) => _publishValid());
    final rangeInvalid = _g.darkMinExposureMs > _g.darkMaxExposureMs;
    return WizardScreenScaffold(
      step: 4,
      onUnreadable: _fieldError,
      intro: _edit != null ? context.l10n.wizardEditGuidingIntro : 'Three decisions: how you guide, your exposure range, and '
          'whether to shoot the dark library now (the scope is covered '
          'anyway — perfect darks weather). Everything else is defaulted '
          'under Advanced.',
      children: [
        WizardTextField(
          label: 'OpenAstro Guider host:port',
          initialValue: _g.hostPort,
          hint: 'localhost:4400',
          onChanged: (v) {
            final t = v.trim();
            if (t.isNotEmpty) {
              _g.hostPort = t;
            } else if (_edit case final edit?) {
              edit.restore(const {'host'});
            } else {
              _g.hostPort = 'localhost:4400';
            }
          },
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              OutlinedButton.icon(
                onPressed: _testing ? null : () => unawaited(_testConnection()),
                icon: _testing
                    ? const SizedBox(
                        width: 16, height: 16,
                        child: AdaptiveProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.network_check, size: 18),
                label: const Text('Test connection'),
              ),
              if (_testStatus != null) ...[
                const SizedBox(height: 4),
                Text(
                  _testStatus!,
                  style: TextStyle(
                    fontSize: 12,
                    color: _testOk
                        ? AraColors.accentConnected
                        : AraColors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        // §63.17 — guide-camera pick from the daemon's own choice strings,
        // with the §76.1 pixel-size read on every pick. The current draft
        // value stays representable even when the guider is disconnected.
        Builder(builder: (context) {
          final equipment = ref.watch(guiderEquipmentProvider);
          final choices = equipment.value?.choices;
          final base = _baseGuiderCamera;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _choicePicker(
                label: 'Guide camera',
                current: _g.guiderCamera,
                options: mergedAlpacaOptions(
                    choices?.cameras ?? const [], 'camera', 'Camera',
                    _alpacaNames),
                alpacaType: 'camera',
                blankLabel: base == null
                    ? 'Pick a guide camera'
                    : '(keep ${friendlyAlpacaChoiceLabel(base, 'camera', _alpacaNames)})',
                helperText: _guideIsMainCamera
                    ? context.l10n.wizardGuideCameraIsMainCamera
                    : _cameraPickNeeded
                        ? kNoGuideCameraWarning
                        : null,
                onPick: (v) {
                  // Camera has no ''-vs-null distinction: blank = untouched.
                  final sel = v.isEmpty ? null : v;
                  // Back to the saved camera, or to "keep" it: the saved pick.
                  final saved = _edit;
                  if (saved != null && (sel == null || sel == _baseGuiderCamera)) {
                    setState(() {
                      saved.restoreGuideCamera();
                      _pixelSizeFromDriver = false;
                      _pixelFill++;
                    });
                    _publishValid();
                    return;
                  }
                  setState(() {
                    saved?.leaveGuideCamera();
                    _pixelFill++;
                    // #1308 / #1861 — one pick: camera, UniqueID and server.
                    _g.guiderPick = sel == null
                        ? null
                        : ref
                            .read(guiderAlpacaDevicesProvider.notifier)
                            .pick(sel);
                    _pixelSizeFromDriver = false;
                  });
                  _publishValid();
                  if (sel != null) {
                    final read = _autofillPixelSize(sel);
                    saved?.guideCameraRead = read;
                    unawaited(read);
                  }
                },
              ),
              _choicePicker(
                label: 'Guide mount (pulse target)',
                current: _guideMountOrOnly(),
                options: mergedAlpacaOptions(
                    choices?.mounts ?? const [], 'telescope', 'Mount',
                    _alpacaNames,
                    onlyEndpoint: _cameraEndpoint),
                alpacaType: 'telescope',
                onPick: (v) => setState(() {
                  _g.guiderMount = v;
                  _edit?.guideMountFilled = null;
                }),
              ),
              _choicePicker(
                label: 'Aux mount (optional)',
                current: _g.guiderAuxMount,
                options: choices?.auxMounts ?? const [],
                alpacaType: 'telescope',
                onPick: (v) => setState(() => _g.guiderAuxMount = v),
              ),
              _choicePicker(
                label: 'Rotator (optional)',
                current: _g.guiderRotator,
                options: mergedAlpacaOptions(
                    choices?.rotators ?? const [], 'rotator', 'Rotator',
                    _alpacaNames,
                    onlyEndpoint: _cameraEndpoint),
                alpacaType: 'rotator',
                onPick: (v) => setState(() => _g.guiderRotator = v),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(children: [
                  OutlinedButton.icon(
                    onPressed: equipment.isLoading || _sweeping
                        ? null
                        : () => unawaited(_refreshAll()),
                    icon: _sweeping
                        ? const SizedBox(
                            width: 16, height: 16,
                            child: AdaptiveProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh, size: 18),
                    label: const Text('Refresh choices'),
                  ),
                  if (_pixelSizeFromDriver) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Pixel size: ${_g.guidePixelSizeUm} µm — read from '
                        'the camera driver.',
                        style: const TextStyle(
                            fontSize: 12, color: AraColors.accentConnected),
                      ),
                    ),
                  ],
                ]),
              ),
            ],
          );
        }),
        // §63.19 — guide scope vs OAG (OAG derives the focal length from the
        // main optics; the wizard already read those from Alpaca).
        WizardDropdown<String>(
          label: 'Guide setup',
          value: resolveGuiderSetupType(
              _g.setupType, _baseSetupType ?? 'guide_scope'),
          entries: const [
            DropdownMenuEntry(value: 'guide_scope', label: 'Guide scope'),
            DropdownMenuEntry(value: 'oag', label: 'Off-axis guider (OAG)'),
          ],
          onChanged: (v) => setState(() => _g.setupType = v),
        ),
        if (resolveGuiderSetupType(
                _g.setupType, _baseSetupType ?? 'guide_scope') ==
            'oag')
          Builder(builder: (context) {
            final mainFl = _draftOf(ref).telescope.focalLengthMm ?? 0;
            // Same reducer rule as applyDraftToPhd2 (the draft's reducer when
            // set, else the base profile's), so the previewed number is the
            // persisted number.
            final derived = derivedOagGuideFocalLength(
                mainFl,
                effectiveOagReducerFactor(
                    _draftOf(ref).telescope.reducerFactor ?? _baseReducerFactor));
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                derived == 0
                    ? 'Guide focal length: derived from the main optics — '
                        'fix the telescope focal length on the equipment '
                        'screen first.'
                    : 'Guide focal length: $derived mm '
                        '(derived from the main optics).',
                style: const TextStyle(
                    fontSize: 12, color: AraColors.textSecondary),
              ),
            );
          })
        else
          WizardTextField(
            label: 'Guide scope focal length (mm)',
            initialValue: _g.guideFocalLengthMm?.toString(),
            keyboardType: TextInputType.number,
            inputFormatters: WizardInput.unsignedInt,
            onChanged: (v) =>
                _assignInt(context.l10n, v, (n) => _g.guideFocalLengthMm = n),
          ),
        const WizardSectionHeader('Guide exposure range'),
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(children: [
            Expanded(
              child: WizardDropdown<int>(
                label: 'Shortest',
                value: _exposures(_g.darkMinExposureMs).contains(_g.darkMinExposureMs)
                    ? _g.darkMinExposureMs
                    : 1000,
                entries: [
                  for (final ms in _exposures(_g.darkMinExposureMs))
                    DropdownMenuEntry(value: ms, label: guideExposureLabel(ms)),
                ],
                onChanged: (v) => _setRange(minMs: v),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: WizardDropdown<int>(
                label: 'Longest',
                value: _exposures(_g.darkMaxExposureMs).contains(_g.darkMaxExposureMs)
                    ? _g.darkMaxExposureMs
                    : 6000,
                entries: [
                  for (final ms in _exposures(_g.darkMaxExposureMs))
                    DropdownMenuEntry(value: ms, label: guideExposureLabel(ms)),
                ],
                onChanged: (v) => _setRange(maxMs: v),
              ),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            rangeInvalid
                ? 'Shortest exposure must not exceed the longest.'
                : 'One choice, two consumers: the dark library covers exactly '
                    'this range, and guiding stays within it — they can never '
                    'disagree. Fast mounts (iOptron-class) often guide best '
                    'short (0.5–2 s); slower mounts may want 2–4 s.',
            style: TextStyle(
              fontSize: 12,
              color: rangeInvalid
                  ? AraColors.accentError
                  : AraColors.textSecondary,
            ),
          ),
        ),
        // Saving an edit never takes darks: the scope may be under the stars.
        if (_edit == null) Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.l10n.darksWizardToggle),
            subtitle: Text(context.l10n.darksWizardToggleHint),
            value: _g.buildDarksOnFinish,
            onChanged: (v) =>
                setState(() => _g.buildDarksOnFinish = v),
          ),
        ),
        // Advanced: tunables with good defaults — a disclosure, not a step
        // (§76.1).
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(top: 8),
          title: Text('Advanced',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: AraColors.textSecondary)),
          children: [
            if (!_pixelSizeFromDriver)
              WizardTextField(
                key: ValueKey('guide-pixel-size-$_pixelFill'),
                label: 'Guide pixel size (µm)',
                initialValue: _g.guidePixelSizeUm?.toString(),
                helperText: 'Normally read from the camera driver — only '
                    'needed for a non-Alpaca guide camera.',
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: WizardInput.unsignedDecimal,
                onChanged: (v) =>
                    _assignDouble(context.l10n, v, (d) => _g.guidePixelSizeUm = d),
              ),
            WizardTextField(
              label: 'Dither (main-camera pixels)',
              initialValue: _g.ditherMainPx.toString(),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: WizardInput.unsignedDecimal,
              onChanged: (v) => _assignDouble(context.l10n, v, (d) {
                if (d != null) _g.ditherMainPx = d;
                if (d == null) _edit?.restore(const {'dither_main_px'});
              }),
            ),
            WizardTextField(
              label: 'Settle tolerance (arc-seconds)',
              initialValue: _g.settleArcsec.toString(),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: WizardInput.unsignedDecimal,
              onChanged: (v) => _assignDouble(context.l10n, v, (d) {
                if (d != null) _g.settleArcsec = d;
                if (d == null) _edit?.restore(const {'settle_arcsec'});
              }),
            ),
            WizardTextField(
              label: 'Settle time (s)',
              initialValue: _g.settleDuration.inSeconds.toString(),
              keyboardType: TextInputType.number,
              inputFormatters: WizardInput.unsignedInt,
              onChanged: (v) => _assignInt(context.l10n, v, (s) {
                if (s != null) _g.settleDuration = Duration(seconds: s);
                if (s == null) _edit?.restore(const {'settle_time_sec'});
              }),
            ),
          ],
        ),
      ],
    );
  }
}
