import 'package:flutter/foundation.dart';

import '../version/ara_version.dart';

/// What this device knows of newer versions of the app, as it is kept on disk
/// (#2399).
@immutable
class VersionNews {
  const VersionNews({
    this.on = true,
    this.askedAt,
    this.heard = const {},
    this.closed = const {},
  });

  /// Throws on what is no such file.
  factory VersionNews.fromJson(Map<String, dynamic> json) {
    Set<AraVersion> versions(String key) => {
      for (final v in json[key] as List? ?? const [])
        ?AraVersion.tryParse(v as String),
    };
    return VersionNews(
      on: json['on'] as bool? ?? true,
      askedAt: DateTime.tryParse(json['asked_at'] as String? ?? ''),
      heard: versions('heard'),
      closed: versions('closed'),
    );
  }

  Map<String, Object?> toJson() => {
    'on': on,
    'asked_at': askedAt?.toUtc().toIso8601String(),
    'heard': [for (final v in heard) v.display],
    'closed': [for (final v in closed) v.display],
  };

  /// The switch in Settings.
  final bool on;

  /// When the app last asked, whether or not an answer came.
  final DateTime? askedAt;

  /// The versions in the last answer that named one.
  final Set<AraVersion> heard;

  /// The versions whose message the person closed.
  final Set<AraVersion> closed;

  VersionNews copyWith({
    bool? on,
    DateTime? askedAt,
    Set<AraVersion>? heard,
    Set<AraVersion>? closed,
  }) => VersionNews(
    on: on ?? this.on,
    askedAt: askedAt ?? this.askedAt,
    heard: heard ?? this.heard,
    closed: closed ?? this.closed,
  );

  /// The newest version in the last answer for a person who uses [app], or null.
  /// A beta hears of newer betas and releases, a release only of releases.
  AraVersion? newestFor(AraVersion app) => _newest(heard, app);

  /// [newestFor] without what the person closed; null when switched off.
  AraVersion? untoldFor(AraVersion app) =>
      on ? _newest(heard.difference(closed), app) : null;

  static AraVersion? _newest(Set<AraVersion> versions, AraVersion app) {
    AraVersion? newest;
    for (final v in versions) {
      if (v.beta != null && app.beta == null) continue;
      if (v.newerThan(newest ?? app)) newest = v;
    }
    return newest;
  }
}
