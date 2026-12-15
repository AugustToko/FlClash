part of '../action.dart';

extension _SurgeProvider on ClashProvider {
  SurgeRuleSetSource? get _surgeSource => switch (surgeType) {
    final type? => (url: url, type: type, updateInterval: updateInterval),
    null => null,
  };

  bool _sameDefinition(ClashProvider? other) =>
      other != null &&
      other.label == label &&
      other.fileName == fileName &&
      other.behavior == behavior &&
      other.format == format;

  ClashProvider _withLatestOptions(
    ClashProvider? previous,
    ClashProvider? latest,
  ) {
    if (previous == null || latest == null) return this;
    return copyWith(
      label: previous.label == label ? latest.label : label,
      updateInterval: previous.updateInterval == updateInterval
          ? latest.updateInterval
          : updateInterval,
      order: latest.order,
    );
  }
}

@Riverpod(keepAlive: true)
class ClashProvidersAction extends _$ClashProvidersAction {
  final _surgeDownloads = <int, ({String fileName, Completer<void> done})>{};

  @override
  void build() {}

  CoreController get _core => ref.read(coreHandlerProvider);

  Future<ClashProvider> putProvider(
    ClashProvider provider, {
    ClashProvider? previous,
    List<int>? content,
    bool refresh = false,
  }) async {
    final download =
        provider.isRemote &&
        (refresh || provider.fileName != previous?.fileName);
    if (provider.surgeSource &&
        (content != null ||
            !provider.isRemote ||
            provider.updateInterval > 2147483647)) {
      throw MessageException(currentAppLocalizations.importConfigInvalid);
    }
    if (provider.surgeSource && download) {
      final next = await _refreshSurge(provider, previous: previous);
      if (next == null) return previous ?? provider;
      _notifyChange(
        next,
        previous,
        reread: true,
        reload: next._sameDefinition(previous),
      );
      return next;
    }
    final before = await _stored(provider.id);
    if (provider.surgeSource) {
      if (before == null || before.fileName != previous?.fileName) {
        return before ?? provider;
      }
      final next = provider._withLatestOptions(previous, before);
      if (next != before) ref.read(clashProvidersProvider.notifier).put(next);
      if (next.label != before.label) {
        _notifyChange(next, before, reread: false, reload: false);
      }
      return next;
    }
    final compiled = switch (content) {
      final content? => await _compileContent(provider, content),
      null when download => await _compile(provider, download: true),
      null => provider,
    };
    final latest = before == null ? null : await _stored(provider.id);
    if (before != null &&
        (latest == null || latest.fileName != before.fileName)) {
      if (latest?.fileName != compiled.fileName) {
        unawaited(_clearCache(compiled));
      }
      return latest ?? compiled;
    }
    final next = switch ((before, latest)) {
      (final before?, final latest?) => latest.copyWith(
        label: compiled.label == before.label ? latest.label : compiled.label,
        url: compiled.url,
        surgeType: compiled.surgeType,
        behavior: compiled.behavior,
        format: compiled.format,
      ),
      _ => compiled,
    };
    ref.read(clashProvidersProvider.notifier).put(next);
    if (previous != null && previous.fileName != next.fileName) {
      unawaited(_clearCache(previous));
    }
    final reread = content != null || download;
    _notifyChange(
      next,
      previous,
      reread: reread,
      reload: reread && next == before,
    );
    return next;
  }

  void _notifyChange(
    ClashProvider next,
    ClashProvider? previous, {
    required bool reread,
    required bool reload,
  }) {
    if (reload) {
      unawaited(_reloadIfReferenced(next));
    } else {
      unawaited(
        applyIfReferenced(ProviderKind.rule, {
          next.label,
          ?previous?.label,
        }, force: reread),
      );
    }
  }

