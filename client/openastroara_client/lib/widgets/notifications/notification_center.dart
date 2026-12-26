import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../screens/simple/phone_sheet.dart' show PhoneSheetHeader, kPhoneText, phoneIsSideways;
import '../../services/notifications_api.dart';
import '../../state/diagnostics/diagnostics_state.dart';
import '../../state/faults/faults_state.dart';
import '../../state/notifications/notifications_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/friendly_error.dart';
import '../../util/notice_words.dart';
import '../../l10n/l10n.dart';
import '../adaptive_controls.dart';
import '../status_indicator.dart';

/// §46 — the inbox the app never had. Things Ara decides on its own overnight
/// (the guider gave up, a fault reaction fired, the sequence stopped early)
/// were only ever visible to whoever happened to be watching the right screen.
/// The bell keeps them until you read them.
///
/// Everything here moves: the panel grows out of the bell rather than
/// appearing, rows fade as they leave rather than snapping, and the badge
/// settles into its new number. None of it is decoration — motion is what
/// tells you *what just happened* without a word of explanation.

/// Panel geometry. One place, so the open animation and the layout can't drift.
const double _panelWidth = 400;
const double _panelMaxHeight = 540;

/// Below this the rows under the list scroll with it, at its top.
const double _shortList = 320;
const Duration _openDuration = Duration(milliseconds: 220);
const Duration _rowLeaveDuration = Duration(milliseconds: 180);

/// Top-bar bell with an unread badge. Silent when there is nothing waiting —
/// no badge, no colour, just the outline icon. Both looks use it: Full's opens
/// the list over the app, Simple's [onPressed] opens it as a popover.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({
    super.key,
    this.iconSize = 18,
    this.style,
    this.onPressed,
    this.counts = true,
  });

  /// Shows how many are unread.
  final bool counts;

  final double iconSize;
  final ButtonStyle? style;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadNotificationCountProvider);
    final urgent = ref.watch(hasUrgentNotificationProvider);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        IconButton(
          icon: Icon(unread > 0 ? Icons.notifications : Icons.notifications_none,
              size: iconSize),
          style: style,
          tooltip: unread == 0
              ? context.l10n.noticesTitle
              : context.l10n.noticesUnread(unread),
          onPressed: onPressed ?? () => showNotificationCenter(context),
        ),
        // The badge grows in rather than blinking on, and slides to its new
        // number — a count that changes silently is a count you don't notice.
        Positioned(
          right: 3,
          top: 5,
          child: IgnorePointer(
            child: AnimatedScale(
              scale: counts && unread > 0 ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutBack,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                constraints: const BoxConstraints(minWidth: 16),
                decoration: BoxDecoration(
                  color: urgent ? AraColors.accentError : AraColors.accentInfo,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: SizeTransition(
                        sizeFactor: anim, axis: Axis.vertical, child: child),
                  ),
                  child: Text(
                    unread > 99 ? '99+' : '$unread',
                    key: ValueKey<int>(unread),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 9,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: AraColors.onFill),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Opens the inbox as a panel anchored under the top bar, growing out of the
/// corner it was opened from the way a menu does — not landing on top of the
/// app like a dialog.
Future<void> showNotificationCenter(BuildContext context) =>
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: context.l10n.noticesClose,
      barrierColor: AraColors.barrierLight,
      transitionDuration: _openDuration,
      pageBuilder: (_, _, _) => const _NotificationCenter(),
      transitionBuilder: (_, animation, _, child) {
        final eased =
            CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: eased,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1).animate(eased),
            alignment: Alignment.topRight,
            child: child,
          ),
        );
      },
    );

