import 'package:flutter/material.dart';
import '../../../transaction/domain/models/payment_transaction.dart';
import '../../../transaction/domain/models/transaction_state.dart';

/// Expandable "Aha!" inspector showing a visual Split-Brain diagram plus
/// what the phone sees vs. what happened on the bank backend, and Flagsmith telemetry.
class BehindTheScenesCard extends StatelessWidget {
  final PaymentTransaction transaction;
  final String variantLabel;
  final String? telemetryNote;

  const BehindTheScenesCard({
    super.key,
    required this.transaction,
    required this.variantLabel,
    this.telemetryNote,
  });

  String _explainBankReality() {
    final scenario = transaction.scenarioId ?? 'normal';
    if (transaction.state == BackendTransactionState.success) {
      return 'Bank captured \$${transaction.amount.toStringAsFixed(2)} (SUCCESS). No retry is needed.';
    }
    switch (scenario) {
      case 'response_loss':
        return 'Split-Brain: Bank likely captured the payment, but the confirmation response was lost in transit (504).';
      case 'request_loss':
        return 'Request dropped before reaching the bank (503). Safe to re-send using the same idempotency key.';
      case 'provider_pending':
        return 'Bank accepted the request and is still settling asynchronously (PENDING).';
      case 'provider_failed':
        return 'Bank explicitly declined the payment (FAILED). Safe to start a fresh payment.';
      default:
        return 'Network timed out while waiting for the bank. Actual bank state is unverified until reconciled.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        initiallyExpanded: true,
        shape: const Border(),
        leading: Icon(Icons.visibility_outlined, color: theme.colorScheme.primary),
        title: const Text(
          'Behind the Scenes: Client vs. Bank',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
        ),
        subtitle: const Text(
          'Visualizing why timeout ≠ payment failure',
          style: TextStyle(fontSize: 11),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          _buildSplitBrainDiagram(context, isDark),
          const SizedBox(height: 14),
          _buildRow(
            context,
            icon: Icons.smartphone_rounded,
            label: 'What Your Phone Sees',
            value:
                'Condition: ${transaction.clientCondition.name.toUpperCase()} (Network Error / Uncertain)',
            color: Colors.orange,
          ),
          const SizedBox(height: 10),
          _buildRow(
            context,
            icon: Icons.account_balance_rounded,
            label: 'Bank Server Reality',
            value: _explainBankReality(),
            color: Colors.blue,
          ),
          const SizedBox(height: 10),
          _buildRow(
            context,
            icon: Icons.science_rounded,
            label: 'Flagsmith Telemetry ($variantLabel)',
            value: telemetryNote ??
                (transaction.isEnrolledInExperiment
                    ? 'Enrolled exposure on payment_resilience_experience ($variantLabel).'
                    : 'Demo or unenrolled preview on $variantLabel (excluded from live experiment).'),
            color: isDark ? const Color(0xFF34D399) : const Color(0xFF059669),
          ),
        ],
      ),
    );
  }

  Widget _buildSplitBrainDiagram(BuildContext context, bool isDark) {
    final scenario = transaction.scenarioId ?? 'response_loss';
    final isRequestLoss = scenario == 'request_loss';
    final bankLabel = isRequestLoss
        ? 'Never Reached\n(No Charge)'
        : 'Paid \$${transaction.amount.toStringAsFixed(0)}\n(In Bank DB)';

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
        ),
      ),
      child: Row(
        children: [
          _diagramNode(
            icon: Icons.smartphone_rounded,
            color: Colors.orange,
            title: 'Phone',
            subtitle: '504 Timeout\n(UNKNOWN)',
          ),
          Expanded(
            child: Column(
              children: [
                Icon(
                  Icons.link_off_rounded,
                  size: 18,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(height: 2),
                Text(
                  isRequestLoss ? 'Request\nDropped' : 'Reply\nLost',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ],
            ),
          ),
          _diagramNode(
            icon: Icons.account_balance_rounded,
            color: isRequestLoss ? Colors.grey : const Color(0xFF10B981),
            title: 'Bank DB',
            subtitle: bankLabel,
          ),
        ],
      ),
    );
  }

  Widget _diagramNode({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
  }) {
    return Container(
      width: 105,
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(height: 4),
          Text(
            title,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 10, height: 1.2),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
    required Color color,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 16, color: color),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).textTheme.bodySmall?.color,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
