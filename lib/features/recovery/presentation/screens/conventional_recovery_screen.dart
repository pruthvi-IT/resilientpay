import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../../transaction/domain/models/payment_transaction.dart';
import '../../../transaction/presentation/bloc/recovery_bloc.dart';
import '../widgets/behind_the_scenes_card.dart';

class ConventionalRecoveryScreen extends StatelessWidget {
  final PaymentTransaction transaction;

  const ConventionalRecoveryScreen({super.key, required this.transaction});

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
            title: const Text('Payment Error', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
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
                // Generic error icon
                const Center(
                  child: Icon(Icons.error_outline_rounded, size: 72, color: Colors.orange),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Connection Problem',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                ),
                const SizedBox(height: 8),
                const Text(
                  'We were unable to confirm your payment with the network. Please check your transaction status or try again.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF64748B), fontSize: 14),
                ),
                const SizedBox(height: 24),

                // Experiment Badge
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF7ED),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFDBA74)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.science_rounded, size: 20, color: Color(0xFFEA580C)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: const [
                            Text(
                              'FLAGSMITH EXPERIMENT: CONTROL VARIANT',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF9A3412)),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Conventional Interface: Generic error shown. No local state persisted. Retrying risks duplicate charges.',
                              style: TextStyle(fontSize: 11, color: Color(0xFF7C2D12)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 20),

                // Unsafe Retry Warning Alert (if user triggered guardrail)
                if (state is RecoveryUnsafeRetryBlockedState)
                  Container(
                    margin: const EdgeInsets.only(bottom: 20),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFCA5A5), width: 1.5),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.gpp_bad_rounded, color: Color(0xFFDC2626), size: 20),
                            SizedBox(width: 8),
                            Text(
                              'Unsafe Retry Blocked (Guardrail Active)',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF991B1B)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          state.warningMessage,
                          style: const TextStyle(fontSize: 12, color: Color(0xFF7F1D1D)),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Guardrail status: see details above (demo mode excludes live telemetry; enrolled sessions report queued/confirmed/failed delivery).',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFDC2626)),
                        ),
                      ],
                    ),
                  ),

                // Reference Details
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
                        Text('Reference: ${transaction.referenceId}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        const SizedBox(height: 4),
                        Text('Amount: \$${transaction.amount.toStringAsFixed(2)}', style: const TextStyle(fontSize: 13)),
                        const SizedBox(height: 4),
                        Text('Client Condition: ${transaction.clientCondition.name.toUpperCase()}', style: const TextStyle(fontSize: 12, color: Colors.orange)),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 32),

                // Manual Reconciliation Button
                ElevatedButton.icon(
                  key: const Key('manual_verify_button'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: state is RecoveryLoading
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.refresh_rounded),
                  label: const Text('Check Transaction Status', style: TextStyle(fontWeight: FontWeight.bold)),
                  onPressed: state is RecoveryLoading
                      ? null
                      : () => context.read<RecoveryBloc>().add(ReconcileTransactionEvent(transaction)),
                ),

                const SizedBox(height: 12),

                // Blind Retry Button (Triggers guardrail if payment already succeeded!)
                OutlinedButton.icon(
                  key: const Key('blind_retry_button'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFDC2626),
                    side: const BorderSide(color: Color(0xFFFCA5A5)),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.replay_rounded),
                  label: const Text('Retry Payment Directly', style: TextStyle(fontWeight: FontWeight.bold)),
                  onPressed: state is RecoveryLoading
                      ? null
                      : () => context.read<RecoveryBloc>().add(AttemptRetryEvent(transaction)),
                ),

                const SizedBox(height: 24),

                // Behind the Scenes Inspector
                BehindTheScenesCard(
                  transaction: transaction,
                  variantLabel: 'CONTROL',
                  telemetryNote: state is RecoveryUnsafeRetryBlockedState
                      ? 'Guardrail triggered: unsafe_retry_attempted (${transaction.isEnrolledInExperiment ? 'enrolled session' : 'demo/unenrolled — excluded from live experiment'}).'
                      : transaction.isEnrolledInExperiment
                          ? 'Enrolled exposure on control variant. Tapping "Retry Payment Directly" tests the double-charge guardrail.'
                          : 'Demo/unenrolled preview on control variant (no live Flagsmith exposure recorded).',
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
