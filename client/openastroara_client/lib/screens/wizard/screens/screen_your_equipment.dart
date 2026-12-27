import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../models/equipment_readiness.dart';
import '../../../models/profile_draft.dart';
import '../../../models/solver_recommendation.dart';
import '../../../models/switch_device.dart' show CoolingFan, SwitchDevice;
import '../../../state/equipment/switch_state.dart';
import '../../../services/equipment_discovery_api.dart';
import '../../../state/saved_server_state.dart';
import '../../../state/settings/cooling_fan_state.dart';
import '../../../state/settings/equipment_connection_state.dart';
import '../../../state/wizard/equipment_slots.dart';
import '../../../state/wizard/profile_edit.dart';
import '../../../state/wizard_state.dart';
import '../../../state/wizard/equipment_readiness_state.dart';
import '../../../theme/ara_colors.dart';
import '../../../widgets/equipment/cooling_fan_picker.dart';
import '../wizard_facts_apply.dart';
import '../wizard_form_kit.dart';
import '../wizard_rig_fields.dart';
import '../wizard_save.dart' show seedReducerFromBaseProfile;
import 'screen_equipment_discovery.dart'
    show DeviceChoice, DiscoverySheet, equipmentDiscoveryApiFactoryProvider;
import '../../../util/friendly_error.dart';
import '../../../l10n/l10n.dart';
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

void _assignDouble(
  AppLocalizations l10n,
  String raw,
  void Function(double?) set, {
  bool thousands = false,
}) {
  if (raw.trim().isEmpty) {
    set(null);
    return;
  }
  final v = l10n.readNumber(raw, thousands: thousands);
  if (v != null) set(v);
}

/// The filter names in a typed list with commas between them. A [known] name
/// with a comma of its own stays whole ("L-eXtreme, 7nm").
@visibleForTesting
List<String> filterNamesIn(String text, {Iterable<String> known = const []}) {
  final whole = [
    for (final n in known)
      if (n.trim().contains(',')) RegExp.escape(n.trim()),
  ]..sort((a, b) => b.length.compareTo(a.length));
  final name = RegExp(
    '\\s*(${[...whole, '[^,]+'].join('|')})\\s*(?:,|\$)',
    caseSensitive: false,
  );
  return [
    for (final m in name.allMatches(text))
      if (m[1]!.trim() case final n when n.isNotEmpty) n,
  ];
}

/// The five fact-bearing device types that get a full readiness card
/// (§76.3); everything else is a name-only row in "Other equipment".
const List<EquipmentDeviceType> _factTypes = [
  EquipmentDeviceType.camera,
  EquipmentDeviceType.mount,
  EquipmentDeviceType.filterWheel,
  EquipmentDeviceType.focuser,
  EquipmentDeviceType.rotator,
];

const List<EquipmentDeviceType> _otherTypes = [
  EquipmentDeviceType.dome,
  EquipmentDeviceType.weather,
  EquipmentDeviceType.safetyMonitor,
  EquipmentDeviceType.flatPanel,
];

String _typeLabel(AppLocalizations l, EquipmentDeviceType t) => switch (t) {
      EquipmentDeviceType.camera => l.wizardReviewSlotCamera,
      EquipmentDeviceType.mount => l.wizardEquipmentMount,
      EquipmentDeviceType.filterWheel => l.wizardReviewSlotFilterWheel,
      EquipmentDeviceType.focuser => l.wizardReviewSlotFocuser,
      EquipmentDeviceType.rotator => l.wizardReviewSlotRotator,
      EquipmentDeviceType.dome => l.wizardReviewSlotDome,
      EquipmentDeviceType.weather => l.wizardEquipmentConditions,
      EquipmentDeviceType.safetyMonitor => l.wizardReviewSlotSafety,
      EquipmentDeviceType.flatPanel => l.wizardReviewSlotFlatPanel,
      EquipmentDeviceType.switchDevice => l.wizardReviewSlotSwitches(1),
      EquipmentDeviceType.guider => l.deviceGuider,
    };

/// What a card calls a device whose name is not known.
String _noNameLabel(AppLocalizations l, EquipmentDeviceType t) =>
    t == EquipmentDeviceType.mount ? l.wizardReviewSlotMount : _typeLabel(l, t);

/// §76.2 Screen 3 — "Your equipment": discover, auto-assign, then VERIFY.
/// Facts are read from Alpaca and shown on a card per device; a gap deep-links
/// to the device's Alpaca setup page (AlpacaBridge owns device facts — §76.1)
/// with a Recheck to re-read. Ara-only tunables live in a per-card Details
/// disclosure, defaulted so the happy path never opens it.
class ScreenYourEquipment extends ConsumerStatefulWidget {
  const ScreenYourEquipment({super.key});

  @override
  ConsumerState<ScreenYourEquipment> createState() =>
      _ScreenYourEquipmentState();
}

