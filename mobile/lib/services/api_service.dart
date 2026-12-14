import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import '../core/api_config.dart';
import '../models/user_model.dart';
import '../models/vital_sign.dart';
import 'local_storage_service.dart';
import 'secure_auth_storage.dart';

class ApiAuthException implements Exception {
  final String message;
  final int? statusCode;
  final bool isExpired;

  ApiAuthException(this.message, {this.statusCode, this.isExpired = false});

  @override
  String toString() => message;
}

class ApiNetworkException implements Exception {
  final String message;
  final bool isTimeout;

  ApiNetworkException(this.message, {this.isTimeout = false});

  @override
  String toString() => message;
}

class ApiServerException implements Exception {
  final String message;
  final int? statusCode;

  ApiServerException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class SessionRestoreResult {
  final UserProfile? user;
  final bool isOfflineDegraded;
  final String? notice;

  SessionRestoreResult({
    this.user,
    this.isOfflineDegraded = false,
    this.notice,
  });

  bool get isAuthenticated => user != null;
}

class ApiService {
  static const Duration defaultTimeout = Duration(seconds: 5);
  static const Duration uploadTimeout = Duration(seconds: 15);

  final http.Client _client;
  final AuthSessionStorage _authStorage;

  String baseUrl = ApiConfig.defaultUrl;
  String? _accessToken;
  String? _refreshToken;
  String? _deviceId;
  UserProfile? _currentUser;
  Completer<bool>? _refreshCompleter;

  ApiService({
    http.Client? client,
    AuthTokenStore? tokenStore,
    String? initialBaseUrl,
  })  : _client = client ?? http.Client(),
        _authStorage = AuthSessionStorage(store: tokenStore) {
    if (initialBaseUrl != null && initialBaseUrl.isNotEmpty) {
      baseUrl = ApiConfig.normalizeUrl(initialBaseUrl);
    }
  }

  UserProfile? get currentUser => _currentUser;
  String? get accessToken => _accessToken;
  String? get refreshToken => _refreshToken;
  String? get deviceId => _deviceId;
  bool get hasStoredCredentials =>
      (_accessToken != null && _accessToken!.isNotEmpty) ||
      (_refreshToken != null && _refreshToken!.isNotEmpty);

  Future<void> init() async {
    final savedUrl = await _authStorage.readServerUrl();
    if (savedUrl != null && ApiConfig.isValidBaseUrl(savedUrl)) {
      baseUrl = ApiConfig.normalizeUrl(savedUrl);
    }
    _deviceId = await _authStorage.getOrCreateDeviceId();
    _accessToken = await _authStorage.readAccessToken();
    _refreshToken = await _authStorage.readRefreshToken();
    _currentUser = await _authStorage.readUserProfile();
  }

  Future<void> setBaseUrl(String url) async {
    final normalized = ApiConfig.normalizeUrl(url);
    if (!ApiConfig.isValidBaseUrl(normalized)) {
      throw ApiAuthException(
          'Invalid backend URL. Use http://<ip>:8000 or https://...');
    }
    baseUrl = normalized;
    await _authStorage.saveServerUrl(normalized);
  }

  Uri _endpoint(String path) => Uri.parse('$baseUrl/api/v1$path');

