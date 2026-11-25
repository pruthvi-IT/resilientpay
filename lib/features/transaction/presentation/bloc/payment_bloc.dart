import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';
import 'package:flagsmith/flagsmith.dart';
import 'package:dio/dio.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/services/flagsmith_service.dart';
import '../../../../core/services/user_session.dart';
import '../../../../core/storage/local_storage.dart';
import '../../domain/models/payment_transaction.dart';
import '../../domain/models/transaction_state.dart';
import '../../domain/state_machine/transaction_state_machine.dart';

// --- Events ---
abstract class PaymentEvent {}

class InitiatePaymentEvent extends PaymentEvent {
  final double amount;
  final String? scenarioOverride;

  InitiatePaymentEvent({required this.amount, this.scenarioOverride});
}

class ResetPaymentEvent extends PaymentEvent {}

// --- States ---
abstract class PaymentState {}

class PaymentInitial extends PaymentState {}

class PaymentProcessing extends PaymentState {
  final String idempotencyKey;
  final double amount;
  PaymentProcessing({required this.idempotencyKey, required this.amount});
}

class PaymentSuccessState extends PaymentState {
  final PaymentTransaction transaction;
  PaymentSuccessState(this.transaction);
}

class PaymentUncertainState extends PaymentState {
  final PaymentTransaction transaction;
  final bool isResilientVariant;
  final String errorDescription;

  PaymentUncertainState({
    required this.transaction,
    required this.isResilientVariant,
    required this.errorDescription,
  });
}

class PaymentFailedState extends PaymentState {
  final PaymentTransaction transaction;
  final String errorDescription;
  PaymentFailedState({required this.transaction, required this.errorDescription});
}

// --- Bloc ---
class PaymentBloc extends Bloc<PaymentEvent, PaymentState> {
  final ApiClient apiClient;
  final FlagsmithService flagsmithService;
  final LocalStorage localStorage;
  final TransactionStateMachine stateMachine;
  final UserSession userSession;

  Identity get currentUser => userSession.currentUser;

  PaymentBloc({
    required this.apiClient,
    required this.flagsmithService,
    required this.localStorage,
    required this.stateMachine,
    required this.userSession,
  }) : super(PaymentInitial()) {
    on<InitiatePaymentEvent>(_onInitiatePayment);
    on<ResetPaymentEvent>((event, emit) => emit(PaymentInitial()));
  }

  Future<void> _onInitiatePayment(
    InitiatePaymentEvent event,
    Emitter<PaymentState> emit,
  ) async {
    final idempotencyKey = 'idem_${const Uuid().v4()}';
    emit(PaymentProcessing(idempotencyKey: idempotencyKey, amount: event.amount));

    // Pre-create local transaction tracker
    final now = DateTime.now();
    var localTx = PaymentTransaction(
      id: 'pending_tx_${idempotencyKey.substring(5, 15)}',
      referenceId: 'pending_ref_${idempotencyKey.substring(5, 15)}',
      idempotencyKey: idempotencyKey,
      amount: event.amount,
      state: BackendTransactionState.processing,
      clientCondition: ClientObservedCondition.clear,
      createdAt: now,
      updatedAt: now,
    );
    await localStorage.saveUnfinishedTransaction(localTx);

    try {
      final backendTx = await apiClient.initiatePayment(
        amount: event.amount,
        idempotencyKey: idempotencyKey,
        userId: currentUser.identifier,
        scenarioOverride: event.scenarioOverride,
      );

      // Successfully received response
      await localStorage.saveTransactionToHistory(backendTx);
      await localStorage.clearUnfinishedTransaction();

      if (backendTx.state == BackendTransactionState.success) {
        emit(PaymentSuccessState(backendTx));
      } else if (backendTx.state == BackendTransactionState.failed) {
        emit(PaymentFailedState(
          transaction: backendTx,
          errorDescription: backendTx.errorMessage ?? 'Payment rejected by provider',
        ));
      } else {
        // PENDING: uncertain state
        final experimentEval = await flagsmithService.evaluateResilienceExperiment(currentUser);
        emit(PaymentUncertainState(
          transaction: backendTx,
          isResilientVariant: experimentEval.isResilient,
          errorDescription: 'Transaction is pending confirmation from card network',
        ));
      }
    } on DioException catch (dioErr) {
      // Network Fault Encountered (504 response loss, 503 request loss, timeout, disconnection)
      final experimentEval = await flagsmithService.evaluateResilienceExperiment(currentUser);

      if (dioErr.response?.statusCode == 504 ||
          dioErr.type == DioExceptionType.connectionTimeout ||
          dioErr.type == DioExceptionType.receiveTimeout) {
        // GOLDEN RULE: Never treat timeout as payment failure!
        localTx = stateMachine.recordNetworkTimeout(localTx);
        await localStorage.saveUnfinishedTransaction(localTx);
        await localStorage.saveTransactionToHistory(localTx);

        if (experimentEval.isResilient) {
          userSession.markResilientTested();
        } else {
          userSession.markControlTested();
        }

        emit(PaymentUncertainState(
          transaction: localTx,
          isResilientVariant: experimentEval.isResilient,
          errorDescription: 'Connection timed out while awaiting payment response. Transaction state is uncertain.',
        ));
      } else if (dioErr.response?.statusCode == 503) {
        // Request Loss: dropped before backend
        localTx = stateMachine.transitionTo(
          localTx,
          BackendTransactionState.failed,
          errorMessage: 'Network dropped request before gateway receipt.',
        );
        await localStorage.saveTransactionToHistory(localTx);
        await localStorage.clearUnfinishedTransaction();

        emit(PaymentFailedState(
          transaction: localTx,
          errorDescription: 'Network dropped request. Safe to retry.',
        ));
      } else {
        // Other unexpected network loss
        localTx = stateMachine.recordResponseLoss(localTx);
        await localStorage.saveUnfinishedTransaction(localTx);
        await localStorage.saveTransactionToHistory(localTx);

        emit(PaymentUncertainState(
          transaction: localTx,
          isResilientVariant: experimentEval.isResilient,
          errorDescription: dioErr.message ?? 'Network connection disrupted during processing',
        ));
      }
    } catch (e) {
      localTx = stateMachine.recordNetworkTimeout(localTx);
      final experimentEval = await flagsmithService.evaluateResilienceExperiment(currentUser);
      emit(PaymentUncertainState(
        transaction: localTx,
        isResilientVariant: experimentEval.isResilient,
        errorDescription: e.toString(),
      ));
    }
  }
}
