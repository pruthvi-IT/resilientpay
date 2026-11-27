import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flagsmith/flagsmith.dart';
import 'package:dio/dio.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/services/flagsmith_service.dart';
import '../../../../core/services/user_session.dart';
import '../../../../core/storage/local_storage.dart';
import '../../domain/exceptions/transaction_exceptions.dart';
import '../../domain/models/payment_transaction.dart';
import '../../domain/models/transaction_state.dart';
import '../../domain/state_machine/transaction_state_machine.dart';

// --- Events ---
abstract class RecoveryEvent {}

class ReconcileTransactionEvent extends RecoveryEvent {
  final PaymentTransaction transaction;
  ReconcileTransactionEvent(this.transaction);
}

class AttemptRetryEvent extends RecoveryEvent {
  final PaymentTransaction transaction;
  AttemptRetryEvent(this.transaction);
}

// --- States ---
abstract class RecoveryState {}

class RecoveryInitial extends RecoveryState {}

class RecoveryLoading extends RecoveryState {
  final String action;
  RecoveryLoading(this.action);
}

class RecoverySuccessState extends RecoveryState {
  final PaymentTransaction transaction;
  final String message;
  RecoverySuccessState({required this.transaction, required this.message});
}

class RecoveryUnsafeRetryBlockedState extends RecoveryState {
  final PaymentTransaction transaction;
  final String warningMessage;
  RecoveryUnsafeRetryBlockedState({
    required this.transaction,
    required this.warningMessage,
  });
}

class RecoveryFailedState extends RecoveryState {
  final String errorMessage;
  RecoveryFailedState(this.errorMessage);
}

// --- Bloc ---
class RecoveryBloc extends Bloc<RecoveryEvent, RecoveryState> {
  static const Duration attributionWindow = Duration(minutes: 5);

  final ApiClient apiClient;
  final FlagsmithService flagsmithService;
  final LocalStorage localStorage;
  final TransactionStateMachine stateMachine;
  final UserSession userSession;
  final Set<String> _emittedConversionKeys = {};

  Identity get currentUser => userSession.currentUser;

  RecoveryBloc({
    required this.apiClient,
    required this.flagsmithService,
    required this.localStorage,
    required this.stateMachine,
    required this.userSession,
  }) : super(RecoveryInitial()) {
    on<ReconcileTransactionEvent>(_onReconcile);
    on<AttemptRetryEvent>(_onAttemptRetry);
  }

  /// Restores persisted experiment context if the transaction was loaded after an app restart.
  PaymentTransaction _restoreExperimentContext(PaymentTransaction tx) {
    if (tx.experimentUserId != null && tx.exposureRecordedAt != null) {
      return tx;
    }
    final key = tx.paymentIntentId ?? tx.id;
    final ctx = localStorage.getExperimentContext(key) ??
        localStorage.getExperimentContext(tx.id);
    if (ctx == null) return tx;

    DateTime? parsedExposedAt = tx.exposureRecordedAt;
    if (parsedExposedAt == null && ctx['exposure_recorded_at'] is String) {
      parsedExposedAt =
          DateTime.tryParse(ctx['exposure_recorded_at'] as String);
    }
    return tx.copyWith(
      isEnrolledInExperiment:
          tx.isEnrolledInExperiment || (ctx['is_enrolled'] as bool? ?? false),
      exposureRecordedAt: parsedExposedAt,
      experimentVariant: tx.experimentVariant ?? ctx['variant'] as String?,
      experimentUserId: tx.experimentUserId ?? ctx['user_id'] as String?,
    );
  }

  /// Always emits telemetry under the original exposed participant identity
  /// even if the user switched identities or restarted the app.
  Identity _resolveTelemetryIdentity(PaymentTransaction tx) {
    final originalId = tx.experimentUserId;
    if (originalId != null && originalId.isNotEmpty) {
      return Identity(identifier: originalId);
    }
    return currentUser;
  }

  bool _isDemoParticipant(Identity identity) =>
      identity.identifier.startsWith('demo_') ||
      identity.identifier.startsWith('sim_');

