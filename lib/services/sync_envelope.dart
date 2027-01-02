import 'dart:convert';

import '../models/ecard_sync_binding.dart';
import '../models/ids_passkey.dart';
import '../models/third_party_account.dart';

/// Schema version of the cloud-sync blob's plaintext envelope.
///
/// History:
///   v0 — legacy: a bare JSON array of [ThirdPartyAccount.toJson] objects,
///        no envelope. Auto-migrated to v1 on first read.
///   v1 — introduced the `{v, accounts}` envelope. No tombstones; deletions
///        were represented by absence (the "deleted binding resurrects on
///        next pull" bug). Auto-migrated to v2 on first read.
///   v2 — `{v, accounts, tombstones}`. Deletions carry a tombstone
///        so per-platform LWW merge can distinguish "deleted on device A"
///        from "never had it on device A". Per-account `updatedAt` +
///        `deviceId` drive the merge.
///   v3: adds the optional `ecard` binding, which carries the eCard
///        *login parameter* only — cookies, identity pins and keys stay on the
///        device — and keeps top-level fields this build does not know, so a
///        blob written by a newer build survives a round trip through this one.
///   v4: campus accounts use the `ids` platform id and can carry an exportable
///        software Passkey in `raw.credential`. Passkey session cookies stay
///        device-local; bindings and deletions still use `accounts` and `tombstones`.
///
/// Forward-version safety:
///   - Every historical schema (v0..[current]) is normalised up to [current].
///   - When a cloud backup carries `v > current`, its higher [v] is preserved
///     (never downgraded to [current]) so [SyncService] refuses to write back
///     and clobber newer-schema data.
///   - A future breaking schema can also set `minReaderVersion > current`;
///     [SyncService] rejects both reads and writes for such backups and prompts
///     the user to update the app.
///   - Unknown top-level keys, unknown `accounts`/`tombstones` array entries,
///     unparseable `ecard` payloads, and unknown fields inside known records are
///     all preserved verbatim across decode → merge → encode as defense in depth.
class SyncSchema {
  /// Current schema version produced by this build.
  static const int current = 4;

  /// Top-level keys [migrate] understands; everything else is preserved.
  static const Set<String> _knownKeys = {
    'v',
    'minReaderVersion',
    'accounts',
    'tombstones',
    'ecard',
  };

  SyncSchema._();

  static ({
    List<ThirdPartyAccount> accounts,
    List<Map<String, dynamic>> unknownAccounts,
    bool sanitized,
  }) _migrateAccounts(
    List<dynamic> rawAccounts, {
    required bool allowSanitize,
  }) {
    final unknownAccounts = <Map<String, dynamic>>[];
    if (!allowSanitize) {
      final accounts = <ThirdPartyAccount>[];
      for (final rawEntry in rawAccounts.whereType<Map<dynamic, dynamic>>()) {
        final entry = rawEntry.cast<String, dynamic>();
        final parsed = ThirdPartyAccount.tryFromJson(entry);
        if (parsed != null) {
          accounts.add(parsed);
        } else {
          unknownAccounts.add(Map<String, dynamic>.of(entry));
        }
      }
      return (
        accounts: accounts,
        unknownAccounts: unknownAccounts,
        sanitized: false,
      );
    }

    final byPlatform = <ThirdPartyPlatform, ThirdPartyAccount>{};
    var sanitized = false;
    void addCandidate(ThirdPartyAccount candidate) {
      final existing = byPlatform[candidate.platform];
      if (existing != null) {
        sanitized = true;
        if (candidate.platform == ThirdPartyPlatform.ids) {
          final existingPasskey = IdsSyncBinding.fromAccount(existing) != null;
          final candidatePasskey =
              IdsSyncBinding.fromAccount(candidate) != null;
          if (existingPasskey != candidatePasskey) {
            if (candidatePasskey) byPlatform[candidate.platform] = candidate;
            return;
          }
        }
        if (candidate.compareVersionTo(existing) <= 0) return;
      }
      byPlatform[candidate.platform] = candidate;
    }

    for (final rawEntry in rawAccounts.whereType<Map<dynamic, dynamic>>()) {
      final entry = rawEntry.cast<String, dynamic>();
      if (ThirdPartyAccount.isCoercedIdsPasskeyJson(entry)) {
        sanitized = true;
        final recovered = ThirdPartyAccount.tryFromJson({
          ...entry,
          'platform': ThirdPartyPlatform.ids.id,
        });
        if (recovered != null && IdsSyncBinding.fromAccount(recovered) != null) {
          addCandidate(recovered);
        }
        continue;
      }
      final knownPlatform =
          ThirdPartyPlatform.fromId(entry['platform'] as String? ?? '');
      final parsed = ThirdPartyAccount.tryFromJson(entry);
      if (parsed == null) {
        if (knownPlatform == null) {
          unknownAccounts.add(Map<String, dynamic>.of(entry));
        } else {
          sanitized = true;
        }
        continue;
      }
      addCandidate(parsed);
    }
    return (
      accounts: byPlatform.values.toList(),
      unknownAccounts: unknownAccounts,
      sanitized: sanitized,
    );
  }

