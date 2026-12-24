part of '../action.dart';

typedef BackupDelivery = Future<bool> Function(String archivePath);

/// Returns the archive to restore, or null when the user backed out. A source
/// that downloads writes to [downloadPath], which is removed afterwards.
typedef BackupFetch = Future<String?> Function(String downloadPath);

DatabaseSnapshot _withoutCloudManagedProfiles(DatabaseSnapshot snapshot) {
  final cloudIds = snapshot.profiles
      .where((item) => isCloudManagedProfileId(item.id))
      .map((item) => item.id)
      .toSet();
  if (cloudIds.isEmpty) return snapshot;
  bool owned(int? profileId) =>
      profileId != null && cloudIds.contains(profileId);
  return snapshot.copyWith(
    profiles: snapshot.profiles
        .where((item) => !cloudIds.contains(item.id))
        .toList(),
    rules: snapshot.rules.where((item) => !owned(item.profileId)).toList(),
    disabledRules: snapshot.disabledRules
        .where((item) => !cloudIds.contains(item.profileId))
        .toList(),
    proxyGroups: snapshot.proxyGroups
        .where((item) => !owned(item.profileId))
        .toList(),
    proxyDialers: snapshot.proxyDialers
        .where((item) => !cloudIds.contains(item.profileId))
        .toList(),
  );
}

@Riverpod(keepAlive: true)
class BackupAction extends _$BackupAction {
  @override
  void build() {}

  Future<bool> backup(BackupDelivery deliver) {
    return _withWorkDir((workDir) async {
      return deliver(await _createArchive(workDir));
    });
  }

  Future<bool> restore(RestoreOption option, BackupFetch fetch) {
    return _withWorkDir((workDir) async {
      final archivePath = await fetch(join(workDir, 'download.zip'));
      if (archivePath == null) {
        return false;
      }
      final stagingDirPath = join(workDir, 'staging');
      final MigrationData data;
      try {
        data = await restoreTask((
          archivePath: archivePath,
          stagingDirPath: stagingDirPath,
          includeIconSets: option == RestoreOption.all,
        ));
      } on BackupException catch (e) {
        throw _backupError(e);
      }
      await applyRestore(data, option, stagingDirPath: stagingDirPath);
      return true;
    });
  }

  Future<bool> _withWorkDir(Future<bool> Function(String workDir) run) async {
    final workDir = Directory(join(await appPath.tempPath, 'backup$uniqueId'));
    await workDir.create(recursive: true);
    try {
      return await run(workDir.path);
    } finally {
      await workDir.safeDelete(recursive: true);
      await _discardLegacyStaging();
    }
  }

  /// Earlier versions staged restores in the home directory and never removed
  /// the downloaded archive.
  Future<void> _discardLegacyStaging() async {
    final homeDirPath = await appPath.homeDirPath;
    await File(join(homeDirPath, 'backup.zip')).safeDelete();
    await Directory(join(homeDirPath, 'restore')).safeDelete(recursive: true);
  }

  MessageException _backupError(BackupException error) {
    return MessageException(switch (error.failure) {
      BackupFailure.invalid => currentAppLocalizations.invalidBackupFile,
      BackupFailure.newerVersion =>
        currentAppLocalizations.backupFromNewerVersion,
      BackupFailure.tooManyEntries =>
        currentAppLocalizations.backupTooManyFiles(maxBackupEntries),
      BackupFailure.tooLarge => currentAppLocalizations.backupTooLarge(
        maxBackupExtractedBytes ~/ (1024 * 1024),
      ),
    });
  }

  Future<String> _createArchive(String workDir) async {
    final databaseSnapshotPath = join(workDir, backupDatabaseName);
    await database.customStatement('VACUUM INTO ?', [databaseSnapshotPath]);
    final (profiles, scriptIds, providers, mitmModules) = await (
      database.profilesDao.query().get(),
      database.scriptsDao.query().map((item) => item.id).get(),
      database.clashProvidersDao.query().get(),
      database.mitmModulesDao.query().get(),
    ).wait;
    final cloudProfileIds = profiles
        .where((item) => isCloudManagedProfileId(item.id))
        .map((item) => item.id)
        .toList();
    final profileIds = profiles
        .where((item) => !isCloudManagedProfileId(item.id))
        .map((item) => item.id);
    await _stripCloudProfilesFromSnapshot(
      databaseSnapshotPath,
      cloudProfileIds,
    );
    final configMap = ref
        .read(configProvider)
        .copyWith
        .tailscale(authKey: '')
        .toJson();
    configMap['version'] = await preferences.getVersion();
    final archivePath = join(workDir, 'backup.zip');
    try {
      await backupTask((
        archivePath: archivePath,
        configMap: configMap,
        databaseSnapshotPath: databaseSnapshotPath,
        homeDirPath: await appPath.homeDirPath,
        entries: BackupEntries.of(
          profileIds: profileIds,
          scriptIds: scriptIds,
          providers: providers,
          mitmModules: mitmModules,
        ),
      ));
    } on BackupException catch (e) {
      throw _backupError(e);
    }
    return archivePath;
  }