class _ScreenYourEquipmentState extends ConsumerState<ScreenYourEquipment> {
  late final ProfileDraft _draft;

  /// The saved profile being edited. Its slots hold the devices it remembers,
  /// and this step neither assigns nor connects one: a pick is connected on
  /// Save.
  late final ProfileEditSession? _edit;

  bool _preparing = false;
  String? _prepareError;

  /// The fields whose text cannot be saved; the step waits for them.
  final _badFields = <Object>{};

  // A field that goes away reports from its dispose, where no provider may
  // change.
  void _fieldError(Object field, bool bad) => scheduleMicrotask(() {
    if (!mounted) return;
    bad ? _badFields.add(field) : _badFields.remove(field);
    ref.read(wizardStepValidProvider.notifier).setValid(_badFields.isEmpty);
  });

  @override
  void initState() {
    super.initState();
    final wizard = ref.read(wizardControllerProvider);
    _draft = wizard.draft;
    _edit = wizard.edit;
    if (_edit != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_prepare());
      // §36.10 — seeded here, not only when Details opens, so a user who never
      // expands it still reviews and saves the cloned profile's reducer.
      if (mounted) unawaited(seedReducerFromBaseProfile(ref, _draft));
    });
  }

  /// Entry pass: auto-assign any unassigned slot with exactly one discovered
  /// device (first entry only — re-entry respects explicit user clears), then
  /// read every assigned fact-bearing device in parallel.
  Future<void> _prepare() async {
    // The awaitable variant: entry via post-frame can beat the saved-server
    // storage read, and "still loading" must not collapse into "no server".
    final server = await ref.read(activeServerFutureProvider.future);
    if (!mounted) return;
    if (server == null) {
      setState(() => _prepareError = context.l10n.deviceChooserNotConnected);
      return;
    }
    setState(() {
      _preparing = true;
      _prepareError = null;
    });
    try {
      if (!_draft.equipmentAutoAssigned) {
        final api = ref.read(equipmentDiscoveryApiFactoryProvider)(server);
        try {
          await Future.wait([
            for (final t in [..._factTypes, ..._otherTypes])
              if (_draft.equipment.of(t) == null) _autoAssign(api, t),
            // Switches are multi-instance so "assign them all" is unambiguous
            // (unlike two cameras) — a rig's power/dew hubs are all wanted.
            if (_draft.equipment.switchDeviceIds.isEmpty)
              _autoAssignSwitches(api),
          ]);
        } finally {
          api.close();
        }
        _draft.equipmentAutoAssigned = true;
      }
      if (!mounted) return;
      setState(() {}); // show the assigned slots before the reads land
      // Deliberately re-read on EVERY entry (not just the first): the cards
      // display live hardware truth, and the user's fix-in-AlpacaBridge →
      // come-back loop depends on re-entry re-verifying. Cheap in practice —
      // already-connected devices answer the first ~750 ms status poll; the
      // ~15 s worst case only applies to a device that is actually
      // connecting, during which its card shows the reading spinner.
      await ref
          .read(wizardEquipmentReadinessProvider.notifier)
          .readAll(server, _draft.equipment);
      // Deliberately broad (same never-crash contract as _autoAssign): any
      // throwable lands in the retryable banner, not an unhandled async error.
      // ignore: avoid_catches_without_on_clauses
    } catch (e) {
      if (mounted) {
        final l = context.l10n;
        setState(() => _prepareError =
            l.wizardEquipmentSearchFailed(failureReason(l, e)));
      }
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  /// One slot's auto-assign: a single discovered device claims the slot;
  /// zero or several leave it for the user (ambiguity gets a question, per
  /// §76.2 — never a guess between two cameras). Discovery errors leave the
  /// slot unassigned; the card's Choose path retries interactively. The
  /// daemon's manual filter wheel (#1298) is in every filter-wheel listing, so
  /// it never counts: a hand-swapped wheel is the user's choice, not a guess.
  Future<void> _autoAssign(
      EquipmentDiscoveryApi api, EquipmentDeviceType type) async {
    try {
      final devices = (await api.discover(type))
          .where((d) => !d.isManualFilterWheel)
          .toList();
      if (devices.length == 1) {
        _draft.equipment.assign(type, devices.single.uniqueId);
        _draft.deviceNames[devices.single.uniqueId] = devices.single.name;
        _draft.deviceEndpoints[devices.single.uniqueId] =
            devices.single.alpacaEndpoints;
      }
      // Deliberately broad: this screen's contract is never-crash — any
      // throwable (incl. an Error from a malformed response) leaves the slot
      // unassigned; the row's Choose affordance surfaces errors interactively.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {}
  }

  /// Auto-add EVERY discovered switch hub (first entry only — the guard in
  /// [_prepare] keeps re-entry from resurrecting hubs the user removed).
  /// Same never-crash contract as [_autoAssign].
  Future<void> _autoAssignSwitches(EquipmentDiscoveryApi api) async {
    try {
      final devices = await api.discover(EquipmentDeviceType.switchDevice);
      for (final d in devices) {
        if (!_draft.equipment.switchDeviceIds.contains(d.uniqueId)) {
          _draft.equipment.switchDeviceIds.add(d.uniqueId);
          _draft.deviceNames[d.uniqueId] = d.name;
        }
      }
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {}
  }

  Future<void> _choose(EquipmentDeviceType type) async {
    final server = ref.read(activeServerProvider);
    final api =
        server == null ? null : ref.read(equipmentDiscoveryApiFactoryProvider)(server);
    final picked = await showModalBottomSheet<DeviceChoice>(
      context: context,
      backgroundColor: AraColors.bgPanel,
      isScrollControlled: true,
      builder: (_) => DiscoverySheet(
        slotLabel: _typeLabel(context.l10n, type),
        type: type,
        api: api,
      ),
    );
    api?.close();
    if (picked == null || !mounted) return;
    if (_edit case final edit?) {
      setState(() => edit.pick(type, picked.device));
      return;
    }
    setState(() {
      _draft.equipment.assign(type, picked.device?.uniqueId);
      // Save writes the draft's filters, so they go with their wheel.
      if (type == EquipmentDeviceType.filterWheel && picked.device == null) {
        _draft.filterWheel.filters.clear();
      }
      if (picked.device != null) {
        _draft.deviceNames[picked.device!.uniqueId] = picked.device!.name;
        _draft.deviceEndpoints[picked.device!.uniqueId] =
            picked.device!.alpacaEndpoints;
      }
    });
    // Re-verify the changed slot (fact types only — slot-only types carry no
    // facts to read).
    final id = picked.device?.uniqueId;
    if (_factTypes.contains(type) && server != null) {
      final notifier = ref.read(wizardEquipmentReadinessProvider.notifier);
      if (id != null) {
        unawaited(notifier.recheck(server, type, id));
      } else {
        unawaited(notifier.readAll(server, _draft.equipment));
      }
    }
  }

  Future<void> _addSwitch() async {
    final server = ref.read(activeServerProvider);
    final api =
        server == null ? null : ref.read(equipmentDiscoveryApiFactoryProvider)(server);
    final picked = await showModalBottomSheet<DeviceChoice>(
      context: context,
      backgroundColor: AraColors.bgPanel,
      isScrollControlled: true,
      builder: (_) => DiscoverySheet(
        slotLabel:
            _typeLabel(context.l10n, EquipmentDeviceType.switchDevice),
        type: EquipmentDeviceType.switchDevice,
        api: api,
      ),
    );
    api?.close();
    if (picked?.device == null || !mounted) return;
    final device = picked!.device!;
    if (_edit case final edit?) {
      setState(() => edit.pick(EquipmentDeviceType.switchDevice, device));
      return;
    }
    setState(() {
      if (!_draft.equipment.switchDeviceIds.contains(device.uniqueId)) {
        _draft.equipment.switchDeviceIds.add(device.uniqueId);
      }
      _draft.deviceNames[device.uniqueId] = device.name;
    });
  }

  void _recheck(EquipmentDeviceType type) {
    final server = ref.read(activeServerProvider);
    final id = _draft.equipment.of(type);
    if (server == null || id == null) return;
    unawaited(ref
        .read(wizardEquipmentReadinessProvider.notifier)
        .recheck(server, type, id));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final edit = _edit;
    final fan = edit?.coolingFan ??
        _draft.coolingFan ??
        ref.watch(coolingFanProvider).value ??
        CoolingFan.none;
    final switches = ref.watch(switchListProvider).value ?? const <SwitchDevice>[];
    // Every landed read writes its facts into the draft — the save mappers
    // consume the draft, and inline fallback fields must not fight fresh
    // device truth.
    ref.listen(wizardEquipmentReadinessProvider, (prev, next) {
      if (edit != null) return; // a device's facts never replace saved values
      for (final entry in next.entries) {
        if (prev?[entry.key] != entry.value &&
            entry.value.state != ReadinessState.reading) {
          applyFactsToDraft(_draft, entry.value);
        }
      }
      setState(() {}); // facts feed card bodies + fallback field visibility
    });
    final readiness = ref.watch(wizardEquipmentReadinessProvider);
    // An edit has read the profile already.
    final rig = edit == null
        ? ref.watch(wizardRigValuesProvider)
        : AsyncData<WizardRigValues?>((
            safety: edit.saved.safety,
            setup: edit.saved.rigSetup,
          ));

    return WizardScreenScaffold(
      step: 3,
      onUnreadable: _fieldError,
      intro: edit != null ? l.wizardEditEquipmentIntro : l.wizardEquipmentIntro,
      children: [
        if (_prepareError != null) _errorBanner(context, _prepareError!),
        if (_preparing && readiness.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: AdaptiveProgressIndicator()),
          ),
        if (edit != null && edit.gear == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(
              l.wizardEditGearUnknown,
              style: const TextStyle(color: AraColors.accentWarning),
            ),
          ),
        for (final type in _factTypes)
          if (edit != null)
            _DeviceCard(
              readiness: DeviceReadiness(
                type: type,
                label: _savedLabel(edit, type),
                state: ReadinessState.ready,
              ),
              draft: _draft,
              rig: rig,
              onError: _fieldError,
              editing: true,
              savedFilters: [
                for (final f in edit.saved.filters.filters) f.name,
              ],
              onRecheck: () {},
              onChange:
                  edit.gear == null ? null : () => unawaited(_choose(type)),
            )
          else _draft.equipment.of(type) == null
              ? _UnassignedRow(
                  label: _typeLabel(l, type),
                  onChoose: () => unawaited(_choose(type)),
                )
              : _DeviceCard(
                  readiness: readiness[type] ??
                      DeviceReadiness(
                          type: type,
                          label: _typeLabel(l, type),
                          state: ReadinessState.reading),
                  draft: _draft,
                  rig: rig,
                  onError: _fieldError,
                  onRecheck: () => _recheck(type),
                  onChange: () => unawaited(_choose(type)),
                ),
        const SizedBox(height: 8),
        WizardSectionHeader(l.wizardEquipmentOther),
        if (edit == null || edit.gear != null) for (final type in _otherTypes)
          _OtherRow(
            label: _typeLabel(l, type),
            assigned: _draft.equipment.of(type) == null
                ? null
                : (_draft.deviceNames[_draft.equipment.of(type)!] ??
                    _draft.equipment.of(type)!),
            onChoose: () => unawaited(_choose(type)),
          ),
        if (edit == null || edit.gear != null) _switchSection(context),
        // A switch's ports are only known once it connects; a first run has none to offer yet.
        if (fan != CoolingFan.none || switches.isNotEmpty)
          CoolingFanPicker(
            value: fan,
            onChanged: (v) => setState(() => _draft.coolingFan = v),
          ),
      ],
    );
  }

  /// The slot's device by name, switched on or not.
  String _savedLabel(ProfileEditSession edit, EquipmentDeviceType type) {
    final kind = _typeLabel(context.l10n, type);
    if (edit.gear == null) return kind;
    final id = _draft.equipment.of(type);
    return id == null
        ? context.l10n.wizardEquipmentNone(kind)
        : _draft.deviceNames[id] ?? id;
  }

  Widget _switchSection(BuildContext context) {
    final ids = _draft.equipment.switchDeviceIds;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AraColors.bgPanel,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: AraColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: Text(
                  ids.isEmpty
                      ? context.l10n.wizardEquipmentSwitchesNone
                      : context.l10n.wizardEquipmentSwitches(ids.length),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              TextButton(
                onPressed: () => unawaited(_addSwitch()),
                child: Text(context.l10n.wizardEquipmentAddSwitch),
              ),
            ]),
            if (ids.isNotEmpty)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final id in ids)
                    InputChip(
                      label: Text(_draft.deviceNames[id] ?? id),
                      onDeleted: () => setState(() {
                        ids.remove(id);
                        _draft.deviceNames.remove(id);
                      }),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _errorBanner(BuildContext context, String message) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AraColors.accentError.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: AraColors.accentError),
          ),
          child: Row(children: [
            const Icon(Icons.error_outline,
                size: 18, color: AraColors.accentError),
            const SizedBox(width: 8),
            Expanded(
                child:
                    Text(message, style: Theme.of(context).textTheme.bodySmall)),
            TextButton(
              onPressed: _preparing ? null : () => unawaited(_prepare()),
              child: Text(context.l10n.wizardDiscoveryRescan),
            ),
          ]),
        ),
      );
}

