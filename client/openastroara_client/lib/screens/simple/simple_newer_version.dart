import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/newer_version_state.dart';
import '../../state/simple_messages_state.dart';
import '../../version/ara_version.dart';
import '../../widgets/newer_version.dart';

/// Simple Mode's word that a newer version of the app is out (#2399): one quiet
/// message on the main screen. It makes room for every message that needs the
/// person, and comes back after it. [newerVersionProvider] says what is told and
/// when. It draws nothing itself.
class SimpleNewerVersion extends ConsumerStatefulWidget {
  const SimpleNewerVersion({super.key});

  @override
  ConsumerState<SimpleNewerVersion> createState() => _SimpleNewerVersionState();
}

class _SimpleNewerVersionState extends ConsumerState<SimpleNewerVersion> {
  /// The message showing, and the version it names.
  int? _message;
  AraVersion? _told;
  late final SimpleMessagesNotifier _messages = ref.read(
    simpleMessagesProvider.notifier,
  );

  @override
  void initState() {
    super.initState();
    _messages;
    // Manual, so a page pushed over the shell does not pause them.
    ref.listenManual(newerVersionProvider, (_, _) => _later());
    ref.listenManual(simpleShellOnTopProvider, (_, _) => _later());
    ref.listenManual(simpleMessagesProvider, (_, showing) {
      final told = _told;
      if (told != null && !showing.any((m) => m.id == _message)) {
        _message = _told = null;
        unawaited(ref.read(versionNewsProvider.notifier).close(told));
      }
      _later();
    });
    _later();
  }

  /// A frame late: a message changes a provider.
  void _later() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _update();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _update() {
    final room =
        ref.read(simpleShellOnTopProvider) &&
        !ref.read(simpleMessagesProvider).any((m) => m.needsPerson);
    final version = room ? ref.read(newerVersionProvider) : null;
    if (version == _told) return;
    _takeBack();
    if (version == null) return;
    final l10n = context.l10n;
    _message = _messages.show(
      SimpleMessageKind.news,
      l10n.newerVersionOut(version.display),
      actions: [
        SimpleMessageAction(
          l10n.newerVersionPage,
          () => unawaited(openDownloadPage(context)),
        ),
      ],
    );
    _told = version;
  }

  void _takeBack() {
    // Off the books first, or its going would read as a ×.
    final id = _message;
    _message = _told = null;
    if (id != null) _messages.dismiss(id);
  }

  @override
  void dispose() {
    // Its place is this shell: Standard has a bar.
    final id = _message;
    if (id != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _messages.dismiss(id));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
