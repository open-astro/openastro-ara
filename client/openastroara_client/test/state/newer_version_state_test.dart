import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/app_version.dart';
import 'package:openastroara/models/version_news.dart';
import 'package:openastroara/services/version_news_store.dart';
import 'package:openastroara/state/newer_version_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart' show planOnRigProvider;
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart' show clockProvider;
import 'package:openastroara/version/ara_version.dart';

final _address = Uri.parse('http://newest.test/');

AraVersion _v(String text) => AraVersion.tryParse(text)!;

/// The device: its disk, its clock and the answer it gets from the address.
class _Device {
  _Device([this.app = '0.9.0-beta.1']);

  String app;
  VersionNewsStore store = _Memory();
  var now = DateTime(2027, 1, 10, 20);
  var answer = <String>{};
  var asked = 0;

  /// How long the address takes to answer.
  Future<void>? slow;
  Uri? address = _address;
  bool? plan = false;

  /// Starts the app, and waits until it has asked or not.
  Future<ProviderContainer> start() async {
    final container = open();
    await settle();
    return container;
  }

  ProviderContainer open() {
    final container = ProviderContainer(
      overrides: [
        appVersionProvider.overrideWithValue(app),
        newestVersionAddressProvider.overrideWithValue(address),
        versionNewsStoreProvider.overrideWithValue(store),
        clockProvider.overrideWithValue(() => now),
        planOnRigProvider.overrideWith((_) => plan),
        askNewestVersionsProvider.overrideWithValue((_) async {
          asked++;
          await slow;
          return {for (final a in answer) _v(a)};
        }),
      ],
    );
    addTearDown(container.dispose);
    container.listen(newerVersionProvider, (_, _) {});
    return container;
  }

  /// Waits until the app does nothing more on the disk, however slow that is.
  /// All else it does follows at once. It does not wait for a [slow] answer.
  Future<void> settle() async {
    final disk = store;
    await pumpEventQueue();
    while (disk is _Disk && disk.busy > 0) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      await pumpEventQueue();
    }
  }
}

String? _told(ProviderContainer app) => app.read(newerVersionProvider)?.display;

/// The real file, that says when it is at work.
class _Disk extends VersionNewsStore {
  _Disk(Directory dir) : super(supportDir: () async => dir);
  var busy = 0;
  @override
  Future<VersionNews?> change(VersionNews Function(VersionNews) update) {
    busy++;
    return super.change(update).whenComplete(() => busy--);
  }
}

class _Memory extends VersionNewsStore {
  VersionNews kept = const VersionNews();
  var works = true;
  var reads = 0;
  @override
  Future<VersionNews?> change(VersionNews Function(VersionNews) update) async {
    reads++;
    return works ? kept = update(kept) : null;
  }
}