/// A fact type nothing was auto-assigned to: a quiet row, not an amber card —
/// "no rotator" is a normal rig, not a problem.
class _UnassignedRow extends StatelessWidget {
  const _UnassignedRow({required this.label, required this.onChoose});
  final String label;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AraColors.bgPanel,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: AraColors.border),
        ),
        child: Row(children: [
          const Icon(Icons.radio_button_unchecked,
              size: 18, color: AraColors.textDisabled),
          const SizedBox(width: 10),
          Expanded(
            child: Text(context.l10n.wizardEquipmentNone(label),
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: AraColors.textSecondary)),
          ),
          TextButton(
              onPressed: onChoose, child: Text(context.l10n.coolingFanChoose)),
        ]),
      ),
    );
  }
}

class _OtherRow extends StatelessWidget {
  const _OtherRow(
      {required this.label, required this.assigned, required this.onChoose});
  final String label;
  final String? assigned;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AraColors.bgPanel,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: AraColors.border),
        ),
        child: Row(children: [
          Icon(
            assigned != null ? Icons.check_circle : Icons.radio_button_unchecked,
            size: 18,
            color: assigned != null
                ? AraColors.accentConnected
                : AraColors.textDisabled,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              assigned != null
                  ? '$label — $assigned'
                  : context.l10n.wizardEquipmentNone(label),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: assigned != null
                        ? AraColors.textPrimary
                        : AraColors.textSecondary,
                  ),
            ),
          ),
          TextButton(
              onPressed: onChoose,
              child: Text(assigned == null
                  ? context.l10n.coolingFanChoose
                  : context.l10n.shellChange)),
        ]),
      ),
    );
  }
}

