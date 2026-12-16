import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Keeps the keyboard on [scope], a popup above the Navigator, for as long as
/// [up] says so. A page that opens meanwhile takes the focus for itself (the
/// shell does when the app starts), and its keys would then work under a popup
/// that covers it: ⌘. (Ctrl+.) twice stopped the run from Simple Mode's Plan.
class KeyboardKeeper {
  KeyboardKeeper(this.scope, {required this.up}) {
    FocusManager.instance.addListener(_takeBack);
  }

  final FocusScopeNode scope;
  final bool Function() up;

  void _takeBack() {
    final now = FocusManager.instance.primaryFocus;
    // The root has it while the window is not the active one.
    if (now == null || now == FocusManager.instance.rootScope) return;
    if (!scope.hasFocus && scope.context != null && up()) scope.requestFocus();
  }

  void dispose() => FocusManager.instance.removeListener(_takeBack);
}

/// A popup whose buttons only Tab reaches. An arrow key meant for the page
/// underneath (the next hit of a search, the next tab) would go to the nearest
/// button, and the Enter after it would press it.
class NoArrowKeys extends StatelessWidget {
  const NoArrowKeys({super.key, required this.child});

  /// Holds the popup's focus scope: its keys come up through here.
  final Widget child;

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.arrowUp): DoNothingIntent(),
      SingleActivator(LogicalKeyboardKey.arrowDown): DoNothingIntent(),
      SingleActivator(LogicalKeyboardKey.arrowLeft): DoNothingIntent(),
      SingleActivator(LogicalKeyboardKey.arrowRight): DoNothingIntent(),
    },
    child: child,
  );
}
