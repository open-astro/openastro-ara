import 'package:material_ui/material_ui.dart';

import '../../../util/friendly_error.dart';
import '../../../l10n/l10n.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/profile_api.dart';
import '../../../state/profile_management_state.dart';
import '../../../state/saved_server_state.dart';
import '../../../state/simple_messages_state.dart';
import '../../../state/simple_mode_state.dart';
import '../../../state/settings/panel_save_registry.dart';
import '../../../state/settings/storage_settings_state.dart';
import '../../../services/storage_space_api.dart';
import '../../../theme/ara_colors.dart';
import '../../../services/storage_devices_api.dart';
import '../../../widgets/storage/server_folder_picker.dart';
import '../../../widgets/storage/storage_drive_dialog.dart';
import '../../../widgets/storage/storage_copy_dialog.dart';
import '../../../services/storage_copy_api.dart';
import '../../../widgets/backup/backup_restore_modal.dart';
import '../../../state/backup/backup_stream_state.dart';
import '../../../widgets/settings/editable_field.dart';
import '../../../state/settings/loaded_section.dart';
import '../../../widgets/settings/section_load_state.dart';
import '../../../services/storage_browse_api.dart';
import '../../../widgets/storage/sky_photo_cache_row.dart';
import '../../../widgets/help_icon.dart';
import '../../../widgets/settings/settings_row.dart';
import '../../../widgets/adaptive_controls.dart';

/// Storage panel per §29 — save directory + format + compression + filename
/// template. Phase 12h.6c added the daemon round-trip — values hydrate from
/// the active server on mount and persist back on Save.
class StoragePanel extends ConsumerStatefulWidget {
  const StoragePanel({super.key});

  @override
  ConsumerState<StoragePanel> createState() => _StoragePanelState();
}