class _NotificationCenter extends ConsumerWidget {
  const _NotificationCenter();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Align(
      alignment: Alignment.topRight,
      child: Padding(
        padding: const EdgeInsets.only(top: 50, right: 10),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: BackdropFilter(
            // The app stays faintly visible behind the panel, so it reads as
            // something laid over your session rather than a new place.
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Container(
              width: _panelWidth,
              constraints: const BoxConstraints(maxHeight: _panelMaxHeight),
              decoration: BoxDecoration(
                color: AraColors.bgPanel.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: AraColors.border.withValues(alpha: 0.8), width: 0.5),
                boxShadow: const [
                  BoxShadow(
                      color: AraColors.panelShadow, blurRadius: 28, offset: Offset(0, 8)),
                ],
              ),
              child: NotificationList(
                onClose: () => Navigator.of(context).pop(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The list itself, without its frame: what both looks' bells open.
class NotificationList extends ConsumerWidget {
  const NotificationList({
    super.key,
    required this.onClose,
    this.footer = const [],
    this.phone = false,
  });

  final VoidCallback onClose;

  /// On an upright phone's sheet: its header, and larger targets.
  final bool phone;

  /// Always in view under the list; on a small or sideways phone the first rows
  /// of the list, scrolling with it.
  final List<Widget> footer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(notificationInboxProvider);
    final unread = ref.watch(unreadNotificationCountProvider);
    // On a phone held sideways the notices come first, and the all-clear lines
    // follow them. Something wrong right now goes over them, always in view.
    final side = phone && phoneIsSideways(context);
    final under =
        side &&
        ref.watch(activeFaultsProvider).byDeviceType.isEmpty &&
        ref.watch(diagnosticsStateProvider).level == StatusLevel.connected;
    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, box) {
          final short =
              side ||
              box.maxHeight < MediaQuery.textScalerOf(context).scale(_shortList);
          final inList = short ? footer : const <Widget>[];
          Widget note(Widget child) => inList.isEmpty
              ? child
              : ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: under ? [child, ...inList] : [...inList, child],
                );
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (phone)
                PhoneSheetHeader(
                  title: context.l10n.noticesTitle,
                  about: unread == 0
                      ? null
                      : TextButton(
                          onPressed: () => ref
                              .read(notificationInboxProvider.notifier)
                              .markAllRead(),
                          child: Text(context.l10n.noticesMarkAllRead),
                        ),
                  onClose: onClose,
                )
              else
                _Header(unread: unread, onClose: onClose),
              Flexible(
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  alignment: Alignment.topCenter,
                  child: async.when(
                    loading: () => note(const SizedBox(
                        height: 170,
                        child: Center(
                            child: SizedBox(
                                width: 22,
                                height: 22,
                                child:
                                    AdaptiveProgressIndicator(strokeWidth: 2))))),
                    error: (e, _) => note(_Empty(
                      icon: Icons.cloud_off,
                      title: friendlyError(context.l10n, e,
                          action: context.l10n.actionLoadNotifications),
                    )),
                    data: (items) => items == null || items.isEmpty
                        ? note(_Empty.of(context, items, side: side))
                        : _Body(
                            items: items,
                            around: inList,
                            under: under,
                            side: side,
                          ),
                  ),
                ),
              ),
              // Never more than half, so an opened row leaves the notices room.
              if (!short && footer.isNotEmpty)
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: box.maxHeight / 2),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: footer,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header({required this.unread, required this.onClose});

  final int unread;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 13, 8, 11),
      child: Row(
        children: [
          Expanded(
            child: Text(context.l10n.noticesTitle,
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.2)),
          ),
          // Appears only when there is something to mark, and fades rather
          // than popping into the row.
          AnimatedOpacity(
            opacity: unread > 0 ? 1 : 0,
            duration: const Duration(milliseconds: 180),
            child: IgnorePointer(
              ignoring: unread == 0,
              child: TextButton(
                onPressed: () =>
                    ref.read(notificationInboxProvider.notifier).markAllRead(),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: theme.textTheme.bodySmall,
                  foregroundColor: AraColors.accentInfo,
                ),
                child: Text(context.l10n.noticesMarkAllRead),
              ),
            ),
          ),
          const SizedBox(width: 2),
          IconButton(
            icon: const Icon(Icons.close, size: 15),
            tooltip: context.l10n.noticesClose,
            visualDensity: VisualDensity.compact,
            color: AraColors.textSecondary,
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({
    required this.items,
    required this.around,
    this.under = false,
    this.side = false,
  });

  final List<AraNotification> items;

  /// Rows over the notices, or [under] them.
  final List<Widget> around;
  final bool under;

  /// On a phone held sideways.
  final bool side;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final list = items;
    final truncated = ref.read(notificationInboxProvider.notifier).truncated;
    // Day headings the way you'd say them, so a long backlog reads as a
    // timeline instead of one undifferentiated wall.
    final rows = <Widget>[
      if (!under) ...around,
      if (side && !under) const SizedBox(height: 8),
    ];
    String? lastDay;
    for (final (i, n) in list.indexed) {
      final day = _dayLabel(context.l10n, n.postedUtc);
      if (day != lastDay) {
        // Sideways today goes without saying.
        if (!side || day != context.l10n.noticesToday) {
          rows.add(_DayHeading(label: day));
        }
        lastDay = day;
      }
      rows.add(
        side
            ? _SideRow(
                key: ValueKey<String>(n.id),
                item: n,
                first:
                    i == 0 ||
                    _dayLabel(context.l10n, list[i - 1].postedUtc) != day,
                last:
                    i == list.length - 1 ||
                    _dayLabel(context.l10n, list[i + 1].postedUtc) != day,
              )
            : _Row(key: ValueKey<String>(n.id), item: n),
      );
    }
    if (truncated) {
      rows.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Text(
          context.l10n.noticesTruncated(list.length),
          style: theme.textTheme.bodySmall
              ?.copyWith(color: AraColors.textDisabled),
        ),
      ));
    }
    if (under) rows.addAll([const SizedBox(height: 8), ...around]);
    // builder, not children: the backlog can reach ~500 rows and a plain
    // ListView would materialize all of them on open.
    return ListView.builder(
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: 6),
      itemCount: rows.length,
      itemBuilder: (_, i) => rows[i],
    );
  }
}

