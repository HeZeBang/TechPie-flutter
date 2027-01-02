enum ThirdPartyPlatform {
  gradescope,
  hydro,
  ids;

  /// Stable id used for storage keys and cloud-sync payloads.
  String get id => name;
  String get label => switch (this) {
        ThirdPartyPlatform.gradescope => 'Gradescope',
        ThirdPartyPlatform.hydro => 'Hydro',
        ThirdPartyPlatform.ids => 'IDS',
      };

  /// Published campus-account ids remain readable for the Passkey upgrade.
  static ThirdPartyPlatform? fromId(String id) {
    return switch (id) {
      'gradescope' => ThirdPartyPlatform.gradescope,
      'hydro' => ThirdPartyPlatform.hydro,
      'ids' || 'cpdaily' || 'egate' => ThirdPartyPlatform.ids,
      _ => null,
    };
  }
}

class ThirdPartyAccount {
  final ThirdPartyPlatform platform;
  final String account;
  final String? sid;
  final String? name;
  final String? email;
  final String token;
  final int? expire;
  final Map<String, dynamic> raw;
  final String? hydroOrigin;
  final List<String>? hydroDomains;
  final DateTime boundAt;
  // Auto-renew config. When [autoRenew] is true the password is also
  // persisted (in the same secure-storage entry) so the app can silently
  // re-authenticate when the token nears expiry.
  final bool autoRenew;
  final String? password;

  /// Wall-clock timestamp of the most recent local mutation of this account
  /// (bind / rebind / renew / raw update). Used by the cloud-sync merge to do
  /// per-account last-writer-wins with [deviceId] as a deterministic
  /// tie-breaker. Defaults to [boundAt] for accounts created before this
  /// field existed (back-compat: treated as "ancient" so any newer write
  /// wins).
  final DateTime updatedAt;

  /// Stable id of the device that produced the current [updatedAt] bump. Used
  /// as the LWW tie-breaker so two devices with skewed clocks still converge
  /// deterministically. Empty for legacy accounts; newer devices always win
  /// against an empty deviceId.
  final String deviceId;

  /// Top-level JSON keys written by a newer build that this build does not
  /// interpret. Preserved across decode/encode so round-tripping never drops
  /// future fields.
  final Map<String, dynamic> extraFields;

  static const Set<String> _knownJsonKeys = {
    'platform',
    'account',
    'sid',
    'name',
    'email',
    'token',
    'expire',
    'raw',
    'hydroOrigin',
    'hydroDomains',
    'boundAt',
    'autoRenew',
    'password',
    'updatedAt',
    'deviceId',
  };

  const ThirdPartyAccount({
    required this.platform,
    required this.account,
    this.sid,
    this.name,
    this.email,
    required this.token,
    this.expire,
    this.raw = const {},
    this.hydroOrigin,
    this.hydroDomains,
    required this.boundAt,
    this.autoRenew = false,
    this.password,
    DateTime? updatedAt,
    String? deviceId,
    this.extraFields = const {},
  })  : updatedAt = updatedAt ?? boundAt,
        deviceId = deviceId ?? '';

  DateTime? get expireAt => expire == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(expire! * 1000);

  bool get isExpired => expireAt != null && DateTime.now().isAfter(expireAt!);

  String get displayName {
    if (name != null && name!.isNotEmpty) return name!;
    return account;
  }

  /// Old upgrade records can contain an opaque UUID in sid. Only expose a
  /// school ID, never that UUID or a phone number.
  String get idsStudentId {
    if (platform != ThirdPartyPlatform.ids) return '';
    for (final value in [raw['studentId'], raw['openId'], account, sid]) {
      final id = idsSchoolId(value);
      if (id.isNotEmpty) return id;
    }
    return '';
  }

  static String idsSchoolId(Object? value) {
    if (value is! String) return '';
    final id = value.trim();
    return RegExp(r'^\d+$').hasMatch(id) &&
            !RegExp(r'^1[3-9]\d{9}$').hasMatch(id)
        ? id
        : '';
  }

  /// Comparison key for LWW merge: newer [updatedAt] wins; on a tie the
  /// lexicographically-larger [deviceId] wins (deterministic, total order).
  /// An empty deviceId is treated as oldest of all so legacy data loses to
  /// any real device write.
  int compareVersionTo(ThirdPartyAccount other) {
    final c = updatedAt.compareTo(other.updatedAt);
    if (c != 0) return c;
    // Empty deviceId always loses.
    if (deviceId.isEmpty && other.deviceId.isNotEmpty) return -1;
    if (deviceId.isNotEmpty && other.deviceId.isEmpty) return 1;
    return deviceId.compareTo(other.deviceId);
  }

