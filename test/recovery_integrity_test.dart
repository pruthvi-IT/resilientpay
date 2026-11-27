import 'package:flagsmith/flagsmith.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:resilientpay/core/network/api_client.dart';
import 'package:resilientpay/core/services/flagsmith_service.dart';
import 'package:resilientpay/core/services/user_session.dart';
import 'package:resilientpay/core/storage/local_storage.dart';
import 'package:resilientpay/features/sandbox/presentation/screens/dashboard_screen.dart';
import 'package:resilientpay/features/transaction/domain/models/payment_transaction.dart';
import 'package:resilientpay/features/transaction/domain/models/transaction_state.dart';
import 'package:resilientpay/features/transaction/domain/state_machine/transaction_state_machine.dart';
import 'package:resilientpay/features/transaction/presentation/bloc/recovery_bloc.dart';

class _RecordingFlagsmithService extends FlagsmithService {
  final List<String> conversionUsers = [];
  final List<String> unsafeRetryUsers = [];
  final String previewVariant;
  bool flushResult;
  String? simulatedError;

  _RecordingFlagsmithService({
    this.flushResult = true,
    this.simulatedError,
    this.previewVariant = 'control',
  }) : super(enableEvents: false);

  @override
  Future<ResilienceExperimentEvaluation> previewAssignedVariant(
    Identity user, {
    bool reload = false,
  }) async {
    final isResilient = previewVariant == 'resilient';
    return ResilienceExperimentEvaluation(
      variant: previewVariant,
      isResilient: isResilient,
      isEnrolled: false,
    );
  }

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

  test('Failed Flagsmith flush does not discard conversion and distinguishes SDK flush from Cloud ingestion', () async {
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

    final failedFlushState = states.whereType<RecoverySuccessState>().first;
    expect(failedFlushState.message, contains('SDK flush failed'));
    expect(failedFlushState.message, contains('pending retry'));
    expect(failedFlushState.transaction.conversionEmitted, isFalse);
    expect(storage.hasConversionEmitted('intent_srv_1'), isFalse);

    // Subsequent reconcile after Flagsmith recovers succeeds and distinguishes SDK flush
    flagsmith.flushResult = true;
    bloc.add(ReconcileTransactionEvent(failedFlushState.transaction));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final flushedState = states.whereType<RecoverySuccessState>().last;
    expect(flushedState.message, contains('SDK flush succeeded'));
    expect(flushedState.message, contains('Cloud warehouse ingestion is asynchronous'));
    expect(flushedState.transaction.conversionEmitted, isTrue);
    expect(storage.hasConversionEmitted('intent_srv_1'), isTrue);

    await sub.cancel();
    await bloc.close();
  });

  testWidgets('Resuming unfinished control tx after switching to resilient identity routes to conventional recovery', (tester) async {
    final now = DateTime.now();
    final unfinishedControlTx = PaymentTransaction(
      id: 'tx_ctrl_1',
      paymentIntentId: 'intent_ctrl_1',
      referenceId: 'ref_ctrl_1',
      idempotencyKey: 'idem_ctrl_1',
      amount: 42.0,
      state: BackendTransactionState.processing,
      clientCondition: ClientObservedCondition.networkTimeout,
      createdAt: now,
      updatedAt: now,
      requiresRecovery: true,
      isEnrolledInExperiment: true,
      exposureRecordedAt: now,
      experimentVariant: 'control',
      experimentUserId: 'user_ctrl_orig',
    );
    await storage.saveUnfinishedTransaction(unfinishedControlTx);

    // Current session switched to a resilient identity
    await userSession.setUserId('user_resilient_new');
    final flagsmith = _RecordingFlagsmithService(previewVariant: 'resilient');
    String? navigatedRoute;

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => DashboardScreen(
            apiClient: _StubApiClient(),
            flagsmithService: flagsmith,
            localStorage: storage,
            userSession: userSession,
          ),
        ),
        GoRoute(
          path: '/recovery/conventional',
          builder: (_, state) {
            navigatedRoute = '/recovery/conventional';
            final tx = state.extra as PaymentTransaction;
            return Scaffold(body: Text('CONVENTIONAL:${tx.experimentVariant}'));
          },
        ),
        GoRoute(
          path: '/recovery/resilient',
          builder: (_, state) {
            navigatedRoute = '/recovery/resilient';
            final tx = state.extra as PaymentTransaction;
            return Scaffold(body: Text('RESILIENT:${tx.experimentVariant}'));
          },
        ),
      ],
    );

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Recover'));
    await tester.pumpAndSettle();

    expect(navigatedRoute, equals('/recovery/conventional'));
    expect(find.text('CONVENTIONAL:control'), findsOneWidget);
  });

  testWidgets('Resuming unfinished resilient tx after switching to control identity routes to resilient recovery', (tester) async {
    final now = DateTime.now();
    // Simulate bare tx on disk with variant persisted in experiment context
    final unfinishedBareTx = PaymentTransaction(
      id: 'tx_res_1',
      paymentIntentId: 'intent_res_1',
      referenceId: 'ref_res_1',
      idempotencyKey: 'idem_res_1',
      amount: 88.0,
      state: BackendTransactionState.processing,
      clientCondition: ClientObservedCondition.networkTimeout,
      createdAt: now,
      updatedAt: now,
      requiresRecovery: true,
    );
    await storage.saveUnfinishedTransaction(unfinishedBareTx);
    await storage.saveExperimentContext('intent_res_1', {
      'variant': 'resilient',
      'is_enrolled': true,
      'exposure_recorded_at': now.toIso8601String(),
      'user_id': 'user_res_orig',
    });

    // Current session switched to a control identity
    await userSession.setUserId('user_control_new');
    final flagsmith = _RecordingFlagsmithService(previewVariant: 'control');
    String? navigatedRoute;

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => DashboardScreen(
            apiClient: _StubApiClient(),
            flagsmithService: flagsmith,
            localStorage: storage,
            userSession: userSession,
          ),
        ),
        GoRoute(
          path: '/recovery/conventional',
          builder: (_, state) {
            navigatedRoute = '/recovery/conventional';
            final tx = state.extra as PaymentTransaction;
            return Scaffold(body: Text('CONVENTIONAL:${tx.experimentVariant}'));
          },
        ),
        GoRoute(
          path: '/recovery/resilient',
          builder: (_, state) {
            navigatedRoute = '/recovery/resilient';
            final tx = state.extra as PaymentTransaction;
            return Scaffold(body: Text('RESILIENT:${tx.experimentVariant}'));
          },
        ),
      ],
    );

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Recover'));
    await tester.pumpAndSettle();

    expect(navigatedRoute, equals('/recovery/resilient'));
    expect(find.text('RESILIENT:resilient'), findsOneWidget);
  });
}