class _StoragePanelState extends ConsumerState<StoragePanel>
    with PanelSaveRegistration {
  String? _lastError;

  @override
  void initState() {
    super.initState();
    // Opening keeps edits not saved yet; [_hydrate] (Reload) drops them.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final api = _api();
      if (api != null) {
        ref.read(storageSettingsProvider.notifier).hydrateFromServer(api);
      }
    });
  }

  Future<void> _hydrate() async {
    final api = _api();
    if (api == null) return;
    await ref.read(storageSettingsProvider.notifier).load(api);
  }

  @override
  Future<void> panelSave() => _save();

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    // §29 — block an inverted disk-space pair before it reaches the daemon (the server also rejects it 400).
    if (!ref.read(storageSettingsProvider.notifier).thresholdsValid) {
      setState(
        () => _lastError =
            'Critical disk threshold must be below the warning threshold.',
      );
      messenger.showSnackBar(SnackBar(content: Text(_lastError!)));
      return;
    }
    setState(() => _lastError = null);
    final api = _api();
    if (api == null) {
      setState(
        () => _lastError = 'Not connected — connect to your rig to save this.',
      );
      messenger.showSnackBar(SnackBar(content: Text(_lastError!)));
      return;
    }
    try {
      await ref.read(storageSettingsProvider.notifier).save(api);
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(content: Text('Saved.')));
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _lastError =
            e is SectionNotLoadedException || e is SectionConflictException
            ? e.toString()
            : friendlyError(context.l10n, e, action: context.l10n.actionSave),
      );
      messenger.showSnackBar(SnackBar(content: Text(_lastError!)));
    }
  }

  ProfileApi? _api() {
    return ref.read(profileApiProvider);
  }

  @override
  Widget build(BuildContext context) {
    final section = ref.watch(storageSettingsProvider);
    // A new rig or profile resets the section (migrated_sections.dart), also
    // after a failed load: load it again.
    ref.listen(storageSettingsProvider, (_, next) {
      if (next.source == SectionSource.notLoaded && next.lastFailure == null) {
        _hydrate();
      }
    });
    final n = ref.read(storageSettingsProvider.notifier);
    final s = section.value;
    if (s == null) {
      return SectionNotLoaded(section: section, onRetry: _hydrate);
    }
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        if (section.conflict) SectionConflictBanner(onReload: _hydrate),
        // One destination, stated plainly, with the capacity you'd actually
        // ask about — the Time Machine "backup disk" model. Paths, mount
        // points and filesystems are plumbing; they live behind Advanced.
        const _DestinationCard(),
        ExpansionTile(
          title: Text(
            'Advanced',
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: AraColors.textSecondary),
          ),
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 8),
          children: [
            EditableTextRow(
              label: 'Save folder',
              helpKey: 'session.storage.save_directory',
              currentValue: s.saveDirectory,
              getCanonical: () =>
                  ref.read(storageSettingsProvider).value!.saveDirectory,
              parse: n.setSaveDirectory,
            ),
            SettingsLabelledField(
              field: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final server = ref.read(activeServerProvider);
                    if (server == null) {
                      return;
                    }
                    final picked = await showServerFolderPicker(
                      context,
                      ref,
                      server: server,
                      startPath: s.saveDirectory.isEmpty
                          ? null
                          : s.saveDirectory,
                    );
                    if (picked != null) {
                      n.setSaveDirectory(picked);
                      ref.invalidate(storageSpaceProvider);
                    }
                  },
                  icon: const Icon(Icons.folder_open, size: 16),
                  label: const Text('Choose a folder…'),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SettingsDropdownRow<StorageFileFormat>(
          label: 'File format',
          helpKey: 'session.storage.file_format',
          value: s.fileFormat,
          items: const {
            StorageFileFormat.fits: 'FITS',
            StorageFileFormat.xisf: 'XISF',
          },
          onChanged: (v) {
            if (v != null) n.setFileFormat(v);
          },
        ),
        // #1148 — only XISF compresses; FITS is always written uncompressed
        // (PixInsight can't open tile-compressed FITS).
        if (s.fileFormat == StorageFileFormat.xisf)
          SettingsDropdownRow<StorageCompression>(
            label: 'Compression',
            helpKey: 'session.storage.compression',
            value: s.compression,
            items: const {
              StorageCompression.off: 'Off',
              StorageCompression.zstd: 'Lossless (Zstandard)',
            },
            onChanged: (v) {
              if (v != null) n.setCompression(v);
            },
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: SettingsLabelledField(
            field: Text(
              s.fileFormat == StorageFileFormat.xisf
                  ? 'PixInsight reads compressed XISF directly.'
                  : 'FITS is always written uncompressed. Pick XISF to compress frames.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: AraColors.textSecondary),
            ),
          ),
        ),
        const SettingsRow(
          label: 'File naming',
          helpKey: 'session.filenames.always_written',
          value: 'Folders and filenames',
          hint: 'Edit in Your night → File naming',
        ),
        const SettingsSectionHeader('Warn me when space runs low'),
        EditableNumberRow(
          label: 'Warn below (GB free)',
          helpKey: 'session.storage.min_free_disk_warn_gb',
          currentValue: s.minFreeDiskWarnGb.toString(),
          getCanonical: () => ref
              .read(storageSettingsProvider)
              .value!
              .minFreeDiskWarnGb
              .toString(),
          parse: (v) {
            final gb = int.tryParse(v.trim());
            if (gb != null) n.setMinFreeDiskWarnGb(gb);
          },
        ),
        EditableNumberRow(
          label: 'Critical below (GB free)',
          helpKey: 'session.storage.min_free_disk_critical_gb',
          currentValue: s.minFreeDiskCriticalGb.toString(),
          getCanonical: () => ref
              .read(storageSettingsProvider)
              .value!
              .minFreeDiskCriticalGb
              .toString(),
          parse: (v) {
            final gb = int.tryParse(v.trim());
            if (gb != null) n.setMinFreeDiskCriticalGb(gb);
          },
        ),
        const SettingsSectionHeader('Preview cache'),
        const _PreviewCacheRow(),
        const SkyPhotoCacheRow(),
        const SettingsSectionHeader('Backups'),
        EditableNumberRow(
          label: 'Keep backup snapshots',
          helpKey: 'session.storage.backup_retention_count',
          currentValue: s.backupRetentionCount.toString(),
          getCanonical: () => ref
              .read(storageSettingsProvider)
              .value!
              .backupRetentionCount
              .toString(),
          parse: (v) {
            final count = int.tryParse(v.trim());
            if (count != null) n.setBackupRetentionCount(count);
          },
        ),
        const SettingsSectionHeader('Fault history'),
        EditableNumberRow(
          label: 'Keep fault history (days)',
          helpKey: 'session.storage.fault_log_retention_days',
          currentValue: s.faultLogRetentionDays.toString(),
          getCanonical: () => ref
              .read(storageSettingsProvider)
              .value!
              .faultLogRetentionDays
              .toString(),
          parse: (v) {
            final days = int.tryParse(v.trim());
            if (days != null) n.setFaultLogRetentionDays(days);
          },
        ),
        const SizedBox(height: 24),
        if (_lastError != null) ...[
          Text(
            _lastError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 12),
        ],
        // Save lives in the settings-shell header (PanelSaveRegistration) —
        // fixed chrome, always visible, no scrolling to find it.
        const SizedBox(height: 24),
        const SettingsSectionHeader(
          'Copy frames to this computer as they arrive',
        ),
        Consumer(
          builder: (context, ref, _) {
            final stream = ref.watch(backupStreamProvider);
            final n = ref.read(backupStreamProvider.notifier);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SettingsSwitchRow(
                  label: 'Stream new frames to this device',
                  helpKey: 'session.storage.backup_stream',
                  value: stream.enabled,
                  hint:
                      'Mirror every captured FITS to this desktop as the night '
                      'runs — a dead imaging drive then costs at most the frame '
                      'being captured when it failed.',
                  onChanged: (v) => n.setEnabled(v),
                ),
                if (stream.enabled) ...[
                  EditableTextRow(
                    label: 'Backup folder',
                    helpKey: 'session.storage.backup_stream_folder',
                    currentValue: stream.localRoot,
                    getCanonical: () =>
                        ref.read(backupStreamProvider).localRoot,
                    parse: n.setLocalRoot,
                  ),
                  EditableTextRow(
                    label: 'Bandwidth cap (Mbps, 0 = unlimited)',
                    helpKey: 'session.storage.backup_stream_mbps',
                    currentValue: stream.maxMbps.toString(),
                    getCanonical: () =>
                        ref.read(backupStreamProvider).maxMbps.toString(),
                    parse: (str) {
                      final v = int.tryParse(str);
                      if (v != null) n.setMaxMbps(v);
                    },
                  ),
                ],
                // The problem line renders even when disabled — an auto-disable
                // (another desktop took the slot) must explain itself, not just
                // silently flip the toggle off.
                if (stream.enabled || stream.problem != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      stream.problem ??
                          (stream.active
                              ? 'Streaming — ${stream.pendingCount} pending, '
                                    '${stream.syncedThisSession} synced this session '
                                    '(${(stream.syncedBytesThisSession / (1024 * 1024)).toStringAsFixed(1)} MB)'
                                    '${stream.measuredMbps != null ? ', link ≈ ${stream.measuredMbps!.toStringAsFixed(0)} Mbps' : ''}.'
                              : 'Starting…'),
                      style: TextStyle(
                        color: stream.problem != null
                            ? Theme.of(context).colorScheme.error
                            : Theme.of(context).textTheme.bodySmall?.color,
                        fontSize: 12,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 24),
        const SettingsSectionHeader('Backup & Restore'),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            'Back up your profile configuration (settings + sequences) to a ZIP '
            'snapshot on Ara, download a snapshot, or restore one.',
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: AraColors.textSecondary),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const BackupRestoreModal(),
            ),
            icon: const Icon(Icons.backup, size: 16),
            label: const Text('Open Backup & Restore'),
          ),
        ),
      ],
    );
  }
}

