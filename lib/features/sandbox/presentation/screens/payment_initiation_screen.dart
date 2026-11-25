import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../../transaction/presentation/bloc/payment_bloc.dart';

class PaymentInitiationScreen extends StatefulWidget {
  const PaymentInitiationScreen({super.key});

  @override
  State<PaymentInitiationScreen> createState() => _PaymentInitiationScreenState();
}

class _PaymentInitiationScreenState extends State<PaymentInitiationScreen> {
  double _selectedAmount = 25.0;
  final TextEditingController _customAmountController = TextEditingController();
  bool _isCustom = false;
  String? _scenarioOverride;

  final List<double> _presetAmounts = [10.0, 25.0, 50.0, 100.0];

  @override
  void dispose() {
    _customAmountController.dispose();
    super.dispose();
  }

  void _submitPayment() {
    final amount = _isCustom
        ? (double.tryParse(_customAmountController.text) ?? 25.0)
        : _selectedAmount;

    context.read<PaymentBloc>().add(
          InitiatePaymentEvent(
            amount: amount,
            scenarioOverride: _scenarioOverride,
          ),
        );

    context.push('/processing');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Initiate Payment', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
        backgroundColor: Colors.white,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Select Sandbox Amount',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
            ),
            const SizedBox(height: 12),
            Row(
              children: _presetAmounts.map((amt) {
                final isSelected = !_isCustom && _selectedAmount == amt;
                return Expanded(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: isSelected ? const Color(0xFFE11D48) : Colors.white,
                        foregroundColor: isSelected ? Colors.white : const Color(0xFF0F172A),
                        side: BorderSide(
                          color: isSelected ? const Color(0xFFE11D48) : Colors.grey.shade300,
                          width: 1.5,
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: () {
                        setState(() {
                          _isCustom = false;
                          _selectedAmount = amt;
                        });
                      },
                      child: Text('\$${amt.toInt()}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _customAmountController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                prefixText: '\$ ',
                labelText: 'Or enter custom amount',
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onChanged: (val) {
                if (val.isNotEmpty) {
                  setState(() => _isCustom = true);
                }
              },
            ),
            const SizedBox(height: 24),
            const Text(
              'Simulate Network Fault (Optional)',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
            ),
            const SizedBox(height: 4),
            const Text(
              'Select a scenario to test how the app reacts to real payment failures:',
              style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: _scenarioOverride,
                  hint: const Text('Normal Network (Instant Success)'),
                  items: const [
                    DropdownMenuItem(
                      value: null,
                      child: Text('Normal Network (Instant 201 Success)'),
                    ),
                    DropdownMenuItem(
                      value: 'response_loss',
                      child: Text('💥 Response Loss (Split-Brain 504 Timeout)'),
                    ),
                    DropdownMenuItem(
                      value: 'request_loss',
                      child: Text('🚫 Request Loss (503 Service Unavailable)'),
                    ),
                    DropdownMenuItem(
                      value: 'delayed',
                      child: Text('⏳ High Latency Delay (1.5s Network Delay)'),
                    ),
                    DropdownMenuItem(
                      value: 'provider_pending',
                      child: Text('⏳ Async Provider PENDING (Settlement Delay)'),
                    ),
                    DropdownMenuItem(
                      value: 'provider_failed',
                      child: Text('❌ Confirmed Card Declined (Terminal FAILED)'),
                    ),
                  ],
                  onChanged: (val) => setState(() => _scenarioOverride = val),
                ),
              ),
            ),
            const SizedBox(height: 32),
            ElevatedButton(
              key: const Key('authorize_payment_button'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFE11D48),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _submitPayment,
              child: const Text('Authorize Payment', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }
}
