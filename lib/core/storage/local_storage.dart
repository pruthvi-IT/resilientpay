import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../features/transaction/domain/models/payment_transaction.dart';

class LocalStorage {
  static const String _keyUnfinishedTx = 'resilientpay_unfinished_tx';
  static const String _keyTxHistory = 'resilientpay_tx_history';
  static const String _keyUserId = 'resilientpay_user_id';
  static const String _keyExpContextPrefix = 'resilientpay_exp_ctx_';
  static const String _keyEmittedConversions = 'resilientpay_emitted_conversions';

  final SharedPreferences _prefs;

  LocalStorage(this._prefs);

  static Future<LocalStorage> init() async {
    final prefs = await SharedPreferences.getInstance();
    return LocalStorage(prefs);
  }

  // --- User Identity ---
  String? getUserId() => _prefs.getString(_keyUserId);

  Future<void> saveUserId(String userId) => _prefs.setString(_keyUserId, userId);

  // --- Unfinished / Uncertain Transaction ---
  Future<void> saveUnfinishedTransaction(PaymentTransaction tx) async {
    final jsonStr = json.encode(tx.toJson());
    await _prefs.setString(_keyUnfinishedTx, jsonStr);
  }

  PaymentTransaction? getUnfinishedTransaction() {
    final jsonStr = _prefs.getString(_keyUnfinishedTx);
    if (jsonStr == null || jsonStr.isEmpty) return null;
    try {
      final map = json.decode(jsonStr) as Map<String, dynamic>;
      return PaymentTransaction.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  Future<void> clearUnfinishedTransaction() => _prefs.remove(_keyUnfinishedTx);

  // --- Transaction History ---
  Future<void> saveTransactionToHistory(PaymentTransaction tx) async {
    final history = getTransactionHistory();
    // Replace if exists, else prepend
    final existingIndex = history.indexWhere((item) => item.id == tx.id || item.referenceId == tx.referenceId);
    if (existingIndex >= 0) {
      history[existingIndex] = tx;
    } else {
      history.insert(0, tx);
    }
    final encoded = history.map((item) => json.encode(item.toJson())).toList();
    await _prefs.setStringList(_keyTxHistory, encoded);
  }

  List<PaymentTransaction> getTransactionHistory() {
    final stringList = _prefs.getStringList(_keyTxHistory) ?? [];
    return stringList.map((str) {
      final map = json.decode(str) as Map<String, dynamic>;
      return PaymentTransaction.fromJson(map);
    }).toList();
  }

  // --- Experiment Context & Persistent Conversion Deduplication ---
  Future<void> saveExperimentContext(
    String intentOrTxKey,
    Map<String, dynamic> ctx,
  ) async {
    await _prefs.setString(
      '$_keyExpContextPrefix$intentOrTxKey',
      json.encode(ctx),
    );
  }

  Map<String, dynamic>? getExperimentContext(String intentOrTxKey) {
    final raw = _prefs.getString('$_keyExpContextPrefix$intentOrTxKey');
    if (raw == null || raw.isEmpty) return null;
    try {
      return json.decode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// Restores persisted experiment context onto [tx] when missing (e.g. after app restart).
  PaymentTransaction restoreExperimentContext(PaymentTransaction tx) {
    if (tx.experimentVariant != null &&
        tx.experimentUserId != null &&
        tx.exposureRecordedAt != null) {
      return tx;
    }
    final key = tx.paymentIntentId ?? tx.id;
    final ctx = getExperimentContext(key) ?? getExperimentContext(tx.id);
    if (ctx == null) return tx;

    DateTime? parsedExposedAt = tx.exposureRecordedAt;
    if (parsedExposedAt == null && ctx['exposure_recorded_at'] is String) {
      parsedExposedAt =
          DateTime.tryParse(ctx['exposure_recorded_at'] as String);
    }
    return tx.copyWith(
      isEnrolledInExperiment:
          tx.isEnrolledInExperiment || (ctx['is_enrolled'] as bool? ?? false),
      exposureRecordedAt: parsedExposedAt,
      experimentVariant: tx.experimentVariant ?? ctx['variant'] as String?,
      experimentUserId: tx.experimentUserId ?? ctx['user_id'] as String?,
    );
  }

  Future<void> clearExperimentContext(String intentOrTxKey) =>
      _prefs.remove('$_keyExpContextPrefix$intentOrTxKey');

  bool hasConversionEmitted(String dedupKey) {
    final list = _prefs.getStringList(_keyEmittedConversions) ?? const [];
    return list.contains(dedupKey);
  }

  Future<void> markConversionEmitted(String dedupKey) async {
    final list =
        List<String>.from(_prefs.getStringList(_keyEmittedConversions) ?? const []);
    if (!list.contains(dedupKey)) {
      list.add(dedupKey);
      await _prefs.setStringList(_keyEmittedConversions, list);
    }
  }

  Future<void> clearAll() async {
    await _prefs.clear();
  }
}
