import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../services/target_preview_service.dart';
import '../../services/tonight_sky_api.dart';
import '../../state/album/album_art.dart';
import '../../state/sky_atlas/dso_catalog_state.dart';
import '../../state/sky_atlas/planetarium_selection_state.dart';
import '../../state/sky_atlas/target_preview_state.dart';
import '../../theme/ara_colors.dart';
import '../../util/mosaic_geometry.dart';
import '../../util/search_route.dart' show isSolarSystemName;
import '../adaptive_controls.dart';

/// A landscape DSS2 cutout of [object] — what it actually looks like —
/// filling whatever width it is given (sensor-ish 1.6:1 aspect), with the
/// camera's single frame drawn over it when [frameFovArcmin] is known, turned
/// by [rotationDeg]. Tap to enlarge. Serves the disk cache first; on a dark
/// site with no internet an uncached target shows a quiet "no preview
/// cached" tile rather than an error. Never a gate on anything.
class TargetPreview extends ConsumerWidget {
  final TonightSkyObject object;

  /// The camera's single-frame FOV (width, height arcmin) to draw as a box
  /// over the field, rotated by [rotationDeg]: the camera's up axis in
  /// degrees east of north, the planetarium dial's meaning (#2150). Null = no
  /// box, and the field is sized to the object alone.
  final (double, double)? frameFovArcmin;
  final double rotationDeg;

  /// Mosaic grid to draw instead of a single frame (1×1 = one frame).
  final MosaicGrid mosaic;

  /// Where the frame is aimed: tangent-plane offset from the object in
  /// arcmin (+east, +north). Drag the preview to change it via [onAim], by
  /// finger after a long press (#2465); without [onAim] the frame stays on the
  /// object.
  final (double, double) aimOffsetArcmin;
  final ValueChanged<(double, double)>? onAim;
  const TargetPreview({
    super.key,
    required this.object,
    this.frameFovArcmin,
    this.rotationDeg = 0,
    this.mosaic = singleFrame,
    this.aimOffsetArcmin = (0.0, 0.0),
    this.onAim,
  });

  /// The footprint the field must hold: the whole grid, not one panel.
  (double, double)? get _footprintArcmin => frameFovArcmin == null
      ? null
      : mosaicExtentArcmin(frameFovArcmin!, mosaic);

  double get _fieldDeg =>
      TargetPreviewService.fieldDegFor(object.sizeMajArcmin, _footprintArcmin);

