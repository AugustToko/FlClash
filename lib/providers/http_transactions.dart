import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class HttpTransactionsState {
  final bool loading;
  final bool busy;
  final HttpTransactionCaptureStatus status;
  final List<HttpTransaction> transactions;
  final int configuredMaxEntries;
  final int configuredRetentionSeconds;
  final String errorCode;
  final int revision;

  const HttpTransactionsState({
    this.loading = false,
    this.busy = false,
    this.status = const HttpTransactionCaptureStatus(),
    this.transactions = const [],
    this.configuredMaxEntries = httpTransactionDefaultMaxEntries,
    this.configuredRetentionSeconds = httpTransactionDefaultRetentionSeconds,
    this.errorCode = '',
    this.revision = 0,
  });

  HttpTransactionsState copyWith({
    bool? loading,
    bool? busy,
    HttpTransactionCaptureStatus? status,
    List<HttpTransaction>? transactions,
    int? configuredMaxEntries,
    int? configuredRetentionSeconds,
    String? errorCode,
    int? revision,
  }) {
    return HttpTransactionsState(
      loading: loading ?? this.loading,
      busy: busy ?? this.busy,
      status: status ?? this.status,
      transactions: transactions ?? this.transactions,
      configuredMaxEntries: configuredMaxEntries ?? this.configuredMaxEntries,
      configuredRetentionSeconds:
          configuredRetentionSeconds ?? this.configuredRetentionSeconds,
      errorCode: errorCode ?? this.errorCode,
      revision: revision ?? this.revision,
    );
  }

  bool get enabled => status.enabled;

  int get completedCount =>
      transactions.where((transaction) => transaction.complete).length;

  int get tlsHelloCount =>
      transactions.where((transaction) => transaction.isTlsClientHello).length;
}

