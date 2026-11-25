import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../features/transaction/domain/models/payment_transaction.dart';

class LocalStorage {
  static const String _keyUnfinishedTx = 'resilientpay_unfinished_tx';
  static const String _keyTxHistory = 'resilientpay_tx_history';
  static const String _keyUserId = 'resilientpay_user_id';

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

  Future<void> clearAll() async {
    await _prefs.clear();
  }
}
