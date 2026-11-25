import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../../transaction/presentation/bloc/payment_bloc.dart';

class PaymentProcessingScreen extends StatelessWidget {
  const PaymentProcessingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<PaymentBloc, PaymentState>(
      listener: (context, state) {
        if (state is PaymentSuccessState) {
          context.go('/status/${state.transaction.id}');
        } else if (state is PaymentUncertainState) {
          if (state.isResilientVariant) {
            context.go('/recovery/resilient', extra: state.transaction);
          } else {
            context.go('/recovery/conventional', extra: state.transaction);
          }
        } else if (state is PaymentFailedState) {
          context.go('/status/${state.transaction.id}');
        }
      },
      builder: (context, state) {
        final amount = state is PaymentProcessing ? state.amount : 25.0;
        final idempotencyKey = state is PaymentProcessing ? state.idempotencyKey : '';

        return Scaffold(
          backgroundColor: const Color(0xFFF8FAFC),
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(
                    width: 64,
                    height: 64,
                    child: CircularProgressIndicator(
                      strokeWidth: 4,
                      color: Color(0xFFE11D48),
                    ),
                  ),
                  const SizedBox(height: 32),
                  const Text(
                    'Authorizing Transaction...',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Amount: \$${amount.toStringAsFixed(2)}',
                    style: const TextStyle(fontSize: 16, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 16),
                  if (idempotencyKey.isNotEmpty)
                    Text(
                      'Idempotency Key:\n$idempotencyKey',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 10, fontFamily: 'monospace', color: Colors.grey.shade600),
                    ),
                  const SizedBox(height: 24),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.amber.shade200),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.shield_outlined, size: 16, color: Colors.amber),
                        SizedBox(width: 6),
                        Text(
                          '2-Phase Commit Simulation in Progress',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.amber),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
