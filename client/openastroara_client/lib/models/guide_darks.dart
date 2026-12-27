/// Guide darks (`GET /api/v1/equipment/guider/guide-darks`): the darks Ara
/// built for the guide camera per binning, whether any are missing, and the
/// build's progress. Ara guides only with binnings and exposures that have
/// matching darks.
class GuideDarks {
  /// idle | waiting_cap | closing_cover | checking | building |
  /// opening_cover | done | failed | stopped.
  final String state;

  /// `device`: Ara closes and opens the cover itself. `ask`: the person caps
  /// the guide scope.
  final String cover;

  /// The binnings a build covers (1, and 2 when Ara may bin 2×2).
  final List<int> binnings;
  final int exposureMinMs;
  final int exposureMaxMs;

  /// The build's time, from its exposures.
  final int estimateSec;

  /// The darks Ara may guide with are not all there.
  final bool missing;

  /// Why: none | camera | gain | temperature | binning | exposure | old |
  /// pending | unrecorded (the guider has darks Ara did not build).
  final String? missingReason;
  final List<GuideDarkSet> sets;

  /// The binning being built, and how many.
  final int step;
  final int steps;
  final DateTime? startedAt;

  /// Why a build failed, or what to know about one that is done, in plain
  /// (English) words.
  final String? message;

  /// The same as a stable word, for the app's own language.
  final String? messageReason;

  /// What a build may cover; null on a server that does not take a choice.
  final GuideDarksChoices? choices;

  /// The frame being taken, once the guider says it.
  final GuideDarksProgress? progress;

  /// A stop is under way: `soon`, or `after_frame_set` on a guider that ends
  /// its current exposure's frames first.
  final String? stopping;

  /// The darks the guider has loaded, as it says.
  final GuideDarksLoaded? loaded;

  const GuideDarks({
    this.state = 'idle',
    this.cover = 'ask',
    this.binnings = const [1],
    this.exposureMinMs = 500,
    this.exposureMaxMs = 4000,
    this.estimateSec = 0,
    this.missing = false,
    this.missingReason,
    this.sets = const [],
    this.step = 0,
    this.steps = 0,
    this.startedAt,
    this.message,
    this.messageReason,
    this.choices,
    this.progress,
    this.stopping,
    this.loaded,
  });

  static const empty = GuideDarks();

  bool get waitingForCap => state == 'waiting_cap';

  bool get isRunning =>
      state == 'closing_cover' ||
      state == 'checking' ||
      state == 'building' ||
      state == 'opening_cover';

  /// The exposures (ms) of this build, rising; empty when the server does not
  /// say which the guider offers.
  List<int> get exposures => [
    for (final ms in choices?.exposuresMs ?? const <int>[])
      if (ms >= exposureMinMs && ms <= exposureMaxMs) ms,
  ];

  /// How far a build is, from the frame it takes: its share done (0..1) and
  /// the seconds of frames left. Null while the server does not say.
  ({double fraction, int leftSec})? get work {
    final p = progress;
    final one = exposures;
    if (p == null || one.isEmpty || p.frameCount < 1) return null;
    final all = [for (final _ in binnings) ...one];
    final at = p.exposureIndex - 1;
    if (at < 0 || at >= all.length) return null;
    int ms(Iterable<int> list) => list.fold(0, (sum, e) => sum + e);
    final total = ms(all) * p.frameCount;
    final done =
        ms(all.take(at)) * p.frameCount +
        all[at] * (p.frame - 1).clamp(0, p.frameCount);
    final binningsLeft = binnings.length - 1 - at ~/ one.length;
    return (
      fraction: done / total,
      leftSec:
          ((total - done) / 1000).ceil() +
          binningsLeft * (choices?.perBinningSec ?? 0),
    );
  }

  /// The newest build, or null when none.
  DateTime? get builtAt => sets.isEmpty
      ? null
      : sets.map((s) => s.builtAt).reduce((a, b) => a.isAfter(b) ? a : b);

  factory GuideDarks.fromJson(Map<String, dynamic> json) {
    int n(String k, int fallback) =>
        json[k] is num ? (json[k] as num).toInt() : fallback;
    String? str(String k) => json[k] is String && (json[k] as String).isNotEmpty
        ? json[k] as String
        : null;
    final record = json['record'] is Map<String, dynamic>
        ? json['record'] as Map<String, dynamic>
        : null;
    final sets = record?['sets'] is List
        ? [
            for (final s in record!['sets'] as List)
              if (s is Map<String, dynamic>) GuideDarkSet.fromJson(s),
          ]
        : const <GuideDarkSet>[];
    return GuideDarks(
      state: str('state') ?? 'idle',
      cover: str('cover') ?? 'ask',
      binnings: json['binnings'] is List
          ? [
              for (final b in json['binnings'] as List)
                if (b is num) b.toInt(),
            ]
          : const [1],
      exposureMinMs: n('exposure_min_ms', 500),
      exposureMaxMs: n('exposure_max_ms', 4000),
      estimateSec: n('estimate_sec', 0),
      missing: json['missing'] == true,
      missingReason: str('missing_reason'),
      sets: sets,
      step: n('step', 0),
      steps: n('steps', 0),
      startedAt: DateTime.tryParse(str('started_at_utc') ?? '')?.toLocal(),
      message: str('message'),
      messageReason: str('message_reason'),
      choices: GuideDarksChoices.fromJson(json['choices']),
      progress: GuideDarksProgress.fromJson(json['progress']),
      stopping: str('stopping'),
      loaded: GuideDarksLoaded.fromJson(json['loaded']),
    );
  }
}

