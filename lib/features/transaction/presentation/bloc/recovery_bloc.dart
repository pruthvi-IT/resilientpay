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
  RecoveryUnsafeRetryBlockedState({required this.transaction, required this.warningMessage});
}

class RecoveryFailedState extends RecoveryState {
  final String errorMessage;
  RecoveryFailedState(this.errorMessage);
}

// --- Bloc ---
class RecoveryBloc extends Bloc<RecoveryEvent, RecoveryState> {
  final ApiClient apiClient;
  final FlagsmithService flagsmithService;
  final LocalStorage localStorage;
  final TransactionStateMachine stateMachine;
  final UserSession userSession;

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

  Future<void> _onReconcile(
    ReconcileTransactionEvent event,
    Emitter<RecoveryState> emit,
  ) async {
    emit(RecoveryLoading('Reconciling transaction with banking provider...'));
    try {
      // 1. Prioritize idempotencyKey if transaction was saved with a pending placeholder ID
      final lookupKey = event.transaction.idempotencyKey.isNotEmpty
          ? event.transaction.idempotencyKey
          : event.transaction.id;

      final result = await apiClient.reconcilePayment(
        lookupKey,
        userId: currentUser.identifier,
      );

      final verifiedStateName = result['status'] as String? ?? 'success';
      final verifiedState = BackendTransactionState.values.byName(verifiedStateName);

      // Update actual transaction ID from backend response if available
      final actualId = result['transaction_id'] as String? ?? event.transaction.id;
      final actualRef = result['reference_id'] as String? ?? event.transaction.referenceId;
      var updatedTx = event.transaction.copyWith(id: actualId, referenceId: actualRef);

      // 2. Reconcile in domain state machine
      final reconciledTx = stateMachine.reconcile(updatedTx, verifiedState);
      await localStorage.saveTransactionToHistory(reconciledTx);
      await localStorage.clearUnfinishedTransaction();

      // 3. Flagsmith Primary Conversion Metric: payment_recovery_completed
      flagsmithService.trackRecoveryCompleted(
        currentUser,
        metadata: {
          'transaction_id': reconciledTx.id,
          'reference_id': reconciledTx.referenceId,
          'status': verifiedState.name,
        },
      );
      await flagsmithService.flush();

      emit(RecoverySuccessState(
        transaction: reconciledTx,
        message: result['message'] as String? ?? 'Transaction successfully reconciled and confirmed.',
      ));
    } catch (e) {
      // Fallback: If network is still down, check local cache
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
      // Log Flagsmith Guardrail Metric: unsafe_retry_attempted
      flagsmithService.trackUnsafeRetryAttempted(
        currentUser,
        metadata: {
          'transaction_id': event.transaction.id,
          'reason': ex.message,
        },
      );
      await flagsmithService.flush();

      emit(RecoveryUnsafeRetryBlockedState(
        transaction: event.transaction,
        warningMessage: ex.message,
      ));
      return;
    }

    emit(RecoveryLoading('Dispatching safe retry...'));
    try {
      final newTx = await apiClient.retryPayment(
        event.transaction.id,
        userId: currentUser.identifier,
      );

      await localStorage.saveTransactionToHistory(newTx);
      await localStorage.clearUnfinishedTransaction();

      emit(RecoverySuccessState(
        transaction: newTx,
        message: 'Payment retry successfully processed!',
      ));
    } on DioException catch (dioErr) {
      if (dioErr.response?.statusCode == 409) {
        // Backend blocked unsafe retry!
        flagsmithService.trackUnsafeRetryAttempted(
          currentUser,
          metadata: {
            'transaction_id': event.transaction.id,
            'reason': 'Backend 409 Conflict',
          },
        );
        await flagsmithService.flush();

        final detail = dioErr.response?.data['detail'];
        final msg = detail is Map ? detail['message'] : 'Unsafe retry blocked by server.';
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
