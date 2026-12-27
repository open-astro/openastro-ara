import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/services/storage_devices_api.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// A rig that runs from the disk it keeps frames on (#1769): what its disk
/// list says, and what each look makes of it.

const _devices = '/api/v1/storage/devices';
const _configure = '/api/v1/storage/configure';
const _copy = '/api/v1/storage/copy';

Map<String, Object?> _partition(
  String path,
  String uuid, {
  String? label,
  String format = 'ext4',
  String? mount,
  String? level = 'none',
  String media = 'unknown',
}) => {
  'path': path,
  'uuid': uuid,
  'label': label,
  'file_system': format,
  'size_bytes': 222000000000,
  'mount_point': mount,
  'removable': level == 'none',
  'is_system_disk': level != 'none',
  'is_ara_store': mount == '/media/openastroara',
  'system_disk_level': ?level,
  'media_kind': media,
};

final _usbStore = _partition(
  '/dev/sda1',
  'USB1-0001',
  label: 'NIGHTS',
  format: 'exfat',
  mount: '/media/openastroara',
);

final _usbSpare = _partition('/dev/sdb1', 'USB2-0002', label: 'SPARE', format: 'exfat');

final _root = _partition(
  '/dev/mmcblk0p7',
  'ROOT-0007',
  label: 'rootfs',
  mount: '/',
  level: 'os_partition',
  media: 'emmc',
);

Map<String, Object?> _data(String media, {String? mount}) => _partition(
  '/dev/mmcblk0p5',
  'DATA-0005',
  label: 'userdata',
  mount: mount,
  level: 'os_disk_data',
  media: media,
);

FakeRig _rig(List<Map<String, Object?>> disks) => FakeRig({
  _devices: disks,
  '/api/v1/storage/space': {
    'save_directory': '/media/openastroara',
    'is_fallback': false,
    'free_bytes': 200000000000,
    'total_bytes': 222000000000,
  },
  '/api/v1/server/internal-state': <String, Object?>{},
});

/// The Storage page, and the list of disks on it.
Way _storage(Look look) => look == Look.full
    ? const Way(['tip:Settings', 'Storage'], shows: 'Change…')
    : const Way([
        'tip:Settings',
        'fold:#simple-menu-nav-Rig',
        'fold:#simple-rig-row-storage',
      ], shows: '#simple-storage-choose');

Way _disks(Look look) => Way([
  ..._storage(look).presses,
  look == Look.full ? 'Change…' : '#simple-storage-choose',
], shows: 'Choose a disk for your frames');

Future<void> _press(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await settle(tester);
  await tester.tap(what);
  await settle(tester);
}

final _use = find.widgetWithText(FilledButton, 'Use Disk');
final _asks = find.text('Save frames to internal storage?');
final _wears = find.textContaining('Sustained imaging wears out SD cards');

