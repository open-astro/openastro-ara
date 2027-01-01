import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoAlertDialog, CupertinoDialogAction;
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/cursor_page.dart';
import 'package:openastroara/models/fault_row.dart';
import 'package:openastroara/models/library/live_library.dart';
import 'package:openastroara/models/pa_residual.dart';
import 'package:openastroara/screens/library/image_library_screen.dart';
import 'package:openastroara/screens/library/live_frame_viewer_screen.dart';
import 'package:openastroara/services/library_api.dart';
import 'package:openastroara/widgets/library/bulk_action_bar.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/faults/fault_feed_state.dart';
import 'package:openastroara/state/library/library_selection.dart';
import 'package:openastroara/state/library/live_library_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';

import '../../support/screen_words.dart';

class _FakeLibraryClient implements LibraryClient {
  final List<LibrarySession> sessions;
  final Map<String, List<LibraryFrameItem>> frames;
  _FakeLibraryClient({this.sessions = const [], this.frames = const {}});

  // When set, the first page reports has_more with this cursor and the second
  // page (any cursor) returns [moreSessions].
  List<LibrarySession> moreSessions = const [];
  bool pageTwoExists = false;

  @override
  Future<CursorPage<LibrarySession>> listSessions({
    int limit = 200,
    String? cursor,
  }) async {
    if (cursor != null) {
      return CursorPage(items: moreSessions, nextCursor: null, hasMore: false);
    }
    return CursorPage(
      items: sessions,
      nextCursor: pageTwoExists ? 'page-2' : null,
      hasMore: pageTwoExists,
    );
  }

  @override
  Future<List<LibraryFrameItem>> sessionFrames(
    String sessionId, {
    int limit = 200,
  }) async => frames[sessionId] ?? const [];

  // Frames past the grid's first page.
  List<String> moreFrameIds = const [];

  @override
  Future<SessionFiles> sessionFiles(String sessionId) async => (
    ids: [
      for (final f in frames[sessionId] ?? const <LibraryFrameItem>[]) f.id,
      ...moreFrameIds,
    ],
    targets: targets,
  );

  Set<String> targets = const {'M42'};

  @override
  String thumbnailUrl(String frameId) =>
      'http://test.invalid/api/v1/frames/$frameId/thumbnail';

  String? resumedSessionId;
  (String, String)? previewRequest;

  @override
  Future<LibraryFrameDetail> frameDetail(String frameId) async =>
      LibraryFrameDetail(
        id: frameId,
        gain: 100,
        offset: 10,
        temperatureC: -9.8,
        focuserPosition: 5230,
        width: 4144,
        height: 2822,
        tags: const ['keeper'],
      );

  (double?, double?, double?)? previewKnobs;

  // The STF-derived seed the fake server "applies" when manual arrives with
  // no knobs (§65.9 echo headers).
  static const seedKnobs = (0.01, 0.3, 0.9);

  @override
  Future<(List<int>, (double, double, double)?)> fetchPreview(
    String frameId, {
    required String stretch,
    int maxDimensionPx = 2048,
    double? blackPoint,
    double? midtonePoint,
    double? whitePoint,
  }) async {
    previewRequest = (frameId, stretch);
    previewKnobs = (blackPoint, midtonePoint, whitePoint);
    final applied = stretch == 'manual'
        ? (
            blackPoint ?? seedKnobs.$1,
            midtonePoint ?? seedKnobs.$2,
            whitePoint ?? seedKnobs.$3,
          )
        : null;
    // A 1x1 transparent PNG so Image.memory can decode it in tests.
    const png = [
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      0x00,
      0x00,
      0x00,
      0x0D,
      0x49,
      0x48,
      0x44,
      0x52,
      0x00,
      0x00,
      0x00,
      0x01,
      0x00,
      0x00,
      0x00,
      0x01,
      0x08,
      0x06,
      0x00,
      0x00,
      0x00,
      0x1F,
      0x15,
      0xC4,
      0x89,
      0x00,
      0x00,
      0x00,
      0x0D,
      0x49,
      0x44,
      0x41,
      0x54,
      0x78,
      0x9C,
      0x62,
      0x00,
      0x01,
      0x00,
      0x00,
      0x05,
      0x00,
      0x01,
      0x0D,
      0x0A,
      0x2D,
      0xB4,
      0x00,
      0x00,
      0x00,
      0x00,
      0x49,
      0x45,
      0x4E,
      0x44,
      0xAE,
      0x42,
      0x60,
      0x82,
    ];
    return (png, applied);
  }

