import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/version_news.dart';

/// Keeps [VersionNews] in a small JSON file in the app-support directory: it is
/// this device's, not the rig's. Two windows of the app share the file, so the
/// only way to write is [change], which starts from what is on the disk now.
class VersionNewsStore {
  /// [supportDir] overrides the app-support directory lookup (tests).
  VersionNewsStore({Future<Directory> Function()? supportDir})
    : _supportDir = supportDir ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _supportDir;
  // Two changes at once would mix in the file.
  Future<void> _chain = Future<void>.value();

  /// What is on the disk; the defaults when there is none, or no disk.
  Future<VersionNews> load() async =>
      await change((news) => news) ?? const VersionNews();

  /// Reads the disk, applies [update] and writes the result, with no other
  /// window in between. Null when that did not work; writes nothing when
  /// [update] gives back what it got.
  Future<VersionNews?> change(VersionNews Function(VersionNews news) update) {
    final done = _chain.then((_) async {
      RandomAccessFile? file;
      try {
        final path = '${(await _supportDir()).path}/newer_version.json';
        file = await File(path).open(mode: FileMode.append);
        await file.lock(FileLock.blockingExclusive);
        final before = await _read(file);
        final after = update(before);
        if (identical(after, before)) return before;
        await file.truncate(0);
        await file.setPosition(0);
        await file.writeString(jsonEncode(after));
        await file.flush();
        return after;
        // ignore: avoid_catches_without_on_clauses
      } catch (_) {
        return null;
      } finally {
        await file?.close(); // and with it the lock
      }
    });
    _chain = done.then((_) {}, onError: (_) {});
    return done;
  }

  Future<VersionNews> _read(RandomAccessFile file) async {
    await file.setPosition(0);
    final bytes = await file.read(await file.length());
    try {
      final json = jsonDecode(utf8.decode(bytes));
      return VersionNews.fromJson(json as Map<String, dynamic>);
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      return const VersionNews(); // none yet, or not readable
    }
  }
}
