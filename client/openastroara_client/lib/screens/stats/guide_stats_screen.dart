import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../services/guider_logs_api.dart' show GuiderLogFile;
import '../../state/guider/guide_logs_state.dart';
import '../../state/guider/guider_state.dart' show guiderPollProvider;
import '../../state/sky_atlas/tonight_sky_state.dart' show clockProvider;
import '../../state/time_sync_state.dart' show timeSyncStatusProvider;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../util/friendly_error.dart';
import '../../util/guide_log_stats.dart';
import '../../util/guide_range.dart';
import '../../util/observing_night.dart';
import '../../util/phd2_guide_log.dart';
import '../../widgets/adaptive_controls.dart';
import '../../widgets/page_with_stop.dart';
import '../../widgets/stats/guide_stats_charts.dart';
import '../simple/phone_banner.dart' show PhoneStat, PhoneStats;
import '../simple/phone_page.dart';
import '../simple/phone_sheet.dart';
import '../simple/simple_device_windows.dart' show simpleWindowStepper;
import '../simple/simple_plan_panel.dart' show simpleRunDuration;

/// Opens [GuideStatsScreen], from the enlarged guiding graph and the Stats page
/// of either look.
void openGuideStats(BuildContext context) => unawaited(
  Navigator.of(context).push(
    AraPageRoute<void>(
      grows: true,
      icon: Icons.query_stats,
      // The menu button beside the page has no room for the whole title.
      label: (l10n) => l10n.shellGuiding,
      builder: (_) => const GuideStatsScreen(),
    ),
  ),
);

/// #1874 — a guiding session in numbers and graphs, the same page in both
/// looks: the session that runs or the last one, or an earlier one of the
/// guider's logs on the rig, as a whole or a part of it. The approved look:
/// design/preview/simple-guide-stats-mock.html.
class GuideStatsScreen extends ConsumerStatefulWidget {
  const GuideStatsScreen({super.key});

  @override
  ConsumerState<GuideStatsScreen> createState() => _GuideStatsScreenState();
}

class _GuideStatsScreenState extends ConsumerState<GuideStatsScreen> {
  /// Simple Mode's list of sessions and logs is open over the page.
  bool _picking = false;
  final _sheet = ScrollController();

  /// What the rig's clock reads.
  late DateTime _now;

  @override
  void dispose() {
    _sheet.dispose();
    super.dispose();
  }

  String get _locale => Localizations.localeOf(context).toLanguageTag();
  String _clock(DateTime t) => DateFormat.Hm(_locale).format(t);

  /// "Tonight" or "Oct 3" by the rig's clock.
  String _day(DateTime t, {bool live = false}) =>
      live || isTonight(t, _now)
      ? context.l10n.monitorTonight
      : DateFormat.MMMd(_locale).format(t);

  static String _length(Phd2LogSession s) => simpleRunDuration(
    guideSessionEnd(s).difference(s.beganAt).inSeconds.toDouble(),
  );

  String _logName(GuiderLogFile log) => switch (log.startedAt) {
    final t? => '${_day(t)} · ${_clock(t)}',
    null => log.name,
  };

  /// The rig's last session is the one that the page follows by itself.
  void _openSession(GuideLogBook book, Phd2LogSession session) {
    final last =
        book.log == book.logs.first && session == book.sessions.first;
    final pick = ref.read(guideStatsPickProvider.notifier);
    last
        ? pick.open()
        : pick.open(log: book.log!.name, session: session.beganAt);
  }

