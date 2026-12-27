import '../l10n/l10n.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/server.dart';
import '../state/saved_server_state.dart';
import '../state/ws/ws_providers.dart';

/// Where a device stands to the disk the server runs from (#1769).
enum SystemDiskLevel {
  /// On another disk.
  none,

  /// Holds the running system, or lies under it: never offered.
  osPartition,

  /// Another partition of the system's disk: Ara saves to it, never erases it.
  osDiskData,
}

/// What a disk is made of, as far as the server can tell.
enum StorageMedia { emmc, nvme, sd, unknown }

/// §29.1.1 — a block device on the server that could hold ARA data.
class StorageDevice {
  const StorageDevice({
    required this.path,
    required this.removable,
    required bool isSystemDisk,
    required this.isAraStore,
    this.uuid,
    this.label,
    this.model,
    this.fileSystem,
    this.sizeBytes,
    this.mountPoint,
    this.transport,
    SystemDiskLevel? systemDiskLevel,
    this.media = StorageMedia.unknown,
    // An older server says only that it is the system's disk: hands off.
  }) : systemDiskLevel =
           systemDiskLevel ??
           (isSystemDisk ? SystemDiskLevel.osPartition : SystemDiskLevel.none);

  final String path;
  final String? uuid;
  final String? label;
  final String? model;
  final String? fileSystem;
  final int? sizeBytes;
  final String? mountPoint;
  final bool removable;
  final String? transport;
  final bool isAraStore;
  final SystemDiskLevel systemDiskLevel;
  final StorageMedia media;

  /// A partition Ara may save to on the disk the server runs from.
  bool get isInternal => systemDiskLevel == SystemDiskLevel.osDiskData;

  /// The one rule for every erase and format in the app: never on the disk the
  /// server runs from. The server and its helper refuse it too.
  bool get canErase => systemDiskLevel == SystemDiskLevel.none;

  /// Saving frames to it wears out the card the server runs from. A disk of
  /// unknown kind counts as one.
  bool get wearsOut =>
      isInternal && (media == StorageMedia.sd || media == StorageMedia.unknown);

  /// exFAT (take-the-drive-home) and ext4 (rig-resident) both mount as the
  /// store; anything else needs the §29.1.3 reformat path.
  bool get isMountable => fileSystem == 'ext4' || fileSystem == 'exfat';

  /// A drive with no filesystem at all can be formatted without a label echo.
  bool get isBlank => (fileSystem ?? '').isEmpty;

  bool get selectable => switch (systemDiskLevel) {
        SystemDiskLevel.none => uuid != null || isBlank,
        SystemDiskLevel.osPartition => false,
        // Mounted elsewhere, it is a part of the system (a separate /home).
        SystemDiskLevel.osDiskData => uuid != null &&
            isMountable &&
            (mountPoint == null || isAraStore),
      };

  /// What the user calls this disk: its label, else "Internal storage" for the
  /// server's own disk or the hardware model for any other, else the device
  /// node as a last resort. Never a path when a name exists.
  String friendlyName(AppLocalizations l) {
    if ((label ?? '').isNotEmpty) return label!;
    if (isInternal) return l.shellStorageInternal;
    if ((model ?? '').isNotEmpty) return model!;
    return path;
  }

  /// Secondary line: capacity first (what people compare), then the technical
  /// detail that only matters when something is wrong.
  String detailLine(AppLocalizations l) {
    final bits = <String>[
      if (sizeText(l) case final size when size.isNotEmpty) size,
      if (isInternal && (label ?? '').isNotEmpty) l.storageInternalBit,
      if ((model ?? '').isNotEmpty && ((label ?? '').isNotEmpty || isInternal))
        model!,
      if (isInternal && !isMountable)
        l.storageInternalUnusable(
            isBlank ? l.storageDiskNotFormatted : fileSystem!)
      else if (isBlank)
        l.storageDiskNotFormatted
      else if (!isMountable)
        l.storageDiskNeedsErasing('$fileSystem'),
      if (mountPoint != null && !isAraStore) l.storageDiskInUseAt(mountPoint!),
    ];
    return bits.join(' · ');
  }

  String sizeText(AppLocalizations l) {
    final bytes = sizeBytes;
    if (bytes == null) {
      return '';
    }
    final gb = bytes / (1000 * 1000 * 1000);
    return gb >= 1000
        ? '${l.decimal(gb / 1000, 1)} TB'
        : '${l.decimal(gb, gb >= 10 ? 0 : 1)} GB';
  }

