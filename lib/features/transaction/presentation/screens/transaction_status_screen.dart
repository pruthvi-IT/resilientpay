import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/network/api_client.dart';
import '../../domain/models/payment_transaction.dart';
import '../../domain/models/transaction_state.dart';

class TransactionStatusScreen extends StatefulWidget {
  final String transactionId;
  final ApiClient apiClient;

  const TransactionStatusScreen({
    super.key,
    required this.transactionId,
    required this.apiClient,
  });

  @override
  State<TransactionStatusScreen> createState() => _TransactionStatusScreenState();
}

class _TransactionStatusScreenState extends State<TransactionStatusScreen> {
  PaymentTransaction? _tx;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final tx = await widget.apiClient.getPayment(widget.transactionId);
      if (mounted) {
        setState(() {
          _tx = tx;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Transaction Status', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go('/'),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text('Error loading status: $_error'))
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(child: _buildHeaderIcon(_tx!.state)),
                      const SizedBox(height: 16),
                      Text(
                        _tx!.state.name.toUpperCase(),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: _tx!.state == BackendTransactionState.success
                              ? Colors.green.shade800
                              : _tx!.state == BackendTransactionState.failed
                                  ? Colors.red.shade800
                                  : Colors.orange.shade800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '\$${_tx!.amount.toStringAsFixed(2)} ${_tx!.currency}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                      ),
                      const SizedBox(height: 24),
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
                            children: [
                              _buildRow('Transaction ID', _tx!.id),
                              const Divider(height: 16),
                              _buildRow('Reference ID', _tx!.referenceId),
                              const Divider(height: 16),
                              _buildRow('Idempotency Key', _tx!.idempotencyKey),
                              const Divider(height: 16),
                              _buildRow('Scenario', _tx!.scenarioId ?? 'normal'),
                              const Divider(height: 16),
                              _buildRow('Timestamp', _tx!.createdAt.toLocal().toString().split('.').first),
                              if (_tx!.errorMessage != null) ...[
                                const Divider(height: 16),
                                _buildRow('Error Detail', _tx!.errorMessage!, isError: true),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 32),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0F172A),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () => context.go('/'),
                        child: const Text('Back to Dashboard', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ),
    );
  }

  Widget _buildRow(String label, String value, {bool isError = false}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(color: Colors.grey, fontSize: 12)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 12,
              fontFamily: 'monospace',
              color: isError ? Colors.red : const Color(0xFF0F172A),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeaderIcon(BackendTransactionState state) {
    if (state == BackendTransactionState.success) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: Colors.green.shade50, shape: BoxShape.circle),
        child: const Icon(Icons.check_circle_rounded, size: 64, color: Colors.green),
      );
    } else if (state == BackendTransactionState.failed) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: Colors.red.shade50, shape: BoxShape.circle),
        child: const Icon(Icons.cancel_rounded, size: 64, color: Colors.red),
      );
    } else {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: Colors.orange.shade50, shape: BoxShape.circle),
        child: const Icon(Icons.pending_actions_rounded, size: 64, color: Colors.orange),
      );
    }
  }
}
