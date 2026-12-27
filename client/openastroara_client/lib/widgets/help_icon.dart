import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../help/help_words.dart';
import '../help/registry.dart';
import '../l10n/l10n.dart';
import '../state/settings/settings_nav.dart';
import '../state/settings/settings_search.dart';
import '../theme/ara_colors.dart';

/// §69 HelpIcon widget. Renders as a small ⓘ glyph.
/// - Tooltip on hover/long-press.
/// - Full modal help sheet on tap.
class HelpIcon extends ConsumerWidget {
  final String helpKey;

  /// §69 hardware-aware help: the CONNECTED device's name (e.g.
  /// "ZWO ASI2600MM Pro" from the Alpaca driver). When the entry carries a
  /// driver note matching this device's vendor, the sheet appends it as
  /// "For your hardware".
  final String? device;

  const HelpIcon({super.key, required this.helpKey, this.device});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entry = helpRegistry[helpKey];
    if (entry == null) return const SizedBox.shrink();
    final words = entry.inLanguage(context.l10n);
    final tip = '${words.title}: ${words.firstSentence}';

    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Tooltip(
        message: _tipFits(context, tip) ? tip : words.title,
        child: InkWell(
          onTap: () => showHelpSheet(context, entry, device: device),
          borderRadius: BorderRadius.circular(12),
          child: const Padding(
            padding: EdgeInsets.all(4),
            child: Icon(
              Icons.info_outline,
              size: 14,
              color: AraColors.textTertiary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Whether [tip] fits in the half of the window over or under its button. A
/// tooltip can't scroll, so with large text on a phone it is the title alone.
bool _tipFits(BuildContext context, String tip) {
  final window = MediaQuery.sizeOf(context);
  final letter = MediaQuery.textScalerOf(context).scale(14);
  final lines = tip.length * letter * 0.55 / (window.width - 48) + 1;
  return lines.ceil() * letter * 1.45 < window.height / 2 - 40;
}

/// §69 help sheet, callable from any live context (the HelpIcon tap, or a
/// §68.4 help hit in the command palette AFTER the palette has popped). The
/// sheet carries its own [Consumer] so the related-settings chips never
/// depend on a caller's ref that may be disposed by the time they're tapped.
///
/// Everything scrolls together under the close button, so a long title, large
/// text and the related settings also fit on a phone on its side.
void showHelpSheet(BuildContext context, Help help, {String? device}) {
  final l10n = context.l10n;
  final entry = help.inLanguage(l10n);
  final driverNote = entry.noteFor(device);
  // 40 % of a phone on its side, or with large text, is a line or two.
  final small =
      MediaQuery.sizeOf(context).height <
      MediaQuery.textScalerOf(context).scale(500);
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: AraColors.bgPanel,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
    ),
    builder: (context) => Consumer(
      builder: (context, ref, _) => DraggableScrollableSheet(
        initialChildSize: small ? 0.9 : 0.4,
        minChildSize: 0.2,
        maxChildSize: 0.9,
        expand: false,
        builder: (context, scrollController) => SafeArea(
          top: false,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(24, 24, 0, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.help_outline, size: 20),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              entry.title,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 32),
                      Text(
                        entry.body,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: AraColors.textSecondary,
                          height: 1.5,
                        ),
                      ),
                      if (driverNote != null) ...[
                        const SizedBox(height: 16),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AraColors.accentInfo.withValues(alpha: 0.08),
                            border: Border.all(
                              color: AraColors.accentInfo.withValues(
                                alpha: 0.4,
                              ),
                            ),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(
                                    Icons.memory,
                                    size: 14,
                                    color: AraColors.accentInfo,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      l10n.helpForDevice(device!),
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelMedium
                                          ?.copyWith(
                                            color: AraColors.accentInfo,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                driverNote,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: AraColors.textSecondary,
                                      height: 1.5,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (entry.relatedSettings.isNotEmpty) ...[
                        const SizedBox(height: 24),
                        Text(
                          l10n.helpRelatedSettings,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: AraColors.textTertiary),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final sId in entry.relatedSettings)
                              ActionChip(
                                label: Text(sId),
                                onPressed: () {
                                  // Jump to setting logic per §61.
                                  final index = buildSearchIndex();
                                  final sEntry = index.firstWhere(
                                    (e) => e.settingId == sId,
                                    orElse: () => const SettingsSearchEntry(
                                      label: '',
                                      groupLabel: '',
                                      keywords: <String>[],
                                    ),
                                  );

                                  if (sEntry.panelId != null) {
                                    final modalContext = context;
                                    ref
                                        .read(selectedSettingsPanelProvider.notifier)
                                        .select(sEntry.panelId!);
                                    ref
                                        .read(highlightedSettingProvider.notifier)
                                        .highlight(sId);
                                    Navigator.of(
                                      modalContext,
                                    ).pop(); // Close help modal
                                  }
                                },
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 14, 8, 0),
                child: IconButton(
                  onPressed: () => Navigator.pop(context),
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  icon: const Icon(Icons.close),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
