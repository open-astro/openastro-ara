import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/equipment/mount_moving_state.dart';

/// Marks [child] as a control that stops the mount with one tap: while it can
/// be seen, not scrolled away, Simple Mode shows no Stop mount pill beside it.
class StopsMount extends ConsumerStatefulWidget {
  const StopsMount({super.key, this.now = true, required this.child});

  /// False while the control does something else (a shutter at rest).
  final bool now;
  final Widget child;

  @override
  ConsumerState<StopsMount> createState() => _StopsMountState();
}

class _StopsMountState extends ConsumerState<StopsMount> {
  late final MountStopsOnScreen _stops = ref.read(
    mountStopsOnScreenProvider.notifier,
  );
  bool _seen = false;
  ScrollPosition? _scroll;

  @override
  void initState() {
    super.initState();
    _stops;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Not under a page or a dialog, and not in a panel behind another one.
    _seen =
        (ModalRoute.isCurrentOf(context) ?? true) && Visibility.of(context);
    final scroll = Scrollable.maybeOf(context)?.position;
    if (!identical(scroll, _scroll)) {
      _scroll?.removeListener(_tell);
      _scroll = scroll?..addListener(_tell);
    }
    _tell();
  }

  @override
  void didUpdateWidget(StopsMount old) {
    super.didUpdateWidget(old);
    if (old.now != widget.now) _tell();
  }

  // A frame late: a provider cannot change while the tree builds.
  void _tell() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    _seen && widget.now && _inView
        ? _stops.shows(this)
        : _stops.hides(this);
  });

  /// Whether the middle of the control is inside the list it scrolls in.
  bool get _inView {
    final list = Scrollable.maybeOf(context)?.context.findRenderObject();
    final box = context.findRenderObject();
    if (list is! RenderBox || box is! RenderBox || !box.hasSize) return true;
    final middle = box.localToGlobal(
      box.size.center(Offset.zero),
      ancestor: list,
    );
    return (Offset.zero & list.size).contains(middle);
  }

  @override
  void dispose() {
    _scroll?.removeListener(_tell);
    final stops = _stops;
    WidgetsBinding.instance.addPostFrameCallback((_) => stops.hides(this));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
