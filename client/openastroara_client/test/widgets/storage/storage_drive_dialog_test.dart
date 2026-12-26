import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/storage_devices_api.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/widgets/storage/storage_drive_dialog.dart';

const _server = AraServer(hostname: 'rig', port: 1);

/// Refuses every switch, so the list stays open after one.
class _Api extends StorageDevicesApi {
  _Api() : super(_server);
  final calls = <String>[];

  /// Holds the answer back until it completes.
  Completer<void>? hold;

  @override
  Future<StorageConfigureOutcome> configure({
    required String uuid,
    bool format = false,
    String? confirmLabel,
    String? filesystem,
  }) async {
    calls.add('$uuid format=$format');
    await hold?.future;
    return const StorageConfigureOutcome(success: false, code: 'device_busy');
  }

  @override
  Future<StorageContents> contents(String uuid) async =>
      const StorageContents(readable: true);

  @override
  void close() {}
}

/// A partition of the disk the rig runs from, as the rig describes it.
StorageDevice _internal({
  String? label = 'userdata',
  String? model,
  String? format = 'ext4',
  String? mount,
  String? media = 'emmc',
  String level = 'os_disk_data',
  bool store = false,
}) => StorageDevice.fromJson({
  'path': '/dev/mmcblk0p5',
  'uuid': format == null ? null : 'DATA',
  'label': label,
  'model': model,
  'file_system': format,
  'size_bytes': 222000000000,
  'mount_point': mount,
  'removable': false,
  'is_system_disk': level != 'none',
  'is_ara_store': store,
  'system_disk_level': level,
  'media_kind': media,
});

