import 'dart:math';
import 'package:flagsmith/flagsmith.dart';
import 'package:flutter/material.dart';
import '../storage/local_storage.dart';

/// Holds the active participant [Identity] and UI [ThemeMode] without
/// resetting navigation when switching Flagsmith participants.
class UserSession extends ChangeNotifier {
  final LocalStorage _storage;
  late Identity _currentUser;
  ThemeMode _themeMode = ThemeMode.system;

  UserSession(this._storage) {
    var userId = _storage.getUserId();
    if (userId == null || userId.isEmpty) {
      userId = _generateRandomId();
      _storage.saveUserId(userId);
    }
    _currentUser = Identity(identifier: userId);
  }

  Identity get currentUser => _currentUser;
  ThemeMode get themeMode => _themeMode;

  /// Separates developer demo identities from measured human/synthetic participants.
  bool get isDemoIdentity =>
      _currentUser.identifier.startsWith('demo_') ||
      _currentUser.identifier.startsWith('sim_');

  String get trafficSource =>
      _currentUser.identifier.startsWith('demo_') ? 'demo' : 'human';

  bool _testedControl = false;
  bool _testedResilient = false;
  bool _viewedResults = false;

  bool get testedControl => _testedControl;
  bool get testedResilient => _testedResilient;
  bool get viewedResults => _viewedResults;

  void markControlTested() {
    if (!_testedControl) {
      _testedControl = true;
      notifyListeners();
    }
  }

  void markResilientTested() {
    if (!_testedResilient) {
      _testedResilient = true;
      notifyListeners();
    }
  }

  void markResultsViewed() {
    if (!_viewedResults) {
      _viewedResults = true;
      notifyListeners();
    }
  }

  String _generateRandomId() => 'user_${1000 + Random().nextInt(9000)}';

  Future<void> setUserId(String newId) async {
    await _storage.saveUserId(newId);
    _currentUser = Identity(identifier: newId);
    notifyListeners();
  }

  Future<void> switchToRandomUser() async {
    await setUserId(_generateRandomId());
  }

  void toggleThemeMode(BuildContext context) {
    final isCurrentlyDark = _themeMode == ThemeMode.dark ||
        (_themeMode == ThemeMode.system &&
            Theme.of(context).brightness == Brightness.dark);
    _themeMode = isCurrentlyDark ? ThemeMode.light : ThemeMode.dark;
    notifyListeners();
  }
}
