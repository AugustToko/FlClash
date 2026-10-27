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
  Future<void> _operationTail = Future<void>.value();
  Future<void>? _reloadOperation;

  @override
  HttpTransactionsState build() {
    ref.listen(coreStatusProvider, (previous, next) {
      if (next == CoreStatus.connected) {
        unawaited(reload());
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
          transactions: snapshot.transactions,
          configuredMaxEntries: snapshot.status.maxEntries,
          configuredRetentionSeconds: snapshot.status.retentionSeconds,
          errorCode: '',
          revision: state.revision + 1,
        );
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
          errorCode: '',
          revision: state.revision + 1,
        );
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
          transactions: const [],
          errorCode: '',
          revision: state.revision + 1,
        );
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
        transaction.sessionId != state.status.sessionId) {
      return;
    }
    final current = state.transactions;
    final index = current.indexWhere((item) => item.id == transaction.id);
    if (index >= 0 && current[index].revision >= transaction.revision) {
      return;
    }
    final updated = <HttpTransaction>[transaction];
    for (final item in current) {
      if (item.id != transaction.id) {
        updated.add(item);
      }
      if (updated.length >= state.status.maxEntries) {
        break;
      }
    }
    state = state.copyWith(
      transactions: List.unmodifiable(updated),
      errorCode: '',
      revision: state.revision + 1,
    );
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