/// §29 — where frames go, said the way a person would ask it: the drive's
/// name, how much room is left, and one way to change it. Everything else
/// (device paths, mount points, filesystems) lives behind Advanced or inside
/// the chooser, because it is plumbing.
class _DestinationCard extends ConsumerWidget {
  const _DestinationCard();

  static String _size(int bytes) {
    final gb = bytes / (1000 * 1000 * 1000);
    return gb >= 1000
        ? '${(gb / 1000).toStringAsFixed(2)} TB'
        : '${gb.toStringAsFixed(gb >= 10 ? 0 : 1)} GB';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final space = ref.watch(storageSpaceProvider);
    final devices = ref.watch(storageDevicesProvider);
    final theme = Theme.of(context);

    final current = devices.asData?.value
        .where((d) => d.isAraStore)
        .cast<StorageDevice?>()
        .firstWhere((_) => true, orElse: () => null);
    final folder = space.asData?.value;
    final free = folder?.freeBytes;
    final total = folder?.totalBytes;
    final hasFigures = free != null && total != null && total > 0;
    // With no store, frames go to a folder on the server's own disk, once the
    // list says there is none and the folder is there.
    final wearing =
        current?.wearsOut ?? (devices.asData != null && hasFigures);
    final usedFraction = (free != null && total != null && total > 0)
        ? 1 - (free / total)
        : null;

    // Name it the way the user labelled it, not /dev/sdb1. friendlyName owns
    // the label→model→path fallback (including empty strings) — one place.
    final title =
        current?.friendlyName(context.l10n) ??
        ((folder?.isFallback ?? false)
            ? 'Server default folder'
            : devices.asData == null && devices.isLoading
            ? context.l10n.shellStorageReading
            : devices.asData == null || (folder != null && !hasFigures)
            ? context.l10n.shellStorageUnknownDisk
            : context.l10n.shellStorageInternal);

    final subtitle = space.when(
      loading: () => 'Reading…',
      error: (_, _) => 'Could not read the server\'s storage',
      data: (v) {
        if (v == null) {
          return 'Not connected to a server';
        }
        if (free == null || total == null) {
          return 'Unavailable — is the drive plugged in?';
        }
        return '${_size(free)} available of ${_size(total)}';
      },
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(
          color: AraColors.textSecondary.withValues(alpha: 0.35),
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(builder: (context, box) {
            final what = Row(
            children: [
              Icon(
                current == null
                    ? Icons.sd_card
                    : current.isInternal
                    ? Icons.storage
                    : Icons.usb,
                size: 32,
                color: AraColors.textSecondary,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Frames are saved to',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AraColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AraColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            );
            final buttons = Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                // "Look again at what's on this disk" — for the user who
                // plugs in a drive that already holds a season of frames.
                _RescanButton(),
                StorageCheckDiskButton(),
                StorageEjectButton(),
                FilledButton(
                  onPressed: () => showStorageDriveDialog(context, ref),
                  child: const Text('Change…'),
                ),
              ],
            );
            return box.maxWidth < MediaQuery.textScalerOf(context).scale(680)
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [what, buttons],
                  )
                : Row(
                    spacing: 8,
                    children: [Expanded(child: what), buttons],
                  );
          }),
          if (usedFraction != null) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: usedFraction.clamp(0.0, 1.0),
                minHeight: 8,
                backgroundColor: AraColors.textSecondary.withValues(alpha: 0.2),
              ),
            ),
          ],
          if (current != null) ...[
            const SizedBox(height: 12),
            const _CopyRow(),
          ],
          if (wearing) ...[
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.info_outline,
                  size: 16,
                  color: AraColors.accentBusy,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    storageInternalReminder(context.l10n),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AraColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Disk-to-disk copy entry point; while a copy runs on the server it shows
/// its progress here too, so closing the dialog never hides it.
class _CopyRow extends ConsumerWidget {
  const _CopyRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(storageCopyStatusProvider).asData?.value;
    final theme = Theme.of(context);
    if (status != null && status.isRunning) {
      final fraction = status.fraction;
      return Row(
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: AdaptiveProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              fraction == null
                  ? 'Copying to another disk…'
                  : 'Copying to another disk… ${(fraction * 100).round()}%',
              style: theme.textTheme.bodySmall,
            ),
          ),
          TextButton(
            onPressed: () => showStorageCopyDialog(context),
            child: const Text('Show'),
          ),
        ],
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        onPressed: () => showStorageCopyDialog(context),
        icon: const Icon(Icons.copy_all, size: 16),
        label: const Text('Copy to another disk…'),
      ),
    );
  }
}