/// The disk list on its own: in place as in Simple, or as Standard's dialog.
Future<_Api> _pump(
  WidgetTester tester,
  List<StorageDevice> Function() disks, {
  bool inline = true,
  Locale? locale,
}) async {
  final api = _Api();
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        activeServerProvider.overrideWithValue(_server),
        storageDevicesApiFactoryProvider.overrideWithValue((_) => api),
        storageDevicesProvider.overrideWith((ref) async => disks()),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: inline
              ? SingleChildScrollView(child: StorageDriveChooser(onClose: () {}))
              : const StorageDriveChooser(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return api;
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.pumpAndSettle();
  await tester.tap(what, warnIfMissed: false);
  await tester.pumpAndSettle();
}

final _row = find.byType(ListTile);
final _use = find.widgetWithText(FilledButton, 'Use Disk');
final _ask = find.byKey(const Key('storage-internal-ask-confirm'));

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  const disk = StorageDevice(
    path: '/dev/sdc1',
    uuid: '6EF6-FD21',
    label: 'ARA-DISK',
    removable: true,
    isSystemDisk: false,
    isAraStore: false,
  );

  StorageConfigureOutcome failure(String code, [String? detail]) =>
      StorageConfigureOutcome(success: false, code: code, detail: detail);

  test('a busy current store says the switch is what is blocked', () {
    final text = storageConfigureMessage(en,
        failure('device_busy', 'previous_store'), disk);
    expect(text, contains('frames are saved to now is in use'));
    expect(text, contains('switch'));
  });

  test('a busy chosen disk keeps the plain in-use message', () {
    expect(storageConfigureMessage(en, failure('device_busy'), disk),
        'The disk is in use. Close anything reading it, then try again.');
  });

  test('a server without exFAT support names ext4 as the way forward', () {
    expect(storageConfigureMessage(en, failure('exfat_unsupported'), disk),
        'This server can\'t read exFAT drives. Erase the drive as ext4 and ARA can use it.');
  });

  test('an unknown code falls back to the helper detail, then the disk name', () {
    expect(storageConfigureMessage(en, failure('odd', 'helper said so'), disk),
        'helper said so');
    expect(storageConfigureMessage(en, failure('odd'), disk),
        'Could not use ARA-DISK.');
  });

  for (final inline in [true, false]) {
    testWidgets(
      'nothing on the internal disk can be erased, whatever is on it (in place: $inline)',
      (tester) async {
        for (final media in ['emmc', 'nvme', 'sd', 'unknown']) {
          for (final format in ['ext4', 'exfat', 'ntfs', 'swap', null]) {
            final why = '$format on $media';
            final api = await _pump(
              tester,
              () => [_internal(format: format, media: media)],
              inline: inline,
            );
            expect(_row, findsOneWidget, reason: why);
            await _tap(tester, _row);
            expect(find.byType(SwitchListTile), findsNothing, reason: why);
            expect(find.byType(TextField), findsNothing, reason: why);
            expect(find.byType(RadioListTile<String>), findsNothing, reason: why);
            expect(find.text('Erase and Use Disk'), findsNothing, reason: why);
            await _tap(tester, _use);
            if (_ask.evaluate().isNotEmpty) await _tap(tester, _ask);
            final usable = format == 'ext4' || format == 'exfat';
            expect(api.calls, [if (usable) 'DATA format=false'], reason: why);
            expect(
              find.textContaining('Ara never erases the internal disk'),
              usable ? findsNothing : findsOneWidget,
              reason: why,
            );
          }
        }
      },
    );
  }

  testWidgets('a disk that turns out to be internal loses its erase step', (
    tester,
  ) async {
    var level = 'none';
    final api = await _pump(tester, () => [_internal(level: level)]);
    await _tap(tester, _row);
    await _tap(tester, find.byType(SwitchListTile));
    await tester.enterText(find.byType(TextField), 'userdata');
    await tester.pumpAndSettle();
    expect(find.text('Erase and Use Disk'), findsOneWidget);
    level = 'os_disk_data';
    await _tap(tester, find.text('Rescan'));
    expect(find.byType(TextField), findsNothing);
    await _tap(tester, _use);
    expect(api.calls, ['DATA format=false']);
  });

  testWidgets(
    'an internal partition the system uses says where, and cannot be picked',
    (tester) async {
      final api = await _pump(tester, () => [_internal(mount: '/home')]);
      expect(find.textContaining('in use at /home'), findsOneWidget);
      await _tap(tester, _row);
      expect(find.byIcon(Icons.check_circle), findsNothing);
      await _tap(tester, _use);
      expect(api.calls, isEmpty);
    },
  );

  testWidgets(
    'the internal partition that frames go to now is not greyed out',
    (tester) async {
      await _pump(
        tester,
        () => [_internal(mount: '/media/openastroara', store: true)],
      );
      expect(find.text('In use'), findsOneWidget);
      expect(tester.widget<ListTile>(_row).enabled, isTrue);
    },
  );

  testWidgets(
    'an internal partition with no label is called Internal storage, not its path or its chip',
    (tester) async {
      await _pump(tester, () => [_internal(label: null, model: 'NV2 500G')]);
      expect(find.text('Internal storage'), findsOneWidget);
      expect(find.text('222 GB · NV2 500G'), findsOneWidget);
    },
  );

  testWidgets(
    'an SD card or a disk of unknown kind asks first, eMMC and NVMe do not',
    (tester) async {
      for (final (media, asks) in [
        ('sd', true),
        ('unknown', true),
        ('floppy', true),
        (null, true),
        ('emmc', false),
        ('nvme', false),
      ]) {
        final api = await _pump(tester, () => [_internal(media: media)]);
        await _tap(tester, _row);
        await _tap(tester, _use);
        expect(_ask, asks ? findsOneWidget : findsNothing, reason: '$media');
        expect(api.calls, hasLength(asks ? 0 : 1), reason: '$media');
        expect(
          find.textContaining("Ara can't tell what kind of disk this is"),
          asks && media != 'sd' ? findsOneWidget : findsNothing,
          reason: '$media',
        );
      }
    },
  );

  testWidgets('while the question is open there is one way on and one way back', (
    tester,
  ) async {
    await _pump(tester, () => [_internal(media: 'sd')]);
    await _tap(tester, _row);
    await _tap(tester, _use);
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    // Another pick starts over, with nothing asked yet.
    await _tap(tester, _row);
    expect(_ask, findsNothing);
    expect(_use, findsOneWidget);
  });

  // A phone gets the dialog too: Simple's All settings opens Standard's page.
  for (final (where, inline, size) in [
    ('a phone', true, const Size(320, 1400)),
    ("Standard's smallest window", false, const Size(1280, 668)),
    ('the dialog on an upright phone', false, const Size(390, 844)),
    ('the dialog on a sideways phone', false, const Size(844, 390)),
  ]) {
    testWidgets('the SD card question fits $where at 2x text', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final api = await _pump(
        tester,
        () => [_internal(media: 'unknown')],
        inline: inline,
      );
      await _tap(tester, _row);
      await _tap(tester, _use);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(_ask).height, greaterThanOrEqualTo(44));
      // Both answers can be reached and pressed.
      await _tap(tester, find.text('Cancel'));
      expect(_ask, findsNothing);
      await _tap(tester, _use);
      await tester.ensureVisible(_ask);
      await tester.pumpAndSettle();
      await tester.tap(_ask);
      await tester.pumpAndSettle();
      expect(api.calls, ['DATA format=false']);
      expect(tester.takeException(), isNull);
    });
  }

  // Both lines come after every disk, so a low window has them past its edge.
  for (final (where, size, text, disks) in [
    ('a sideways phone', const Size(844, 390), 1.0, 2),
    ('an upright phone with large text', const Size(390, 844), 2.0, 3),
    ("Standard's smallest window with large text", const Size(1280, 668), 1.5, 4),
  ]) {
    testWidgets(
      'the dialog on $where shows that it is connecting, then why that failed',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = text;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final api = await _pump(
          tester,
          () => [
            for (var i = 0; i < disks; i++)
              StorageDevice(
                path: '/dev/sd$i',
                uuid: 'USB$i',
                label: 'DISK$i',
                fileSystem: 'exfat',
                removable: true,
                isSystemDisk: false,
                isAraStore: i == 0,
              ),
          ],
          inline: false,
        );
        void inView(String line) {
          final at = tester.getRect(find.text(line));
          final view = tester.getRect(find.byType(SingleChildScrollView));
          expect(at.top, greaterThanOrEqualTo(view.top), reason: line);
          expect(at.bottom, lessThanOrEqualTo(view.bottom), reason: line);
        }

        await _tap(tester, find.text('DISK1'));
        api.hold = Completer();
        await tester.tap(_use);
        await tester.pump();
        await tester.pump();
        inView('Connecting the disk…');
        api.hold!.complete();
        await tester.pumpAndSettle();
        inView('The disk is in use. Close anything reading it, then try again.');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('the internal disk and its question are in Brazilian Portuguese', (
    tester,
  ) async {
    await _pump(
      tester,
      () => [_internal(media: 'unknown')],
      locale: const Locale('pt', 'BR'),
    );
    expect(find.text('222 GB · disco interno'), findsOneWidget);
    await _tap(tester, _row);
    await _tap(tester, find.widgetWithText(FilledButton, 'Usar disco'));
    expect(
      find.text('Salvar os quadros no armazenamento interno?'),
      findsOneWidget,
    );
    expect(find.textContaining('desgasta cartões SD'), findsOneWidget);
    expect(find.text('Usar mesmo assim'), findsOneWidget);
  });
}