  /// Migrate a decoded plaintext JSON value to [current] (or preserve its
  /// higher version if it came from a newer build) and return the normalized
  /// envelope. Accepts any historical shape:
  ///   - a [List] (v0 bare array) → wrapped as v1 then migrated
  ///   - a [Map] with `v` → run the migration ladder up to [current]
  /// Returns `null` only if the input is structurally unrecognizable.
  static SyncEnvelope? migrate(dynamic decoded) {
    // v0: bare array of account objects.
    if (decoded is List) {
      final migrated = _migrateAccounts(decoded, allowSanitize: true);
      return SyncEnvelope(
        v: current,
        accounts: migrated.accounts,
        tombstones: const [],
        unknownAccounts: migrated.unknownAccounts,
        sanitized: migrated.sanitized,
      );
    }
    if (decoded is! Map) return null;
    final m = decoded.cast<String, dynamic>();

    final rawV = m['v'];
    if (rawV != null && rawV is! num) return null;
    final sourceVersion = (rawV as num?)?.toInt() ?? 1;

    final rawMinReader = m['minReaderVersion'];
    if (rawMinReader != null && rawMinReader is! num) return null;
    final minReaderVersion = (rawMinReader as num?)?.toInt() ?? 1;

    final normalizedV = [current, sourceVersion, minReaderVersion]
        .reduce((a, b) => a > b ? a : b);

    final unknownTopLevel = <String, dynamic>{
      for (final entry in m.entries)
        if (!_knownKeys.contains(entry.key)) entry.key: entry.value,
    };

    // A future breaking schema declared itself unreadable by this build: skip
    // parsing body fields whose shape may have changed and let SyncService
    // surface a clean "update required" message instead of "corrupted backup".
    if (minReaderVersion > current) {
      return SyncEnvelope(
        v: normalizedV,
        minReaderVersion: minReaderVersion,
        accounts: const [],
        tombstones: const [],
        unknown: unknownTopLevel,
      );
    }

    final rawAccounts =
        m['accounts'] is List ? m['accounts'] as List : const <dynamic>[];
    final migrated = _migrateAccounts(
      rawAccounts,
      allowSanitize: sourceVersion <= current,
    );

    final rawTombs =
        m['tombstones'] is List ? m['tombstones'] as List : const <dynamic>[];
    final tombstones = <SyncTombstone>[];
    final unknownTombstones = <Map<String, dynamic>>[];
    for (final raw in rawTombs.whereType<Map<dynamic, dynamic>>()) {
      final entry = raw.cast<String, dynamic>();
      final parsed = SyncTombstone.tryFromJson(entry);
      if (parsed != null) {
        tombstones.add(parsed);
      } else {
        unknownTombstones.add(Map<String, dynamic>.of(entry));
      }
    }

    final rawEcard = m['ecard'];
    final parsedEcard = EcardSyncBinding.fromJson(rawEcard);
    final unparsedEcard =
        parsedEcard == null && rawEcard != null ? rawEcard : null;

    return SyncEnvelope(
      v: normalizedV,
      minReaderVersion: minReaderVersion,
      accounts: migrated.accounts,
      tombstones: tombstones,
      ecard: parsedEcard,
      unparsedEcard: unparsedEcard,
      unknownAccounts: migrated.unknownAccounts,
      unknownTombstones: unknownTombstones,
      // Anything this build does not interpret belongs to a newer build. Keep
      // it verbatim rather than let this device's write delete it.
      unknown: unknownTopLevel,
      sanitized: migrated.sanitized,
    );
  }
}