  factory StorageDevice.fromJson(Map<String, dynamic> json) => StorageDevice(
        path: json['path'] as String? ?? '',
        uuid: json['uuid'] as String?,
        label: json['label'] as String?,
        model: json['model'] as String?,
        fileSystem: json['file_system'] as String?,
        sizeBytes: (json['size_bytes'] as num?)?.toInt(),
        mountPoint: json['mount_point'] as String?,
        removable: json['removable'] as bool? ?? false,
        transport: json['transport'] as String?,
        isSystemDisk: json['is_system_disk'] as bool? ?? false,
        isAraStore: json['is_ara_store'] as bool? ?? false,
        systemDiskLevel: switch (json['system_disk_level']) {
          'os_partition' => SystemDiskLevel.osPartition,
          'os_disk_data' => SystemDiskLevel.osDiskData,
          _ => null,
        },
        media: StorageMedia.values.asNameMap()[json['media_kind']] ??
            StorageMedia.unknown,
      );
}

/// What erasing a drive would lose (`GET /storage/contents`). Only a mounted
/// drive can be read; [readable] false means unknown, never zero frames.
class StorageContents {
  const StorageContents({
    required this.readable,
    this.frames = 0,
    this.newestFrameUtc,
    this.framesNotCopied = 0,
  });

  final bool readable;
  final int frames;
  final DateTime? newestFrameUtc;

  /// Saved after the last copy of the whole drive that ARA finished cleanly.
  final int framesNotCopied;

  static const unknown = StorageContents(readable: false);

  factory StorageContents.fromJson(Map<String, dynamic> json) =>
      StorageContents(
        readable: json['readable'] as bool? ?? false,
        frames: (json['frames'] as num?)?.toInt() ?? 0,
        newestFrameUtc:
            DateTime.tryParse(json['newest_frame_utc'] as String? ?? ''),
        framesNotCopied: (json['frames_not_copied'] as num?)?.toInt() ?? 0,
      );
}

/// Outcome of a configure attempt. [code] is the helper's machine-readable
/// reason (`not_ext4`, `label_mismatch`, `device_busy`, `system_disk`, …) so
/// the UI can offer the right next step.
class StorageConfigureOutcome {
  const StorageConfigureOutcome({
    required this.success,
    required this.code,
    this.detail,
    this.saveDirectory,
  });

  final bool success;
  final String code;
  final String? detail;
  final String? saveDirectory;
}

/// What a rescan found. [ran] is false when the save directory was missing or
/// unwritable — [skipReason] then says which, so the UI can explain instead of
/// claiming it found nothing.
class StorageRescanOutcome {
  const StorageRescanOutcome({
    required this.ran,
    required this.framesRecovered,
    this.skipReason,
    this.savePath,
  });

  final bool ran;
  final int framesRecovered;
  final String? skipReason;
  final String? savePath;

  factory StorageRescanOutcome.fromJson(Map<String, dynamic> json) =>
      StorageRescanOutcome(
        ran: json['ran'] == true,
        framesRecovered: (json['frames_recovered'] as num?)?.toInt() ?? 0,
        skipReason: json['skip_reason'] as String?,
        savePath: json['save_path'] as String?,
      );

  /// What to tell the user, in their terms.
  String get message {
    if (!ran) {
      return switch (skipReason) {
        'path_missing' =>
          "That folder isn't there any more. Choose a disk to save to.",
        'path_not_writable' =>
          "Ara can't write to that folder, so it can't check it either.",
        'no_save_directory' => 'Choose a disk to save to first.',
        _ => "Ara couldn't look at your disk.",
      };
    }
    return switch (framesRecovered) {
      0 => 'No frames on this disk that Ara was missing.',
      1 => 'Added 1 frame that was already on this disk.',
      _ => 'Added $framesRecovered frames that were already on this disk.',
    };
  }
}

class StorageDevicesApi {
  StorageDevicesApi(AraServer server, {Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: server.baseUrl,
              connectTimeout: const Duration(seconds: 3),
              // mkfs on a large drive is not instant.
              receiveTimeout: const Duration(minutes: 5),
            ));

  final Dio _dio;

