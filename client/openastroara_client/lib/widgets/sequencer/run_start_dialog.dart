import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/mount_status.dart';
import '../../models/sequence/camera_turns.dart';
import '../../models/sequence/imaging_run_body.dart';
import '../../models/sequence/nina_dom.dart' show conditionsOf;
import '../../models/sequence/run_start_body.dart';
import '../../state/equipment/mount_state.dart';
import '../../state/profile_management_state.dart' show profileApiProvider;
import '../../state/settings/safety_policies_state.dart';
import '../../state/settings/site_settings_state.dart';
import '../../state/sky_atlas/tonight_sky_state.dart' show clockProvider, skyClockProvider;
import '../../state/turns_by_hand_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/planned_start.dart';
import '../../util/sky_tonight.dart';

/// What the run's start dialog was answered with.
class RunStart {
  const RunStart({this.at, this.dawn = const KeepDawn(), this.park});

  /// When the run starts (local); null = now.
  final DateTime? at;

  final DawnStop dawn;

  /// Park the mount as the last step; null = the plan decides.
  final bool? park;

  /// [body] with these choices in it.
  Map<String, dynamic> applyTo(
    Map<String, dynamic> body, {
    required DateTime now,
    int? daemonUtcOffsetMinutes,
  }) {
    var out = scheduleRunBody(
      body,
      at,
      now: now,
      daemonUtcOffsetMinutes: daemonUtcOffsetMinutes,
    );
    out = switch (dawn) {
      KeepDawn() => out,
      NoDawn() => withoutDawnStops(out),
      StopAt(:final label) => withDawnStops(out, label).body,
    };
    return switch (park) {
      null => out,
      final park => withParkAtEnd(out, park),
    };
  }
}

/// What happens to the plan's dawn stops.
sealed class DawnStop {
  const DawnStop();
}

/// Nobody could choose: no light frames, or no site to know the dawn from.
class KeepDawn extends DawnStop {
  const KeepDawn();
}

class NoDawn extends DawnStop {
  const NoDawn();
}

/// Every block of light frames ends at the dawn named [label].
class StopAt extends DawnStop {
  const StopAt(this.label);
  final String label;
}

enum _When { now, dark, time }

/// The full UI's questions at Run: the choices Simple Mode's Plan has. Start now, at dark or at a time; stop at dawn, on
/// unless it is turned off; park the mount at the end, on when the plan already
/// does or the profile's setting says so, and the person sees the box before
/// Start. [body] is the plan that would run.
class RunStartDialog extends ConsumerStatefulWidget {
  const RunStartDialog({
    super.key,
    required this.body,
    this.daemonUtcOffsetMinutes,
  });

  final Map<String, dynamic> body;
  final int? daemonUtcOffsetMinutes;

  static Future<RunStart?> show(
    BuildContext context, {
    required Map<String, dynamic> body,
    int? daemonUtcOffsetMinutes,
  }) => showDialog<RunStart>(
    context: context,
    builder: (_) => RunStartDialog(
      body: body,
      daemonUtcOffsetMinutes: daemonUtcOffsetMinutes,
    ),
  );

  @override
  ConsumerState<RunStartDialog> createState() => _RunStartDialogState();
}

class _RunStartDialogState extends ConsumerState<RunStartDialog> {
  /// The hour the plan already waits for, as Simple Mode reads it.
  late final DateTime? _planned = plannedStartOf(
    widget.body,
    site: ref.read(siteSettingsProvider.notifier).saved,
    now: ref.read(clockProvider)(),
    daemonUtcOffsetMinutes: widget.daemonUtcOffsetMinutes,
  );

  /// That hour while it is still to come, or the one picked here.
  late DateTime? _picked =
      _planned?.isAfter(ref.read(clockProvider)()) ?? false ? _planned : null;
  late _When _when = _picked == null ? _When.now : _When.time;
  bool _stopAtDawn = true;

  /// What the person chose at the park box; null until a click.
  bool? _park;

  /// Whether the setting may tick the box: the park must not make a plan fail
  /// that runs without it. A plan that repeats as a whole would go on with a
  /// parked mount after its first pass, and one that never unparks it would
  /// begin its next run so. A plan with no go-to starts today while the
  /// position is not verified; with a park in it the rig refuses.
  bool _canPark(MountStatus? mount) =>
      mount != null &&
      mount.capabilities?.canPark != false &&
      conditionsOf(widget.body).isEmpty &&
      unparksFirst(widget.body) &&
      (goesToATarget(widget.body) || !mount.positionUnverified);

  static String _hhmm(DateTime t) =>
      '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';

