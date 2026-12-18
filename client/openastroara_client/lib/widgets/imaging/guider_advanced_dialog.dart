import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/guider_advanced_settings.dart';
import '../../models/server.dart';
import '../../services/guider_advanced_api.dart';
import '../../state/saved_server_state.dart';
import '../../state/settings/loaded_section.dart'
    show SectionConflictException, SectionReloadRequiredException;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/friendly_error.dart';
import '../../l10n/l10n.dart';
import '../adaptive_controls.dart';
import '../settings/section_load_state.dart' show SectionConflictBanner;

/// Builds a [GuiderAdvancedClient] for a server. Overridable in tests.
final guiderAdvancedApiFactoryProvider =
    Provider<GuiderAdvancedClient Function(AraServer)>(
      (ref) => GuiderAdvancedApi.new,
    );

final guiderAdvancedApiProvider = Provider<GuiderAdvancedClient?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ref.watch(guiderAdvancedApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

Future<void> showGuiderAdvancedDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const Dialog(
    insetPadding: EdgeInsets.all(24),
    child: SizedBox(width: 760, height: 640, child: GuiderAdvancedPanel()),
  ),
);

/// #1364 item 3 — every guider setting beyond Tune Guiding, from Ara. Each row
/// shows the profile's value, or "Guider's" with the guider's current value
/// when the profile leaves it alone. Apply saves the profile and pushes the
/// runtime-safe settings while guiding continues; multi-star is written to a
/// connected guider by briefly reconnecting its equipment, which a running
/// guide session refuses (stop guiding first).
/// #1592 — save the multi-star setting to the profile and, when a guider is
/// connected, write it to the guider. The chip in the guide camera window
/// uses this path; the settings dialog's Apply does the same write. A guide
/// session makes the daemon refuse the write (the profile keeps the value).
/// Written over the copy just read, with its tag (ADR 0015): a copy another
/// device saved in between is refused (412), not written over.
Future<void> setMultiStar(GuiderAdvancedClient api, bool on) async {
  final profile = await api.getProfile();
  await api.putProfile(
    profile.value.withValue('multi_star_enabled', on),
    ifMatch: profile.etag,
  );
  await api.applyMultiStar();
}

/// Test access to the panel's pure helpers.
abstract final class GuiderAdvancedPanelTestHooks {
  static (Object?, String?) parse(GuiderAdvancedField f, String raw) =>
      _GuiderAdvancedPanelState.parseNumber(f, raw);
  static String? crossFieldProblem(GuiderAdvancedSettings d) =>
      _GuiderAdvancedPanelState.crossFieldProblem(d);
}

/// #1748 — the settings the latest push did not land, with the Guider's reason.
class GuiderNotAppliedList extends StatelessWidget {
  final List<GuiderNotApplied> entries;
  const GuiderNotAppliedList(this.entries, {super.key});

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    return Semantics(
      key: const Key('guider-not-applied'),
      // It appears after Apply, away from the button: read it out.
      liveRegion: true,
      container: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: AraSpace.s12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              spacing: AraSpace.s4,
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  size: 14,
                  color: AraColors.accentWarning,
                ),
                Expanded(
                  child: Text(
                    'Not applied by the guider',
                    style: style?.copyWith(color: AraColors.accentWarning),
                  ),
                ),
              ],
            ),
            for (final e in entries)
              Text(
                '${e.setting}: ${e.reason}',
                style: style?.copyWith(color: AraColors.textSecondary),
              ),
          ],
        ),
      ),
    );
  }
}

class GuiderAdvancedPanel extends ConsumerStatefulWidget {
  const GuiderAdvancedPanel({super.key});

  @override
  ConsumerState<GuiderAdvancedPanel> createState() =>
      _GuiderAdvancedPanelState();
}