/// A record that a platform was deliberately unbound on some device at
/// [deletedAt]. Used by the LWW merge so a deletion on device A is not
/// silently undone when device B (which never had the binding) pushes its
/// older state.
class SyncTombstone {
  final ThirdPartyPlatform platform;
  final DateTime deletedAt;
  final String deviceId;
  final Map<String, dynamic> extraFields;

  static const Set<String> _knownJsonKeys = {
    'platform',
    'deletedAt',
    'deviceId',
  };

  const SyncTombstone({
    required this.platform,
    required this.deletedAt,
    required this.deviceId,
    this.extraFields = const {},
  });

  /// Compare two tombstones by recency (newer wins); tie-break by deviceId
  /// identically to [ThirdPartyAccount.compareVersionTo].
  int compareVersionTo(SyncTombstone other) {
    final c = deletedAt.compareTo(other.deletedAt);
    if (c != 0) return c;
    if (deviceId.isEmpty && other.deviceId.isNotEmpty) return -1;
    if (deviceId.isNotEmpty && other.deviceId.isEmpty) return 1;
    return deviceId.compareTo(other.deviceId);
  }

  Map<String, dynamic> toJson() => {
        ...extraFields,
        'platform': platform.id,
        'deletedAt': deletedAt.toIso8601String(),
        'deviceId': deviceId,
      };

  static SyncTombstone? tryFromJson(Map<String, dynamic> json) {
    final platform = ThirdPartyPlatform.fromId(json['platform'] as String? ?? '');
    if (platform == null) return null;
    final extraFields = <String, dynamic>{
      for (final entry in json.entries)
        if (!_knownJsonKeys.contains(entry.key)) entry.key: entry.value,
    };
    return SyncTombstone(
      platform: platform,
      deletedAt:
          DateTime.tryParse(json['deletedAt'] as String? ?? '') ??
              DateTime.fromMillisecondsSinceEpoch(0),
      deviceId: json['deviceId'] as String? ?? '',
      extraFields: extraFields,
    );
  }

  factory SyncTombstone.fromJson(Map<String, dynamic> json) {
    final parsed = tryFromJson(json);
    if (parsed == null) {
      throw FormatException('Unknown third-party platform: ${json['platform']}');
    }
    return parsed;
  }
}

/// The normalized cloud-sync plaintext: a versioned envelope of accounts +
/// deletion tombstones. At least [SyncSchema.current] after [SyncSchema.migrate]
/// (preserving higher version numbers written by newer builds).
class SyncEnvelope {
  final int v;
  final int minReaderVersion;
  final List<ThirdPartyAccount> accounts;
  final List<SyncTombstone> tombstones;
  final EcardSyncBinding? ecard;

  /// Raw `ecard` JSON preserved when a newer build wrote a format or channel
  /// this build cannot parse, so it is never silently wiped.
  final Object? unparsedEcard;

  /// Raw `accounts` entries whose `platform` id this build does not recognize.
  final List<Map<String, dynamic>> unknownAccounts;

  /// Raw `tombstones` entries whose `platform` id this build does not recognize.
  final List<Map<String, dynamic>> unknownTombstones;

  /// True when this envelope was produced by a newer schema than this build
  /// knows how to write safely.
  bool get isFromNewerSchema => v > SyncSchema.current;

  /// True when a newer build explicitly declared this backup unreadable by
  /// this build's schema version.
  bool get isUnreadableByCurrentSchema => minReaderVersion > SyncSchema.current;

  /// In-memory projection of the standard campus account/deletion records.
  IdsSyncBinding? get ids {
    IdsSyncBinding? binding;
    for (final account in accounts.where(
      (a) => a.platform == ThirdPartyPlatform.ids && a.raw['authMethod'] == 'passkey',
    )) {
      final parsed = IdsSyncBinding.fromAccount(account);
      if (parsed != null) {
        binding = binding?.merge(parsed) ?? parsed;
      }
    }
    for (final tomb in tombstones.where((t) => t.platform == ThirdPartyPlatform.ids)) {
      final deleted = IdsSyncBinding(credential: null, updatedAt: tomb.deletedAt, deviceId: tomb.deviceId);
      binding = binding?.merge(deleted) ?? deleted;
    }
    return binding;
  }

