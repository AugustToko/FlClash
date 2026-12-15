part of '../action.dart';

@Riverpod(keepAlive: true)
class ProfilesAction extends _$ProfilesAction {
  CoreController get _core => ref.read(coreHandlerProvider);
  final _profileUpdates = <int, Completer<void>>{};
  final _editingManagedSources = <int>{};

  @override
  void build() {
    ref.onDispose(() {
      for (final revision in _profileUpdates.values) {
        revision.complete();
      }
      _profileUpdates.clear();
      _editingManagedSources.clear();
    });
  }

  Completer<void> _beginProfileUpdate(int id) {
    _profileUpdates.remove(id)?.complete();
    return _profileUpdates[id] = Completer<void>();
  }

  bool _canCommitProfile(Profile profile, Object revision) {
    if (!ref.mounted || !identical(_profileUpdates[profile.id], revision)) {
      return false;
    }
    final current = ref.read(profilesProvider).getProfile(profile.id);
    return current != null &&
        current.type == profile.type &&
        current.surgeSource == profile.surgeSource &&
        current.url == profile.url &&
        current.ageSecretKey == profile.ageSecretKey &&
        current.lastUpdateDate == profile.lastUpdateDate;
  }

  void _finishProfileUpdate(int id, Completer<void> revision) {
    if (!revision.isCompleted) revision.complete();
    if (identical(_profileUpdates[id], revision)) {
      _profileUpdates.remove(id);
      _editingManagedSources.remove(id);
    }
  }

  Future<void> refreshEditedProfile(Profile profile) async {
    final revision = _beginProfileUpdate(profile.id);
    try {
      await Future<void>.delayed(commonDuration);
      if (!_canCommitProfile(profile, revision)) return;
      final latest = ref.read(profilesProvider).getProfile(profile.id)!;
      await updateProfile(latest);
    } finally {
      _finishProfileUpdate(profile.id, revision);
    }
  }

  Future<void> ensureProfileFile(int id) async {
    while (ref.mounted) {
      final profile = ref.read(profilesProvider).getProfile(id);
      if (profile?.type != ProfileType.url) return;
      final path = await appPath.getProfilePath('$id');
      final exists = await File(path).exists();
      if (!ref.mounted) return;
      if (exists) return;
      final pending = _profileUpdates[id];
      if (pending != null) {
        await pending.future;
        continue;
      }
      final latest = ref.read(profilesProvider).getProfile(id);
      if (latest?.type != ProfileType.url) return;
      if (latest!.lastUpdateDate != profile!.lastUpdateDate) continue;
      await updateProfile(latest, applyChanges: false);
      if (_profileUpdates.containsKey(id)) continue;
      return;
    }
  }

  Future<bool> saveProfileFile(Profile profile, Uint8List bytes) async {
    final original = ref.read(profilesProvider).getProfile(profile.id);
    if (original == null || original.surgeSource || profile.surgeSource) {
      return false;
    }
    final revision = _beginProfileUpdate(profile.id);
    bool canCommit() => _canCommitProfile(original, revision);
    try {
      final saved = await profile.saveFile(
        bytes,
        validate: (path, key) => _core.validateProfile(path, key),
        canCommit: canCommit,
      );
      if (!canCommit()) return false;
      final latest = ref.read(profilesProvider).getProfile(profile.id)!;
      ref
          .read(profilesProvider.notifier)
          .put(
            _mergeEdits(
              original,
              profile,
              latest,
            ).copyWith(lastUpdateDate: saved.lastUpdateDate),
          );
      return true;
    } on ProfileUpdateSuperseded {
      return false;
    } catch (_) {
      if (!canCommit()) return false;
      rethrow;
    } finally {
      _finishProfileUpdate(profile.id, revision);
    }
  }

  Profile _mergeEdits(Profile original, Profile edited, Profile latest) {
    return latest.copyWith(
      label: original.label == edited.label ? latest.label : edited.label,
      url: edited.url,
      ageSecretKey: edited.ageSecretKey,
      autoUpdate: original.autoUpdate == edited.autoUpdate
          ? latest.autoUpdate
          : edited.autoUpdate,
      autoUpdateDuration:
          original.autoUpdateDuration == edited.autoUpdateDuration
          ? latest.autoUpdateDuration
          : edited.autoUpdateDuration,
    );
  }

