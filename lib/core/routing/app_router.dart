import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../di/injection.dart';
import '../network/api_client.dart';
import '../services/flagsmith_service.dart';
import '../services/user_session.dart';
import '../storage/local_storage.dart';
import '../../features/sandbox/presentation/screens/dashboard_screen.dart';
import '../../features/sandbox/presentation/screens/payment_initiation_screen.dart';
import '../../features/sandbox/presentation/screens/payment_processing_screen.dart';
import '../../features/recovery/presentation/screens/conventional_recovery_screen.dart';
import '../../features/recovery/presentation/screens/resilient_recovery_screen.dart';
import '../../features/transaction/presentation/screens/transaction_status_screen.dart';
import '../../features/transaction/presentation/screens/transaction_history_screen.dart';
import '../../features/experiment/presentation/screens/experiment_results_screen.dart';
import '../../features/transaction/domain/models/payment_transaction.dart';

GoRouter createRouter() {
  return GoRouter(
    initialLocation: '/',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return _FintechShell(navigationShell: navigationShell);
        },
        branches: [
          // Tab 1: Pay (Customer Wallet & Checkout)
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                builder: (context, state) => DashboardScreen(
                  apiClient: sl<ApiClient>(),
                  flagsmithService: sl<FlagsmithService>(),
                  localStorage: sl<LocalStorage>(),
                  userSession: sl<UserSession>(),
                ),
              ),
            ],
          ),
          // Tab 2: Activity (Transaction Ledger)
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/activity',
                builder: (context, state) => TransactionHistoryScreen(
                  localStorage: sl<LocalStorage>(),
                ),
              ),
            ],
          ),
          // Tab 3: Experiment Lab (Flagsmith + Fault Chaos + Analytics)
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/lab',
                builder: (context, state) => ExperimentResultsScreen(
                  apiClient: sl<ApiClient>(),
                  flagsmithService: sl<FlagsmithService>(),
                  userSession: sl<UserSession>(),
                ),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/initiate',
        builder: (context, state) => const PaymentInitiationScreen(),
      ),
      GoRoute(
        path: '/processing',
        builder: (context, state) => const PaymentProcessingScreen(),
      ),
      GoRoute(
        path: '/recovery/conventional',
        builder: (context, state) {
          final tx = state.extra as PaymentTransaction;
          return ConventionalRecoveryScreen(transaction: tx);
        },
      ),
      GoRoute(
        path: '/recovery/resilient',
        builder: (context, state) {
          final tx = state.extra as PaymentTransaction;
          return ResilientRecoveryScreen(transaction: tx);
        },
      ),
      GoRoute(
        path: '/status/:id',
        builder: (context, state) {
          final id = state.pathParameters['id'] ?? '';
          return TransactionStatusScreen(
            transactionId: id,
            apiClient: sl<ApiClient>(),
          );
        },
      ),
      // Legacy aliases for direct deep-links
      GoRoute(
        path: '/history',
        redirect: (_, _) => '/activity',
      ),
      GoRoute(
        path: '/experiment',
        redirect: (_, _) => '/lab',
      ),
    ],
  );
}

class _FintechShell extends StatelessWidget {
  final StatefulNavigationShell navigationShell;

  const _FintechShell({required this.navigationShell});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: navigationShell.currentIndex,
        onDestinationSelected: (index) {
          navigationShell.goBranch(
            index,
            initialLocation: index == navigationShell.currentIndex,
          );
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: Icon(Icons.account_balance_wallet_rounded),
            label: 'Pay',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long_rounded),
            label: 'Activity',
          ),
          NavigationDestination(
            icon: Icon(Icons.science_outlined),
            selectedIcon: Icon(Icons.science_rounded),
            label: 'Experiment Lab',
          ),
        ],
      ),
    );
  }
}
