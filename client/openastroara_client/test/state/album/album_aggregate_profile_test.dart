import 'dart:collection' show ListBase;
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/services/bundled_catalogs.dart';
import 'package:openastroara/services/dso_catalog_service.dart';
import 'package:openastroara/state/album/album_frame.dart';
import 'package:openastroara/state/album/album_matching.dart';

/// A Book that counts how often a Card is read out of it.
class _CountedBook extends ListBase<PlanningDso> {
  _CountedBook(this._cards);
  final List<PlanningDso> _cards;
  int reads = 0;

  @override
  int get length => _cards.length;
  @override
  set length(int _) => throw UnsupportedError('a Book is only read');
  @override
  PlanningDso operator [](int i) {
    reads++;
    return _cards[i];
  }

  @override
  void operator []=(int i, PlanningDso card) =>
      throw UnsupportedError('a Book is only read');
}

/// A light that counts how often its time is read: by the sort, and once or twice for each Card
/// that it counts for.
class _CountedFrame extends AlbumFrame {
  _CountedFrame({
    required super.frameId,
    super.raDeg,
    super.decDeg,
    super.width,
    super.height,
    super.pixelScaleArcsec,
    super.capturedUtc,
    super.exposureSeconds,
    super.targetName,
  });
  static int reads = 0;

  @override
  DateTime? get capturedUtc {
    reads++;
    return super.capturedUtc;
  }
}

/// #1887: the six Books (~14k Cards with NGC, IC and Sharpless) matched against a big
/// collection. The Album runs this on the UI isolate for every Book each time the
/// collection changes, so a scan of every object for every frame froze it. The test counts the
/// work and does not time it: a busy machine changes the time, never the count. The measured time
/// is printed for the issue record (Dart VM JIT, as in tonight_sky_window_scan_profile_test.dart).
void main() {
  test('matching the six bundled Books against 2,000 position and 200 name-only frames reads each Card and each frame a few times only', () {
    final bundle = parseBundledCatalogs([
      for (final a in bundledCatalogAssets) File(a).readAsStringSync(),
    ]);
    final books = {
      for (final b in AlbumBook.values) b: _CountedBook(bookObjects(bundle, b)),
    };
    final rnd = math.Random(1887);
    final start = DateTime.utc(2026, 1, 1, 20);
    final frames = <AlbumFrame>[];
    for (var i = 0; i < 2000; i++) {
      // Pointed near a Book object, the way lights are, with the profile rig of the window-scan
      // test: 6248 x 4176 px at 3.1"/px, a 1.8 deg circle.
      final book =
          books[[AlbumBook.ngc, AlbumBook.ic, AlbumBook.sharpless][i % 3]]!;
      final o = book[rnd.nextInt(book.length)];
      frames.add(
        _CountedFrame(
          frameId: 'p$i',
          raDeg: (o.raDeg + rnd.nextDouble() - 0.5) % 360,
          decDeg: (o.decDeg + rnd.nextDouble() - 0.5).clamp(-90.0, 90.0),
          width: 6248,
          height: 4176,
          pixelScaleArcsec: 3.1,
          exposureSeconds: 300,
          capturedUtc: start.add(Duration(minutes: 5 * i)),
        ),
      );
    }
    for (var i = 0; i < 200; i++) {
      // No pointing stored: matched by the target name alone.
      frames.add(
        _CountedFrame(
          frameId: 'n$i',
          targetName: bundle[rnd.nextInt(bundle.length)].id,
          exposureSeconds: 300,
          capturedUtc: start.add(Duration(minutes: 5 * (2000 + i))),
        ),
      );
    }

    for (final book in books.values) {
      book.reads = 0;
    }
    _CountedFrame.reads = 0;
    final sw = Stopwatch()..start();
    final collected = [
      for (final book in books.values)
        aggregateBook(frames, book).values.fold(0, (n, s) => n + s.frameCount),
    ];
    sw.stop();
    final cards = books.values.fold(0, (n, b) => n + b.length);
    final cardReads = books.values.fold(0, (n, b) => n + b.reads);
    final hits = collected.reduce((a, b) => a + b);
    // ignore: avoid_print
    print(
      '[#1887] six Books (${books.values.map((b) => b.length).join(' + ')} Cards) against '
      '${frames.length} frames: ${sw.elapsedMilliseconds} ms (Dart VM JIT), lights per Book '
      '$collected, $cardReads Card reads, ${_CountedFrame.reads} frame reads',
    );
    expect(hits, greaterThan(2000), reason: 'the frames do fill Cards');
    expect(
      cardReads,
      lessThan(frames.length * cards ~/ 10),
      reason: 'a frame is held against the Cards at its height in the sky, not against all of them',
    );
    expect(
      _CountedFrame.reads,
      lessThan(20 * (books.length * frames.length + hits)),
      reason: 'the frames are sorted once for each Book, and read once or twice for each Card they fill',
    );
  });
}