  void _openLog(String name) =>
      ref.read(guideStatsPickProvider.notifier).open(log: name);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Without it a session that starts or stops by itself is seen late.
    ref.watch(guiderPollProvider);
    _now = guideRigTime(
      ref.watch(clockProvider)(),
      ref.watch(
        timeSyncStatusProvider.select((s) => s.value?.utcOffsetMinutes),
      ),
    );
    final logs = ref.watch(guideLogsProvider);
    final view = ref.watch(guideStatsViewProvider);
    final asked = ref.watch(guideStatsPickProvider.select((p) => p.log));
    final book = logs.value;
    // Another log was picked and is not here yet: not the last one's numbers
    // under its name.
    final other =
        asked != null &&
        asked != book?.log?.name &&
        (logs.isLoading || logs.hasError);
    final nothing = other || !logs.hasValue;
    final about = view == null || book == null || other
        ? null
        : Text(
            '${_day(view.session.beganAt, live: view.live)}'
            ' · ${_clock(view.session.beganAt)}'
            ' · ${view.live ? l10n.guideStatsRunning : _length(view.session)}',
            key: const Key('guide-stats-about'),
            // As the title beside it; the timeline says it in full size.
            textScaler: MediaQuery.textScalerOf(
              context,
            ).clamp(maxScaleFactor: 1.3),
          );
    return Scaffold(
      appBar: pageBar(
        context,
        title: l10n.guideStatsTitle,
        about: about,
        AppBar(
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.query_stats),
              const SizedBox(width: AraSpace.s8),
              Flexible(
                child: Text(
                  l10n.guideStatsTitle,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          actions: [
            if (about != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(right: AraSpace.s16),
                  child: DefaultTextStyle.merge(
                    style: kSimpleUnit,
                    child: about,
                  ),
                ),
              ),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: PhonePageBody(
          tools: [
            PhoneTool(
              key: const Key('guide-stats-sessions'),
              icon: Icons.list_alt,
              label: l10n.phoneSessions,
              selected: _picking,
              onTap: book == null || book.logs.isEmpty
                  ? null
                  : () => setState(() => _picking = !_picking),
            ),
          ],
          sheet: !_picking || book == null
              ? null
              : PhonePageSheet(
                  title: l10n.phoneSessions,
                  columns: 2,
                  onClose: () => setState(() => _picking = false),
                  child: _sessions(
                    l10n,
                    book,
                    view,
                    loading: other && logs.isLoading,
                  ),
                ),
          child: nothing && logs.isLoading
              ? const _Middle(child: AdaptiveProgressIndicator())
              : nothing && logs.hasError
              ? _failed(l10n, logs.error!, book)
              : _page(l10n, book, view, error: logs.error),
        ),
      ),
    );
  }

  /// Not read, and nothing to show instead.
  Widget _failed(
    AppLocalizations l10n,
    Object error,
    GuideLogBook? book,
  ) => _Middle(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: AraSpace.s16,
      children: [
        Text(
          friendlyError(l10n, error, action: l10n.guideStatsActionRead),
          key: const Key('guide-stats-error'),
          textAlign: TextAlign.center,
          style: kPhoneText,
        ),
        FilledButton(
          key: const Key('guide-stats-retry'),
          onPressed: () => ref.invalidate(guideLogsProvider),
          child: Text(l10n.bestRetry),
        ),
        // The way back to a log that does come; Simple's is in the bar.
        if (book != null && !phonePageOf(context)) _menus(l10n, book, null),
      ],
    ),
  );

