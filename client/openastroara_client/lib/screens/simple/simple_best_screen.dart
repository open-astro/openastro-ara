import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../services/tonight_sky_api.dart';
import '../../state/simple_messages_state.dart';
import '../../state/simple_run_state.dart';
import '../../state/sky_atlas/planetarium_selection_state.dart';
import '../../state/sky_atlas/tonight_sky_state.dart';
import '../../state/sky_atlas/tonights_best_list_state.dart';
import '../../state/ws/ws_providers.dart' show serverLinkUpProvider;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/sky_tonight.dart' show NightDark;
import '../../state/settings/site_settings_state.dart';
import 'simple_best_phone.dart';
import 'simple_plan_panel.dart' show simpleSelectionOf;

String _hhmm(DateTime t) {
  final l = t.toLocal();
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

/// Tonight's Best (#1900): the ranker's list with sort, filters, markers and
/// Image this, pushed over the shell like Monitor. It renders
/// [tonightsBestListProvider] and holds no sort, filter or marker logic.
class TonightsBestScreen extends ConsumerWidget {
  const TonightsBestScreen({
    super.key,
    required this.onImage,
    required this.onBack,
    this.onSearch,
    this.onSetSite,
    this.onShowSky,
  });

  /// Image this with no plan running: the shell closes this page and opens
  /// the plan sheet on [TonightSkyObject].
  final ValueChanged<TonightSkyObject> onImage;
  final VoidCallback onBack;

  /// The empty states' actions (Search, Set site); the shell wires both.
  final VoidCallback? onSearch;
  final VoidCallback? onSetSite;

  /// A target's card on a phone: closes this page over the sky, on it.
  final VoidCallback? onShowSky;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final list = ref.watch(tonightsBestListProvider);
    final choices = ref.watch(tonightsBestShownChoicesProvider);
    final ranked = ref.watch(tonightsBestProvider).value ?? const [];
    final anyRises = ranked.any((o) => o.maxAltitudeDeg > 0);
    // A site not loaded shows as no site (ADR 0015: no client default).
    final site = ref.watch(siteSettingsProvider).value;
    final noSite =
        site == null || (site.latitudeDeg == 0 && site.longitudeDeg == 0);
    final noDark = ref.watch(nightDarkProvider) == NightDark.never;
    final linkUp = ref.watch(serverLinkUpProvider);
    final rows = list.value;
    // Hide the controls when there is nothing to sort: no site, or nothing
    // well placed (the list after the never-rises cut, not the ranker's).
    final showControls =
        !noSite && (rows == null || rows.isNotEmpty || (choices.filtered && anyRises));
    final empty = switch ((noSite, list)) {
      (true, _) => _Empty(
        key: const Key('best-empty-site'),
        title: l10n.bestNoSiteTitle,
        body: l10n.bestNoSiteBody,
        action: l10n.bestSetSite,
        actionKey: 'best-set-site',
        onAction: onSetSite,
        amber: true,
      ),
      (_, AsyncData(:final value)) when value.isEmpty && !(choices.filtered && anyRises) =>
        _Empty(
          key: const Key('best-empty-none'),
          title: noDark ? l10n.nightNoFullDark : l10n.bestNoneTitle,
          body: noDark ? l10n.bestNoFullDarkBody : l10n.bestNoneBody,
          action: l10n.bestSearch,
          actionKey: 'best-search',
          onAction: onSearch,
        ),
      (_, AsyncData(:final value)) when value.isEmpty => switch (onlyNotUpYet(
        ref.watch(tonightsBestRankedProvider).value ?? const [],
        choices,
        nowUtc: ref.read(clockProvider)().toUtc(),
      )) {
        null => _Empty(
          key: const Key('best-empty-match'),
          title: l10n.bestNoMatchTitle,
          body: l10n.bestNoMatchBody,
          action: l10n.bestClearFilters,
          actionKey: 'best-clear-filters',
          onAction: ref.read(tonightsBestChoicesProvider.notifier).clearFilters,
        ),
        // Nobody need have picked a filter here: Show follows the sky.
        (:final opensUtc) => _Empty(
          key: const Key('best-empty-up'),
          title: l10n.bestNotUpTitle,
          body: opensUtc == null ? null : l10n.bestNotUpBody(_hhmm(opensUtc)),
          action: l10n.bestShowAllNight,
          actionKey: 'best-show-all-night',
          onAction: () => ref
              .read(tonightsBestChoicesProvider.notifier)
              .setShow(BestShow.allNight),
        ),
      },
      (_, AsyncError()) => _Empty(
        key: const Key('best-error'),
        title: l10n.bestLoadFailed,
        action: l10n.bestRetry,
        actionKey: 'best-retry',
        onAction: () => ref.invalidate(tonightsBestProvider),
      ),
      (_, AsyncData()) => null,
      _ => const _Skeleton(),
    };
    void pick(TonightSkyObject o) => ref
        .read(planetariumSelectionProvider.notifier)
        .set(simpleSelectionOf(o));
    return Scaffold(
      key: const Key('best-screen'),
      backgroundColor: AraColors.bgPrimary,
      body: PhoneBestPage(
        empty: empty,
        controls: showControls,
        note: linkUp ? null : const _OfflineNote(),
        onBack: onBack,
        onQueue: (o) => _addToQueue(context, ref, o),
        onImage: (o) {
          pick(o);
          onImage(o);
        },
        onShowSky: (o) {
          pick(o);
          (onShowSky ?? onBack)();
        },
      ),
    );
  }
}

