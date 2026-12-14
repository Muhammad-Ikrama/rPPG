import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;

class HealthCheckResult {
  final bool isHealthy;
  final String message;
  final int? latencyMs;

  HealthCheckResult({
    required this.isHealthy,
    required this.message,
    this.latencyMs,
  });
}

class ApiConfig {
  /// Environment mode: 'development', 'staging', or 'production'
  /// Pass via: --dart-define=RPPG_ENV=production
  static const String appEnvironment =
      String.fromEnvironment('RPPG_ENV', defaultValue: 'development');

  /// Compile-time base URL overrides:
  /// flutter build apk --dart-define=RPPG_ENV=production --dart-define=RPPG_API_URL=https://...
  static const String envOverrideUrl =
      String.fromEnvironment('RPPG_API_URL', defaultValue: '');
  static const String stagingOverrideUrl =
      String.fromEnvironment('RPPG_STAGING_URL', defaultValue: '');
  static const String prodOverrideUrl =
      String.fromEnvironment('RPPG_PROD_URL', defaultValue: '');

  static const String defaultCloudBackendUrl = 'https://rppg-backend.onrender.com';
  static const String physicalDeviceHintUrl = 'https://your-cloud-tunnel.trycloudflare.com';
  static const String productionPlaceholderUrl = defaultCloudBackendUrl;
  static const String emulatorUrl = 'http://10.0.2.2:8000';
  static const String localDevUrl = 'http://127.0.0.1:8000';

  static String get defaultUrl {
    if (envOverrideUrl.isNotEmpty) {
      return normalizeUrl(envOverrideUrl);
    }
    if (appEnvironment == 'production' && prodOverrideUrl.isNotEmpty) {
      return normalizeUrl(prodOverrideUrl);
    }
    if (appEnvironment == 'staging' && stagingOverrideUrl.isNotEmpty) {
      return normalizeUrl(stagingOverrideUrl);
    }
    return defaultCloudBackendUrl;
  }

  static bool isLocalhostOrLoopback(String raw) {
    final lower = raw.toLowerCase();
    return lower.contains('localhost') ||
        lower.contains('127.0.0.1') ||
        lower.contains('10.0.2.2');
  }

  static String normalizeUrl(String raw) {
    return raw.trim().replaceAll(RegExp(r'/+$'), '');
  }

  static bool isValidBaseUrl(String raw) {
    final normalized = normalizeUrl(raw);
    final uri = Uri.tryParse(normalized);
    if (uri == null) return false;
    return (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;
  }

  /// Probe a server's /health endpoint with clear diagnostic feedback.
  static Future<HealthCheckResult> checkHealthDetailed(
    String baseUrl, {
    http.Client? client,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final sanitized = normalizeUrl(baseUrl);
    if (!isValidBaseUrl(sanitized)) {
      return HealthCheckResult(
        isHealthy: false,
        message: 'Invalid URL format. Include http:// or https:// and host.',
      );
    }

    final httpClient = client ?? http.Client();
    final ownsClient = client == null;
    final sw = Stopwatch()..start();

    try {
      final uri = Uri.parse('$sanitized/health');
      final res = await httpClient.get(uri).timeout(timeout);
      sw.stop();
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        if (body is Map<String, dynamic> && body['status'] == 'HEALTHY') {
          return HealthCheckResult(
            isHealthy: true,
            message: 'Backend healthy (${sw.elapsedMilliseconds} ms)',
            latencyMs: sw.elapsedMilliseconds,
          );
        }
      }
      return HealthCheckResult(
        isHealthy: false,
        message: 'Server responded with HTTP ${res.statusCode}',
        latencyMs: sw.elapsedMilliseconds,
      );
    } on TimeoutException {
      if (Platform.isAndroid && sanitized.contains('10.0.2.2')) {
        return HealthCheckResult(
          isHealthy: false,
          message: '10.0.2.2 timed out. If running on a physical phone, use Wi-Fi IP ($physicalDeviceHintUrl).',
        );
      }
      return HealthCheckResult(
        isHealthy: false,
        message: 'Connection timed out. Check backend server and Wi-Fi network.',
      );
    } on SocketException catch (e) {
      if (Platform.isAndroid && (sanitized.contains('localhost') || sanitized.contains('127.0.0.1'))) {
        return HealthCheckResult(
          isHealthy: false,
          message: "On Android, 'localhost' is the phone itself. Use PC Wi-Fi IP ($physicalDeviceHintUrl) or run 'adb reverse tcp:8000 tcp:8000'.",
        );
      }
      return HealthCheckResult(
        isHealthy: false,
        message: 'Network unreachable (${e.message}). Verify server IP and port 8000.',
      );
    } catch (e) {
      return HealthCheckResult(
        isHealthy: false,
        message: 'Connection check failed: $e',
      );
    } finally {
      if (ownsClient) {
        httpClient.close();
      }
    }
  }

  static Future<bool> checkHealth(String baseUrl, {http.Client? client}) async {
    final result = await checkHealthDetailed(baseUrl, client: client);
    return result.isHealthy;
  }
}
