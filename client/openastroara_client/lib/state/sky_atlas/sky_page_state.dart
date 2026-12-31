import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform, SocketException;
import 'dart:math' as math;

import 'package:dio/dio.dart' show DioException, RequestOptions, Response;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_all/webview_all.dart';

import '../../l10n/l10n.dart';
import '../../services/bundled_catalogs.dart';
import '../../services/planetarium_overlay.dart';
import '../../services/planetarium_prefs_service.dart';
import '../../services/stellarium_server.dart';
import '../../util/planetarium_seed.dart';
import '../alarm/local_emergency_stop_state.dart';
import '../app_locale_state.dart';
import '../equipment/mount_state.dart';
import '../night_mode_state.dart';
import '../prefs_sync.dart';
import '../profile_cache_state.dart';
import '../saved_server_state.dart';
import '../simple_mode_state.dart';
import '../simple_run_state.dart' show SimpleMosaic, simpleRunProvider;
import '../stop_state.dart';
import 'dso_catalog_state.dart';
import 'plan_framing_state.dart';
import 'planetarium_prefs_sync.dart';
import 'planetarium_selection_state.dart';
import 'site_location_state.dart';
import 'sky_atlas_state.dart';
import 'tonight_sky_state.dart' show clockProvider;

/// The planetarium page as it is on screen: [slot] keeps its native view alive
/// while it moves from one look to the other; [view] is null on Linux, where
/// the page draws in a window of its own ([PlanetariumOverlay]).
@immutable
class SkyPage {
  const SkyPage({required this.slot, this.view});
  final GlobalKey slot;
  final WebViewController? view;
}

/// Where the page's own window stands in the app's, and how big the app's is.
typedef _PageWindow = ({Rect at, Size app});

/// The app's one planetarium page. It is loaded once, soon after the launch,
/// and belongs to the app, not to a look: Switch look, the launch screens and
/// the tabs only move it, so it never loads again and stays where the person
/// left it.
///
/// What it starts on is what this device knows (the last profile's site and
/// optics, the saved layers): no wait for the rig. What changes afterwards
/// (the look, the rig, its site and optics) it is told with [tell], and it
/// changes as it stands.
///
/// It loads again only when it died (the system killed a hidden page, the
/// graphics were lost, it stopped answering, the local server it talks to is
/// gone), and then once it is wanted: three times, and three more each time the
/// person asks for the sky or comes back to the app.
///
/// Its language is not told: the page has no translated text but the one sentence
/// in its address (`noAnswer`), which is in the language the app has then.
class SkyPageNotifier extends Notifier<AsyncValue<SkyPage>> {
  /// Linux draws the page in a window of its own.
  @visibleForTesting
  static bool ownWindow = Platform.isLinux;

  final _layers = PlanetariumPrefsService();
  final _toSequence = StreamController<Map<String, Object?>>.broadcast();

  /// The last word on each thing the page can be told.
  final _now = <String, Map<String, Object?>>{};

  /// Where Simple Mode's controls are, as it said it: from the app's edges.
  Map<String, Object?>? _cover;

  /// On Linux only.
  _PageWindow? _window;

  StellariumServer? _server;
  StreamSubscription<Map<String, Object?>>? _events;
  Future<void>? _started;
  Timer? _watch;
  bool _wanted = false, _shown = false, _up = false, _dead = false;
  int _tries = 0, _polls = 0, _silent = 0;

  /// The switches of look so far. The page says which one it has followed, so
  /// what it said before one it had not heard of yet is known for old.
  int _turn = 0;

  /// The sites said so far, counted as the looks are: a mount move was checked
  /// against the horizon of the one the page had at the press.
  int _sites = 0;
  String? _lastDebugLine;

  /// The last rig there was, also while none is chosen.
  String? _rig;

  /// The mount move that was pressed in the page and is not sent yet, as the page
  /// said it. None is sent before [_refuses] let it.
  Map<String, Object?>? _move;
  late DateTime _pressed;
  Timer? _late;