  /// Pure eligibility check for emitting `payment_recovery_completed`:
  /// 1. Authoritative backend status is SUCCESS
  /// 2. Original transaction required recovery
  /// 3. Participant is enrolled in the experiment
  /// 4. Outcome occurs within the 5-minute attribution window
  /// 5. Conversion has not already been emitted for this intent/transaction
  bool isEligibleForConversion({
    required PaymentTransaction transaction,
    required BackendTransactionState verifiedState,
    DateTime? now,
  }) {
    if (verifiedState != BackendTransactionState.success) return false;
    if (!transaction.requiresRecovery) return false;
    if (!transaction.isEnrolledInExperiment) return false;
    if (transaction.conversionEmitted) return false;

    final dedupKey = transaction.paymentIntentId ?? transaction.id;
    if (_emittedConversionKeys.contains(dedupKey)) return false;
    if (localStorage.hasConversionEmitted(dedupKey)) return false;

    final exposedAt = transaction.exposureRecordedAt;
    if (exposedAt == null) return false;
    final currentTime = now ?? DateTime.now();
    if (currentTime.difference(exposedAt) > attributionWindow) return false;

    return true;
  }

  Future<void> _onReconcile(
    ReconcileTransactionEvent event,
    Emitter<RecoveryState> emit,
  ) async {
    emit(RecoveryLoading('Reconciling transaction with banking provider...'));
    try {
      final hydratedTx = _restoreExperimentContext(event.transaction);
      final lookupKey = hydratedTx.idempotencyKey.isNotEmpty
          ? hydratedTx.idempotencyKey
          : hydratedTx.id;
      final telemetryIdentity = _resolveTelemetryIdentity(hydratedTx);

      final result = await apiClient.reconcilePayment(
        lookupKey,
        userId: telemetryIdentity.identifier,
        trafficSource: userSession.trafficSource,
      );

      final verifiedStateName = result['status'] as String? ?? 'unknown';
      if (!BackendTransactionState.values
          .any((s) => s.name == verifiedStateName)) {
        emit(RecoveryFailedState(
            'Unrecognized authoritative state: $verifiedStateName'));
        return;
      }
      final verifiedState =
          BackendTransactionState.values.byName(verifiedStateName);

      final actualId =
          result['transaction_id'] as String? ?? hydratedTx.id;
      final actualRef =
          result['reference_id'] as String? ?? hydratedTx.referenceId;
      final actualIntent = result['payment_intent_id'] as String? ??
          hydratedTx.paymentIntentId;
      final updatedTx = hydratedTx.copyWith(
        id: actualId,
        referenceId: actualRef,
        paymentIntentId: actualIntent,
      );

      var reconciledTx = stateMachine.reconcile(updatedTx, verifiedState);

      if (verifiedState == BackendTransactionState.failed ||
          verifiedState == BackendTransactionState.cancelled) {
        await localStorage.saveTransactionToHistory(reconciledTx);
        await localStorage.clearUnfinishedTransaction();
        emit(RecoveryFailedState(
          'Authoritative bank status is ${verifiedState.name.toUpperCase()}. No recovery conversion emitted.',
        ));
        return;
      }

      if (verifiedState == BackendTransactionState.pending ||
          verifiedState == BackendTransactionState.processing) {
        await localStorage.saveTransactionToHistory(reconciledTx);
        emit(RecoveryFailedState(
          'Transaction is still ${verifiedState.name.toUpperCase()} at provider. Try reconciling again shortly.',
        ));
        return;
      }

      // Authoritative SUCCESS: check strict conversion eligibility
      var flushNote = '';
      if (_isDemoParticipant(telemetryIdentity)) {
        flushNote =
            ' (Demo mode: Flagsmith telemetry excluded from live experiment.)';
      } else if (isEligibleForConversion(
        transaction: reconciledTx,
        verifiedState: verifiedState,
      )) {
        final dedupKey = reconciledTx.paymentIntentId ?? reconciledTx.id;
        _emittedConversionKeys.add(dedupKey);
        await localStorage.markConversionEmitted(dedupKey);
        reconciledTx = reconciledTx.copyWith(conversionEmitted: true);

        flagsmithService.trackRecoveryCompleted(
          telemetryIdentity,
          metadata: {
            'transaction_id': reconciledTx.id,
            'payment_intent_id': reconciledTx.paymentIntentId,
            'reference_id': reconciledTx.referenceId,
            'status': verifiedState.name,
          },
        );
        flushNote = ' (Flagsmith conversion queued for delivery';
        final flushed = await flagsmithService.flush();
        if (flushed) {
          flushNote = '$flushNote; confirmed ingestion.)';
        } else {
          flushNote =
              '$flushNote; delivery failed: ${flagsmithService.lastDeliveryError ?? 'unknown error'})';
        }
      }

      await localStorage.saveTransactionToHistory(reconciledTx);
      await localStorage.clearUnfinishedTransaction();

      emit(RecoverySuccessState(
        transaction: reconciledTx,
        message:
            '${result['message'] as String? ?? 'Transaction successfully reconciled and confirmed.'}$flushNote',
      ));
    } catch (e) {
      emit(RecoveryFailedState('Unable to reach server for reconciliation: $e'));
    }
  }

