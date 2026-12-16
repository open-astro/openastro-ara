import 'package:material_ui/material_ui.dart';
import '../../util/friendly_error.dart';
import '../../l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../util/stream_save_location.dart';

import '../../models/log_entry.dart';
import '../../state/support/logs_state.dart';
import '../../theme/ara_colors.dart';
import '../../widgets/settings/top_over_list.dart';
import '../../widgets/support/daemon_restart_card.dart';
import '../../widgets/support/bug_report_card.dart';
import '../../widgets/support/client_log_card.dart';
import '../../widgets/adaptive_controls.dart';

/// §54 Support tab — a live tail of the daemon's §29.9 logs with a level +
/// substring filter and a "Download daemon log" action, the §54 bug-report
/// bundle, and (#1111) the client's own error log, which is reachable with
/// no rig connected.
class SupportTab extends ConsumerStatefulWidget {
  /// Test seam for the OS save-location dialog (no platform channel under
  /// widget tests). Returns the destination path, or null on cancel.
  /// Production leaves it null → [pickStreamSavePath] (directory picker +
  /// collision-safe file name, so the download can stream to the path).
  final Future<String?> Function(String dialogTitle, String suggestedName)?
      savePathPicker;

  const SupportTab({super.key, this.savePathPicker});

  @override
  ConsumerState<SupportTab> createState() => _SupportTabState();
}

class _SupportTabState extends ConsumerState<SupportTab> {
  // "All" maps to no min-level filter; the rest are Serilog level names the
  // daemon's LogService ranks.
  static const _levels = <String>['All', 'Debug', 'Information', 'Warning', 'Error'];
  static const _maxLines = 200;

  final _substringCtl = TextEditingController();
  String _minLevel = 'All';
  List<LogEntry>? _entries;
  bool _loading = false;
  // #1185 — paging back through older entries: in flight, and whether the last
  // page came back short (nothing older to fetch).
  bool _loadingMore = false;
  bool _exhausted = false;
  // The filters the current list was loaded with. The substring field only
  // applies on submit, so paging back must reuse these, never the field's
  // current text (review round 1).
  String? _appliedMinLevel;
  String _appliedSubstring = '';
  bool _downloading = false;
  String? _error;
  // Monotonic refresh id: only the latest call applies its result/error, so a
  // superseded tail (e.g. the old server's request aborted by a mid-flight
  // switch) can't flash a stale error or overwrite newer entries.
  int _refreshGen = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  @override
  void dispose() {
    _substringCtl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final api = ref.read(logsApiProvider);
    if (api == null) return;
    final gen = ++_refreshGen;
    // Don't clear _error here — keep the last outcome until this call resolves,
    // so a failed refresh leaves the prior entries (and only updates the banner).
    // A page-back in flight is superseded by this refresh: drop its spinner now
    // rather than when the stale call returns.
    setState(() {
      _loading = true;
      _loadingMore = false;
    });
    final minLevel = _minLevel == 'All' ? null : _minLevel;
    final substring = _substringCtl.text;
    try {
      final entries = await api.tail(
        maxLines: _maxLines,
        minLevel: minLevel,
        containsSubstring: substring,
      );
      if (!mounted || gen != _refreshGen) return;
      setState(() {
        _entries = entries;
        _appliedMinLevel = minLevel;
        _appliedSubstring = substring;
        _exhausted = entries.length < _maxLines;
        _error = null;
      });
    } catch (e) {
      if (!mounted || gen != _refreshGen) return;
      setState(() => _error = friendlyError(context.l10n, e, action: context.l10n.actionLoadLogs));
    } finally {
      if (mounted && gen == _refreshGen) setState(() => _loading = false);
    }
  }