  void updateCurrentSelectedMap(String groupName, String proxyName) {
    final currentProfile = ref.read(currentProfileProvider);
    if (currentProfile != null &&
        currentProfile.selectedMap[groupName] != proxyName) {
      final selectedMap = Map<String, String>.from(currentProfile.selectedMap)
        ..[groupName] = proxyName;
      ref
          .read(profilesProvider.notifier)
          .put(currentProfile.copyWith(selectedMap: selectedMap));
    }
  }

  /// An empty [proxyName] forgets the group's pick.
  void setSelection(int profileId, String groupName, String proxyName) {
    final profile = ref.read(profilesProvider).getProfile(profileId);
    if (profile == null ||
        (profile.selectedMap[groupName] ?? '') == proxyName) {
      return;
    }
    final selectedMap = Map<String, String>.from(profile.selectedMap);
    if (proxyName.isEmpty) {
      selectedMap.remove(groupName);
    } else {
      selectedMap[groupName] = proxyName;
    }
    ref
        .read(profilesProvider.notifier)
        .put(profile.copyWith(selectedMap: selectedMap));
  }

  Future<void> deleteProfile(int id) async {
    _profileUpdates.remove(id)?.complete();
    _editingManagedSources.remove(id);
    await ref.read(profilesProvider.notifier).del(id);
    await clearEffect(id);
    final currentProfileId = ref.read(currentProfileIdProvider);
    if (currentProfileId == id) {
      final profiles = ref.read(profilesProvider);
      if (profiles.isNotEmpty) {
        final updateId = profiles.first.id;
        ref.read(currentProfileIdProvider.notifier).value = updateId;
      } else {
        ref.read(currentProfileIdProvider.notifier).value = null;
        unawaited(ref.read(setupActionProvider.notifier).setRunning(false));
      }
    }
  }

  Future<String?> validateConfigWithData(List<int> data) async {
    return _core.validateConfigWithData(data);
  }

  Future<void> autoUpdateProfiles() async {
    for (final id in [
      for (final profile in ref.read(profilesProvider)) profile.id,
    ]) {
      final profile = ref.read(profilesProvider).getProfile(id);
      if (profile == null || !profile.autoUpdate) continue;
      final isNotNeedUpdate = profile.lastUpdateDate
          ?.add(profile.autoUpdateDuration)
          .isBeforeNow;
      if (isNotNeedUpdate == false || profile.type != ProfileType.url) {
        continue;
      }
      try {
        if (profile.surgeSource) {
          if (!_profileUpdates.containsKey(id)) {
            await _refreshProfile(profile, automatic: true);
          }
        } else {
          await updateProfile(profile);
        }
      } catch (e) {
        commonPrint.log(compactError(e), logLevel: LogLevel.warning);
      }
    }
  }

  void putProfile(Profile profile) {
    ref.read(profilesProvider.notifier).put(profile);
    if (ref.read(currentProfileIdProvider) != null) return;
    ref.read(currentProfileIdProvider.notifier).value = profile.id;
  }

  Future<List<Profile>> providerUsers(Profile profile) async {
    if (profile.type == ProfileType.custom) {
      return const [];
    }
    final users = await ref
        .read(clashProvidersActionProvider.notifier)
        .profilesReferencing(ProviderKind.proxy, profile.realLabel);
    return [
      for (final user in users)
        if (user.id != profile.id) user,
    ];
  }

  /// Where a profile's own group takes a name, the name stands for that group.
  Future<List<Profile>> proxyUsers(Set<String> names) async {
    final (ruleTargets, dialerTargets) = await (
      database.rulesDao.targetsNaming(names),
      database.proxyDialersDao.targetsNaming(names),
    ).wait;
    final users = <Profile>[];
    for (final profile in ref.read(profilesProvider)) {
      if (profile.type != ProfileType.custom) {
        continue;
      }
      final groups = await database.proxyGroupsDao.query(profile.id).get();
      final inUse = proxyNamesInUse(
        names.difference({for (final group in groups) group.name}),
        groups: groups,
        ruleTargets: ruleTargets[profile.id] ?? const {},
        dialerTargets: dialerTargets[profile.id] ?? const {},
        overrides: profile.overrides,
      );
      if (inUse.isNotEmpty) {
        users.add(profile);
      }
    }
    return users;
  }

