import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/services/flagsmith_service.dart';
import '../../../../core/services/user_session.dart';
import '../../../../core/storage/local_storage.dart';
import '../../../transaction/domain/models/payment_transaction.dart';

/// Customer-facing Pay Home Screen (Tab 1).
/// Keeps developer/chaos controls out of the way in Experiment Lab, showing only
/// a subtle status pill that links to the Lab.
class DashboardScreen extends StatefulWidget {
  final ApiClient apiClient;
  final FlagsmithService flagsmithService;
  final LocalStorage localStorage;
  final UserSession userSession;

  const DashboardScreen({
    super.key,
    required this.apiClient,
    required this.flagsmithService,
    required this.localStorage,
    required this.userSession,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  List<PaymentTransaction> _history = [];
  PaymentTransaction? _unfinishedTx;
  ResilienceExperimentEvaluation _experiment =
      ResilienceExperimentEvaluation.control();
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    widget.userSession.addListener(_onSessionChanged);
    _loadData();
  }

  @override
  void dispose() {
    widget.userSession.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    _loadData();
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final history = widget.localStorage.getTransactionHistory();
    final rawUnfinished = widget.localStorage.getUnfinishedTransaction();
    final unfinished = rawUnfinished != null
        ? widget.localStorage.restoreExperimentContext(rawUnfinished)
        : null;
    final experiment = await widget.flagsmithService
        .previewAssignedVariant(widget.userSession.currentUser);

    if (mounted) {
      setState(() {
        _history = history;
        _unfinishedTx = unfinished;
        _experiment = experiment;
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isResilient = _experiment.isResilient;

    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'ResilientPay',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            Text(
              'Payment Sandbox',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: ActionChip(
              avatar: Icon(
                Icons.science_rounded,
                size: 16,
                color: isResilient
                    ? const Color(0xFF16A34A)
                    : const Color(0xFFEA580C),
              ),
              label: Text(
                '${_experiment.variant.toUpperCase()} • ${widget.apiClient.activeScenario}',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
              ),
              tooltip: 'Open Experiment Lab',
              onPressed: () => context.go('/lab'),
            ),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadData,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // Unfinished Transaction Alert (only prominent for recovery)
                  if (_unfinishedTx != null) ...[
                    _buildUnfinishedTxBanner(_unfinishedTx!),
                    const SizedBox(height: 16),
                  ],

                  // Clean Customer Wallet Card
                  _buildBalanceCard(context),

                  const SizedBox(height: 16),

                  // Quick Concept Hint Card
                  Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor:
                            theme.colorScheme.primary.withValues(alpha: 0.1),
                        child: Icon(
                          Icons.lightbulb_outline_rounded,
                          color: theme.colorScheme.primary,
                          size: 20,
                        ),
                      ),
                      title: const Text(
                        'New here? Open Experiment Lab',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                      subtitle: const Text(
                        'Switch between Control & Resilient, inject network faults, and see live Flagsmith metrics.',
                        style: TextStyle(fontSize: 11),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.go('/lab'),
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Recent Activity Preview
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Recent Activity',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      TextButton(
                        onPressed: () => context.go('/activity'),
                        child: const Text('See All'),
                      ),
                    ],
                  ),

                  if (_history.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          children: [
                            Icon(Icons.payments_outlined,
                                size: 36, color: Colors.grey.shade400),
                            const SizedBox(height: 8),
                            const Text(
                              'No payments yet',
                              style: TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Tap "Make a Payment" above to test normal checkout or a simulated network failure.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  fontSize: 12, color: Colors.grey.shade600),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    ..._history.take(4).map((tx) => Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            leading: _buildStatusIcon(tx.state.name),
                            title: Text(
                              '\$${tx.amount.toStringAsFixed(2)}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            subtitle: Text(
                              '${tx.referenceId} • ${tx.state.name.toUpperCase()}',
                              style: const TextStyle(fontSize: 11),
                            ),
                            trailing: const Icon(Icons.chevron_right, size: 18),
                            onTap: () => context.push('/status/${tx.id}'),
                          ),
                        )),
                ],
              ),
            ),
    );
  }

  Widget _buildBalanceCard(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1F000000),
            offset: Offset(0, 6),
            blurRadius: 14,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Sandbox Available Balance',
            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
          ),
          const SizedBox(height: 6),
          const Text(
            '\$1,000.00',
            style: TextStyle(
              color: Colors.white,
              fontSize: 30,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              key: const Key('make_payment_button'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFE11D48),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.arrow_upward_rounded, size: 18),
              label: const Text(
                'Make a Payment',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              onPressed: () async {
                await context.push('/initiate');
                _loadData();
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUnfinishedTxBanner(PaymentTransaction tx) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFCA5A5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded,
              color: Color(0xFFDC2626), size: 24),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Unfinished Payment Detected',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: Color(0xFF991B1B),
                  ),
                ),
                Text(
                  '${tx.referenceId} (\$${tx.amount.toStringAsFixed(2)}) needs reconciliation.',
                  style:
                      const TextStyle(fontSize: 11, color: Color(0xFF7F1D1D)),
                ),
              ],
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              textStyle:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
            onPressed: () {
              final hydratedTx =
                  widget.localStorage.restoreExperimentContext(tx);
              final effectiveVariant =
                  hydratedTx.experimentVariant ?? _experiment.variant;
              if (effectiveVariant == 'resilient') {
                context.push('/recovery/resilient', extra: hydratedTx);
              } else {
                context.push('/recovery/conventional', extra: hydratedTx);
              }
            },
            child: const Text('Recover'),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusIcon(String stateName) {
    switch (stateName) {
      case 'success':
        return const CircleAvatar(
          backgroundColor: Color(0xFFD1FAE5),
          child: Icon(Icons.check, color: Color(0xFF059669), size: 18),
        );
      case 'failed':
        return const CircleAvatar(
          backgroundColor: Color(0xFFFEE2E2),
          child: Icon(Icons.close, color: Color(0xFFDC2626), size: 18),
        );
      default:
        return const CircleAvatar(
          backgroundColor: Color(0xFFFEF3C7),
          child: Icon(Icons.access_time_filled,
              color: Color(0xFFD97706), size: 18),
        );
    }
  }
}
