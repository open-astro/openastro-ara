import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/state/equipment/awaited_answers.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/equipment_connection_state.dart' show EquipmentDeviceType;

final _rig = StateProvider<AraServer?>((_) => const AraServer(hostname: 'one.test', port: 5555));

/// #2502 — a device whose read fails just after a return is asked again soon.
void main() {
  const mount = EquipmentDeviceType.mount;
  late int reads;
  late ProviderContainer app;
  late AwaitedAnswers answers;

  /// The rig never answers.
  void read() {
    reads++;
    answers.failed(mount, read);
  }

  void with_(void Function(FakeAsync) body) => fakeAsync((time) {
    reads = 0;
    app = ProviderContainer(overrides: [activeServerProvider.overrideWith((ref) => ref.watch(_rig))]);
    answers = app.read(awaitedAnswersProvider.notifier);
    answers.expect({mountProvider: mount});
    body(time);
    app.dispose();
  });

  test('a silent device is asked again twice, and twice more after the next return', () => with_((time) {
    read();
    answers.failed(mount, read);
    time.elapse(const Duration(seconds: 2));
    expect(reads, 2);
    time.elapse(const Duration(minutes: 1));
    expect(reads, 3);
    answers.expect({mountProvider: mount});
    read();
    time.elapse(const Duration(minutes: 1));
    expect(reads, 6);
  }));

  for (final (what, end) in <(String, void Function())>[
    ('it answered', () => answers.answered(mount)),
    ('the app went to another rig', () {
      app.read(_rig.notifier).state = const AraServer(hostname: 'two.test', port: 5555);
      app.read(activeServerProvider);
    }),
    ('the app closed', () => app.dispose()),
  ]) {
    test('a device is not asked again once $what', () => with_((time) {
      read();
      end();
      time.elapse(const Duration(minutes: 1));
      expect(reads, 1);
    }));
  }

  test('a failed read of a device that no return awaits is not asked again', () => with_((time) {
    answers.answered(mount);
    read();
    time.elapse(const Duration(minutes: 1));
    expect(reads, 1);
  }));
}
