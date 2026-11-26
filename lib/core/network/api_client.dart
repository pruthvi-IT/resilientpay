import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../features/transaction/domain/models/payment_transaction.dart';

String get defaultBaseUrl {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return 'http://10.0.2.2:8000';
  }
  return 'http://127.0.0.1:8000';
}

class ApiClient {
  late final Dio _dio;
  String _activeScenario = 'normal';
  int? _scenarioSeed;

  ApiClient({String? baseUrl, Dio? dio}) {
    _dio = dio ??
        Dio(
          BaseOptions(
            baseUrl: baseUrl ?? defaultBaseUrl,
            connectTimeout: const Duration(seconds: 4),
            receiveTimeout: const Duration(seconds: 4),
            sendTimeout: const Duration(seconds: 4),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
          ),
        );

    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (_activeScenario.isNotEmpty) {
            options.headers['X-Fault-Scenario'] = _activeScenario;
          }
          if (_scenarioSeed != null) {
            options.headers['X-Scenario-Seed'] = _scenarioSeed.toString();
          }
          return handler.next(options);
        },
      ),
    );
  }

  Dio get dio => _dio;
  String get activeScenario => _activeScenario;
  int? get scenarioSeed => _scenarioSeed;

  void setFaultScenario(String scenario, {int? seed}) {
    _activeScenario = scenario;
    _scenarioSeed = seed;
  }

  Future<PaymentTransaction> initiatePayment({
    required double amount,
    required String idempotencyKey,
    String? paymentIntentId,
    String currency = 'USD',
    String? userId,
    String trafficSource = 'human',
    String? scenarioOverride,
  }) async {
    final response = await _dio.post(
      '/api/v1/payments',
      data: {
        'amount': amount,
        'currency': currency,
        'idempotency_key': idempotencyKey,
        'payment_intent_id': paymentIntentId,
        'user_id': userId,
        'traffic_source': trafficSource,
        'scenario_id': scenarioOverride ?? _activeScenario,
      },
    );
    return PaymentTransaction.fromJson(response.data as Map<String, dynamic>);
  }

  Future<PaymentTransaction> getPayment(String paymentId) async {
    final response = await _dio.get('/api/v1/payments/$paymentId');
    return PaymentTransaction.fromJson(response.data as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> reconcilePayment(
    String paymentId, {
    String? userId,
    String trafficSource = 'human',
  }) async {
    final response = await _dio.post(
      '/api/v1/payments/$paymentId/reconcile',
      data: {'user_id': userId, 'traffic_source': trafficSource},
    );
    return response.data as Map<String, dynamic>;
  }

  Future<PaymentTransaction> retryPayment(
    String paymentId, {
    String? userId,
    String trafficSource = 'human',
  }) async {
    final response = await _dio.post(
      '/api/v1/payments/$paymentId/retry',
      data: {'user_id': userId, 'traffic_source': trafficSource},
    );
    return PaymentTransaction.fromJson(response.data as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> getExperimentResults() async {
    final response = await _dio.get('/api/v1/experiments/results');
    return response.data as Map<String, dynamic>;
  }

  Future<List<Map<String, dynamic>>> getScenarios() async {
    final response = await _dio.get('/api/v1/scenarios');
    return (response.data as List).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> getAnalyticsSummary() async {
    final response = await _dio.get('/api/v1/analytics/summary');
    return response.data as Map<String, dynamic>;
  }
}