  /// Fetch the page of entries older than the oldest one held and append it.
  /// The same filters apply; a short page marks the log exhausted.
  Future<void> _loadOlder() async {
    final api = ref.read(logsApiProvider);
    final held = _entries;
    if (api == null || held == null || held.isEmpty || _loadingMore) return;
    final gen = _refreshGen;
    // The cursor is the oldest entry with a real timestamp: LogEntry.fromJson
    // falls back to the epoch for an unparseable one, and a 1970 cursor would
    // end paging early with an empty page.
    final cursor = held
        .lastWhere((e) => e.timestamp.millisecondsSinceEpoch > 0, orElse: () => held.last)
        .timestamp;
    setState(() => _loadingMore = true);
    try {
      final older = await api.tail(
        maxLines: _maxLines,
        minLevel: _appliedMinLevel,
        containsSubstring: _appliedSubstring,
        before: cursor,
      );
      // A refresh that started meanwhile owns the list now; drop this page.
      if (!mounted || gen != _refreshGen) return;
      setState(() {
        _entries = [...held, ...older];
        _exhausted = older.length < _maxLines;
        _error = null;
      });
    } catch (e) {
      if (!mounted || gen != _refreshGen) return;
      setState(() => _error = friendlyError(context.l10n, e, action: context.l10n.actionLoadOlderLogs));
    } finally {
      // Only this call's own spinner: a refresh that superseded it already cleared the flag.
      if (mounted && gen == _refreshGen) setState(() => _loadingMore = false);
    }
  }

