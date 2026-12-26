import 'package:openastroara/services/guider_logs_api.dart';

/// Text of guide logs as the guider writes them (made-up values), for the
/// Guide Stats tests.
const guideLogHead =
    'PHD2 version 2.6.13 [OpenAstro Guider], Log version 2.5. '
    'Log enabled at 2026-10-03 20:58:00\n\n';

const _columns =
    'Frame,Time,mount,dx,dy,RARawDistance,DECRawDistance,RAGuideDistance,'
    'DECGuideDistance,RADuration,RADirection,DECDuration,DECDirection,XStep,'
    'YStep,StarMass,SNR,ErrorCode\n';

String _two(int v) => v.toString().padLeft(2, '0');
String _time(DateTime t) =>
    '${t.year}-${_two(t.month)}-${_two(t.day)} '
    '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';

/// A session from [began], a frame every 30 s for [minutes]: RA is [ra] px to
/// each side in turn, Dec [dec] px. From half way a dither, two frames that
/// settle, and one with the star lost. Without [ended] it runs still.
String guideLogSession(
  DateTime began, {
  int minutes = 20,
  double ra = 0.2,
  double dec = 0.1,
  double? scale = 2,
  bool ended = true,
}) {
  final out = StringBuffer()
    ..writeln('Guiding Begins at ${_time(began)}')
    ..writeln(
      scale == null
          ? 'Pixel scale = unspecified, Binning = 1, '
                'Focal length = unspecified'
          : 'Pixel scale = ${scale.toStringAsFixed(2)} arc-sec/px, '
                'Binning = 1, Focal length = 120 mm',
    )
    ..write(_columns);
  final n = minutes * 2;
  for (var i = 1; i <= n; i++) {
    final t = i * 30 - 0.5;
    if (i == n ~/ 2) {
      out
        ..writeln('INFO: DITHER by 3.402, -1.056, new lock pos = 1182.6, 267.3')
        ..writeln('INFO: SETTLING STATE CHANGE, Settling started');
    }
    if (i == n ~/ 2 + 3) {
      out.writeln('INFO: SETTLING STATE CHANGE, Settling complete');
    }
    if (i == n ~/ 2 + 6) {
      out.writeln('$i,$t,"Mount",,,,,,,0,,0,,,,0,0.00,2');
      continue;
    }
    final settling = i >= n ~/ 2 && i < n ~/ 2 + 3;
    final r = settling ? 3.0 : (i.isEven ? ra : -ra);
    final d = settling ? -2.0 : (i % 4 < 2 ? dec : -dec);
    out.writeln('$i,$t,"Mount",0.1,0.1,$r,$d,0.0,0.0,100,W,50,N,,,2000,40.0,0');
  }
  if (ended) {
    out.writeln(
      'Guiding Ends at ${_time(began.add(Duration(minutes: minutes)))}',
    );
  }
  return '$out\n';
}

/// What the guider writes last, when it stops: with no session to end, hours
/// after one.
String guideLogClosed(DateTime at) => 'Log closed at ${_time(at)}\n';

/// A log's name as the guider makes it.
String guideLogName(DateTime started) =>
    'PHD2_GuideLog_${started.year}-${_two(started.month)}-${_two(started.day)}'
    '_${_two(started.hour)}${_two(started.minute)}${_two(started.second)}.txt';

/// The guider's logs on a rig, by name, the newest first. [asked] keeps every
/// log that was sent.
class FakeGuiderLogs implements GuiderLogsClient {
  FakeGuiderLogs(this.logs);

  Map<String, String> logs;

  /// When the guider last wrote to a log; its start for one not in here.
  final written = <String, DateTime>{};
  final asked = <String>[];
  int lists = 0;

  /// Fails every call with this.
  Object? fails;

  /// Fails the reading of a log with this; the list still comes.
  Object? failsToRead;

  @override
  Future<List<GuiderLogFile>> list() async {
    lists++;
    if (fails case final e?) throw e;
    return [
      for (final e in logs.entries)
        GuiderLogFile(
          name: e.key,
          sizeBytes: e.value.length,
          modifiedUtc: written[e.key] ?? DateTime.utc(2026, 10, 4),
        ),
    ];
  }

  @override
  Future<String> read(String name) async {
    asked.add(name);
    if (fails ?? failsToRead case final e?) throw e;
    return logs[name]!;
  }

  @override
  void close() {}
}
