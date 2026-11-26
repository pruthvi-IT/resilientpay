import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:resilientpay/core/di/injection.dart';
import 'package:resilientpay/core/network/api_client.dart';
import 'package:resilientpay/core/services/flagsmith_service.dart';
import 'package:resilientpay/core/services/user_session.dart';
import 'package:resilientpay/core/storage/local_storage.dart';
import 'package:resilientpay/features/transaction/domain/state_machine/transaction_state_machine.dart';
import 'package:resilientpay/main.dart';
import 'package:flagsmith/flagsmith.dart';

class MockFlagsmithService extends FlagsmithService {
  MockFlagsmithService() : super(enableEvents: false);

  @override
  Future<void> initialize({Identity? user}) async {}

  @override
  Future<ResilienceExperimentEvaluation> previewAssignedVariant(
    Identity user, {
    bool reload = false,
  }) async {
    return ResilienceExperimentEvaluation.control();
  }

  @override
  Future<ResilienceExperimentEvaluation> evaluateRecoveryExposure(
    Identity user, {
    bool reload = false,
  }) async {
    return ResilienceExperimentEvaluation.control(isEnrolled: true);
  }

  @override
  Future<bool> flush() async => true;

  @override
  Future<void> dispose() async {}
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await sl.reset();

    final prefs = await SharedPreferences.getInstance();
    final storage = LocalStorage(prefs);
    sl.registerSingleton<LocalStorage>(storage);
    sl.registerLazySingleton<UserSession>(() => UserSession(storage));
    sl.registerLazySingleton<ApiClient>(() => ApiClient());
    sl.registerLazySingleton<FlagsmithService>(() => MockFlagsmithService());
    sl.registerLazySingleton<TransactionStateMachine>(
        () => const TransactionStateMachine());
  });

  tearDown(() async {
    if (sl.isRegistered<FlagsmithService>()) {
      await sl<FlagsmithService>().dispose();
    }
  });

  testWidgets('ResilientPay 3-tab shell smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const ResilientPayApp());
    await tester.pumpAndSettle();

    expect(find.text('ResilientPay'), findsOneWidget);
    expect(find.text('Sandbox Available Balance'), findsOneWidget);
    expect(find.text('Make a Payment'), findsOneWidget);
    expect(find.text('Pay'), findsOneWidget);
    expect(find.text('Activity'), findsOneWidget);
    expect(find.text('Experiment Lab'), findsOneWidget);
  });
}
