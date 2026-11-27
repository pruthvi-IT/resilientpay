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

  Future<ResilienceExperimentEvaluation> _evaluateAtRecoveryEntry(
    Identity evaluatedIdentity, {
    required bool isDemo,
  }) {
    // Developer/demo identities preview without recording measured experiment exposures.
    if (isDemo) {
      return flagsmithService.previewAssignedVariant(evaluatedIdentity);
    }
    return flagsmithService.evaluateRecoveryExposure(evaluatedIdentity);
  }

  Future<void> _onInitiatePayment(
    InitiatePaymentEvent event,
    Emitter<PaymentState> emit,
  ) async {
    final evaluatedIdentity = currentUser;
    final evaluatedTrafficSource = userSession.trafficSource;
    final isDemo = userSession.isDemoIdentity;
    final idempotencyKey = 'idem_${const Uuid().v4()}';
    final paymentIntentId = 'intent_${const Uuid().v4()}';
    emit(PaymentProcessing(idempotencyKey: idempotencyKey, amount: event.amount));

    final now = DateTime.now();
    var localTx = PaymentTransaction(
      id: 'pending_tx_${idempotencyKey.substring(5, 15)}',
      paymentIntentId: paymentIntentId,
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
        paymentIntentId: paymentIntentId,
        userId: evaluatedIdentity.identifier,
        trafficSource: evaluatedTrafficSource,
        scenarioOverride: event.scenarioOverride,
      );

      await localStorage.saveTransactionToHistory(backendTx);
      await localStorage.clearUnfinishedTransaction();

      if (backendTx.state == BackendTransactionState.success) {
        emit(PaymentSuccessState(backendTx));
      } else if (backendTx.state == BackendTransactionState.failed) {
        emit(PaymentFailedState(
          transaction: backendTx,
          errorDescription:
              backendTx.errorMessage ?? 'Payment rejected by provider',
        ));
      } else {
        // PENDING: participant enters recovery experience -> record exposure now
        final experimentEval =
            await _evaluateAtRecoveryEntry(evaluatedIdentity, isDemo: isDemo);
        final isEnrolled =
            experimentEval.isEnrolled && !experimentEval.evaluationFailed;
        final exposedAt = DateTime.now();
        final exposedUserId = evaluatedIdentity.identifier;
        final recoveryTx = backendTx.copyWith(
          requiresRecovery: true,
          isEnrolledInExperiment: isEnrolled,
          exposureRecordedAt: exposedAt,
          experimentVariant: experimentEval.variant,
          experimentUserId: exposedUserId,
        );
        await localStorage.saveExperimentContext(
          recoveryTx.paymentIntentId ?? recoveryTx.id,
          {
            'variant': experimentEval.variant,
            'is_enrolled': isEnrolled,
            'exposure_recorded_at': exposedAt.toIso8601String(),
            'user_id': exposedUserId,
          },
        );
        await localStorage.saveUnfinishedTransaction(recoveryTx);
        await localStorage.saveTransactionToHistory(recoveryTx);

        if (experimentEval.isResilient) {
          userSession.markResilientTested();
        } else {
          userSession.markControlTested();
        }

        emit(PaymentUncertainState(
          transaction: recoveryTx,
          isResilientVariant: experimentEval.isResilient,
          errorDescription:
              'Transaction is pending confirmation from card network',
        ));
      }
    } on DioException catch (dioErr) {
      if (dioErr.response?.statusCode == 503) {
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
        return;
      }

      // Network timeout / 504 response loss / disconnection -> participant enters recovery!
      final experimentEval =
          await _evaluateAtRecoveryEntry(evaluatedIdentity, isDemo: isDemo);
      if (dioErr.response?.statusCode == 504 ||
          dioErr.type == DioExceptionType.connectionTimeout ||
          dioErr.type == DioExceptionType.receiveTimeout) {
        localTx = stateMachine.recordNetworkTimeout(localTx);
      } else {
        localTx = stateMachine.recordResponseLoss(localTx);
      }

      final isEnrolled =
          experimentEval.isEnrolled && !experimentEval.evaluationFailed;
      final exposedAt = DateTime.now();
      final exposedUserId = evaluatedIdentity.identifier;

      localTx = localTx.copyWith(
        requiresRecovery: true,
        isEnrolledInExperiment: isEnrolled,
        exposureRecordedAt: exposedAt,
        experimentVariant: experimentEval.variant,
        experimentUserId: exposedUserId,
      );
      await localStorage.saveExperimentContext(
        localTx.paymentIntentId ?? localTx.id,
        {
          'variant': experimentEval.variant,
          'is_enrolled': isEnrolled,
          'exposure_recorded_at': exposedAt.toIso8601String(),
          'user_id': exposedUserId,
        },
      );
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
        errorDescription: experimentEval.evaluationFailed
            ? 'Connection timed out (Flagsmith evaluation unavailable; defaulting safely without enrolling).'
            : 'Connection timed out while awaiting payment response. Transaction state is uncertain.',
      ));
    } catch (e) {
      await localStorage.clearUnfinishedTransaction();
      emit(PaymentFailedState(
        transaction: localTx,
        errorDescription: 'Unexpected client error: $e',
      ));
    }
  }
}
