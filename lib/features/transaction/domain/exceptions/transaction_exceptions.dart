import '../models/transaction_state.dart';

abstract class TransactionException implements Exception {
  final String message;
  final String code;

  const TransactionException(this.message, {required this.code});

  @override
  String toString() => '[$code] $message';
}

class InvalidStateTransitionException extends TransactionException {
  final BackendTransactionState currentState;
  final BackendTransactionState targetState;

  InvalidStateTransitionException({
    required this.currentState,
    required this.targetState,
  }) : super(
          'Cannot transition transaction from ${currentState.name.toUpperCase()} to ${targetState.name.toUpperCase()}',
          code: 'INVALID_STATE_TRANSITION',
        );
}

class UnsafeRetryException extends TransactionException {
  final String transactionId;
  final BackendTransactionState currentState;

  UnsafeRetryException({
    required this.transactionId,
    required this.currentState,
  }) : super(
          'Unsafe retry rejected for transaction $transactionId in state ${currentState.name.toUpperCase()}. Reconcile transaction before retrying.',
          code: 'UNSAFE_RETRY_DETECTED',
        );
}

class IdempotencyConflictException extends TransactionException {
  final String idempotencyKey;

  IdempotencyConflictException(this.idempotencyKey)
      : super(
          'Idempotency key $idempotencyKey has already been used for an existing transaction with different parameters.',
          code: 'IDEMPOTENCY_CONFLICT',
        );
}

class ReconciliationRequiredException extends TransactionException {
  final String transactionId;
  final ClientObservedCondition condition;

  ReconciliationRequiredException({
    required this.transactionId,
    required this.condition,
  }) : super(
          'Transaction $transactionId is in client condition ${condition.name.toUpperCase()}. Status query or reconciliation required.',
          code: 'RECONCILIATION_REQUIRED',
        );
}
