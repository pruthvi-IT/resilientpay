import 'package:get_it/get_it.dart';
import '../network/api_client.dart';
import '../services/flagsmith_service.dart';
import '../services/user_session.dart';
import '../storage/local_storage.dart';
import '../../features/transaction/domain/state_machine/transaction_state_machine.dart';

final sl = GetIt.instance;

Future<void> initDependencies() async {
  // Storage
  final localStorage = await LocalStorage.init();
  sl.registerSingleton<LocalStorage>(localStorage);

  // User Session
  sl.registerLazySingleton<UserSession>(() => UserSession(sl<LocalStorage>()));

  // Network
  sl.registerLazySingleton<ApiClient>(() => ApiClient());

  // Flagsmith Service
  sl.registerLazySingleton<FlagsmithService>(() => FlagsmithService());

  // State Machine
  sl.registerLazySingleton<TransactionStateMachine>(() => const TransactionStateMachine());
}