  /// How long a move may wait. Two answers of the rig come first: whether a run is
  /// in progress, and the unpark, which it answers at once (202) and then carries
  /// out by itself, however long the mount takes. The app allows 15 s and 8 s for
  /// them elsewhere (`SequenceApi`, `EquipmentDeviceApi`), the page 5 s for the
  /// app's own answer.
  static const _longest = Duration(seconds: 30);

  @override
  AsyncValue<SkyPage> build() {
    ref.listen(simpleModeActiveProvider, (_, simple) {
      tell({'type': 'look', 'bare': simple, 'turn': ++_turn});
      _pickStands();
      _askedAgain();
    });
    // Here and not in a look: a mount move that waits in the page must hear of
    // another rig also while the launch screens choose it.
    ref.listen(activeServerProvider, (_, server) {
      final url = server?.baseUrl ?? '';
      tell({'type': 'api', 'url': url});
      if (url.isEmpty) return;
      // Another telescope and camera. The new rig's are said when they are
      // loaded; its site the page asks for at once, by itself.
      if (_rig != null && _rig != url) {
        tell(const {'type': 'optics'});
        tell(const {'type': 'scopeBox', 'clear': true});
      }
      _rig = url;
    }, fireImmediately: true);
    ref.listen(localEmergencyStopProvider, (_, _) {
      _waits(null);
      send({'type': 'stopped'}, key: StellariumServer.ofItsMove);
    });
    ref.listen(nightModeProvider, (_, _) => _applyNight());
    final life = _OnResume(() => unawaited(_cameBack()));
    WidgetsBinding.instance.addObserver(life);
    ref.onDispose(() {
      WidgetsBinding.instance.removeObserver(life);
      _watch?.cancel();
      _late?.cancel();
      unawaited(_events?.cancel());
      unawaited(_toSequence.close());
      // Only ours: another container (a test's) may have its own by now.
      if (_server?.refuses == _refuses) _server?.refuses = null;
      if (StellariumServer.catalogListResolver == _catalogs) {
        StellariumServer.catalogListResolver = null;
      }
      if (StellariumServer.catalogObjectsResolver == _catalog) {
        StellariumServer.catalogObjectsResolver = null;
      }
    });
    return const AsyncLoading();
  }

  /// The targets the page's framing card sends to the sequence; the look that
  /// shows adds them, since it has the place to say so.
  Stream<Map<String, Object?>> get toSequence => _toSequence.stream;

  /// Loads the page, the first time.
  Future<void> start() => _started ??= _start();

  Future<void> _start() async {
    try {
      final server = await StellariumServer.start();
      if (!ref.mounted) return;
      _listenTo(server);
      StellariumServer.catalogListResolver = _catalogs;
      StellariumServer.catalogObjectsResolver = _catalog;
      await _load();
    } catch (e, st) {
      debugPrint('SkyPage: start failed: $e\n$st');
      _started = null; // the next look that opens tries again
      if (ref.mounted) state = AsyncError(e, st);
    }
  }

  void _listenTo(StellariumServer server) {
    _server = server;
    unawaited(_events?.cancel());
    _events = server.events.listen(_said);
    server.refuses = _refuses;
  }

  // Catalogs overlays are answered from the client's bundled set.
  Future<List<Map<String, Object?>>> _catalogs() async => catalogOverlayInfos();
  Future<List<Map<String, Object?>>?> _catalog(String id, int limit) async =>
      catalogOverlayObjects(
        id,
        await ref.read(bundledCatalogProvider.future),
        limit: limit,
      );

  /// A one-shot command (a goto, a search, a zoom). A page that is still
  /// loading finds it when it is up.
  void send(Map<String, Object?> command, {String? key}) => unawaited(
    Future.value(
      _started,
    ).then((_) => _server?.pushCommand(jsonEncode(command), key: key)),
  );

