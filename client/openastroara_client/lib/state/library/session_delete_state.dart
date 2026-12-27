import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/library/live_library.dart';
import '../../services/library_api.dart';
import 'library_selection.dart';
import 'live_library_state.dart';
import 'mosaics_state.dart';

/// How a delete ended: the rig confirmed [deleted] files. [error] is why it
/// stopped before the last one, null when it did not; the rig may then have
/// deleted some of the next batch too.
typedef SessionDeleteResult = ({int deleted, Object? error});

/// "Delete all files" of a library session. Holds the ids of the sessions it
/// is working on; their header shows that in place of its menu.
///
/// Not autoDispose, and it holds the API client open: a long delete goes on
/// when the person leaves the Image Library.
class SessionDeleteNotifier extends Notifier<Set<String>> {
  /// Files per request. The rig answers once a request's files are gone, so
  /// one request for a whole night could time out.
  static const batchSize = 100;

  @override
  Set<String> build() => const <String>{};

  /// Every file of [sessionId]: what the person is asked to approve. The grid
  /// on the screen holds the first page only.
  Future<SessionFiles> files(String sessionId) => _working(sessionId, (api) => api.sessionFiles(sessionId));

  /// Deletes exactly [ids], the approved ones. A frame taken since stays.
  Future<SessionDeleteResult> delete(String sessionId, List<String> ids) async {
    var deleted = 0;
    Object? error;
    try {
      await _working(sessionId, (api) async {
        while (deleted < ids.length) {
          final batch = ids.skip(deleted).take(batchSize).toList(growable: false);
          await api.bulkDelete(batch);
          deleted += batch.length;
          if (ref.mounted) ref.read(librarySelectionProvider.notifier).removeAll(batch);
        }
      });
    } on Exception catch (e) {
      error = e;
    }
    // After a failure too: the files before it are gone.
    if (ref.mounted) refreshLibrary();
    return (deleted: deleted, error: error);
  }

  /// Reads again what the Image Library shows.
  void refreshLibrary() {
    ref.invalidate(sessionFramesProvider);
    ref.invalidate(liveLibrarySessionsProvider);
    ref.invalidate(mosaicProjectsProvider);
  }

  Future<T> _working<T>(String sessionId, Future<T> Function(LibraryClient api) work) async {
    final held = ref.container.listen(libraryApiProvider, (_, _) {});
    state = Set.unmodifiable({...state, sessionId});
    try {
      final api = held.read();
      if (api == null) throw const NoLibraryException();
      return await work(api);
    } finally {
      held.close();
      if (ref.mounted) state = Set.unmodifiable({...state}..remove(sessionId));
    }
  }
}

/// No rig is connected, so there is no library to delete from.
class NoLibraryException implements Exception {
  const NoLibraryException();
}

final sessionDeleteProvider = NotifierProvider<SessionDeleteNotifier, Set<String>>(SessionDeleteNotifier.new);
