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

class _RecordingFlagsmithService extends FlagsmithService {
  final List<String> conversionUsers = [];
  final List<String> unsafeRetryUsers = [];
  bool flushResult;
  String? simulatedError;

  _RecordingFlagsmithService({
    this.flushResult = true,
    this.simulatedError,
  }) : super(enableEvents: false);

  @override
  String? get lastDeliveryError => flushResult ? null : simulatedError;

  @override
  void trackRecoveryCompleted(Identity user, {Map<String, dynamic>? metadata}) {
    conversionUsers.add(user.identifier);
  }

  @override
  void trackUnsafeRetryAttempted(
    Identity user, {
    Map<String, dynamic>? metadata,
  }) {
    unsafeRetryUsers.add(user.identifier);
  }

  @override
  Future<bool> flush() async => flushResult;
}

class _StubApiClient extends ApiClient {
  final String reconcileStatus;
  final List<String> reconcileUserIds = [];

  _StubApiClient({this.reconcileStatus = 'success'});

  @override
  Future<Map<String, dynamic>> reconcilePayment(
    String lookupKey, {
    String? userId,
    String trafficSource = 'human',
  }) async {
    if (userId != null) reconcileUserIds.add(userId);
    return {
      'transaction_id': 'tx_srv_1',
      'reference_id': 'ref_srv_1',
      'payment_intent_id': 'intent_srv_1',
      'status': reconcileStatus,
      'message': 'Reconciled from authoritative backend.',
    };
  }
}

void main() {
  late SharedPreferences prefs;
  late LocalStorage storage;
  late UserSession userSession;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    storage = LocalStorage(prefs);
    await storage.saveUserId('user_original_101');
    userSession = UserSession(storage);
  });

  PaymentTransaction makeUncertainTx({
    String id = 'tx_1',
    String intentId = 'intent_srv_1',
    bool isEnrolled = true,
    DateTime? exposedAt,
    String? experimentUserId = 'user_original_101',
    String? experimentVariant = 'resilient',
  }) {
    final now = DateTime.now();
    return PaymentTransaction(
      id: id,
      paymentIntentId: intentId,
      referenceId: 'ref_1',
      idempotencyKey: 'idem_1',
      amount: 50.0,
      state: BackendTransactionState.processing,
      clientCondition: ClientObservedCondition.networkTimeout,
      createdAt: now,
      updatedAt: now,
      requiresRecovery: true,
      isEnrolledInExperiment: isEnrolled,
      exposureRecordedAt: exposedAt,
      experimentUserId: experimentUserId,
      experimentVariant: experimentVariant,
    );
  }

  test('Unenrolled participant does NOT fire conversion or guardrail events', () async {
    final flagsmith = _RecordingFlagsmithService();
    final api = _StubApiClient(reconcileStatus: 'success');
    final bloc = RecoveryBloc(
      apiClient: api,
      flagsmithService: flagsmith,
      localStorage: storage,
      stateMachine: const TransactionStateMachine(),
      userSession: userSession,
    );

    final unenrolledTx = makeUncertainTx(
      isEnrolled: false,
      exposedAt: DateTime.now(),
    );

    bloc.add(ReconcileTransactionEvent(unenrolledTx));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(flagsmith.conversionUsers, isEmpty);

    bloc.add(AttemptRetryEvent(unenrolledTx));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(flagsmith.unsafeRetryUsers, isEmpty);

    await bloc.close();
  });

  test('Identity switching mid-session preserves original exposed identity for telemetry', () async {
    final flagsmith = _RecordingFlagsmithService();
    final api = _StubApiClient(reconcileStatus: 'success');
    final bloc = RecoveryBloc(
      apiClient: api,
      flagsmithService: flagsmith,
      localStorage: storage,
      stateMachine: const TransactionStateMachine(),
      userSession: userSession,
    );

    final tx = makeUncertainTx(
      isEnrolled: true,
      exposedAt: DateTime.now(),
      experimentUserId: 'user_original_101',
    );

    // Switch active session identity mid-session before reconciliation
    await userSession.setUserId('user_switched_999');
    expect(userSession.currentUser.identifier, equals('user_switched_999'));

    bloc.add(ReconcileTransactionEvent(tx));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(flagsmith.conversionUsers, equals(['user_original_101']));
    expect(api.reconcileUserIds, equals(['user_original_101']));

    await bloc.close();
  });

  test('App restart restores persisted experiment context and deduplicates conversions', () async {
    final exposedAt = DateTime.now().subtract(const Duration(seconds: 30));
    await storage.saveExperimentContext('intent_restart_1', {
      'variant': 'resilient',
      'is_enrolled': true,
      'exposure_recorded_at': exposedAt.toIso8601String(),
      'user_id': 'user_persisted_555',
    });

    // Simulate a transaction loaded from disk without in-memory experiment fields
    final bareTx = PaymentTransaction(
      id: 'tx_restart_1',
      paymentIntentId: 'intent_restart_1',
      referenceId: 'ref_restart_1',
      idempotencyKey: 'idem_restart_1',
      amount: 75.0,
      state: BackendTransactionState.processing,
      clientCondition: ClientObservedCondition.networkTimeout,
      createdAt: exposedAt,
      updatedAt: exposedAt,
      requiresRecovery: true,
      isEnrolledInExperiment: false,
      exposureRecordedAt: null,
      experimentUserId: null,
    );

    final flagsmith = _RecordingFlagsmithService();
    final api = _StubApiClient(reconcileStatus: 'success');

    // First RecoveryBloc instance after restart
    final blocAfterRestart1 = RecoveryBloc(
      apiClient: api,
      flagsmithService: flagsmith,
      localStorage: storage,
      stateMachine: const TransactionStateMachine(),
      userSession: userSession,
    );
    blocAfterRestart1.add(ReconcileTransactionEvent(bareTx));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(flagsmith.conversionUsers, equals(['user_persisted_555']));
    await blocAfterRestart1.close();

    // Second app restart (new RecoveryBloc with empty in-memory set) must NOT duplicate
    final blocAfterRestart2 = RecoveryBloc(
      apiClient: api,
      flagsmithService: flagsmith,
      localStorage: storage,
      stateMachine: const TransactionStateMachine(),
      userSession: userSession,
    );
    blocAfterRestart2.add(ReconcileTransactionEvent(bareTx));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(flagsmith.conversionUsers, hasLength(1));
    await blocAfterRestart2.close();
  });

  test('Failed Flagsmith flush surfaces delivery error instead of claiming confirmation', () async {
    final flagsmith = _RecordingFlagsmithService(
      flushResult: false,
      simulatedError: 'HTTP 503 Flagsmith Events API unreachable',
    );
    final api = _StubApiClient(reconcileStatus: 'success');
    final bloc = RecoveryBloc(
      apiClient: api,
      flagsmithService: flagsmith,
      localStorage: storage,
      stateMachine: const TransactionStateMachine(),
      userSession: userSession,
    );

    final tx = makeUncertainTx(
      isEnrolled: true,
      exposedAt: DateTime.now(),
    );

    final states = <RecoveryState>[];
    final sub = bloc.stream.listen(states.add);

    bloc.add(ReconcileTransactionEvent(tx));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final successState = states.whereType<RecoverySuccessState>().first;
    expect(successState.message, contains('delivery failed'));
    expect(successState.message, isNot(contains('confirmed ingestion')));

    await sub.cancel();
    await bloc.close();
  });
}
