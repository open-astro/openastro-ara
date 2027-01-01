import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../ws/ws_providers.dart' show serverLinkUpProvider;

/// Why a reading is old.
enum OldReading {
  /// The app has no link to the rig.
  linkDown,

  /// The rig is there, and the device's own reads fail: the first one, or more
  /// in a row than a device notifier lets pass (`MissedReads.limit`).
  readFailed,

  /// The app went to another rig, or this rig got another address, and its
  /// first read is not in: what is there came before that.
  unread,
}

extension ReadFailure<T> on AsyncValue<T> {
  /// Why the last read failed. Null while another rig is read for the first
  /// time: Riverpod still holds the error of the rig before then.
  Object? get failure => !isLoading || retrying ? error : null;
}

/// What a window or a status line may show of a device (#2502): here its reading
/// becomes old. The equipment chips, the connection card and Standard's Switches
/// page take the same two facts themselves, the link and the failed read, as they
/// also show a first read and the error's own words. A device provider keeps its
/// last status past a failed read and past a change of rig, so a window or a
/// status line that took it from there showed a state that no rig backs.
@immutable
class LiveReading<T extends Object> {
  LiveReading(AsyncValue<T?> read, {required bool linkUp})
    : last = read.value,
      old = !linkUp
          ? OldReading.linkDown
          : read.failure != null
          ? OldReading.readFailed
          // Only a new rig or address (and the guider's own connect and
          // disconnect) loads over a value: a refresh keeps it as data.
          : read is AsyncLoading && (read.value != null || read.hasError)
          ? OldReading.unread
          : null,
      reading = linkUp && read is AsyncLoading && read.failure == null;

  /// What the device said last, however long ago: to keep a Stop on the screen
  /// and for a name. Never a state, a colour or a blink.
  final T? last;

  /// Null while [last] is what the device says now.
  final OldReading? old;

  /// The first read of this rig is not in. A rig without the device answers
  /// that read too, with null.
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
  ) => LiveReading(watch(device), linkUp: watch(serverLinkUpProvider));
}

extension WatchReadingInState on Ref {
  /// [device] as a provider that a screen shows may give it on.
  LiveReading<T> watchReading<T extends Object>(
    ProviderListenable<AsyncValue<T?>> device,
  ) => LiveReading(watch(device), linkUp: watch(serverLinkUpProvider));
}