  String _extractErrorDetail(http.Response response, String fallback) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        final detail = decoded['detail'];
        if (detail is String && detail.trim().isNotEmpty) {
          return detail.trim();
        }
        if (detail is List && detail.isNotEmpty) {
          final first = detail.first;
          if (first is Map && first['msg'] != null) {
            return first['msg'].toString();
          }
        }
      }
    } catch (_) {}
    return fallback;
  }

  Future<http.Response> _sendSafe(Future<http.Response> Function() fn) async {
    try {
      return await fn().timeout(defaultTimeout);
    } on TimeoutException {
      throw ApiNetworkException(
        'Connection timed out reaching $baseUrl. Check backend server and network.',
        isTimeout: true,
      );
    } on SocketException {
      throw ApiNetworkException(
        'Cannot reach backend server ($baseUrl). Check internet connection or Server URL.',
      );
    } on http.ClientException catch (e) {
      throw ApiNetworkException(
        'Network error communicating with $baseUrl: ${e.message}',
      );
    }
  }

  Future<void> _persistTokenResponse(Map<String, dynamic> body) async {
    final access = body['access_token']?.toString();
    final refresh = body['refresh_token']?.toString();
    final respDeviceId = body['device_id']?.toString();
    final userJson = body['user'];

    if (access == null || access.isEmpty || userJson is! Map<String, dynamic>) {
      throw ApiServerException('Malformed authentication response from server.');
    }

    final user = UserProfile.fromJson(userJson);
    _accessToken = access;
    if (refresh != null && refresh.isNotEmpty) {
      _refreshToken = refresh;
    }
    if (respDeviceId != null && respDeviceId.isNotEmpty) {
      _deviceId = respDeviceId;
    }
    _currentUser = user;

    await _authStorage.saveAuthSession(
      accessToken: access,
      refreshToken: _refreshToken,
      user: user,
      deviceId: _deviceId,
    );
  }

  /// Registers a new researcher account on the FastAPI backend.
  Future<UserProfile> register(
    String email,
    String password,
    String fullName,
    bool consentAccepted, {
    String deviceName = 'Android Device',
  }) async {
    _deviceId ??= await _authStorage.getOrCreateDeviceId();

    final response = await _sendSafe(() {
      return _client.post(
        _endpoint('/auth/register'),
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({
          'email': email.trim(),
          'password': password,
          'full_name': fullName.trim(),
          'consent_accepted': consentAccepted,
          'device_id': _deviceId,
          'device_name': deviceName,
          'platform': 'android',
        }),
      );
    });

    if (response.statusCode == 200 || response.statusCode == 201) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      await _persistTokenResponse(body);
      return _currentUser!;
    }

    if (response.statusCode == 400 || response.statusCode == 422) {
      throw ApiAuthException(
        _extractErrorDetail(response, 'Registration validation failed.'),
        statusCode: response.statusCode,
      );
    }

    throw ApiServerException(
      _extractErrorDetail(
          response, 'Server error during registration (${response.statusCode}).'),
      statusCode: response.statusCode,
    );
  }

  /// Authenticates user against FastAPI backend across any device.
  Future<UserProfile> login(
    String email,
    String password, {
    String deviceName = 'Android Device',
  }) async {
    _deviceId ??= await _authStorage.getOrCreateDeviceId();

    final response = await _sendSafe(() {
      return _client.post(
        _endpoint('/auth/login'),
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({
          'email': email.trim(),
          'password': password,
          'device_id': _deviceId,
          'device_name': deviceName,
          'platform': 'android',
        }),
      );
    });

    if (response.statusCode == 200) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      await _persistTokenResponse(body);
      return _currentUser!;
    }

    if (response.statusCode == 401 ||
        response.statusCode == 403 ||
        response.statusCode == 422) {
      throw ApiAuthException(
        _extractErrorDetail(response, 'Invalid email or password.'),
        statusCode: response.statusCode,
      );
    }

    throw ApiServerException(
      _extractErrorDetail(
          response, 'Server error during sign in (${response.statusCode}).'),
      statusCode: response.statusCode,
    );
  }

  /// Rotates refresh token once (single-flight locked) and updates access token.
  Future<bool> refreshAccessToken() async {
    if (_refreshCompleter != null) {
      return _refreshCompleter!.future;
    }

    final refresh = _refreshToken ?? await _authStorage.readRefreshToken();
    if (refresh == null || refresh.isEmpty) {
      return false;
    }

    final completer = Completer<bool>();
    _refreshCompleter = completer;

    try {
      _deviceId ??= await _authStorage.getOrCreateDeviceId();
      final response = await _sendSafe(() {
        return _client.post(
          _endpoint('/auth/refresh'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'refresh_token': refresh,
            'device_id': _deviceId,
          }),
        );
      });

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        await _persistTokenResponse(body);
        completer.complete(true);
        return true;
      }

      if (response.statusCode == 401 || response.statusCode == 403) {
        await _clearLocalSession();
        completer.complete(false);
        return false;
      }

      completer.complete(false);
      return false;
    } on ApiNetworkException {
      completer.complete(false);
      rethrow;
    } catch (_) {
      completer.complete(false);
      return false;
    } finally {
      _refreshCompleter = null;
    }
  }

  Future<void> _clearLocalSession() async {
    _accessToken = null;
    _refreshToken = null;
    _currentUser = null;
    await _authStorage.clearSessionTokens();
    await LocalStorageService.clearCache();
  }

  /// Executes an authenticated GET/POST request with automatic 401 refresh & retry.
  Future<http.Response> _authorizedRequest(
    Future<http.Response> Function(Map<String, String> headers) requestFn,
  ) async {
    if (_accessToken == null || _accessToken!.isEmpty) {
      final refreshed = await refreshAccessToken();
      if (!refreshed || _accessToken == null) {
        throw ApiAuthException(
          'Authentication required. Please sign in.',
          statusCode: 401,
        );
      }
    }

    var response = await _sendSafe(() {
      return requestFn({'Authorization': 'Bearer $_accessToken'});
    });

    if (response.statusCode == 401) {
      final isExpiredHeader =
          (response.headers['x-token-status'] ?? '').toUpperCase() == 'EXPIRED';
      final refreshed = await refreshAccessToken();
      if (refreshed && _accessToken != null) {
        response = await _sendSafe(() {
          return requestFn({'Authorization': 'Bearer $_accessToken'});
        });
      } else {
        await _clearLocalSession();
        throw ApiAuthException(
          isExpiredHeader
              ? 'Session expired. Please sign in again.'
              : 'Session is no longer valid. Please sign in again.',
          statusCode: 401,
          isExpired: isExpiredHeader,
        );
      }
    }

    return response;
  }

  /// Restores and verifies session on app startup via /api/v1/auth/me.
  Future<SessionRestoreResult> restoreSession() async {
    await init();
    if (!hasStoredCredentials) {
      return SessionRestoreResult(user: null);
    }

    try {
      final response = await _authorizedRequest((headers) {
        return _client.get(_endpoint('/auth/me'), headers: headers);
      });

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        final freshUser = UserProfile.fromJson(decoded);
        _currentUser = freshUser;
        await _authStorage.saveAuthSession(
          accessToken: _accessToken!,
          refreshToken: _refreshToken,
          user: freshUser,
          deviceId: _deviceId,
        );
        return SessionRestoreResult(user: freshUser);
      }

      if (response.statusCode == 401 || response.statusCode == 403) {
        await _clearLocalSession();
        return SessionRestoreResult(
          user: null,
          notice: 'Your previous session expired. Please sign in again.',
        );
      }

      // Unexpected server error while restoring: keep cached user if available
      return SessionRestoreResult(
        user: _currentUser,
        isOfflineDegraded: _currentUser != null,
        notice: 'Could not verify session with server (HTTP ${response.statusCode}).',
      );
    } on ApiAuthException catch (e) {
      await _clearLocalSession();
      return SessionRestoreResult(user: null, notice: e.message);
    } on ApiNetworkException catch (e) {
      // Offline / unreachable server: retain stored profile cleanly without fake login
      if (_currentUser != null && hasStoredCredentials) {
        return SessionRestoreResult(
          user: _currentUser,
          isOfflineDegraded: true,
          notice: e.message,
        );
      }
      return SessionRestoreResult(user: null, notice: e.message);
    }
  }

  /// Signs out cleanly: notifies backend (best-effort) and purges stored tokens.
  Future<void> logout({bool allDevices = false}) async {
    final access = _accessToken;
    final refresh = _refreshToken;
    final currentDevice = _deviceId;

    if (access != null && access.isNotEmpty) {
      try {
        if (allDevices) {
          await _client
              .post(
                _endpoint('/auth/logout-all'),
                headers: {
                  'Authorization': 'Bearer $access',
                  'Content-Type': 'application/json',
                },
              )
              .timeout(const Duration(seconds: 5));
        } else {
          await _client
              .post(
                _endpoint('/auth/logout'),
                headers: {
                  'Authorization': 'Bearer $access',
                  'Content-Type': 'application/json',
                },
                body: jsonEncode({
                  'refresh_token': refresh,
                  'device_id': currentDevice,
                }),
              )
              .timeout(const Duration(seconds: 5));
        }
      } catch (_) {
        // Offline logout must still wipe local tokens reliably.
      }
    }

    await _clearLocalSession();
  }

  /// Retrieves active/recent device sessions for this researcher account.
  Future<List<DeviceSessionInfo>> getActiveDevices() async {
    final response = await _authorizedRequest((headers) {
      return _client.get(_endpoint('/auth/devices'), headers: headers);
    });
    if (response.statusCode == 200) {
      final list = jsonDecode(response.body) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(DeviceSessionInfo.fromJson)
          .toList();
    }
    throw ApiServerException(
      _extractErrorDetail(response, 'Failed to fetch device sessions.'),
      statusCode: response.statusCode,
    );
  }

  /// Synchronizes measurement history from backend single source of truth.
  Future<List<SessionListItem>> getHistory() async {
    final response = await _authorizedRequest((headers) {
      return _client.get(_endpoint('/measurements/history'), headers: headers);
    });
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      final list = decoded['sessions'] as List<dynamic>? ?? [];
      return list
          .whereType<Map<String, dynamic>>()
          .map(SessionListItem.fromJson)
          .toList();
    }
    throw ApiServerException(
      _extractErrorDetail(response, 'Failed to fetch measurement history.'),
      statusCode: response.statusCode,
    );
  }

  /// Executes server-side synthetic rPPG stream validation.
  Future<DashboardData> runInstantDemo({
    double targetHr = 74.0,
    double targetRr = 16.0,
  }) async {
    final response = await _authorizedRequest((headers) {
      return _client.post(
        _endpoint('/measurements/synthetic-demo?target_hr=$targetHr&target_rr=$targetRr'),
        headers: headers,
      );
    });
    if (response.statusCode == 200) {
      final data = DashboardData.fromJson(jsonDecode(response.body));
      await LocalStorageService.saveSession(data);
      return data;
    }
    throw ApiServerException(
      _extractErrorDetail(response, 'Demo session execution failed.'),
      statusCode: response.statusCode,
    );
  }

  Future<String> createSession({
    String cameraType = 'front_camera',
    String experimentalCondition = 'Normal Resting',
    String? subjectId,
    String? clientSessionId,
    String? ambientLighting,
    bool consentVerified = true,
  }) async {
    final payload = <String, dynamic>{
      'camera_type': cameraType,
      'experimental_condition': experimentalCondition,
      'consent_verified': consentVerified,
      if (subjectId != null && subjectId.isNotEmpty) 'subject_id': subjectId,
      if (clientSessionId != null && clientSessionId.isNotEmpty)
        'client_session_id': clientSessionId,
      if (ambientLighting != null && ambientLighting.isNotEmpty)
        'ambient_lighting': ambientLighting,
      if (_deviceId != null) 'device_model': _deviceId,
      'device_os': Platform.operatingSystem,
    };

    final response = await _authorizedRequest((headers) {
      return _client.post(
        _endpoint('/measurements/session'),
        headers: {...headers, 'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      );
    });
    if (response.statusCode == 200 || response.statusCode == 201) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return body['session_id'].toString();
    }
    throw ApiServerException(
      _extractErrorDetail(response, 'Failed to create measurement session.'),
      statusCode: response.statusCode,
    );
  }

  Future<void> uploadVideo(
    String sessionId,
    String videoFilePath, {
    String privacyMode = 'background_blur',
  }) async {
    if (_accessToken == null || _accessToken!.isEmpty) {
      final ok = await refreshAccessToken();
      if (!ok || _accessToken == null) {
        throw ApiAuthException('Authentication required before upload.', statusCode: 401);
      }
    }

    Future<http.StreamedResponse> sendMultipart() async {
      final req = http.MultipartRequest(
        'POST',
        _endpoint('/measurements/upload/$sessionId'),
      );
      req.headers['Authorization'] = 'Bearer $_accessToken';
      req.fields['privacy_mode'] = privacyMode;
      req.files.add(await http.MultipartFile.fromPath('video', videoFilePath));
      return req.send().timeout(uploadTimeout);
    }

    try {
      var streamed = await sendMultipart();
      if (streamed.statusCode == 401) {
        final ok = await refreshAccessToken();
        if (ok && _accessToken != null) {
          streamed = await sendMultipart();
        } else {
          throw ApiAuthException('Session expired during upload.', statusCode: 401);
        }
      }
      if (streamed.statusCode != 200 && streamed.statusCode != 201) {
        final body = await streamed.stream.bytesToString();
        throw ApiServerException('Video upload failed (${streamed.statusCode}): $body',
            statusCode: streamed.statusCode);
      }
    } on TimeoutException {
      throw ApiNetworkException('Video upload timed out.', isTimeout: true);
    } on SocketException {
      throw ApiNetworkException('Network disconnected during video upload.');
    }
  }

  Future<List<Map<String, dynamic>>> getSubjects() async {
    final response = await _authorizedRequest((headers) {
      return _client.get(_endpoint('/subjects'), headers: headers);
    });
    if (response.statusCode == 200) {
      final list = jsonDecode(response.body) as List<dynamic>;
      return list.whereType<Map<String, dynamic>>().toList();
    }
    throw ApiServerException(
      _extractErrorDetail(response, 'Failed to fetch subjects.'),
      statusCode: response.statusCode,
    );
  }

  Future<Map<String, dynamic>> createSubject({
    int? age,
    String? gender,
    int? fitzpatrickSkinType,
    bool consentSigned = true,
    String? notes,
  }) async {
    final response = await _authorizedRequest((headers) {
      return _client.post(
        _endpoint('/subjects'),
        headers: {...headers, 'Content-Type': 'application/json'},
        body: jsonEncode({
          if (age != null) 'age': age,
          if (gender != null && gender.isNotEmpty) 'gender': gender,
          if (fitzpatrickSkinType != null)
            'fitzpatrick_skin_type': fitzpatrickSkinType,
          'consent_signed': consentSigned,
          if (notes != null && notes.isNotEmpty) 'notes': notes,
        }),
      );
    });
    if (response.statusCode == 200 || response.statusCode == 201) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    throw ApiServerException(
      _extractErrorDetail(response, 'Failed to register subject.'),
      statusCode: response.statusCode,
    );
  }

  Future<void> deleteSubject(String subjectId) async {
    final response = await _authorizedRequest((headers) {
      return _client.delete(_endpoint('/subjects/$subjectId'), headers: headers);
    });
    if (response.statusCode != 200 && response.statusCode != 204) {
      throw ApiServerException(
        _extractErrorDetail(response, 'Failed to delete subject.'),
        statusCode: response.statusCode,
      );
    }
  }

  Future<Map<String, dynamic>> submitReferenceReadings(
    String sessionId,
    Map<String, dynamic> payload,
  ) async {
    final response = await _authorizedRequest((headers) {
      return _client.post(
        _endpoint('/measurements/$sessionId/reference-readings'),
        headers: {...headers, 'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      );
    });
    if (response.statusCode == 200 || response.statusCode == 201) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    throw ApiServerException(
      _extractErrorDetail(response, 'Failed to submit manual reference readings.'),
      statusCode: response.statusCode,
    );
  }

  Future<Map<String, dynamic>> uploadMonitorImage(
    String sessionId,
    String imagePath, {
    String? monitorDeviceName,
  }) async {
    if (_accessToken == null || _accessToken!.isEmpty) {
      await refreshAccessToken();
    }
    final req = http.MultipartRequest(
      'POST',
      _endpoint('/measurements/$sessionId/monitor-image'),
    );
    req.headers['Authorization'] = 'Bearer $_accessToken';
    if (monitorDeviceName != null && monitorDeviceName.isNotEmpty) {
      req.fields['monitor_device_name'] = monitorDeviceName;
    }
    req.files.add(await http.MultipartFile.fromPath('image', imagePath));
    final streamed = await req.send().timeout(uploadTimeout);
    final body = await streamed.stream.bytesToString();
    if (streamed.statusCode == 200 || streamed.statusCode == 201) {
      return jsonDecode(body) as Map<String, dynamic>;
    }
    throw ApiServerException(
      'Monitor image upload failed (${streamed.statusCode}): $body',
      statusCode: streamed.statusCode,
    );
  }

  Future<Map<String, dynamic>> getSessionSummary(String sessionId) async {
    final response = await _authorizedRequest((headers) {
      return _client.get(_endpoint('/measurements/$sessionId/summary'), headers: headers);
    });
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    throw ApiServerException(
      _extractErrorDetail(response, 'Failed to load session summary.'),
      statusCode: response.statusCode,
    );
  }

  Future<void> deleteSession(String sessionId) async {
    final response = await _authorizedRequest((headers) {
      return _client.delete(_endpoint('/measurements/$sessionId'), headers: headers);
    });
    if (response.statusCode != 200 && response.statusCode != 204) {
      throw ApiServerException(
        _extractErrorDetail(response, 'Failed to delete session.'),
        statusCode: response.statusCode,
      );
    }
  }

  Future<Map<String, dynamic>> syncSessionToCloud(String sessionId) async {
    final response = await _authorizedRequest((headers) {
      return _client.post(_endpoint('/sync/session/$sessionId'), headers: headers);
    });
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    throw ApiServerException(
      _extractErrorDetail(response, 'Cloud synchronization failed.'),
      statusCode: response.statusCode,
    );
  }

  Future<Map<String, dynamic>> checkStatus(String sessionId) async {
    final response = await _authorizedRequest((headers) {
      return _client.get(_endpoint('/measurements/status/$sessionId'), headers: headers);
    });
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    throw ApiServerException(
      _extractErrorDetail(response, 'Failed checking measurement status.'),
      statusCode: response.statusCode,
    );
  }

  Future<DashboardData> getResults(String sessionId) async {
    final response = await _authorizedRequest((headers) {
      return _client.get(_endpoint('/measurements/results/$sessionId'), headers: headers);
    });
    if (response.statusCode == 200) {
      final data = DashboardData.fromJson(jsonDecode(response.body));
      await LocalStorageService.saveSession(data);
      return data;
    }
    throw ApiServerException(
      _extractErrorDetail(response, 'Failed retrieving measurement results.'),
      statusCode: response.statusCode,
    );
  }

  Future<Map<String, dynamic>> compareAllAlgorithms({
    required List<List<double>> rgbSignals,
    double fps = 30.0,
    double? referenceHrBpm,
  }) async {
    final response = await _authorizedRequest((headers) {
      return _client.post(
        _endpoint('/models/compare-all'),
        headers: {...headers, 'Content-Type': 'application/json'},
        body: jsonEncode({
          'rgb_signals': rgbSignals,
          'fps': fps,
          'reference_hr_bpm': referenceHrBpm,
        }),
      );
    });
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    throw ApiServerException(
      _extractErrorDetail(response, 'Algorithm comparison failed.'),
      statusCode: response.statusCode,
    );
  }

  Future<List<dynamic>> getExperiments() async {
    final response = await _authorizedRequest((headers) {
      return _client.get(_endpoint('/models/experiments'), headers: headers);
    });
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as List<dynamic>;
    }
    throw ApiServerException('Failed to fetch model experiments.',
        statusCode: response.statusCode);
  }

  Future<Map<String, dynamic>> getDatasetCompatibility() async {
    final response = await _authorizedRequest((headers) {
      return _client.get(_endpoint('/datasets/compatibility'), headers: headers);
    });
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    throw ApiServerException('Failed to fetch dataset compatibility.',
        statusCode: response.statusCode);
  }

  Future<Map<String, dynamic>> getCohortRecordings() async {
    final response = await _authorizedRequest((headers) {
      return _client.get(_endpoint('/cohort/recordings'), headers: headers);
    });
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    throw ApiServerException('Failed to fetch cohort recordings.',
        statusCode: response.statusCode);
  }

  Future<Map<String, dynamic>> runCohortValidation() async {
    final response = await _authorizedRequest((headers) {
      return _client.post(_endpoint('/cohort/validate-all'), headers: headers);
    });
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    throw ApiServerException(
      _extractErrorDetail(response, 'Cohort validation failed.'),
      statusCode: response.statusCode,
    );
  }
}