  Future<Set<String>> groupsInUse(int profileId, Set<int> groupIds) async {
    final groups = await database.proxyGroupsDao.query(profileId).get();
    final names = {
      for (final group in groups)
        if (groupIds.contains(group.id)) group.name,
    };
    final (ruleTargets, dialerTargets) = await (
      database.rulesDao.targetsNaming(names),
      database.proxyDialersDao.targetsNaming(names),
    ).wait;
    return proxyNamesInUse(
      names,
      groups: groups.where((group) => !groupIds.contains(group.id)),
      ruleTargets: ruleTargets[profileId] ?? const {},
      dialerTargets: dialerTargets[profileId] ?? const {},
      overrides:
          ref.read(profilesProvider).getProfile(profileId)?.overrides ??
          const ProfileOverrides(),
    );
  }

  Future<void> updateProfiles() async {
    for (final id in [
      for (final profile in ref.read(profilesProvider)) profile.id,
    ]) {
      final profile = ref.read(profilesProvider).getProfile(id);
      if (profile == null || profile.type != ProfileType.url) continue;
      await updateProfile(profile, showLoading: true);
    }
  }

  Future<void> updateProfile(
    Profile profile, {
    bool showLoading = false,
    bool applyChanges = true,
  }) async {
    await _refreshProfile(
      profile,
      showLoading: showLoading,
      applyChanges: applyChanges,
    );
  }

  Future<bool> saveManagedSource(Profile original, Profile edited) {
    if (!original.surgeSource ||
        !edited.surgeSource ||
        original.id != edited.id ||
        edited.type != ProfileType.url) {
      return Future.value(false);
    }
    return _refreshProfile(original, managedEdit: edited, showLoading: true);
  }

  Future<bool> _refreshProfile(
    Profile profile, {
    bool showLoading = false,
    bool applyChanges = true,
    bool automatic = false,
    Profile? managedEdit,
  }) async {
    final before = ref.read(profilesProvider).getProfile(profile.id);
    if (before == null || before.surgeSource != profile.surgeSource) {
      return false;
    }
    if (profile.surgeSource &&
        (before.url != profile.url ||
            before.type != ProfileType.url ||
            before.lastUpdateDate != profile.lastUpdateDate ||
            managedEdit == null &&
                _editingManagedSources.contains(profile.id))) {
      return false;
    }
    final revision = _beginProfileUpdate(profile.id);
    if (managedEdit != null) _editingManagedSources.add(profile.id);
    bool canCommit() => _canCommitProfile(profile, revision);

    final operation = showLoading
        ? ref.read(updatingKeysProvider.notifier).start(profile.updatingKey)
        : null;
    try {
      if (!profile.surgeSource) {
        ref.read(profilesProvider.notifier).put(profile);
      }
      final Profile updated;
      try {
        updated = profile.surgeSource
            ? await _downloadManagedSurge(
                managedEdit ?? before,
                core: _core,
                canCommit: canCommit,
                automatic: automatic,
              )
            : await _download(profile, canCommit: canCommit);
      } on ProfileUpdateSuperseded {
        return false;
      } catch (_) {
        if (!canCommit()) return false;
        if (profile.type == ProfileType.url) {
          networkLogbook.record(
            NetworkLogEvent.profileUpdateFailed,
            profileId: profile.id,
          );
        }
        rethrow;
      }
      if (!canCommit()) return false;
      final latest = ref.read(profilesProvider).getProfile(profile.id)!;
      final merged = managedEdit == null
          ? latest
          : _mergeEdits(before, managedEdit, latest);
      final newProfile = merged.copyWith(
        label: merged.label.takeFirstValid([updated.label]),
        subscriptionInfo: updated.subscriptionInfo,
        lastUpdateDate: updated.lastUpdateDate,
      );
      ref.read(profilesProvider.notifier).put(newProfile);
      if (profile.type == ProfileType.url) {
        networkLogbook.record(
          NetworkLogEvent.profileUpdated,
          profileId: profile.id,
        );
      }
      if (!applyChanges) return true;
      if (profile.id == ref.read(currentProfileIdProvider)) {
        ref
            .read(setupActionProvider.notifier)
            .applyProfileDebounce(silence: true);
      } else {
        final label = ref
            .read(profilesProvider.notifier)
            .labeled(newProfile)
            .realLabel;
        unawaited(
          ref.read(clashProvidersActionProvider.notifier).applyIfReferenced(
            ProviderKind.proxy,
            {label},
            force: true,
          ),
        );
      }
      return true;
    } finally {
      _finishProfileUpdate(profile.id, revision);
      if (operation != null && ref.mounted) {
        ref
            .read(updatingKeysProvider.notifier)
            .stop(profile.updatingKey, operation);
      }
    }
  }

