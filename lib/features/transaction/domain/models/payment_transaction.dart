import 'transaction_state.dart';

class PaymentTransaction {
  final String id;
  final String referenceId;
  final String idempotencyKey;
  final double amount;
  final String currency;
  final BackendTransactionState state;
  final ClientObservedCondition clientCondition;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? errorMessage;
  final String? scenarioId;
  final Map<String, dynamic> metadata;

  const PaymentTransaction({
    required this.id,
    required this.referenceId,
    required this.idempotencyKey,
    required this.amount,
    this.currency = 'USD',
    required this.state,
    this.clientCondition = ClientObservedCondition.clear,
    required this.createdAt,
    required this.updatedAt,
    this.errorMessage,
    this.scenarioId,
    this.metadata = const {},
  });

  PaymentTransaction copyWith({
    String? id,
    String? referenceId,
    String? idempotencyKey,
    double? amount,
    String? currency,
    BackendTransactionState? state,
    ClientObservedCondition? clientCondition,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? errorMessage,
    String? scenarioId,
    Map<String, dynamic>? metadata,
  }) {
    return PaymentTransaction(
      id: id ?? this.id,
      referenceId: referenceId ?? this.referenceId,
      idempotencyKey: idempotencyKey ?? this.idempotencyKey,
      amount: amount ?? this.amount,
      currency: currency ?? this.currency,
      state: state ?? this.state,
      clientCondition: clientCondition ?? this.clientCondition,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      errorMessage: errorMessage ?? this.errorMessage,
      scenarioId: scenarioId ?? this.scenarioId,
      metadata: metadata ?? this.metadata,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'reference_id': referenceId,
      'idempotency_key': idempotencyKey,
      'amount': amount,
      'currency': currency,
      'state': state.name,
      'client_condition': clientCondition.name,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'error_message': errorMessage,
      'scenario_id': scenarioId,
      'metadata': metadata,
    };
  }

  factory PaymentTransaction.fromJson(Map<String, dynamic> json) {
    return PaymentTransaction(
      id: json['id'] as String,
      referenceId: json['reference_id'] as String,
      idempotencyKey: json['idempotency_key'] as String,
      amount: (json['amount'] as num).toDouble(),
      currency: json['currency'] as String? ?? 'USD',
      state: BackendTransactionState.values.byName(json['state'] as String),
      clientCondition: json['client_condition'] != null
          ? ClientObservedCondition.values.byName(json['client_condition'] as String)
          : ClientObservedCondition.clear,
      createdAt: DateTime.parse(json['created_at'] as String),
      updatedAt: DateTime.parse(json['updated_at'] as String),
      errorMessage: json['error_message'] as String?,
      scenarioId: json['scenario_id'] as String?,
      metadata: (json['metadata'] as Map<String, dynamic>?) ?? const {},
    );
  }
}
