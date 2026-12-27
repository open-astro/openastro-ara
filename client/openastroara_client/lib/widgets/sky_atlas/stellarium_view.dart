import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/dso_catalog_service.dart';
import '../../state/rotation/rotation_assist_state.dart';
import '../../state/sky_atlas/dso_catalog_state.dart';
import '../../state/client_settings_state.dart';
import '../../state/sequencer/create_imaging_run.dart';
import '../../state/settings/loaded_section.dart';
import '../../state/settings/optics_settings_state.dart';
import '../../state/settings/site_settings_state.dart';
import '../../state/sky_atlas/sky_atlas_state.dart';
import '../../state/sky_atlas/sky_page_state.dart';
import '../../state/sky_atlas/target_resolve_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/imaging_regions.dart';
import '../../util/planetarium_seed.dart';
import '../../util/gps_site_fill.dart' show clientPlatform, isTouchPlatform;
import '../../l10n/l10n.dart';
import '../../util/search_route.dart';
import 'custom_target_dialog.dart';
import 'planetarium_search_listener.dart';
import 'rotation_assist_panel.dart';
import 'sky_slot.dart';
import 'tonight_sky_panel.dart';
import '../../state/simple_messages_state.dart';

/// §36 Planetarium — the embedded Stellarium Web Engine (AGPL; see
/// `assets/stellarium/LICENSE-AGPL-3.0.txt`), rendered in the platform's **native
/// webview**. macOS/iOS (WKWebView), Android (WebView) and Windows (WebView2)
/// embed via `webview_all`.
/// Linux uses a **native GTK overlay** instead (`LinuxPlanetariumOverlay` +
/// `linux/runner/planetarium_overlay.cc`): a real `WebKitWebView` composited over
/// `FlView`, because `webview_all`'s texture-based platform view blanks the whole
/// app on Flutter's GTK embedder (flutter/flutter#88168). The page is **self-driven**:
/// it sets its observer, runs its own on-screen controls and talks to the daemon
/// API. There is deliberately no Dart→page JS bridge — Flutter↔page traffic goes
/// over the loopback server.
///
/// The page is the app's, one for both looks ([skyPageProvider], drawn by
/// [TheSky]); this widget is what one look puts around it.
///
/// Two pieces of Flutter chrome wrap the renderer: a top search bar, and the
/// docked **Tonight's Sky** panel. The "Tonight's Sky" button toggles
/// `skyAtlasModeProvider`; in `tonightsSky` mode the [TonightSkyPanel] docks on
/// the right while the planetarium stays in an `Expanded` (its rect shrinks and
/// the native-overlay bounds recompute through the existing bounds logic). The
/// panel occupies its own rect beside the webview — never overlaid on it —
/// because the native webview composites ABOVE Flutter, so an overlaid panel
/// wouldn't reliably paint (platform-view occlusion). Panel→page actions (the
/// recentre button) ride [planetariumCommandProvider] over the loopback server,
/// since there is no Dart→page JS bridge.
class StellariumView extends ConsumerStatefulWidget {
  const StellariumView({super.key, this.bare = false});

  /// Sky only: no search bar, docked panels or in-page controls. Simple Mode
  /// shows it behind its own panels, which would otherwise collide with them.
  final bool bare;

  @override
  ConsumerState<StellariumView> createState() => _StellariumViewState();
}

class _StellariumViewState extends ConsumerState<StellariumView> {
  late final _page = ref.read(skyPageProvider.notifier);
  late final StreamSubscription<Map<String, Object?>> _toSequence;
  late final List<ProviderSubscription<Object?>> _rig;
  final _searchCtrl = TextEditingController();

