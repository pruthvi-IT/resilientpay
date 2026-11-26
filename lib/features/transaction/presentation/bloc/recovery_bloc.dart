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
      final lookupKey = event.transaction.idempotencyKey.isNotEmpty
          ? event.transaction.idempotencyKey
          : event.transaction.id;

      final result = await apiClient.reconcilePayment(
        lookupKey,
        userId: currentUser.identifier,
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
          result['transaction_id'] as String? ?? event.transaction.id;
      final actualRef =
          result['reference_id'] as String? ?? event.transaction.referenceId;
      final actualIntent = result['payment_intent_id'] as String? ??
          event.transaction.paymentIntentId;
      final updatedTx = event.transaction.copyWith(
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
      if (isEligibleForConversion(
        transaction: reconciledTx,
        verifiedState: verifiedState,
      )) {
        final dedupKey = reconciledTx.paymentIntentId ?? reconciledTx.id;
        _emittedConversionKeys.add(dedupKey);
        reconciledTx = reconciledTx.copyWith(conversionEmitted: true);

        flagsmithService.trackRecoveryCompleted(
          currentUser,
          metadata: {
            'transaction_id': reconciledTx.id,
            'payment_intent_id': reconciledTx.paymentIntentId,
            'reference_id': reconciledTx.referenceId,
            'status': verifiedState.name,
          },
        );
        final flushed = await flagsmithService.flush();
        if (!flushed) {
          flushNote =
              ' (Note: Flagsmith event delivery pending/failed: ${flagsmithService.lastDeliveryError})';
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
    // 1. Client-Side Domain Guardrail Check
    try {
      stateMachine.validateSafeRetry(event.transaction);
    } on UnsafeRetryException catch (ex) {
      if (event.transaction.isEnrolledInExperiment) {
        flagsmithService.trackUnsafeRetryAttempted(
          currentUser,
          metadata: {
            'transaction_id': event.transaction.id,
            'payment_intent_id': event.transaction.paymentIntentId,
            'reason': ex.message,
          },
        );
        await flagsmithService.flush();
      }

      emit(RecoveryUnsafeRetryBlockedState(
        transaction: event.transaction,
        warningMessage: ex.message,
      ));
      return;
    }

    emit(RecoveryLoading('Dispatching safe retry...'));
    try {
      final newTx = await apiClient.retryPayment(
        event.transaction.idempotencyKey.isNotEmpty
            ? event.transaction.idempotencyKey
            : event.transaction.id,
        userId: currentUser.identifier,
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
        if (event.transaction.isEnrolledInExperiment) {
          flagsmithService.trackUnsafeRetryAttempted(
            currentUser,
            metadata: {
              'transaction_id': event.transaction.id,
              'payment_intent_id': event.transaction.paymentIntentId,
              'reason': 'Backend 409 Conflict',
            },
          );
          await flagsmithService.flush();
        }

        final detail = dioErr.response?.data['detail'];
        final msg = detail is Map
            ? detail['message']
            : 'Unsafe retry blocked by server.';
        emit(RecoveryUnsafeRetryBlockedState(
          transaction: event.transaction,
          warningMessage: msg.toString(),
        ));
      } else {
        emit(RecoveryFailedState('Retry request failed: ${dioErr.message}'));
      }
    } catch (e) {
      emit(RecoveryFailedState('Retry failed: $e'));
    }
  }
}