  Future<void> _importSurgeProviders(
    CustomProfileImport config,
    bool Function() canCommit,
  ) async {
    final remote = config.surgeRuleSets;
    final inline = {
      for (final item in config.ruleProviders)
        if (item.url.isEmpty) item.label: item.content,
    };
    final labels = {...remote.keys, ...inline.keys};
    final pool = TaskPool(maxConcurrentImports);
    final strings = currentAppLocalizations;
    final known = {
      for (final item in await _storedProviders()) item.label: item,
    };
    final created = <String, ClashProvider>{};
    var failed = false;
    Future<void> prepareOne(String label) async {
      if (failed || !canCommit()) return;
      try {
        final source = remote[label];
        if (known[label] case final existing?) {
          if (source == null || existing._surgeSource != source) {
            throw MessageException(strings.existsTip(strings.name));
          }
          await prepare(existing);
          return;
        }
        final next = await _cacheSurge(
          ClashProvider.create(
            label: label,
            url: source?.url ?? '',
            surgeType: source?.type,
            updateInterval: source?.updateInterval ?? Duration.secondsPerDay,
          ),
          () => !failed && canCommit(),
          inline: inline[label],
        );
        if (next != null) created[label] = next;
      } catch (error) {
        if (!canCommit()) return;
        failed = true;
        throw MessageException(
          strings.failedItem(label, userFacingErrorMessage(error, strings)),
        );
      }
    }

    try {
      await Future.wait([
        for (final label in labels) pool.run(() => prepareOne(label)),
      ]);
      if (!canCommit()) throw const ProfileUpdateSuperseded();
      final rows = await _storedProviders();
      if (!canCommit()) throw const ProfileUpdateSuperseded();
      final current = {for (final item in rows) item.label: item};
      for (final label in labels) {
        if (current[label]?.id != known[label]?.id ||
            current[label]?._surgeSource != known[label]?._surgeSource) {
          throw MessageException(strings.existsTip(strings.name));
        }
      }
      if (created.isEmpty) return;
      final added = [for (final label in labels) ?created[label]];
      final sets = ref.read(clashProvidersProvider.notifier);
      await sets.optimisticAsync(
        [...rows, ...added],
        () => database.transaction(() async {
          await database.clashProvidersDao.putAll(
            added.map((provider) => provider.toCompanion()),
          );
          if (!canCommit()) throw const ProfileUpdateSuperseded();
        }),
      );
    } catch (error) {
      await Future.wait(created.values.map(_clearCache));
      if (!canCommit()) return;
      if (error is MessageException) rethrow;
      throw MessageException(strings.databaseWriteFailedTip);
    }
  }

  Future<ClashProvider?> _refreshSurge(
    ClashProvider provider, {
    required ClashProvider? previous,
  }) async {
    final id = provider.id;
    final active = _surgeDownloads[id];
    final name = provider.fileName;
    // A queued refresh of the saved URL cannot supersede a user editing it.
    if (active != null &&
        active.fileName != name &&
        previous?.fileName == name) {
      return null;
    }
    final ticket = Completer<void>();
    _surgeDownloads[id] = (fileName: name, done: ticket);
    active?.done.complete();
    bool current() =>
        ref.mounted && identical(_surgeDownloads[id]?.done, ticket);
    try {
      final before = await _stored(id);
      if (!current() ||
          previous != null && before?.fileName != previous.fileName) {
        return null;
      }
      bool canCommit() {
        if (!current()) return false;
        final rows = ref.read(clashProvidersProvider).value;
        return rows == null ||
            rows.where((item) => item.id == id).firstOrNull?.fileName ==
                before?.fileName;
      }

      final compiled = await _cacheSurge(provider, canCommit);
      if (compiled == null || !canCommit()) return null;
      final latest = await _stored(id);
      if (!canCommit() || latest?.fileName != before?.fileName) return null;
      final next = compiled._withLatestOptions(previous, latest);
      if (next != latest) ref.read(clashProvidersProvider.notifier).put(next);
      if (before != null && before.fileName != next.fileName) {
        unawaited(_clearCache(before));
      }
      return next;
    } catch (_) {
      if (!current()) return null;
      rethrow;
    } finally {
      if (identical(_surgeDownloads[id]?.done, ticket)) {
        _surgeDownloads.remove(id);
        ticket.complete();
      }
    }
  }

