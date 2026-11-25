import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/storage/local_storage.dart';
import '../../domain/models/transaction_state.dart';

class TransactionHistoryScreen extends StatefulWidget {
  final LocalStorage localStorage;

  const TransactionHistoryScreen({super.key, required this.localStorage});

  @override
  State<TransactionHistoryScreen> createState() => _TransactionHistoryScreenState();
}

class _TransactionHistoryScreenState extends State<TransactionHistoryScreen> {
  String _filter = 'all';

  @override
  Widget build(BuildContext context) {
    final allTxs = widget.localStorage.getTransactionHistory();
    final filtered = allTxs.where((tx) {
      if (_filter == 'all') return true;
      return tx.state.name == _filter;
    }).toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Transaction History', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        backgroundColor: Colors.white,
        elevation: 0,
      ),
      body: Column(
        children: [
          // Filter Chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                _buildFilterChip('all', 'All (${allTxs.length})'),
                const SizedBox(width: 8),
                _buildFilterChip('success', 'Success'),
                const SizedBox(width: 8),
                _buildFilterChip('pending', 'Pending'),
                const SizedBox(width: 8),
                _buildFilterChip('failed', 'Failed'),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: filtered.isEmpty
                ? const Center(child: Text('No matching transactions found.', style: TextStyle(color: Colors.grey)))
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: filtered.length,
                    separatorBuilder: (context, index) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final tx = filtered[index];
                      return Card(
                        elevation: 0,
                        color: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: Colors.grey.shade200),
                        ),
                        child: ListTile(
                          leading: _buildIcon(tx.state),
                          title: Row(
                            children: [
                              Text(
                                '\$${tx.amount.toStringAsFixed(2)}',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                              ),
                              const Spacer(),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: tx.state == BackendTransactionState.success
                                      ? Colors.green.shade50
                                      : tx.state == BackendTransactionState.failed
                                          ? Colors.red.shade50
                                          : Colors.orange.shade50,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  tx.state.name.toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: tx.state == BackendTransactionState.success
                                        ? Colors.green.shade800
                                        : tx.state == BackendTransactionState.failed
                                            ? Colors.red.shade800
                                            : Colors.orange.shade800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          subtitle: Text(
                            '${tx.referenceId}\n${tx.createdAt.toLocal().toString().split('.').first}',
                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                          trailing: const Icon(Icons.chevron_right, size: 18),
                          onTap: () => context.push('/status/${tx.id}'),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String value, String label) {
    final isSelected = _filter == value;
    return ChoiceChip(
      label: Text(label, style: TextStyle(fontSize: 12, fontWeight: isSelected ? FontWeight.bold : FontWeight.normal)),
      selected: isSelected,
      onSelected: (_) => setState(() => _filter = value),
    );
  }

  Widget _buildIcon(BackendTransactionState state) {
    switch (state) {
      case BackendTransactionState.success:
        return const Icon(Icons.check_circle_rounded, color: Colors.green);
      case BackendTransactionState.failed:
        return const Icon(Icons.cancel_rounded, color: Colors.red);
      default:
        return const Icon(Icons.pending_actions_rounded, color: Colors.orange);
    }
  }
}