  Map<String, dynamic> toJson() => {
        ...extraFields,
        'platform': platform.id,
        'account': account,
        if (sid != null) 'sid': sid,
        if (name != null) 'name': name,
        if (email != null) 'email': email,
        'token': token,
        if (expire != null) 'expire': expire,
        'raw': raw,
        if (hydroOrigin != null) 'hydroOrigin': hydroOrigin,
        if (hydroDomains != null) 'hydroDomains': hydroDomains,
        'boundAt': boundAt.toIso8601String(),
        'autoRenew': autoRenew,
        if (password != null) 'password': password,
        'updatedAt': updatedAt.toIso8601String(),
        'deviceId': deviceId,
      };

  /// True when [raw] carries IDS software-Passkey fields that must never live
  /// on a non-IDS binding (e.g. records coerced by pre-#301 fallback parsing).
  static bool hasIdsPasskeyMaterial(Map<String, dynamic> raw) =>
      raw['authMethod'] == 'passkey' ||
      raw.containsKey('idsCredentialId') ||
      raw.containsKey('credential');

  /// True when a raw JSON account entry was coerced onto a non-IDS platform by
  /// an older build's `fromJson` fallback while still holding an IDS Passkey.
  static bool isCoercedIdsPasskeyJson(Map<String, dynamic> json) {
    final platform =
        ThirdPartyPlatform.fromId(json['platform'] as String? ?? '');
    if (platform == null || platform == ThirdPartyPlatform.ids) return false;
    final raw = json['raw'];
    return raw is Map &&
        raw['authMethod'] == 'passkey' &&
        raw['credential'] is Map;
  }

  static ThirdPartyAccount? tryFromJson(Map<String, dynamic> json) {
    final platform = ThirdPartyPlatform.fromId(json['platform'] as String? ?? '');
    if (platform == null) return null;
    final token = json['token'] as String? ?? '';
    final raw = (json['raw'] as Map?)?.cast<String, dynamic>() ?? const {};
    final autoRenew = json['autoRenew'] as bool? ?? false;
    final password = json['password'] as String?;
    if (platform != ThirdPartyPlatform.ids) {
      if (hasIdsPasskeyMaterial(raw)) return null;
      if (token.trim().isEmpty &&
          !(autoRenew && (password?.isNotEmpty ?? false))) {
        return null;
      }
    }
    final boundAt =
        DateTime.tryParse(json['boundAt'] as String? ?? '') ?? DateTime.now();
    final extraFields = <String, dynamic>{
      for (final entry in json.entries)
        if (!_knownJsonKeys.contains(entry.key)) entry.key: entry.value,
    };
    return ThirdPartyAccount(
      platform: platform,
      account: json['account'] as String? ?? '',
      sid: json['sid'] as String?,
      name: json['name'] as String?,
      email: json['email'] as String?,
      token: token,
      expire: (json['expire'] as num?)?.toInt(),
      raw: raw,
      hydroOrigin: json['hydroOrigin'] as String?,
      hydroDomains:
          (json['hydroDomains'] as List?)?.map((e) => e as String).toList(),
      boundAt: boundAt,
      autoRenew: autoRenew,
      password: password,
      // Back-compat: pre-v2 blobs had no updatedAt/deviceId. Fall back to
      // boundAt / empty so they merge as "older than any real write".
      updatedAt:
          DateTime.tryParse(json['updatedAt'] as String? ?? '') ?? boundAt,
      deviceId: json['deviceId'] as String? ?? '',
      extraFields: extraFields,
    );
  }

  factory ThirdPartyAccount.fromJson(Map<String, dynamic> json) {
    final parsed = tryFromJson(json);
    if (parsed == null) {
      throw FormatException('Unknown third-party platform: ${json['platform']}');
    }
    return parsed;
  }

  ThirdPartyAccount copyWith({
    String? token,
    int? expire,
    String? sid,
    String? name,
    String? email,
    Map<String, dynamic>? raw,
    String? hydroOrigin,
    List<String>? hydroDomains,
    bool? autoRenew,
    String? password,
    DateTime? updatedAt,
    String? deviceId,
    Map<String, dynamic>? extraFields,
  }) {
    return ThirdPartyAccount(
      platform: platform,
      account: account,
      sid: sid ?? this.sid,
      name: name ?? this.name,
      email: email ?? this.email,
      token: token ?? this.token,
      expire: expire ?? this.expire,
      raw: raw ?? this.raw,
      hydroOrigin: hydroOrigin ?? this.hydroOrigin,
      hydroDomains: hydroDomains ?? this.hydroDomains,
      boundAt: boundAt,
      autoRenew: autoRenew ?? this.autoRenew,
      password: password ?? this.password,
      updatedAt: updatedAt ?? this.updatedAt,
      deviceId: deviceId ?? this.deviceId,
      extraFields: extraFields ?? this.extraFields,
    );
  }
}