  Future<ClashProvider?> _cacheSurge(
    ClashProvider provider,
    bool Function() canCommit, {
    String? inline,
  }) async {
    final stagedName = '${provider.fileName}.${snowflake.id}.new';
    final staged = File(await appPath.getProviderCachePath(stagedName));
    final mrs = File('${staged.path}.mrs');
    final domainSet = provider.surgeType == SurgeRuleSetType.domainSet;
    try {
      final Uint8List converted;
      if (inline != null) {
        converted = await compute(utf8.encode, inline);
      } else {
        final bytes = await request.getRuleSetBytes(
          surgeRuleSetUrl(provider.url),
          maxBytes: maxSurgeRuleSetBytes,
        );
        if (!canCommit()) return null;
        converted = await compute(
          domainSet ? convertSurgeDomainSet : convertSurgeRuleSet,
          bytes,
        );
      }
      if (!canCommit()) return null;
      await staged.safeWriteAsBytes(converted);
      if (!canCommit()) return null;
      final info = domainSet
          ? await _compileDomainSet(stagedName, mrs)
          : await _core.compileRuleSet(stagedName, validateClassical: true);
      if (!domainSet &&
          (info.behavior != RuleProviderBehavior.classical ||
              info.format != RuleProviderFormat.text)) {
        throw MessageException(currentAppLocalizations.ruleTextInvalid);
      }
      // A domain list publishes just its index, so there is only one file to swap.
      if (!await (domainSet ? mrs : staged).renameReplacing(
        await provider.path,
        canCommit: canCommit,
      )) {
        return null;
      }
      return provider.withInfo(info);
    } on SurgeProfileException catch (error) {
      throw _surgeError(error);
    } on FormatException {
      throw MessageException(currentAppLocalizations.importConfigInvalid);
    } on DioException catch (error) {
      final strings = currentAppLocalizations;
      final status = error.response?.statusCode;
      throw MessageException(
        error.error is FormatException
            ? strings.importConfigInvalid
            : status != null
            ? strings.networkBadResponseError(status)
            : strings.networkConnectionError,
      );
    } on CoreMethodException catch (error) {
      if (error case CoreMethodException(
        code: 'rule_set_bad_entry',
        details: {'line': final int line},
      )) {
        throw _surgeError(
          SurgeProfileException(line, 'Ruleset', .unsupportedRule),
        );
      }
      rethrow;
    } finally {
      await staged.safeDelete();
      await mrs.safeDelete();
      if (domainSet) await File('${mrs.path}.mrs').safeDelete();
    }
  }

  Future<RuleSetInfo> _compileDomainSet(String name, File mrs) async {
    final source = await _core.compileRuleSet(name);
    if (source.behavior != RuleProviderBehavior.domain ||
        source.format != RuleProviderFormat.text ||
        !await mrs.exists() ||
        await mrs.length() == 0) {
      throw MessageException(currentAppLocalizations.ruleTextInvalid);
    }
    final index = await _core.compileRuleSet('$name.mrs');
    if (index.behavior != RuleProviderBehavior.domain ||
        index.format != RuleProviderFormat.mrs) {
      throw MessageException(currentAppLocalizations.ruleTextInvalid);
    }
    return index;
  }

  Future<List<ClashProvider>> _storedProviders() async =>
      ref.read(clashProvidersProvider).value ??
      await database.clashProvidersDao.query().get();

  Future<ClashProvider?> _stored(int id) async =>
      (await _storedProviders()).where((item) => item.id == id).firstOrNull;

  Future<ClashProvider> _compile(
    ClashProvider provider, {
    bool download = false,
  }) async {
    // Made here, or a Core running as root would create it as its own.
    await File(await provider.path).parent.create(recursive: true);
    final info = await _core.compileRuleSet(
      provider.fileName,
      url: download ? provider.url : '',
    );
    final next = provider.withInfo(info);
    if (!next.isCompiled) {
      await File(await next.compiledPath).safeDelete();
    }
    return next;
  }

  Future<ClashProvider> _compileContent(
    ClashProvider provider,
    List<int> content,
  ) async {
    final stagedName = '${provider.fileName}.new';
    final staged = await appPath.getProviderCachePath(stagedName);
    try {
      await File(staged).safeWriteAsBytes(content);
      final next = provider.withInfo(await _core.compileRuleSet(stagedName));
      if (next.isCompiled) {
        await File('$staged.mrs').rename(await next.compiledPath);
      } else {
        await File(await next.compiledPath).safeDelete();
      }
      await File(staged).rename(await next.path);
      return next;
    } finally {
      await File(staged).safeDelete();
      await File('$staged.mrs').safeDelete();
    }
  }

  /// A subscription's set can share the name, so match by path.
  Future<ClashProvider?> remoteProviderOf(ExternalProvider external) async {
    final path = external.path;
    if (external.type != 'Rule' ||
        external.vehicleType != 'File' ||
        path == null) {
      return null;
    }
    for (final provider in await database.clashProvidersDao.query().get()) {
      if (provider.isRemote && await provider.corePath == path) {
        return provider;
      }
    }
    return null;
  }

  /// Returns false when the set changed shape, which only a reapply loads.
  Future<bool> syncRemote(ClashProvider provider) async {
    if (provider.surgeSource) {
      final next = await _refreshSurge(provider, previous: provider);
      if (next == null) return false;
      if (next._sameDefinition(provider)) return true;
      unawaited(
        applyIfReferenced(ProviderKind.rule, {next.label}, force: true),
      );
      return false;
    }
    final next = await _compile(provider, download: true);
    if (next == provider) {
      return true;
    }
    await database.clashProviders.put(next.toCompanion());
    unawaited(applyIfReferenced(ProviderKind.rule, {next.label}, force: true));
    return false;
  }