  /// The targets on their way to the rig. While a run starts that takes
  /// seconds, and the page's button can be pressed again before it is over.
  final _adding = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_page.start());
    _toSequence = _page.toSequence.listen(_addToSequence);
    // What the page shows follows the app while a look is open. Each is said
    // once, so opening the other look says nothing new.
    //
    // Where the rig stands also while the sky is put away (a listener
    // of [ref] waits then), so that the sky does not jump when it shows.
    final app = ProviderScope.containerOf(context, listen: false);
    _rig = [
      // Its site and optics, or this device's copy of them offline; an edit
      // in Options at once (the page asks the rig too, only slowly).
      app.listen<LoadedSection<SiteSettings>>(siteSettingsProvider, (_, next) {
        final site = planetariumSiteFor(null, next.value);
        if (site != null) _page.tell(siteCommandFor(site));
      }, fireImmediately: true),
      app.listen<LoadedSection<OpticsSettings>>(opticsSettingsProvider, (
        _,
        next,
      ) {
        // Loaded and not set up, it is said too: the last profile's box goes.
        if (next.value case final optics?) {
          _page.tell({'type': 'optics', ...?planetariumOpticsFor(optics)});
        }
      }, fireImmediately: true),
      app.listen<SkyUnsent?>(skyUnsentProvider, (_, unsent) {
        // A frame late: the look may be opening, or on its way out.
        if (unsent != null) scheduleMicrotask(_tellUnsent);
      }, fireImmediately: true),
    ];
    // The by-hand rotation readout: every solve becomes the amber scope box on
    // the sky beside the planned framing (ASIAIR's blue-on-red idea); the box
    // clears when the readout stops.
    ref.listenManual(rotationAssistProvider, (_, next) {
      _page.tell(scopeBoxCommandFor(next.status));
    }, fireImmediately: true);
    ref.listenManual(clientSettingsProvider, (_, next) {
      if (next.hasValue) unawaited(_page.syncLayers());
    }, fireImmediately: true);
    // Forward panel→page commands (e.g. the recentre button's `goto`) over the
    // loopback server — the only Dart→page channel the native webview has.
    ref.listenManual(planetariumCommandProvider, (_, cmd) {
      if (cmd == null) return;
      _page.send(cmd);
      // Consume it: clear the bus so a later reader can't mistake this already-
      // forwarded command for a fresh one. (updateShouldNotify ignores the null,
      // so clear() doesn't re-wake this listener.)
      ref.read(planetariumCommandProvider.notifier).clear();
    });
  }

  @override
  void dispose() {
    for (final s in _rig) {
      s.close();
    }
    unawaited(_toSequence.cancel());
    _searchCtrl.dispose();
    super.dispose();
  }

  void _tellUnsent() {
    if (!mounted) return;
    final unsent = ref.read(skyUnsentProvider);
    if (unsent == null) return;
    ref.read(skyUnsentProvider.notifier).set(null);
    final l10n = context.l10n;
    userNotifier(context)(switch (unsent.why) {
      'look' => l10n.skyNotSentLook(unsent.what),
      'rig' => l10n.skyNotSentRig(unsent.what),
      'site' => l10n.skyNotSentSite(unsent.what),
      'late' => l10n.skyNotSentLate(unsent.what),
      _ => l10n.skyNotSentPage(unsent.what),
    }, refused: true);
  }

  // The framing card's "Create Run": the page owns the framing geometry but not
  // the daemon's NINA sequence DOM, so it hands the target's coordinates here
  // and we build + create the sequence with the shared Dart builder.
  Future<void> _addToSequence(Map<String, Object?> event) async {
    final raDeg = (event['raDeg'] as num?)?.toDouble();
    final decDeg = (event['decDeg'] as num?)?.toDouble();
    if (raDeg == null || decDeg == null) return;
    final name = (event['name'] as String?)?.trim();
    final targetName = (name == null || name.isEmpty) ? 'Target' : name;
    // §36/§38 — a DIALED framing position angle rides into the run as a
    // Center and Rotate at that angle (the rotate half executes since #806).
    // The dial's untouched default (0°) keeps the plain slew, which the
    // daemon centres when Settings → Plate Solving → "Center target after
    // slew" is on (#1446): 0° almost always means "I didn't rotate", not
    // "hold exactly 0°" — a deliberate 0° can still add Center and Rotate in
    // the sequence editor.
    final rotationDeg = (event['rotationDeg'] as num?)?.toDouble();
    // Mosaic framing: the page sends the per-panel J2000 centres it drew
    // (row-major) — one target block per panel rides into the run.
    final mosaicPanels = <({double raDeg, double decDeg})>[
      if (event['panels'] case final List<Object?> rawPanels)
        for (final p in rawPanels)
          if (p is Map && p['raDeg'] is num && p['decDeg'] is num)
            (
              raDeg: (p['raDeg'] as num).toDouble(),
              decDeg: (p['decDeg'] as num).toDouble(),
            ),
    ];
    final isMosaic = mosaicPanels.length > 1;
    // §47 / #1146 — the grid behind the panels, for the mosaic project record.
    final cols = (event['cols'] as num?)?.toInt();
    final rows = (event['rows'] as num?)?.toInt();
    final mosaicGrid = isMosaic && cols != null && rows != null && cols * rows == mosaicPanels.length
        ? (
            cols: cols,
            rows: rows,
            overlapPercent: ((event['overlapPercent'] as num?) ?? 0).toDouble(),
          )
        : null;
    // A mosaic's panels only tile correctly when each slew is plate-solved to
    // the drawn grid, so mosaics ALWAYS carry the position angle (0° included)
    // and get Center and Rotate; a single frame keeps the old rule — a dialed
    // angle upgrades the slew, the untouched 0° default stays a plain slew.
    final positionAngleDeg = isMosaic
        ? (rotationDeg ?? 0)
        : (rotationDeg != null && rotationDeg != 0)
        ? rotationDeg
        : null;

    // The page event arrives on a stream that can outlive this State (the
    // subscription is cancelled in dispose, but an event already in flight
    // still lands); an inherited lookup on a defunct element throws into the
    // stream as an uncaught async error (#1111).
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    // The same target again would be imaged twice; another one goes its way.
    if (!_adding.add(targetName)) return;
    ImagingRunResult? result;
    try {
      // A full imaging run (cool/unpark/track/slew/AF + exposure loop from the
      // user's Imaging Defaults), selected + brought up in the Run tab — or,
      // with a sequence already open, this target appended to it.
      result = await createImagingRun(
        ref,
        raDeg: raDeg,
        decDeg: decDeg,
        targetName: targetName,
        positionAngleDeg: positionAngleDeg,
        mosaicPanels: mosaicPanels,
        mosaicGrid: mosaicGrid,
      );
    } catch (e, st) {
      debugPrint('[planning] framing create-run failed: $e\n$st');
      if (mounted) {
        showImagingRunFeedback(messenger, targetName: targetName, error: e);
      }
      return;
    } finally {
      _adding.remove(targetName);
    }
    if (!mounted) return;
    showImagingRunFeedback(messenger, targetName: targetName, result: result);
  }

  Future<void> _submitSearch() async {
    final q = _searchCtrl.text.trim();
    if (q.isEmpty) return;
    // The decision is pure and unit-tested (routeSearch). In short: a pasted
    // position opens the coordinate entry (#1267 item 1); our planning
    // catalogs resolve first (the Stellarium engine only knows its own
    // built-in names, so Sh2/LDN/Barnard/vdB/Abell/Arp designations and
    // OpenNGC common names must hit the local mirror, and the curated
    // imaging-regions layer rides on top); a solar-system name goes to the
    // engine's own search at once (a moving body has no J2000 position to
    // resolve); anything else asks the daemon (#1267): its offline index
    // knows every identifier HYG and OpenNGC carry ("AB Cas", "HIP 12235",
    // "M 31"), a miss goes to Simbad through the daemon and is cached there,
    // so a name resolved at home still answers at the dark site. A resolved
    // name the bundle already lists is that row (a goto, #1267 item 4); any
    // other resolved name opens the target dialog filled in (frame it, add
    // it to the plan);
    // a miss falls through to the engine search as before, with the daemon's
    // reason shown when the name needs internet, so an offline miss is not a
    // spinner.
    // The FULL bundled set (no magnitude cull) — a 15th-magnitude WR star or
    // a faint Arp galaxy is exactly what someone types into a search box.
    // A hit's goto carries the object's NAME (planetariumSearchCommand):
    // the page's framing target keeps whatever name it had when a goto
    // brings none, so Create Run after "select the Moon, type NGC 7000"
    // used to build a run called "Moon" at NGC 7000.
    final catalog = ref.read(bundledCatalogProvider).value ??
        ref.read(dsoCatalogProvider).value ??
        const <PlanningDso>[];
    final route = routeSearch(applyImagingRegions(catalog), q);
    switch (route.kind) {
      case SearchRouteKind.coordinates:
        // Simple Mode takes them in its plan sheet before they come here.
        if (widget.bare) return;
        await showCustomTargetDialog(context, initialText: q);
      case SearchRouteKind.catalog:
      case SearchRouteKind.engine:
        _page.send(searchCommandFor(route.command!, bare: widget.bare));
      case SearchRouteKind.resolve:
        final api = ref.read(targetResolveApiProvider);
        if (api == null) {
          _page.send(searchCommandFor(route.command!, bare: widget.bare));
          return;
        }
        final notify = userNotifier(context);
        final r = await api.resolve(q);
        if (!mounted) return;
        // A resolved object the bundle already lists is that row (#1267
        // item 4), not a second nameless position beside it.
        if (routeResolved(applyImagingRegions(catalog), r) case final goto?) {
          _page.send(searchCommandFor(goto, bare: widget.bare));
          return;
        }
        if (r.resolved) {
          // Simple Mode: centre the sky on it, no dialog.
          final goto = widget.bare ? resolvedGoto(r) : null;
          if (goto != null) {
            _page.send(searchCommandFor(goto, bare: widget.bare));
            return;
          }
          await showCustomTargetDialog(context, resolved: r);
          return;
        }
        _page.send(searchCommandFor(route.command!, bare: widget.bare));
        final m = searchFallbackMessage(r);
        if (m != null) notify(m, error: true, snackBarRed: false);
    }
  }

  // Show/hide the docked Tonight's Sky panel by flipping the shared mode. We do
  // NOT also fire the in-page `{'type':'tonight'}` command: that opens the page's
  // OWN Tonight drawer, which would duplicate the Flutter panel — the docked
  // panel is now the Tonight's Sky UI on every platform.
  void _toggleTonight() => ref.read(skyAtlasModeProvider.notifier).toggle();

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(skyAtlasModeProvider);
    final tonightOpen = mode == SkyAtlasMode.tonightsSky;
    final rotateOpen = mode == SkyAtlasMode.rotateCamera;

    const planetarium = Expanded(child: TheSky());

    // A search typed in Simple Mode Plan's sheet runs through this view's
    // own search, as if typed in its search bar; a page that is still loading
    // finds it waiting.
    Widget searchable(Widget view) => PlanetariumSearchListener(
      onSearch: (q) {
        _searchCtrl.text = q;
        unawaited(_submitSearch());
      },
      child: view,
    );
    if (widget.bare) {
      return searchable(
        const ColoredBox(
          color: AraColors.bgPrimary,
          child: Column(children: [planetarium]),
        ),
      );
    }
    return searchable(ColoredBox(
      color: AraColors.bgPrimary,
      child: Column(
        children: [
          // The search bar drives the page over the loopback command channel, so
          // it works for the embedded webview AND the Linux native overlay page.
          PlanetariumSearchBar(
            controller: _searchCtrl,
            onSubmit: _submitSearch,
            onCoordinates: () => showCustomTargetDialog(context),
            onTonight: _toggleTonight,
            tonightOpen: tonightOpen,
            onRotate: () =>
                ref.read(skyAtlasModeProvider.notifier).toggleRotateCamera(),
            rotateOpen: rotateOpen,
            // Touch platforms get on-screen zoom (see isTouchPlatform).
            onZoom: isTouchPlatform(clientPlatform)
                ? (factor) => _page.send({'type': 'zoom', 'factor': factor})
                : null,
          ),
          // Side-by-side: the planetarium keeps its Expanded (so its bounds
          // shrink and the native overlay recomputes) and the panel docks at a
          // fixed width on the right — its own rect, occlusion-safe.
          Expanded(
            child: Row(
              children: [
                planetarium,
                if (tonightOpen)
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(left: BorderSide(color: AraColors.border)),
                    ),
                    child: TonightSkyPanel(),
                  ),
                // The by-hand rotation readout against the framing on the sky
                // (rigs without a rotator). Its own rect beside the webview,
                // like Tonight's Sky — never overlaid on the native view.
                if (rotateOpen)
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(left: BorderSide(color: AraColors.border)),
                    ),
                    child: RotationAssistPanel(),
                  ),
              ],
            ),
          ),
        ],
      ),
    ));
  }
}