/// One verified device: state icon + real name, its read facts, its gaps with
/// the AlpacaBridge deep link, and a Details disclosure for the Ara-only
/// tunables (§76.1 — values with no Alpaca home).
class _DeviceCard extends ConsumerWidget {
  const _DeviceCard({
    required this.readiness,
    required this.draft,
    required this.rig,
    required this.onError,
    required this.onRecheck,
    required this.onChange,
    this.editing = false,
    this.savedFilters = const [],
  });

  final DeviceReadiness readiness;
  final ProfileDraft draft;
  final AsyncValue<WizardRigValues?> rig;

  /// A field holds something that cannot be saved, or no longer does.
  final void Function(String field, bool bad) onError;
  final VoidCallback onRecheck;

  /// Null: the profile's devices are not known, so none can be changed.
  final VoidCallback? onChange;

  /// A saved profile: no device was read, so the card says nothing about its
  /// state, and every saved value has its field.
  final bool editing;
  final List<String> savedFilters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final r = readiness;
    final (icon, color) = editing
        ? (Icons.settings_input_component, AraColors.textSecondary)
        : switch (r.state) {
      ReadinessState.reading => (Icons.sync, AraColors.textSecondary),
      ReadinessState.ready => (Icons.check_circle, AraColors.accentConnected),
      ReadinessState.gaps => (Icons.warning_amber_rounded, AraColors.accentBusy),
      ReadinessState.unreachable => (Icons.error_outline, AraColors.accentError),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AraColors.bgPanel,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
              color: r.hasBlockingGap && r.state != ReadinessState.reading
                  ? color
                  : AraColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              if (r.state == ReadinessState.reading)
                const SizedBox(
                    width: 18,
                    height: 18,
                    child: AdaptiveProgressIndicator(strokeWidth: 2))
              else
                Icon(icon, size: 18, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r.label ?? _noNameLabel(l, r.type),
                        style: Theme.of(context).textTheme.bodyMedium),
                    Text(_typeLabel(l, r.type),
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: AraColors.textSecondary)),
                  ],
                ),
              ),
              if (onChange != null)
                TextButton(onPressed: onChange, child: Text(l.shellChange)),
            ]),
            if (r.facts.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  for (final f in r.facts)
                    Text('${f.label(l)}: ${f.value(l)}',
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: AraColors.textSecondary)),
                ],
              ),
            ],
            for (final gap in r.gaps)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      gap.need == FactNeed.required
                          ? Icons.warning_amber_rounded
                          : Icons.info_outline,
                      size: 15,
                      color: gap.need == FactNeed.required
                          ? AraColors.accentBusy
                          : AraColors.textDisabled,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text('${gap.fact.label(l)} — ${gap.hint(l)}',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: AraColors.textSecondary)),
                    ),
                  ],
                ),
              ),
            if (!editing && r.state != ReadinessState.reading) ...[
              const SizedBox(height: 6),
              Wrap(spacing: 8, children: [
                if (r.hasBlockingGap && r.setupUri != null)
                  OutlinedButton.icon(
                    onPressed: () => unawaited(_openBridge(context, r.setupUri!)),
                    icon: const Icon(Icons.open_in_new, size: 15),
                    label: Text(l.wizardEquipmentOpenBridge),
                  ),
                if (r.hasBlockingGap ||
                    r.gaps.isNotEmpty ||
                    r.state == ReadinessState.unreachable)
                  OutlinedButton.icon(
                    onPressed: onRecheck,
                    icon: const Icon(Icons.refresh, size: 15),
                    label: Text(l.wizardReviewRecheck),
                  ),
              ]),
            ],
            _DetailsDisclosure(
              readiness: r,
              draft: draft,
              rig: rig,
              onError: onError,
              editing: editing,
              savedFilters: savedFilters,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openBridge(BuildContext context, Uri uri) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = context.l10n.wizardEquipmentOpenFailed('$uri');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok) {
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    }
  }
}

