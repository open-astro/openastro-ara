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
  final List<GuideDarkSet> sets;

  /// The binning being built, and how many.
  final int step;
  final int steps;
  final DateTime? startedAt;

  /// Why a build failed, in plain words.
  final String? message;

  const GuideDarks({
    this.state = 'idle',
    this.cover = 'ask',
    this.binnings = const [1],
    this.exposureMinMs = 500,
    this.exposureMaxMs = 4000,
    this.estimateSec = 0,
    this.missing = false,
    this.sets = const [],
    this.step = 0,
    this.steps = 0,
    this.startedAt,
    this.message,
  });

  static const empty = GuideDarks();

  bool get waitingForCap => state == 'waiting_cap';

  bool get isRunning =>
      state == 'closing_cover' ||
      state == 'checking' ||
      state == 'building' ||
      state == 'opening_cover';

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
      sets: sets,
      step: n('step', 0),
      steps: n('steps', 0),
      startedAt: DateTime.tryParse(str('started_at_utc') ?? '')?.toLocal(),
      message: str('message'),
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
