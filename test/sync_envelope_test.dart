import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:techpie/models/ids_passkey.dart';
import 'package:techpie/models/third_party_account.dart';
import 'package:techpie/services/sync_envelope.dart';

ThirdPartyAccount _acc({
  required ThirdPartyPlatform platform,
  String token = 't',
  DateTime? updatedAt,
  String deviceId = '',
  DateTime? boundAt,
}) {
  final b = boundAt ?? DateTime.utc(2026);
  return ThirdPartyAccount(
    platform: platform,
    account: 'a',
    token: token,
    boundAt: b,
    updatedAt: updatedAt ?? b,
    deviceId: deviceId,
  );
}

void main() {
  group('SyncSchema.migrate', () {
    test('v0 bare array is wrapped into the current envelope', () {
      final v0 = jsonEncode([
        {'platform': 'gradescope', 'account': 'a', 'token': 't1'},
      ]);
      final env = SyncEnvelope.decode(v0);
      expect(env, isNotNull);
      expect(env!.v, SyncSchema.current);
      expect(env.accounts, hasLength(1));
      expect(env.accounts.first.platform, ThirdPartyPlatform.gradescope);
      expect(env.accounts.first.token, 't1');
      expect(env.tombstones, isEmpty);
      // v0 accounts have no updatedAt/deviceId → back-compat defaults.
      expect(env.accounts.first.deviceId, '');
    });

    test('v1 envelope migrates to the current schema with empty tombstones', () {
      final v1 = jsonEncode({
        'v': 1,
        'accounts': [
          {'platform': 'hydro', 'account': 'h', 'token': 'tok'},
        ],
      });
      final env = SyncEnvelope.decode(v1);
      expect(env!.v, SyncSchema.current);
      expect(env.accounts.first.platform, ThirdPartyPlatform.hydro);
      expect(env.tombstones, isEmpty);
    });

    test('current envelope round-trips accounts + tombstones', () {
      final original = SyncEnvelope(
        v: SyncSchema.current,
        accounts: [
          _acc(
            platform: ThirdPartyPlatform.ids,
            token: 'tgc',
            updatedAt: DateTime.utc(2026, 1, 2),
            deviceId: 'devA',
          ),
        ],
        tombstones: [
          SyncTombstone(
            platform: ThirdPartyPlatform.gradescope,
            deletedAt: DateTime.utc(2026, 1, 3),
            deviceId: 'devB',
          ),
        ],
      );
      final decoded = SyncEnvelope.decode(original.encode());
      expect(decoded!.v, SyncSchema.current);
      expect(decoded.accounts, hasLength(1));
      expect(decoded.accounts.first.token, 'tgc');
      expect(decoded.accounts.first.deviceId, 'devA');
      expect(decoded.tombstones, hasLength(1));
      expect(decoded.tombstones.first.platform, ThirdPartyPlatform.gradescope);
      expect(decoded.tombstones.first.deviceId, 'devB');
    });

    test('a newer build\'s version and fields survive decode, merge and encode', () {
      // A future version is read as far as it can be understood, keeps its
      // higher version number (never downgraded), and carries unknown fields.
      final futureVersion = SyncSchema.current + 1;
      final decoded = SyncSchema.migrate(
        {
          'v': futureVersion,
          'futureField': {'a': 1},
          'accounts': <dynamic>[],
          'tombstones': <dynamic>[],
        },
      )!;
      expect(decoded.v, futureVersion);
      expect(decoded.isFromNewerSchema, isTrue);
      expect(decoded.isUnreadableByCurrentSchema, isFalse);
      expect(decoded.unknown, {
        'futureField': {'a': 1},
      });

      // A device that has never seen the field keeps both the higher version
      // and the unknown field when it merges the cloud copy into its own state…
      final local = SyncEnvelope.fromLocal(
        accounts: const [],
        tombstones: const [],
      );
      final merged = jsonDecode(local.mergeWith(decoded).encode())
          as Map<String, dynamic>;
      expect(merged['v'], futureVersion);
      expect(merged['futureField'], {'a': 1});

      // …and the cloud's copy is the one that stands when both sides have it,
      // because the cloud is what the newer build wrote.
      final duplicate = SyncEnvelope.fromLocal(
        accounts: const [],
        tombstones: const [],
        unknown: const {
          'futureField': {'a': 2},
        },
      );
      final mergedDup = jsonDecode(duplicate.mergeWith(decoded).encode())
          as Map<String, dynamic>;
      expect(mergedDup['v'], futureVersion);
      expect(mergedDup['futureField'], {'a': 1});
    });

    test('garbage plaintext returns null', () {
      expect(SyncEnvelope.decode('not json'), isNull);
      expect(SyncEnvelope.decode('123'), isNull);
      expect(SyncEnvelope.decode(jsonEncode({'v': 'bad'})), isNull);
      expect(SyncEnvelope.decode(jsonEncode({'v': 4, 'minReaderVersion': 'bad'})), isNull);
    });

    test('unknown future platform IDs are skipped locally and preserved verbatim on round-trip', () {
      expect(
        () => ThirdPartyAccount.fromJson({
          'platform': 'canvas_future',
          'account': 'future@school.edu',
          'token': 'future-tok',
        }),
        throwsFormatException,
      );
      expect(
        () => SyncTombstone.fromJson({
          'platform': 'canvas_future',
          'deletedAt': '2026-01-02T00:00:00.000Z',
          'deviceId': 'devFuture',
        }),
        throwsFormatException,
      );

      final encoded = jsonEncode({
        'v': SyncSchema.current,
        'accounts': [
          {
            'platform': 'canvas_future',
            'account': 'future@school.edu',
            'token': 'future-tok',
            'boundAt': '2026-01-05T00:00:00.000Z',
            'updatedAt': '2026-01-05T00:00:00.000Z',
            'deviceId': 'devFuture',
          },
          {
            'platform': 'gradescope',
            'account': 'real@school.edu',
            'token': 'real-gs-tok',
            'boundAt': '2026-01-01T00:00:00.000Z',
            'updatedAt': '2026-01-01T00:00:00.000Z',
            'deviceId': 'devA',
          },
        ],
        'tombstones': [
          {
            'platform': 'moodle_future',
            'deletedAt': '2026-01-10T00:00:00.000Z',
            'deviceId': 'devFuture',
          },
        ],
      });

      final decoded = SyncEnvelope.decode(encoded);
      expect(decoded, isNotNull);
      expect(decoded!.accounts, hasLength(1));
      expect(decoded.accounts.single.platform, ThirdPartyPlatform.gradescope);
      expect(decoded.accounts.single.token, 'real-gs-tok');
      expect(decoded.tombstones, isEmpty);
      expect(decoded.sanitized, isFalse);
      expect(decoded.unknownAccounts, hasLength(1));
      expect(decoded.unknownAccounts.single['platform'], 'canvas_future');
      expect(decoded.unknownTombstones, hasLength(1));
      expect(decoded.unknownTombstones.single['platform'], 'moodle_future');

      // Merging with local state and re-encoding must keep the unknown platform
      // entries intact and idempotent across repeated merges.
      final local = SyncEnvelope.fromLocal(
        accounts: [
          _acc(
            platform: ThirdPartyPlatform.hydro,
            token: 'hy-tok',
            updatedAt: DateTime.utc(2026, 1, 2),
            deviceId: 'devLocal',
          ),
        ],
        tombstones: const [],
      );
      final merged = local.mergeWith(decoded);
      final mergedTwice = merged.mergeWith(decoded);
      final roundTripped =
          jsonDecode(mergedTwice.encode()) as Map<String, dynamic>;
      final outAccounts = (roundTripped['accounts'] as List).cast<Map<String, dynamic>>();
      final outTombs = (roundTripped['tombstones'] as List).cast<Map<String, dynamic>>();
      expect(
        outAccounts.where((a) => a['platform'] == 'canvas_future'),
        hasLength(1),
      );
      expect(
        outAccounts.firstWhere((a) => a['platform'] == 'canvas_future')['token'],
        'future-tok',
      );
      expect(
        outAccounts.firstWhere((a) => a['platform'] == 'gradescope')['token'],
        'real-gs-tok',
      );
      expect(
        outTombs.where((t) => t['platform'] == 'moodle_future'),
        hasLength(1),
      );
    });

    test('coerced IDS Passkey stored under gradescope is rejected and repaired in sync decode', () {
      final passkey = const IdsPasskey(
        credentialId: 'synthetic-cred-id',
        privateKey: 'synthetic-private-key',
        userHandle: 'synthetic-user-handle',
        anonBiometricsId: 'synthetic-bio-id',
        username: 'synthetic-student',
      );
      final idsAccountJson = IdsSyncBinding(
        credential: passkey,
        updatedAt: DateTime.utc(2026, 11, 23, 11, 16, 46),
        deviceId: 'devA',
      ).toAccount().toJson();
      final poisonedGradescopeJson = {
        ...idsAccountJson,
        'platform': 'gradescope',
      };

      expect(ThirdPartyAccount.tryFromJson(poisonedGradescopeJson), isNull);
      expect(() => ThirdPartyAccount.fromJson(poisonedGradescopeJson), throwsFormatException);

      // When both poisoned gradescope and real ids entries exist, deduplicate to ids only.
      final bothDecoded = SyncEnvelope.decode(
        jsonEncode({
          'v': SyncSchema.current,
          'accounts': [poisonedGradescopeJson, idsAccountJson],
          'tombstones': <Object>[],
        }),
      )!;
      expect(bothDecoded.sanitized, isTrue);
      expect(bothDecoded.accounts, hasLength(1));
      expect(bothDecoded.unknownAccounts, isEmpty);
      expect(bothDecoded.accounts.single.platform, ThirdPartyPlatform.ids);
      expect(bothDecoded.ids?.credential?.credentialId, 'synthetic-cred-id');

      // When only the coerced gradescope entry exists, recover it as ids.
      final onlyPoisonedDecoded = SyncEnvelope.decode(
        jsonEncode({
          'v': SyncSchema.current,
          'accounts': [poisonedGradescopeJson],
          'tombstones': <Object>[],
        }),
      )!;
      expect(onlyPoisonedDecoded.sanitized, isTrue);
      expect(onlyPoisonedDecoded.accounts, hasLength(1));
      expect(onlyPoisonedDecoded.unknownAccounts, isEmpty);
      expect(onlyPoisonedDecoded.accounts.single.platform, ThirdPartyPlatform.ids);
      expect(onlyPoisonedDecoded.ids?.credential?.username, 'synthetic-student');
    });

    test('empty-token non-IDS bindings require autoRenew password to survive decode', () {
      final unusableGradescope = {
        'platform': 'gradescope',
        'account': 'synthetic@example.edu',
        'token': '',
        'autoRenew': false,
        'boundAt': '2026-11-23T00:00:00.000Z',
        'updatedAt': '2026-11-23T00:00:00.000Z',
        'deviceId': 'devA',
      };
      final renewableHydro = {
        'platform': 'hydro',
        'account': 'synthetic-hydro',
        'token': '',
        'autoRenew': true,
        'password': 'synthetic-password',
        'hydroDomains': ['demo'],
        'boundAt': '2026-11-23T00:00:00.000Z',
        'updatedAt': '2026-11-23T00:00:00.000Z',
        'deviceId': 'devA',
      };

      expect(ThirdPartyAccount.tryFromJson(unusableGradescope), isNull);
      expect(ThirdPartyAccount.tryFromJson(renewableHydro), isNotNull);

      final decoded = SyncEnvelope.decode(
        jsonEncode({
          'v': SyncSchema.current,
          'accounts': [unusableGradescope, renewableHydro],
          'tombstones': <Object>[],
        }),
      )!;
      expect(decoded.sanitized, isTrue);
      expect(decoded.accounts, hasLength(1));
      expect(decoded.unknownAccounts, isEmpty);
      expect(decoded.accounts.single.platform, ThirdPartyPlatform.hydro);
    });

    test('newer schema preserves unparseable known-platform accounts without sanitizing', () {
      final futureVersion = SyncSchema.current + 1;
      final futureGradescope = {
        'platform': 'gradescope',
        'account': 'future@example.edu',
        'token': '',
        'autoRenew': false,
        'futureOAuth': {'refreshToken': 'rt-v5'},
        'boundAt': '2027-02-01T00:00:00.000Z',
        'updatedAt': '2027-02-01T00:00:00.000Z',
        'deviceId': 'devFuture',
      };

      final decoded = SyncEnvelope.decode(
        jsonEncode({
          'v': futureVersion,
          'accounts': [futureGradescope],
          'tombstones': <Object>[],
        }),
      )!;
      expect(decoded.v, futureVersion);
      expect(decoded.isFromNewerSchema, isTrue);
      expect(decoded.sanitized, isFalse);
      expect(decoded.accounts, isEmpty);
      expect(decoded.unknownAccounts, hasLength(1));
      expect(decoded.unknownAccounts.single['futureOAuth'], {'refreshToken': 'rt-v5'});

      final roundTripped = jsonDecode(
        SyncEnvelope.fromLocal(accounts: const [], tombstones: const [])
            .mergeWith(decoded)
            .encode(),
      ) as Map<String, dynamic>;
      expect(roundTripped['v'], futureVersion);
      final outAccounts = (roundTripped['accounts'] as List).cast<Map<String, dynamic>>();
      expect(outAccounts, hasLength(1));
      expect(outAccounts.single['futureOAuth'], {'refreshToken': 'rt-v5'});
    });

    test('extra fields on known records and unparseable future ecard survive round-trip', () {
      final encoded = jsonEncode({
        'v': SyncSchema.current,
        'ecard': {
          'openid': 'future-openid-1234567890',
          'channel': 'campus_nfc_future',
          'updatedAt': '2026-01-05T00:00:00.000Z',
          'deviceId': 'devFuture',
        },
        'accounts': [
          {
            'platform': 'gradescope',
            'account': 'a@school.edu',
            'token': 'gs-tok',
            'boundAt': '2026-01-01T00:00:00.000Z',
            'updatedAt': '2026-01-01T00:00:00.000Z',
            'deviceId': 'devA',
            'futureAccountMeta': {'tier': 2},
          },
        ],
        'tombstones': [
          {
            'platform': 'hydro',
            'deletedAt': '2026-01-03T00:00:00.000Z',
            'deviceId': 'devB',
            'futureReason': 'migrated',
          },
        ],
      });

      final decoded = SyncEnvelope.decode(encoded)!;
      expect(decoded.ecard, isNull);
      expect(decoded.unparsedEcard, isNotNull);
      expect(decoded.accounts.single.extraFields, {'futureAccountMeta': {'tier': 2}});
      expect(decoded.tombstones.single.extraFields, {'futureReason': 'migrated'});

      final merged = SyncEnvelope.fromLocal(accounts: const [], tombstones: const [])
          .mergeWith(decoded);
      final out = jsonDecode(merged.encode()) as Map<String, dynamic>;
      expect((out['ecard'] as Map)['channel'], 'campus_nfc_future');
      expect(((out['accounts'] as List).single as Map)['futureAccountMeta'], {'tier': 2});
      expect(((out['tombstones'] as List).single as Map)['futureReason'], 'migrated');
    });

    test('minReaderVersion higher than current marks envelope unreadable without failing on new payload shape', () {
      final futureVersion = SyncSchema.current + 1;
      final decoded = SyncEnvelope.decode(
        jsonEncode({
          'v': futureVersion,
          'minReaderVersion': futureVersion,
          'accounts': {'unexpectedMapShape': true},
          'futurePayload': [1, 2, 3],
        }),
      );
      expect(decoded, isNotNull);
      expect(decoded!.v, futureVersion);
      expect(decoded.minReaderVersion, futureVersion);
      expect(decoded.isFromNewerSchema, isTrue);
      expect(decoded.isUnreadableByCurrentSchema, isTrue);
      expect(decoded.accounts, isEmpty);
      expect(decoded.unknown['futurePayload'], [1, 2, 3]);
    });

    test('unsupported future IDS passkey algorithm does not crash decode or merge', () {
      final decoded = SyncEnvelope.decode(
        jsonEncode({
          'v': SyncSchema.current,
          'accounts': [
            {
              'platform': 'ids',
              'account': '20240001',
              'token': '',
              'raw': {
                'authMethod': 'passkey',
                'idsCredentialId': 'cred-ed25519',
                'credential': {
                  'credentialId': 'cred-ed25519',
                  'privateKey': 'pk',
                  'userHandle': 'uh',
                  'anonBiometricsId': 'ab',
                  'username': '20240001',
                  'rpId': 'ids.shanghaitech.edu.cn',
                  'alg': -8,
                },
              },
              'boundAt': '2026-01-01T00:00:00.000Z',
              'updatedAt': '2026-01-01T00:00:00.000Z',
              'deviceId': 'devFuture',
            },
          ],
          'tombstones': const <dynamic>[],
        }),
      );
      expect(decoded, isNotNull);
      expect(decoded!.ids, isNull);
      final merged = SyncEnvelope.fromLocal(accounts: const [], tombstones: const [])
          .mergeWith(decoded);
      expect(merged.accounts, hasLength(1));
      expect(merged.accounts.single.platform, ThirdPartyPlatform.ids);
    });

    test('duplicate alias records in one envelope prefer Passkey over legacy regardless of order', () {
      final decoded = SyncEnvelope.decode(
        jsonEncode({
          'v': SyncSchema.current,
          'accounts': [
            {
              'platform': 'ids',
              'account': '20240001',
              'token': '',
              'raw': {
                'authMethod': 'passkey',
                'idsCredentialId': 'cred-1',
                'credential': {
                  'credentialId': 'cred-1',
                  'privateKey': 'pk',
                  'userHandle': 'uh',
                  'anonBiometricsId': 'ab',
                  'username': '20240001',
                  'rpId': 'ids.shanghaitech.edu.cn',
                  'alg': -7,
                },
              },
              'boundAt': '2026-01-01T00:00:00.000Z',
              'updatedAt': '2026-01-01T00:00:00.000Z',
              'deviceId': 'devNew',
            },
            {
              'platform': 'cpdaily',
              'account': '20240001',
              'token': 'legacy-tgc',
              'raw': {'tgc': 'legacy-tgc'},
              'boundAt': '2026-01-02T00:00:00.000Z',
              'updatedAt': '2026-01-02T00:00:00.000Z',
              'deviceId': 'devOld',
            },
          ],
          'tombstones': const <dynamic>[],
        }),
      )!;

      final merged = SyncEnvelope.fromLocal(accounts: const [], tombstones: const [])
          .mergeWith(decoded);
      expect(merged.accounts, hasLength(1));
      expect(merged.accounts.single.raw['authMethod'], 'passkey');
      expect(merged.ids?.credential?.credentialId, 'cred-1');
    });
  });

  group('SyncEnvelope.mergeWith (LWW)', () {
    test('newer local account wins over older remote', () {
      final local = SyncEnvelope(
        v: SyncSchema.current,
        accounts: [
          _acc(
            platform: ThirdPartyPlatform.gradescope,
            token: 'local-new',
            updatedAt: DateTime.utc(2026, 1, 5),
            deviceId: 'A',
          ),
        ],
        tombstones: const [],
      );
      final remote = SyncEnvelope(
        v: SyncSchema.current,
        accounts: [
          _acc(
            platform: ThirdPartyPlatform.gradescope,
            token: 'remote-old',
            updatedAt: DateTime.utc(2026, 1, 1),
            deviceId: 'B',
          ),
        ],
        tombstones: const [],
      );
      final merged = local.mergeWith(remote);
      expect(merged.accounts, hasLength(1));
      expect(merged.accounts.first.token, 'local-new');
    });

    test('remote account on a platform absent locally is adopted', () {
      final local = const SyncEnvelope(
        v: SyncSchema.current,
        accounts: [],
        tombstones: [],
      );
      final remote = SyncEnvelope(
        v: SyncSchema.current,
        accounts: [
          _acc(
            platform: ThirdPartyPlatform.hydro,
            token: 'remote-only',
            updatedAt: DateTime.utc(2026, 1, 1),
            deviceId: 'B',
          ),
        ],
        tombstones: const [],
      );
      final merged = local.mergeWith(remote);
      expect(merged.accounts, hasLength(1));
      expect(merged.accounts.first.token, 'remote-only');
    });

    test('tombstone newer than account removes the account', () {
      final local = SyncEnvelope(
        v: SyncSchema.current,
        accounts: const [],
        tombstones: [
          SyncTombstone(
            platform: ThirdPartyPlatform.gradescope,
            deletedAt: DateTime.utc(2026, 1, 5),
            deviceId: 'A',
          ),
        ],
      );
      final remote = SyncEnvelope(
        v: SyncSchema.current,
        accounts: [
          _acc(
            platform: ThirdPartyPlatform.gradescope,
            token: 'stale',
            updatedAt: DateTime.utc(2026, 1, 1),
            deviceId: 'B',
          ),
        ],
        tombstones: const [],
      );
      final merged = local.mergeWith(remote);
      expect(merged.accounts, isEmpty);
      expect(merged.tombstones, hasLength(1));
      expect(merged.tombstones.first.platform, ThirdPartyPlatform.gradescope);
    });

    test('account newer than tombstone resurrects the account', () {
      final local = SyncEnvelope(
        v: SyncSchema.current,
        accounts: [
          _acc(
            platform: ThirdPartyPlatform.hydro,
            token: 'rebind',
            updatedAt: DateTime.utc(2026, 1, 10),
            deviceId: 'A',
          ),
        ],
        tombstones: const [],
      );
      final remote = SyncEnvelope(
        v: SyncSchema.current,
        accounts: const [],
        tombstones: [
          SyncTombstone(
            platform: ThirdPartyPlatform.hydro,
            deletedAt: DateTime.utc(2026, 1, 1),
            deviceId: 'B',
          ),
        ],
      );
      final merged = local.mergeWith(remote);
      expect(merged.accounts, hasLength(1));
      expect(merged.accounts.first.token, 'rebind');
      // Old tombstone is dropped — the account won.
      expect(merged.tombstones, isEmpty);
    });

    test('equal timestamps tie-break by deviceId (larger wins)', () {
      final ts = DateTime.utc(2026, 1, 1);
      final local = SyncEnvelope(
        v: SyncSchema.current,
        accounts: [
          _acc(
            platform: ThirdPartyPlatform.ids,
            token: 'A',
            updatedAt: ts,
            deviceId: 'aaa',
          ),
        ],
        tombstones: const [],
      );
      final remote = SyncEnvelope(
        v: SyncSchema.current,
        accounts: [
          _acc(
            platform: ThirdPartyPlatform.ids,
            token: 'B',
            updatedAt: ts,
            deviceId: 'zzz',
          ),
        ],
        tombstones: const [],
      );
      final merged = local.mergeWith(remote);
      // 'zzz' > 'aaa' → remote wins.
      expect(merged.accounts.first.token, 'B');
    });

    test('empty deviceId always loses to a real one', () {
      final ts = DateTime.utc(2026, 1, 1);
      final local = SyncEnvelope(
        v: SyncSchema.current,
        accounts: [
          _acc(
            platform: ThirdPartyPlatform.ids,
            token: 'legacy',
            updatedAt: ts,
            deviceId: '',
          ),
        ],
        tombstones: const [],
      );
      final remote = SyncEnvelope(
        v: SyncSchema.current,
        accounts: [
          _acc(
            platform: ThirdPartyPlatform.ids,
            token: 'real',
            updatedAt: ts,
            deviceId: 'dev',
          ),
        ],
        tombstones: const [],
      );
      final merged = local.mergeWith(remote);
      expect(merged.accounts.first.token, 'real');
    });

    test('independent platforms on both sides are both kept', () {
      final local = SyncEnvelope(
        v: SyncSchema.current,
        accounts: [
          _acc(
            platform: ThirdPartyPlatform.gradescope,
            token: 'gs',
            updatedAt: DateTime.utc(2026, 1, 1),
            deviceId: 'A',
          ),
        ],
        tombstones: const [],
      );
      final remote = SyncEnvelope(
        v: SyncSchema.current,
        accounts: [
          _acc(
            platform: ThirdPartyPlatform.hydro,
            token: 'hy',
            updatedAt: DateTime.utc(2026, 1, 1),
            deviceId: 'B',
          ),
        ],
        tombstones: const [],
      );
      final merged = local.mergeWith(remote);
      expect(merged.accounts, hasLength(2));
      final platforms = merged.accounts.map((a) => a.platform).toSet();
      expect(platforms, contains(ThirdPartyPlatform.gradescope));
      expect(platforms, contains(ThirdPartyPlatform.hydro));
    });
  });
}