/// Per-card "Details" expander: the Ara-only tunables the retired per-device
/// screens used to ask about, defaulted so the happy path never opens this,
/// plus inline fallback fields for required facts the device didn't report
/// (the §76.1 escape hatch for non-reporting gear — visually secondary).
class _DetailsDisclosure extends StatelessWidget {
  const _DetailsDisclosure({
    required this.readiness,
    required this.draft,
    required this.rig,
    required this.onError,
    required this.editing,
    required this.savedFilters,
  });
  final DeviceReadiness readiness;
  final ProfileDraft draft;
  final AsyncValue<WizardRigValues?> rig;
  final void Function(String field, bool bad) onError;

  /// Every saved value has its field, not only what the device left out.
  final bool editing;

  /// The filter names the profile has, which may hold a comma.
  final List<String> savedFilters;

  bool _gapFor(MissingFact fact) =>
      readiness.gaps.any((g) => g.fact == fact);

  @override
  Widget build(BuildContext context) {
    // Gated until the read lands (review r2): the gap-conditional fallback
    // fields would otherwise insert/remove around text the user is already
    // typing mid-read; post-landing the field list is stable.
    if (readiness.state == ReadinessState.reading) {
      return const SizedBox.shrink();
    }
    final children = switch (readiness.type) {
      EquipmentDeviceType.camera => _camera(context.l10n),
      EquipmentDeviceType.mount => _mount(context.l10n),
      EquipmentDeviceType.filterWheel => _filterWheel(context.l10n),
      EquipmentDeviceType.focuser => _focuser(context.l10n),
      EquipmentDeviceType.rotator => _rotator(context.l10n),
      _ => const <Widget>[],
    };
    if (children.isEmpty) return const SizedBox.shrink();
    // Material(transparency) so the ExpansionTile's ink renders inside the
    // card's DecoratedBox without the invisible-splash assertion.
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: Material(
        type: MaterialType.transparency,
        child: _tile(context, children),
      ),
    );
  }

  Widget _tile(BuildContext context, List<Widget> children) {
    return ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(top: 4),
        title: Text(context.l10n.stepDetails,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: AraColors.textSecondary)),
        children: children);
  }

  List<Widget> _camera(AppLocalizations l) {
    final c = draft.camera;
    return [
      if (editing || _gapFor(MissingFact.sensor))
        WizardTextField(
          key: const ValueKey('details-camera-pixel-size'),
          label: editing ? l.wizardEditPixelSize : l.wizardManualPixelSize,
          initialValue: c.pixelSizeMicrons?.toString(),
          helperText: editing
              ? l.wizardEditPixelSizeNote
              : l.wizardManualPixelSizeNote,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: WizardInput.unsignedDecimal,
          onChanged: (v) => _assignDouble(l, v, (d) => c.pixelSizeMicrons = d),
        ),
      WizardTextField(
        key: const ValueKey('details-camera-cooling'),
        label: l.wizardCameraCooling,
        initialValue: c.coolingTargetC?.toString(),
        hint: l.wizardCameraCoolingHint,
        keyboardType:
            const TextInputType.numberWithOptions(decimal: true, signed: true),
        inputFormatters: WizardInput.signedDecimal,
        onChanged: (v) => _assignDouble(l, v, (d) => c.coolingTargetC = d),
      ),
      WizardTextField(
        key: const ValueKey('details-camera-gain'),
        label: l.wizardCameraGain,
        initialValue: c.defaultGain?.toString(),
        keyboardType: TextInputType.number,
        inputFormatters: WizardInput.unsignedInt,
        onChanged: (v) => _assignInt(l, v, (n) => c.defaultGain = n),
      ),
      WizardTextField(
        key: const ValueKey('details-camera-offset'),
        label: l.wizardCameraOffset,
        initialValue: c.defaultOffset?.toString(),
        keyboardType: TextInputType.number,
        inputFormatters: WizardInput.unsignedInt,
        onChanged: (v) => _assignInt(l, v, (n) => c.defaultOffset = n),
      ),
      WizardTextField(
        key: const ValueKey('details-camera-readnoise'),
        label: l.wizardCameraReadNoise,
        initialValue: c.readNoiseE?.toString(),
        helperText: l.wizardCameraReadNoiseNote,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: WizardInput.unsignedDecimal,
        onChanged: (v) => _assignDouble(l, v, (d) => c.readNoiseE = d),
      ),
      WizardTextField(
        key: const ValueKey('details-camera-qe'),
        label: l.wizardCameraPeakQe,
        initialValue: c.qePeakPct?.toString(),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: WizardInput.unsignedDecimal,
        onChanged: (v) => _assignDouble(l, v, (d) => c.qePeakPct = d),
      ),
    ];
  }

  List<Widget> _mount(AppLocalizations l) {
    final t = draft.telescope;
    return [
      if (editing || _gapFor(MissingFact.focalLength))
        WizardTextField(
          key: const ValueKey('details-mount-fl'),
          label: editing ? l.wizardEditFocalLength : l.wizardManualFocalLength,
          initialValue: t.focalLengthMm?.toString(),
          helperText: editing
              ? null
              : l.wizardManualFocalLengthNote,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: WizardInput.unsignedDecimal,
          onChanged: (v) => _assignDouble(l, v, (d) => t.focalLengthMm = d, thousands: true),
        ),
      if (editing || _gapFor(MissingFact.aperture))
        WizardTextField(
          key: const ValueKey('details-mount-aperture'),
          label: editing ? l.wizardEditAperture : l.wizardManualAperture,
          initialValue: t.apertureMm?.toString(),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: WizardInput.unsignedDecimal,
          onChanged: (v) => _assignDouble(l, v, (d) => t.apertureMm = d, thousands: true),
        ),
      // §36.10 — the reducer or Barlow on the imaging train. Any factor (a
      // 0.63× SCT reducer, a 0.5× guide-scope reducer, a 2× Barlow); it sets
      // the effective focal length, the field of view and so the star
      // database the rig needs. Shown always: the driver never reports it.
      _ReducerField(draft: draft, onError: (bad) => onError('reducer', bad)),
      // Not while the rig is read: the fields start from its values.
      if (rig case AsyncValue(isLoading: false, :final value)) ...[
        MeridianFlipField(draft: draft, saved: value?.safety),
        if (value != null && value.setup == null)
          WizardNote(l.rigSetupTooOld)
        else
          SettleTimeField(
            draft: draft,
            saved: value?.setup,
            onError: (bad) => onError('settle', bad),
          ),
      ],
    ];
  }

  List<Widget> _filterWheel(AppLocalizations l) {
    // The manual escape hatch for a wheel whose driver reports no slot names
    // (review r1) — same secondary posture as the other fallback fields. A
    // comma-separated list keeps it one field; types are inferred like the
    // Alpaca-read path so both entry routes agree.
    if (!editing && !_gapFor(MissingFact.filterNames)) return const [];
    return [
      WizardTextField(
        key: const ValueKey('details-fw-names'),
        label: editing ? l.wizardEditFilterNames : l.wizardManualFilterNames,
        initialValue: draft.filterWheel.filters
            .map((f) => f.name)
            .whereType<String>()
            .join(', '),
        hint: 'L, R, G, B, Hα, OIII, SII', // l10n-ok
        helperText: editing
            ? l.wizardEditFilterNamesNote
            : l.wizardManualFilterNamesNote,
        onChanged: (v) {
          final names = filterNamesIn(v, known: savedFilters);
          draft.filterWheel.filters
            ..clear()
            ..addAll(names.map((n) => FilterDef()
              ..name = n
              ..type = inferFilterType(n)));
        },
      ),
    ];
  }

  List<Widget> _focuser(AppLocalizations l) {
    final f = draft.focuser;
    return [
      if (_gapFor(MissingFact.stepSize))
        WizardTextField(
          key: const ValueKey('details-focuser-step'),
          label: l.wizardFocuserStep,
          initialValue: f.stepSizeMicrons?.toString(),
          helperText: l.wizardFocuserStepNote,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: WizardInput.unsignedDecimal,
          onChanged: (v) => _assignDouble(l, v, (d) => f.stepSizeMicrons = d),
        ),
      WizardTextField(
        key: const ValueKey('details-focuser-backlash-in'),
        label: l.wizardFocuserBacklashIn,
        initialValue: f.backlashInSteps?.toString(),
        keyboardType: TextInputType.number,
        inputFormatters: WizardInput.unsignedInt,
        onChanged: (v) => _assignInt(l, v, (n) => f.backlashInSteps = n),
      ),
      WizardTextField(
        key: const ValueKey('details-focuser-backlash-out'),
        label: l.wizardFocuserBacklashOut,
        initialValue: f.backlashOutSteps?.toString(),
        keyboardType: TextInputType.number,
        inputFormatters: WizardInput.unsignedInt,
        onChanged: (v) => _assignInt(l, v, (n) => f.backlashOutSteps = n),
      ),
    ];
  }

  List<Widget> _rotator(AppLocalizations l) => [
    if (rig case AsyncValue(isLoading: false, :final value))
      if (value != null && value.setup == null)
        WizardNote(l.rigSetupTooOld)
      else
        RotatorLimitFields(
          draft: draft,
          saved: value?.setup,
          onError: (bad) => onError('rotator', bad),
        ),
  ];
}