  /// How a thing is now, named by its `type`. Said once, and again to a page
  /// that had to load again.
  void tell(Map<String, Object?> said) {
    final cover = said['type'] == 'cover';
    if (cover) _cover = said;
    final now = cover ? _fromItsWindow(said) : said;
    final type = now['type']! as String;
    if (mapEquals(_now[type], now)) return;
    _now[type] = now;
    if (type == 'site') _sites++;
    _push(now);
    if (type == 'site') _pickStands();
  }

  /// On Linux the page's window stands at [bounds] in the app's, of the size
  /// [app], clear of the app's controls. It hears of them again then.
  void standsAt(Rect bounds, Size app) {
    final window = (at: bounds, app: app);
    if (window == _window) return;
    _window = window;
    if (_cover case final cover?) tell(cover);
  }

  /// The least room the page keeps to the edge of its own window.
  static const _edge = 8.0;

  /// [cover] as it is from the edges of the page's own window: that is cut to
  /// what the controls leave free, so what is outside it takes no room inside.
  Map<String, Object?> _fromItsWindow(Map<String, Object?> cover) {
    final window = _window;
    if (!ownWindow || window == null) return cover;
    final (:at, :app) = window;
    double said(String key) => (cover[key] as num? ?? 0).toDouble();
    double inside(String key, double outside) =>
        math.max(_edge, said(key) - outside);
    return {
      ...cover,
      'left': inside('left', at.left),
      'right': inside('right', app.width - at.right),
      'foot': inside('foot', app.height - at.bottom),
      'top': inside('top', at.top),
      // The app's own cards are beside the window. The page's line of advice
      // still leaves while one is open.
      'pick': 0.0,
      'pickHigh': 0.0,
      'filled': 0.0,
      'quiet': said('pick') > 0 || said('filled') > 0,
    };
  }

  // Simple Mode's pick outlives a look, a rig and a site as the page does, and its
  // altitude is of the place and the hour it was picked at. The page says better
  // numbers for a pick it knows; this is for every pick, and at once.
  void _pickStands() => scheduleMicrotask(() {
    if (!ref.mounted) return;
    ref
        .read(planetariumSelectionProvider.notifier)
        .standAt(_site, ref.read(clockProvider)().toUtc());
  });

  /// Where the sky stands; null while that is not known.
  SiteLocation? get _site => switch (_now['site']) {
    null => null,
    final site => SiteLocation(
      latitudeDeg: site['lat']! as double,
      longitudeDeg: site['lon']! as double,
      elevationM: site['elev']! as double,
    ),
  };

  /// The last word on [type], for tests.
  @visibleForTesting
  Map<String, Object?>? told(String type) => _now[type];

  void _push(Map<String, Object?> now) => _server?.pushCommand(
    jsonEncode({...now, if (now['type'] == 'site') 'sites': _sites}),
    key: now['type']! as String,
  );

  /// Whether the page is on screen. Put away, it draws nothing.
  void shown(bool on) {
    _shown = on;
    tell({'type': 'visibility', 'hidden': !on});
  }

  /// Whether somebody asked for the sky: a page that died loads again then.
  void want(bool on) {
    if (on == _wanted) return;
    _wanted = on;
    _silent = 0;
    _watch?.cancel();
    _watch = on ? Timer.periodic(_tick, (_) => _listenForIt()) : null;
    if (on) _askedAgain();
  }

  // The person opened the sky, changed the look or came back to the app: a page
  // that was given up gets its tries again.
  void _askedAgain() {
    _tries = 0;
    // Not now: a widget that builds asks this.
    scheduleMicrotask(_revive);
  }

  Future<void> _cameBack() async {
    _askedAgain();
    final server = _server;
    if (server == null || !state.hasValue || await server.answers()) return;
    if (server == _server && state.hasValue) _died('its local server is gone');
  }

  // A living page polls at least every 5 s. One that is silent for 20 s of the
  // app's own time (none passes while the computer sleeps) hangs or is gone;
  // each try gives the next one twice as long.
  static const _tick = Duration(seconds: 5);

