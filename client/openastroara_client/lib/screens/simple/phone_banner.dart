import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../state/album/album_art.dart';
import '../../state/album/album_matching.dart' show skyPickArt;
import '../../state/sky_atlas/dso_catalog_state.dart';
import '../../state/sky_atlas/planetarium_selection_state.dart';
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import '../../widgets/sky_atlas/target_preview.dart' show surveyPicture;
import 'phone_sheet.dart' show kPhoneText;
import 'sideways_rows.dart' show WholeWords;

/// The wide picture at the top of a sideways page's column, as big as the room
/// it gets, with [title] and [line] over its foot: [bytes] (a frame), else the
/// target's Album Art, else the survey's cutout, else a drawn sky.
class PhoneBanner extends ConsumerWidget {
  const PhoneBanner({
    super.key,
    required this.id,
    this.sel,
    this.bytes,
    this.survey = true,
    this.empty,
    this.radius = const BorderRadius.all(Radius.circular(AraRadius.pill)),
    this.title,
    this.line,
  });

  /// Names the keys: '[id]-art', '[id]-survey', '[id]-frame'.
  final String id;
  final PlanetariumSelection? sel;
  final Uint8List? bytes;

  /// False: [sel]'s place is not known, only its name.
  final bool survey;

  /// In the middle while there is no picture; null: a star.
  final Widget? empty;
  final BorderRadius radius;
  final String? title;
  final InlineSpan? line;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (picture, credit) = _picture(context, ref);
    final words = title == null && line == null
        ? null
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title != null)
                Text(
                  title!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: kPhoneText.copyWith(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              if (line != null)
                Text.rich(
                  line!,
                  style: kSimpleUnit.copyWith(color: AraColors.textPrimary),
                ),
            ],
          );
    final all = ClipRRect(
      borderRadius: radius,
      child: Stack(
        // As high as its words at least: large text takes more than the room.
        alignment: Alignment.bottomLeft,
        children: [
          Positioned.fill(child: ExcludeSemantics(child: picture)),
          if (words == null)
            const SizedBox.expand()
          else
            DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, AraColors.overlayScrim],
                    stops: [0, 0.7],
                  ),
                ),
                child: Padding(
                  // The mark of the credit stands in the corner.
                  padding: EdgeInsets.fromLTRB(
                    12,
                    28,
                    credit == null ? 12 : 28,
                    10,
                  ),
                  child: SizedBox(width: double.infinity, child: words),
                ),
              ),
          if (credit != null)
            const Positioned(
              right: 8,
              bottom: 8,
              child: Icon(
                Icons.info_outline,
                size: 14,
                color: AraColors.textSecondary,
              ),
            ),
        ],
      ),
    );
    return credit == null
        ? all
        : Tooltip(
            message: credit,
            triggerMode: TooltipTriggerMode.tap,
            showDuration: const Duration(seconds: 4),
            child: all,
          );
  }

  /// The picture and what its owner asks to be named as.
  (Widget, String?) _picture(BuildContext context, WidgetRef ref) {
    if (bytes case final bytes?) {
      return (
        Image.memory(
          bytes,
          key: Key('$id-frame'),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => _sky(),
        ),
        null,
      );
    }
    final sel = this.sel;
    if (sel == null) return (_sky(), null);
    final manifest = ref.watch(albumManifestProvider).value;
    final catalog = ref.watch(bundledCatalogProvider).value;
    final art = manifest == null || catalog == null
        ? null
        : skyPickArt(sel.designations, sel.name, catalog, manifest);
    if (art != null) {
      final credit = art.creditLine;
      return (
        ColoredBox(
          color: AraColors.albumArtBackdrop,
          child: Image.asset(
            art.asset!,
            key: Key('$id-art'),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _sky(),
          ),
        ),
        credit == null ? null : context.l10n.albumArtCredit(credit),
      );
    }
    final cutout = survey ? surveyPicture(ref, sel) : null;
    return cutout == null
        ? (_sky(), null)
        : (
            Image.memory(
              cutout,
              key: Key('$id-survey'),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => _sky(),
            ),
            context.l10n.surveyPictureCredit,
          );
  }

  Widget _sky() => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: RadialGradient(
        radius: 0.9,
        colors: [AraColors.targetArtGlow, AraColors.targetArtNight],
      ),
    ),
    child: Align(
      alignment: const Alignment(0, -0.3),
      child:
          empty ??
          const Icon(
            Icons.auto_awesome,
            size: 32,
            color: AraColors.textTertiary,
          ),
    ),
  );
}