/// §36.10 — the reducer / Barlow factor with quick picks, showing the effective
/// focal length and the field of view live as the draft knows them (the camera's
/// sensor and pixel size come from its driver on the camera card; the focal
/// length from the mount's). Owns the text controller; the draft is the state.
class _ReducerField extends ConsumerStatefulWidget {
  const _ReducerField({required this.draft, required this.onError});
  final ProfileDraft draft;

  /// Told while the text is no number, so that the step waits for it.
  final ValueChanged<bool> onError;

  @override
  ConsumerState<_ReducerField> createState() => _ReducerFieldState();
}

class _ReducerFieldState extends ConsumerState<_ReducerField> {
  static const _quickPicks = [0.63, 0.7, 0.8, 1.0, 2.0];
  // Made in the first build: initState has no language yet.
  late final _ctl = TextEditingController(
    text: switch (widget.draft.telescope.reducerFactor) {
      null => '',
      final r => formatReducer(context.l10n, r),
    },
  );

  @override
  void initState() {
    super.initState();
    if (widget.draft.telescope.reducerFactor == null) _seedField();
  }

  Future<void> _seedField() async {
    await seedReducerFromBaseProfile(ref, widget.draft);
    // Read the draft, not the return value: the screen-level seed may have
    // landed first (Details opened mid round-trip), and the field must show
    // whatever the draft now holds.
    final r = widget.draft.telescope.reducerFactor;
    if (!mounted || r == null || _ctl.text.isNotEmpty) return;
    setState(() => _ctl.text = formatReducer(context.l10n, r));
  }

