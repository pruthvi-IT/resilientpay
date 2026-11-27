import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../../transaction/domain/models/payment_transaction.dart';
import '../../../transaction/presentation/bloc/recovery_bloc.dart';
import '../widgets/behind_the_scenes_card.dart';

class ResilientRecoveryScreen extends StatelessWidget {
  final PaymentTransaction transaction;

  const ResilientRecoveryScreen({super.key, required this.transaction});

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<RecoveryBloc, RecoveryState>(
      listener: (context, state) {
        if (state is RecoverySuccessState) {
          context.go('/status/${state.transaction.id}');
        }
      },
      builder: (context, state) {
        return Scaffold(
          backgroundColor: const Color(0xFFF8FAFC),
          appBar: AppBar(
            title: const Text('Transaction In Progress', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            backgroundColor: Colors.white,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => context.go('/'),
            ),
          ),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Resilient Shield Icon
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0xFFBFDBFE), width: 2),
                  ),
                  child: const Icon(Icons.verified_user_rounded, size: 54, color: Color(0xFF2563EB)),
                ),
                const SizedBox(height: 20),
                const Text(
                  'Persistent Recovery Active',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Your payment was submitted. Due to network jitter, confirmation was delayed, but your transaction state is safely tracked locally.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF64748B), fontSize: 14),
                ),
                const SizedBox(height: 20),

                // Flagsmith Experiment Treatment Badge
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDF4),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF86EFAC)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.science_rounded, size: 20, color: Color(0xFF16A34A)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: const [
                            Text(
                              'FLAGSMITH EXPERIMENT: RESILIENT TREATMENT',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF166534)),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Persistent Recovery Active: Unfinished state persisted locally. Blind retries disabled. Auto-reconciliation protects against double charges.',
                              style: TextStyle(fontSize: 11, color: Color(0xFF14532D)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // Persistent Reference Card
                Card(
                  elevation: 0,
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: Colors.grey.shade200),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.lock_clock_outlined, size: 18, color: Color(0xFF2563EB)),
                            SizedBox(width: 6),
                            Text('Locally Persisted Workflow State', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF1E3A8A))),
                          ],
                        ),
                        const Divider(height: 18),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Transaction Ref:', style: TextStyle(color: Colors.grey, fontSize: 12)),
                            Text(transaction.referenceId, style: const TextStyle(fontWeight: FontWeight.bold, fontFamily: 'monospace', fontSize: 13)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Amount:', style: TextStyle(color: Colors.grey, fontSize: 12)),
                            Text('\$${transaction.amount.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Condition:', style: TextStyle(color: Colors.grey, fontSize: 12)),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(color: Colors.blue.shade50, borderRadius: BorderRadius.circular(4)),
                              child: Text(
                                transaction.clientCondition.name.toUpperCase(),
                                style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.blue.shade800),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 16),

                // Zero-Duplicate Guarantee Card
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.blueGrey.shade200),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.security_rounded, color: Colors.blueGrey, size: 22),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Zero-Duplicate Guarantee: We reconcile backend state before any retry, protecting you from double deductions.',
                          style: TextStyle(fontSize: 11, color: Color(0xFF334155), height: 1.3),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 28),

                // Guided Reconciliation Button
                ElevatedButton.icon(
                  key: const Key('guided_reconcile_button'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: state is RecoveryLoading
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.sync_rounded),
                  label: const Text('Reconcile & Settle Transaction', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  onPressed: state is RecoveryLoading
                      ? null
                      : () => context.read<RecoveryBloc>().add(ReconcileTransactionEvent(transaction)),
                ),

                const SizedBox(height: 12),

                TextButton(
                  onPressed: () => context.go('/'),
                  child: const Text('Return to Pay Home', style: TextStyle(color: Colors.grey, fontSize: 13)),
                ),

                const SizedBox(height: 16),

                // Behind the Scenes Inspector
                BehindTheScenesCard(
                  transaction: transaction,
                  variantLabel: 'RESILIENT',
                  telemetryNote: transaction.isEnrolledInExperiment
                      ? 'Enrolled exposure on resilient variant. Reconciling to SUCCESS queues payment_recovery_completed and verifies delivery.'
                      : 'Demo/unenrolled preview on resilient variant (no live Flagsmith exposure or conversion recorded).',
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
