import 'transaction_state.dart';

class PaymentTransaction {
  final String id;
  final String? paymentIntentId;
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
  final bool requiresRecovery;
  final bool isEnrolledInExperiment;
  final DateTime? exposureRecordedAt;
  final String? experimentVariant;
  final String? experimentUserId;
  final bool conversionEmitted;
  final Map<String, dynamic> metadata;

  const PaymentTransaction({
    required this.id,
    this.paymentIntentId,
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
    this.requiresRecovery = false,
    this.isEnrolledInExperiment = false,
    this.exposureRecordedAt,
    this.experimentVariant,
    this.experimentUserId,
    this.conversionEmitted = false,
    this.metadata = const {},
  });

  PaymentTransaction copyWith({
    String? id,
    String? paymentIntentId,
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
    bool? requiresRecovery,
    bool? isEnrolledInExperiment,
    DateTime? exposureRecordedAt,
    String? experimentVariant,
    String? experimentUserId,
    bool? conversionEmitted,
    Map<String, dynamic>? metadata,
  }) {
    return PaymentTransaction(
      id: id ?? this.id,
      paymentIntentId: paymentIntentId ?? this.paymentIntentId,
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
      requiresRecovery: requiresRecovery ?? this.requiresRecovery,
      isEnrolledInExperiment:
          isEnrolledInExperiment ?? this.isEnrolledInExperiment,
      exposureRecordedAt: exposureRecordedAt ?? this.exposureRecordedAt,
      experimentVariant: experimentVariant ?? this.experimentVariant,
      experimentUserId: experimentUserId ?? this.experimentUserId,
      conversionEmitted: conversionEmitted ?? this.conversionEmitted,
      metadata: metadata ?? this.metadata,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'payment_intent_id': paymentIntentId,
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
      'requires_recovery': requiresRecovery,
      'is_enrolled_in_experiment': isEnrolledInExperiment,
      'exposure_recorded_at': exposureRecordedAt?.toIso8601String(),
      'experiment_variant': experimentVariant,
      'experiment_user_id': experimentUserId,
      'conversion_emitted': conversionEmitted,
      'metadata': metadata,
    };
  }

  factory PaymentTransaction.fromJson(Map<String, dynamic> json) {
    final rawStatus = (json['state'] ?? json['status']) as String;
    return PaymentTransaction(
      id: json['id'] as String,
      paymentIntentId: json['payment_intent_id'] as String?,
      referenceId: json['reference_id'] as String,
      idempotencyKey: json['idempotency_key'] as String,
      amount: (json['amount'] as num).toDouble(),
      currency: json['currency'] as String? ?? 'USD',
      state: BackendTransactionState.values.byName(rawStatus),
      clientCondition: json['client_condition'] != null
          ? ClientObservedCondition.values
              .byName(json['client_condition'] as String)
          : ClientObservedCondition.clear,
      createdAt: DateTime.parse(json['created_at'] as String),
      updatedAt: DateTime.parse(json['updated_at'] as String),
      errorMessage: json['error_message'] as String?,
      scenarioId: json['scenario_id'] as String?,
      requiresRecovery: json['requires_recovery'] as bool? ?? false,
      isEnrolledInExperiment:
          json['is_enrolled_in_experiment'] as bool? ?? false,
      exposureRecordedAt: json['exposure_recorded_at'] != null
          ? DateTime.parse(json['exposure_recorded_at'] as String)
          : null,
      experimentVariant: json['experiment_variant'] as String?,
      experimentUserId: json['experiment_user_id'] as String?,
      conversionEmitted: json['conversion_emitted'] as bool? ?? false,
      metadata: (json['metadata'] as Map<String, dynamic>?) ?? const {},
    );
  }
}
