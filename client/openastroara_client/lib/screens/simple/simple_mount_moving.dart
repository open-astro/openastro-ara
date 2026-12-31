import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/equipment/mount_moving_state.dart';
import '../../state/simple_messages_state.dart';
import '../../state/stop_state.dart';

/// "The mount is moving" with Stop mount, among the messages, while the mount
/// slews and no other control on screen stops it (#2500). One tap stops it. It
/// draws nothing itself.
class SimpleMountMovingPill extends ConsumerStatefulWidget {
  const SimpleMountMovingPill({super.key});

  @override
  ConsumerState<SimpleMountMovingPill> createState() =>
      _SimpleMountMovingPillState();
}

class _SimpleMountMovingPillState extends ConsumerState<SimpleMountMovingPill> {
  late final SimpleMessagesNotifier _messages = ref.read(
    simpleMessagesProvider.notifier,
  );
  int? _pill;
  bool _waits = false;

  @override
  void initState() {
    super.initState();
    _messages;
    // Manual, so a page pushed over the shell does not pause it.
    ref.listenManual(mountMovingProvider, (_, _) => _soon());
    ref.listenManual(mountStopsOnScreenProvider, (_, _) => _soon());
    _soon();
  }

  /// After the frame: a window that opens brings its own Stop with it.
  void _soon() {
    if (_waits) return;
    _waits = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        scheduleMicrotask(() {
          _waits = false;
          if (mounted) _show();
        });
      })
      ..ensureVisualUpdate();
  }

  void _show() {
    final shows =
        ref.read(mountMovingProvider) &&
        ref.read(mountStopsOnScreenProvider).isEmpty;
    if (!shows) return _takeAway();
    if (_pill != null) return;
    final l = context.l10n;
    final stops = ref.read(stopProvider.notifier);
    _pill = _messages.show(
      SimpleMessageKind.moving,
      l.mountMovingPill,
      origin: SimpleStatusOrigin.mount,
      actions: [
        SimpleMessageAction(l.mountMovingStop, () => unawaited(stops.mount())),
      ],
    );
  }

  void _takeAway() {
    if (_pill case final id?) _messages.dismiss(id);
    _pill = null;
  }

  @override
  void dispose() {
    if (_pill case final id?) {
      final messages = _messages;
      WidgetsBinding.instance.addPostFrameCallback((_) => messages.dismiss(id));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