/// Thin top bar over the planetarium: a universal search field + a Tonight's Sky
/// toggle. The field is Flutter (so the keyboard works); submitting it hands the
/// query to the page via the loopback command channel. Public so the zoom row
/// (touch platforms only) can be widget-tested without a webview (#1198).
class PlanetariumSearchBar extends StatelessWidget {
  final TextEditingController controller;
  final VoidCallback onSubmit;
  // Opens the RA/Dec entry (a typed target with a J2000/JNow choice).
  final VoidCallback onCoordinates;
  final VoidCallback onTonight;
  // Highlights the toggle while the docked panel is open.
  final bool tonightOpen;
  final VoidCallback onRotate;
  final bool rotateOpen;
  // Present only on touch platforms: factor < 1 zooms in, > 1 out, 0 resets.
  final void Function(double factor)? onZoom;

  const PlanetariumSearchBar({
    super.key,
    required this.controller,
    required this.onSubmit,
    required this.onCoordinates,
    required this.onTonight,
    required this.tonightOpen,
    required this.onRotate,
    required this.rotateOpen,
    this.onZoom,
  });

  // Below this width (iPad portrait, #1554) the two labelled toggles drop to
  // icon-only buttons so the search field keeps room for its hint.
  static const double _compactBelow = 900;

  static Widget _toggle({
    required bool compact,
    required bool open,
    Key? key,
    required VoidCallback onPressed,
    required IconData openIcon,
    required IconData closedIcon,
    required String label,
  }) {
    final icon = Icon(open ? openIcon : closedIcon, size: 16);
    if (compact) {
      return Tooltip(
        message: label,
        child: open
            ? IconButton.filled(key: key, onPressed: onPressed, icon: icon)
            : IconButton.outlined(key: key, onPressed: onPressed, icon: icon),
      );
    }
    final text = Text(label);
    return open
        ? FilledButton.icon(
            key: key,
            onPressed: onPressed,
            icon: icon,
            label: text,
          )
        : OutlinedButton.icon(
            key: key,
            onPressed: onPressed,
            icon: icon,
            label: text,
          );
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < _compactBelow;
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: const BoxDecoration(
        color: AraColors.bgPanel,
        border: Border(bottom: BorderSide(color: AraColors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => onSubmit(),
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 18),
                hintText:
                    'Search — M42, NGC 7000, Vega, Jupiter, 05:35 -05:23…',
                hintStyle: const TextStyle(
                  fontSize: 13,
                  color: AraColors.textSecondary,
                ),
                filled: true,
                fillColor: AraColors.bgPrimary,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 8,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(6),
                  borderSide: const BorderSide(color: AraColors.border),
                ),
                suffixIcon: IconButton(
                  tooltip: 'Go',
                  icon: const Icon(Icons.arrow_forward, size: 18),
                  onPressed: onSubmit,
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: context.l10n.coordOpen,
            icon: const Icon(Icons.add_location_alt_outlined, size: 20),
            onPressed: onCoordinates,
          ),
          if (onZoom case final zoom?) ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Zoom in',
              icon: const Icon(Icons.zoom_in, size: 20),
              onPressed: () => zoom(0.6),
            ),
            IconButton(
              tooltip: 'Zoom out',
              icon: const Icon(Icons.zoom_out, size: 20),
              onPressed: () => zoom(1 / 0.6),
            ),
            IconButton(
              tooltip: 'Reset view',
              icon: const Icon(Icons.center_focus_weak, size: 20),
              onPressed: () => zoom(0),
            ),
          ],
          const SizedBox(width: 8),
          // Rotate camera by hand: the plate-solve readout docked beside the
          // sky, measured against the framing dial.
          _toggle(
            compact: compact,
            open: rotateOpen,
            key: const Key('planning-rotate-toggle'),
            onPressed: onRotate,
            openIcon: Icons.rotate_90_degrees_ccw,
            closedIcon: Icons.rotate_90_degrees_ccw_outlined,
            label: context.l10n.planRotateCamera,
          ),
          const SizedBox(width: 8),
          // A filled (vs outlined) button when the panel is open, so the toggle
          // reads its own state at a glance.
          _toggle(
            compact: compact,
            open: tonightOpen,
            onPressed: onTonight,
            openIcon: Icons.nights_stay,
            closedIcon: Icons.nights_stay_outlined,
            label: context.l10n.tonightSkyTitle,
          ),
        ],
      ),
    );
  }
}
