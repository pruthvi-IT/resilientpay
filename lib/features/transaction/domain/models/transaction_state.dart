enum BackendTransactionState {
  created,
  processing,
  pending,
  success,
  failed,
  cancelled;

  bool get isTerminal =>
      this == BackendTransactionState.success ||
      this == BackendTransactionState.failed ||
      this == BackendTransactionState.cancelled;

  bool canTransitionTo(BackendTransactionState next) {
    if (this == next) return true; // idempotent
    if (isTerminal) return false; // terminal states cannot transition

    switch (this) {
      case BackendTransactionState.created:
        return next == BackendTransactionState.processing ||
            next == BackendTransactionState.cancelled;
      case BackendTransactionState.processing:
        return next == BackendTransactionState.pending ||
            next == BackendTransactionState.success ||
            next == BackendTransactionState.failed ||
            next == BackendTransactionState.cancelled;
      case BackendTransactionState.pending:
        return next == BackendTransactionState.success ||
            next == BackendTransactionState.failed ||
            next == BackendTransactionState.cancelled;
      case BackendTransactionState.success:
      case BackendTransactionState.failed:
      case BackendTransactionState.cancelled:
        return false;
    }
  }
}

enum ClientObservedCondition {
  clear,
  unknown,
  networkTimeout,
  responseLoss;

  bool get requiresReconciliation =>
      this == ClientObservedCondition.unknown ||
      this == ClientObservedCondition.networkTimeout ||
      this == ClientObservedCondition.responseLoss;
}