  @override
  Future<String> resumeTarget(String sessionId) async {
    resumedSessionId = sessionId;
    return 'seq-resume-1';
  }

  Map<String, List<PaResidual>> paResiduals = const {};

  @override
  Future<List<PaResidual>> sessionPaResiduals(String sessionId) async =>
      paResiduals[sessionId] ?? const [];

  (List<String>, int)? rated;
  (List<String>, List<String>, List<String>)? tagged;
  (List<String>, bool)? deleted;
  final deletes = <List<String>>[];
  int? failDeleteAt;
  Completer<void>? deleteGate;
  (List<String>, String)? moved;
  List<String>? exported;

  @override
  Future<(List<int>, String, int)> exportFrames(List<String> frameIds) async {
    exported = frameIds;
    return ([1, 2, 3], 'openastroara-frames-test.tar', frameIds.length);
  }

  @override
  Future<void> bulkMove(List<String> frameIds, String targetSessionId) async {
    moved = (frameIds, targetSessionId);
  }

  @override
  Future<void> bulkRate(List<String> frameIds, int rating) async {
    rated = (frameIds, rating);
  }

  @override
  Future<void> bulkTag(
    List<String> frameIds, {
    List<String> addTags = const [],
    List<String> removeTags = const [],
  }) async {
    tagged = (frameIds, addTags, removeTags);
  }

  @override
  Future<void> bulkDelete(
    List<String> frameIds, {
    bool deleteFromDisk = true,
  }) async {
    if (deletes.length == failDeleteAt) {
      throw DioException.connectionError(
        requestOptions: RequestOptions(),
        reason: 'link down',
      );
    }
    deletes.add(frameIds);
    await deleteGate?.future;
    deleted = (frameIds, deleteFromDisk);
  }

  @override
  void close() {}
}

LibrarySession _session() => LibrarySession(
  id: 'sess-1',
  targetName: 'M42',
  sessionStartUtc: DateTime.utc(2026, 6, 30, 22),
  sessionEndUtc: DateTime.utc(2026, 7, 1, 3),
  totalFrames: 3,
  lightFrames: 2,
  calibrationFrames: 1,
  filtersUsed: const ['Ha', 'OIII'],
);

LibraryFrameItem _frame(String id, {double exposure = 300, int rating = 0}) =>
    LibraryFrameItem(
      id: id,
      frameType: 'light',
      filterName: 'Ha',
      exposureSeconds: exposure,
      capturedUtc: DateTime.utc(2026, 6, 30, 23),
      hfr: 2.31,
      starCount: 412,
      rating: rating,
    );