  void _listenForIt() {
    final polls = _server?.polls ?? 0;
    final expected =
        state.hasValue &&
        _inFront &&
        (_shown || !ref.read(planetariumReadyProvider));
    if (!expected || polls != _polls) {
      _polls = polls;
      _silent = 0;
    } else if (++_silent >= 4 << _tries) {
      _died('it stopped answering');
    }
  }

  static bool get _inFront => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    _ => false,
  };

  void _died(String why, {bool withItsProcess = false}) {
    if (_dead || !ref.mounted) return;
    debugPrint('SkyPage: $why');
    // Letting go of a web view does not end its page before the garbage is
    // collected, and two sky engines are too much for a phone. (On Linux the
    // next page loads over this one.)
    if (!withItsProcess) {
      state.value?.view?.loadRequest(Uri.parse('about:blank')).ignore();
    }
    _dead = true;
    _silent = 0;
    ref.read(skyPageCardProvider.notifier).set(null);
    _server?.newPage(); // the dead one takes no more commands
    _forget();
    state = const AsyncLoading(); // and lets go of its web view
    _revive();
  }

  // What went with the page: its picture, the object marked on it, the framing
  // box and a move that was not sent, which the page can tell nobody any more. A
  // plan must not be made from a box nobody sees.
  void _forget() {
    if (_move case final move?) _unsent({...move, 'why': 'page'});
    _waits(null);
    ref.read(planetariumReadyProvider.notifier).set(false);
    ref.read(planetariumSelectionProvider.notifier).set(null);
    ref.read(planFramingProvider.notifier).set(PlanFraming.none);
  }

  void _revive() {
    if (!_dead || !_wanted || !_inFront || !ref.mounted) return;
    if (_tries >= 3) {
      state = AsyncError('the planetarium page keeps failing', StackTrace.empty);
      return;
    }
    _tries++;
    _dead = false;
    state = const AsyncLoading();
    unawaited(_loadAgain());
  }

  Future<void> _loadAgain() async {
    try {
      final server = _server!;
      if (!await server.answers()) {
        final next = await server.again();
        if (!ref.mounted) return;
        _listenTo(next);
      }
      await _load();
    } catch (e, st) {
      debugPrint('SkyPage: could not load again: $e\n$st');
      _dead = true;
      if (ref.mounted) state = AsyncError(e, st);
    }
  }

  /// Makes the web view and loads the page in it, on what is known now.
  Future<void> _load() async {
    final layers = await _layers.load();
    if (!_now.containsKey('site') || !_now.containsKey('optics')) {
      final cached = planetariumSeedFrom(
        await ref.read(profileCacheServiceProvider).load(),
      );
      if (cached.site case final site?) {
        _now.putIfAbsent('site', () => siteCommandFor(site));
      }
      if (cached.optics case final optics?) {
        _now.putIfAbsent('optics', () => {'type': 'optics', ...optics});
      }
    }
    if (!ref.mounted) return;
    final server = _server!;
    final site = _now['site'];
    final optics = _now['optics'];
    final query = {
      'lat': '${site?['lat'] ?? 0}',
      'lon': '${site?['lon'] ?? 0}',
      'elev': '${site?['elev'] ?? 0}',
      'api': '${_now['api']?['url'] ?? ''}',
      // Offline framing: the page's optics fetch has no daemon to ask.
      if (optics != null) 'optics': jsonEncode(optics),
      // The saved Display toggles and Catalogs overlays; none on a first run.
      'prefs': jsonEncode(layers),
      // Per-run secret the page must echo as X-Ara-Token on the loopback
      // control channels; see StellariumServer._isAuthorized.
      'token': server.token,
      'page': '${server.newPage()}',
      // The page posts renderer telemetry back (FOV, canvas, errors).
      if (kDebugMode) 'debug': '1',
      if (ref.read(simpleModeActiveProvider)) 'bare': '1',
      'turn': '$_turn',
      'sites': '$_sites',
      // For when it can't reach the app; it puts the press in.
      'noAnswer': l10nFor(ref.read(appLocaleProvider)).skyNotSentNoAnswer('{what}'),
    };
    final url = Uri.parse('${server.baseUrl}/index.html')
        .replace(queryParameters: query);
    _up = false;
    for (final type in ['visibility', 'scopeBox', 'cover']) {
      if (_now[type] case final now?) _push(now);
    }
    // Linux: Flutter's GTK embedder can't give an embedded web view a shared GL
    // surface (flutter/flutter#88168); creating one blanks the whole app. A
    // native WebKitWebView lies over the app there instead.
    if (ownWindow) {
      _applyNight();
      unawaited(const PlanetariumOverlay().setUrl('$url'));
      state = AsyncData(SkyPage(slot: GlobalKey(debugLabel: 'the sky')));
      return;
    }
    try {
      final view = await _newView();
      if (!ref.mounted) return;
      // On screen BEFORE the load, which is not awaited: on a platform whose
      // loadRequest only completes once the platform view exists, that would be
      // a permanent loading screen.
      state = AsyncData(
        SkyPage(slot: GlobalKey(debugLabel: 'the sky'), view: view),
      );
      unawaited(view.loadRequest(url));
    } catch (e, st) {
      debugPrint('SkyPage: webview init failed: $e\n$st');
      _dead = true; // asked for again, it is tried again
      if (ref.mounted) state = AsyncError(e, st);
    }
  }

  // Minimal on purpose: webview_all notes some setters are unimplemented on
  // certain platforms, and calling one would abort the whole load.
  Future<WebViewController> _newView() async {
    final view = WebViewController();
    Future<void> set(Future<void> Function() one) async {
      try {
        await one();
      } on Object catch (e) {
        debugPrint('SkyPage: not supported here: $e');
      }
    }

    // Android's WebView starts with JavaScript off (Android tablet, 2026-09-22).
    await set(() => view.setJavaScriptMode(JavaScriptMode.unrestricted));
    // The system may kill a page it finds too large, a hidden one first. What
    // is left of it can't be used again on every platform, so a new view is.
    await set(
      () => view.setOnProcessFailed((failure) {
        // Not of a view whose page was closed: another one has its place.
        if (failure.recovery != WebViewProcessRecovery.none &&
            view == state.value?.view) {
          _died(
            'the web process ended (${failure.kind.name})',
            withItsProcess: true,
          );
        }
      }),
    );
    if (kDebugMode) {
      await set(
        () => view.setOnConsoleMessage(
          (m) => debugPrint('SkyPage console: ${m.message}'),
        ),
      );
    }
    return view;
  }

  void _said(Map<String, Object?> event) {
    switch (event['type']) {
      case 'debug':
        // The page posts its canvas size every second: print only a change.
        final line = '$event';
        if (kDebugMode && line != _lastDebugLine) debugPrint('SkyPage debug: $line');
        _lastDebugLine = line;
      case 'up':
        ref.read(skyPageCardProvider.notifier).set(null);
        _applyNight(); // its document is there to tint now
        if (_up) unawaited(_tellAll());
        _up = true;
      case 'ready':
        _tries = 0;
        ref.read(planetariumReadyProvider.notifier).set(true);
      case 'lost':
        _died('the graphics context was lost');
      // Simple Mode: the page's selection, for Sky's card and Plan's sheet.
      case 'selection':
        ref
            .read(planetariumSelectionProvider.notifier)
            .fromPage(
              event['object'],
              again: event['again'] == true,
              site: _site,
              nowUtc: ref.read(clockProvider)().toUtc(),
            );
      case 'displayPref':
        if (event['layers'] case final Map layers) {
          final chosen = {
            for (final MapEntry(:key, :value) in layers.entries)
              if (key is String && value is bool) key: value,
          };
          unawaited(
            _layers.save(chosen).then((_) async {
              if (!ref.mounted) return;
              await ref
                  .read(prefsSyncProvider)
                  .push(planetariumSyncedPref(_layers), chosen);
            }),
          );
        }
      // The framing box as the page has it (on or off, moved, dialed): the
      // Rotate camera panel reads the planned angle from here. `rotateCamera`
      // is the panel's own button in the page's Framing card.
      // Said before the page heard of a switch, it is about a box that is gone.
      case 'framing' || 'rotateCamera' when (event['turn'] ?? _turn) != _turn:
        break;
      case 'framing' || 'rotateCamera':
        ref.read(planFramingProvider.notifier).set(PlanFraming.fromEvent(event));
        if (event['type'] == 'rotateCamera') {
          ref.read(skyAtlasModeProvider.notifier).set(SkyAtlasMode.rotateCamera);
        }
      case 'card':
        final open = event['open'];
        ref
            .read(skyPageCardProvider.notifier)
            .set(open is String && open.isNotEmpty ? open : null);
      case 'imageThis' when _changedSince(event) == null:
        ref.read(skyImageThisProvider.notifier).press();
      case 'addToSequence':
        // For the look and the rig it was pressed in, as a mount move is.
        if (_changedSince(event) case final why?) {
          _unsent({...event, 'what': 'Create Run', 'why': why});
        } else {
          _toSequence.add(event);
        }
      // Simple Mode's Framing card: a mosaic's panels for its plan, also for
      // the look and the rig it was pressed in only.
      case 'addMosaic':
        final mosaic = SimpleMosaic.fromEvent(event);
        if (_changedSince(event) case final why?) {
          _unsent({
            ...event,
            'what': l10nFor(ref.read(appLocaleProvider)).skyMosaicAddPanels,
            'why': why,
          });
        } else if (mosaic != null) {
          unawaited(ref.read(simpleRunProvider.notifier).addMosaic(mosaic));
        }
      // Its Stop, which the page sends itself (#2500).
      case 'mountStop':
        _stopSent(event);
      case 'move':
        _waits(event);
      case 'moveOver' || 'moveDropped':
        if (_move?['id'] == event['id']) _waits(null);
        if (event['type'] == 'moveDropped') _unsent(event);
    }
  }

  // A failed one is worded as if the app had sent it.
  void _stopSent(Map<String, Object?> event) {
    final rig = (ref.read(savedServersProvider).value ?? const [])
        .where((s) => s.baseUrl == event['api'])
        .firstOrNull;
    final stops = ref.read(stopProvider.notifier);
    if (event['ok'] == true) {
      if (rig != null) stops.worked(StopOf.mount, rig: rig);
      return;
    }
    final to = RequestOptions(path: 'abort');
    stops.failed(
      StopOf.mount,
      () => ref.read(mountProvider.notifier).abortSlew(),
      switch (event['status']) {
        final int status => DioException.badResponse(
          statusCode: status,
          requestOptions: to,
          response: Response(
            requestOptions: to,
            statusCode: status,
            data: event['answer'],
          ),
        ),
        _ => const SocketException('no answer'),
      },
      rig: rig,
    );
  }

  // The page is told to drop a move that waits too long, and it says that it did, so
  // the person is told once. A page that reads nothing then is refused.
  void _waits(Map<String, Object?>? move) {
    _late?.cancel();
    _move = move;
    if (move == null) return;
    _pressed = ref.read(clockProvider)();
    _late = Timer(
      _longest,
      () => send({
        'type': 'late',
        'id': move['id'],
      }, key: StellariumServer.ofItsMove),
    );
  }

  // Which of the look, the rig and the site is not the one the page pressed [event] in.
  String? _changedSince(Map<String, Object?> event) {
    final api = event['api'];
    return (event['turn'] ?? _turn) != _turn
        ? 'look'
        : api != null && api != (_now['api']?['url'] ?? '')
        ? 'rig'
        : (event['sites'] ?? _sites) != _sites
        ? 'site'
        : null;
  }

  // The page asks before it unparks a mount and again before it moves it. It may have
  // slept, or not have read yet what changed here. Refused, it tells why itself; for
  // nothing (`''`) after an Emergency Stop, which took the move away.
  String? _refuses(Map<String, Object?> event) {
    final type = event['type'];
    if (type != 'unparkNow' && type != 'moveNow') return null;
    final move = _move;
    if (move == null || move['id'] != event['id']) return '';
    // On the clock: no timer runs while the device sleeps.
    final waited = ref.read(clockProvider)().difference(_pressed);
    final why =
        _changedSince(move) ??
        (waited.isNegative || waited > _longest ? 'late' : null);
    // After its unpark the move still waits.
    if (type == 'moveNow' || why != null) _waits(null);
    return why;
  }

  void _unsent(Map<String, Object?> event) => ref
      .read(skyUnsentProvider.notifier)
      .set((
        what: ['what', 'name'].map((k) => event[k] ?? '').join(' ').trim(),
        why: '${event['why']}',
      ));

  /// The page loaded itself again (Linux, after a crash) on the URL it first
  /// had: everything that changed since is said once more.
  Future<void> _tellAll() async {
    _forget();
    _now.values.forEach(_push);
    send({'type': 'prefs', 'prefs': await _layers.load()});
  }

  /// #1644: the layers another device chose, for the open page too.
  Future<void> syncLayers() async {
    final before = await _layers.load();
    if (!ref.mounted) return;
    final synced = await ref
        .read(prefsSyncProvider)
        .reconcile(planetariumSyncedPref(_layers));
    if (synced == null || mapEquals(before, {...before, ...synced})) return;
    send({'type': 'prefs', 'prefs': synced});
  }

  // Flutter can't paint over a native web view, so a red layer goes into the
  // page instead; on Linux the native side does the same.
  void _applyNight() {
    final on = ref.read(nightModeProvider).value ?? false;
    if (ownWindow) {
      unawaited(const PlanetariumOverlay().setNightMode(on));
      return;
    }
    state.value?.view?.runJavaScript(on ? _tint : _noTint).ignore();
  }

  static const _tint = '''
    ;(function(){
      if(document.getElementById('ara-night')) return;
      var el=document.createElement('div'); el.id='ara-night';
      el.style.cssText='position:fixed;inset:0;pointer-events:none;z-index:2147483647;mix-blend-mode:multiply;background:rgba(255,0,0,0.35);';
      document.body.appendChild(el);
    })();
  ''';
  static const _noTint = '''
    ;(function(){var el=document.getElementById('ara-night'); if(el) el.remove();})();
  ''';
}

class _OnResume with WidgetsBindingObserver {
  _OnResume(this.then);
  final VoidCallback then;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) then();
  }
}

final skyPageProvider = NotifierProvider<SkyPageNotifier, AsyncValue<SkyPage>>(
  SkyPageNotifier.new,
);

/// A button of the sky page that was pressed and not carried out: its caption
/// with the object, and what came first ('look', 'rig', 'site', 'late': it waited too
/// long, or 'page': that failed).
typedef SkyUnsent = ({String what, String why});

/// Held until a look shows it (`StellariumView`): the page has no message that is
/// seen in every look, and there may be no look open.
class SkyUnsentNotifier extends Notifier<SkyUnsent?> {
  @override
  SkyUnsent? build() => null;
  void set(SkyUnsent? unsent) => state = unsent;
}

final skyUnsentProvider = NotifierProvider<SkyUnsentNotifier, SkyUnsent?>(
  SkyUnsentNotifier.new,
);

/// The page's command for the observer's place.
Map<String, Object?> siteCommandFor(SiteLocation site) => {
  'type': 'site',
  'lat': site.latitudeDeg,
  'lon': site.longitudeDeg,
  'elev': site.elevationM,
};