  // Out-of-range text stays visible in the field; say why the draft ignores it.
  String? _rangeError;
  bool _bad = false;

  void _report(bool bad) {
    if (bad != _bad) widget.onError(bad);
    _bad = bad;
  }

  @override
  void dispose() {
    _report(false);
    _ctl.dispose();
    super.dispose();
  }

  /// "0.63" / "1" / "2" — no float noise in the field or on a chip, and the
  /// language's decimal sign.
  static String formatReducer(AppLocalizations l, double v) => l
      .decimal(v, 3)
      .replaceAll(RegExp(r'0+$'), '')
      .replaceAll(RegExp(r'[.,]$'), '');

  /// "Effective focal length 2463 mm · field 1.30° × 0.87°", as far as the draft knows it.
  String _helper(AppLocalizations l) {
    final t = widget.draft.telescope;
    final fl = t.effectiveFocalLengthMm;
    if (fl == null || fl <= 0) {
      return l.wizardReducerNote(formatReducer(l, _quickPicks.first));
    }
    final c = widget.draft.camera;
    final h = fieldOfViewHeightDeg(
        focalLengthMm: t.focalLengthMm, reducerFactor: t.reducerFactor,
        heightPx: c.sensorHeightPx, pixelSizeUm: c.pixelSizeMicrons);
    final w = fieldOfViewHeightDeg(
        focalLengthMm: t.focalLengthMm, reducerFactor: t.reducerFactor,
        heightPx: c.sensorWidthPx, pixelSizeUm: c.pixelSizeMicrons);
    return h != null && w != null
        ? l.wizardReducerField(fl.round(), l.decimal(w, 2), l.decimal(h, 2))
        : l.wizardReducerNoField(fl.round());
  }