  TargetPreviewKey get _key => (
        id: object.id,
        raDeg: object.raDeg,
        decDeg: object.decDeg,
        fieldDeg: _fieldDeg,
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preview = ref.watch(targetPreviewProvider(_key));
    final fieldDeg = _fieldDeg;
    final label = '${object.name} preview, ${fieldDeg.toStringAsFixed(1)}° field';
    final canAim = onAim != null && frameFovArcmin != null;
    final Widget tile = preview.when(
      loading: () => const Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: AdaptiveProgressIndicator(strokeWidth: 2),
        ),
      ),
      error: (_, _) => _NoPreview(aims: canAim),
      data: (bytes) => bytes == null
          ? _NoPreview(aims: canAim)
          : Image.memory(
              bytes,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              semanticLabel: label,
            ),
    );
    final bytes = preview.hasValue ? preview.value : null;
    return Semantics(
      label: label,
      button: bytes != null,
      hint: canAim ? context.l10n.targetPreviewHoldToAim : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: bytes != null ? () => _enlarge(context, bytes) : null,
        child: LayoutBuilder(builder: (context, constraints) {
          final pxPerArcmin = constraints.maxWidth / (fieldDeg * 60);
          // Dragging moves the FRAME across the fixed field: screen right is
          // west (east-left survey), screen down is south, so both axes
          // invert into the +east/+north tangent-plane offset.
          return _AimDrag(
            onDrag: canAim
                ? (d) => onAim!((
                      aimOffsetArcmin.$1 - d.dx / pxPerArcmin,
                      aimOffsetArcmin.$2 - d.dy / pxPerArcmin,
                    ))
                : null,
            child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: AspectRatio(
            aspectRatio: TargetPreviewService.aspect,
            child: ColoredBox(
              color: AraColors.imageBackdrop,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  tile,
                  if (frameFovArcmin != null)
                    IgnorePointer(
                      child: CustomPaint(
                        painter: _FramePainter(
                          fovArcmin: frameFovArcmin!,
                          fieldDeg: fieldDeg,
                          rotationDeg: rotationDeg,
                          mosaic: mosaic,
                          aimOffsetArcmin: aimOffsetArcmin,
                        ),
                      ),
                    ),
                  Positioned(
                    left: 6,
                    bottom: 4,
                    child: Text(
                      '${fieldDeg.toStringAsFixed(1)}° across · DSS2'
                      '${canAim ? ' · ${context.l10n.targetPreviewHoldToAim}' : ''}',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: AraColors.onImageTextQuiet,
                            shadows: const [
                              Shadow(color: AraColors.onImageShadow, blurRadius: 3)
                            ],
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
          );
        }),
      ),
    );
  }

  void _enlarge(BuildContext context, Uint8List bytes) {
    final fieldDeg = _fieldDeg;
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: AraColors.bgPanel,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: AspectRatio(
                    aspectRatio: TargetPreviewService.aspect,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.memory(bytes, fit: BoxFit.cover),
                        if (frameFovArcmin != null)
                          IgnorePointer(
                            child: CustomPaint(
                              painter: _FramePainter(
                                fovArcmin: frameFovArcmin!,
                                fieldDeg: fieldDeg,
                                rotationDeg: rotationDeg,
                                mosaic: mosaic,
                                aimOffsetArcmin: aimOffsetArcmin,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(object.name, style: Theme.of(ctx).textTheme.bodyMedium),
              Text(
                '${fieldDeg.toStringAsFixed(1)}° across · DSS2 colour survey '
                '(CDS hips2fits)'
                '${frameFovArcmin != null ? ' · frame at ${rotationDeg.round()}°' : ''}'
                '${mosaic.isMosaic ? ' · ${mosaic.cols}×${mosaic.rows} mosaic' : ''}',
                style: Theme.of(ctx)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: AraColors.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tells [onDrag] how far each drag over [child] moved. A mouse drags at once;
/// a finger after a long press, so that its swipe scrolls the page (#2465).
class _AimDrag extends StatefulWidget {
  const _AimDrag({required this.onDrag, required this.child});

  /// Null: no drag, every touch is the page's.
  final ValueChanged<Offset>? onDrag;
  final Widget child;

  @override
  State<_AimDrag> createState() => _AimDragState();
}

class _AimDragState extends State<_AimDrag> {
  static const _mouse = {PointerDeviceKind.mouse};
  static final _touch = PointerDeviceKind.values.toSet().difference(_mouse);

  /// How far the finger was from its long press.
  Offset _from = Offset.zero;

  @override
  Widget build(BuildContext context) {
    final onDrag = widget.onDrag;
    if (onDrag == null) return widget.child;
    return GestureDetector(
      supportedDevices: _touch,
      onLongPressStart: (_) {
        _from = Offset.zero;
        Feedback.forLongPress(context);
      },
      onLongPressMoveUpdate: (d) {
        onDrag(d.localOffsetFromOrigin - _from);
        _from = d.localOffsetFromOrigin;
      },
      // Axis-specific recognisers (not a pan): inside a scroll view that a
      // mouse drags too, a pan loses the arena and the page just scrolls.
      child: GestureDetector(
        supportedDevices: _mouse,
        onVerticalDragUpdate: (d) => onDrag(d.delta),
        onHorizontalDragUpdate: (d) => onDrag(d.delta),
        child: widget.child,
      ),
    );
  }
}

/// The planetarium's type codes and names for the Sun, planets, moons, comets
/// and minor planets: they move, so a survey cutout of their place is wrong.
const _solarSystemKinds = {
  'sso', 'solar system object', 'sun', 'pla', 'moo', 'moon', 'com', 'comet', //
  'poc', 'periodic comet', 'mpl', 'minor planet', 'dpl', 'dwarf planet',
  'ast', 'asteroid', 'artificial satellite',
};

bool _movesInSky(PlanetariumSelection sel) {
  final kind = sel.kind.trim().toLowerCase();
  return isSolarSystemName(sel.name) ||
      _solarSystemKinds.contains(kind) ||
      kind.endsWith(' comet') ||
      kind.endsWith(' asteroid');
}

/// The DSS2 cutout of a sky pick, from the same cache and source as
/// [TargetPreview] (nothing is forked): the bytes once cached or fetched, null
/// while loading, offline, on any failure or for a solar-system body, so the
/// caller keeps its placeholder. Waits for the Album manifest and catalog, so
/// a target that has Art never fetches a survey in the meantime. Keyed on the
/// J2000 position, as an unnamed object is named by its type word ("Star").
/// The field is the default for an object of unknown size.
Uint8List? surveyPicture(WidgetRef ref, PlanetariumSelection sel) {
  if (_movesInSky(sel) ||
      ref.watch(albumManifestProvider).isLoading ||
      ref.watch(bundledCatalogProvider).isLoading) {
    return null;
  }
  final raDeg = sel.raJ2000Hours * 15;
  return ref
      .watch(
        targetPreviewProvider((
          id:
              'pick-${raDeg.toStringAsFixed(3)}_'
              '${sel.decJ2000Deg.toStringAsFixed(3)}',
          raDeg: raDeg,
          decDeg: sel.decJ2000Deg,
          fieldDeg: TargetPreviewService.fieldDegFor(null, null),
        )),
      )
      .value;
}

/// A small square survey picture for a card whose target has no Album Art,
/// rounded to the [radius] of the slot it fills. Decorative: the name beside
/// it says it all. The survey credit is behind an info mark, shown on a tap,
/// as the Album Art's is.
class SurveyThumb extends StatelessWidget {
  const SurveyThumb({
    super.key,
    required this.bytes,
    required this.size,
    required this.radius,
  });

  final Uint8List bytes;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: context.l10n.surveyPictureCredit,
    triggerMode: TooltipTriggerMode.tap,
    showDuration: const Duration(seconds: 4),
    child: Stack(
      children: [
        ExcludeSemantics(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: Image.memory(
              bytes,
              width: size,
              height: size,
              // The cutout is landscape: cover fills the height.
              cacheHeight: (size * MediaQuery.devicePixelRatioOf(context))
                  .round(),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => SizedBox(width: size, height: size),
            ),
          ),
        ),
        const Positioned(
          right: 2,
          bottom: 2,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AraColors.overlayScrim,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.info_outline,
              size: 14,
              color: AraColors.textSecondary,
            ),
          ),
        ),
      ],
    ),
  );
}

class _NoPreview extends StatelessWidget {
  const _NoPreview({required this.aims});

  /// A long press aims the frame, so a tap shows the reason.
  final bool aims;

  @override
  Widget build(BuildContext context) => Tooltip(
        triggerMode: aims ? TooltipTriggerMode.tap : null,
        message:
            'No preview cached — connect to the internet once to fetch it',
        child: Center(
          child: Icon(Icons.image_not_supported_outlined,
              size: 24, color: AraColors.textDisabled),
        ),
      );
}

/// The camera frame as a rotated rectangle over a cutout [fieldDeg] degrees
/// across. Scale is honest: the field is sized so the frame's diagonal fits
/// the tile's short side (any rotation stays whole), but a train wider than
/// the 12° cap simply runs off the tile.
class _FramePainter extends CustomPainter {
  final (double, double) fovArcmin;
  final double fieldDeg;
  final double rotationDeg;
  final MosaicGrid mosaic;
  final (double, double) aimOffsetArcmin;
  const _FramePainter({
    required this.fovArcmin,
    required this.fieldDeg,
    required this.rotationDeg,
    this.mosaic = singleFrame,
    this.aimOffsetArcmin = (0.0, 0.0),
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (fieldDeg <= 0) return;
    final pxPerDeg = size.width / fieldDeg;
    final w = fovArcmin.$1 / 60 * pxPerDeg;
    final h = fovArcmin.$2 / 60 * pxPerDeg;
    // The frame's centre: the object (field centre) shifted by the aim —
    // +east is screen-left, +north is screen-up on the survey cutout.
    final c = size.center(Offset(
      -aimOffsetArcmin.$1 / 60 * pxPerDeg,
      -aimOffsetArcmin.$2 / 60 * pxPerDeg,
    ));
    // A small cross on the catalogue centre so an aimed frame shows what it
    // moved away from.
    if (aimOffsetArcmin.$1 != 0 || aimOffsetArcmin.$2 != 0) {
      final o = size.center(Offset.zero);
      final cross = Paint()
        ..strokeWidth = 1.2
        ..color = AraColors.previewOutline;
      canvas.drawLine(o.translate(-6, 0), o.translate(6, 0), cross);
      canvas.drawLine(o.translate(0, -6), o.translate(0, 6), cross);
    }
    // Panel centres in the unrotated grid (pixels); the canvas rotation
    // below turns the whole grid, matching the overlay's tangent-plane math.
    final panels = mosaicPanelOffsetsArcmin(fovArcmin, mosaic)
        .map((o) => Offset(o.$1 / 60 * pxPerDeg, o.$2 / 60 * pxPerDeg))
        .toList();
    canvas.save();
    canvas.translate(c.dx, c.dy);
    // North is up and east left on the survey cutout, so turning the up axis
    // toward east is counter-clockwise on screen (#2150).
    canvas.rotate(-rotationDeg * math.pi / 180);
    final union = Path();
    for (final p in panels) {
      union.addRect(Rect.fromCenter(center: p, width: w, height: h));
    }
    // Dim everything outside the covered sky so the layout reads at a glance:
    // paint the dim into a layer, then CLEAR the panels' union out of it —
    // overlapping panels stay fully clear (an even-odd path would re-dim
    // the overlap bands).
    final everything = Rect.fromCenter(
        center: Offset.zero,
        width: size.longestSide * 4,
        height: size.longestSide * 4);
    canvas.saveLayer(everything, Paint());
    canvas.drawRect(
        everything, Paint()..color = AraColors.previewMask);
    canvas.drawPath(union, Paint()..blendMode = BlendMode.clear);
    canvas.restore();
    final shadow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = AraColors.previewMaskStrong;
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = AraColors.accentInfo;
    for (final p in panels) {
      final rect = Rect.fromCenter(center: p, width: w, height: h);
      canvas.drawRect(rect, shadow);
      canvas.drawRect(rect, edge);
    }
    // A tick on the grid's top edge so "which way is up" survives rotation.
    final top = panels.map((p) => p.dy).reduce(math.min) - h / 2;
    canvas.drawLine(
      Offset(0, top),
      Offset(0, top - 8),
      Paint()
        ..strokeWidth = 2
        ..color = AraColors.accentInfo,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FramePainter old) =>
      old.fovArcmin != fovArcmin ||
      old.fieldDeg != fieldDeg ||
      old.rotationDeg != rotationDeg ||
      old.mosaic != mosaic ||
      old.aimOffsetArcmin != aimOffsetArcmin;
}
