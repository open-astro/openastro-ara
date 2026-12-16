import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../services/custom_targets_service.dart';
import '../../services/target_resolve_api.dart';
import '../../state/sequencer/create_imaging_run.dart';
import '../../state/sky_atlas/custom_targets_state.dart';
import '../../state/sky_atlas/sky_atlas_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/coord_format.dart';
import '../adaptive_controls.dart';
import 'target_coordinates_form.dart';

/// Plan screen → "Target by coordinates" (#1267 item 1, plus the epoch
/// choice). Type or paste an RA/Dec from SIMBAD, Gaia, a planetarium or a
/// hand controller, say whether it is J2000 or JNow, name it, and either
/// frame it on the sky or add it to the plan. "Add to plan" builds the same
/// imaging run a Tonight's Sky row does ([createImagingRun]: cool, unpark,
/// slew, autofocus, exposures), so the run slews to the position; the daemon
/// precesses the stored J2000 to the mount's own equatorial system at slew
/// time (#1124), exactly as for a catalogue target.
///
/// Recent targets live in the profile ([customTargetsProvider], #1267 item
/// 5) with a per-rig mirror on this device, so a position prepared at home
/// is one tap away at the dark site on any client, with or without a server.
class CustomTargetDialog extends ConsumerStatefulWidget {
  /// Text to pre-fill from the search box when it looked like coordinates.
  final String? initialText;

  /// A name the daemon resolved (#1267): the dialog opens filled with its
  /// main identifier and J2000 position, and shows where the answer came
  /// from and the other names it answers to.
  final TargetResolution? resolved;

  const CustomTargetDialog({super.key, this.initialText, this.resolved});

  @override
  ConsumerState<CustomTargetDialog> createState() => _CustomTargetDialogState();
}

class _CustomTargetDialogState extends ConsumerState<CustomTargetDialog> {
  late final _form = TargetCoordinates(
    text: widget.initialText,
    resolved: widget.resolved,
  );
  bool _busy = false;

  @override
  void dispose() {
    _form.dispose();
    super.dispose();
  }

  Future<void> _showOnSky() async {
    final c = _form.j2000;
    if (c == null) return;
    final target = _form.targetAt(c);
    ref.read(planetariumCommandProvider.notifier).send({
      'type': 'goto',
      'ra': c.raDeg,
      'dec': c.decDeg,
      'name': target.name,
      'frame': true,
    });
    final remember =
        ref.read(customTargetsProvider.notifier).remember(target);
    Navigator.of(context).pop();
    await remember;
  }

  Future<void> _addToPlan() async {
    final c = _form.j2000;
    if (c == null || _busy) return;
    final target = _form.targetAt(c);
    final name = target.name;
    final messenger = ScaffoldMessenger.of(context);
    final recents = ref.read(customTargetsProvider.notifier);
    setState(() => _busy = true);
    ImagingRunResult? result;
    try {
      result = await createImagingRun(
        ref,
        raDeg: c.raDeg,
        decDeg: c.decDeg,
        targetName: name,
        jumpToRun: false,
      );
    } catch (e, st) {
      debugPrint('[custom-target] create-run failed: $e\n$st');
      if (mounted) {
        setState(() => _busy = false);
        showImagingRunFeedback(messenger, targetName: name, failed: true);
      }
      return;
    }
    if (!mounted) return;
    if (result?.cancelled ?? false) {
      setState(() => _busy = false);
      return;
    }
    final remember = recents.remember(target);
    Navigator.of(context).pop();
    // The SnackBar, not the Tonight's Sky confirmation card: the dialog opens
    // from the search bar with the panel usually closed, and a card inside a
    // closed panel is no confirmation at all (seen on the first live run).
    showImagingRunFeedback(messenger, targetName: name, result: result);
    await remember;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final recents = ref.watch(customTargetsProvider).value ?? const [];
    final hint = theme.textTheme.bodySmall?.copyWith(
      color: AraColors.textSecondary,
    );

    final resolved = widget.resolved;
    return AlertDialog(
      title: Text(resolved != null && resolved.resolved
          ? l10n.coordResolvedTitle
          : l10n.coordTitle),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TargetCoordinatesFields(
                form: _form,
                autofocus: widget.initialText == null,
                onSubmitted: _addToPlan,
              ),
              if (recents.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(l10n.coordRecent, style: theme.textTheme.labelLarge),
                for (final t in recents.take(6))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(t.name),
                    subtitle: Text(
                      '${formatRaHms(t.raDeg / 15)}  '
                      '${formatDecDms(t.decDeg)}'
                      '${savedTargetProvenance(t, l10n)}',
                      style: hint,
                    ),
                    onTap: () => _form.fillFromRecent(t),
                    trailing: IconButton(
                      tooltip: l10n.coordForget,
                      iconSize: 18,
                      icon: const Icon(Icons.close),
                      onPressed: () =>
                          ref.read(customTargetsProvider.notifier).forget(t),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.planCancel),
        ),
        // Ready once both numbers read.
        ListenableBuilder(
          listenable: _form,
          builder: (context, _) {
            final ready = _form.typed != null && !_busy;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.my_location, size: 16),
                  label: Text(l10n.coordShowOnSky),
                  onPressed: ready ? _showOnSky : null,
                ),
                FilledButton.icon(
                  icon: _busy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: AdaptiveProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.playlist_add, size: 16),
                  label: Text(l10n.coordAddToPlan),
                  onPressed: ready ? _addToPlan : null,
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Open the dialog; [initialText] pre-fills a pasted "RA Dec" line and
/// [resolved] a name the daemon resolved (#1267).
Future<void> showCustomTargetDialog(BuildContext context,
        {String? initialText, TargetResolution? resolved}) =>
    showDialog<void>(
      context: context,
      builder: (_) =>
          CustomTargetDialog(initialText: initialText, resolved: resolved),
    );

/// " · Simbad · also HIP 12235, TYC 4320-505-1" for a resolved recent target,
/// nothing for a typed one (#1267 item 5).
String savedTargetProvenance(CustomTarget t, AppLocalizations l) {
  final parts = <String>[
    switch (t.source) {
      'index' => l.coordOfflineIndex,
      'cache' || 'simbad' => 'Simbad',
      _ => '',
    },
  ];
  if (t.aliases.isNotEmpty) {
    final shown = t.aliases.take(2).join(', ');
    parts.add(l.coordAlso(t.aliases.length > 2 ? '$shown, …' : shown));
  }
  final text = parts.where((p) => p.isNotEmpty).join(' · ');
  return text.isEmpty ? '' : ' · $text';
}