  Future<void> _stripCloudProfilesFromSnapshot(
    String databaseSnapshotPath,
    List<int> profileIds,
  ) async {
    if (profileIds.isEmpty) return;
    await database.customStatement(
      'ATTACH DATABASE ? AS backup_snapshot',
      [databaseSnapshotPath],
    );
    try {
      final placeholders = List.filled(profileIds.length, '?').join(',');
      await database.customStatement(
        'DELETE FROM backup_snapshot.profiles WHERE id IN ($placeholders)',
        profileIds,
      );
      final tables = await database
          .customSelect(
            "SELECT name FROM backup_snapshot.sqlite_master "
            "WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
          )
          .get();
      for (final table in tables) {
        final name = table.read<String>('name');
        if (name == 'profiles') continue;
        final quoted = '"${name.replaceAll('"', '""')}"';
        final columns = await database
            .customSelect('PRAGMA backup_snapshot.table_info($quoted)')
            .get();
        final hasProfileId = columns.any(
          (column) => column.read<String>('name') == 'profile_id',
        );
        if (!hasProfileId) continue;
        await database.customStatement(
          'DELETE FROM backup_snapshot.$quoted '
          'WHERE profile_id IN ($placeholders)',
          profileIds,
        );
      }
      await database.customStatement('VACUUM backup_snapshot');
    } finally {
      await database.customStatement('DETACH DATABASE backup_snapshot');
    }
  }

  @visibleForTesting
  Future<void> applyRestore(
    MigrationData data,
    RestoreOption option, {
    String? stagingDirPath,
  }) async {
    final configMap = data.configMap;
    final config = option == RestoreOption.onlyProfiles || configMap == null
        ? null
        : Config.fromJson(configMap);
    final snapshot = data.snapshot == null
        ? null
        : _withoutCloudManagedProfiles(data.snapshot!);
    if (snapshot != null) {
      final strategy = ref.read(appSettingProvider).restoreStrategy;
      final previousProviders = await database.clashProvidersDao.query().get();
      final putBack = stagingDirPath == null
          ? null
          : await _copyStagedFiles(snapshot, stagingDirPath);
      try {
        await database.restore(
          snapshot,
          isOverride: strategy == RestoreStrategy.override,
        );
      } catch (_) {
        await putBack?.call();
        rethrow;
      }
      await _clearReplacedProviderCaches(previousProviders);
    }
    if (config != null) {
      _restoreSettings(config, configMap?['patchClashConfig']);
    }
    if (snapshot == null) return;
    final action = ref.read(mitmModulesActionProvider.notifier);
    await action.recheckConsent();
    await action.clean();
    if (ref.mounted) {
      unawaited(ref.read(resourcesActionProvider.notifier).autoUpdateModules());
    }
  }

  void _restoreSettings(Config config, Object? patchJson) {
    // A desktop backup carries no package lists; the apps picked here stay.
    final accessControlProps = config.vpnProps.accessControlProps.hasPackages
        ? config.vpnProps.accessControlProps
        : ref.read(vpnSettingProvider).accessControlProps;
    writeConfig(
      ref,
      config.copyWith(
        davProps: config.davProps ?? ref.read(davSettingProvider),
        // A backup carries no auth key, and another device's inbound ports
        // grant nothing on this one.
        tailscale: config.tailscale.copyWith(
          authKey: ref.read(tailscaleSettingProvider).authKey,
          inbound: ref.read(tailscaleSettingProvider).inbound,
        ),
        vpnProps: config.vpnProps.copyWith(
          accessControlProps: accessControlProps,
        ),
      ),
    );
    if (unusableMixedPort(patchJson) case final value?) {
      dialogs.showMixedPortReset(value, config.patchClashConfig.mixedPort);
    }
  }

  /// The files go in before the rows that name them, so the returned callback
  /// is how a restore whose rows fail takes them back out.
  Future<Future<void> Function()> _copyStagedFiles(
    DatabaseSnapshot snapshot,
    String stagingDirPath,
  ) async {
    final homeDirPath = await appPath.homeDirPath;
    final replacedDirPath = join(stagingDirPath, 'replaced');
    final changes = <String, File?>{};
    for (final entry in BackupEntries.ofData(snapshot)) {
      final staged = File(BackupEntries.resolve(stagingDirPath, entry));
      if (await staged.exists()) changes[entry] = staged;
    }
    final sources = {
      if (snapshot.mitmModules.any((module) => module.isRemote))
        for (final row in await database.mitmModulesDao.query().get())
          row.id: row.url,
    };
    for (final module in snapshot.mitmModules) {
      if (module.isRemote && sources[module.id] == module.url) continue;
      // A module's filename identifies its id, not the source granted consent.
      changes.putIfAbsent(BackupEntries.mitmModule(module), () => null);
    }

    Future<void> replace(File target, File? source) async {
      if (source == null) {
        await target.safeDelete();
      } else {
        await source.safeCopy(target.path);
      }
    }

    final originals = <File, File?>{};
    Future<void> putBack() async {
      for (final MapEntry(key: target, value: original) in originals.entries) {
        await replace(target, original);
      }
    }

    try {
      for (final MapEntry(key: entry, value: staged) in changes.entries) {
        final target = File(BackupEntries.resolve(homeDirPath, entry));
        if (await target.exists()) {
          final original = File(BackupEntries.resolve(replacedDirPath, entry));
          await target.safeCopy(original.path);
          originals[target] = original;
        } else if (staged != null) {
          originals[target] = null;
        }
        await replace(target, staged);
      }
    } catch (_) {
      await putBack();
      rethrow;
    }
    return putBack;
  }

  Future<void> _clearReplacedProviderCaches(
    List<ClashProvider> previousProviders,
  ) async {
    final kept = (await database.clashProvidersDao.fileNames().get()).toSet();
    for (final provider in previousProviders) {
      if (kept.contains(provider.fileName)) {
        continue;
      }
      await File(await provider.path).safeDelete();
      await File(await provider.legacyCompiledPath).safeDelete();
    }
  }
}