class HttpTransactionsNotifier extends Notifier<HttpTransactionsState> {
  HttpTransactionsNotifier({DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  Future<void> _operationTail = Future<void>.value();
  Future<void>? _reloadOperation;
  Timer? _expiryTimer;

  @override
  HttpTransactionsState build() {
    ref.onDispose(() => _expiryTimer?.cancel());
    ref.listen(coreStatusProvider, (previous, next) {
      if (next == CoreStatus.connected) {
        unawaited(reload());
        return;
      }
      handleCoreDisconnected();
    });
    return const HttpTransactionsState();
  }

  Future<T> _serialize<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final previous = _operationTail.catchError((_) {});
    _operationTail = previous.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  void setMaxEntries(int value) {
    if (state.enabled || state.busy) {
      return;
    }
    final bounded = value.clamp(
      httpTransactionMinimumMaxEntries,
      httpTransactionMaximumMaxEntries,
    );
    state = state.copyWith(
      configuredMaxEntries: bounded,
      errorCode: '',
      revision: state.revision + 1,
    );
  }

  void setRetentionSeconds(int value) {
    if (state.enabled || state.busy) {
      return;
    }
    final bounded = value.clamp(
      httpTransactionMinimumRetentionSeconds,
      httpTransactionMaximumRetentionSeconds,
    );
    state = state.copyWith(
      configuredRetentionSeconds: bounded,
      errorCode: '',
      revision: state.revision + 1,
    );
  }

  Future<void> reload() {
    final active = _reloadOperation;
    if (active != null) {
      return active;
    }
    state = state.copyWith(
      loading: true,
      errorCode: '',
      revision: state.revision + 1,
    );
    final operation = _serialize(() async {
      try {
        _requireConnected();
        final snapshot = await ref
            .read(coreHandlerProvider)
            .getHttpTransactions();
        if (!ref.mounted) {
          return;
        }
        state = state.copyWith(
          loading: false,
          status: snapshot.status,
          transactions: _mergeSnapshot(snapshot.status, snapshot.transactions),
          configuredMaxEntries: snapshot.status.maxEntries,
          configuredRetentionSeconds: snapshot.status.retentionSeconds,
          errorCode: '',
          revision: state.revision + 1,
        );
        _scheduleExpiry();
      } catch (error, stackTrace) {
        commonPrint.log(
          'HTTP transaction snapshot reload failed: '
          '${compactError(error)}, $stackTrace',
          logLevel: coreFailureLogLevel(error),
        );
        if (!ref.mounted) {
          return;
        }
        state = state.copyWith(
          loading: false,
          errorCode: _errorCode(error),
          revision: state.revision + 1,
        );
      } finally {
        _reloadOperation = null;
      }
    });
    _reloadOperation = operation;
    return operation;
  }

  Future<void> start() {
    return _serialize(() async {
      _requireConnected();
      state = state.copyWith(
        busy: true,
        errorCode: '',
        revision: state.revision + 1,
      );
      try {
        final status = await ref
            .read(coreHandlerProvider)
            .configureHttpTransactionCapture(
              HttpTransactionCaptureConfig(
                enabled: true,
                sessionId: uuidV4,
                maxEntries: state.configuredMaxEntries,
                retentionSeconds: state.configuredRetentionSeconds,
              ),
            );
        if (!status.enabled || status.sessionId.isEmpty) {
          throw const CoreMethodException(
            code: 'capture_not_enabled',
            message: 'Core did not enable HTTP metadata capture.',
          );
        }
        if (!ref.mounted) {
          return;
        }
        state = state.copyWith(
          busy: false,
          status: status,
          transactions: const [],
          configuredMaxEntries: status.maxEntries,
          configuredRetentionSeconds: status.retentionSeconds,
          errorCode: '',
          revision: state.revision + 1,
        );
        _scheduleExpiry();
      } catch (error) {
        if (ref.mounted) {
          state = state.copyWith(
            busy: false,
            errorCode: _errorCode(error),
            revision: state.revision + 1,
          );
        }
        rethrow;
      }
    });
  }

  Future<void> stop() {
    return _serialize(() async {
      _requireConnected();
      state = state.copyWith(
        busy: true,
        errorCode: '',
        revision: state.revision + 1,
      );
      try {
        final status = await ref
            .read(coreHandlerProvider)
            .configureHttpTransactionCapture(
              HttpTransactionCaptureConfig(
                enabled: false,
                maxEntries: state.configuredMaxEntries,
                retentionSeconds: state.configuredRetentionSeconds,
              ),
            );
        if (!ref.mounted) {
          return;
        }
        state = state.copyWith(
          busy: false,
          status: status,
          transactions: _retainedTransactions(state.transactions, status),
          errorCode: '',
          revision: state.revision + 1,
        );
        _scheduleExpiry();
      } catch (error) {
        if (ref.mounted) {
          state = state.copyWith(
            busy: false,
            errorCode: _errorCode(error),
            revision: state.revision + 1,
          );
        }
        rethrow;
      }
    });
  }

  Future<void> clear() {
    return _serialize(() async {
      _requireConnected();
      state = state.copyWith(
        busy: true,
        errorCode: '',
        revision: state.revision + 1,
      );
      try {
        final status = await ref
            .read(coreHandlerProvider)
            .clearHttpTransactions();
        if (!ref.mounted) {
          return;
        }
        state = state.copyWith(
          busy: false,
          status: status,
          transactions: _mergeSnapshot(status, const []),
          errorCode: '',
          revision: state.revision + 1,
        );
        _scheduleExpiry();
      } catch (error) {
        if (ref.mounted) {
          state = state.copyWith(
            busy: false,
            errorCode: _errorCode(error),
            revision: state.revision + 1,
          );
        }
        rethrow;
      }
    });
  }

  void applyEvent(HttpTransaction transaction) {
    if (!ref.mounted ||
        !transaction.valid ||
        !state.enabled ||
        transaction.sessionId != state.status.sessionId ||
        transaction.revision <= state.status.revision) {
      return;
    }
    final cutoff = _now().subtract(
      Duration(seconds: state.status.retentionSeconds),
    );
    if (!transaction.updatedAt.isAfter(cutoff)) {
      return;
    }
    final current = state.transactions;
    final index = current.indexWhere((item) => item.id == transaction.id);
    if (index >= 0 && current[index].revision >= transaction.revision) {
      return;
    }
    state = state.copyWith(
      transactions: _retainedTransactions([
        transaction,
        ...current,
      ], state.status),
      errorCode: '',
      revision: state.revision + 1,
    );
    _scheduleExpiry();
  }

  List<HttpTransaction> _mergeSnapshot(
    HttpTransactionCaptureStatus status,
    Iterable<HttpTransaction> transactions,
  ) {
    return _retainedTransactions([
      ...transactions.where((item) => item.sessionId == status.sessionId),
      if (state.status.sessionId == status.sessionId)
        ...state.transactions.where((item) => item.revision > status.revision),
    ], status);
  }

  List<HttpTransaction> _retainedTransactions(
    Iterable<HttpTransaction> transactions,
    HttpTransactionCaptureStatus status,
  ) {
    final cutoff = _now().subtract(Duration(seconds: status.retentionSeconds));
    final latest = <String, HttpTransaction>{};
    for (final transaction in transactions) {
      if (!transaction.valid || !transaction.updatedAt.isAfter(cutoff)) {
        continue;
      }
      final current = latest[transaction.id];
      if (current == null || current.revision < transaction.revision) {
        latest[transaction.id] = transaction;
      }
    }
    final retained = latest.values.toList()
      ..sort((a, b) => b.revision.compareTo(a.revision));
    return List.unmodifiable(retained.take(status.maxEntries));
  }

  void _scheduleExpiry() {
    _expiryTimer?.cancel();
    _expiryTimer = null;
    if (state.transactions.isEmpty) {
      return;
    }
    var earliest = state.transactions.first.updatedAt;
    for (final transaction in state.transactions.skip(1)) {
      if (transaction.updatedAt.isBefore(earliest)) {
        earliest = transaction.updatedAt;
      }
    }
    final expiresAt = earliest.add(
      Duration(seconds: state.status.retentionSeconds),
    );
    final milliseconds =
        ((expiresAt.difference(_now()).inMicroseconds + 999) ~/ 1000).clamp(
          0,
          httpTransactionMaximumRetentionSeconds * 1000,
        );
    _expiryTimer = Timer(Duration(milliseconds: milliseconds), () {
      _expiryTimer = null;
      if (!ref.mounted) {
        return;
      }
      final retained = _retainedTransactions(state.transactions, state.status);
      if (retained.length != state.transactions.length) {
        state = state.copyWith(
          transactions: retained,
          revision: state.revision + 1,
        );
      }
      _scheduleExpiry();
    });
  }

  void handleCoreDisconnected() {
    if (!ref.mounted) {
      return;
    }
    state = state.copyWith(
      loading: false,
      busy: false,
      status: HttpTransactionCaptureStatus(
        maxEntries: state.configuredMaxEntries,
        retentionSeconds: state.configuredRetentionSeconds,
      ),
      errorCode: 'core_disconnected',
      revision: state.revision + 1,
    );
    _scheduleExpiry();
  }

  void _requireConnected() {
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      throw const CoreMethodException(
        code: 'core_disconnected',
        message: 'The Core must be connected to inspect HTTP transactions.',
      );
    }
  }

  String _errorCode(Object error) => switch (error) {
    final CoreMethodException value => value.code,
    _ => 'unexpected_error',
  };
}

final httpTransactionsProvider =
    NotifierProvider<HttpTransactionsNotifier, HttpTransactionsState>(
      HttpTransactionsNotifier.new,
    );
