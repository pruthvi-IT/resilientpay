import 'package:flutter_test/flutter_test.dart';
import 'package:resilientpay/features/transaction/domain/exceptions/transaction_exceptions.dart';
import 'package:resilientpay/features/transaction/domain/models/payment_transaction.dart';
import 'package:resilientpay/features/transaction/domain/models/transaction_state.dart';
import 'package:resilientpay/features/transaction/domain/state_machine/transaction_state_machine.dart';

void main() {
  const stateMachine = TransactionStateMachine();

  PaymentTransaction createTestTx({
    BackendTransactionState state = BackendTransactionState.created,
    ClientObservedCondition condition = ClientObservedCondition.clear,
  }) {
    final now = DateTime.now();
    return PaymentTransaction(
      id: 'tx_test_101',
      referenceId: 'ref_pay_101',
      idempotencyKey: 'idem_key_101',
      amount: 49.99,
      state: state,
      clientCondition: condition,
      createdAt: now,
      updatedAt: now,
    );
  }

  group('Transaction State Machine - Valid Transitions', () {
    test('created -> processing -> pending -> success', () {
      var tx = createTestTx(state: BackendTransactionState.created);
      
      tx = stateMachine.transitionTo(tx, BackendTransactionState.processing);
      expect(tx.state, equals(BackendTransactionState.processing));

      tx = stateMachine.transitionTo(tx, BackendTransactionState.pending);
      expect(tx.state, equals(BackendTransactionState.pending));

      tx = stateMachine.transitionTo(tx, BackendTransactionState.success);
      expect(tx.state, equals(BackendTransactionState.success));
      expect(tx.state.isTerminal, isTrue);
    });

    test('processing -> failed', () {
      var tx = createTestTx(state: BackendTransactionState.processing);
      tx = stateMachine.transitionTo(
        tx,
        BackendTransactionState.failed,
        errorMessage: 'Card declined',
      );
      expect(tx.state, equals(BackendTransactionState.failed));
      expect(tx.errorMessage, equals('Card declined'));
      expect(tx.state.isTerminal, isTrue);
    });

    test('idempotent transition to same state does not throw', () {
      final tx = createTestTx(state: BackendTransactionState.processing);
      final sameTx = stateMachine.transitionTo(tx, BackendTransactionState.processing);
      expect(sameTx.state, equals(BackendTransactionState.processing));
    });
  });

  group('Transaction State Machine - Invalid Transitions', () {
    test('jumping from created directly to success throws InvalidStateTransitionException', () {
      final tx = createTestTx(state: BackendTransactionState.created);
      expect(
        () => stateMachine.transitionTo(tx, BackendTransactionState.success),
        throwsA(isA<InvalidStateTransitionException>()),
      );
    });

    test('terminal state SUCCESS cannot transition to FAILED or PROCESSING', () {
      final tx = createTestTx(state: BackendTransactionState.success);
      expect(
        () => stateMachine.transitionTo(tx, BackendTransactionState.failed),
        throwsA(isA<InvalidStateTransitionException>()),
      );
      expect(
        () => stateMachine.transitionTo(tx, BackendTransactionState.processing),
        throwsA(isA<InvalidStateTransitionException>()),
      );
    });

    test('terminal state FAILED cannot transition back to PROCESSING or SUCCESS', () {
      final tx = createTestTx(state: BackendTransactionState.failed);
      expect(
        () => stateMachine.transitionTo(tx, BackendTransactionState.success),
        throwsA(isA<InvalidStateTransitionException>()),
      );
    });
  });

  group('Transaction State Machine - Timeout and Uncertainty Rules', () {
    test('network timeout leaves backend state intact and sets client condition to networkTimeout', () {
      final tx = createTestTx(state: BackendTransactionState.processing);
      
      final timedOutTx = stateMachine.recordNetworkTimeout(tx);
      
      // Critical fintech invariant: timeout is NEVER treated as a payment failure!
      expect(timedOutTx.state, equals(BackendTransactionState.processing));
      expect(timedOutTx.state, isNot(equals(BackendTransactionState.failed)));
      expect(timedOutTx.clientCondition, equals(ClientObservedCondition.networkTimeout));
      expect(timedOutTx.clientCondition.requiresReconciliation, isTrue);
    });

    test('response loss records client condition and keeps pending state', () {
      final tx = createTestTx(state: BackendTransactionState.pending);
      final lossTx = stateMachine.recordResponseLoss(tx);

      expect(lossTx.state, equals(BackendTransactionState.pending));
      expect(lossTx.clientCondition, equals(ClientObservedCondition.responseLoss));
      expect(lossTx.clientCondition.requiresReconciliation, isTrue);
    });

    test('reconciliation clears uncertain client condition and syncs verified state', () {
      final tx = createTestTx(
        state: BackendTransactionState.processing,
        condition: ClientObservedCondition.networkTimeout,
      );

      final reconciledTx = stateMachine.reconcile(tx, BackendTransactionState.success);

      expect(reconciledTx.state, equals(BackendTransactionState.success));
      expect(reconciledTx.clientCondition, equals(ClientObservedCondition.clear));
      expect(reconciledTx.clientCondition.requiresReconciliation, isFalse);
    });
  });

  group('Transaction State Machine - Double-Payment & Unsafe Retry Prevention', () {
    test('retrying an already successful transaction throws UnsafeRetryException', () {
      final tx = createTestTx(state: BackendTransactionState.success);

      expect(
        () => stateMachine.validateSafeRetry(tx),
        throwsA(isA<UnsafeRetryException>()),
      );
    });

    test('retrying an uncertain transaction without reconciliation throws UnsafeRetryException', () {
      final tx = createTestTx(
        state: BackendTransactionState.processing,
        condition: ClientObservedCondition.networkTimeout,
      );

      expect(
        () => stateMachine.validateSafeRetry(tx),
        throwsA(isA<UnsafeRetryException>()),
      );
    });

    test('retrying a confirmed FAILED transaction is safe and does not throw', () {
      final tx = createTestTx(
        state: BackendTransactionState.failed,
        condition: ClientObservedCondition.clear,
      );

      expect(() => stateMachine.validateSafeRetry(tx), returnsNormally);
    });
  });
}
