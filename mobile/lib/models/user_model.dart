class UserProfile {
  final String id;
  final String email;
  final String? fullName;
  final String pseudonymId;
  final String role;
  final bool consentAccepted;
  final bool isActive;
  final String? createdAt;

  UserProfile({
    required this.id,
    required this.email,
    this.fullName,
    required this.pseudonymId,
    required this.role,
    required this.consentAccepted,
    required this.isActive,
    this.createdAt,
  });

  String get displayName =>
      (fullName != null && fullName!.trim().isNotEmpty) ? fullName!.trim() : email;

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    return UserProfile(
      id: (json['id'] ?? '').toString(),
      email: (json['email'] ?? '').toString(),
      fullName: json['full_name']?.toString(),
      pseudonymId: (json['pseudonym_id'] ?? '').toString(),
      role: (json['role'] ?? 'researcher').toString(),
      consentAccepted: json['consent_accepted'] == true,
      isActive: json['is_active'] != false,
      createdAt: json['created_at']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'email': email,
      'full_name': fullName,
      'pseudonym_id': pseudonymId,
      'role': role,
      'consent_accepted': consentAccepted,
      'is_active': isActive,
      'created_at': createdAt,
    };
  }
}

class DeviceSessionInfo {
  final String id;
  final String deviceId;
  final String? deviceName;
  final String? platform;
  final String createdAt;
  final String? lastUsedAt;
  final String expiresAt;
  final bool isRevoked;

  DeviceSessionInfo({
    required this.id,
    required this.deviceId,
    this.deviceName,
    this.platform,
    required this.createdAt,
    this.lastUsedAt,
    required this.expiresAt,
    required this.isRevoked,
  });

  factory DeviceSessionInfo.fromJson(Map<String, dynamic> json) {
    return DeviceSessionInfo(
      id: (json['id'] ?? '').toString(),
      deviceId: (json['device_id'] ?? '').toString(),
      deviceName: json['device_name']?.toString(),
      platform: json['platform']?.toString(),
      createdAt: (json['created_at'] ?? '').toString(),
      lastUsedAt: json['last_used_at']?.toString(),
      expiresAt: (json['expires_at'] ?? '').toString(),
      isRevoked: json['is_revoked'] == true,
    );
  }
}