  Future<void> _pick(DateTime? dark) async {
    final from = _picked ?? dark ?? ref.read(clockProvider)();
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(from),
    );
    if (time == null || !mounted) return;
    final now = ref.read(clockProvider)();
    final today = DateTime(now.year, now.month, now.day, time.hour, time.minute);
    setState(() {
      _when = _When.time;
      _picked = today.isAfter(now)
          ? today
          : DateTime(now.year, now.month, now.day + 1, time.hour, time.minute);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final section = ref.watch(siteSettingsProvider);
    // The rig's copy: an edit not saved yet stays on its settings page.
    final site = ref.read(siteSettingsProvider.notifier).saved;
    final siteLoading =
        site == null &&
        section.lastFailure == null &&
        ref.watch(profileApiProvider) != null;
    final siteSet =
        site != null && (site.latitudeDeg != 0 || site.longitudeDeg != 0);
    ref.watch(skyClockProvider); // dark comes, and midnight ends "tomorrow"
    final now = ref.read(clockProvider)();
    final dark = darkStart(site, now.toUtc())?.toLocal();
    // As Simple Mode: no new hour while the night ends, but one that the plan
    // has and that is still to come stays.
    final canSchedule = scheduleAllowed(site, now.toUtc());

    final when = (!canSchedule && _picked == null) ||
            (_when == _When.dark && dark == null)
        ? _When.now
        : _when;
    final at = switch (when) {
      _When.now => null,
      _When.dark => dark,
      _When.time => _picked,
    };

    // The dawn the light frames can stop at. The rig reads a dawn as past from
    // that dawn until sunset, and would skip every target of a run that starts
    // then, unless the plan itself waits for the dark.
    final lights = takesLights(widget.body);
    final lightsFrom = at ?? (waitsForTheNight(widget.body) ? dark : null) ?? now;
    final dawn = dawnStopFor(site, lightsFrom.toUtc());
    final dawnAt = dawnStopAt(site, lightsFrom.toUtc())?.toLocal();
    final stops = dawn == null ? null : withDawnStops(widget.body, dawn);
    final own = dawnStopsIn(widget.body);
    final stopAtDawn = dawn != null && _stopAtDawn;
    final parkInPlan = parksInABlock(widget.body);
    final ownPark = parkInPlan || parksAtEnd(widget.body);
    // The setting is about targets: it adds no park to darks or flats.
    final policies = ref.watch(safetyPoliciesProvider);
    final setting = ref
        .read(safetyPoliciesProvider.notifier)
        .saved
        ?.parkIfNoMoreTargets;
    final mount = ref.watch(mountProvider);
    final park =
        _park ??
        (ownPark || lights && setting == true && _canPark(mount.value));
    final parkLoading =
        _park == null &&
        !ownPark &&
        lights &&
        (setting == null
            ? policies.lastFailure == null &&
                  ref.watch(profileApiProvider) != null
            : setting && !mount.hasValue && !mount.hasError);

    // #2344 — where the run will ask for the camera to be turned by hand.
    final turns = ref.watch(turnsByHandProvider)
        ? cameraTurnsIn(widget.body)
        : const <CameraTurnTo>[];

    final small = Theme.of(context).textTheme.bodySmall;
    Text note(String text) => Text(text, style: small);

    return AlertDialog(
      backgroundColor: AraColors.bgPanel,
      title: Text(l.runStartTitle),
      scrollable: true,
      content: SizedBox(
        width: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            RadioGroup<_When>(
              groupValue: when,
              onChanged: (v) {
                if (v == _When.time && _picked == null) {
                  _pick(dark);
                } else if (v != null) {
                  setState(() => _when = v);
                }
              },
              child: Column(
                children: [
                  RadioListTile<_When>(
                    value: _When.now,
                    contentPadding: EdgeInsets.zero,
                    title: Text(l.runStartNow),
                  ),
                  if (canSchedule && dark != null)
                    RadioListTile<_When>(
                      value: _When.dark,
                      contentPadding: EdgeInsets.zero,
                      title: Text(l.runStartAtDark(_hhmm(dark))),
                    ),
                  if (canSchedule || _picked != null)
                    RadioListTile<_When>(
                      value: _When.time,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        _picked == null
                            ? l.runStartAtTime
                            : l.planStartsAt(
                                startClock(l, site: site, at: _picked!, now: now),
                              ),
                      ),
                      secondary: TextButton(
                        onPressed: canSchedule ? () => _pick(dark) : null,
                        child: Text(l.planPickATime),
                      ),
                    ),
                ],
              ),
            ),
            if (at == null && _planned != null)
              note(l.runStartWaitRemoved(_hhmm(_planned))),
            const Divider(),
            if (lights)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: stopAtDawn,
                onChanged: dawn == null
                    ? null
                    : (v) => setState(() => _stopAtDawn = v ?? false),
                title: Text(
                  // A dawn of the plan's own (civil, say) has another hour.
                  dawnAt == null || own.any((label) => label != dawn)
                      ? l.runStartStopAtDawn
                      : l.runStartStopAtDawnAt(_hhmm(dawnAt)),
                ),
                subtitle: siteLoading
                    ? null
                    : !siteSet
                    ? note(l.runStartNoSite)
                    : dawn == null
                    ? note(l.runStartNotDark)
                    : stopAtDawn && !stops!.all
                    ? note(l.runStartLooseLights)
                    : null,
              ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: park,
              onChanged: parkInPlan
                  ? null
                  : (v) => setState(() => _park = v ?? false),
              title: Text(l.runStartPark),
              subtitle: parkInPlan ? note(l.runStartParkInPlan) : null,
            ),
            if (turns.isNotEmpty) ...[
              const SizedBox(height: 8),
              note(
                l.runStartTurns(
                  [
                    for (final t in turns)
                      '${t.name.isEmpty ? l.rotateTargetFallback : t.name} (${t.angleDeg.round()}°)',
                  ].join(', '),
                ),
              ),
            ],
            const SizedBox(height: 8),
            note(l.runStartSaved),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l.planCancel),
        ),
        FilledButton(
          // Not before the site and the park setting are read: a quick Start
          // would leave the dawn stop or the park out.
          onPressed: siteLoading && lights || parkLoading
              ? null
              : () => Navigator.of(context).pop(
                  RunStart(
                    at: at,
                    dawn: !lights || !siteSet
                        ? const KeepDawn()
                        : stopAtDawn
                        ? StopAt(dawn)
                        : const NoDawn(),
                    park: parkInPlan ? null : park,
                  ),
                ),
          child: Text(at == null ? l.runStartGo : l.planStartAt(_hhmm(at))),
        ),
      ],
    );
  }
}