  // Any real reducer or Barlow lands in 0.1–5×; outside that the entry is a
  // typo, so the last good value stays. Blank or 0 means none: that writes an
  // explicit 1×, because null would mean "keep the cloned profile's reducer".
  static const double _minFactor = 0.1;
  static const double _maxFactor = 5;

  void _typed(String text) {
    final l10n = context.l10n, v = l10n.readNumber(text);
    if (v != null || text.trim().isEmpty) return _set(v);
    _report(true);
    setState(() => _rangeError = l10n.numberUnreadable);
  }

  void _set(double? v) {
    _report(false);
    if (v != null && v > 0 && (v < _minFactor || v > _maxFactor)) {
      setState(() => _rangeError = context.l10n.wizardReducerRange(
          formatReducer(context.l10n, _minFactor),
          formatReducer(context.l10n, _maxFactor),
          formatReducer(context.l10n, widget.draft.telescope.reducerFactor ?? 1)));
      return;
    }
    setState(() {
      _rangeError = null;
      widget.draft.telescope.reducerFactor = (v != null && v > 0) ? v : 1.0;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Null (offline, untouched) selects no chip: Save keeps the profile's value,
    // which may not be 1×.
    final current = widget.draft.telescope.reducerFactor;
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const ValueKey('details-mount-reducer'),
          controller: _ctl,
          decoration: InputDecoration(
            labelText: l.wizardReducer,
            hintText: l.wizardReducerHint,
            helperText: _helper(l),
            helperMaxLines: kWizardNoteLines,
            errorMaxLines: kWizardNoteLines,
            errorText: _rangeError,
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: WizardInput.unsignedDecimal,
          onChanged: _typed,
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: [
            for (final f in _quickPicks)
              ChoiceChip(
                key: ValueKey('details-mount-reducer-$f'),
                label: Text('${formatReducer(l, f)}×'),
                selected: current != null && (current - f).abs() < 1e-9,
                onSelected: (_) {
                  _ctl.text = formatReducer(l, f);
                  _set(f);
                },
              ),
          ],
        ),
      ],
    );
  }
}
