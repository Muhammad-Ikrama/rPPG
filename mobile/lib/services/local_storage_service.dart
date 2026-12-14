import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/vital_sign.dart';

/// Represents a recorded research session queued locally for synchronization
/// when internet or backend connectivity is temporarily unavailable.
class PendingUploadItem {
  final String clientSessionId;
  final String videoPath;
  final String? subjectId;
  final String experimentalCondition;
  final String ambientLighting;
  final String privacyMode;
  final bool consentVerified;
  final String createdAt;
  final int retryCount;
  final String? lastError;

  PendingUploadItem({
    required this.clientSessionId,
    required this.videoPath,
    this.subjectId,
    this.experimentalCondition = 'Normal Resting',
    this.ambientLighting = 'Standard Indoor',
    this.privacyMode = 'background_blur',
    this.consentVerified = true,
    required this.createdAt,
    this.retryCount = 0,
    this.lastError,
  });

  factory PendingUploadItem.fromJson(Map<String, dynamic> json) {
    return PendingUploadItem(
      clientSessionId: json['client_session_id'] ?? '',
      videoPath: json['video_path'] ?? '',
      subjectId: json['subject_id'],
      experimentalCondition: json['experimental_condition'] ?? 'Normal Resting',
      ambientLighting: json['ambient_lighting'] ?? 'Standard Indoor',
      privacyMode: json['privacy_mode'] ?? 'background_blur',
      consentVerified: json['consent_verified'] ?? true,
      createdAt: json['created_at'] ?? DateTime.now().toIso8601String(),
      retryCount: json['retry_count'] ?? 0,
      lastError: json['last_error'],
    );
  }

  Map<String, dynamic> toJson() => {
        'client_session_id': clientSessionId,
        'video_path': videoPath,
        'subject_id': subjectId,
        'experimental_condition': experimentalCondition,
        'ambient_lighting': ambientLighting,
        'privacy_mode': privacyMode,
        'consent_verified': consentVerified,
        'created_at': createdAt,
        'retry_count': retryCount,
        'last_error': lastError,
      };
}

/// Non-sensitive offline measurement cache & upload queue (never stores passwords or handles auth).
class LocalStorageService {
  static const String _keyHistoryCache = 'rppg_cached_sessions_v1';
  static const String _keyPendingUploads = 'rppg_pending_upload_queue_v1';
  static const String _keyOperatingMode = 'rppg_operating_mode_v2';
  static const String _keyCloudServerUrl = 'rppg_cloud_server_url_v2';

  /// Operating mode: 'standalone' (Default 100% on-device) or 'cloud'
  static Future<String> getOperatingMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyOperatingMode) ?? 'standalone';
  }

  static Future<void> setOperatingMode(String mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyOperatingMode, mode);
  }

  /// Persistent Cloud HTTPS server URL (e.g. https://xxx.onrender.com or Cloudflare/ngrok tunnel)
  static Future<String?> getCloudServerUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyCloudServerUrl);
  }

  static Future<void> setCloudServerUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyCloudServerUrl, url.trim());
  }

  static Future<void> saveSession(DashboardData data) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyHistoryCache);
    final List<dynamic> list = raw != null ? jsonDecode(raw) : [];

    final item = {
      'id': data.sessionId,
      'created_at': data.timestamp,
      'duration_sec': 15.0,
      'status': 'COMPLETED',
      'hr_bpm': data.heartRate.value,
      'rr_brpm': data.respiratoryRate.value,
      'spo2_percent': data.oxygenSaturation.value,
      'sbp_mmhg': data.bloodPressureSbp.value,
      'dbp_mmhg': data.bloodPressureDbp.value,
      'sqi_status': data.signalQualityStatus,
    };

    list.removeWhere((e) => e is Map && e['id'] == data.sessionId);
    list.insert(0, item);
    if (list.length > 50) list.removeRange(50, list.length);

    await prefs.setString(_keyHistoryCache, jsonEncode(list));
  }

  static Future<List<SessionListItem>> getCachedHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyHistoryCache);
    if (raw == null || raw.isEmpty) {
      return [];
    }
    final List<dynamic> list = jsonDecode(raw);
    return list.map((e) => SessionListItem.fromJson(e)).toList();
  }

  static Future<void> clearCache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyHistoryCache);
  }

  static Future<void> enqueuePendingUpload(PendingUploadItem item) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyPendingUploads);
    final List<dynamic> list = raw != null ? jsonDecode(raw) : [];
    list.removeWhere(
      (e) => e is Map && e['client_session_id'] == item.clientSessionId,
    );
    list.add(item.toJson());
    await prefs.setString(_keyPendingUploads, jsonEncode(list));
  }

  static Future<List<PendingUploadItem>> getPendingUploads() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyPendingUploads);
    if (raw == null || raw.isEmpty) {
      return [];
    }
    final List<dynamic> list = jsonDecode(raw);
    return list
        .whereType<Map<String, dynamic>>()
        .map(PendingUploadItem.fromJson)
        .toList();
  }

  static Future<void> removePendingUpload(String clientSessionId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyPendingUploads);
    if (raw == null || raw.isEmpty) return;
    final List<dynamic> list = jsonDecode(raw);
    list.removeWhere(
      (e) => e is Map && e['client_session_id'] == clientSessionId,
    );
    await prefs.setString(_keyPendingUploads, jsonEncode(list));
  }

  static Future<void> updatePendingUploadError(
    String clientSessionId,
    String errorMsg,
  ) async {
    final items = await getPendingUploads();
    final updated = items.map((item) {
      if (item.clientSessionId == clientSessionId) {
        return PendingUploadItem(
          clientSessionId: item.clientSessionId,
          videoPath: item.videoPath,
          subjectId: item.subjectId,
          experimentalCondition: item.experimentalCondition,
          ambientLighting: item.ambientLighting,
          privacyMode: item.privacyMode,
          consentVerified: item.consentVerified,
          createdAt: item.createdAt,
          retryCount: item.retryCount + 1,
          lastError: errorMsg,
        );
      }
      return item;
    }).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _keyPendingUploads,
      jsonEncode(updated.map((e) => e.toJson()).toList()),
    );
  }
}
