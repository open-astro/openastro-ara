import 'package:material_ui/material_ui.dart';

import '../adaptive_controls.dart';

/// A part of a Standard device page while its reading is old (#2502): [child]
/// stays in the tree, unseen, and [over] is shown in its place.
///
/// A device that only has to answer ([awaited]) keeps its room too, so the page
/// does not scroll, typed text is not lost, and a field keeps the keyboard.
/// Nothing in it takes a tap, Tab does not get to it, and a screen reader does
/// not read it.
class KeptDevicePart extends StatefulWidget {
  const KeptDevicePart({
    super.key,
    required this.awaited,
    this.gone = false,
    this.over = const DeviceReadingWheel(),
    required this.child,
  });

  final bool awaited;

  /// The device does not answer, or there is no link: [child] takes no room.
  final bool gone;
  final Widget over;
  final Widget child;

  @override
  State<KeptDevicePart> createState() => _KeptDevicePartState();
}

class _KeptDevicePartState extends State<KeptDevicePart> {
  /// A text field has the focus. Only that one keeps it while it is unseen: Enter
  /// would press a button.
  bool _typing = false;

  @override
  void didUpdateWidget(KeptDevicePart old) {
    super.didUpdateWidget(old);
    if (!widget.awaited || old.awaited) return;
    _typing =
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorStateOfType<EditableTextState>() !=
        null;
  }

  @override
  Widget build(BuildContext context) {
    final KeptDevicePart(:awaited, :gone, :over, :child) = widget;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        // Both are always there, or the state of [child] would go.
        Visibility(
          visible: !gone,
          maintainState: true,
          child: Visibility(
            visible: !awaited,
            maintainState: true,
            maintainAnimation: true,
            maintainSize: true,
            maintainFocusability: _typing,
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              descendantsAreTraversable: !awaited,
              child: child,
            ),
          ),
        ),
        if (awaited || gone) over,
      ],
    );
  }
}

/// The device is being read.
class DeviceReadingWheel extends StatelessWidget {
  const DeviceReadingWheel({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(12),
    child: Center(heightFactor: 1, child: AdaptiveProgressIndicator()),
  );
}
