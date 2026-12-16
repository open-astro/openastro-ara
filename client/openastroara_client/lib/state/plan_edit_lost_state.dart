import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'saved_server_state.dart';

/// The target whose edit closed because another device took it off the list of
/// the night. Null once another edit opens, or the target is on the list again.
/// `rigPromptsProvider` tells the person.
class PlanEditLostNotifier extends Notifier<String?> {
  @override
  String? build() {
    ref.watch(activeServerProvider);
    return null;
  }

  void lost(String target) => state = target;
  void clear() => state = null;
}

final planEditLostProvider = NotifierProvider<PlanEditLostNotifier, String?>(
  PlanEditLostNotifier.new,
);