/// Runs the server-side §28.8 scan on demand and reports what it found in a
/// snackbar. Spins in place while the walk runs — a big library takes a
/// couple of seconds on a Pi.
/// §29 safe removal — flush + unmount before pulling the take-home drive.
/// Linux caches writes; yanking a mounted drive can lose the last seconds
/// of the night and leaves the exFAT dirty bit set.
class StorageEjectButton extends ConsumerStatefulWidget {
  const StorageEjectButton({
    super.key,
    this.label = 'Eject',
    this.enabled = true,
    this.minHeight,
  });

  /// Simple Mode hosts this with its own words, no-rig state and 44 pt height.
  final String label;
  final bool enabled;
  final double? minHeight;

  @override
  ConsumerState<StorageEjectButton> createState() => _EjectButtonState();
}

class _EjectButtonState extends ConsumerState<StorageEjectButton> {
  bool _busy = false;

  Future<void> _run() async {
    final server = ref.read(activeServerProvider);
    if (server == null) return;
    final devices = ref.read(storageDevicesProvider).asData?.value;
    final store = devices
        ?.where((d) => d.isAraStore && d.uuid != null)
        .toList();
    final notify = userNotifier(context);
    final l10n = context.l10n;
    if (store == null || store.isEmpty) {
      notify(l10n.storageNoDriveEject, refused: true);
      return;
    }
    setState(() => _busy = true);
    final api = ref.read(storageDevicesApiFactoryProvider)(server);
    try {
      final outcome = await api.eject(uuid: store.first.uuid!);
      if (!mounted) return;
      ref.invalidate(storageSpaceProvider);
      ref.invalidate(storageDevicesProvider);
      notify(
        outcome.success
            ? store.first.isInternal
                  ? l10n.storageEjectedInternal
                  : l10n.storageEjected
            : outcome.code == 'device_busy'
            ? l10n.storageEjectBusy
            : l10n.storageEjectFailed(outcome.detail ?? outcome.code),
        error: !outcome.success,
        snackBarRed: false,
      );
    } catch (e) {
      notify(
        friendlyError(l10n, e, action: l10n.storageEjectAction),
        error: true,
        snackBarRed: false,
      );
    } finally {
      api.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: _busy || !widget.enabled ? null : _run,
      style: widget.minHeight == null
          ? null
          : OutlinedButton.styleFrom(minimumSize: Size(0, widget.minHeight!)),
      icon: _busy
          ? const SizedBox(
              width: 14,
              height: 14,
              child: AdaptiveProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.eject, size: 16),
      label: Text(widget.label),
    );
  }
}

