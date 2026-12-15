import 'package:shared_preferences/shared_preferences.dart';

import '../core/view360_logger.dart';

/// Storage helper to persist and retrieve the registered user ID
/// using [SharedPreferences] with in-memory caching.
class UserStorage {
  static const String keyUserId = 'view360_user_id';

  final SharedPreferences? _prefs;
  String? _cachedUserId;

  UserStorage({SharedPreferences? prefs, String? initialUserId})
    : _prefs = prefs,
      _cachedUserId = initialUserId;

  /// In-memory cached user ID.
  String? get cachedUserId => _cachedUserId;

  Future<SharedPreferences?> _getPrefs() async {
    if (_prefs != null) return _prefs;
    try {
      return await SharedPreferences.getInstance();
    } catch (e) {
      View360Logger.debug(
        'View360Call UserStorage: SharedPreferences unavailable ($e). Fallback to in-memory.',
      );
      return null;
    }
  }

  /// Saves the user ID to persistent storage and in-memory cache.
  Future<void> saveUserId(String userId) async {
    _cachedUserId = userId;
    try {
      final prefs = await _getPrefs();
      if (prefs != null) {
        await prefs.setString(keyUserId, userId);
      }
    } catch (e) {
      View360Logger.debug('View360Call UserStorage error saving userId: $e');
    }
  }

  /// Retrieves the stored user ID, first checking in-memory cache then [SharedPreferences].
  Future<String?> getUserId() async {
    if (_cachedUserId != null && _cachedUserId!.isNotEmpty) {
      return _cachedUserId;
    }
    try {
      final prefs = await _getPrefs();
      final id = prefs?.getString(keyUserId);
      if (id != null && id.isNotEmpty) {
        _cachedUserId = id;
        return id;
      }
    } catch (e) {
      View360Logger.debug('View360Call UserStorage error getting userId: $e');
    }
    return _cachedUserId;
  }

  /// Clears stored user ID from persistent storage and in-memory cache.
  Future<void> clear() async {
    _cachedUserId = null;
    try {
      final prefs = await _getPrefs();
      if (prefs != null) {
        await prefs.remove(keyUserId);
      }
    } catch (e) {
      View360Logger.debug('View360Call UserStorage error clearing storage: $e');
    }
  }
}
