import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/library/live_library.dart';
import '../../models/pa_residual.dart';
import '../../models/server.dart';
import '../../models/ws_event_types.dart';
import '../../services/library_api.dart';
import '../saved_server_state.dart';
import '../ws/ws_providers.dart';

/// §40 live library state (12f.2) — the factory → api → notifier trio
/// mirroring `sequence_list_state.dart`. The demo data in `library_state.dart`
/// now only feeds the Stats dashboard (until §50 live-wiring).

/// Builds a [LibraryClient] for a server. Overridable in tests.
final libraryApiFactoryProvider = Provider<LibraryClient Function(AraServer)>(
  (ref) => LibraryApi.new,
);

/// [LibraryClient] bound to the active server, or null when none is saved.
final libraryApiProvider = Provider.autoDispose<LibraryClient?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ref.watch(libraryApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

/// The catalog's sessions, newest-first. Null data = no server bound; empty =
/// a server whose catalog has no sessions yet. autoDispose so reopening the
/// Image Library always refetches.
class LiveLibrarySessionsNotifier extends AsyncNotifier<List<LibrarySession>?> {
  // Last-issued-wins refresh guard (same shape as SequenceListNotifier).
  int _refreshGen = 0;
  String? _nextCursor;
  bool _hasMore = false;
  bool _loadingMore = false;
  // Set when the last loadMore() attempt threw, so the Load-more affordance can
  // show a retry/error state instead of silently doing nothing. Cleared at the
  // start of the next attempt.
  bool _loadMoreFailed = false;

  // §60.9 live refresh: frame.complete events (a capture run filling the
  // catalog) refresh the list after 2 s of quiet — debounced so a fast bias
  // run doesn't refetch per frame. Strips invalidate too (new frames belong
  // in an open card's strip). frame.analyzed rides the same debounce: the
  // §59.5 post-capture star analysis lands HFR/star-count seconds after the
  // row, and the strip's HFR badge should follow without polling.
  Timer? _wsDebounce;

  void _bindFrameCompleteRefresh() {
    ref.listen(wsEventsProvider, (prev, next) {
      final event = next.asData?.value;
      if (event == null ||
          (event.type != WsEventTypes.frameComplete &&
              event.type != WsEventTypes.frameAnalyzed)) {
        return;
      }
      _wsDebounce?.cancel();
      _wsDebounce = Timer(const Duration(seconds: 2), () {
        ref.invalidate(sessionFramesProvider);
        refresh();
      });
    });
    ref.onDispose(() => _wsDebounce?.cancel());
  }

  /// Whether a further page exists for the Load-more affordance.
  bool get hasMore => _hasMore;

  /// True when the most recent [loadMore] failed; the UI surfaces a retry.
  bool get loadMoreFailed => _loadMoreFailed;

  @override
  Future<List<LibrarySession>?> build() async {
    final gen = ++_refreshGen;
    _bindFrameCompleteRefresh();
    final api = ref.watch(libraryApiProvider);
    if (api == null) return null;
    final page = await api.listSessions();
    // Guard the cursor-state writes like refresh()/loadMore() (r6): Riverpod
    // discards a superseded build()'s STATE, but these field writes would
    // still land — a slow old-server response must not leave its cursor
    // chain under the new server's list.
    if (gen == _refreshGen) {
      _nextCursor = page.nextCursor;
      // A has_more without a cursor would render a dead button — treat as end.
      _hasMore = page.hasMore && page.nextCursor != null;
    }
    return page.items;
  }

  Future<void> refresh() async {
    final gen = ++_refreshGen;
    final api = ref.read(libraryApiProvider);
    if (api == null) return;
    final next = await AsyncValue.guard(() async {
      final page = await api.listSessions();
      if (gen == _refreshGen) {
        _nextCursor = page.nextCursor;
        // A has_more without a cursor would render a dead button — treat as end.
        _hasMore = page.hasMore && page.nextCursor != null;
      }
      return page.items;
    });
    // Guard the stale-write drop with ref.mounted too: an autoDispose teardown
    // during the await makes writing `state` throw StateError.
    if (ref.mounted && gen == _refreshGen) state = next;
  }

  /// Append the next page. No-op when everything is already loaded or a
  /// refresh superseded this call (generation guard).
  Future<void> loadMore() async {
    final cursor = _nextCursor;
    // The in-flight guard makes repeated taps a no-op (r1): two concurrent
    // calls would share the same cursor, double-append the page, and let the
    // slower response clobber the newer cursor.
    if (!_hasMore || cursor == null || _loadingMore) return;
    _loadingMore = true;
    // Clear any prior failure: this fresh attempt owns the retry state.
    _loadMoreFailed = false;
    // Mint a generation (r5): borrowing the ambient one let an append issued
    // DURING an in-flight refresh share its generation — the slower append
    // would then clobber the fresh refresh with a stale list + cursor chain.
    // Minting makes every writer last-issued-wins: the older refresh's write
    // is rejected, and `current` can no longer be replaced under our await.
    final gen = ++_refreshGen;
    final api = ref.read(libraryApiProvider);
    final current = state.value;
    if (api == null || current == null) {
      _loadingMore = false;
      return;
    }
    try {
      final page = await api.listSessions(cursor: cursor);
      // Also drop the write if disposed mid-await (autoDispose teardown).
      if (!ref.mounted || gen != _refreshGen) {
        return; // refresh/switch won the race
      }
      _nextCursor = page.nextCursor;
      // A has_more without a cursor would render a dead button — treat as end.
      _hasMore = page.hasMore && page.nextCursor != null;
      state = AsyncData([...current, ...page.items]);
    } catch (_) {
      // Catch-all like refresh()'s AsyncValue.guard (r4): even a TypeError
      // from a malformed page must leave the loaded pages intact rather than
      // escaping as an unhandled rejection. Record the failure (only for the
      // still-current, still-mounted attempt) so the UI can offer a retry.
      if (ref.mounted && gen == _refreshGen) _loadMoreFailed = true;
    } finally {
      _loadingMore = false;
    }
  }
}

final liveLibrarySessionsProvider =
    AsyncNotifierProvider.autoDispose<
      LiveLibrarySessionsNotifier,
      List<LibrarySession>?
    >(LiveLibrarySessionsNotifier.new);

/// Per-session frame strip, loaded lazily as each card builds. Family-keyed by
/// session id; autoDispose so strips are released with the screen.
final sessionFramesProvider = FutureProvider.autoDispose
    .family<List<LibraryFrameItem>, String>((ref, sessionId) async {
      final api = ref.watch(libraryApiProvider);
      if (api == null) return const [];
      return api.sessionFrames(sessionId);
    });

/// #1311 — the polar alignment residuals measured from guiding during one
/// session, newest first (the session header's PA badge).
final sessionPaResidualsProvider = FutureProvider.autoDispose
    .family<List<PaResidual>, String>((ref, sessionId) async {
      final api = ref.watch(libraryApiProvider);
      if (api == null) return const [];
      return api.sessionPaResiduals(sessionId);
    });

/// §40 header-bar filters (12f.3): narrow the library by filter name, minimum
/// rating, and a target-name search. Sessions hide when the search misses
/// their target; frame strips hide frames failing the filter/rating criteria.
class LibraryFilter {
  final String? filterName; // null = all filters
  final int minRating; // 0 = any
  final String query; // target-name substring, case-insensitive

  const LibraryFilter({this.filterName, this.minRating = 0, this.query = ''});

  bool get isActive => filterName != null || minRating > 0 || query.isNotEmpty;

  LibraryFilter copyWith({
    String? Function()? filterName,
    int? minRating,
    String? query,
  }) => LibraryFilter(
    filterName: filterName != null ? filterName() : this.filterName,
    minRating: minRating ?? this.minRating,
    query: query ?? this.query,
  );

  bool matchesSession(LibrarySession s) =>
      query.isEmpty || s.targetName.toLowerCase().contains(query.toLowerCase());

  bool matchesFrame(LibraryFrameItem f) =>
      (filterName == null || f.filterName == filterName) &&
      f.rating >= minRating;
}

class LibraryFilterNotifier extends Notifier<LibraryFilter> {
  @override
  LibraryFilter build() => const LibraryFilter();

  void setFilterName(String? name) =>
      state = state.copyWith(filterName: () => name);
  void setMinRating(int rating) => state = state.copyWith(minRating: rating);
  void setQuery(String query) => state = state.copyWith(query: query);
  void clear() => state = const LibraryFilter();
}

final libraryFilterProvider =
    NotifierProvider<LibraryFilterNotifier, LibraryFilter>(
      LibraryFilterNotifier.new,
    );

/// Viewer stretch memory — the palette the user last rendered with, so
/// opening the next frame picks up where they left off instead of resetting
/// to the default. Session-scoped by design (not persisted): stretch taste
/// tracks tonight's data, not forever.
class ViewerStretchMemory {
  final String palette;
  const ViewerStretchMemory({required this.palette});
}

class ViewerStretchMemoryNotifier extends Notifier<ViewerStretchMemory?> {
  @override
  ViewerStretchMemory? build() => null;

  void remember(String palette) =>
      state = ViewerStretchMemory(palette: palette);
}

final viewerStretchMemoryProvider =
    NotifierProvider<ViewerStretchMemoryNotifier, ViewerStretchMemory?>(
      ViewerStretchMemoryNotifier.new,
    );
