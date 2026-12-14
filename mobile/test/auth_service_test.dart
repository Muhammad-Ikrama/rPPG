import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:rppg_vital_signs/providers/measurement_provider.dart';
import 'package:rppg_vital_signs/services/api_service.dart';
import 'package:rppg_vital_signs/services/secure_auth_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Map<String, dynamic> _sampleUserJson({String email = 'researcher@fyp.edu'}) => {
        'id': 'user-uuid-001',
        'email': email,
        'full_name': 'Dr. Researcher',
        'pseudonym_id': 'SUBJ-001',
        'role': 'researcher',
        'consent_accepted': true,
        'is_active': true,
        'created_at': '2026-11-10T10:00:00Z',
      };

  test('Successful API login stores tokens securely and syncs history', () async {
    final store = InMemoryAuthStorage();
    final mockClient = MockClient((request) async {
      if (request.url.path == '/api/v1/auth/login') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['email'], 'researcher@fyp.edu');
        expect(body['password'], 'StrongPassword123!');
        expect(body['device_id'], isNotEmpty);
        return http.Response(
          jsonEncode({
            'access_token': 'jwt.access.001',
            'refresh_token': 'refresh.tok.001',
            'expires_in': 3600,
            'token_type': 'bearer',
            'device_id': body['device_id'],
            'user': _sampleUserJson(),
          }),
          200,
        );
      }
      if (request.url.path == '/api/v1/measurements/history') {
        expect(request.headers['Authorization'], 'Bearer jwt.access.001');
        return http.Response(
          jsonEncode({
            'total_count': 1,
            'sessions': [
              {
                'id': 'sess-123',
                'created_at': '2026-11-10T10:05:00Z',
                'duration_sec': 15.0,
                'status': 'COMPLETED',
                'hr_bpm': 72.5,
                'sqi_status': 'EXCELLENT',
              }
            ],
          }),
          200,
        );
      }
      return http.Response('Not found', 404);
    });

    final api = ApiService(
      client: mockClient,
      tokenStore: store,
      initialBaseUrl: 'http://10.0.2.2:8000',
    );
    final provider = MeasurementProvider(apiService: api);

    final ok = await provider.login('researcher@fyp.edu', 'StrongPassword123!');
    expect(ok, isTrue);
    expect(provider.isAuthenticated, isTrue);
    expect(provider.currentUser?.email, 'researcher@fyp.edu');
    expect(provider.history.length, 1);
    expect(provider.history.first.id, 'sess-123');

    // Verify secure storage persistence
    expect(await store.read(AuthSessionStorage.keyAccessToken), 'jwt.access.001');
    expect(await store.read(AuthSessionStorage.keyRefreshToken), 'refresh.tok.001');
    expect(await store.read(AuthSessionStorage.keyDeviceId), isNotEmpty);
  });

  test('Invalid credentials throw ApiAuthException and clear auth state', () async {
    final store = InMemoryAuthStorage();
    final mockClient = MockClient((request) async {
      return http.Response(jsonEncode({'detail': 'Invalid email or password'}), 401);
    });

    final provider = MeasurementProvider(
      apiService: ApiService(
        client: mockClient,
        tokenStore: store,
        initialBaseUrl: 'http://10.0.2.2:8000',
      ),
    );

    final ok = await provider.login('researcher@fyp.edu', 'WrongPass');
    expect(ok, isFalse);
    expect(provider.isAuthenticated, isFalse);
    expect(provider.isNetworkError, isFalse);
    expect(provider.errorMessage, contains('Invalid email or password'));
  });

  test('Failed login due to server 500 error reports server error', () async {
    final store = InMemoryAuthStorage();
    final mockClient = MockClient((request) async {
      return http.Response(jsonEncode({'detail': 'Internal database fault'}), 500);
    });

    final provider = MeasurementProvider(
      apiService: ApiService(
        client: mockClient,
        tokenStore: store,
        initialBaseUrl: 'http://10.0.2.2:8000',
      ),
    );

    final ok = await provider.login('researcher@fyp.edu', 'StrongPassword123!');
    expect(ok, isFalse);
    expect(provider.errorMessage, contains('Internal database fault'));
  });

  test('Session restoration verifies stored token and auto-refreshes expired JWT', () async {
    final store = InMemoryAuthStorage();
    await store.write('rppg_access_token', 'expired.jwt.token');
    await store.write('rppg_refresh_token', 'valid.refresh.token');
    await store.write('rppg_device_id', 'device-A');
    await store.write('rppg_user_profile_json', jsonEncode(_sampleUserJson()));

    var meCallCount = 0;
    final mockClient = MockClient((request) async {
      if (request.url.path == '/api/v1/auth/me') {
        meCallCount++;
        if (request.headers['Authorization'] == 'Bearer expired.jwt.token') {
          return http.Response(
            jsonEncode({'detail': 'Access token expired'}),
            401,
            headers: {'x-token-status': 'EXPIRED'},
          );
        }
        if (request.headers['Authorization'] == 'Bearer rotated.jwt.token') {
          return http.Response(jsonEncode(_sampleUserJson()), 200);
        }
      }
      if (request.url.path == '/api/v1/auth/refresh') {
        return http.Response(
          jsonEncode({
            'access_token': 'rotated.jwt.token',
            'refresh_token': 'rotated.refresh.token',
            'expires_in': 3600,
            'token_type': 'bearer',
            'device_id': 'device-A',
            'user': _sampleUserJson(),
          }),
          200,
        );
      }
      return http.Response('Not found', 404);
    });

    final api = ApiService(
      client: mockClient,
      tokenStore: store,
      initialBaseUrl: 'http://10.0.2.2:8000',
    );
    final result = await api.restoreSession();

    expect(meCallCount, 2);
    expect(result.isAuthenticated, isTrue);
    expect(result.isOfflineDegraded, isFalse);
    expect(await store.read('rppg_access_token'), 'rotated.jwt.token');
    expect(await store.read('rppg_refresh_token'), 'rotated.refresh.token');
  });

  test('Expired token with revoked refresh wipes secure tokens cleanly', () async {
    final store = InMemoryAuthStorage();
    await store.write('rppg_access_token', 'expired.jwt');
    await store.write('rppg_refresh_token', 'revoked.refresh');
    await store.write('rppg_device_id', 'device-A');

    final mockClient = MockClient((request) async {
      return http.Response(
        jsonEncode({'detail': 'Refresh token revoked'}),
        401,
        headers: {'x-token-status': 'EXPIRED'},
      );
    });

    final api = ApiService(
      client: mockClient,
      tokenStore: store,
      initialBaseUrl: 'http://10.0.2.2:8000',
    );
    final result = await api.restoreSession();

    expect(result.isAuthenticated, isFalse);
    expect(await store.read('rppg_access_token'), isNull);
    expect(await store.read('rppg_refresh_token'), isNull);
    expect(await store.read('rppg_device_id'), 'device-A');
  });

  test('Server unavailable (SocketException) & disconnected (TimeoutException) set network error flag', () async {
    final store = InMemoryAuthStorage();

    final socketApi = ApiService(
      client: MockClient((_) async => throw const SocketException('Connection refused')),
      tokenStore: store,
      initialBaseUrl: 'http://192.168.1.50:8000',
    );
    final p1 = MeasurementProvider(apiService: socketApi);
    final ok1 = await p1.login('researcher@fyp.edu', 'StrongPassword123!');
    expect(ok1, isFalse);
    expect(p1.isNetworkError, isTrue);
    expect(p1.errorMessage, contains('Cannot reach backend server'));

    final timeoutApi = ApiService(
      client: MockClient((_) async => throw TimeoutException('Timed out')),
      tokenStore: store,
      initialBaseUrl: 'http://192.168.1.50:8000',
    );
    final p2 = MeasurementProvider(apiService: timeoutApi);
    final ok2 = await p2.login('researcher@fyp.edu', 'StrongPassword123!');
    expect(ok2, isFalse);
    expect(p2.isNetworkError, isTrue);
    expect(p2.errorMessage, contains('timed out'));
  });

  test('Multi-device login: Device A & Device B authenticate with distinct device IDs and access same account records', () async {
    final storeA = InMemoryAuthStorage();
    final storeB = InMemoryAuthStorage();

    final activeDeviceIds = <String>{};
    final sharedHistory = [
      {
        'id': 'shared-session-001',
        'created_at': '2026-11-10T12:00:00Z',
        'duration_sec': 15.0,
        'status': 'COMPLETED',
        'hr_bpm': 74.0,
        'sqi_status': 'GOOD',
      }
    ];

    final sharedBackendMock = MockClient((request) async {
      if (request.url.path == '/api/v1/auth/login') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final devId = body['device_id'] as String;
        activeDeviceIds.add(devId);
        return http.Response(
          jsonEncode({
            'access_token': 'jwt-for-$devId',
            'refresh_token': 'ref-for-$devId',
            'expires_in': 3600,
            'token_type': 'bearer',
            'device_id': devId,
            'user': _sampleUserJson(),
          }),
          200,
        );
      }
      if (request.url.path == '/api/v1/measurements/history') {
        return http.Response(
          jsonEncode({'total_count': sharedHistory.length, 'sessions': sharedHistory}),
          200,
        );
      }
      return http.Response('Not found', 404);
    });

    final deviceA = MeasurementProvider(
      apiService: ApiService(
        client: sharedBackendMock,
        tokenStore: storeA,
        initialBaseUrl: 'http://192.168.1.100:8000',
      ),
    );
    final deviceB = MeasurementProvider(
      apiService: ApiService(
        client: sharedBackendMock,
        tokenStore: storeB,
        initialBaseUrl: 'http://192.168.1.100:8000',
      ),
    );

    expect(await deviceA.login('researcher@fyp.edu', 'StrongPassword123!'), isTrue);
    expect(await deviceB.login('researcher@fyp.edu', 'StrongPassword123!'), isTrue);

    expect(activeDeviceIds.length, 2);
    expect(deviceA.currentUser?.id, deviceB.currentUser?.id);
    expect(deviceA.history.first.id, 'shared-session-001');
    expect(deviceB.history.first.id, 'shared-session-001');
  });
}
