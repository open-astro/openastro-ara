import 'dart:async';

import 'package:flutter/foundation.dart' show Factory;
import 'package:flutter/gestures.dart'
    show EagerGestureRecognizer, OneSequenceGestureRecognizer;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_all/webview_all.dart' show WebViewWidget;

import '../../state/sky_atlas/planetarium_selection_state.dart';
import '../../state/sky_atlas/sky_page_state.dart';
import '../../theme/ara_colors.dart';
import '../adaptive_controls.dart';
import 'linux_planetarium_overlay.dart';
import 'planetarium_shown_listener.dart';

/// A place in the app for the sky, which is always in exactly one: the Sky Map
/// of Simple Mode, the Planning tab of the full UI, or under the launch screens
/// ([ParkedSky]). What is not [shown] stays loaded and draws nothing.
///
/// One exception: until the sky has drawn for the first time it is painted
/// where it stands, under a cover. Most web views draw nothing while they are
/// not painted, so the first look at the sky would be one at its stars
/// filling in.
class SkySlot extends ConsumerStatefulWidget {
  const SkySlot({
    super.key,
    required this.shown,
    bool? wanted,
    required this.child,
  }) : wanted = wanted ?? shown;

  final bool shown;

  /// Somebody asked for the sky, [shown] already or not.
  final bool wanted;
  final Widget child;

  @override
  ConsumerState<SkySlot> createState() => _SkySlotState();
}

class _SkySlotState extends ConsumerState<SkySlot> {
  @override
  void initState() {
    super.initState();
    ref.read(skyPageProvider.notifier).want(widget.wanted);
  }

  @override
  void didUpdateWidget(SkySlot old) {
    super.didUpdateWidget(old);
    ref.read(skyPageProvider.notifier).want(widget.wanted);
  }

  @override
  Widget build(BuildContext context) {
    final shown = widget.shown;
    final warming =
        !shown &&
        ref.watch(skyPageProvider.select((p) => p.hasValue)) &&
        !ref.watch(planetariumReadyProvider);
    return Stack(
      fit: StackFit.expand,
      children: [
        TickerMode(
          enabled: shown,
          child: Offstage(
            offstage: !shown && !warming,
            child: ExcludeFocus(
              excluding: !shown,
              child: ExcludeSemantics(
                excluding: !shown,
                child: IgnorePointer(ignoring: !shown, child: widget.child),
              ),
            ),
          ),
        ),
        if (warming) const ColoredBox(color: AraColors.bgPrimary),
      ],
    );
  }
}

/// The page itself. Its key moves the native view between the looks in the one
/// frame in which they change, so nothing of it is made again.
class TheSky extends ConsumerStatefulWidget {
  const TheSky({super.key});

  @override
  ConsumerState<TheSky> createState() => _TheSkyState();
}

class _TheSkyState extends ConsumerState<TheSky> {
  // Not ref.watch, which waits while the tickers are off: a page that comes or
  // goes while it is put away does so now.
  late final ProviderSubscription<AsyncValue<SkyPage>> _page;

  @override
  void initState() {
    super.initState();
    _page = ProviderScope.containerOf(
      context,
      listen: false,
    ).listen(skyPageProvider, (_, _) => setState(() {}));
  }

  @override
  void dispose() {
    _page.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (_page.read()) {
    AsyncData(value: final page) => KeyedSubtree(
      key: page.slot,
      child: PlanetariumShownListener(
        onChanged: ref.read(skyPageProvider.notifier).shown,
        child: page.view == null
            ? const LinuxPlanetariumOverlay()
            : WebViewWidget(
                controller: page.view!,
                // Claim every gesture inside the sky rect. With the default
                // empty set the platform view only receives touches no Flutter
                // recognizer wanted, and on a tablet that made the two-finger
                // pinch unreliable (Android, 2026-09-22). Desktop mouse and
                // trackpad input is unaffected.
                gestureRecognizers:
                    const <Factory<OneSequenceGestureRecognizer>>{
                      Factory<OneSequenceGestureRecognizer>(
                        EagerGestureRecognizer.new,
                      ),
                    },
              ),
      ),
    ),
    AsyncError() => const _Unavailable(),
    _ => const ColoredBox(
      color: AraColors.bgPrimary,
      child: Center(child: AdaptiveProgressIndicator()),
    ),
  };
}

/// The sky under the launch screens: it starts to load once the first of them
/// has drawn, so it is there when a look opens.
class ParkedSky extends ConsumerStatefulWidget {
  const ParkedSky({super.key});

  @override
  ConsumerState<ParkedSky> createState() => _ParkedSkyState();
}

class _ParkedSkyState extends ConsumerState<ParkedSky> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(skyPageProvider.notifier).start());
    });
  }

  @override
  Widget build(BuildContext context) =>
      ref.watch(skyPageProvider.select((p) => p.hasValue))
      ? const SkySlot(shown: false, child: TheSky())
      : const SizedBox.shrink();
}

class _Unavailable extends StatelessWidget {
  const _Unavailable();

  @override
  Widget build(BuildContext context) => Container(
    color: AraColors.bgPrimary,
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.public_off, size: 96, color: AraColors.textDisabled),
          const SizedBox(height: 12),
          Text(
            'Planetarium unavailable',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              'The embedded planetarium renderer could not start on this host. '
              'Leave the sky and open it again; if it persists, check that a system WebView is available.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: AraColors.textSecondary),
            ),
          ),
        ],
      ),
    ),
  );
}