Future<void> _pump(WidgetTester tester, _FakeLibraryClient fake, {Locale? locale}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [libraryApiProvider.overrideWithValue(fake)],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const ImageLibraryScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('12f.2: sessions and frame strips render from the live API', (
    tester,
  ) async {
    final fake = _FakeLibraryClient(
      sessions: [_session()],
      frames: {
        'sess-1': [_frame('f1'), _frame('f2', exposure: 0.5, rating: 4)],
      },
    );
    await _pump(tester, fake);

    expect(find.textContaining('M42'), findsWidgets);
    expect(find.textContaining('2 lights'), findsOneWidget);
    expect(find.textContaining('1 calibration'), findsOneWidget);
    expect(find.textContaining('Ha · OIII'), findsOneWidget);
    // Both frames' thumbnails rendered (filter label overlay).
    expect(find.text('Ha'), findsNWidgets(2));
  });

  testWidgets('#1311: the session header shows the polar alignment residual '
      'measured from guiding, every measurement in the tooltip', (tester) async {
    final fake = _FakeLibraryClient(sessions: [_session()])
      ..paResiduals = {
        'sess-1': const [
          PaResidual(id: 'late', status: PaResidualStatus.done, sampleSeconds: 300, paErrorMinArcmin: 2.5),
          PaResidual(id: 'early', status: PaResidualStatus.done, sampleSeconds: 300, paErrorMinArcmin: 0.8),
        ],
      };
    await _pump(tester, fake);

    expect(find.text('PA ≥ 2′'), findsNothing, reason: 'under 10′ reads in arcseconds');
    expect(find.text('PA ≥ 150″'), findsOneWidget, reason: 'the newest measurement');
    final tip = tester.widget<Tooltip>(
      find.ancestor(of: find.text('PA ≥ 150″'), matching: find.byType(Tooltip)),
    );
    expect(tip.message, contains('at least 150″'));
    expect(tip.message, contains('at least 48″'));
  });

  testWidgets('#2524: a figure made of Dec pulses is not shown, and an older good one is', (tester) async {
    const pulses = PaResidual(
        id: 'pulses', status: PaResidualStatus.done, sampleSeconds: 179, paErrorMinArcmin: 48.6, reliable: false, decPulsesUnanswered: true);
    const good = PaResidual(id: 'good', status: PaResidualStatus.done, sampleSeconds: 300, paErrorMinArcmin: 0.8);
    await _pump(tester, _FakeLibraryClient(sessions: [_session()])..paResiduals = {'sess-1': const [pulses, good]});

    expect(find.text('PA ≥ 48″'), findsOneWidget);
    final tip = tester.widget<Tooltip>(find.ancestor(of: find.text('PA ≥ 48″'), matching: find.byType(Tooltip)));
    expect(tip.message, isNot(contains('49′')));
  });

  testWidgets('#2524: a session with only such figures shows no PA badge', (tester) async {
    const pulses = PaResidual(
        id: 'pulses', status: PaResidualStatus.done, sampleSeconds: 179, paErrorMinArcmin: 48.6, reliable: false, decPulsesUnanswered: true);
    await _pump(tester, _FakeLibraryClient(sessions: [_session()])..paResiduals = {'sess-1': const [pulses]});

    expect(find.textContaining('PA ≥'), findsNothing);
  });

  testWidgets('#1311: an unguided session shows no PA badge', (tester) async {
    await _pump(tester, _FakeLibraryClient(sessions: [_session()]));
    expect(find.textContaining('PA ≥'), findsNothing);
  });

  testWidgets('the session card opens the §39.5 matching-flats dialog', (
    tester,
  ) async {
    await _pump(tester, _FakeLibraryClient(sessions: [_session()]));

    // Session actions live behind the header's overflow menu.
    await tester.tap(find.byTooltip('Session actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Capture Calibration Frames'));
    await tester.pumpAndSettle();
    // The shared dialog from the Calibration screen, fed this card's session.
    expect(find.text('Generate & open'), findsOneWidget);
    expect(find.textContaining('Ha, OIII'), findsOneWidget);
  });

  testWidgets('12f.3b: bulk rate flows through the API and clears selection', (
    tester,
  ) async {
    final fake = _FakeLibraryClient(
      sessions: [_session()],
      frames: {
        'sess-1': [_frame('f1'), _frame('f2')],
      },
    );
    await _pump(tester, fake);

    // Long-press a thumbnail to enter selection mode, then select the second.
    await tester.longPress(find.text('Ha').first);
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.text('Ha').last);
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.text('Rate'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('4 stars'));
    await tester.pumpAndSettle();

    expect(fake.rated, isNotNull);
    expect(fake.rated!.$1.toSet(), {'f1', 'f2'});
    expect(fake.rated!.$2, 4);
    expect(
      find.text('2 selected'),
      findsNothing,
      reason: 'selection clears after a successful bulk call',
    );
  });

  testWidgets('12f.3b: bulk delete confirms and deletes the files too', (
    tester,
  ) async {
    final fake = _FakeLibraryClient(
      sessions: [_session()],
      frames: {
        'sess-1': [_frame('f1')],
      },
    );
    await _pump(tester, fake);

    await tester.longPress(find.text('Ha').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this frame?'), findsOneWidget);

    // A catalog-only delete came back on the next daemon start (its scan
    // re-imports the files), so delete always takes the files with it.
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(fake.deleted, isNotNull);
    expect(fake.deleted!.$1, ['f1']);
    expect(fake.deleted!.$2, isTrue);
  });

  Future<void> askDeleteAll(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Session actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete all files'));
    await tester.pumpAndSettle();
  }

  _FakeLibraryClient nightOf250() => _FakeLibraryClient(
    sessions: [_session()],
    frames: {
      'sess-1': [_frame('f1'), _frame('f2', rating: 4)],
    },
  )..moreFrameIds = [for (var i = 3; i <= 250; i++) 'f$i'];

  testWidgets('Delete all files asks with the number of files, and Cancel '
      'deletes nothing', (tester) async {
    final fake = nightOf250();
    await _pump(tester, fake);

    await askDeleteAll(tester);
    expect(find.text('Delete all 250 files of M42?'), findsOneWidget);
    expect(find.textContaining("can't be undone"), findsOneWidget);
    expect(fake.deletes, isEmpty, reason: 'nothing goes before the answer');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(fake.deletes, isEmpty);
    expect(find.byTooltip('Session actions'), findsOneWidget);
  });

  testWidgets('a session has its day as Brazilian Portuguese writes it (#1751)', (tester) async {
    await _pump(tester, nightOf250(), locale: const Locale('pt', 'BR'));
    expect(find.textContaining('30 de jun. de 2026'), findsWidgets);
    expect(find.textContaining('Jun'), findsNothing);
  });

  testWidgets('the page of one frame has its figures with a decimal comma in Brazilian Portuguese (#1751)', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [libraryApiProvider.overrideWithValue(_FakeLibraryClient(sessions: const []))],
        child: MaterialApp(
          locale: const Locale('pt', 'BR'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: LiveFrameViewerScreen(frame: _frame('f1', exposure: 0.5)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final lines = linesIn(find.byType(LiveFrameViewerScreen));
    expect(lines, containsAll(['Ha · 0,5s', 'Exposure: 0,5s', 'Sensor: -9,8°C', 'HFR: 2,31']));
    // The capture time is written as in the file.
    expect(lines.where((l) => l.contains(RegExp(r'\d\.\d'))), everyElement(startsWith('Captured: 2026-06-30')));
  });

  testWidgets('the delete-all question names every target of the session', (
    tester,
  ) async {
    final fake = nightOf250()..targets = const {'M42', 'M31', ''};
    await _pump(tester, fake);
    await askDeleteAll(tester);
    expect(find.text('Delete all 250 files of this session?'), findsOneWidget);
    expect(
      find.textContaining(
        'The session started on Jun 30, 2026. It holds M42, M31. ',
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Delete 250 files'));
    await tester.pumpAndSettle();
    expect(
      find.text('Removed 250 files of this session from the Library.'),
      findsOneWidget,
    );
  });

  testWidgets('an open session menu stays on its session when the list moves '
      'under it', (tester) async {
    LibrarySession night(String id, int day) => LibrarySession(
      id: id,
      targetName: 'M42',
      sessionStartUtc: DateTime.utc(2026, 6, day, 12),
      sessionEndUtc: null,
      totalFrames: 1,
      lightFrames: 1,
      calibrationFrames: 0,
      filtersUsed: const ['Ha'],
    );
    final sessions = [night('a', 28), night('b', 27), night('c', 26)];
    final fake = _FakeLibraryClient(
      sessions: sessions,
      frames: {
        'a': [_frame('a1')],
        'b': [_frame('b1')],
        'c': [_frame('c1')],
      },
    );
    await _pump(tester, fake);
    await tester.tap(find.byTooltip('Session actions').at(1));
    await tester.pumpAndSettle();

    // The first session is deleted on another device, or a delete of it ends.
    sessions.removeAt(0);
    ProviderScope.containerOf(
      tester.element(find.byType(ImageLibraryScreen)),
    ).invalidate(liveLibrarySessionsProvider);
    await tester.pumpAndSettle();
    expect(find.textContaining('Jun 28'), findsNothing);

    await tester.tap(find.text('Delete all files'));
    await tester.pumpAndSettle();
    expect(find.textContaining('started on Jun 27, 2026.'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete 1 file'));
    await tester.pumpAndSettle();
    expect(fake.deletes, [
      ['b1'],
    ]);
  });

  testWidgets('a tap beside the delete-all question deletes nothing', (
    tester,
  ) async {
    final fake = nightOf250();
    await _pump(tester, fake);
    await askDeleteAll(tester);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Delete all 250 files of M42?'), findsNothing);
    expect(fake.deletes, isEmpty);
  });

  testWidgets('Delete all files deletes every approved file, past the first '
      'page and behind a filter too, and drops them from the selection', (
    tester,
  ) async {
    final fake = nightOf250();
    await _pump(tester, fake);
    await tester.longPress(find.text('Ha').first);
    await tester.pumpAndSettle();
    final c = ProviderScope.containerOf(
      tester.element(find.byType(ImageLibraryScreen)),
    );
    c.read(libraryFilterProvider.notifier).setMinRating(4);
    await tester.pumpAndSettle();

    await askDeleteAll(tester);
    // A frame the run takes while the question is open was not approved.
    fake.moreFrameIds = [...fake.moreFrameIds, 'late'];
    await tester.tap(find.widgetWithText(FilledButton, 'Delete 250 files'));
    await tester.pumpAndSettle();

    expect(fake.deletes.map((b) => b.length), [100, 100, 50]);
    expect(fake.deletes.expand((b) => b), [
      for (var i = 1; i <= 250; i++) 'f$i',
    ]);
    expect(find.text('Removed 250 files of M42 from the Library.'), findsOneWidget);
    expect(c.read(librarySelectionProvider), isEmpty);
  });

  testWidgets('a delete-all that fails part way says how many files went', (
    tester,
  ) async {
    final fake = nightOf250()..failDeleteAt = 1;
    await _pump(tester, fake);
    await askDeleteAll(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete 250 files'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('At least 100 of 250 files are gone.'),
      findsOneWidget,
    );
    expect(
      find.byTooltip('Session actions'),
      findsOneWidget,
      reason: 'it can be tried again',
    );
  });

  testWidgets('a delete-all shows that it works and goes on after the '
      'library is left', (tester) async {
    final fake = nightOf250()..deleteGate = Completer<void>();
    var closed = false;
    final c = ProviderContainer(
      overrides: [
        libraryApiProvider.overrideWith((ref) {
          ref.onDispose(() => closed = true);
          return fake;
        }),
      ],
    );
    addTearDown(c.dispose);
    Widget app(Widget home) => UncontrolledProviderScope(
      container: c,
      child: MaterialApp(home: home),
    );
    await tester.pumpWidget(app(const ImageLibraryScreen()));
    await tester.pumpAndSettle();
    await askDeleteAll(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete 250 files'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byTooltip('Session actions'), findsNothing);
    expect(
      find.bySemanticsLabel('Working on the files of this session'),
      findsOneWidget,
    );

    await tester.pumpWidget(app(const Scaffold(body: Text('elsewhere'))));
    await tester.pump(const Duration(seconds: 1));
    expect(closed, isFalse, reason: 'the connection stays open for the rest');
    fake.deleteGate!.complete();
    await tester.pumpAndSettle();
    expect(fake.deletes, hasLength(3));
    expect(find.text('Removed 250 files of M42 from the Library.'), findsOneWidget);
    expect(closed, isTrue);
  });

  testWidgets('§40.6: Resume Target lands on the generated sequence in Run', (
    tester,
  ) async {
    final fake = _FakeLibraryClient(sessions: [_session()]);
    late ProviderContainer container;
    final c = ProviderContainer(
      overrides: [libraryApiProvider.overrideWithValue(fake)],
    );
    container = c;
    addTearDown(c.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const MaterialApp(home: ImageLibraryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Session actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume Target'));
    await tester.pumpAndSettle();

    expect(fake.resumedSessionId, 'sess-1');
    expect(container.read(selectedSequenceIdProvider), 'seq-resume-1');
    expect(container.read(selectedTabIndexProvider), kRunTabIndex);
  });

  testWidgets(
    '12f.3: the filter pill narrows frame strips; search hides sessions',
    (tester) async {
      final fake = _FakeLibraryClient(
        sessions: [_session()],
        frames: {
          'sess-1': [
            _frame('f1'),
            LibraryFrameItem(
              id: 'f2',
              frameType: 'light',
              filterName: 'OIII',
              exposureSeconds: 180,
              capturedUtc: DateTime.utc(2026, 6, 30, 23, 30),
              hfr: 2.1,
              starCount: 300,
              rating: 5,
            ),
          ],
        },
      );
      await _pump(tester, fake);
      expect(find.text('Ha'), findsOneWidget);
      expect(find.text('OIII'), findsOneWidget);

      // Filter to OIII: the Ha thumbnail disappears from the strip.
      await tester.tap(find.text('All filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OIII').last);
      await tester.pumpAndSettle();
      expect(find.text('Ha'), findsNothing);

      // Search for a target that doesn't exist: the inline field debounces,
      // then the session hides, with a clear-filters escape hatch.
      await tester.enterText(find.byType(TextField), 'NGC 9999');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.textContaining('No sessions match'), findsOneWidget);

      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();
      expect(find.textContaining('M42'), findsWidgets);
    },
  );

  testWidgets(
    '§65: the viewer fetches a stretched preview and repaints on palette change',
    (tester) async {
      final fake = _FakeLibraryClient(
        sessions: [_session()],
        frames: {
          'sess-1': [_frame('f1')],
        },
      );
      await _pump(tester, fake);

      // Open the viewer from the strip.
      await tester.tap(find.text('Ha'));
      await tester.pumpAndSettle();
      expect(fake.previewRequest, isNotNull);
      expect(fake.previewRequest!.$1, 'f1');
      expect(fake.previewRequest!.$2, 'auto_stf', reason: 'default palette');

      // Switch palettes: a fresh server render is requested.
      await tester.tap(find.text('auto_stf'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('asinh').last);
      await tester.pumpAndSettle();
      expect(fake.previewRequest!.$2, 'asinh');
    },
  );

  testWidgets(
    '§40.5: the viewer star row rates the single frame optimistically',
    (tester) async {
      final fake = _FakeLibraryClient(
        sessions: [_session()],
        frames: {
          'sess-1': [_frame('f1')],
        },
      );
      await _pump(tester, fake);

      await tester.tap(find.text('Ha'));
      await tester.pumpAndSettle();

      // Four filled stars after tapping the fourth star.
      await tester.tap(find.byIcon(Icons.star_border).at(3));
      await tester.pumpAndSettle();
      expect(fake.rated, isNotNull);
      expect(fake.rated!.$1, ['f1']);
      expect(fake.rated!.$2, 4);
      expect(find.byIcon(Icons.star), findsNWidgets(4));

      // Tapping the current rating clears it (0).
      await tester.tap(find.byIcon(Icons.star).at(3));
      await tester.pumpAndSettle();
      expect(fake.rated!.$2, 0);
      expect(find.byIcon(Icons.star), findsNothing);
    },
  );

  testWidgets('§40.5: the viewer shows detail metadata and edits tags', (
    tester,
  ) async {
    final fake = _FakeLibraryClient(
      sessions: [_session()],
      frames: {
        'sess-1': [_frame('f1')],
      },
    );
    await _pump(tester, fake);
    await tester.tap(find.text('Ha'));
    await tester.pumpAndSettle();

    // Detail-backed metadata rows render.
    expect(find.textContaining('Gain: 100'), findsOneWidget);
    expect(find.textContaining('Sensor: -9.8°C'), findsOneWidget);
    expect(find.text('keeper'), findsOneWidget);

    // Add a tag through the + chip.
    await tester.tap(find.text('tag'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'lucky');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    expect(fake.tagged, isNotNull);
    expect(fake.tagged!.$1, ['f1']);
    expect(fake.tagged!.$2, ['lucky']);
    expect(find.text('lucky'), findsOneWidget, reason: 'optimistic chip');

    // Delete the original tag via its chip.
    // Two chips now (keeper, lucky) — keeper renders first.
    await tester.tap(find.byTooltip('Delete').first);
    await tester.pumpAndSettle();
    expect(fake.tagged!.$3, ['keeper']);
    expect(find.text('keeper'), findsNothing);
  });

  testWidgets('cursor paging: Load more appends the next server page', (
    tester,
  ) async {
    final more = LibrarySession(
      id: 'sess-2',
      targetName: 'NGC 6888',
      sessionStartUtc: DateTime.utc(2026, 6, 20, 22),
      sessionEndUtc: null,
      totalFrames: 1,
      lightFrames: 1,
      calibrationFrames: 0,
      filtersUsed: const ['Ha'],
    );
    final fake = _FakeLibraryClient(sessions: [_session()])
      ..pageTwoExists = true
      ..moreSessions = [more];
    await _pump(tester, fake);

    expect(find.textContaining('M42'), findsWidgets);
    expect(find.text('Load more sessions'), findsOneWidget);

    await tester.tap(find.text('Load more sessions'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('NGC 6888'),
      findsWidgets,
      reason: 'the second page appends',
    );
    expect(
      find.text('Load more sessions'),
      findsNothing,
      reason: 'no further pages',
    );
  });

  testWidgets('12f.3b: bulk move picks a session and posts the reassignment', (
    tester,
  ) async {
    final fake = _FakeLibraryClient(
      sessions: [_session()],
      frames: {
        'sess-1': [_frame('f1')],
      },
    );
    await _pump(tester, fake);

    await tester.longPress(find.text('Ha').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Move to session'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to session'));
    await tester.pumpAndSettle();

    // The picker lists the loaded sessions; choose M42's.
    await tester.tap(find.textContaining('M42').last);
    await tester.pumpAndSettle();

    expect(fake.moved, isNotNull);
    expect(fake.moved!.$1, ['f1']);
    expect(fake.moved!.$2, 'sess-1');
    expect(find.text('1 selected'), findsNothing, reason: 'selection clears');
  });

  testWidgets(
    '§39.10: Export fetches the tar and saves via the injected saver',
    (tester) async {
      final fake = _FakeLibraryClient(
        sessions: [_session()],
        frames: {
          'sess-1': [_frame('f1')],
        },
      );
      (String, int)? savedCall;
      final previousSaver = frameExportSaver;
      frameExportSaver = (fileName, bytes) async {
        savedCall = (fileName, bytes.length);
        return Uri.file('/tmp/$fileName');
      };
      addTearDown(() => frameExportSaver = previousSaver);
      await _pump(tester, fake);

      await tester.longPress(find.text('Ha').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Export'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle();

      expect(fake.exported, ['f1']);
      expect(savedCall, ('openastroara-frames-test.tar', 3));
      expect(find.text('1 selected'), findsNothing, reason: 'selection clears');
    },
  );

  testWidgets('an empty catalog explains itself instead of showing demo data', (
    tester,
  ) async {
    await _pump(tester, _FakeLibraryClient());
    expect(find.textContaining('No sessions yet'), findsOneWidget);
    expect(
      find.textContaining('Orion'),
      findsNothing,
      reason: 'the 12f.1 demo sessions are gone from this screen',
    );
  });

  group('iOS dialogs (#1632)', () {
    Future<_FakeLibraryClient> selectOne(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fake = _FakeLibraryClient(
        sessions: [_session()],
        frames: {
          'sess-1': [_frame('f1')],
        },
      );
      await _pump(tester, fake);
      await tester.longPress(find.text('Ha').first);
      await tester.pumpAndSettle();
      return fake;
    }

    testWidgets(
      'the rate picker fits the iOS alert and its 5 stars button rates 5',
      (tester) async {
        final fake = await selectOne(tester);
        await tester.tap(find.text('Rate'));
        await tester.pumpAndSettle();
        expect(find.byType(CupertinoAlertDialog), findsOneWidget);
        await tester.tap(find.byTooltip('5 stars'));
        await tester.pumpAndSettle();
        expect(fake.rated!.$2, 5);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      'the Tag dialog labels its fields Add tags and Remove tags, with Comma-separated as help under each',
      (tester) async {
        await selectOne(tester);
        await tester.ensureVisible(find.text('Tag'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tag'));
        await tester.pumpAndSettle();
        expect(find.byType(CupertinoAlertDialog), findsOneWidget);
        expect(find.text('Add tags'), findsOneWidget);
        expect(find.text('Remove tags'), findsOneWidget);
        expect(find.text('Comma-separated'), findsNWidgets(2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      'the Delete confirm is an iOS alert with Delete as its destructive action',
      (tester) async {
        final fake = await selectOne(tester);
        await tester.ensureVisible(find.text('Delete'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
        expect(find.byType(CupertinoAlertDialog), findsOneWidget);
        final delete = find.widgetWithText(CupertinoDialogAction, 'Delete');
        expect(tester.widget<CupertinoDialogAction>(delete).isDestructiveAction, isTrue);
        await tester.tap(delete);
        await tester.pumpAndSettle();
        expect(fake.deleted!.$1, ['f1']);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      "the frame viewer's Add tag is an iOS alert with Add as its default action",
      (tester) async {
        final fake = _FakeLibraryClient(
          sessions: [_session()],
          frames: {
            'sess-1': [_frame('f1')],
          },
        );
        await _pump(tester, fake);
        await tester.tap(find.text('Ha'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('tag'));
        await tester.pumpAndSettle();
        expect(find.byType(CupertinoAlertDialog), findsOneWidget);
        await tester.enterText(find.byType(TextField).last, 'lucky');
        final add = find.widgetWithText(CupertinoDialogAction, 'Add');
        expect(tester.widget<CupertinoDialogAction>(add).isDefaultAction, isTrue);
        await tester.tap(add);
        await tester.pumpAndSettle();
        expect(fake.tagged!.$2, ['lucky']);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets('the Move to session picker closes on a tap outside it', (
      tester,
    ) async {
      final fake = await selectOne(tester);
      await tester.ensureVisible(find.text('Move to session'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to session'));
      await tester.pumpAndSettle();
      expect(find.byType(SimpleDialog), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byType(SimpleDialog), findsNothing);
      expect(fake.moved, isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets(
      'the session faults dialog opens as an iOS alert with every fault',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final row = FaultRow(
          id: 'fault-1',
          sessionId: 'sess-1',
          detectedUtc: DateTime.utc(2026, 6, 30, 23),
          equipmentType: 'telescope',
          equipmentId: 'dev-1',
          equipmentName: 'Mount',
          faultType: 'disconnected',
          details: null,
          actionTaken: null,
          resolvedUtc: null,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              libraryApiProvider.overrideWithValue(
                _FakeLibraryClient(sessions: [_session()]),
              ),
              sessionFaultsProvider.overrideWith((ref, id) async => [row]),
            ],
            child: const MaterialApp(home: ImageLibraryScreen()),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('1 fault'));
        await tester.pumpAndSettle();
        expect(find.byType(CupertinoAlertDialog), findsOneWidget);
        expect(find.text('Mount — disconnected'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  });
}