  Future<void> _download() async {
    final api = ref.read(logsApiProvider);
    if (api == null) return;
    setState(() => _downloading = true);
    try {
      // Path first, then STREAM the download to it — the log is written chunk
      // by chunk instead of being buffered whole in memory (§29.9 follow-up).
      final pick = widget.savePathPicker ?? pickStreamSavePath;
      final savePath =
          await pick('Choose where to save the log', 'openastroara-server.log');
      if (!mounted || savePath == null) return;
      final name = await api.downloadLogTo(savePath);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved $name')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(context.l10n, e, action: context.l10n.actionDownload))),
      );
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Re-tail when the active server connects or switches while the tab is open
    // (initState only covers the already-connected-on-open case). The callback
    // fires on change, never during this build, so the setState in _refresh is safe.
    ref.listen(logsApiProvider, (previous, next) {
      if (next != null) {
        // Server connected/switched: drop the prior server's entries so the
        // spinner shows instead of flashing another server's logs while loading.
        // (A same-server refresh keeps its entries — that path is non-destructive.)
        setState(() {
          _entries = null;
          _error = null;
        });
        _refresh();
      }
    });
    final hasServer = ref.watch(logsApiProvider) != null;
    // The client log lives on THIS machine, so it stays reachable offline —
    // a client-side crash is exactly when there may be no rig to talk to.
    final clientLog = ClientLogCard(savePathPicker: widget.savePathPicker);
    if (!hasServer) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          clientLog,
          const Divider(height: 1),
          const Expanded(
            child: Center(child: Text('Connect to your rig to see its logs.')),
          ),
        ],
      );
    }
    return TopOverList(
      top: [
        BugReportCard(savePathPicker: widget.savePathPicker),
        const Divider(height: 1),
        clientLog,
        const Divider(height: 1),
        const DaemonRestartCard(),
        const Divider(height: 1),
        _toolbar(context),
        const Divider(height: 1),
      ],
      list: _body(context),
    );
  }

  Widget _toolbar(BuildContext context) {
    final filter = TextField(
      controller: _substringCtl,
      decoration: const InputDecoration(
        isDense: true,
        prefixIcon: Icon(Icons.search, size: 18),
        hintText: 'Filter by text…',
        helperText: 'Press Enter to filter',
        border: OutlineInputBorder(),
      ),
      // Re-check _loading at call time (not just the build-time gate) so a
      // submit in the frame before _loading flips can't fire a redundant
      // tail. _refreshGen would absorb it anyway, but this avoids the work.
      onSubmitted: (_) {
        if (!_loading) _refresh();
      },
    );
    final level = DropdownButton<String>(
      value: _minLevel,
      items: [
        for (final l in _levels) DropdownMenuItem(value: l, child: Text(l)),
      ],
      onChanged: _loading
          ? null
          : (v) {
              if (v == null) return;
              setState(() => _minLevel = v);
              _refresh();
            },
    );
    final refresh = IconButton(
      icon: const Icon(Icons.refresh),
      tooltip: 'Refresh',
      onPressed: _loading ? null : _refresh,
    );
    final download = FilledButton.icon(
      onPressed: _downloading ? null : _download,
      icon: _downloading
          ? const SizedBox(
              width: 16,
              height: 16,
              child: AdaptiveProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.download, size: 18),
      label: const Text('Download log'),
    );
    return Padding(
      padding: const EdgeInsets.all(8),
      child: LayoutBuilder(
        builder: (context, box) =>
            box.maxWidth < MediaQuery.textScalerOf(context).scale(520)
            // Too narrow for one row: the filter takes a line of its own.
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [level, refresh, download],
                  ),
                  filter,
                ],
              )
            : Row(
                children: [
                  level,
                  const SizedBox(width: 8),
                  Expanded(child: filter),
                  const SizedBox(width: 8),
                  refresh,
                  const SizedBox(width: 4),
                  download,
                ],
              ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final entries = _entries;
    // Nothing loaded yet: a first-load error gets the full retry screen, else the
    // initial spinner.
    if (entries == null) {
      if (_error != null) {
        return Center(
          child: SingleChildScrollView(
            child: Column(
              children: [
                Text(_error!, textAlign: TextAlign.center),
                const SizedBox(height: 8),
                OutlinedButton(onPressed: _refresh, child: const Text('Retry')),
              ],
            ),
          ),
        );
      }
      return const Center(child: AdaptiveProgressIndicator());
    }
    // Entries already loaded: keep them visible. A failed refresh shows an inline
    // banner above the (last good) list rather than hiding the logs.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) _errorBanner(context),
        Expanded(
          child: entries.isEmpty
              ? const Center(child: Text('No log entries match the filter.'))
              // SelectionArea makes every Text below selectable — drag across rows
              // and copy (Cmd/Ctrl+C) so a user can paste a log excerpt straight
              // into a bug report instead of only the whole-file download.
              : SelectionArea(
                  child: ListView.builder(
                    // One extra row at the end: the "Load older" page control,
                    // shown until a page comes back short.
                    itemCount: entries.length + (_exhausted ? 0 : 1),
                    itemBuilder: (context, i) => i < entries.length
                        ? _LogRow(entry: entries[i])
                        : Padding(
                            padding: const EdgeInsets.all(12),
                            child: Center(
                              child: _loadingMore
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: AdaptiveProgressIndicator(strokeWidth: 2),
                                    )
                                  : OutlinedButton.icon(
                                      onPressed: _loading ? null : _loadOlder,
                                      icon: const Icon(Icons.history),
                                      label: const Text('Load older'),
                                    ),
                            ),
                          ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _errorBanner(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            Icon(Icons.error_outline,
                size: 18, color: theme.colorScheme.onErrorContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _error!,
                style: TextStyle(color: theme.colorScheme.onErrorContainer),
              ),
            ),
            TextButton(onPressed: _refresh, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}

class _LogRow extends StatelessWidget {
  const _LogRow({required this.entry});

  final LogEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = _levelColor(entry.level);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(
              _hms(entry.timestamp),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: AraColors.textDisabled),
            ),
          ),
          SizedBox(
            width: 80,
            child: Text(
              entry.level,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: color, fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(entry.message, style: theme.textTheme.bodySmall),
                if (entry.source.isNotEmpty)
                  Text(
                    entry.source,
                    style: theme.textTheme.bodySmall?.copyWith(
                        color: AraColors.textDisabled, fontSize: 11),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // The app's fixed dark palette (AraColors) — same semantic accents the §51
  // diagnostics panel uses, so log levels read consistently across the app.
  static Color _levelColor(String level) => switch (level) {
        'Error' || 'Fatal' => AraColors.accentError,
        'Warning' => AraColors.accentBusy,
        'Debug' || 'Verbose' => AraColors.textDisabled,
        _ => AraColors.textPrimary,
      };

  // Local wall-clock HH:mm:ss; the daemon stamps UTC.
  static String _hms(DateTime utc) {
    final t = utc.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }
}