  Widget _page(
    AppLocalizations l10n,
    GuideLogBook? book,
    GuideStatsView? view, {
    Object? error,
  }) {
    final phone = phonePageOf(context);
    final side = phonePageSideways(context);
    if (book == null || book.logs.isEmpty) {
      return _Middle(child: _quiet(l10n.guideStatsNone));
    }
    final picker = phone ? null : _menus(l10n, book, view);
    if (view == null) {
      return _Middle(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: AraSpace.s16,
          children: [
            _quiet(
              book.log == null
                  ? l10n.guideStatsNoSessions
                  : l10n.guideStatsNoSession,
            ),
            ?picker,
          ],
        ),
      );
    }
    final n = _Figures(l10n, view);
    return LayoutBuilder(
      builder: (context, room) {
        // The mock's: the graph over the whole width, the rest side by side
        // under it. A phone on its side has the height for neither.
        final wide = room.maxWidth >= 900 && room.maxHeight >= 560;
        final warning = error == null
            ? null
            : PhoneGroup(
                rows: [
                  Semantics(
                    liveRegion: true,
                    child: PhoneRow(
                      key: const Key('guide-stats-stale'),
                      leading: const Icon(
                        Icons.warning_amber,
                        size: 20,
                        color: AraColors.accentWarning,
                      ),
                      label: friendlyError(
                        l10n,
                        error,
                        action: l10n.guideStatsActionRead,
                      ),
                      trailing: TextButton(
                        key: const Key('guide-stats-retry'),
                        onPressed: () => ref.invalidate(guideLogsProvider),
                        child: Text(l10n.bestRetry),
                      ),
                    ),
                  ),
                ],
              );
        final numbers = PhoneGroup(
          key: const Key('guide-stats-numbers'),
          rows: [
            PhoneStats(
              columns: wide ? 5 : 3,
              big: wide,
              stats: n.strip,
            ),
            PhoneNote(
              n.verdict,
              key: const Key('guide-stats-verdict'),
              color: AraColors.textPrimary,
            ),
          ],
        );
        final timeline = _timeline(
          l10n,
          view,
          day: _day(view.session.beganAt, live: view.live),
          inRow: wide && MediaQuery.textScalerOf(context).scale(1) <= 1.3,
          height: wide
              ? 240
              : side
              ? math.max(room.maxHeight - 214, 120)
              : 200,
        );
        final scatter = PhoneGroup(
          head: l10n.guideStatsScatter,
          rows: [
            PhoneCell(
              padding: const EdgeInsets.all(AraSpace.s8),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: GuideStatsScatter(
                    key: const Key('guide-stats-scatter'),
                    frames: view.counted,
                    pixelScaleArcsec: view.session.pixelScaleArcsec,
                    half: view.half,
                  ),
                ),
              ),
            ),
            PhoneNote(
              view.stats.inArcsec ? l10n.guideStatsRings : l10n.guideStatsRingPx,
            ),
          ],
        );
        final table = PhoneGroup(
          key: const Key('guide-stats-table'),
          head: l10n.guideStatsNumbers,
          rows: [
            ...n.table(context),
            PhoneNote(
              l10n.guideStatsUsed(
                '${view.stats.samples}',
                '${view.frames.length}',
              ),
              key: const Key('guide-stats-used'),
            ),
            if (!view.stats.inArcsec) PhoneNote(l10n.guideStatsNoScale),
            PhoneNote(l10n.guideStatsHow),
          ],
        );
        final gap = side ? AraSpace.s8 : AraSpace.s12;
        return SingleChildScrollView(
          key: const Key('guide-stats-page'),
          padding: side
              ? EdgeInsets.only(bottom: phonePageFoot(context))
              : const EdgeInsets.all(AraSpace.s12),
          child: Center(
            child: ConstrainedBox(
              // In Simple Mode the page's frame has set its width already.
              constraints: BoxConstraints(
                maxWidth: phone ? double.infinity : 1180,
              ),
              child: PhoneLook(
                sideways: side,
                columns: wide || side ? 2 : 1,
                child: wide
                    ? PhoneLines(
                        gap: gap,
                        children: [
                          ?picker,
                          ?warning,
                          numbers,
                          timeline,
                          PhoneSplit(
                            leftFlex: 2,
                            rightFlex: 3,
                            left: [scatter],
                            right: [table],
                          ),
                        ],
                      )
                    : PhoneSplit(
                        leftFlex: 6,
                        rightFlex: 5,
                        left: [?picker, ?warning, numbers, timeline],
                        right: [scatter, table],
                      ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _quiet(String text) => Text(
    text,
    key: const Key('guide-stats-empty'),
    textAlign: TextAlign.center,
    style: kPhoneText.copyWith(color: AraColors.textSecondary),
  );

  Widget _timeline(
    AppLocalizations l10n,
    GuideStatsView view, {
    required String day,
    required bool inRow,
    required double height,
  }) {
    final session = view.session;
    final whole = (from: session.beganAt, to: guideSessionEnd(session));
    final now = view.range ?? whole;
    final pick = ref.read(guideStatsPickProvider.notifier);
    void select(GuideRange range) => range == whole
        ? pick.clearRange()
        : pick.select(view.log.name, session.beganAt, range);
    // The way without a drag.
    Widget end(String id, String name, DateTime t, {required bool start}) {
      final less = stepGuideRange(whole, now, start: start, on: false);
      final more = stepGuideRange(whole, now, start: start, on: true);
      return PhoneRow(
        label: name,
        trailing: simpleWindowStepper(
          id: 'guide-stats-$id',
          text: _clock(t),
          name: name,
          width: 180,
          onLess: less == now ? null : () => select(less),
          onMore: more == now ? null : () => select(more),
        ),
      );
    }

    final choices = [
      end('from', l10n.guideStatsFrom, now.from, start: true),
      end('to', l10n.guideStatsTo, now.to, start: false),
      PhoneRow(
        label: l10n.guideStatsIncludeSettling,
        sub: inRow ? null : l10n.guideStatsIncludeSettlingWhat,
        trailing: PhoneSwitch(
          id: 'guide-stats-settling',
          on: ref.watch(
            guideStatsPickProvider.select((p) => p.includeSettling),
          ),
          words: (l10n.deviceOn, l10n.deviceOff),
          group: l10n.guideStatsIncludeSettling,
          onChanged: pick.setIncludeSettling,
        ),
      ),
    ];
    return PhoneGroup(
      head: l10n.guideStatsTimeline,
      rows: [
        PhoneRow(
          key: const Key('guide-stats-range'),
          label: l10n.guideStatsSpan(_clock(now.from), _clock(now.to)),
          sub: [
            day,
            view.range == null
                ? l10n.guideStatsWhole
                : l10n.guideStatsUsed(
                    '${view.stats.samples}',
                    '${view.frames.length}',
                  ),
          ].join(' · '),
          trailing: view.range == null
              ? null
              : TextButton(
                  key: const Key('guide-stats-whole'),
                  onPressed: pick.clearRange,
                  child: Text(l10n.guideStatsWhole),
                ),
        ),
        PhoneCell(
          padding: const EdgeInsets.symmetric(vertical: AraSpace.s4),
          child: GuideStatsTimeline(
            key: const Key('guide-stats-timeline'),
            session: session,
            end: whole.to,
            half: view.half,
            range: view.range,
            onPick: select,
            height: height,
          ),
        ),
        PhoneCell(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AraSpace.s4,
            children: [
              Wrap(
                spacing: 14,
                runSpacing: AraSpace.s4,
                children: [
                  _Legend(l10n.shellRa, AraColors.accentInfo),
                  _Legend(l10n.shellDec, AraColors.errorText, dash: 5),
                  _Legend(l10n.guideStatsDither, AraColors.textTertiary,
                      upright: true),
                  _Legend(
                    l10n.guiderStateSettling,
                    AraColors.textPrimary.withValues(alpha: 0.2),
                    band: true,
                  ),
                  _Legend(l10n.guiderStateStarLost, AraColors.accentWarning,
                      dash: 2, upright: true),
                ],
              ),
              Text(l10n.guideStatsDragHint, style: kSimpleCaption),
            ],
          ),
        ),
        if (inRow)
          Row(children: [for (final c in choices) Expanded(child: c)])
        else
          ...choices,
      ],
    );
  }

  /// Simple Mode's list: the open log's sessions, then the logs.
  Widget _sessions(
    AppLocalizations l10n,
    GuideLogBook book,
    GuideStatsView? view, {
    required bool loading,
  }) => PhoneSheetBody(
    controller: _sheet,
    children: [
      if (loading)
        const Padding(
          padding: EdgeInsets.all(AraSpace.s24),
          child: Center(child: AdaptiveProgressIndicator()),
        )
      else if (book.sessions.isEmpty)
        PhoneGroup(rows: [PhoneNote(l10n.guideStatsNoSession)])
      else
        PhonePick(
          head: switch (book.log!.startedAt) {
            final t? => _day(t),
            null => null,
          },
          options: [
            for (final (i, s) in book.sessions.indexed)
              (
                Key('guide-stats-session-$i'),
                '${_clock(s.beganAt)} · ${_length(s)}',
                l10n.guideStatsFrames(s.frames.length),
                s == view?.session,
                () {
                  _openSession(book, s);
                  setState(() => _picking = false);
                },
              ),
          ],
        ),
      PhonePick(
        head: l10n.guideStatsLogs,
        options: [
          for (final (i, log) in book.logs.indexed)
            (
              Key('guide-stats-log-$i'),
              _logName(log),
              null,
              log.name == book.log?.name,
              // The list stays, for the log's sessions at its top.
              () {
                _openLog(log.name);
                if (_sheet.hasClients) _sheet.jumpTo(0);
              },
            ),
        ],
      ),
    ],
  );

  /// Standard's two menus.
  Widget _menus(
    AppLocalizations l10n,
    GuideLogBook book,
    GuideStatsView? view,
  ) => PhoneGroup(
    rows: [
      PhoneCell(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Wrap(
          spacing: AraSpace.s24,
          runSpacing: AraSpace.s8,
          children: [
            _Menu<String>(
              key: const Key('guide-stats-log'),
              name: l10n.guideStatsLog,
              value: book.log?.name,
              items: [
                for (final log in book.logs) (log.name, _logName(log)),
              ],
              onPick: _openLog,
            ),
            if (book.sessions.isNotEmpty)
              _Menu<DateTime>(
                key: const Key('guide-stats-session'),
                name: l10n.guideStatsSession,
                value: view?.session.beganAt,
                items: [
                  for (final s in book.sessions)
                    (s.beganAt, '${_clock(s.beganAt)} · ${_length(s)}'),
                ],
                onPick: (began) => _openSession(
                  book,
                  book.sessions.firstWhere((s) => s.beganAt == began),
                ),
              ),
          ],
        ),
      ),
    ],
  );
}

/// The one thing on the page, in its middle.
class _Middle extends StatelessWidget {
  const _Middle({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(AraSpace.s24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: child,
      ),
    ),
  );
}

class _Menu<T> extends StatelessWidget {
  const _Menu({
    super.key,
    required this.name,
    required this.value,
    required this.items,
    required this.onPick,
  });

  final String name;
  final T? value;
  final List<(T, String)> items;
  final ValueChanged<T> onPick;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: AraSpace.s8,
    children: [
      Text(name, style: kSimpleUnit),
      Flexible(
        child: Semantics(
          label: name,
          child: DropdownButton<T>(
            value: value,
            underline: const SizedBox.shrink(),
            style: DefaultTextStyle.of(context).style.merge(kPhoneText),
            onChanged: (v) {
              if (v != null) onPick(v);
            },
            items: [
              for (final (v, text) in items)
                DropdownMenuItem(value: v, child: Text(text)),
            ],
          ),
        ),
      ),
    ],
  );
}

/// How the graph draws a thing, and its name.
class _Legend extends StatelessWidget {
  const _Legend(
    this.name,
    this.color, {
    this.dash,
    this.upright = false,
    this.band = false,
  });

  final String name;
  final Color color;
  final double? dash;
  final bool upright;
  final bool band;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      SizedBox(
        width: upright ? 6 : 20,
        height: 12,
        child: CustomPaint(painter: _LegendPainter(color, dash, upright, band)),
      ),
      Flexible(child: Text(name, style: kSimpleCaption)),
    ],
  );
}

class _LegendPainter extends CustomPainter {
  _LegendPainter(this.color, this.dash, this.upright, this.band);