class _GuiderAdvancedPanelState extends ConsumerState<GuiderAdvancedPanel> {
  GuiderAdvancedSettings _draft = GuiderAdvancedSettings.empty;
  GuiderAdvancedView _guider = GuiderAdvancedView.disconnected;
  final Map<String, TextEditingController> _text = {};
  final Map<String, String> _errors = {};
  bool _loading = true;
  // Apply PUTs the whole section, so it is only allowed once the profile's
  // block has actually loaded: from the empty draft a failed load leaves, it
  // would erase every saved value.
  bool _profileLoaded = false;
  // The rig's tag for the loaded block, sent back as `If-Match` (ADR 0015).
  String? _etag;
  // The rig refused Apply: another device saved a newer block. The edits
  // stay until Reload.
  bool _conflict = false;
  bool _applying = false;
  String? _status;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    for (final f in GuiderAdvancedField.all) {
      if (f.kind == GuiderAdvancedKind.integer ||
          f.kind == GuiderAdvancedKind.decimal) {
        _text[f.key] = TextEditingController();
      }
    }
    Future<void>.microtask(_load);
  }

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final api = ref.read(guiderAdvancedApiProvider);
    if (api == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final loaded = await api.getProfile();
      final profile = loaded.value;
      GuiderAdvancedView guider = GuiderAdvancedView.disconnected;
      try {
        guider = await api.getGuider();
      } catch (_) {
        // The guider's values are a hint; the profile still edits without them.
      }
      if (!mounted) return;
      setState(() {
        _draft = profile;
        _etag = loaded.etag;
        _conflict = false;
        _errors.clear();
        _guider = guider;
        _loading = false;
        _profileLoaded = true;
        for (final f in GuiderAdvancedField.all) {
          final v = profile[f.key];
          _text[f.key]?.text = v == null
              ? ''
              : GuiderAdvancedField.editText(f.scale == 1 ? v : f.shown(v as num));
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _status = failureReason(context.l10n, e);
        _statusIsError = true;
      });
    }
  }

  /// Parse a number field: empty → null (keep the guider's); otherwise a
  /// positive number or an error message. Pure — tested.
  static (Object?, String?) parseNumber(GuiderAdvancedField f, String raw) {
    final t = raw.trim();
    if (t.isEmpty) return (null, null);
    final n = num.tryParse(t);
    if (n == null || !n.isFinite || n < 0 || (n == 0 && !f.allowZero)) {
      return (null, f.allowZero ? '0 or more' : 'A positive number');
    }
    if ((f.min != null && n < f.min!) || (f.max != null && n > f.max!)) {
      final low = f.min ?? (f.allowZero ? 0 : null);
      return (
        null,
        low == null
            ? 'Up to ${f.max}'
            : f.max == null
            ? '$low or more'
            : '$low–${f.max}',
      );
    }
    if (f.kind == GuiderAdvancedKind.integer) {
      if (n != n.roundToDouble()) return (null, 'A whole number');
      return (n.round(), null);
    }
    return (n / f.scale, null);
  }

  /// The server's rules across fields, checked before Apply so the user sees
  /// them by the fields rather than as a 400: the variable delay is all three
  /// values or none (the guider takes them together), backlash compensation
  /// turns on only with a pulse width, floor ≤ pulse ≤ ceiling, min star HFD is
  /// strictly below max, and each other min ≤ max.
  /// Pure — tested.
  static String? crossFieldProblem(GuiderAdvancedSettings d) {
    final delay = [
      d['variable_delay_enabled'],
      d['variable_delay_short_s'],
      d['variable_delay_long_s'],
    ].where((v) => v != null).length;
    if (delay == 1 || delay == 2) {
      return 'Variable delay needs all three: on/off, short and long delay.';
    }
    // The guider takes the enable only with a pulse width; an enable alone made
    // it refuse the whole backlash group on every push (rig night 2026-10-18).
    if (d['backlash_enabled'] == true && d['backlash_pulse_ms'] == null) {
      return 'Backlash compensation needs a pulse width (20–8000 ms) to turn on.';
    }
    final minHfd = d['min_star_hfd'], maxHfd = d['max_star_hfd'];
    if (minHfd is num && maxHfd is num && minHfd >= maxHfd) {
      return 'Star HFD: the minimum must be below the maximum.';
    }
    final floor = d['backlash_floor_ms'],
        pulse = d['backlash_pulse_ms'],
        ceiling = d['backlash_ceiling_ms'];
    if (pulse is num &&
        ((floor is num && floor > pulse) ||
            (ceiling is num && ceiling < pulse))) {
      return 'Backlash: the pulse must sit between the floor and the ceiling.';
    }
    String? order(String min, String max, String what) {
      final lo = d[min], hi = d[max];
      return lo is num && hi is num && lo > hi
          ? '$what: the minimum is above the maximum.'
          : null;
    }

    return order(
          'auto_exposure_min_ms',
          'auto_exposure_max_ms',
          'Auto exposure',
        ) ??
        order('backlash_floor_ms', 'backlash_ceiling_ms', 'Backlash') ??
        order(
          'variable_delay_short_s',
          'variable_delay_long_s',
          'Variable delay',
        );
  }

  void _onText(GuiderAdvancedField f, String raw) {
    final (value, error) = parseNumber(f, raw);
    setState(() {
      if (error != null) {
        _errors[f.key] = error;
      } else {
        _errors.remove(f.key);
        _draft = _draft.withValue(f.key, value);
      }
    });
  }

  Future<void> _apply() async {
    final api = ref.read(guiderAdvancedApiProvider);
    if (api == null ||
        !_profileLoaded ||
        _errors.isNotEmpty ||
        crossFieldProblem(_draft) != null) {
      return;
    }
    setState(() {
      _applying = true;
      _status = null;
    });
    try {
      final put = await api.putProfile(_draft, ifMatch: _etag);
      final saved = put.value;
      _etag = put.etag;
      var pushed = false;
      Object? multiStarProblem;
      if (_guider.connected) {
        await api.pushTuning();
        pushed = true;
        // Unset means on (#1592); the guider is only touched when it differs.
        final want = saved['multi_star_enabled'] != false;
        final has = _guider.current['multi_star_enabled'];
        if (has != want) {
          try {
            await api.applyMultiStar();
          } catch (e) {
            multiStarProblem = e;
          }
        }
      }
      GuiderAdvancedView? fresh;
      try {
        fresh = await api.getGuider();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _draft = saved;
        _applying = false;
        _guider = fresh ?? _guider;
        _statusIsError = multiStarProblem != null;
        _status = multiStarProblem != null
            ? 'Saved, but multi-star was not applied: ${failureReason(context.l10n, multiStarProblem)}'
            : pushed && fresh != null && fresh.notApplied.isNotEmpty
            ? 'Saved. The guider did not apply everything: see the list at the top.'
            : pushed
            ? 'Saved and sent to the guider.'
            : 'Saved to the profile — sent to the guider when it connects.';
      });
    } catch (e) {
      if (!mounted) return;
      // 412: another device saved a newer copy; 428: the rig wants the
      // version of a loaded copy. Either way Reload is the way on.
      final status = e is DioException ? e.response?.statusCode : null;
      setState(() {
        _applying = false;
        _statusIsError = true;
        _conflict = status == 412 || status == 428;
        _status = status == 412
            ? const SectionConflictException().toString()
            : status == 428
            ? const SectionReloadRequiredException().toString()
            : failureReason(context.l10n, e);
      });
    }
  }

  /// The rig's block again, dropping the edits (after a refused Apply).
  void _reload() {
    setState(() {
      _loading = true;
      _status = null;
      _statusIsError = false;
    });
    _load();
  }

  void _resetAll() {
    setState(() {
      _draft = GuiderAdvancedSettings.empty;
      _errors.clear();
      for (final c in _text.values) {
        c.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final small = text.bodySmall?.copyWith(color: AraColors.textSecondary);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.tune, size: 18, color: AraColors.textSecondary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Guider settings',
                  style: text.titleMedium,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                _guider.connected ? 'Guider connected' : 'Guider not connected',
                style: small?.copyWith(
                  color: _guider.connected
                      ? AraColors.accentConnected
                      : AraColors.accentDisconnected,
                ),
              ),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          Text(
            'Blank or "Guider\'s" leaves the setting to the guider — Ara stops sending it, and the guider keeps what it has now, '
            'including a value Ara sent earlier. Anything you set here is kept in this profile.',
            style: small,
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _loading
                ? const Center(child: AdaptiveProgressIndicator())
                : ListView(
                    children: [
                      if (_conflict) SectionConflictBanner(onReload: _reload),
                      if (_guider.notApplied.isNotEmpty)
                        GuiderNotAppliedList(_guider.notApplied),
                      for (final group in GuiderAdvancedField.groups) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 12, bottom: 4),
                          child: Text(group, style: text.titleSmall),
                        ),
                        for (final f in GuiderAdvancedField.all.where(
                          (f) => f.group == group,
                        ))
                          _row(f, small),
                      ],
                    ],
                  ),
          ),
          if (_status != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              // The list may be scrolled out of the tree; this line is always built.
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _status!,
                  key: const Key('guider-advanced-status'),
                  style: text.bodySmall?.copyWith(
                    color: _statusIsError
                        ? AraColors.errorText
                        : AraColors.textSecondary,
                  ),
                ),
              ),
            ),
          if (crossFieldProblem(_draft) case final problem?)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                problem,
                key: const Key('guider-advanced-cross-field'),
                style: text.bodySmall?.copyWith(color: AraColors.errorText),
              ),
            ),
          const SizedBox(height: 8),
          // A Wrap, so the three buttons go to two lines on a phone (390 px).
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton(
                onPressed: _loading || _applying || !_profileLoaded
                    ? null
                    : _resetAll,
                // Clears the profile's values only; nothing already sent is undone.
                child: const Text("All guider's"),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Text('Done'),
              ),
              FilledButton.icon(
                onPressed:
                    _loading ||
                        _applying ||
                        !_profileLoaded ||
                        _errors.isNotEmpty ||
                        crossFieldProblem(_draft) != null
                    ? null
                    : _apply,
                icon: _applying
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: AdaptiveProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send, size: 18),
                label: const Text('Apply'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _row(GuiderAdvancedField f, TextStyle? small) {
    final guiderValue = _guider.current[f.key];
    final guiderLabel = _guider.connected
        ? "Guider's (${f.format(guiderValue)})"
        : "Guider's";
    final Widget editor = switch (f.kind) {
      GuiderAdvancedKind.toggle when f.araOnly => DropdownButton<bool>(
        key: Key('ga-${f.key}'),
        isDense: true,
        value: _draft[f.key] as bool? ?? false,
        items: const [
          DropdownMenuItem<bool>(value: true, child: Text('On')),
          DropdownMenuItem<bool>(value: false, child: Text('Off')),
        ],
        onChanged: (v) => setState(() => _draft = _draft.withValue(f.key, v)),
      ),
      GuiderAdvancedKind.toggle => DropdownButton<bool?>(
        key: Key('ga-${f.key}'),
        isDense: true,
        value: _draft[f.key] as bool?,
        items: [
          DropdownMenuItem<bool?>(
            value: null,
            child: Text(f.unsetLabel ?? guiderLabel),
          ),
          const DropdownMenuItem<bool?>(value: true, child: Text('On')),
          const DropdownMenuItem<bool?>(value: false, child: Text('Off')),
        ],
        onChanged: (v) => setState(() => _draft = _draft.withValue(f.key, v)),
      ),
      GuiderAdvancedKind.choice => _choice(f, guiderLabel),
      GuiderAdvancedKind.integer || GuiderAdvancedKind.decimal => SizedBox(
        width: 150,
        child: TextField(
          key: Key('ga-${f.key}'),
          controller: _text[f.key],
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            isDense: true,
            hintText: _guider.connected
                ? 'guider: ${f.format(guiderValue)}'
                : "guider's",
            suffixText: f.unit,
            errorText: _errors[f.key],
            errorMaxLines: 2,
            errorStyle: const TextStyle(color: AraColors.errorText),
          ),
          onChanged: (raw) => _onText(f, raw),
        ),
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(f.label),
                Text(
                  f.help,
                  style: small,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          editor,
        ],
      ),
    );
  }

  Widget _choice(GuiderAdvancedField f, String guiderLabel) {
    final offered =
        f.options ??
        (f.key == 'ra_algorithm'
            ? _guider.raAlgorithms
            : f.key == 'dec_algorithm'
            ? _guider.decAlgorithms
            : const <String>[]);
    final current = _draft[f.key] as String?;
    final options = [
      ...offered,
      if (current != null && !offered.contains(current)) current,
    ];
    return DropdownButton<String?>(
      key: Key('ga-${f.key}'),
      isDense: true,
      value: current,
      items: [
        DropdownMenuItem<String?>(value: null, child: Text(guiderLabel)),
        for (final o in options)
          DropdownMenuItem<String?>(
            value: o,
            child: Text(
              offered.isEmpty || offered.contains(o)
                  ? o
                  : '$o (not offered)',
            ),
          ),
      ],
      onChanged: (v) => setState(() => _draft = _draft.withValue(f.key, v)),
    );
  }
}