  Future<void> addManagedSurge(String url, {String? label}) async {
    _showProfiles();
    final profile = await globalState.loadingRun(
      () => _downloadManagedSurge(
        Profile.normal(url: url, label: label).copyWith(surgeSource: true),
        core: _core,
        canCommit: () => ref.mounted,
        installing: true,
      ),
      tag: LoadingTag.profiles,
      title: currentAppLocalizations.surgeSubscription,
    );
    if (profile != null && ref.mounted) putProfile(profile);
  }

  Future<void> addProfileFormFile() async {
    final platformFile = await globalState.safeRun(picker.pickerFile);
    if (platformFile == null) return;
    final bytes = await platformFile.readBytes();
    globalState.navigatorKey.currentState?.popUntil((route) => route.isFirst);
    ref.read(currentPageLabelProvider.notifier).toProfiles();
    final profile = await globalState.loadingRun(
      tag: LoadingTag.profiles,
      () => _withAgeSecretKey(
        Profile.normal(label: platformFile.name),
        (profile) => profile.saveFile(
          bytes,
          validate: (path, key) => _core.validateProfile(path, key),
        ),
      ),
      title: currentAppLocalizations.addProfile,
    );
    if (profile != null) {
      putProfile(profile);
    }
  }

  int addCustomProfile(String label) {
    final profile = Profile.custom(label: label);
    putProfile(profile);
    return profile.id;
  }

  void touchProfile(int id) {
    final profile = ref.read(profilesProvider).getProfile(id);
    if (profile == null) return;
    ref
        .read(profilesProvider.notifier)
        .put(profile.copyWith(lastUpdateDate: DateTime.now()));
  }

  Future<CustomProfileImport> readCustomImport(
    int profileId,
    Uint8List bytes,
  ) async {
    final profiles = ref.read(profilesProvider);
    final (ruleProviders, proxies, groupNames) = await (
      database.clashProvidersDao.query().get(),
      database.customProxiesDao.query().get(),
      database.proxyGroupsDao.names(except: profileId).get(),
    ).wait;
    final CustomImportApp app = (
      profileLabels: {
        for (final profile in profiles) ...[profile.label, profile.realLabel],
      },
      profileSources: {
        for (final profile in profiles)
          if (profile.type == ProfileType.url && !profile.surgeSource)
            (url: profile.url, ageSecretKey: profile.ageSecretKey):
                profile.realLabel,
      },
      ruleProviderLabels: {
        for (final provider in ruleProviders) provider.label,
      },
      ruleProviderSources: {
        for (final provider in ruleProviders)
          if (provider.isRemote && !provider.surgeSource)
            provider.url: provider.label,
      },
      surgeRuleProviderSources: {
        for (final provider in ruleProviders)
          ?provider._surgeSource: provider.label,
      },
      proxies: [for (final proxy in proxies) proxy.definition],
      groupNames: groupNames.toSet(),
    );
    try {
      return await compute(readCustomProfileImport, (bytes: bytes, app: app));
    } on SurgeProfileException catch (error) {
      throw _surgeError(error);
    } on CustomImportException catch (error) {
      final appLocalizations = currentAppLocalizations;
      throw MessageException(switch (error.issue) {
        CustomImportIssue.unreadable => appLocalizations.importConfigInvalid,
        CustomImportIssue.ruleType => appLocalizations.failedItem(
          error.item,
          appLocalizations.ruleTextInvalid,
        ),
        CustomImportIssue.entry => appLocalizations.failedItem(
          error.item,
          error.detail,
        ),
      });
    }
  }