void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    testWidgets(
      '${look.title}: after a switch to USB the internal eMMC partition is one pick away, with no erase',
      (tester) async {
        final rig = _rig([_usbStore, _root, _data('emmc')]);
        final container = await showLook(tester, look, rig);
        expect(await follow(tester, look, _disks(look)), isNull);
        expect(find.textContaining('internal disk'), findsOneWidget);
        await _press(tester, find.text('userdata'));
        expect(
          find.text("This is the server's internal disk. Ara never erases it."),
          findsOneWidget,
        );
        expect(find.text('Erase and change format'), findsNothing);
        await _press(tester, _use);
        expect(_asks, findsNothing);
        expect(rig.told.where((p) => p == _configure), hasLength(1));
        expect(rig.sent[_configure], {'uuid': 'DATA-0005', 'format': false});
        await closeLook(tester, container);
      },
    );

    testWidgets(
      '${look.title}: an internal SD card is not used until its question is answered',
      (tester) async {
        final rig = _rig([_usbStore, _root, _data('sd')]);
        final container = await showLook(tester, look, rig);
        expect(await follow(tester, look, _disks(look)), isNull);
        await _press(tester, find.text('userdata'));
        expect(find.text('Erase and change format'), findsNothing);

        await _press(tester, _use);
        expect(_asks, findsOneWidget);
        expect(_wears, findsOneWidget);
        expect(rig.told, isNot(contains(_configure)));
        await _press(
          tester,
          find.byKey(const Key('storage-internal-ask-cancel')),
        );
        expect(_asks, findsNothing);
        expect(rig.told, isNot(contains(_configure)));

        await _press(tester, _use);
        await _press(
          tester,
          find.byKey(const Key('storage-internal-ask-confirm')),
        );
        expect(rig.told.where((p) => p == _configure), hasLength(1));
        expect(rig.sent[_configure], {'uuid': 'DATA-0005', 'format': false});
        await closeLook(tester, container);
      },
    );

    testWidgets(
      '${look.title}: the system partition is never offered, nor any internal one by an older rig',
      (tester) async {
        // An older rig says only that the disk is the system's.
        final old = _partition('/dev/mmcblk0p5', 'DATA-0005', label: 'userdata', level: null);
        final container = await showLook(
          tester,
          look,
          _rig([_usbStore, _root, old]),
        );
        expect(await follow(tester, look, _disks(look)), isNull);
        expect(find.text('NIGHTS'), findsWidgets);
        expect(find.text('rootfs'), findsNothing);
        expect(find.text('userdata'), findsNothing);
        await closeLook(tester, container);
      },
    );

    testWidgets('${look.title}: ejecting the internal disk does not say to unplug it', (
      tester,
    ) async {
      final rig = _rig([_root, _data('emmc', mount: '/media/openastroara')]);
      final container = await showLook(tester, look, rig);
      expect(await follow(tester, look, _storage(look)), isNull);
      await _press(tester, find.text('Eject'));
      expect(rig.sent['/api/v1/storage/eject'], {'uuid': 'DATA-0005'});
      expect(
        find.textContaining('Ejected. Choose a disk before you save more frames.').hitTestable(),
        findsOneWidget,
      );
      await closeLook(tester, container);
    });

    for (final (media, reminds) in [('sd', true), ('unknown', true), ('emmc', false)]) {
      testWidgets(
        '${look.title}: the Storage page of a rig that saves to its internal disk ($media) warns of wear: $reminds',
        (tester) async {
          final container = await showLook(
            tester,
            look,
            _rig([_root, _data(media, mount: '/media/openastroara')]),
          );
          expect(await follow(tester, look, _storage(look)), isNull);
          expect(find.text('userdata'), findsOneWidget);
          expect(_wears, reminds ? findsOneWidget : findsNothing);
          await closeLook(tester, container);
        },
      );
    }

    testWidgets(
      '${look.title}: the Storage page of a rig with no disk for frames warns of wear',
      (tester) async {
        final container = await showLook(tester, look, _rig([_root]));
        expect(await follow(tester, look, _storage(look)), isNull);
        expect(find.text('Internal storage'), findsOneWidget);
        expect(_wears, findsOneWidget);
        await closeLook(tester, container);
      },
    );

    testWidgets(
      '${look.title}: the Storage page of a rig whose disk list cannot be read does not warn of wear',
      (tester) async {
        final rig = _rig([_usbStore, _root]);
        rig.answers.remove(_devices);
        final container = await showLook(tester, look, rig);
        expect(await follow(tester, look, _storage(look)), isNull);
        expect(find.text('Internal storage'), findsNothing);
        expect(_wears, findsNothing);
        await closeLook(tester, container);
      },
    );

    testWidgets(
      '${look.title}: the Storage page of a rig whose disk is not plugged in says only that',
      (tester) async {
        final rig = _rig([_root]);
        rig.answers['/api/v1/storage/space'] = {
          'save_directory': '/media/openastroara',
          'is_fallback': false,
        };
        final container = await showLook(tester, look, rig);
        expect(await follow(tester, look, _storage(look)), isNull);
        expect(find.textContaining('plugged in'), findsOneWidget);
        expect(find.text('Internal storage'), findsNothing);
        expect(_wears, findsNothing);
        await closeLook(tester, container);
      },
    );
  }

  for (final look in Look.values) {
    testWidgets(
      '${look.title}: a frames folder on a disk that gives no size is not called internal storage',
      (tester) async {
        final rig = _rig([_root]);
        rig.answers['/api/v1/storage/space'] = {
          'save_directory': '/media/openastroara',
          'is_fallback': false,
          'free_bytes': 0,
          'total_bytes': 0,
        };
        final container = await showLook(tester, look, rig);
        expect(await follow(tester, look, _storage(look)), isNull);
        expect(find.text('Unknown disk'), findsOneWidget);
        expect(find.text('Internal storage'), findsNothing);
        expect(_wears, findsNothing);
        await closeLook(tester, container);
      },
    );
  }

  testWidgets(
    'a copy can go to the internal disk, and its end does not say to unplug it',
    (tester) async {
      final rig = _rig([_usbStore, _root, _data('emmc')]);
      rig.answers[_copy] = {'state': 'idle'};
      final container = await showLook(tester, Look.full, rig);
      expect(await follow(tester, Look.full, _storage(Look.full)), isNull);
      await _press(tester, find.text('Copy to another disk…'));
      expect(find.text('rootfs'), findsNothing);
      await _press(tester, find.text('userdata'));
      rig.answers[_copy] = {
        'state': 'done',
        'target_uuid': 'DATA-0005',
        'files_copied': 3,
        'bytes_copied': 2600000000,
        'target_released': true,
      };
      await _press(tester, find.widgetWithText(FilledButton, 'Copy'));
      expect(rig.sent[_copy], {'target_uuid': 'DATA-0005', 'folders': <Object>[]});
      expect(find.text('Copied 3 files (2.6 GB).'), findsOneWidget);
      expect(find.text('Safe to unplug the drive.'), findsNothing);
      await closeLook(tester, container);
    },
  );

  // The list is read again when the copy ends: a slow rig has not answered yet.
  for (final (disk, name, unplug) in [
    (_data('emmc'), 'userdata', false),
    (_usbSpare, 'SPARE', true),
  ]) {
    testWidgets(
      'the end of a copy to $name knows that disk while the list cannot be read',
      (tester) async {
        final rig = _rig([_usbStore, _root, disk]);
        rig.answers[_copy] = {'state': 'idle'};
        final container = await showLook(tester, Look.full, rig);
        expect(await follow(tester, Look.full, _storage(Look.full)), isNull);
        await _press(tester, find.text('Copy to another disk…'));
        await _press(tester, find.text(name));
        final job = {'target_uuid': disk['uuid'], 'files_copied': 3, 'bytes_copied': 2600000000};
        rig.answers[_copy] = {...job, 'state': 'copying', 'files_to_copy': 3, 'bytes_to_copy': 2600000000};
        await _press(tester, find.widgetWithText(FilledButton, 'Copy'));
        rig.answers.remove(_devices);
        container.invalidate(storageDevicesProvider);
        rig.answers[_copy] = {...job, 'state': 'done', 'target_released': true};
        await tester.pump(const Duration(seconds: 1));
        await settle(tester);
        expect(find.text('Copied 3 files (2.6 GB).'), findsOneWidget);
        expect(find.text('Safe to unplug the drive.'), unplug ? findsOneWidget : findsNothing);
        await closeLook(tester, container);
      },
    );
  }
}
