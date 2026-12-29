import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_version.dart';
import '../models/version_news.dart';
import '../services/newest_version_api.dart';
import '../services/version_news_store.dart';
import '../util/once_a_day.dart';
import '../version/ara_version.dart';
import 'sequencer/sequence_list_state.dart' show planOnRigProvider;
import 'sky_atlas/tonight_sky_state.dart' show clockProvider;

/// Whether a newer version of the app is out (#2399). This module asks, once a
/// day at most, and decides what is told and when; `newer_version.dart` and
/// `simple_newer_version.dart` say it in the two looks.

/// [kNewestVersionAddress]; null: nobody is asked.
final newestVersionAddressProvider = Provider<Uri?>(
  (_) => switch (kNewestVersionAddress) {
    final address? => Uri.parse(address),
    null => null,
  },
);

final askNewestVersionsProvider =
    Provider<Future<Set<AraVersion>> Function(Uri address)>(
      (_) => askNewestVersions,
    );

final versionNewsStoreProvider = Provider<VersionNewsStore>(
  (_) => VersionNewsStore(),
);

/// This app's version, or null for one that no release has: a test build says
/// nothing about which of two builds is older.
final _releaseProvider = Provider<AraVersion?>((ref) {
  final app = AraVersion.tryParse(ref.watch(appVersionProvider));
  return app == null || app.isTestBuild ? null : app;
});

/// What this device knows of newer versions; null until it is read.
class VersionNewsNotifier extends Notifier<VersionNews?> {
  Timer? _next;

  @override
  VersionNews? build() {
    ref.onDispose(() => _next?.cancel());
    unawaited(_load());
    return null;
  }

  Future<void> _load() async {
    final news = await ref.read(versionNewsStoreProvider).load();
    if (!ref.mounted) return;
    state = news;
    await _ask();
  }

  void _askAfter(Duration wait) {
    _next?.cancel();
    _next = Timer(wait, () => unawaited(_ask()));
  }

  Future<void> _ask() async {
    final address = ref.read(newestVersionAddressProvider);
    if (address == null || ref.read(_releaseProvider) == null) return;
    final now = ref.read(clockProvider)();
    // Decided on what the disk says: another window may have asked, or turned
    // it off. Written down first, so a question that gets no answer counts too.
    // What can not be written down is not asked: every start would ask again.
    var asks = false;
    final kept = await ref.read(versionNewsStoreProvider).change((news) {
      asks = news.on && untilNextDay(news.askedAt, now) == Duration.zero;
      return asks ? news.copyWith(askedAt: now) : news;
    });
    if (kept == null || !ref.mounted) return;
    state = kept;
    if (!kept.on) return;
    _askAfter(asks ? const Duration(days: 1) : untilNextDay(kept.askedAt, now));
    if (!asks) return;
    final heard = await ref.read(askNewestVersionsProvider)(address);
    // Without an answer the last one still holds.
    if (!ref.mounted || heard.isEmpty) return;
    await _change((news) => news.copyWith(heard: heard));
  }

  /// Shows [update] at once, then what the disk has with it.
  Future<void> _change(VersionNews Function(VersionNews news) update) async {
    state = update(state!);
    final kept = await ref.read(versionNewsStoreProvider).change(update);
    if (kept != null && ref.mounted) state = kept;
  }

  Future<void> setOn(bool on) async {
    await _change((news) => news.copyWith(on: on));
    if (on && ref.mounted) await _ask();
  }

  /// The person closed the message about [version]: it is not told again.
  Future<void> close(AraVersion version) =>
      _change((news) => news.copyWith(closed: {...news.closed, version}));
}

final versionNewsProvider = NotifierProvider<VersionNewsNotifier, VersionNews?>(
  VersionNewsNotifier.new,
);

AraVersion? _newest(
  Ref ref,
  AraVersion? Function(VersionNews news, AraVersion app) of,
) {
  final app = ref.watch(_releaseProvider);
  if (app == null || ref.watch(newestVersionAddressProvider) == null) {
    return null;
  }
  final news = ref.watch(versionNewsProvider);
  return news == null ? null : of(news, app);
}

/// The newest version this device knows of that is newer than the app, told or
/// not: what the page Software & updates shows.
final knownNewerVersionProvider = Provider.autoDispose<AraVersion?>(
  (ref) => _newest(ref, (news, app) => news.newestFor(app)),
);

/// The newer version to tell the person now. Null while a plan is on the rig. A
/// rig that has not said, or can not be reached, counts as one with a plan.
final newerVersionProvider = Provider.autoDispose<AraVersion?>((ref) {
  final newest = _newest(ref, (news, app) => news.untoldFor(app));
  if (newest == null) return null;
  return ref.watch(planOnRigProvider) == false ? newest : null;
});
