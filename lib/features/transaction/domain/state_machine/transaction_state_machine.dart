import '../exceptions/transaction_exceptions.dart';
import '../models/payment_transaction.dart';
import '../models/transaction_state.dart';

class TransactionStateMachine {
  const TransactionStateMachine();

  PaymentTransaction transitionTo(
    PaymentTransaction transaction,
    BackendTransactionState targetState, {
    String? errorMessage,
  }) {
    if (transaction.state == targetState) {
      return transaction; // Idempotent no-op
    }

    if (!transaction.state.canTransitionTo(targetState)) {
      throw InvalidStateTransitionException(
        currentState: transaction.state,
        targetState: targetState,
      );
    }

    return transaction.copyWith(
      state: targetState,
      clientCondition: ClientObservedCondition.clear,
      updatedAt: DateTime.now(),
      errorMessage: errorMessage ?? transaction.errorMessage,
    );
  }

  /// Never treat network timeouts as payment failures!
  /// Marks client-observed condition as networkTimeout/unknown while keeping backend state intact.
  PaymentTransaction recordNetworkTimeout(PaymentTransaction transaction) {
    if (transaction.state.isTerminal) {
      return transaction;
    }

    return transaction.copyWith(
      clientCondition: ClientObservedCondition.networkTimeout,
      updatedAt: DateTime.now(),
      errorMessage: 'Network timeout during response receipt. Transaction status is unknown on client.',
    );
  }

  /// Record lost response from network
  PaymentTransaction recordResponseLoss(PaymentTransaction transaction) {
    if (transaction.state.isTerminal) {
      return transaction;
    }

    return transaction.copyWith(
      clientCondition: ClientObservedCondition.responseLoss,
      updatedAt: DateTime.now(),
      errorMessage: 'Payment response dropped by network. Backend execution state must be reconciled.',
    );
  }

  /// Validates whether a retry attempt is safe.
  /// Throws [UnsafeRetryException] if transaction is already successful, or still uncertain.
  void validateSafeRetry(PaymentTransaction transaction) {
    if (transaction.state == BackendTransactionState.success) {
      throw UnsafeRetryException(
        transactionId: transaction.id,
        currentState: transaction.state,
      );
    }

    if (transaction.clientCondition.requiresReconciliation &&
        !transaction.state.isTerminal) {
      throw UnsafeRetryException(
        transactionId: transaction.id,
        currentState: transaction.state,
      );
    }
  }

  /// Reconciles an uncertain transaction against the verified backend state.
  PaymentTransaction reconcile(
    PaymentTransaction transaction,
    BackendTransactionState verifiedState,
  ) {
    return transaction.copyWith(
      state: verifiedState,
      clientCondition: ClientObservedCondition.clear,
      updatedAt: DateTime.now(),
    );
  }
}