void main() {
  test('a beta hears of newer betas and of releases, a release only of releases', () {
    for (final (app, heard, told) in [
      ('0.9.0-beta.2', {'0.9.0-beta.10'}, '0.9.0-beta.10'),
      ('0.9.0-beta.10', {'0.9.0-beta.2'}, null),
      ('0.9.0-beta.10', {'0.9.0'}, '0.9.0'),
      ('0.9.0-beta.1', {'0.9.0', '0.10.0-beta.1'}, '0.10.0-beta.1'),
      ('0.9.0-beta.1', {'0.9.0', '0.9.0-beta.3'}, '0.9.0'),
      ('0.9.0', {'0.10.0-beta.1'}, null),
      ('0.9.0', {'0.9.1', '0.10.0-beta.1'}, '0.9.1'),
      ('0.9.0', {'0.9.0', '0.9.0-beta.3'}, null),
      ('0.9.1', {'0.9.0'}, null),
    ]) {
      final news = VersionNews(heard: {for (final h in heard) _v(h)});
      expect(news.newestFor(_v(app))?.display, told, reason: '$app: $heard');
      expect(news.untoldFor(_v(app))?.display, told, reason: '$app: $heard');
    }
  });

  group('on the disk', () {
    late Directory dir;
    late _Device device;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('newer-version');
      addTearDown(() => dir.delete(recursive: true));
      device = _Device();
    });
    // Each start reads the file again.
    Future<ProviderContainer> start() {
      device.store = _Disk(dir);
      return device.start();
    }

    test('it asks at most once a day, however often the app starts', () async {
      device.answer = {'0.9.0-beta.2'};
      expect(_told(await start()), '0.9.0-beta.2');
      device.now = device.now.add(const Duration(hours: 23, minutes: 59));
      expect(_told(await start()), '0.9.0-beta.2', reason: 'still told');
      expect(device.asked, 1);
      device.now = device.now.add(const Duration(minutes: 1));
      await start();
      expect(device.asked, 2);
    });

    test('a question without an answer counts for the day, and keeps what is known', () async {
      expect(_told(await start()), isNull);
      device.answer = {'0.9.0-beta.2'};
      expect(_told(await start()), isNull);
      expect(device.asked, 1);
      device.now = device.now.add(const Duration(days: 1));
      expect(_told(await start()), '0.9.0-beta.2');
      // The next day at a dark site.
      device
        ..answer = {}
        ..now = device.now.add(const Duration(days: 1));
      expect(_told(await start()), '0.9.0-beta.2');
      expect(device.asked, 3);
    });

    test('a version is told without a break while the app asks again', () async {
      device.answer = {'0.9.0-beta.2'};
      await start();
      device.now = device.now.add(const Duration(days: 1));
      device.store = _Disk(dir);
      final answered = Completer<void>();
      device.slow = answered.future;
      final app = device.open();
      final told = <String?>[];
      app.listen(newerVersionProvider, (_, v) => told.add(v?.display));
      await device.settle();
      expect(device.asked, 2);
      expect(_told(app), '0.9.0-beta.2', reason: 'no answer yet');
      answered.complete();
      await device.settle();
      expect(told, ['0.9.0-beta.2']);
    });

    test('two windows of the app share the switch, the closed versions and the one question of the day', () async {
      device.answer = {'0.9.0-beta.2'};
      final a = await start();
      final b = await start();
      expect(device.asked, 1);
      await a.read(versionNewsProvider.notifier).setOn(false);
      await b.read(versionNewsProvider.notifier).close(_v('0.9.0-beta.2'));
      expect(b.read(versionNewsProvider)!.on, isFalse);
      final later = await start();
      expect(later.read(versionNewsProvider)!.on, isFalse);
      expect(later.read(versionNewsProvider)!.closed, {_v('0.9.0-beta.2')});
    });

    test('a closed message stays closed for its version, and a newer one is told', () async {
      device.answer = {'0.9.0-beta.2'};
      final app = await start();
      await app.read(versionNewsProvider.notifier).close(_v('0.9.0-beta.2'));
      expect(_told(app), isNull);
      device.now = device.now.add(const Duration(days: 1));
      expect(_told(await start()), isNull);
      expect(device.asked, 2, reason: 'it did ask again');
      device
        ..answer = {'0.9.0-beta.3'}
        ..now = device.now.add(const Duration(days: 1));
      expect(_told(await start()), '0.9.0-beta.3');
    });

    test('switched off it asks nobody and tells nothing, also after a restart', () async {
      device.answer = {'0.9.0-beta.2'};
      final app = await start();
      await app.read(versionNewsProvider.notifier).setOn(false);
      expect(_told(app), isNull);
      device.now = device.now.add(const Duration(days: 3));
      final later = await start();
      expect(_told(later), isNull);
      expect(device.asked, 1);
      await later.read(versionNewsProvider.notifier).setOn(true);
      expect(device.asked, 2, reason: 'on again');
      expect(_told(later), '0.9.0-beta.2');
    });

    test('a broken file is as none', () async {
      File('${dir.path}/newer_version.json').writeAsStringSync('{"on": 3');
      device.answer = {'0.9.0-beta.2'};
      expect(_told(await start()), '0.9.0-beta.2');
    });
  });

  test('without an address nobody is asked and no file is read', () async {
    final device = _Device()
      ..address = null
      ..answer = {'0.9.0-beta.2'};
    final app = await device.start();
    expect(_told(app), isNull);
    expect((device.store as _Memory).reads, 0);
    // The page with the switch reads it.
    app.read(versionNewsProvider);
    await device.settle();
    await app.read(versionNewsProvider.notifier).setOn(true);
    expect(device.asked, 0);
  });

  test('a test build asks nobody', () async {
    final device = _Device('0.0.1')..answer = {'0.9.0'};
    final app = await device.start();
    app.read(versionNewsProvider);
    await device.settle();
    expect(device.asked, 0);
    expect(_told(app), isNull);
  });

  test('what can not be written down is not asked', () async {
    final device = _Device()..answer = {'0.9.0'};
    (device.store as _Memory).works = false;
    await device.start();
    expect(device.asked, 0);
  });

  test('an app that stays open asks once every day', () {
    fakeAsync((async) {
      final device = _Device();
      final begin = device.now;
      final app = device.open();
      Timer.periodic(const Duration(minutes: 1), (_) => device.now = begin.add(async.elapsed));
      async.elapse(const Duration(hours: 23));
      expect(device.asked, 1);
      device.answer = {'0.9.0-beta.2'};
      async.elapse(const Duration(hours: 2));
      expect(device.asked, 2);
      expect(_told(app), '0.9.0-beta.2');
      async.elapse(const Duration(days: 5));
      expect(device.asked, 7);
      app.dispose();
    });
  });

  test('of two windows that stay open one asks, and none once one is switched off', () {
    fakeAsync((async) {
      final device = _Device();
      final begin = device.now;
      Timer.periodic(const Duration(minutes: 1), (_) => device.now = begin.add(async.elapsed));
      final a = device.open();
      final b = device.open();
      async.elapse(const Duration(hours: 1));
      expect(device.asked, 1);
      async.elapse(const Duration(days: 3));
      expect(device.asked, 4);
      a.read(versionNewsProvider.notifier).setOn(false);
      async.elapse(const Duration(days: 3));
      expect(device.asked, 4);
      a.dispose();
      b.dispose();
    });
  });

  test('it tells nothing while a plan is on the rig, or while nobody knows', () async {
    final device = _Device()..answer = {'0.9.0'};
    final app = await device.start();
    expect(_told(app), '0.9.0');
    for (final plan in [true, null]) {
      device.plan = plan;
      app.invalidate(planOnRigProvider);
      expect(_told(app), isNull, reason: '$plan');
    }
    expect(app.read(knownNewerVersionProvider)?.display, '0.9.0');
    device.plan = false;
    app.invalidate(planOnRigProvider);
    expect(_told(app), '0.9.0');
  });
}
