import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';
import '../models/user_model.dart';

/// Abstraction over encrypted key-value storage so production builds use
/// Android Keystore / EncryptedSharedPreferences while unit tests can inject
/// an isolated in-memory store.
abstract class AuthTokenStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureAuthStorage implements AuthTokenStore {
  final FlutterSecureStorage _storage;

  FlutterSecureAuthStorage({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class InMemoryAuthStorage implements AuthTokenStore {
  final Map<String, String> _data = {};

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _data.remove(key);
  }
}

class AuthSessionStorage {
  static const String keyAccessToken = 'rppg_access_token';
  static const String keyRefreshToken = 'rppg_refresh_token';
  static const String keyDeviceId = 'rppg_device_id';
  static const String _keyUserProfile = 'rppg_user_profile_json';
  static const String _keyServerUrl = 'rppg_server_url';

  final AuthTokenStore _store;
  static const Uuid _uuid = Uuid();

  AuthSessionStorage({AuthTokenStore? store})
      : _store = store ?? FlutterSecureAuthStorage();

  Future<String> getOrCreateDeviceId() async {
    final existing = await _store.read(keyDeviceId);
    if (existing != null && existing.trim().isNotEmpty) {
      return existing.trim();
    }
    final generated = 'android-${_uuid.v4()}';
    await _store.write(keyDeviceId, generated);
    return generated;
  }

  Future<void> saveAuthSession({
    required String accessToken,
    String? refreshToken,
    required UserProfile user,
    String? deviceId,
  }) async {
    await _store.write(keyAccessToken, accessToken);
    if (refreshToken != null && refreshToken.isNotEmpty) {
      await _store.write(keyRefreshToken, refreshToken);
    }
    if (deviceId != null && deviceId.isNotEmpty) {
      await _store.write(keyDeviceId, deviceId);
    }
    await _store.write(_keyUserProfile, jsonEncode(user.toJson()));
  }

  Future<String?> readAccessToken() => _store.read(keyAccessToken);

  Future<String?> readRefreshToken() => _store.read(keyRefreshToken);

  Future<UserProfile?> readUserProfile() async {
    final raw = await _store.read(_keyUserProfile);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return UserProfile.fromJson(decoded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> readServerUrl() => _store.read(_keyServerUrl);

  Future<void> saveServerUrl(String url) => _store.write(_keyServerUrl, url);

  /// Clears tokens & profile on logout while keeping device_id intact for device tracking.
  Future<void> clearSessionTokens() async {
    await _store.delete(keyAccessToken);
    await _store.delete(keyRefreshToken);
    await _store.delete(_keyUserProfile);
  }
}