  Future<void> _onAttemptRetry(
    AttemptRetryEvent event,
    Emitter<RecoveryState> emit,
  ) async {
    final hydratedTx = _restoreExperimentContext(event.transaction);
    final telemetryIdentity = _resolveTelemetryIdentity(hydratedTx);

    // 1. Client-Side Domain Guardrail Check
    try {
      stateMachine.validateSafeRetry(hydratedTx);
    } on UnsafeRetryException catch (ex) {
      var telemetryStatus = '';
      if (_isDemoParticipant(telemetryIdentity)) {
        telemetryStatus =
            ' [Demo mode: guardrail event excluded from live experiment]';
      } else if (hydratedTx.isEnrolledInExperiment) {
        flagsmithService.trackUnsafeRetryAttempted(
          telemetryIdentity,
          metadata: {
            'transaction_id': hydratedTx.id,
            'payment_intent_id': hydratedTx.paymentIntentId,
            'reason': ex.message,
          },
        );
        final flushed = await flagsmithService.flush();
        telemetryStatus = flushed
            ? ' [Guardrail event queued and confirmed delivered to Flagsmith]'
            : ' [Guardrail event queued; delivery failed: ${flagsmithService.lastDeliveryError ?? 'unknown error'}]';
      }

      emit(RecoveryUnsafeRetryBlockedState(
        transaction: hydratedTx,
        warningMessage: '${ex.message}$telemetryStatus',
      ));
      return;
    }

    emit(RecoveryLoading('Dispatching safe retry...'));
    try {
      final newTx = await apiClient.retryPayment(
        hydratedTx.idempotencyKey.isNotEmpty
            ? hydratedTx.idempotencyKey
            : hydratedTx.id,
        userId: telemetryIdentity.identifier,
        trafficSource: userSession.trafficSource,
      );

      await localStorage.saveTransactionToHistory(newTx);
      await localStorage.clearUnfinishedTransaction();

      emit(RecoverySuccessState(
        transaction: newTx,
        message: 'Payment retry successfully processed!',
      ));
    } on DioException catch (dioErr) {
      if (dioErr.response?.statusCode == 409) {
        var telemetryStatus = '';
        if (_isDemoParticipant(telemetryIdentity)) {
          telemetryStatus =
              ' [Demo mode: guardrail event excluded from live experiment]';
        } else if (hydratedTx.isEnrolledInExperiment) {
          flagsmithService.trackUnsafeRetryAttempted(
            telemetryIdentity,
            metadata: {
              'transaction_id': hydratedTx.id,
              'payment_intent_id': hydratedTx.paymentIntentId,
              'reason': 'Backend 409 Conflict',
            },
          );
          final flushed = await flagsmithService.flush();
          telemetryStatus = flushed
              ? ' [Guardrail event queued and confirmed delivered to Flagsmith]'
              : ' [Guardrail event queued; delivery failed: ${flagsmithService.lastDeliveryError ?? 'unknown error'}]';
        }

        final detail = dioErr.response?.data['detail'];
        final msg = detail is Map
            ? detail['message']
            : 'Unsafe retry blocked by server.';
        emit(RecoveryUnsafeRetryBlockedState(
          transaction: hydratedTx,
          warningMessage: '$msg$telemetryStatus',
        ));
      } else {
        emit(RecoveryFailedState('Retry request failed: ${dioErr.message}'));
      }
    } catch (e) {
      emit(RecoveryFailedState('Retry failed: $e'));
    }
  }
}
