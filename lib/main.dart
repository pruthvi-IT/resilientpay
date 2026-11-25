import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'core/di/injection.dart';
import 'core/network/api_client.dart';
import 'core/routing/app_router.dart';
import 'core/services/flagsmith_service.dart';
import 'core/services/user_session.dart';
import 'core/storage/local_storage.dart';
import 'core/theme/app_theme.dart';
import 'features/transaction/domain/state_machine/transaction_state_machine.dart';
import 'features/transaction/presentation/bloc/payment_bloc.dart';
import 'features/transaction/presentation/bloc/recovery_bloc.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initDependencies();
  runApp(const ResilientPayApp());
}

class ResilientPayApp extends StatefulWidget {
  const ResilientPayApp({super.key});

  @override
  State<ResilientPayApp> createState() => _ResilientPayAppState();
}

class _ResilientPayAppState extends State<ResilientPayApp> {
  late final GoRouter _router;
  late final UserSession _userSession;

  @override
  void initState() {
    super.initState();
    _userSession = sl<UserSession>();
    _router = createRouter();
    sl<FlagsmithService>().initialize(user: _userSession.currentUser);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _userSession,
      builder: (context, _) {
        return MultiBlocProvider(
          providers: [
            BlocProvider<PaymentBloc>(
              create: (_) => PaymentBloc(
                apiClient: sl<ApiClient>(),
                flagsmithService: sl<FlagsmithService>(),
                localStorage: sl<LocalStorage>(),
                stateMachine: sl<TransactionStateMachine>(),
                userSession: _userSession,
              ),
            ),
            BlocProvider<RecoveryBloc>(
              create: (_) => RecoveryBloc(
                apiClient: sl<ApiClient>(),
                flagsmithService: sl<FlagsmithService>(),
                localStorage: sl<LocalStorage>(),
                stateMachine: sl<TransactionStateMachine>(),
                userSession: _userSession,
              ),
            ),
          ],
          child: MaterialApp.router(
            title: 'ResilientPay — Experiment-Driven Payment Resilience',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            themeMode: _userSession.themeMode,
            routerConfig: _router,
            builder: (context, child) {
              // Centered mobile-first fintech shell on wide web screens
              final isDark = Theme.of(context).brightness == Brightness.dark;
              return Container(
                color: isDark ? const Color(0xFF020617) : const Color(0xFFE2E8F0),
                alignment: Alignment.center,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: ClipRect(child: child ?? const SizedBox.shrink()),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