  Future<void> importCustomProfile(
    int profileId,
    CustomProfileImport config,
  ) async {
    _profileUpdates.remove(profileId)?.complete();
    if (config.isSurge &&
        (config.surgeRuleSets.isNotEmpty || config.ruleProviders.isNotEmpty)) {
      final profile = ref.read(profilesProvider).getProfile(profileId);
      if (profile == null) return;
      final revision = _beginProfileUpdate(profileId);
      bool canCommit() => _canCommitProfile(profile, revision);
      final providers = ref.read(clashProvidersActionProvider.notifier);
      try {
        await providers._importSurgeProviders(config, canCommit);
        if (!canCommit()) return;
      } finally {
        _finishProfileUpdate(profileId, revision);
      }
    }
    final profiles = ref.read(profilesProvider.notifier);
    final clashProviders = ref.read(clashProvidersProvider.notifier);
    final loads = <({String label, Future<void> Function() load})>[];
    for (final (:label, :url, :ageSecretKey, :content)
        in config.proxyProviders) {
      final profile = Profile.normal(
        label: label,
        url: url,
      ).copyWith(ageSecretKey: ageSecretKey);
      profiles.put(profile);
      loads.add((
        label: label,
        load: () async {
          if (!ref.mounted || _profileUpdates.containsKey(profile.id)) return;
          final latest = ref.read(profilesProvider).getProfile(profile.id);
          if (latest == null ||
              latest.type != profile.type ||
              latest.lastUpdateDate != profile.lastUpdateDate) {
            return;
          }
          if (latest.type == ProfileType.url) {
            await updateProfile(latest, showLoading: true);
          } else {
            await saveProfileFile(latest, utf8.encode(content));
          }
        },
      ));
    }
    for (final (:label, :url, ageSecretKey: _, :content)
        in config.ruleProviders) {
      if (config.isSurge) continue;
      final provider = ClashProvider.create(label: label, url: url);
      clashProviders.put(provider);
      loads.add((
        label: label,
        load: url.isNotEmpty
            ? () => ref
                  .read(resourcesActionProvider.notifier)
                  .updateRuleProvider(provider)
            : () => ref
                  .read(clashProvidersActionProvider.notifier)
                  .putProvider(provider, content: utf8.encode(content)),
      ));
    }
    final customProxies = ref.read(customProxiesProvider.notifier);
    customProxies.putAll([
      for (final definition in config.proxies)
        CustomProxy.fromDefinition(definition),
    ]);
    final proxyIds = {
      for (final proxy in customProxies.value) proxy.name: proxy.id,
    };
    ref.read(proxyGroupsProvider(profileId).notifier).setAll([
      for (final group in config.proxyGroups) group.copyWith(id: snowflake.id),
    ]);
    ref.read(profileRulesProvider(profileId).notifier).setAll([
      for (final rule in config.rules) rule.copyWith(id: snowflake.id),
    ]);
    ref.read(proxyDialersProvider(profileId).notifier).setAll({
      for (final MapEntry(:key, :value) in config.dialers.entries)
        ?proxyIds[key]: value,
    });
    profiles.updateProfile(
      profileId,
      (profile) => profile.copyWith(overrides: config.overrides),
    );
    return globalState.batchRun(
      loads,
      (item) => item.load(),
      label: (item) => item.label,
      concurrency: maxConcurrentImports,
      tag: null,
    );
  }

  void _showProfiles() {
    if (globalState.navigatorKey.currentState?.canPop() ?? false) {
      globalState.navigatorKey.currentState?.popUntil((route) => route.isFirst);
    }
    ref.read(currentPageLabelProvider.notifier).value = PageLabel.profiles;
  }

  Future<void> addProfileFromLink(
    String link, {
    String? label,
    String ageSecretKey = '',
  }) async {
    _showProfiles();
    final profile = await globalState.loadingRun(
      tag: LoadingTag.profiles,
      () => link.isShareLink
          ? _fromShareLinks(Profile.normal(label: label), [link])
          : _withAgeSecretKey(
              Profile.normal(
                label: label,
                url: link,
              ).copyWith(ageSecretKey: ageSecretKey),
              _download,
            ),
      title: currentAppLocalizations.addProfile,
    );
    if (profile != null) {
      putProfile(profile);
    }
  }

  /// Ids are taken up front so the list keeps the order of [links]; the share
  /// links among them make up one profile, in the place of the first.
  Future<void> addProfilesFromLinks(List<String> links) async {
    _showProfiles();
    final shareLinks = [
      for (final link in links)
        if (link.isShareLink) link,
    ];
    await globalState.batchRun(
      [
        for (final link in links)
          if (!link.isShareLink)
            (profile: Profile.normal(url: link), shareLinks: const <String>[])
          else if (link == shareLinks.first)
            (profile: Profile.normal(), shareLinks: shareLinks),
      ],
      (item) async => putProfile(
        await (item.shareLinks.isEmpty
            ? _download(item.profile)
            : _fromShareLinks(item.profile, item.shareLinks)),
      ),
      label: (item) => item.shareLinks.firstOrNull ?? item.profile.url,
      concurrency: maxConcurrentImports,
      tag: LoadingTag.profiles,
    );
  }