/// §29 user-triggered filesystem check. exFAT (the take-home format) has no
/// journal, so after a field power cut this is how the drive gets healthy —
/// deliberately a button, never an automatic scan.
class StorageCheckDiskButton extends ConsumerStatefulWidget {
  const StorageCheckDiskButton({
    super.key,
    this.label = 'Check disk',
    this.enabled = true,
    this.minHeight,
    this.confirm,
  });

  final String label;
  final bool enabled;
  final double? minHeight;

  /// Asks before the check; the dialog when null. Simple Mode asks inline.
  final Future<bool> Function()? confirm;

  @override
  ConsumerState<StorageCheckDiskButton> createState() =>
      _CheckDiskButtonState();
}

class _CheckDiskButtonState extends ConsumerState<StorageCheckDiskButton> {
  bool _busy = false;

  Future<bool?> _askInDialog() => showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.l10n.storageCheckTitle),
      content: Text(context.l10n.storageCheckBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Check disk'),
        ),
      ],
    ),
  );

  Future<void> _run() async {
    final server = ref.read(activeServerProvider);
    if (server == null) return;
    final devices = ref.read(storageDevicesProvider).asData?.value;
    final store = devices
        ?.where((d) => d.isAraStore && d.uuid != null)
        .toList();
    final notify = userNotifier(context);
    final l10n = context.l10n;
    if (store == null || store.isEmpty) {
      notify(l10n.storageNoDriveCheck, refused: true);
      return;
    }
    final proceed = await (widget.confirm?.call() ?? _askInDialog());
    if (proceed != true || !mounted) return;
    setState(() => _busy = true);
    final api = ref.read(storageDevicesApiFactoryProvider)(server);
    try {
      final outcome = await api.check(uuid: store.first.uuid!);
      if (!mounted) return;
      ref.invalidate(storageSpaceProvider);
      notify(
        outcome.success
            ? (outcome.code == 'repaired'
                  // Simple Mode has no Find frames on disk to point at.
                  ? ref.read(simpleModeActiveProvider)
                        ? l10n.storageCheckRepairedSimple
                        : l10n.storageCheckRepaired
                  : l10n.storageCheckClean)
            : l10n.storageCheckFailed(
                // #1764 — the helper's code, in words, as the drive and copy dialogs say it.
                outcome.code == 'exfat_unsupported'
                    ? l10n.storageConfigureExfatUnsupported
                    : outcome.detail ?? outcome.code,
              ),
        error: !outcome.success,
        snackBarRed: false,
      );
    } catch (e) {
      notify(
        friendlyError(l10n, e, action: l10n.storageCheckAction),
        error: true,
        snackBarRed: false,
      );
    } finally {
      api.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: _busy || !widget.enabled ? null : _run,
      style: widget.minHeight == null
          ? null
          : OutlinedButton.styleFrom(minimumSize: Size(0, widget.minHeight!)),
      child: _busy
          ? const SizedBox(
              width: 14,
              height: 14,
              child: AdaptiveProgressIndicator(strokeWidth: 2),
            )
          : Text(widget.label),
    );
  }
}

