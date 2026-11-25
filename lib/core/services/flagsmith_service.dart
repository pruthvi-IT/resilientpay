import 'package:flagsmith/flagsmith.dart';

class ResilienceExperimentEvaluation {
  final String variant; // 'control' or 'resilient'
  final bool isResilient;
  final bool isEnrolled;

  const ResilienceExperimentEvaluation({
    required this.variant,
    required this.isResilient,
    required this.isEnrolled,
  });

  factory ResilienceExperimentEvaluation.control() {
    return const ResilienceExperimentEvaluation(
      variant: 'control',
      isResilient: false,
      isEnrolled: false,
    );
  }
}

class FlagsmithService {
  static const String defaultApiKey = '8MssXUVd7b2S3fyqMztsRm';
  static const String experimentFlagKey = 'payment_resilience_experience';
  static const String eventRecoveryCompleted = 'payment_recovery_completed';
  static const String eventUnsafeRetry = 'unsafe_retry_attempted';

  final FlagsmithClient _client;

  FlagsmithService({
    FlagsmithClient? client,
    String apiKey = defaultApiKey,
    bool enableEvents = true,
  }) : _client = client ??
            FlagsmithClient(
              apiKey: apiKey,
              config: FlagsmithConfig(
                isDebug: true,
                enableEvents: enableEvents,
                enableAnalytics: false,
              ),
            );

  FlagsmithClient get client => _client;

  Future<void> initialize({Identity? user}) async {
    try {
      await _client.getFeatureFlags(user: user, reload: true);
    } catch (_) {}
  }

  /// Evaluates the payment resilience experience experiment and records exposure
  Future<ResilienceExperimentEvaluation> evaluateResilienceExperiment(
    Identity user, {
    bool reload = false,
  }) async {
    try {
      final flag = await _client.getExperimentFlag(
        experimentFlagKey,
        user: user,
        reload: reload,
      );

      if (flag == null) {
        return ResilienceExperimentEvaluation.control();
      }

      final variantValue = (flag.value ?? flag.stateValue)?.toString() ?? 'control';
      final variantKey = flag.variant ?? variantValue;
      final isResilient = variantKey == 'resilient' || variantValue == 'resilient';

      return ResilienceExperimentEvaluation(
        variant: isResilient ? 'resilient' : 'control',
        isResilient: isResilient,
        isEnrolled: flag.experiment?.inExperiment ?? false,
      );
    } catch (_) {
      return ResilienceExperimentEvaluation.control();
    }
  }

  /// Resolves a real Flagsmith identity whose live assignment matches [targetVariant]
  /// ('control' or 'resilient') so demos never fake Flagsmith evaluations.
  Future<Identity?> findRealIdentityForVariant(String targetVariant) async {
    final desiredResilient = targetVariant.toLowerCase() == 'resilient';
    final prefix = desiredResilient ? 'demo_resilient' : 'demo_control';
    for (var i = 1; i <= 15; i++) {
      final candidate = Identity(identifier: '${prefix}_$i');
      final eval = await evaluateResilienceExperiment(candidate, reload: true);
      if (eval.isResilient == desiredResilient) {
        return candidate;
      }
    }
    return null;
  }

  /// Track primary conversion: successful recovery completed
  void trackRecoveryCompleted(Identity user, {Map<String, dynamic>? metadata}) {
    _client.trackEvent(
      eventRecoveryCompleted,
      user: user,
      metadata: metadata,
    );
  }

  /// Track guardrail metric: unsafe retry attempted
  void trackUnsafeRetryAttempted(Identity user, {Map<String, dynamic>? metadata}) {
    _client.trackEvent(
      eventUnsafeRetry,
      user: user,
      metadata: metadata,
    );
  }

  Future<void> flush() async {
    try {
      await _client.flushEvents();
    } catch (_) {}
  }

  Future<void> dispose() async {
    await flush();
    await _client.close();
  }
}