  /// Top-level fields a newer build wrote and this one does not interpret.
  /// Decoded from the cloud blob and written back unchanged: an older build
  /// reading a newer blob can lose the fields it knows, but it must not lose
  /// the ones it does not.
  final Map<String, dynamic> unknown;

  /// True when [SyncSchema.migrate] repaired or dropped a corrupted account
  /// entry (in-memory decode flag only; never serialized).
  final bool sanitized;

  const SyncEnvelope({
    required this.v,
    this.minReaderVersion = 1,
    required this.accounts,
    required this.tombstones,
    this.ecard,
    this.unparsedEcard,
    this.unknownAccounts = const [],
    this.unknownTombstones = const [],
    this.unknown = const {},
    this.sanitized = false,
  });

  String encode() => jsonEncode({
        // Unknown fields first, so a key this build knows can never be shadowed
        // by a stale copy of itself.
        ...unknown,
        'v': v,
        if (minReaderVersion > 1) 'minReaderVersion': minReaderVersion,
        if (ecard != null)
          'ecard': ecard!.toJson()
        else if (unparsedEcard != null)
          'ecard': unparsedEcard,
        'accounts': [
          ...accounts.map((a) => a.toJson()),
          ...unknownAccounts,
        ],
        'tombstones': [
          ...tombstones.map((t) => t.toJson()),
          ...unknownTombstones,
        ],
      });

