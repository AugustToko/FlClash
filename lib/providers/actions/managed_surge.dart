part of '../action.dart';

Future<Profile> _downloadManagedSurge(
  Profile profile, {
  required CoreController core,
  required bool Function() canCommit,
  bool installing = false,
  bool automatic = false,
}) async {
  final strings = currentAppLocalizations;
  void checkCurrent() {
    if (!canCommit()) throw const ProfileUpdateSuperseded();
  }

  try {
    if (!isSurgeProfileUrl(profile.url) || profile.ageSecretKey.isNotEmpty) {
      throw const SurgeProfileException(1, 'Surge', .invalidUrl);
    }
    final response = await request.getBoundedFileResponse(
      profile.url,
      maxBytes: maxSurgeProfileBytes,
    );
    checkCurrent();
    final draft = await compute(prepareManagedSurge, (
      bytes: response.data ?? Uint8List(0),
      source: profile.url,
      cachePath: automatic
          ? await appPath.getProfilePath('${profile.id}')
          : null,
      now: DateTime.now().millisecondsSinceEpoch,
    ));
    checkCurrent();
    for (var start = 0; start < draft.proxies.length; start += 128) {
      final batch = draft.proxies.skip(start).take(128).toList();
      if ((await core.validateProxies(batch)).isNotEmpty) {
        throw MessageException(strings.surgeConfigRejected);
      }
      checkCurrent();
    }
    final downloads = <String, Uint8List>{};
    final pool = TaskPool(maxConcurrentImports);
    var failed = false;
    var remaining = maxSurgeRuleSetBytes;
    var downloadBudget = maxSurgeRuleSetBytes;
    Future<void> prepareSet(ManagedSurgeSet set) async {
      if (failed) return;
      checkCurrent();
      try {
        var entries = set.entries;
        if (entries == null) {
          final bytes = await request.getRuleSetBytes(
            set.url!,
            maxBytes: downloadBudget,
          );
          if (failed) return;
          checkCurrent();
          downloadBudget -= bytes.length;
          if (downloadBudget < 0) {
            throw const SurgeProfileException(1, 'Ruleset', .limit);
          }
          entries = await compute<Uint8List, Uint8List>(
            set.domainSet ? convertSurgeDomainSet : convertSurgeRuleSet,
            bytes,
          );
          downloads[set.name] = entries;
        }
        remaining -= entries.length;
        if (remaining < 0) {
          throw const SurgeProfileException(1, 'Ruleset', .limit);
        }
        checkCurrent();
        await _validateManagedSet(entries, core);
      } catch (_) {
        failed = true;
        rethrow;
      }
    }

    await Future.wait([
      for (final set in draft.sets) pool.run(() => prepareSet(set)),
    ]);
    checkCurrent();
    final converted = await compute(encodeManagedSurge, (
      body: draft.body,
      sets: draft.sets,
      downloads: downloads,
    ));
    checkCurrent();
    final info = response.headers.value('subscription-userinfo');
    return await profile
        .copyWith(
          label: profile.label.takeFirstValid([profile.defaultLabel]),
          autoUpdateDuration: installing
              ? draft.interval
              : profile.autoUpdateDuration,
          subscriptionInfo: info == null
              ? null
              : SubscriptionInfo.formHString(info),
        )
        .saveFile(
          converted,
          canCommit: canCommit,
          validate: (path, _) async {
            checkCurrent();
            return await core.validateConfig(path) == null
                ? null
                : strings.surgeConfigRejected;
          },
        );
  } on ProfileUpdateSuperseded {
    rethrow;
  } on SurgeProfileException catch (error) {
    throw _surgeError(error);
  } on DioException catch (error) {
    final status = error.response?.statusCode;
    throw MessageException(
      error.error is FormatException
          ? strings.importConfigInvalid
          : status == null
          ? strings.networkConnectionError
          : strings.networkBadResponseError(status),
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
    throw MessageException(strings.surgeConfigRejected);
  } on MessageException {
    rethrow;
  } catch (_) {
    throw MessageException(strings.importConfigInvalid);
  }
}

Future<void> _validateManagedSet(Uint8List entries, CoreController core) async {
  final name = 'managed-${snowflake.id}.new';
  final staged = File(await appPath.getProviderCachePath(name));
  try {
    await staged.safeWriteAsBytes(entries);
    final info = await core.compileRuleSet(name, validateClassical: true);
    if (info.behavior != RuleProviderBehavior.classical ||
        info.format != RuleProviderFormat.text) {
      throw MessageException(currentAppLocalizations.ruleTextInvalid);
    }
  } finally {
    await staged.safeDelete();
    await File('${staged.path}.mrs').safeDelete();
  }
}