class _RescanButton extends ConsumerStatefulWidget {
  @override
  ConsumerState<_RescanButton> createState() => _RescanButtonState();
}

class _RescanButtonState extends ConsumerState<_RescanButton> {
  bool _busy = false;

  Future<void> _run() async {
    final server = ref.read(activeServerProvider);
    if (server == null) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final api = StorageDevicesApi(server);
    try {
      final outcome = await api.rescan();
      if (!mounted) return;
      if (outcome.ran && outcome.framesRecovered > 0) {
        // The library just changed — anything watching space/devices should
        // reflect the recovered frames.
        ref.invalidate(storageSpaceProvider);
      }
      messenger.showSnackBar(SnackBar(content: Text(outcome.message)));
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            friendlyError(
              context.l10n,
              e,
              action: context.l10n.actionCheckDisk,
            ),
          ),
        ),
      );
    } finally {
      api.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: _busy ? null : _run,
      child: _busy
          ? const SizedBox(
              width: 14,
              height: 14,
              child: AdaptiveProgressIndicator(strokeWidth: 2),
            )
          : const Text('Find frames on disk'),
    );
  }
}

/// §65.4 preview-cache size, live from the server, so "Clean cache" shows
/// what it would actually free before the user commits.
final storageCacheProvider = FutureProvider.autoDispose<StorageCacheInfo?>((
  ref,
) async {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = StorageBrowseApi(server);
  ref.onDispose(api.close);
  return api.fetchCacheInfo();
});

/// "Preview cache" row — current size + a Clean cache button, with the §69
/// ⓘ help (hover for the short version, tap for the full story).
class _PreviewCacheRow extends ConsumerStatefulWidget {
  const _PreviewCacheRow();

  @override
  ConsumerState<_PreviewCacheRow> createState() => _PreviewCacheRowState();
}

class _PreviewCacheRowState extends ConsumerState<_PreviewCacheRow> {
  bool _cleaning = false;

  String _size(StorageCacheInfo info) {
    final mb = info.bytes / 1e6;
    final size = mb >= 1000
        ? '${(mb / 1000).toStringAsFixed(2)} GB'
        : '${mb.toStringAsFixed(0)} MB';
    return '$size · ${info.files} file${info.files == 1 ? '' : 's'}';
  }

  Future<void> _clean() async {
    final server = ref.read(activeServerProvider);
    if (server == null) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _cleaning = true);
    final api = StorageBrowseApi(server);
    try {
      final freed = await api.clearCache();
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            freed.files == 0
                ? 'Preview cache was already empty.'
                : 'Cleaned the preview cache — freed ${_size(freed)}.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            friendlyError(
              context.l10n,
              e,
              action: context.l10n.actionCleanPreviewCache,
            ),
          ),
        ),
      );
    } finally {
      api.close();
      if (mounted) setState(() => _cleaning = false);
      ref.invalidate(storageCacheProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cache = ref.watch(storageCacheProvider);
    final info = cache.asData?.value;
    final String sizeText;
    if (cache.isLoading) {
      sizeText = 'Measuring…';
    } else if (info == null) {
      sizeText = cache.hasError ? 'Size unavailable' : 'Connect to a server';
    } else if (info.files == 0) {
      sizeText = 'Empty';
    } else {
      sizeText = _size(info);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: SettingsLabelledField(
        label: Row(
          children: [
            Flexible(
              child: Text(
                'Thumbnails + previews',
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: AraColors.textSecondary),
              ),
            ),
            const HelpIcon(helpKey: 'session.storage.preview_cache'),
          ],
        ),
        field: Row(
          children: [
            Expanded(child: Text(sizeText)),
            OutlinedButton.icon(
              onPressed: _cleaning || info == null || info.files == 0
                  ? null
                  : _clean,
              icon: _cleaning
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: AdaptiveProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cleaning_services_outlined, size: 16),
              label: Text(_cleaning ? 'Cleaning…' : 'Clean cache'),
            ),
          ],
        ),
      ),
    );
  }
}