  Future<List<StorageDevice>> list() async {
    final res = await _dio.get<List<dynamic>>('/api/v1/storage/devices');
    return (res.data ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(StorageDevice.fromJson)
        .where((d) => d.path.isNotEmpty)
        .toList();
  }

  Future<StorageContents> contents(String uuid) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/v1/storage/contents',
        queryParameters: {'uuid': uuid});
    return StorageContents.fromJson(res.data ?? const {});
  }

  /// Mount [uuid] as the ARA store. With [format] true the drive is
  /// **erased** and re-made as [filesystem] ('exfat' default, 'ext4' on
  /// request); [confirmLabel] must equal its current label (the server
  /// refuses otherwise).
  Future<StorageConfigureOutcome> configure({
    required String uuid,
    bool format = false,
    String? confirmLabel,
    String? filesystem,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/api/v1/storage/configure',
        data: {
          'uuid': uuid,
          'format': format,
          'confirm_label': ?confirmLabel,
          'filesystem': ?filesystem,
        },
      );
      final data = res.data ?? const <String, dynamic>{};
      return StorageConfigureOutcome(
        success: data['success'] as bool? ?? true,
        code: data['code'] as String? ?? 'ok',
        detail: data['detail'] as String?,
        saveDirectory: data['save_directory'] as String?,
      );
    } on DioException catch (e) {
      // 422 carries the helper's code in `title`, its detail in `detail`.
      final body = e.response?.data;
      if (body is Map) {
        return StorageConfigureOutcome(
          success: false,
          code: body['title'] as String? ?? 'request_failed',
          detail: body['detail'] as String?,
        );
      }
      return StorageConfigureOutcome(
        success: false,
        code: 'request_failed',
        detail: e.message,
      );
    }
  }

  /// User-triggered filesystem check (unmount → fsck → remount). The result
  /// code is 'clean' or 'repaired' on success; exFAT has no journal, so this
  /// is its recovery story after an unclean power cut.
  Future<StorageConfigureOutcome> check({required String uuid}) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/api/v1/storage/check',
        data: {'uuid': uuid},
      );
      final data = res.data ?? const <String, dynamic>{};
      return StorageConfigureOutcome(
        success: data['success'] as bool? ?? true,
        code: data['code'] as String? ?? 'clean',
        detail: data['detail'] as String?,
      );
    } on DioException catch (e) {
      final body = e.response?.data;
      if (body is Map) {
        return StorageConfigureOutcome(
          success: false,
          code: body['title'] as String? ?? 'request_failed',
          detail: body['detail'] as String?,
        );
      }
      return StorageConfigureOutcome(
        success: false,
        code: 'request_failed',
        detail: e.message,
      );
    }
  }

  /// Safe removal: flush + unmount so the drive can be pulled without
  /// losing cached writes. The rig's fstab entry stays — replug automounts.
  Future<StorageConfigureOutcome> eject({required String uuid}) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/api/v1/storage/eject',
        data: {'uuid': uuid},
      );
      final data = res.data ?? const <String, dynamic>{};
      return StorageConfigureOutcome(
        success: data['success'] as bool? ?? true,
        code: data['code'] as String? ?? 'ejected',
        detail: data['detail'] as String?,
      );
    } on DioException catch (e) {
      final body = e.response?.data;
      if (body is Map) {
        return StorageConfigureOutcome(
          success: false,
          code: body['title'] as String? ?? 'request_failed',
          detail: body['detail'] as String?,
        );
      }
      return StorageConfigureOutcome(
        success: false,
        code: 'request_failed',
        detail: e.message,
      );
    }
  }

  /// Ask the server to look at the save directory and catalog any frames
  /// sitting there that it doesn't know about — the case where a user brings
  /// a disk that already has a season of imaging on it.
  Future<StorageRescanOutcome> rescan() async {
    final res = await _dio.post<Map<String, dynamic>>('/api/v1/storage/rescan');
    return StorageRescanOutcome.fromJson(res.data ?? const {});
  }

  void close() => _dio.close(force: true);
}

/// Builds the storage client; tests fake the rig through this.
final storageDevicesApiFactoryProvider =
    Provider<StorageDevicesApi Function(AraServer)>(
  (ref) => StorageDevicesApi.new,
);

/// What is on the drive [uuid], read before the chooser lets it be erased.
final storageContentsProvider = FutureProvider.autoDispose
    .family<StorageContents, String>((ref, uuid) async {
  final server = ref.watch(activeServerProvider);
  if (server == null) {
    return StorageContents.unknown;
  }
  final api = ref.watch(storageDevicesApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api.contents(uuid);
});

final storageDevicesProvider =
    FutureProvider.autoDispose<List<StorageDevice>>((ref) async {
  final server = ref.watch(activeServerProvider);
  if (server == null) {
    return const [];
  }
  // §29 — the daemon watches /sys/block and broadcasts when a drive is
  // plugged or pulled; re-fetch so an unplugged store shows as gone within
  // seconds instead of whenever something else refreshes.
  ref.listen(wsEventsProvider, (prev, next) {
    if (next.asData?.value.type == 'storage.devices_changed') {
      ref.invalidateSelf();
    }
  });
  final api = StorageDevicesApi(server);
  ref.onDispose(api.close);
  return api.list();
});