  Future<Profile> _download(Profile profile, {bool Function()? canCommit}) {
    return profile.update(
      validate: (path, key) => _core.validateProfile(path, key),
      canCommit: canCommit,
    );
  }

  Future<Profile> _withAgeSecretKey(
    Profile profile,
    Future<Profile> Function(Profile profile) save,
  ) async {
    try {
      return await save(profile);
    } on AgeSecretKeyRequiredException {
      final key = (await dialogs.showAgeSecretKeyInput())?.trim();
      if (key == null || key.isEmpty) {
        rethrow;
      }
      return save(profile.copyWith(ageSecretKey: key));
    }
  }

  Future<Profile> _fromShareLinks(Profile profile, List<String> links) async {
    final appLocalizations = currentAppLocalizations;
    final decoded = await _core.decodeShareLinks(links);
    final taken = {...reservedCustomProxyNames};
    final proxies = <Map<String, dynamic>>[];
    for (final (index, definitions) in decoded.indexed) {
      if (definitions.isEmpty) {
        throw MessageException(
          links.length == 1
              ? appLocalizations.shareLinksInvalid
              : appLocalizations.shareLinkUnreadable(links[index]),
        );
      }
      for (final definition in definitions) {
        final name = freeProxyName(linkProxyName(definition), taken);
        proxies.add({...definition, 'name': name});
      }
    }
    final first = proxies.first['name'] as String;
    final label = proxies.length == 1
        ? first
        : appLocalizations.proxiesProfileLabel(first, proxies.length);
    final config = await encodeYamlTask({'proxies': proxies});
    return profile
        .copyWith(label: profile.label.takeFirstValid([label]))
        .saveFile(
          utf8.encode(config),
          validate: (path, _) => _core.validateConfig(path),
        );
  }

  Future<void> addProfileFormQrCode() async {
    final url = await globalState.safeRun(picker.pickerConfigQRCode);
    if (url == null) return;
    unawaited(addProfileFromLink(url));
  }

  Future<void> clearEffect(int profileId) async {
    await deleteProfileFile(profileId);
    try {
      await _core.clearEffect(profileId);
    } catch (error) {
      commonPrint.log(
        'clearEffect($profileId) failed: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
  }
}

MessageException _surgeError(SurgeProfileException error) {
  final strings = currentAppLocalizations;
  final location = error.section == 'Surge'
      ? 'Surge'
      : 'Surge [${error.section}]';
  final detail = switch (error.issue) {
    SurgeProfileIssue.unsupported => strings.mitmSkipSetting,
    SurgeProfileIssue.unsupportedRule => strings.mitmSkipRule,
    SurgeProfileIssue.strictManaged => strings.surgeStrictUnsupported,
    SurgeProfileIssue.sourceMismatch => strings.surgeSourceMismatch,
    SurgeProfileIssue.invalidUrl => strings.profileUrlInvalidValidationDesc,
    SurgeProfileIssue.invalidHost => strings.invalidHostContent,
    SurgeProfileIssue.invalidPort => strings.rulePreviewInvalidPort,
    SurgeProfileIssue.invalidCidr => strings.invalidCidrContent,
    SurgeProfileIssue.emptyRuleSet => strings.ruleSetEmptyTip,
    SurgeProfileIssue.emptyGroup => strings.customIssueNoProxySource,
    SurgeProfileIssue.missingPolicy => strings.invalidPolicy(strings.unknown),
    SurgeProfileIssue.loop => strings.customIssueGroupLoop(
      [
        for (final line in error.cycle.take(8)) '#$line',
        if (error.cycle.length > 8) '…',
        '#${error.line}',
      ].join(' → '),
    ),
    SurgeProfileIssue.duplicate => strings.existsTip(strings.name),
    SurgeProfileIssue.limit => strings.importConfigInvalid,
    SurgeProfileIssue.invalid => strings.mitmSkipUnreadable,
  };
  return MessageException(
    strings.lineIssueTip(error.line, strings.failedItem(location, detail)),
  );
}