  /// Backups leave remote sets out and older sets have no mrs yet.
  Future<ClashProvider> prepare(ClashProvider provider) async {
    final file = File(await provider.corePath);
    if (await file.exists()) return provider;
    if (provider.surgeSource) {
      while (true) {
        final pending = _surgeDownloads[provider.id];
        if (pending == null) break;
        await pending.done.future;
        if (await file.exists()) return provider;
      }
      final next = await _refreshSurge(provider, previous: provider);
      if (next == null) {
        throw MessageException(currentAppLocalizations.ruleTextInvalid);
      }
      return next;
    }
    try {
      final next = await _compile(
        provider,
        download:
            provider.isRemote && !await File(await provider.path).exists(),
      );
      if (next != provider) {
        await database.clashProviders.put(next.toCompanion());
      }
      return next;
    } catch (e) {
      commonPrint.log(
        'prepare rule set ${provider.label}: $e',
        logLevel: LogLevel.warning,
      );
      return provider;
    }
  }

  void delProvider(ClashProvider provider) {
    _surgeDownloads.remove(provider.id)?.done.complete();
    ref.read(clashProvidersProvider.notifier).del(provider.id);
    unawaited(_clearCache(provider));
  }

  Future<List<Profile>> profilesUsing(ClashProvider provider) {
    return profilesReferencing(ProviderKind.rule, provider.label);
  }

  Future<List<Profile>> profilesReferencing(
    ProviderKind kind,
    String name,
  ) async {
    final ids = switch (kind) {
      ProviderKind.proxy => await database.proxyGroupsDao.profileIdsUsing(name),
      ProviderKind.rule => await database.rulesDao.profileIdsUsingRuleProvider(
        name,
      ),
    };
    return [
      for (final profile in ref.read(profilesProvider))
        if (ids.contains(profile.id) ||
            kind == ProviderKind.rule &&
                profile.type == ProfileType.custom &&
                profile.overrides.ruleSets.contains(name))
          profile,
    ];
  }

  Future<void> _clearCache(ClashProvider provider) async {
    await File(await provider.path).safeDelete();
    await File(await provider.compiledPath).safeDelete();
  }

  Future<bool> _isReferenced(
    int profileId,
    ProviderKind kind,
    Set<String> labels,
  ) async {
    return switch (kind) {
      ProviderKind.proxy =>
        (await database.proxyGroupsDao.query(profileId).get()).any(
          (group) => group.use?.any(labels.contains) ?? false,
        ),
      ProviderKind.rule =>
        (ref
                    .read(profilesProvider)
                    .getProfile(profileId)
                    ?.overrides
                    .ruleSets
                    .any(labels.contains) ??
                false) ||
            (await database.rulesDao.queryProfileRules(profileId).get()).any(
              (rule) => rule.ruleSets.any(labels.contains),
            ),
    };
  }

  /// [force] reapplies a provider whose content changed under the same path,
  /// which leaves the generated config unchanged.
  Future<void> applyIfReferenced(
    ProviderKind kind,
    Set<String> labels, {
    bool force = false,
  }) => _applyIf(
    (profileId) => _isReferenced(profileId, kind, labels),
    force: force,
  );

  Future<void> applyIfProxiesNamed(Set<String> names) => _applyIf(
    (profileId) async => (await database.proxyGroupsDao.query(profileId).get())
        .any((group) => group.proxies?.any(names.contains) ?? false),
  );

  Future<void> _applyIf(
    Future<bool> Function(int profileId) isReferenced, {
    bool force = false,
  }) async {
    if (!await _currentUses(isReferenced)) {
      return;
    }
    ref
        .read(setupActionProvider.notifier)
        .applyProfileDebounce(silence: true, force: force);
  }

  /// A reapply would close every connection and reset the route.
  Future<void> _reloadIfReferenced(ClashProvider provider) async {
    if (!await _currentUses(
      (profileId) =>
          _isReferenced(profileId, ProviderKind.rule, {provider.label}),
    )) {
      return;
    }
    try {
      await _core.updateExternalProvider(provider.label);
      return;
    } catch (error) {
      commonPrint.log(
        'reload ${provider.label} failed: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
    ref
        .read(setupActionProvider.notifier)
        .applyProfileDebounce(silence: true, force: true);
  }

  Future<bool> _currentUses(
    Future<bool> Function(int profileId) isReferenced,
  ) async {
    final profile = ref.read(currentProfileProvider);
    return profile != null &&
        profile.type == ProfileType.custom &&
        await isReferenced(profile.id);
  }
}