  static SyncEnvelope? decode(String plaintext) {
    try {
      return SyncSchema.migrate(jsonDecode(plaintext));
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  /// Build an envelope from the local account list, preserving tombstones
  /// the caller already tracks. Accounts with no deviceId/updatedAt are
  /// left as-is — the caller is expected to have touched them.
  factory SyncEnvelope.fromLocal({
    required Iterable<ThirdPartyAccount> accounts,
    required Iterable<SyncTombstone> tombstones,
    EcardSyncBinding? ecard,
    Object? unparsedEcard,
    Iterable<Map<String, dynamic>> unknownAccounts = const [],
    Iterable<Map<String, dynamic>> unknownTombstones = const [],
    Map<String, dynamic> unknown = const {},
  }) {
    return SyncEnvelope(
      v: SyncSchema.current,
      accounts: accounts.toList(),
      tombstones: tombstones.toList(),
      ecard: ecard,
      unparsedEcard: unparsedEcard,
      unknownAccounts: unknownAccounts.toList(),
      unknownTombstones: unknownTombstones.toList(),
      unknown: unknown,
    );
  }

  /// Per-platform LWW merge of this (local) envelope with [remote] (cloud).
  ///
  /// For each platform in [ThirdPartyPlatform.values]:
  ///   - gather all local accounts, remote accounts, local tombstones, and
  ///     remote tombstones for that platform (so duplicate alias records such
  ///     as legacy `cpdaily` + Passkey `ids` resolve by policy/LWW rather than
  ///     array order);
  ///   - pick the newest event across {account.updatedAt, tombstone.deletedAt}
  ///     using [ThirdPartyAccount.compareVersionTo] /
  ///     [SyncTombstone.compareVersionTo] with deviceId tie-break;
  ///   - if a tombstone wins, the platform is absent in the result and the
  ///     tombstone is carried forward;
  ///   - if an account wins, that account is in the result and any older
  ///     tombstone for the platform is dropped.
  ///
  /// Preserves the higher schema version, `minReaderVersion`, unknown top-level
  /// fields, unknown `accounts`/`tombstones` array entries, and unparseable
  /// `ecard` payloads.
  SyncEnvelope mergeWith(SyncEnvelope remote) {
    final mergedAccounts = <ThirdPartyAccount>[];
    final mergedTombstones = <SyncTombstone>[];

    for (final p in ThirdPartyPlatform.values) {
      final localAccs = accounts.where((a) => a.platform == p).toList();
      final remoteAccs = remote.accounts.where((a) => a.platform == p).toList();
      final localTombs = tombstones.where((t) => t.platform == p).toList();
      final remoteTombs = remote.tombstones.where((t) => t.platform == p).toList();

      // Collect candidate events: (kind, version-key, payload).
      // kind 0 = tombstone, kind 1 = account.
      final candidates = <_MergeCandidate>[];
      final allAccs = [...localAccs, ...remoteAccs];
      final hasPasskey = p == ThirdPartyPlatform.ids &&
          allAccs.any((account) => IdsSyncBinding.fromAccount(account) != null);
      for (final acc in allAccs) {
        if (!hasPasskey || IdsSyncBinding.fromAccount(acc) != null) {
          candidates.add(_MergeCandidate(1, acc.deviceId, acc.updatedAt, acc));
        }
      }
      for (final tomb in [...localTombs, ...remoteTombs]) {
        candidates.add(_MergeCandidate(0, tomb.deviceId, tomb.deletedAt, tomb));
      }
      if (candidates.isEmpty) continue;

      candidates.sort((a, b) {
        final c = a.ts.compareTo(b.ts);
        if (c != 0) return c;
        // Empty deviceId loses; else lexicographic.
        final ad = a.deviceId, bd = b.deviceId;
        if (ad.isEmpty && bd.isNotEmpty) return -1;
        if (ad.isNotEmpty && bd.isEmpty) return 1;
        return ad.compareTo(bd);
      });

      // The sort put the newest event last (ts asc, then deviceId asc). The
      // winner is that last element. One policy override: if the newest
      // tombstone shares the winning (ts, deviceId) with an account, prefer
      // the tombstone (err toward not resurrecting a deletion).
      final winner = candidates.last;
      final hasAccount = candidates.any(
        (c) => c.kind == 1 && c.ts == winner.ts && c.deviceId == winner.deviceId,
      );
      final hasTomb = candidates.any(
        (c) =>
            c.kind == 0 && c.ts == winner.ts && c.deviceId == winner.deviceId,
      );
      if (winner.kind == 1 && hasTomb) {
        // Account won the sort but a tombstone shares its version key →
        // the tombstone wins by policy.
        final tomb = candidates.firstWhere(
          (c) =>
              c.kind == 0 &&
              c.ts == winner.ts &&
              c.deviceId == winner.deviceId,
        );
        mergedTombstones.add(tomb.payload as SyncTombstone);
      } else if (winner.kind == 0) {
        mergedTombstones.add(winner.payload as SyncTombstone);
      } else {
        mergedAccounts.add(winner.payload as ThirdPartyAccount);
      }
      // hasAccount is tracked for the policy check above; no further use.
      assert(hasAccount || winner.kind == 0);
    }

    final mergedEcard = ecard?.merge(remote.ecard) ?? remote.ecard;
    final mergedV = v >= remote.v ? v : remote.v;
    final mergedMinReader = minReaderVersion >= remote.minReaderVersion
        ? minReaderVersion
        : remote.minReaderVersion;

    return SyncEnvelope(
      v: mergedV >= SyncSchema.current ? mergedV : SyncSchema.current,
      minReaderVersion: mergedMinReader,
      accounts: mergedAccounts,
      tombstones: mergedTombstones,
      ecard: mergedEcard,
      unparsedEcard:
          mergedEcard == null ? (remote.unparsedEcard ?? unparsedEcard) : null,
      unknownAccounts: _mergeUnknownEntries(
        unknownAccounts,
        remote.unknownAccounts,
      ),
      unknownTombstones: _mergeUnknownEntries(
        unknownTombstones,
        remote.unknownTombstones,
      ),
      // The cloud is the shared copy, so a newer build's field outranks the
      // local duplicate of it; either way it survives the merge.
      unknown: {...unknown, ...remote.unknown},
    );
  }

  static List<Map<String, dynamic>> _mergeUnknownEntries(
    List<Map<String, dynamic>> local,
    List<Map<String, dynamic>> remote,
  ) {
    if (local.isEmpty) return List<Map<String, dynamic>>.of(remote);
    if (remote.isEmpty) return List<Map<String, dynamic>>.of(local);
    final remotePlatforms = remote
        .map((e) => e['platform'])
        .whereType<String>()
        .where((p) => p.isNotEmpty)
        .toSet();
    final remoteEncoded = remote.map(jsonEncode).toSet();
    return <Map<String, dynamic>>[
      for (final entry in local)
        if ((entry['platform'] is String &&
                (entry['platform'] as String).isNotEmpty)
            ? !remotePlatforms.contains(entry['platform'])
            : !remoteEncoded.contains(jsonEncode(entry)))
          entry,
      ...remote,
    ];
  }
}

class _MergeCandidate {
  final int kind; // 0 = tombstone, 1 = account
  final String deviceId;
  final DateTime ts;
  final Object payload;
  _MergeCandidate(this.kind, this.deviceId, this.ts, this.payload);
}