/// No rig: the list shows in full and planning works offline (ADR 0004).
class _OfflineNote extends StatelessWidget {
  const _OfflineNote();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      key: const Key('best-offline'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          spacing: AraSpace.s8,
          children: [
            const Icon(
              Icons.link_off,
              size: 16,
              color: AraColors.accentWarning,
            ),
            // Wraps at large text instead of running off a phone.
            Flexible(
              child: Text(
                l10n.bestRigOff,
                style: kSimpleText.copyWith(color: AraColors.accentWarning),
              ),
            ),
          ],
        ),
        Text(l10n.bestOffline, style: kSimpleCaption),
      ],
    );
  }
}

class _Skeleton extends StatelessWidget {
  const _Skeleton();

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('best-loading'),
    spacing: AraSpace.s8,
    children: [
      for (var i = 0; i < 4; i++)
        Container(
          height: 72,
          decoration: BoxDecoration(
            color: AraColors.tileFill,
            borderRadius: BorderRadius.circular(AraRadius.container),
          ),
        ),
    ],
  );
}

class _Empty extends StatelessWidget {
  const _Empty({
    super.key,
    required this.title,
    this.body,
    required this.action,
    required this.actionKey,
    required this.onAction,
    this.amber = false,
  });

  final String title;
  final String? body;
  final String action;
  final String actionKey;
  final VoidCallback? onAction;
  final bool amber;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AraSpace.s24),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: AraSpace.s8,
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: kSimpleText.copyWith(fontSize: AraFontSize.simpleHeading),
            ),
            if (body != null)
              Text(body!, textAlign: TextAlign.center, style: kSimpleCaption),
            OutlinedButton(
              key: Key(actionKey),
              onPressed: onAction,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(44, 44),
                foregroundColor: amber ? AraColors.accentWarning : null,
                side: amber
                    ? const BorderSide(color: AraColors.accentWarning)
                    : null,
              ),
              child: Text(action),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Puts [o] in the queue, and says so, or why not.
Future<void> _addToQueue(
  BuildContext context,
  WidgetRef ref,
  TonightSkyObject o,
) async {
  final l10n = context.l10n;
  final selection = simpleSelectionOf(o);
  ref.read(planetariumSelectionProvider.notifier).set(selection);
  final messages = ref.read(simpleMessagesProvider.notifier);
  final run = ref.read(simpleRunProvider.notifier);
  // Read before the await: Back may close this page before the rig answers.
  final container = ProviderScope.containerOf(context, listen: false);
  final added = await run.create();
  if (added) {
    // The person's own tap, so the pill is posted directly (ADR 0021 rule 5).
    messages.show(
      SimpleMessageKind.result,
      l10n.bestAdded(selection.name),
      origin: SimpleStatusOrigin.plan,
    );
  } else if (container.read(simpleRunProvider).error case final error?) {
    // A refused add says why, through the existing error text.
    messages.show(
      SimpleMessageKind.error,
      error,
      origin: SimpleStatusOrigin.plan,
    );
  }
}