/// Darks for one binning over a range of guide exposures (ms).
class GuideDarkSet {
  final int binning;
  final int minExposureMs;
  final int maxExposureMs;
  final DateTime builtAt;
  const GuideDarkSet(
    this.binning,
    this.minExposureMs,
    this.maxExposureMs,
    this.builtAt,
  );

  factory GuideDarkSet.fromJson(Map<String, dynamic> json) => GuideDarkSet(
    json['binning'] is num ? (json['binning'] as num).toInt() : 1,
    json['min_exposure_ms'] is num
        ? (json['min_exposure_ms'] as num).toInt()
        : 0,
    json['max_exposure_ms'] is num
        ? (json['max_exposure_ms'] as num).toInt()
        : 0,
    DateTime.tryParse('${json['built_at_utc']}')?.toLocal() ??
        DateTime.fromMillisecondsSinceEpoch(0),
  );
}

int _int(Object? v, [int fallback = 0]) => v is num ? v.toInt() : fallback;

List<int> _ints(Object? v) => v is List
    ? [
        for (final n in v)
          if (n is num) n.toInt(),
      ]
    : const [];

/// What a build may cover.
class GuideDarksChoices {
  /// The exposures the guider offers (ms), rising.
  final List<int> exposuresMs;
  final List<int> binnings;

  /// Darks of one binning exist at a time: a build covers one, and the guider
  /// then guides with it.
  final bool oneBinning;

  /// For the time a choice takes: frames per exposure, and the seconds each
  /// binning and the light check add.
  final int framesPerExposure;
  final int perBinningSec;
  final int lightCheckSec;

  const GuideDarksChoices({
    required this.exposuresMs,
    required this.binnings,
    this.oneBinning = false,
    this.framesPerExposure = 5,
    this.perBinningSec = 20,
    this.lightCheckSec = 5,
  });

  static GuideDarksChoices? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final exposures = _ints(json['exposures_ms'])..sort();
    final binnings = _ints(json['binnings'])..sort();
    if (exposures.isEmpty || binnings.isEmpty) return null;
    return GuideDarksChoices(
      exposuresMs: exposures,
      binnings: binnings,
      oneBinning: json['one_binning'] == true,
      framesPerExposure: _int(json['frames_per_exposure'], 5),
      perBinningSec: _int(json['per_binning_sec'], 20),
      lightCheckSec: _int(json['light_check_sec'], 5),
    );
  }

  /// The time of a build (s), as the server counts it.
  int seconds(GuideDarksChoice c) {
    final ms = exposuresMs
        .where((e) => e >= c.minMs && e <= c.maxMs)
        .fold(0, (sum, e) => sum + e * framesPerExposure);
    return (c.binnings.length * (ms / 1000 + perBinningSec)).ceil() +
        lightCheckSec;
  }
}

/// What the person asks a build to cover.
class GuideDarksChoice {
  final int minMs;
  final int maxMs;
  final List<int> binnings;
  const GuideDarksChoice(this.minMs, this.maxMs, this.binnings);

  Map<String, dynamic> toJson() => {
    'min_exposure_ms': minMs,
    'max_exposure_ms': maxMs,
    'binnings': binnings,
  };
}

/// The frame a build takes now; the exposure counts over all its binnings.
class GuideDarksProgress {
  final int binning;
  final int exposureMs;
  final int exposureIndex;
  final int exposureCount;
  final int frame;
  final int frameCount;
  const GuideDarksProgress({
    required this.binning,
    required this.exposureMs,
    required this.exposureIndex,
    required this.exposureCount,
    required this.frame,
    required this.frameCount,
  });

  static GuideDarksProgress? fromJson(Object? json) =>
      json is! Map<String, dynamic>
      ? null
      : GuideDarksProgress(
          binning: _int(json['binning'], 1),
          exposureMs: _int(json['exposure_ms']),
          exposureIndex: _int(json['exposure_index']),
          exposureCount: _int(json['exposure_count']),
          frame: _int(json['frame']),
          frameCount: _int(json['frame_count']),
        );
}

/// The darks the guider has loaded: how many, and over which exposures.
class GuideDarksLoaded {
  final int count;
  final int minExposureMs;
  final int maxExposureMs;
  const GuideDarksLoaded(this.count, this.minExposureMs, this.maxExposureMs);

  static GuideDarksLoaded? fromJson(Object? json) =>
      json is! Map<String, dynamic>
      ? null
      : GuideDarksLoaded(
          _int(json['count']),
          _int(json['min_exposure_ms']),
          _int(json['max_exposure_ms']),
        );
}