  final Color color;
  final double? dash;
  final bool upright;
  final bool band;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.6;
    if (band) {
      canvas.drawRect(Offset.zero & size, paint);
      return;
    }
    final long = upright ? size.height : size.width;
    final on = dash ?? long;
    for (var d = 0.0; d < long; d += on + 3) {
      final to = math.min(d + on, long);
      canvas.drawLine(
        upright ? Offset(size.width / 2, d) : Offset(d, size.height / 2),
        upright ? Offset(size.width / 2, to) : Offset(to, size.height / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LegendPainter old) =>
      color != old.color ||
      dash != old.dash ||
      upright != old.upright ||
      band != old.band;
}

/// Above this share of RA errors that change sides RA swings, below the other
/// it lags; what is between is the noise of the air.
const double _kOscHigh = 0.7, _kOscLow = 0.3;

/// Fewer frames say nothing of an oscillation.
const int _kOscFrames = 20;

/// The page's numbers in words, in arcseconds where the log has a pixel scale,
/// with the pixels beside them.
class _Figures {
  _Figures(this.l10n, this.view);

  final AppLocalizations l10n;
  final GuideStatsView view;

  GuideLogStats get _s => view.stats;

  String _two(double v, bool sign) {
    final plain = v.abs().toStringAsFixed(2); // l10n-ok
    final text = l10n.decimalSign(plain);
    if (double.parse(plain) == 0 || !sign && v >= 0) return text;
    return '${v < 0 ? '−' : '+'}$text';
  }

  /// "0.62″", or "0.17 px" without a pixel scale.
  String _main(double? v, {bool sign = false}) => v == null
      ? '–'
      : '${_two(v, sign)}${_s.inArcsec ? '″' : ' px'}';

  /// The same in pixels; null without a pixel scale, where [_main] says it.
  String? _px(double? v, {bool sign = false}) => v == null || !_s.inArcsec
      ? null
      : '${_two(v / view.session.pixelScaleArcsec!, sign)} px';

  bool? get _swings => _s.samples < _kOscFrames || _s.raOscIndex == null
      ? null
      : _s.raOscIndex! > _kOscHigh;
  bool get _lags =>
      _s.samples >= _kOscFrames && (_s.raOscIndex ?? 1) < _kOscLow;

  List<PhoneStat> get strip {
    PhoneStat rms(String id, String name, double? v) => PhoneStat(
      _main(v),
      [name, ?_px(v)].join('\n'),
      key: Key('guide-stats-$id'),
    );
    return [
      rms('rms-total', l10n.guideStatsRmsTotal, _s.rmsTotal),
      rms('rms-ra', l10n.guideGraphRmsRa, _s.rmsRa),
      rms('rms-dec', l10n.guideGraphRmsDec, _s.rmsDec),
      PhoneStat(
        _s.decDriftPerMin == null
            ? '–'
            : '${_main(_s.decDriftPerMin, sign: true)}/min',
        [
          l10n.guideStatsDecDrift,
          if (_s.raDriftPerMin != null)
            l10n.guideStatsRaDrift(
              '${_main(_s.raDriftPerMin, sign: true)}/min',
            ),
        ].join('\n'),
        key: const Key('guide-stats-drift'),
      ),
      PhoneStat(
        switch (_s.raOscIndex) {
          final i? => l10n.decimal(i, 2),
          null => '–',
        },
        [
          l10n.guideStatsRaOscillation,
          if (_swings case final swings?)
            swings
                ? l10n.guideStatsOscHigh
                : _lags
                ? l10n.guideStatsOscLow
                : l10n.guideStatsOscUsual,
        ].join('\n'),
        key: const Key('guide-stats-osc'),
      ),
    ];
  }

  String get verdict => _s.samples == 0
      ? l10n.guideStatsNoFrames
      : [
          switch (_s.verdict.weakerAxis) {
            GuideAxis.ra => l10n.guideStatsWeakerRa,
            GuideAxis.dec => l10n.guideStatsWeakerDec,
            null => l10n.guideStatsEven,
          },
          switch (_s.verdict.steadyDriftAxis) {
            GuideAxis.ra => l10n.guideStatsSteadyRa,
            GuideAxis.dec => l10n.guideStatsSteadyDec,
            null => l10n.guideStatsNoDrift,
          },
          if (_swings ?? false) l10n.guideStatsOscHighWhy,
          if (_lags) l10n.guideStatsOscLowWhy,
        ].join(' ');

  /// The table: a line for each figure with its axes beside each other, and at
  /// large text a line for each of them.
  List<Widget> table(BuildContext context) {
    (String, String?)? value(double? v, {bool sign = false}) =>
        v == null ? null : (_main(v, sign: sign), _px(v, sign: sign));
    final names = [l10n.shellRa, l10n.shellDec, l10n.guideStatsTotal];
    final lines = <(String, List<(String, String?)?>)>[
      (l10n.deviceRms, [value(_s.rmsRa), value(_s.rmsDec), value(_s.rmsTotal)]),
      (l10n.guideStatsPeak, [value(_s.peakRa), value(_s.peakDec), null]),
      (
        l10n.guideStatsDriftPerMin,
        [
          value(_s.raDriftPerMin, sign: true),
          value(_s.decDriftPerMin, sign: true),
          null,
        ],
      ),
      (
        l10n.guideStatsOscIndex,
        [
          if (_s.raOscIndex case final i?)
            (l10n.decimal(i, 2), null)
          else
            null,
          null,
          null,
        ],
      ),
    ];
    if (MediaQuery.textScalerOf(context).scale(1) > 1.3) {
      return [
        for (final (name, values) in lines)
          for (final (i, v) in values.indexed)
            if (v != null)
              PhoneRow(
                label: '$name · ${names[i]}',
                value: [v.$1, ?v.$2].join('\n'),
              ),
      ];
    }
    Widget line(Widget first, List<Widget> rest) => PhoneCell(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      child: Row(
        spacing: AraSpace.s8,
        children: [
          Expanded(flex: 4, child: first),
          for (final w in rest) Expanded(flex: 3, child: w),
        ],
      ),
    );
    return [
      ExcludeSemantics(
        child: line(const SizedBox.shrink(), [
          for (final name in names)
            Text(name, textAlign: TextAlign.right, style: kSimpleCaption),
        ]),
      ),
      for (final (name, values) in lines)
        line(ExcludeSemantics(child: Text(name, style: kSimpleUnit)), [
          for (final (i, v) in values.indexed)
            v == null
                ? const SizedBox.shrink()
                : Semantics(
                    label: '$name, ${names[i]}: ${[v.$1, ?v.$2].join(', ')}',
                    excludeSemantics: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(v.$1, style: kPhoneText),
                        if (v.$2 case final px?) Text(px, style: kSimpleUnit),
                      ],
                    ),
                  ),
        ]),
    ];
  }
}