String _dayLabel(AppLocalizations l10n, DateTime when, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final day = DateTime(when.year, when.month, when.day);
  final delta = DateTime(today.year, today.month, today.day).difference(day).inDays;
  if (delta <= 0) return l10n.noticesToday;
  if (delta == 1) return l10n.noticesYesterday;
  final locale = l10n.localeName;
  return (delta < 7 ? DateFormat.EEEE(locale) : DateFormat.MMMMd(locale))
      .format(day);
}

class _DayHeading extends StatelessWidget {
  const _DayHeading({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Text(
          label.toUpperCase(),
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: AraColors.textDisabled,
                fontSize: 10,
                letterSpacing: 0.8,
                fontWeight: FontWeight.w600,
              ),
        ),
      );
}

/// One entry on a phone held sideways: a row of a card of them, with its time
/// at the right.
class _SideRow extends ConsumerWidget {
  const _SideRow({
    super.key,
    required this.item,
    required this.first,
    required this.last,
  });

  final AraNotification item;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notices = ref.read(notificationInboxProvider.notifier);
    final words = noticeWords(context.l10n, item);
    const round = Radius.circular(AraRadius.pill);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Material(
        color: AraColors.bgPanel,
        borderRadius: BorderRadius.vertical(
          top: first ? round : Radius.zero,
          bottom: last ? round : Radius.zero,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: item.read ? null : () => notices.markRead(item.id),
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: first
                  ? null
                  : const Border(top: BorderSide(color: AraColors.border)),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                children: [
                  const SizedBox(width: 12),
                  Icon(
                    _RowState._icon(item.severity),
                    size: 18,
                    color: _RowState._color(item.severity),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            words.title,
                            style: kPhoneText.copyWith(
                              height: 1.2,
                              fontWeight: item.read ? null : FontWeight.w600,
                            ),
                          ),
                          if (words.message.isNotEmpty)
                            Text(
                              words.message,
                              style: kSimpleUnit.copyWith(height: 1.25),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        DateFormat.Hm(
                          context.l10n.localeName,
                        ).format(item.postedUtc),
                        style: kSimpleUnit,
                      ),
                      Text(
                        _RowState._categoryLabel(context.l10n, item.category),
                        style: AraText.caption,
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    tooltip: context.l10n.pillsDismiss,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 44,
                      height: 44,
                    ),
                    color: AraColors.textSecondary,
                    onPressed: () => notices.dismiss(item.id),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One entry. Hovering reveals the dismiss control — at rest the row is just
/// what happened. A touch screen has no hover: there it always shows. Dismissing collapses the row instead of making the list jump.
class _Row extends ConsumerStatefulWidget {
  const _Row({super.key, required this.item});

  final AraNotification item;

  @override
  ConsumerState<_Row> createState() => _RowState();
}

class _RowState extends ConsumerState<_Row> {
  bool _hovered = false;
  bool _leaving = false;

  Future<void> _dismiss() async {
    setState(() => _leaving = true);
    // Let the collapse play out before the list rebuilds without this row.
    await Future<void>.delayed(_rowLeaveDuration);
    if (!mounted) return;
    await ref.read(notificationInboxProvider.notifier).dismiss(widget.item.id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final item = widget.item;
    final words = noticeWords(context.l10n, item);
    final touch = switch (theme.platform) {
      TargetPlatform.iOS || TargetPlatform.android => true,
      _ => false,
    };
    return AnimatedSize(
      duration: _rowLeaveDuration,
      curve: Curves.easeInOut,
      child: AnimatedOpacity(
        opacity: _leaving ? 0 : 1,
        duration: _rowLeaveDuration,
        child: _leaving
            ? const SizedBox(width: double.infinity)
            : MouseRegion(
                onEnter: (_) => setState(() => _hovered = true),
                onExit: (_) => setState(() => _hovered = false),
                child: GestureDetector(
                  onTap: item.read
                      ? null
                      : () => ref
                          .read(notificationInboxProvider.notifier)
                          .markRead(item.id),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                    padding: const EdgeInsets.fromLTRB(10, 9, 6, 9),
                    decoration: BoxDecoration(
                      color: _hovered
                          ? AraColors.textSecondary.withValues(alpha: 0.08)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(_icon(item.severity),
                              size: 15, color: _color(item.severity)),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                words.title,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  height: 1.25,
                                  fontWeight: item.read
                                      ? FontWeight.w400
                                      : FontWeight.w600,
                                ),
                              ),
                              if (words.message.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(words.message,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                        height: 1.35,
                                        color: AraColors.textSecondary)),
                              ],
                              const SizedBox(height: 3),
                              Text(
                                '${_categoryLabel(context.l10n, item.category)} · ${relativeTime(context.l10n, item.postedUtc)}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                    fontSize: 11,
                                    color: AraColors.textDisabled),
                              ),
                            ],
                          ),
                        ),
                        // Unread marker and dismiss share one slot: the dot is
                        // what you see at rest, the X is what you get when you
                        // reach for the row.
                        SizedBox(
                          width: touch ? 44 : 26,
                          child: Center(
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 140),
                              child: _hovered || touch
                                  ? IconButton(
                                      key: const ValueKey('dismiss'),
                                      icon: Icon(Icons.close, size: touch ? 18 : 13),
                                      tooltip: context.l10n.pillsDismiss,
                                      padding: EdgeInsets.zero,
                                      constraints: touch
                                          ? const BoxConstraints(
                                              minWidth: 44, minHeight: 44)
                                          : const BoxConstraints(
                                              minWidth: 24, minHeight: 24),
                                      visualDensity: touch
                                          ? VisualDensity.standard
                                          : VisualDensity.compact,
                                      color: AraColors.textSecondary,
                                      onPressed: _dismiss,
                                    )
                                  : item.read
                                      ? const SizedBox(
                                          key: ValueKey('none'), width: 8)
                                      : Container(
                                          key: const ValueKey('unread'),
                                          width: 7,
                                          height: 7,
                                          decoration: const BoxDecoration(
                                            color: AraColors.accentInfo,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  static IconData _icon(NotificationSeverity s) => switch (s) {
        NotificationSeverity.info => Icons.info_outline,
        NotificationSeverity.warning => Icons.warning_amber_outlined,
        NotificationSeverity.error => Icons.error_outline,
        NotificationSeverity.critical => Icons.dangerous_outlined,
      };

  static Color _color(NotificationSeverity s) => switch (s) {
        NotificationSeverity.info => AraColors.accentInfo,
        NotificationSeverity.warning => AraColors.accentBusy,
        NotificationSeverity.error ||
        NotificationSeverity.critical =>
          AraColors.accentError,
      };

  static String _categoryLabel(AppLocalizations l10n, NotificationCategory c) => switch (c) {
        NotificationCategory.equipment => l10n.noticesCategoryEquipment,
        NotificationCategory.sequence => l10n.noticesCategoryRun,
        NotificationCategory.storage => l10n.noticesCategoryStorage,
        NotificationCategory.software => 'Ara',
        NotificationCategory.safety => l10n.noticesCategorySafety,
        NotificationCategory.alarm => l10n.noticesCategoryAlarm,
      };
}

/// "4 minutes ago" beats a timestamp when you're reading the night back.
/// Falls back to a date once it stops being about tonight.
String relativeTime(AppLocalizations l10n, DateTime when, {DateTime? now}) {
  final delta = (now ?? DateTime.now()).difference(when);
  if (delta.isNegative || delta.inSeconds < 45) return l10n.noticesJustNow;
  if (delta.inMinutes < 60) return l10n.noticesMinutesAgo(delta.inMinutes);
  if (delta.inHours < 24) return l10n.noticesHoursAgo(delta.inHours);
  if (delta.inDays < 7) return l10n.noticesDaysAgo(delta.inDays);
  return DateFormat('yyyy-MM-dd').format(when);
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.icon,
    required this.title,
    this.detail,
    this.side = false,
  });

  /// On a phone held sideways, which has no height to spare.
  final bool side;

  /// No rig to ask (null), or nothing to tell.
  factory _Empty.of(
    BuildContext context,
    List<AraNotification>? items, {
    bool side = false,
  }) =>
      items == null
          ? _Empty(
              icon: Icons.cloud_off,
              title: context.l10n.noticesNoRig,
              side: side,
            )
          : _Empty(
              side: side,
              icon: Icons.check_circle_outline,
              title: context.l10n.noticesNone,
              detail: context.l10n.noticesNoneDetail,
            );

  final IconData icon;
  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: side
          ? const EdgeInsets.fromLTRB(16, 8, 16, 14)
          : const EdgeInsets.fromLTRB(30, 34, 30, 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 26, color: AraColors.textDisabled),
          SizedBox(height: side ? 6 : 12),
          Text(title,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge
                  ?.copyWith(color: AraColors.textSecondary, height: 1.35)),
          if (detail != null) ...[
            const SizedBox(height: 7),
            Text(detail!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: AraColors.textDisabled, height: 1.4)),
          ],
        ],
      ),
    );
  }
}
