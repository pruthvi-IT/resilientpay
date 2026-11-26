import 'package:flagsmith/flagsmith.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:resilientpay/core/network/api_client.dart';
import 'package:resilientpay/core/services/flagsmith_service.dart';
import 'package:resilientpay/core/services/user_session.dart';
import 'package:resilientpay/core/storage/local_storage.dart';
import 'package:resilientpay/features/transaction/domain/models/payment_transaction.dart';
import 'package:resilientpay/features/transaction/domain/models/transaction_state.dart';
import 'package:resilientpay/features/transaction/domain/state_machine/transaction_state_machine.dart';
import 'package:resilientpay/features/transaction/presentation/bloc/recovery_bloc.dart';

class _StubFlagsmithService extends FlagsmithService {
  _StubFlagsmithService() : super(enableEvents: false);
}

void main() {
  late RecoveryBloc recoveryBloc;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = LocalStorage(prefs);
    recoveryBloc = RecoveryBloc(
      apiClient: ApiClient(),
      flagsmithService: _StubFlagsmithService(),
      localStorage: storage,
      stateMachine: const TransactionStateMachine(),
      userSession: UserSession(storage),
    );
  });

  tearDown(() async {
    await recoveryBloc.close();
  });

  PaymentTransaction baseTx({
    BackendTransactionState state = BackendTransactionState.processing,
    ClientObservedCondition condition = ClientObservedCondition.networkTimeout,
    bool requiresRecovery = true,
    bool isEnrolled = true,
    DateTime? exposedAt,
    bool conversionEmitted = false,
  }) {
    final now = DateTime.now();
    return PaymentTransaction(
      id: 'tx_test_1',
      paymentIntentId: 'intent_test_1',
      referenceId: 'ref_test_1',
      idempotencyKey: 'idem_test_1',
      amount: 50.0,
      state: state,
      clientCondition: condition,
      createdAt: now,
      updatedAt: now,
      requiresRecovery: requiresRecovery,
      isEnrolledInExperiment: isEnrolled,
      exposureRecordedAt: exposedAt ?? now,
      conversionEmitted: conversionEmitted,
    );
  }

  test('SUCCESS within attribution window and enrolled IS eligible', () {
    final tx = baseTx();
    expect(
      recoveryBloc.isEligibleForConversion(
        transaction: tx,
        verifiedState: BackendTransactionState.success,
      ),
      isTrue,
    );
  });

  test('FAILED outcome is NEVER eligible for recovery conversion', () {
    final tx = baseTx();
    expect(
      recoveryBloc.isEligibleForConversion(
        transaction: tx,
        verifiedState: BackendTransactionState.failed,
      ),
      isFalse,
    );
  });

  test('PENDING outcome is NOT eligible for recovery conversion', () {
    final tx = baseTx();
    expect(
      recoveryBloc.isEligibleForConversion(
        transaction: tx,
        verifiedState: BackendTransactionState.pending,
      ),
      isFalse,
    );
  });

  test('UNKNOWN / unverified PROCESSING outcome is NOT eligible', () {
    final tx = baseTx(condition: ClientObservedCondition.unknown);
    expect(
      recoveryBloc.isEligibleForConversion(
        transaction: tx,
        verifiedState: BackendTransactionState.processing,
      ),
      isFalse,
    );
  });

  test('Duplicate conversion is prevented when conversionEmitted is true', () {
    final tx = baseTx(conversionEmitted: true);
    expect(
      recoveryBloc.isEligibleForConversion(
        transaction: tx,
        verifiedState: BackendTransactionState.success,
      ),
      isFalse,
    );
  });

  test('Outcome outside 5-minute attribution window is NOT eligible', () {
    final sixMinsAgo = DateTime.now().subtract(const Duration(minutes: 6));
    final tx = baseTx(exposedAt: sixMinsAgo);
    expect(
      recoveryBloc.isEligibleForConversion(
        transaction: tx,
        verifiedState: BackendTransactionState.success,
      ),
      isFalse,
    );
  });

  test('Unenrolled participant is NOT eligible for conversion', () {
    final tx = baseTx(isEnrolled: false);
    expect(
      recoveryBloc.isEligibleForConversion(
        transaction: tx,
        verifiedState: BackendTransactionState.success,
      ),
      isFalse,
    );
  });

  test('FlagsmithService returns unassigned when key is missing (no silent control)', () async {
    final service = FlagsmithService(apiKey: '');
    final eval = await service.evaluateRecoveryExposure(Identity(identifier: 'u1'));
    expect(eval.evaluationFailed, isTrue);
    expect(eval.variant, equals('unassigned'));
    expect(eval.isEnrolled, isFalse);
  });
}