/// A reading of a sideways page: the number over what it is.
class PhoneStat {
  const PhoneStat(
    this.value,
    this.label, {
    this.key,
    this.color,
    this.onTap,
    this.onLongPress,
  });

  final Key? key;
  final String value;
  final String label;

  /// The value's, for one that is out of line; [label] says so too.
  final Color? color;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
}

/// Readings in equal cells as [PhoneFacts] has them, lower, and each may take a
/// tap; fewer across as the text grows, so none is cut short.
class PhoneStats extends StatelessWidget {
  const PhoneStats({
    super.key,
    required this.stats,
    this.columns = 3,
    this.big = false,
  });

  final List<PhoneStat> stats;
  final int columns;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final across = scale > 1.3
        ? (columns / scale).floor().clamp(1, columns)
        : columns;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < stats.length; i += across) ...[
          if (i > 0) const Divider(height: 1, color: AraColors.border),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = i; j < i + across; j++) ...[
                  if (j > i)
                    const VerticalDivider(width: 1, color: AraColors.border),
                  Expanded(
                    child: j < stats.length
                        ? _cell(stats[j])
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _cell(PhoneStat s) {
    final words = Padding(
      padding: EdgeInsets.fromLTRB(12, big ? 8 : 6, 8, big ? 8 : 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              s.value,
              maxLines: 1,
              style: kPhoneText.copyWith(
                fontSize: big ? 24 : 18,
                height: 1.25,
                fontWeight: FontWeight.w700,
                color: s.color,
              ),
            ),
          ),
          WholeWords(
            child: Text(s.label, style: kSimpleCaption.copyWith(height: 1.3)),
          ),
        ],
      ),
    );
    if (s.onTap == null) return MergeSemantics(key: s.key, child: words);
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          key: s.key,
          onTap: s.onTap,
          onLongPress: s.onLongPress,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: words,
          ),
        ),
      ),
    );
  }
}

/// A column [gap] apart that fills [height]: the child at [fill] takes what the
/// others leave, but never less than [least], so in a short window or at large
/// text the column grows past [height], for a scroll view around it.
class PhoneFill extends MultiChildRenderObjectWidget {
  const PhoneFill({
    super.key,
    required this.height,
    required this.least,
    this.fill = 0,
    this.gap = 10,
    required super.children,
  });

  final double height;
  final double least;
  final int fill;
  final double gap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFill(height, least, fill, gap);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderFill).set(height, least, fill, gap);
}

class _FillData extends ContainerBoxParentData<RenderBox> {}

class _RenderFill extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _FillData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _FillData> {
  _RenderFill(this._height, this._least, this._fill, this._gap);

  double _height, _least, _gap;
  int _fill;

  void set(double height, double least, int fill, double gap) {
    if ((height, least, fill, gap) == (_height, _least, _fill, _gap)) return;
    _height = height;
    _least = least;
    _fill = fill;
    _gap = gap;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FillData) child.parentData = _FillData();
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final across = BoxConstraints.tightFor(width: width);
    final all = getChildrenAsList();
    var rest = 0.0;
    for (final (i, c) in all.indexed) {
      if (i == _fill) continue;
      c.layout(across, parentUsesSize: true);
      if (c.size.height > 0) rest += c.size.height + _gap;
    }
    if (_fill < all.length) {
      final room = math.max(_least, _height - rest);
      all[_fill].layout(
        across.copyWith(minHeight: room, maxHeight: double.infinity),
        parentUsesSize: true,
      );
    }
    var y = 0.0;
    for (final c in all) {
      final top = y == 0 || c.size.height == 0 ? y : y + _gap;
      (c.parentData! as _FillData).offset = Offset(0, top);
      if (c.size.height > 0) y = top + c.size.height;
    }
    size = constraints.constrain(Size(width, y));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}
