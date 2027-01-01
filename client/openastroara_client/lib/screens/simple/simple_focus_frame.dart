import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/focus/bahtinov_focus_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/focus/bahtinov_focus_card.dart' show BahtinovPicture;
import '../../widgets/imaging/picture_badge.dart';

/// The screen-filling frame a Screen shows from its own camera: a pinch or the
/// mouse wheel zooms it, a drag then moves it.
Widget simpleScreenFrame(Uint8List bytes) => InteractiveViewer(
  key: const Key('simple-focus-frame'),
  minScale: 1,
  maxScale: _maxZoom,
  child: Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true),
);

const double _maxZoom = 8;

/// How far the Bahtinov mask's picture is zoomed: the panel's buttons set it,
/// and it follows a pinch.
class SimpleMaskZoom extends Notifier<double> {
  @override
  double build() => 1;
  void set(double zoom) => state = zoom;
}

final simpleMaskZoomProvider = NotifierProvider<SimpleMaskZoom, double>(
  SimpleMaskZoom.new,
);

/// Whether a tap on the picture below picks a star. Not with the controls
/// hidden or a device window open: it brings back or closes those. A pinch or
/// the wheel zooms all the same.
class SimpleStarTaps extends InheritedWidget {
  const SimpleStarTaps({super.key, required this.on, required super.child});

  final bool on;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SimpleStarTaps>()?.on ?? true;

  @override
  bool updateShouldNotify(SimpleStarTaps oldWidget) => on != oldWidget.on;
}

/// The Bahtinov mask's picture, its fitted spikes drawn on it, filling the
/// screen: a tap picks the star to measure, as in the full UI's card.
class SimpleMaskFrame extends ConsumerStatefulWidget {
  const SimpleMaskFrame({super.key});

  @override
  ConsumerState<SimpleMaskFrame> createState() => _SimpleMaskFrameState();
}

class _SimpleMaskFrameState extends ConsumerState<SimpleMaskFrame> {
  final _view = TransformationController();
  Size? _box;

  double get _zoom => _view.value.getMaxScaleOnAxis();

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  /// [zoom] about the middle, where the picked star sits.
  void _apply(double zoom) {
    final box = _box;
    if (box == null || (_zoom - zoom).abs() < 0.01) return;
    _view.value = Matrix4.identity()
      ..translateByDouble(
        box.width / 2 * (1 - zoom),
        box.height / 2 * (1 - zoom),
        0,
        1,
      )
      ..scaleByDouble(zoom, zoom, 1, 1);
  }

  @override
  Widget build(BuildContext context) {
    final live = ref.watch(bahtinovFocusProvider);
    final status = live.status;
    ref.listen(simpleMaskZoomProvider, (_, zoom) => _apply(zoom));
    // A star picked or let go is another picture: it opens whole.
    ref.listen(
      bahtinovFocusProvider.select((l) => l.status.frameCrop == null),
      (_, _) => ref.read(simpleMaskZoomProvider.notifier).set(1),
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (_box != box.biggest) {
          _box = box.biggest;
          _view.value = Matrix4.identity();
          _apply(ref.read(simpleMaskZoomProvider));
        }
        return InteractiveViewer(
          transformationController: _view,
          minScale: 1,
          maxScale: _maxZoom,
          onInteractionEnd: (_) =>
              ref.read(simpleMaskZoomProvider.notifier).set(_zoom),
          child: BahtinovPicture(
            frame: live.frame!,
            overlay: live.overlay,
            offsetPx: status.latest?.offsetPx,
            frameWidth: status.frameWidth,
            frameHeight: status.frameHeight,
            crop: status.frameCrop,
            onPick: status.active && SimpleStarTaps.of(context)
                ? (x, y) => unawaited(
                    ref.read(bahtinovFocusProvider.notifier).pick(x, y),
                  )
                : null,
          ),
        );
      },
    );
  }
}

/// What a tap on the picture does, at its foot; nothing while it picks no star,
/// unless the picture is an old one.
class SimpleFrameHint extends StatelessWidget {
  const SimpleFrameHint(this.text, {super.key, this.last = false});

  final String text;

  /// The picture is an old one: LAST stands here, as the strip at the top lies
  /// over the picture's corner.
  final bool last;

  @override
  Widget build(BuildContext context) {
    if (!last && !SimpleStarTaps.of(context)) return const SizedBox.shrink();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AraColors.overlayScrim,
        borderRadius: BorderRadius.circular(AraRadius.container),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AraSpace.s12,
          vertical: AraSpace.s8,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: AraSpace.s4,
          children: [
            if (last) const PictureBadge(live: false),
            Text(text, textAlign: TextAlign.center, style: kSimpleText),
          ],
        ),
      ),
    );
  }
}
