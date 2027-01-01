import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../ws/ws_providers.dart' show serverLinkUpProvider;
import 'awaited_answers.dart';

/// Why a reading is old.
enum OldReading {
  /// The app has no link to the rig.
  linkDown,

  /// The rig is there, and the device's own reads fail: the first one, or more
  /// in a row than a device notifier lets pass (`MissedReads.limit`).
  readFailed,

  /// The app went to another rig, this rig got another address, or the app slept
  /// or got its link back, and the first read since then is not in: what is
  /// there came before that.
  unread,
}

/// The one rule for why a reading is old, the strongest reason first; null while
/// it is not. [waiting]: its first read since the app came back, or went to this
/// rig, is not in.
OldReading? oldReading({
  required bool linkUp,
  required bool readFailed,
  required bool waiting,
}) => !linkUp
    ? OldReading.linkDown
    : readFailed
    ? OldReading.readFailed
    : waiting
    ? OldReading.unread
    : null;

extension ReadFailure<T> on AsyncValue<T> {
  /// Why the last read failed. Null while another rig is read for the first
  /// time: Riverpod still holds the error of the rig before then.
  Object? get failure => !isLoading || retrying ? error : null;
}

/// What a window or a status line may show of a device (#2502): here its reading
/// becomes old. The equipment chips, the connection card and Standard's Switches
/// page take the same three facts themselves, the link, the failed read and the
/// awaited answer, as they also show a first read and the error's own words. A
/// device provider keeps its last status past a failed read and past a change of
/// rig, so a window or a status line that took it from there showed a state that
/// no rig backs.
@immutable
class LiveReading<T extends Object> {
  /// [awaited]: the app came back and the device has not answered since. Only a
  /// new rig or address (and the guider's own connect and disconnect) loads over
  /// a value: a refresh keeps it as data.
  LiveReading(AsyncValue<T?> read, {required bool linkUp, bool awaited = false})
    : last = read.value,
      old = oldReading(
        linkUp: linkUp,
        readFailed: read.failure != null,
        waiting:
            (awaited || read is AsyncLoading) &&
            (read.value != null || read.hasError),
      ),
      reading =
          linkUp &&
          (awaited || read is AsyncLoading) &&
          read.failure == null;

  /// What the device said last, however long ago: to keep a Stop on the screen
  /// and for a name. Never a state, a colour or a blink.
  final T? last;

  /// Null while [last] is what the device says now.
  final OldReading? old;

  /// The first read of this rig, or since the app came back, is not in. A rig
  /// without the device answers that read too, with null.
  final bool reading;

  /// What the device says now; null when that is not known.
  T? get current => old == null ? last : null;

  /// [last] is there and old: Monitor shows it as "Last known".
  bool get lastKnown => last != null && old != null;

  /// The device does not answer, be it from the first read on.
  bool get silent => old == OldReading.readFailed;
}

extension WatchReading on WidgetRef {
  /// [device] as a screen may show it.
  LiveReading<T> watchReading<T extends Object>(
    ProviderListenable<AsyncValue<T?>> device,
  ) => LiveReading(
    watch(device),
    linkUp: watch(serverLinkUpProvider),
    awaited: watch(awaitedAnswersProvider.select((a) => a.containsKey(device))),
  );
}

extension WatchReadingInState on Ref {
  /// [device] as a provider that a screen shows may give it on.
  LiveReading<T> watchReading<T extends Object>(
    ProviderListenable<AsyncValue<T?>> device,
  ) => LiveReading(
    watch(device),
    linkUp: watch(serverLinkUpProvider),
    awaited: watch(awaitedAnswersProvider.select((a) => a.containsKey(device))),
  );
}
