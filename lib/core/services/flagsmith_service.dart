import 'package:flagsmith/flagsmith.dart';
import 'package:flutter/foundation.dart';

class ResilienceExperimentEvaluation {
  final String variant; // 'control', 'resilient', or 'unassigned'
  final bool isResilient;
  final bool isEnrolled;
  final bool evaluationFailed;
  final String? errorMessage;

  const ResilienceExperimentEvaluation({
    required this.variant,
    required this.isResilient,
    required this.isEnrolled,
    this.evaluationFailed = false,
    this.errorMessage,
  });

  factory ResilienceExperimentEvaluation.control({bool isEnrolled = false}) {
    return ResilienceExperimentEvaluation(
      variant: 'control',
      isResilient: false,
      isEnrolled: isEnrolled,
    );
  }

  /// Explicit unassigned state when Flagsmith evaluation fails or is unconfigured.
  /// Never silently enrolls failed evaluations as control participants.
  factory ResilienceExperimentEvaluation.unassigned({String? error}) {
    return ResilienceExperimentEvaluation(
      variant: 'unassigned',
      isResilient: false,
      isEnrolled: false,
      evaluationFailed: true,
      errorMessage: error,
    );
  }
}

class FlagsmithService {
  static const String envApiKey = String.fromEnvironment('FLAGSMITH_ENV_KEY');
  static const String experimentFlagKey = 'payment_resilience_experience';
  static const String eventRecoveryCompleted = 'payment_recovery_completed';
  static const String eventUnsafeRetry = 'unsafe_retry_attempted';

  final FlagsmithClient? _client;
  String? _lastDeliveryError;

  FlagsmithService({
    FlagsmithClient? client,
    String? apiKey,
    bool enableEvents = true,
  }) : _client = client ??
            ((apiKey ?? envApiKey).isNotEmpty
                ? FlagsmithClient(
                    apiKey: apiKey ?? envApiKey,
                    config: FlagsmithConfig(
                      isDebug: kDebugMode,
                      enableEvents: enableEvents,
                      enableAnalytics: false,
                    ),
                  )
                : null);

  FlagsmithClient? get client => _client;
  bool get isConfigured => _client != null;
  String? get lastDeliveryError => _lastDeliveryError;

  Future<void> initialize({Identity? user}) async {
    if (_client == null) return;
    try {
      await _client.getFeatureFlags(user: user, reload: true);
    } catch (e) {
      _lastDeliveryError = 'Initialize failed: $e';
    }
  }

  /// Read-only flag preview for UI badges and demo identity discovery.
  /// Does NOT record an experiment exposure on Flagsmith.
  Future<ResilienceExperimentEvaluation> previewAssignedVariant(
    Identity user, {
    bool reload = false,
  }) async {
    if (_client == null) {
      return ResilienceExperimentEvaluation.unassigned(
        error: 'FLAGSMITH_ENV_KEY not configured (--dart-define=FLAGSMITH_ENV_KEY=...)',
      );
    }
    try {
      final flags = await _client.getFeatureFlags(user: user, reload: reload);
      final matching =
          flags.where((f) => f.feature.name == experimentFlagKey).toList();
      if (matching.isEmpty) {
        return ResilienceExperimentEvaluation.unassigned(
          error: 'Flag "$experimentFlagKey" not found in environment.',
        );
      }
      final flag = matching.first;
      final variantValue = flag.stateValue?.toString() ?? 'control';
      final isResilient = variantValue == 'resilient';
      return ResilienceExperimentEvaluation(
        variant: isResilient ? 'resilient' : 'control',
        isResilient: isResilient,
        isEnrolled: false, // Preview does not enroll
      );
    } catch (e) {
      return ResilienceExperimentEvaluation.unassigned(error: e.toString());
    }
  }

  /// Evaluates the experiment flag AND records an exposure on Flagsmith.
  /// Must ONLY be called when an eligible participant enters the recovery experience.
  Future<ResilienceExperimentEvaluation> evaluateRecoveryExposure(
    Identity user, {
    bool reload = false,
  }) async {
    if (_client == null) {
      return ResilienceExperimentEvaluation.unassigned(
        error: 'FLAGSMITH_ENV_KEY not configured.',
      );
    }
    try {
      final flag = await _client.getExperimentFlag(
        experimentFlagKey,
        user: user,
        reload: reload,
      );

      if (flag == null) {
        return ResilienceExperimentEvaluation.unassigned(
          error: 'Flagsmith returned null for "$experimentFlagKey".',
        );
      }

      final variantValue =
          (flag.value ?? flag.stateValue)?.toString() ?? 'control';
      final variantKey = flag.variant ?? variantValue;
      final isValidVariant =
          variantKey == 'control' || variantKey == 'resilient';
      final isResilient =
          variantKey == 'resilient' || variantValue == 'resilient';
      final isEnrolled = (flag.enabled ?? false) &&
          isValidVariant &&
          (flag.experiment?.inExperiment ?? false);

      return ResilienceExperimentEvaluation(
        variant: isResilient ? 'resilient' : 'control',
        isResilient: isResilient,
        isEnrolled: isEnrolled,
      );
    } catch (e) {
      return ResilienceExperimentEvaluation.unassigned(error: e.toString());
    }
  }

  /// Resolves a real demo identity whose live Flagsmith assignment matches [targetVariant]
  /// WITHOUT recording experiment exposures (uses read-only preview).
  Future<Identity?> findRealIdentityForVariant(String targetVariant) async {
    if (_client == null) return null;
    final desiredResilient = targetVariant.toLowerCase() == 'resilient';
    final prefix = desiredResilient ? 'demo_resilient' : 'demo_control';
    for (var i = 1; i <= 15; i++) {
      final candidate = Identity(identifier: '${prefix}_$i');
      final eval = await previewAssignedVariant(candidate, reload: true);
      if (!eval.evaluationFailed && eval.isResilient == desiredResilient) {
        return candidate;
      }
    }
    return null;
  }

  /// Track primary conversion: successful recovery completed
  void trackRecoveryCompleted(Identity user, {Map<String, dynamic>? metadata}) {
    _client?.trackEvent(
      eventRecoveryCompleted,
      user: user,
      metadata: metadata,
    );
  }

  /// Track guardrail metric: unsafe retry attempted
  void trackUnsafeRetryAttempted(
    Identity user, {
    Map<String, dynamic>? metadata,
  }) {
    _client?.trackEvent(
      eventUnsafeRetry,
      user: user,
      metadata: metadata,
    );
  }

  /// Flushes buffered Flagsmith events and returns true only if delivery succeeded.
  Future<bool> flush() async {
    if (_client == null) {
      _lastDeliveryError = 'Flagsmith client not configured.';
      return false;
    }
    try {
      await _client.flushEvents();
      _lastDeliveryError = null;
      return true;
    } catch (e) {
      _lastDeliveryError = 'Event flush failed: $e';
      debugPrint('FlagsmithService.flush error: $e');
      return false;
    }
  }

  Future<void> dispose() async {
    if (_client == null) return;
    await flush();
    await _client.close();
  }
}
