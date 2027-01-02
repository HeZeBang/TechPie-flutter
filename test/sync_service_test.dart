import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage_ohos/flutter_secure_storage_ohos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:techpie/features/campus_card/domain/models/auth_models.dart';
import 'package:techpie/models/ecard_sync_binding.dart';
import 'package:techpie/models/ids_passkey.dart';
import 'package:techpie/models/renew_status.dart';
import 'package:techpie/models/third_party_account.dart';
import 'package:techpie/models/user_session.dart';
import 'package:techpie/services/auth_service.dart';
import 'package:techpie/services/debug_logger.dart';
import 'package:techpie/services/http_client.dart';
import 'package:techpie/services/storage_service.dart';
import 'package:techpie/services/sync_crypto.dart';
import 'package:techpie/services/sync_envelope.dart';
import 'package:techpie/services/sync_service.dart';
import 'package:techpie/services/third_party_auth_service.dart';
import 'package:techpie/services/uni_auth_service.dart';

import 'support/fake_ids_client.dart';

void main() {
  test('a failed backup check stops setup before any write', () async {
    final fixture = await _Fixture.withSession();
    fixture.server.properties['techpie_sync'] = 'existing-backup';
    fixture.server.failNextAccountRead = true;

    final outcome = await fixture.sync.setupWithMasterPassword('synthetic-password');

    expect(outcome.ok, isFalse);
    expect(fixture.server.backupWriteCount, 0);
    expect(fixture.server.properties['techpie_sync'], 'existing-backup');
    expect(fixture.sync.enabled, isFalse);
  });

  test('a restore started before logout cannot apply after signing into the same account', () async {
    final fixture = await _Fixture.withSession();
    fixture.auth.onLogout = fixture.sync.clearLocalStateOnLogout;
    final account = ThirdPartyAccount(
      platform: ThirdPartyPlatform.gradescope,
      account: 'fixture-account',
      token: 'fixture-token',
      boundAt: DateTime.utc(2026),
    );
    fixture.server.properties['techpie_sync'] = await SyncCrypto.encryptWithSalt(
      SyncEnvelope.fromLocal(accounts: [account], tombstones: []).encode(),
      'synthetic-password',
    );

    fixture.server.pauseNextRead();
    final pending = fixture.sync.restoreWithMasterPassword('synthetic-password');
    await fixture.server.nextReadStarted!.future;
    final sameUser = fixture.auth.session!;
    await fixture.auth.logout();
    await fixture.storage.saveSession(sameUser);
    await fixture.auth.loadSession();
    fixture.server.releaseNextRead!.complete();

    expect((await pending).ok, isFalse);
    expect(fixture.tpAuth.account(ThirdPartyPlatform.gradescope), isNull);
    expect(await fixture.storage.loadSyncMasterKey(), isNull);
    expect(fixture.sync.enabled, isFalse);
  });

  test('setup can replace only the cloud version that was confirmed', () async {
    final fixture = await _Fixture.withSession();
    fixture.server.properties['techpie_sync'] = 'previous-backup';
    final previous = await fixture.sync.inspectRemoteBackup();
    fixture.server.properties['techpie_sync'] = 'newer-backup';

    final outcome = await fixture.sync.setupWithMasterPassword(
      'synthetic-password',
      confirmedBackup: previous,
    );

    expect(outcome.ok, isFalse);
    expect(fixture.server.properties['techpie_sync'], 'newer-backup');
    expect(fixture.sync.enabled, isFalse);
  });

  test('manual pull distinguishes a failed read from an absent or malformed backup', () async {
    final fixture = await _Fixture.withSession();
    await fixture.storage.setSyncEnabled(true);

    fixture.server.failNextAccountRead = true;
    final unavailable = await fixture.sync.pull();
    final absent = await fixture.sync.pull();
    fixture.server.properties['techpie_sync'] = 'malformed-backup';
    final malformed = await fixture.sync.pull();

    expect([unavailable.ok, absent.ok, malformed.ok], everyElement(isFalse));
    expect([unavailable.needMasterPassword, absent.needMasterPassword, malformed.needMasterPassword],
      everyElement(isFalse),);
    expect({unavailable.message, absent.message, malformed.message}, hasLength(3));
    expect(fixture.sync.lastSyncAt, isNull);
  });

  test('a device with a cached key cannot recreate a removed cloud backup', () async {
    final first = await _Fixture.withSession();
    expect((await first.sync.setupWithMasterPassword('synthetic-password')).ok, isTrue);
    final second = await _Fixture.withSession(server: first.server);
    expect((await second.sync.restoreWithMasterPassword('synthetic-password')).ok, isTrue);

    expect((await first.sync.disable()).ok, isTrue);

    final push = await second.sync.push();
    expect(push.ok, isFalse);
    expect(first.server.properties['techpie_sync'], isNull);
  });

  test('an interrupted cleanup cannot assign a cached key to another account', () async {
    final fixture = await _Fixture.withSession();
    expect((await fixture.sync.setupWithMasterPassword('synthetic-password')).ok, isTrue);
    await fixture.storage.saveSession(
      UserSession(
        userId: 'second-account',
        userName: 'Second Account',
        schoolName: '上海科技大学',
        createdAt: DateTime.utc(2026),
        geekpieToken: 'different-fixture-token',
      ),
    );
    await fixture.auth.loadSession();
    await fixture.sync.loadCachedKey();

    expect(fixture.sync.enabled, isFalse);
    expect(fixture.sync.hasLocalKey, isFalse);
    expect(fixture.sync.lastSyncAt, isNull);
    expect(await fixture.storage.loadSyncMasterKey(), isNull);
    expect(fixture.storage.syncOwner, isNull);
    expect((await fixture.sync.push()).ok, isFalse);
  });

  test('pull before key hydration preserves the persisted key', () async {
    final fixture = await _Fixture.withSession();
    expect((await fixture.sync.setupWithMasterPassword('fixture-password')).ok, isTrue);
    final storedKey = await fixture.storage.loadSyncMasterKey();
    final coldSync = SyncService(
      fixture.auth,
      fixture.tpAuth,
      fixture.storage,
      client: fixture.server.toHttpClient(),
    );
    addTearDown(coldSync.dispose);
    expect(storedKey, isNotNull);
    expect(coldSync.hasLocalKey, isFalse);

    await coldSync.pull();

    expect(await fixture.storage.loadSyncMasterKey(), storedKey);
    await coldSync.loadCachedKey();
    expect(coldSync.hasLocalKey, isTrue);
    expect((await coldSync.pull()).ok, isTrue);
  });

  test('a deletion made after switching accounts survives restoration', () async {
    final fixture = await _Fixture.withSession();
    fixture.auth.onLogout = fixture.sync.clearLocalStateOnLogout;
    expect((await fixture.sync.setupWithMasterPassword('first-password')).ok, isTrue);
    await fixture.auth.logout();
    expect(fixture.storage.syncOwner, isNull);

    await fixture.storage.saveSession(
      UserSession(
        userId: 'second-account',
        userName: 'Second Account',
        schoolName: '上海科技大学',
        createdAt: DateTime.utc(2026),
        geekpieToken: 'different-fixture-token',
      ),
    );
    await fixture.auth.loadSession();
    final account = ThirdPartyAccount(
      platform: ThirdPartyPlatform.gradescope,
      account: 'second-gradescope',
      token: 'fixture-token',
      boundAt: DateTime.utc(2026),
    );
    fixture.server.properties['techpie_sync'] = await SyncCrypto.encryptWithSalt(
      SyncEnvelope.fromLocal(accounts: [account], tombstones: []).encode(),
      'second-password',
    );
    await fixture.tpAuth.replaceAll([account]);
    await fixture.tpAuth.unbind(account.platform);

    expect((await fixture.sync.restoreWithMasterPassword('second-password')).ok, isTrue);
    expect(fixture.tpAuth.account(account.platform), isNull);
    expect(fixture.storage.loadThirdPartyTombstones().single.platform, account.platform);
  });

  test('logout can finish while a restore is waiting for the campus card lock', () async {
    final ecard = _EcardStore(null);
    final fixture = await _Fixture.withSession(ecard: ecard);
    fixture.auth.onLogout = fixture.sync.clearLocalStateOnLogout;
    fixture.server.properties['techpie_sync'] = await SyncCrypto.encryptWithSalt(
      SyncEnvelope.fromLocal(
        accounts: [],
        tombstones: [],
        ecard: EcardSyncBinding(
          openId: 'a' * 28,
          updatedAt: DateTime.utc(2026),
          deviceId: 'cloud-device',
        ),
      ).encode(),
      'fixture-password',
    );
    final entered = Completer<void>();
    final release = Completer<void>();
    ecard.beforeLock = () async {
      entered.complete();
      await release.future;
    };

    final restoring = fixture.sync.restoreWithMasterPassword('fixture-password');
    await entered.future;
    try {
      await fixture.auth.logout().timeout(const Duration(seconds: 2));
    } finally {
      release.complete();
    }

    expect((await restoring).ok, isFalse);
    expect(ecard.value, isNull);
    expect(await fixture.storage.loadSyncMasterKey(), isNull);
  });

  test('simultaneous backups merge after a version conflict', () async {
    final first = await _Fixture.withSession();
    expect((await first.sync.setupWithMasterPassword('review-fixture')).ok, isTrue);
    final second = await _Fixture.withSession(server: first.server);
    expect((await second.sync.restoreWithMasterPassword('review-fixture')).ok, isTrue);
    first.tpAuth.onBindingsChanged = null;
    second.tpAuth.onBindingsChanged = null;

    await first.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.gradescope,
        account: 'example-grade',
        token: 'fixture-grade',
        boundAt: DateTime.utc(2026, 11, 30),
      ),
    ]);
    await second.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.hydro,
        account: 'example-hydro',
        token: 'fixture-hydro',
        boundAt: DateTime.utc(2026, 11, 30),
      ),
    ]);

    first.server.pauseNextWrite();
    final release = first.server.releaseNextWrite!;
    final firstUpload = first.sync.push();
    await first.server.nextWriteStarted!.future;
    try {
      expect((await second.sync.push()).ok, isTrue);
    } finally {
      release.complete();
    }
    expect((await firstUpload).ok, isTrue);
    final plain = (await SyncCrypto.decryptWithSalt(
      first.server.properties['techpie_sync']!, 'review-fixture',
    ))!;
    expect(SyncEnvelope.decode(plain)!.accounts.map((a) => a.platform).toSet(),
      {ThirdPartyPlatform.gradescope, ThirdPartyPlatform.hydro},);
  });

  test('a legacy cloud configuration is preserved and requests Passkey migration', () async {
    final fixture = await _Fixture.withSession();
    final legacy = ThirdPartyAccount(
      platform: ThirdPartyPlatform.ids,
      account: '20240001',
      sid: '20240001',
      name: 'Legacy User',
      token: 'legacy-token',
      raw: const {'tgc': 'legacy-tgc'},
      boundAt: DateTime.utc(2026),
      autoRenew: true,
      password: 'synthetic-password',
    ).toJson()
      ..['platform'] = 'cpdaily';
    fixture.server.properties['techpie_sync'] = await SyncCrypto.encryptWithSalt(
      jsonEncode({
        'v': 3,
        'accounts': [legacy],
        'tombstones': <dynamic>[],
      }),
      'synthetic-password',
    );
    final restored = await _Fixture.withSession(server: fixture.server);
    expect((await restored.sync.restoreWithMasterPassword('synthetic-password')).ok, true);
    expect(restored.tpAuth.needsIdsRebind, true);
    expect(restored.tpAuth.idsAccount!.name, 'Legacy User');
    expect(restored.tpAuth.idsAccount!.password, 'synthetic-password');
    final rewritten = jsonDecode(
      (await SyncCrypto.decryptWithSalt(
        fixture.server.properties['techpie_sync']!,
        'synthetic-password',
      ))!,
    ) as Map<String, dynamic>;
    expect(rewritten['v'], 4);
    expect((rewritten['accounts'] as List<dynamic>).single['platform'], 'ids');
  });

  test('an old legacy upload cannot restore a configuration deleted while uploading', () async {
    final fixture = await _Fixture.withSession();
    await fixture.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.ids,
        account: '20240001',
        name: 'Legacy User',
        token: 'legacy',
        raw: const {'tgc': 'old'},
        boundAt: DateTime.now().subtract(const Duration(days: 1)),
      ),
    ]);
    expect((await fixture.sync.setupWithMasterPassword('synthetic-password')).ok, true);
    fixture.server.pauseNextWrite();
    final release = fixture.server.releaseNextWrite!;
    final upload = fixture.sync.push();
    await fixture.server.nextWriteStarted!.future;
    await fixture.tpAuth.unbind(ThirdPartyPlatform.ids);
    release.complete();
    expect((await upload).ok, true);
    expect(fixture.tpAuth.idsAccount, isNull);
    expect(await fixture.storage.loadThirdPartyAccount(ThirdPartyPlatform.ids), isNull);
    final plain = (await SyncCrypto.decryptWithSalt(
        fixture.server.properties['techpie_sync']!, 'synthetic-password',))!;
    expect(SyncEnvelope.decode(plain)!.accounts, isEmpty);
  });

  test('a deletion created during a queued upload is retained for the next upload', () async {
    final fixture = await _Fixture.withSession();
    await fixture.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.gradescope,
        account: 'synthetic',
        token: 'synthetic-token',
        boundAt: DateTime.now(),
      ),
    ]);
    expect((await fixture.sync.setupWithMasterPassword('synthetic-password')).ok, true);
    fixture.server.pauseNextWrite();
    final release = fixture.server.releaseNextWrite!;
    final pending = fixture.sync.push();
    await fixture.server.nextWriteStarted!.future;
    await fixture.tpAuth.unbind(ThirdPartyPlatform.gradescope);
    release.complete();
    expect((await pending).ok, true);
    final plain = (await SyncCrypto.decryptWithSalt(
        fixture.server.properties['techpie_sync']!, 'synthetic-password',))!;
    final envelope = SyncEnvelope.decode(plain)!;
    expect(envelope.accounts, isEmpty);
    expect(envelope.tombstones.single.platform, ThirdPartyPlatform.gradescope);
  });

  for (final replace in [false, true]) {
    test('an old push response cannot overwrite a newer IDS ${replace ? "binding" : "deletion"}',
        () async {
      final fixture = await _Fixture.withSession();
      await fixture.tpAuth.applyIdsSyncBinding(
        IdsSyncBinding(
          credential: FakeIdsClient.key('A'),
          updatedAt: DateTime.now().subtract(const Duration(days: 1)),
          deviceId: 'first',
        ),
      );
      expect((await fixture.sync.setupWithMasterPassword('synthetic-password')).ok, true);
      fixture.server.pauseNextWrite();
      final release = fixture.server.releaseNextWrite!;
      final firstPush = fixture.sync.push();
      await fixture.server.nextWriteStarted!.future;
      if (replace) {
        await fixture.tpAuth.bindIds(
            account: 'B',
            password: 'synthetic-password',
            promptCaptcha: (_, __, {required refresh}) async => null,);
      } else {
        await fixture.tpAuth.unbind(ThirdPartyPlatform.ids);
      }
      release.complete();
      expect((await firstPush).ok, true);
      final expected = replace ? 'B' : null;
      expect(fixture.tpAuth.idsBinding!.credential?.username, expected);
      expect(
          IdsSyncBinding.fromAccount(
                  await fixture.storage.loadThirdPartyAccount(ThirdPartyPlatform.ids),)
              ?.credential
              ?.username,
          expected,);
      final plain = (await SyncCrypto.decryptWithSalt(
          fixture.server.properties['techpie_sync']!, 'synthetic-password',))!;
      expect(SyncEnvelope.decode(plain)!.ids!.credential?.username, expected);
    });
  }

  test(
      'IDS sync carries the encrypted key, keeps cookies local, and merges deletions independently',
      () async {
    final first = await _Fixture.withSession();
    final credential = FakeIdsClient.key('20240001');
    final boundAt = DateTime.now().subtract(const Duration(days: 1));
    await first.tpAuth.applyIdsSyncBinding(
        IdsSyncBinding(credential: credential, updatedAt: boundAt, deviceId: 'first'),);
    await first.tpAuth.idsNode.renew();
    await first.tpAuth.updateRaw(
        ThirdPartyPlatform.ids, {'tgc': 'LOCAL_ONLY_CASTGC', 'cookies': 'LOCAL_ONLY_COOKIE'},);
    expect(first.tpAuth.idsBinding!.updatedAt, boundAt);
    expect((await first.sync.setupWithMasterPassword('synthetic-password')).ok, true);
    final blob = first.server.properties['techpie_sync']!;
    expect(blob, isNot(contains(credential.privateKey)));
    final plain = (await SyncCrypto.decryptWithSalt(blob, 'synthetic-password'))!;
    expect(plain, contains(credential.privateKey));
    expect(plain, isNot(contains('LOCAL_ONLY')));
    final envelope = jsonDecode(plain) as Map;
    expect(envelope.containsKey('ids'), false);
    final account = (envelope['accounts'] as List).single as Map;
    expect(account['platform'], 'ids');
    expect((account['raw'] as Map)['credential'], isNotNull);
    expect(account.containsKey('password'), false);
    expect(DateTime.parse(account['updatedAt'] as String), boundAt.toUtc());
    expect(account['deviceId'], 'first');

    final second = await _Fixture.withSession(server: first.server);
    expect((await second.sync.restoreWithMasterPassword('synthetic-password')).ok, true);
    expect(second.tpAuth.idsBinding!.credential!.credentialId, credential.credentialId);
    expect(second.tpAuth.idsNode.cookieProvider, isNull);
    // A new device can obtain its own session using the restored software key.
    expect(await second.tpAuth.idsNode.renew(), true);
    expect(second.tpAuth.idsNode.cookieProvider!.cookies, contains('CASTGC='));
    await second.sync.pull();
    expect(second.tpAuth.idsNode.cookieProvider!.cookies, contains('CASTGC='));
    await second.tpAuth.unbind(ThirdPartyPlatform.ids);
    await second.sync.push();
    // An old device's local renewal or backup cannot resurrect the Passkey.
    await first.sync.push();
    await first.sync.pull();
    expect(first.tpAuth.idsBinding!.credential, isNull);
    expect(first.tpAuth.idsAccount, isNull);
  });

  test('offline Passkey deletion survives a restart before an old cloud backup is read', () async {
    final first = await _Fixture.withSession();
    await first.tpAuth.applyIdsSyncBinding(
      IdsSyncBinding(
        credential: FakeIdsClient.key('20240001'),
        updatedAt: DateTime.now().subtract(const Duration(days: 1)),
        deviceId: 'first',
      ),
    );
    expect((await first.sync.setupWithMasterPassword('synthetic-password')).ok, true);
    first.tpAuth.onBindingsChanged = null;
    await first.tpAuth.unbind(ThirdPartyPlatform.ids);
    expect(first.storage.loadThirdPartyTombstones().single.platform, ThirdPartyPlatform.ids);

    final api = LoggingHttpClient(DebugLogger());
    final restarted = ThirdPartyAuthService(first.storage, api, idsClient: FakeIdsClient());
    await restarted.initialize();
    final sync =
        SyncService(first.auth, restarted, first.storage, client: first.server.toHttpClient());
    restarted.onUnbind = sync.recordTombstone;
    await sync.loadCachedKey();
    await sync.pull();
    expect(restarted.idsBinding!.credential, isNull);
    expect(restarted.idsAccount, isNull);
    expect(await first.storage.loadThirdPartyAccount(ThirdPartyPlatform.ids), isNull);
  });

  test('encrypted cloud backup restores eCard and propagates its deletion', () async {
    const openId = 'SYNTHETIC_OPENID_CLOUD_123456';
    final firstStore = _EcardStore(EcardSyncBinding(openId: openId, channel: EcardOpenIdChannel.alipay,
      updatedAt: DateTime.utc(2026), deviceId: 'first',),);
    final first = await _Fixture.withSession(ecard: firstStore);
    expect((await first.sync.setupWithMasterPassword('synthetic-password')).ok, isTrue);
    expect(first.server.properties['techpie_sync'], isNot(contains(openId)));
    final secondStore = _EcardStore(null);
    final second = await _Fixture.withSession(server: first.server, ecard: secondStore);
    expect((await second.sync.restoreWithMasterPassword('synthetic-password')).ok, isTrue);
    expect(secondStore.value!.openId, openId);
    expect(secondStore.value!.channel, EcardOpenIdChannel.alipay);
    secondStore.value = EcardSyncBinding(openId: null,
      updatedAt: DateTime.utc(2026, 1, 2), deviceId: 'second',);
    await second.sync.push();
    // An older offline device must not resurrect a remote deletion by pushing.
    await first.sync.push();
    await first.sync.pull();
    expect(firstStore.value!.openId, isNull);
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  test('setup -> cloud has blob; restore on a fresh device recovers bindings',
      () async {
    final fx = await _Fixture.withSession();
    await fx.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.gradescope,
        account: 'a@b.edu',
        token: 'gs-token-123',
        boundAt: DateTime.utc(2026),
      ),
    ]);

    // Device A: set up sync with master password "pw".
    final setup = await fx.sync.setupWithMasterPassword('pw');
    expect(setup.ok, isTrue, reason: setup.message);
    expect(fx.sync.enabled, isTrue);
    expect(fx.sync.hasLocalKey, isTrue);
    // The server received a techpie_sync property — and it's ciphertext, not
    // the plaintext token.
    final written = fx.server.properties['techpie_sync'];
    expect(written, isNotNull);
    expect(written, isNot(contains('gs-token-123')));
    expect(written!.contains('.'), isTrue); // salt.inner format

    // Device B: fresh device — no cached key, same server state, empty local.
    final fx2 = await _Fixture.withSession(server: fx.server);
    expect(fx2.sync.hasLocalKey, isFalse);
    expect(await fx2.sync.cloudHasBlob(), isTrue);

    final restore = await fx2.sync.restoreWithMasterPassword('pw');
    expect(restore.ok, isTrue, reason: restore.message);
    expect(restore.message, contains('Gradescope'));
    expect(
      fx2.tpAuth.account(ThirdPartyPlatform.gradescope)?.token,
      'gs-token-123',
    );
  });

  test('wrong master password does not restore', () async {
    final fx = await _Fixture.withSession();
    await fx.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.ids,
        account: '13800000000',
        sid: '20240001',
        token: 'tgc-secret',
        raw: const {'tgc': 'tgc-value'},
        boundAt: DateTime.utc(2026),
      ),
    ]);
    await fx.sync.setupWithMasterPassword('right');

    final fx2 = await _Fixture.withSession(server: fx.server);
    final outcome = await fx2.sync.restoreWithMasterPassword('wrong');
    expect(outcome.ok, isFalse);
    expect(outcome.message, contains('不正确'));
    expect(fx2.tpAuth.account(ThirdPartyPlatform.ids), isNull);
  });

  test('setup replaces an existing cloud backup only when confirmed', () async {
    // Device A set up first: its backup is the cloud's only copy.
    final fx = await _Fixture.withSession();
    await fx.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.gradescope,
        account: 'a@b.edu',
        token: 'gs-token-a',
        boundAt: DateTime.utc(2026),
      ),
    ]);
    await fx.sync.setupWithMasterPassword('pw-a');

    // Device B is not syncing: an unconfirmed setup must not touch A's backup.
    final fx2 = await _Fixture.withSession(server: fx.server);
    await fx2.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.hydro,
        account: 'user-b',
        token: 'hydro-sid=b',
        boundAt: DateTime.utc(2026, 2),
      ),
    ]);
    final refused = await fx2.sync.setupWithMasterPassword('pw-b');
    expect(refused.ok, isFalse, reason: refused.message);
    expect(refused.message, contains('已存在备份'));

    final overwritten = await fx2.sync.setupWithMasterPassword(
      'pw-b',
      confirmedBackup: await fx2.sync.inspectRemoteBackup(),
    );
    expect(overwritten.ok, isTrue, reason: overwritten.message);
    expect(overwritten.message, contains('覆盖'));

    // The blob now decrypts with B's password and carries B's binding, while
    // A's password no longer opens it.
    final fx3 = await _Fixture.withSession(server: fx.server);
    final restored = await fx3.sync.restoreWithMasterPassword('pw-b');
    expect(restored.ok, isTrue, reason: restored.message);
    expect(fx3.tpAuth.account(ThirdPartyPlatform.hydro)?.token, 'hydro-sid=b');

    final stale = await _Fixture.withSession(server: fx.server);
    final withOldPassword = await stale.sync.restoreWithMasterPassword('pw-a');
    expect(withOldPassword.ok, isFalse);
    expect(withOldPassword.message, contains('不正确'));
  });

  test('a legacy cloud blob is migrated and rewritten in the current schema',
      () async {
    // A device running an older build wrote the pre-tombstone (v1) envelope.
    final legacyPlain = jsonEncode({
      'v': 1,
      'accounts': [
        ThirdPartyAccount(
          platform: ThirdPartyPlatform.hydro,
          account: 'user',
          token: 'hydro-sid=legacy',
          boundAt: DateTime.utc(2026),
        ).toJson(),
      ],
    });
    final legacyBlob = await SyncCrypto.encryptWithSalt(legacyPlain, 'pw');

    final fx = await _Fixture.withSession();
    fx.server.properties['techpie_sync'] = legacyBlob;

    // Restoring reads the legacy shape — no tombstones, no updatedAt/deviceId.
    final restored = await fx.sync.restoreWithMasterPassword('pw');
    expect(restored.ok, isTrue, reason: restored.message);
    expect(
      fx.tpAuth.account(ThirdPartyPlatform.hydro)?.token,
      'hydro-sid=legacy',
    );

    // …and the cloud is rewritten in this build's schema, tombstones included,
    // so no later read has to translate it again.
    Future<Map<String, dynamic>> storedEnvelope() async {
      final plain = await SyncCrypto.decryptWithSalt(
        fx.server.properties['techpie_sync']!,
        'pw',
      );
      return jsonDecode(plain!) as Map<String, dynamic>;
    }

    final rewritten = await storedEnvelope();
    expect(rewritten['v'], SyncSchema.current);
    expect(rewritten, contains('tombstones'));

    await fx.sync.pull();
    expect((await storedEnvelope())['v'], SyncSchema.current);
  });

  test('push writes current bindings; disable clears the cloud blob',
      () async {
    final fx = await _Fixture.withSession();
    await fx.sync.setupWithMasterPassword('pw');
    expect(fx.server.properties['techpie_sync'], isNotNull);

    // Add a binding then push.
    await fx.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.hydro,
        account: 'user',
        token: 'hydro-sid=sig',
        boundAt: DateTime.utc(2026),
      ),
    ]);
    // The onBindingsChanged hook would fire pushIfDue in prod; call directly.
    await fx.sync.push();
    expect(fx.server.properties['techpie_sync'], isNotNull);

    // Disable wipes the cloud blob and clears the local key.
    final outcome = await fx.sync.disable();
    expect(outcome.ok, isTrue);
    expect(fx.server.properties['techpie_sync'], isNull);
    expect(fx.sync.hasLocalKey, isFalse);
    expect(fx.sync.enabled, isFalse);
  });

  test('pull reports NeedMasterPassword when no cached key', () async {
    final fx = await _Fixture.withSession();
    await fx.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.gradescope,
        account: 'a@b',
        token: 't',
        boundAt: DateTime.utc(2026),
      ),
    ]);
    await fx.sync.setupWithMasterPassword('pw');

    final fx2 = await _Fixture.withSession(server: fx.server);
    await fx2.storage.setSyncEnabled(true); // enabled but no key on this device
    await fx2.sync.loadCachedKey();
    expect(fx2.sync.hasLocalKey, isFalse);
    final outcome = await fx2.sync.pull();
    expect(outcome.ok, isFalse);
    expect(outcome.needMasterPassword, isTrue);
    expect(fx2.sync.needsRestore, isTrue);
  });
  // -- LWW merge behavior (the bug these guard against) ----------------------

  test(
      'pull does NOT overwrite a locally-newer binding with an older cloud copy',
      () async {
    // Device A: set up sync with a gradescope binding (old updatedAt).
    final fx = await _Fixture.withSession();
    await fx.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.gradescope,
        account: 'a@b',
        token: 'cloud-old',
        boundAt: DateTime.utc(2026, 1, 1),
      ),
    ]);
    await fx.sync.setupWithMasterPassword('pw');

    // Device B: restore, then locally rebind a NEWER token.
    final fx2 = await _Fixture.withSession(server: fx.server);
    await fx2.sync.restoreWithMasterPassword('pw');
    // Bump the local binding's updatedAt to "now" via the real bind path.
    await fx2.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.gradescope,
        account: 'a@b',
        token: 'local-new',
        boundAt: DateTime.utc(2026, 1, 10),
        updatedAt: DateTime.utc(2026, 1, 10),
        deviceId: 'devB',
      ),
    ]);
    // Manually stamp deviceId on device 2 so the touch helper works. The
    // fixture loads deviceId lazily; ensureDeviceId already ran in init.

    // Pull from cloud (which still has 'cloud-old'). The merge must keep
    // 'local-new' because its updatedAt is newer.
    await fx2.sync.pull();
    expect(
      fx2.tpAuth.account(ThirdPartyPlatform.gradescope)?.token,
      'local-new',
      reason: 'a newer local binding must survive a pull of older cloud data',
    );
  });

  test(
      'a deletion (tombstone) on device A is not resurrected when device B pulls',
      () async {
    // Device A: bind gradescope, set up sync.
    final fx = await _Fixture.withSession();
    await fx.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.gradescope,
        account: 'a@b',
        token: 't',
        boundAt: DateTime.utc(2026, 1, 1),
      ),
    ]);
    await fx.sync.setupWithMasterPassword('pw');

    // Device A: unbind gradescope. This records a tombstone + force-pushes.
    await fx.tpAuth.unbind(ThirdPartyPlatform.gradescope);
    // The push the unbind triggers is deliberately fire-and-forget, so wait for
    // the cloud to hold what this test is about (a tombstone, no account).
    await fx.sync.push();
    // Cloud blob now carries a tombstone, no gradescope account.

    // Device B: restore (gets the post-deletion state) — should have no
    // gradescope binding.
    final fx2 = await _Fixture.withSession(server: fx.server);
    await fx2.sync.restoreWithMasterPassword('pw');
    expect(
      fx2.tpAuth.account(ThirdPartyPlatform.gradescope),
      isNull,
      reason: 'tombstone on device A must remove the binding on device B',
    );
  });
  test('a push keeps what a newer build wrote in the cloud', () async {
    final ecard = _EcardStore(null);
    final fx = await _Fixture.withSession(ecard: ecard);
    // What a newer build left behind: the eCard login parameter plus a field
    // this build has never heard of.
    const futureField = {'accountList': ['one', 'two']};
    final seeded = SyncEnvelope(
      v: 3,
      accounts: const [],
      tombstones: const [],
      ecard: EcardSyncBinding(
        openId: 'SYNTHETIC_OPENID_0001',
        updatedAt: DateTime.utc(2026),
        deviceId: 'newer-device',
      ),
      unknown: const {'futureField': futureField},
    ).encode();
    fx.server.properties['techpie_sync'] =
        await SyncCrypto.encryptWithSalt(seeded, 'pw');

    // This device restores (adopting the binding) and then pushes its own
    // state back.
    final outcome = await fx.sync.restoreWithMasterPassword('pw');
    expect(outcome.ok, isTrue);
    expect(ecard.value?.openId, 'SYNTHETIC_OPENID_0001');
    await fx.sync.push();

    final blob = fx.server.properties['techpie_sync']!;
    final plain = await SyncCrypto.decryptWithSalt(blob, 'pw');
    expect(plain, isNotNull);
    final written = jsonDecode(plain!) as Map<String, dynamic>;
    expect(
      written['futureField'],
      futureField,
      reason: 'a field this build cannot read must survive its push',
    );
    expect(written['v'], SyncSchema.current);
  });

  group('SyncService forward-version protection', () {
    test('newer schema backup restores read-only and blocks uploads from clobbering cloud data', () async {
      final futureVersion = SyncSchema.current + 1;
      final fx = await _Fixture.withSession();
      final futurePlain = jsonEncode({
        'v': futureVersion,
        'futureTopLevel': {'feature': 'v5'},
        'accounts': [
          {
            'platform': 'canvas_future',
            'account': 'alice@future.edu',
            'token': 'canvas-secret',
            'boundAt': '2026-03-01T00:00:00.000Z',
            'updatedAt': '2026-03-01T00:00:00.000Z',
            'deviceId': 'dev-v5',
          },
          {
            'platform': 'gradescope',
            'account': 'alice@school.edu',
            'token': 'gs-from-v5',
            'boundAt': '2026-03-01T00:00:00.000Z',
            'updatedAt': '2026-03-01T00:00:00.000Z',
            'deviceId': 'dev-v5',
          },
        ],
        'tombstones': const <dynamic>[],
      });
      final seededBlob = await SyncCrypto.encryptWithSalt(futurePlain, 'pw');
      fx.server.properties['techpie_sync'] = seededBlob;

      // Restoring adopts compatible accounts locally without writing back.
      final restored = await fx.sync.restoreWithMasterPassword('pw');
      expect(restored.ok, isTrue);
      expect(restored.message, contains('更新版本'));
      expect(fx.tpAuth.account(ThirdPartyPlatform.gradescope)?.token, 'gs-from-v5');
      expect(fx.sync.remoteSchemaTooNew, isTrue);
      expect(fx.sync.remoteNewerSchemaVersion, futureVersion);
      expect(fx.server.backupWriteCount, 0);
      expect(fx.server.properties['techpie_sync'], seededBlob);

      // Local mutations and explicit push must NOT overwrite or downgrade the v5 cloud backup.
      await fx.tpAuth.replaceAll([
        ...fx.tpAuth.accounts,
        ThirdPartyAccount(
          platform: ThirdPartyPlatform.hydro,
          account: 'local-hydro',
          token: 'hydro-tok',
          boundAt: DateTime.utc(2026, 3, 2),
          updatedAt: DateTime.utc(2026, 3, 2),
          deviceId: 'dev-v4',
        ),
      ]);
      final pushed = await fx.sync.push();
      expect(pushed.ok, isFalse);
      expect(pushed.msg, contains('更新版本'));
      expect(fx.server.backupWriteCount, 0);
      expect(fx.server.properties['techpie_sync'], seededBlob);

      // Pull also stays strictly read-only even though local has an un-uploaded Hydro binding.
      final pulled = await fx.sync.pull();
      expect(pulled.ok, isTrue);
      expect(pulled.message, contains('更新版本'));
      expect(fx.server.backupWriteCount, 0);
      expect(fx.server.properties['techpie_sync'], seededBlob);
      expect(fx.tpAuth.account(ThirdPartyPlatform.hydro)?.token, 'hydro-tok');
    });

    test('minReaderVersion higher than current rejects restore, pull, and push cleanly', () async {
      final futureVersion = SyncSchema.current + 1;
      final server = _FakeCasdoor();
      final incompatiblePlain = jsonEncode({
        'v': futureVersion,
        'minReaderVersion': futureVersion,
        'accounts': {'breakingNewLayout': true},
      });
      final seededBlob = await SyncCrypto.encryptWithSalt(incompatiblePlain, 'pw');
      server.properties['techpie_sync'] = seededBlob;

      // Fresh device cannot restore an unreadable breaking schema.
      final fresh = await _Fixture.withSession(server: server);
      final restoreOutcome = await fresh.sync.restoreWithMasterPassword('pw');
      expect(restoreOutcome.ok, isFalse);
      expect(restoreOutcome.message, contains('更新版本'));
      expect(restoreOutcome.message, isNot(contains('格式损坏')));
      expect(fresh.sync.enabled, isFalse);
      expect(fresh.sync.hasLocalKey, isFalse);
      expect(fresh.sync.remoteSchemaTooNew, isTrue);
      expect(fresh.sync.remoteNewerSchemaVersion, futureVersion);
      expect(server.backupWriteCount, 0);

      // Already-configured device with cached key keeps its local bindings untouched.
      final existing = await _Fixture.withSession();
      await existing.tpAuth.replaceAll([
        ThirdPartyAccount(
          platform: ThirdPartyPlatform.gradescope,
          account: 'local@school.edu',
          token: 'local-gs',
          boundAt: DateTime.utc(2026, 3, 1),
        ),
      ]);
      expect((await existing.sync.setupWithMasterPassword('pw')).ok, isTrue);
      final writesBefore = existing.server.backupWriteCount;
      // Another newer device upgrades the cloud blob using the same salt/key.
      final salt = SyncCrypto.extractSalt(existing.server.properties['techpie_sync']!)!;
      final derived = await SyncCrypto.deriveKey('pw', salt);
      final upgradedInner = await SyncCrypto.encrypt(incompatiblePlain, derived);
      final upgradedBlob = '${base64.encode(salt)}.$upgradedInner';
      existing.server.properties['techpie_sync'] = upgradedBlob;

      final pullOutcome = await existing.sync.pull();
      expect(pullOutcome.ok, isFalse);
      expect(pullOutcome.message, contains('更新版本'));
      expect(existing.tpAuth.account(ThirdPartyPlatform.gradescope)?.token, 'local-gs');
      expect(existing.sync.remoteSchemaTooNew, isTrue);
      expect(existing.sync.remoteNewerSchemaVersion, futureVersion);
      expect(existing.server.backupWriteCount, writesBefore);

      final pushOutcome = await existing.sync.push();
      expect(pushOutcome.ok, isFalse);
      expect(pushOutcome.msg, contains('更新版本'));
      expect(existing.server.backupWriteCount, writesBefore);
      expect(existing.server.properties['techpie_sync'], upgradedBlob);
    });

    test('same-version push preserves unknown platform records, extra fields, and unparseable ecard', () async {
      final fx = await _Fixture.withSession();
      final seededPlain = jsonEncode({
        'v': SyncSchema.current,
        'ecard': {
          'openid': 'future-openid-1234567890',
          'channel': 'campus_nfc_future',
          'updatedAt': '2026-03-01T00:00:00.000Z',
          'deviceId': 'dev-other',
        },
        'accounts': [
          {
            'platform': 'canvas_future',
            'account': 'alice@canvas.edu',
            'token': 'canvas-tok',
            'boundAt': '2026-03-01T00:00:00.000Z',
            'updatedAt': '2026-03-01T00:00:00.000Z',
            'deviceId': 'dev-other',
          },
          {
            'platform': 'gradescope',
            'account': 'alice@school.edu',
            'token': 'gs-tok',
            'boundAt': '2026-03-01T00:00:00.000Z',
            'updatedAt': '2026-03-01T00:00:00.000Z',
            'deviceId': 'dev-other',
            'futureAccountFlag': true,
          },
        ],
        'tombstones': [
          {
            'platform': 'moodle_future',
            'deletedAt': '2026-03-01T00:00:00.000Z',
            'deviceId': 'dev-other',
          },
        ],
      });
      fx.server.properties['techpie_sync'] =
          await SyncCrypto.encryptWithSalt(seededPlain, 'pw');

      expect((await fx.sync.restoreWithMasterPassword('pw')).ok, isTrue);
      await fx.tpAuth.replaceAll([
        ...fx.tpAuth.accounts,
        ThirdPartyAccount(
          platform: ThirdPartyPlatform.hydro,
          account: 'alice_hydro',
          token: 'hydro-tok',
          boundAt: DateTime.utc(2026, 3, 2),
          updatedAt: DateTime.utc(2026, 3, 2),
          deviceId: 'dev-local',
        ),
      ]);
      expect((await fx.sync.push()).ok, isTrue);

      final plain = (await SyncCrypto.decryptWithSalt(
        fx.server.properties['techpie_sync']!,
        'pw',
      ))!;
      final written = jsonDecode(plain) as Map<String, dynamic>;
      expect((written['ecard'] as Map)['channel'], 'campus_nfc_future');
      final accounts = (written['accounts'] as List).cast<Map<String, dynamic>>();
      final tombstones = (written['tombstones'] as List).cast<Map<String, dynamic>>();
      expect(
        accounts.firstWhere((a) => a['platform'] == 'canvas_future')['token'],
        'canvas-tok',
      );
      expect(
        accounts.firstWhere((a) => a['platform'] == 'gradescope')['futureAccountFlag'],
        isTrue,
      );
      expect(
        accounts.firstWhere((a) => a['platform'] == 'hydro')['token'],
        'hydro-tok',
      );
      expect(
        tombstones.where((t) => t['platform'] == 'moodle_future'),
        hasLength(1),
      );
    });

    test('write requests send schemaVersion/allowDowngrade and handle server HTTP 426', () async {
      final fx = await _Fixture.withSession();
      expect((await fx.sync.setupWithMasterPassword('pw')).ok, isTrue);
      expect(fx.server.lastWriteBody?['schemaVersion'], SyncSchema.current);
      expect(fx.server.lastWriteBody?.containsKey('allowDowngrade'), isFalse);

      // Push sends schemaVersion without allowDowngrade.
      await fx.tpAuth.replaceAll([
        ThirdPartyAccount(
          platform: ThirdPartyPlatform.gradescope,
          account: 'a@school.edu',
          token: 'gs-1',
          boundAt: DateTime.utc(2026, 3, 1),
        ),
      ]);
      expect((await fx.sync.push()).ok, isTrue);
      expect(fx.server.lastWriteBody?['schemaVersion'], SyncSchema.current);
      expect(fx.server.lastWriteBody?.containsKey('allowDowngrade'), isFalse);

      // If the server rejects a write with HTTP 426 (schema too new), sync
      // stops without retrying and surfaces remoteSchemaTooNew.
      fx.server.forceSchemaTooNewVersion = SyncSchema.current + 1;
      final writesBefore = fx.server.backupWriteCount;
      final blocked = await fx.sync.push();
      expect(blocked.ok, isFalse);
      expect(blocked.httpStatus, 426);
      expect(blocked.msg, contains('v${SyncSchema.current + 1}'));
      expect(fx.sync.remoteSchemaTooNew, isTrue);
      expect(fx.sync.remoteNewerSchemaVersion, SyncSchema.current + 1);
      expect(fx.server.backupWriteCount, writesBefore + 1);

      // Confirmed setup overwrite sends allowDowngrade: true and clears the flag.
      fx.server.forceSchemaTooNewVersion = null;
      final fresh = await _Fixture.withSession(server: fx.server);
      final preview = await fresh.sync.inspectRemoteBackup();
      final overwritten = await fresh.sync.setupWithMasterPassword(
        'new-pw',
        confirmedBackup: preview,
      );
      expect(overwritten.ok, isTrue);
      expect(fx.server.lastWriteBody?['schemaVersion'], SyncSchema.current);
      expect(fx.server.lastWriteBody?['allowDowngrade'], isTrue);
    });
  });

  group('SyncService 401 forced renewal classification', () {
    test('reports network failure rather than expired when refresh hits SocketException', () async {
      final server = _FakeCasdoor()..rejectUpdateUserWith401 = true;
      final fx = await _Fixture.withSession(
        server: server,
        refreshToken: 'rt-1',
        uniAuth: UniAuthService(
          refreshRequest: (_) async => throw const SocketException('offline'),
        ),
      );
      final res = await fx.sync.setupWithMasterPassword('pw');
      expect(res.ok, isFalse);
      expect(res.message, contains('网络异常'));
      expect(res.message, isNot(contains('登录已过期')));
    });

    test('reports login expired when refresh gets 400 invalid_grant', () async {
      final server = _FakeCasdoor()..rejectUpdateUserWith401 = true;
      final fx = await _Fixture.withSession(
        server: server,
        refreshToken: 'rt-1',
        uniAuth: UniAuthService(
          refreshRequest: (_) async => http.Response(
            jsonEncode({'error': 'invalid_grant', 'error_description': 'revoked'}),
            400,
          ),
        ),
      );
      final res = await fx.sync.setupWithMasterPassword('pw');
      expect(res.ok, isFalse);
      expect(res.message, contains('登录已过期，请重新登录'));
    });

    test('retries the backup write with a renewed access token when refresh succeeds', () async {
      final server = _FakeCasdoor()..requiredUpdateToken = 'fresh-at';
      final fx = await _Fixture.withSession(
        server: server,
        refreshToken: 'rt-1',
        uniAuth: UniAuthService(
          refreshRequest: (_) async => http.Response(
            jsonEncode({
              'access_token': 'fresh-at',
              'refresh_token': 'rt-2',
              'expires_in': 3600,
            }),
            200,
          ),
        ),
      );
      final res = await fx.sync.setupWithMasterPassword('pw');
      expect(res.ok, isTrue);
      expect(fx.auth.session?.geekpieToken, 'fresh-at');
      expect(fx.auth.session?.geekpieRefreshToken, 'rt-2');
    });
  });

  test('multi-device push preserves remote Gradescope and Hydro bindings and adopts them locally',
      () async {
    // Device A binds Gradescope and sets up cloud sync.
    final devA = await _Fixture.withSession();
    await devA.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.gradescope,
        account: 'alice@shanghaitech.edu.cn',
        token: 'gs-token-devA',
        boundAt: DateTime.utc(2026, 2, 1),
        updatedAt: DateTime.utc(2026, 2, 1),
        deviceId: 'devA',
      ),
    ]);
    expect((await devA.sync.setupWithMasterPassword('pw')).ok, isTrue);

    // Device B restores, then Device A updates Gradescope to a newer token and pushes,
    // while Device B binds Hydro offline and pushes BEFORE pulling.
    final devB = await _Fixture.withSession(server: devA.server);
    expect((await devB.sync.restoreWithMasterPassword('pw')).ok, isTrue);

    await devA.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.gradescope,
        account: 'alice@shanghaitech.edu.cn',
        token: 'gs-token-devA-v2',
        boundAt: DateTime.utc(2026, 2, 1),
        updatedAt: DateTime.utc(2026, 2, 5),
        deviceId: 'devA',
      ),
    ]);
    expect((await devA.sync.push()).ok, isTrue);

    // Device B only has Hydro locally (simulate offline bind without Gradescope).
    await devB.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.hydro,
        account: 'alice_hydro',
        token: 'hydro-sid-devB',
        hydroOrigin: 'https://acm.shanghaitech.edu.cn',
        hydroDomains: const ['cs101'],
        boundAt: DateTime.utc(2026, 2, 6),
        updatedAt: DateTime.utc(2026, 2, 6),
        deviceId: 'devB',
      ),
    ]);
    expect((await devB.sync.push()).ok, isTrue);

    // Cloud blob MUST retain BOTH Gradescope (v2) and Hydro, and Device B adopts Gradescope locally!
    final plain = (await SyncCrypto.decryptWithSalt(
      devA.server.properties['techpie_sync']!,
      'pw',
    ))!;
    final cloud = SyncEnvelope.decode(plain)!;
    expect(
      cloud.accounts.map((a) => a.platform).toSet(),
      {ThirdPartyPlatform.gradescope, ThirdPartyPlatform.hydro},
    );
    expect(
      devB.tpAuth.account(ThirdPartyPlatform.gradescope)?.token,
      'gs-token-devA-v2',
    );
    expect(
      devB.tpAuth.account(ThirdPartyPlatform.hydro)?.token,
      'hydro-sid-devB',
    );
  });

  test('probeRemoteBackup surfaces needsRestore on a fresh device and clearLocalStateOnLogout isolates users',
      () async {
    final devA = await _Fixture.withSession();
    await devA.tpAuth.replaceAll([
      ThirdPartyAccount(
        platform: ThirdPartyPlatform.gradescope,
        account: 'alice@b',
        token: 'gs-a',
        boundAt: DateTime.utc(2026),
      ),
    ]);
    expect((await devA.sync.setupWithMasterPassword('pw')).ok, isTrue);

    // Fresh device logs in: sync is not enabled yet, probeRemoteBackup detects backup.
    final fresh = await _Fixture.withSession(server: devA.server);
    expect(fresh.sync.enabled, isFalse);
    expect(fresh.sync.needsRestore, isFalse);
    expect(await fresh.sync.probeRemoteBackup(), isTrue);
    expect(fresh.sync.needsRestore, isTrue);
    expect(fresh.sync.enabled, isFalse);

    // Restoring clears needsRestore and enables sync.
    expect((await fresh.sync.restoreWithMasterPassword('pw')).ok, isTrue);
    expect(fresh.sync.needsRestore, isFalse);
    expect(fresh.sync.enabled, isTrue);
    expect(fresh.sync.hasLocalKey, isTrue);

    // Logout clears local key & sync_enabled without deleting Casdoor's backup.
    await fresh.sync.clearLocalStateOnLogout();
    expect(fresh.sync.enabled, isFalse);
    expect(fresh.sync.hasLocalKey, isFalse);
    expect(fresh.sync.needsRestore, isFalse);
    expect(await fresh.storage.loadSyncMasterKey(), isNull);
    expect(devA.server.properties['techpie_sync'], isNotNull);
  });

  group('SyncService account read 401 renewal, 401 body preservation, and logout guard', () {
    test('Casdoor missing access token in HTTP 200 renews once, then reads the backup', () async {
      final server = _FakeCasdoor()
        ..requiredGetAccountToken = 'fresh'
        ..accountRejection = "Access token doesn't exist in database";
      var renewals = 0;
      final fx = await _Fixture.withSession(
        server: server,
        refreshToken: 'refresh',
        uniAuth: UniAuthService(
          refreshRequest: (_) async {
            renewals++;
            return http.Response('{"access_token":"fresh","expires_in":3600}', 200);
          },
        ),
      );
      server.properties['techpie_sync'] = await SyncCrypto.encryptWithSalt(
        jsonEncode({'v': SyncSchema.current, 'accounts': <Object>[]}),
        'pw',
      );
      expect(await fx.sync.probeRemoteBackup(), isTrue);
      expect(renewals, 1);
      expect(server.backupWriteCount, 0);

      server.requiredGetAccountToken = 'rejected-again';
      final rejected = await fx.sync.restoreWithMasterPassword('pw');
      expect(rejected.ok, isFalse);
      expect(rejected.message, contains('重新登录'));
      expect(renewals, 2);
      expect(server.backupWriteCount, 0);

      server.accountRejection = 'unrelated server error';
      final unrelated = await fx.sync.restoreWithMasterPassword('pw');
      expect(unrelated.ok, isFalse);
      expect(unrelated.message, isNot(contains('已过期')));
      expect(renewals, 2);
      expect(server.backupWriteCount, 0);
    });


    test('renews expired access token on 401 get-account across probe, pull, and push', () async {
      final server = _FakeCasdoor();
      final devA = await _Fixture.withSession(server: server);
      devA.tpAuth.onBindingsChanged = null;
      await devA.tpAuth.replaceAll([
        ThirdPartyAccount(
          platform: ThirdPartyPlatform.gradescope,
          account: 'alice@example.edu',
          token: 'gs-1',
          boundAt: DateTime.utc(2026, 2, 1),
          updatedAt: DateTime.utc(2026, 2, 1),
          deviceId: 'devA',
        ),
      ]);
      expect((await devA.sync.setupWithMasterPassword('pw')).ok, isTrue);

      var refreshCount = 0;
      final fx = await _Fixture.withSession(
        server: server,
        refreshToken: 'rt-1',
        uniAuth: UniAuthService(
          refreshRequest: (_) async {
            refreshCount++;
            return http.Response(
              jsonEncode({
                'access_token': 'fresh-at-$refreshCount',
                'refresh_token': 'rt-${refreshCount + 1}',
                'expires_in': 3600,
              }),
              200,
            );
          },
        ),
      );
      fx.tpAuth.onBindingsChanged = null;

      server.requiredGetAccountToken = 'fresh-at-1';
      expect(await fx.sync.probeRemoteBackup(), isTrue);
      expect(fx.auth.session?.geekpieToken, 'fresh-at-1');

      server.requiredGetAccountToken = 'fresh-at-2';
      server.requiredUpdateToken = 'fresh-at-2';
      expect((await fx.sync.restoreWithMasterPassword('pw')).ok, isTrue);
      expect(fx.auth.session?.geekpieToken, 'fresh-at-2');

      // Update cloud blob from devA while temporarily allowing devA's token on write.
      server.requiredGetAccountToken = null;
      server.requiredUpdateToken = null;
      await devA.tpAuth.replaceAll([
        ThirdPartyAccount(
          platform: ThirdPartyPlatform.gradescope,
          account: 'alice@example.edu',
          token: 'gs-2',
          boundAt: DateTime.utc(2026, 2, 1),
          updatedAt: DateTime.utc(2026, 2, 2),
          deviceId: 'devA',
        ),
      ]);
      expect((await devA.sync.push()).ok, isTrue);

      server.requiredGetAccountToken = 'fresh-at-3';
      server.requiredUpdateToken = 'fresh-at-3';
      await fx.sync.pull();
      expect(fx.auth.session?.geekpieToken, 'fresh-at-3');
      expect(fx.tpAuth.account(ThirdPartyPlatform.gradescope)?.token, 'gs-2');

      await fx.tpAuth.replaceAll([
        ...fx.tpAuth.accounts,
        ThirdPartyAccount(
          platform: ThirdPartyPlatform.hydro,
          account: 'hydro-1',
          token: 'h-1',
          boundAt: DateTime.utc(2026, 2, 3),
          updatedAt: DateTime.utc(2026, 2, 3),
          deviceId: 'fx',
        ),
      ]);
      server.requiredGetAccountToken = 'fresh-at-4';
      server.requiredUpdateToken = 'fresh-at-4';
      final pushRes = await fx.sync.push();
      expect(pushRes.ok, isTrue);
      expect(fx.auth.session?.geekpieToken, 'fresh-at-4');
    });

    test('preserves 401 status and expired message when retried write still gets plain-text 401', () async {
      final server = _FakeCasdoor();
      final fx = await _Fixture.withSession(
        server: server,
        refreshToken: 'rt-1',
        uniAuth: UniAuthService(
          refreshRequest: (_) async => http.Response(
            jsonEncode({
              'access_token': 'fresh-at',
              'refresh_token': 'rt-2',
              'expires_in': 3600,
            }),
            200,
          ),
        ),
      );
      expect((await fx.sync.setupWithMasterPassword('pw')).ok, isTrue);

      server.rejectUpdateUserWith401 = true;
      final res = await fx.sync.push();
      expect(res.ok, isFalse);
      expect(res.httpStatus, 401);
      expect(res.msg, contains('登录已过期'));
      expect(res.msg, isNot(contains('云同步服务暂不可用')));
    });

    test('aborts cleanly without re-persisting state if primary account logs out mid-push', () async {
      final fx = await _Fixture.withSession();
      fx.auth.onLogout = fx.sync.clearLocalStateOnLogout;
      fx.tpAuth.onBindingsChanged = null;
      await fx.tpAuth.replaceAll([
        ThirdPartyAccount(
          platform: ThirdPartyPlatform.gradescope,
          account: 'alice@example.edu',
          token: 'gs-1',
          boundAt: DateTime.utc(2026, 2, 1),
          updatedAt: DateTime.utc(2026, 2, 1),
        ),
      ]);
      expect((await fx.sync.setupWithMasterPassword('pw')).ok, isTrue);

      await fx.tpAuth.replaceAll([
        ThirdPartyAccount(
          platform: ThirdPartyPlatform.hydro,
          account: 'hydro-1',
          token: 'h-1',
          boundAt: DateTime.utc(2026, 2, 2),
          updatedAt: DateTime.utc(2026, 2, 2),
        ),
      ]);
      fx.server.pauseNextWrite();
      final release = fx.server.releaseNextWrite!;
      final pendingPush = fx.sync.push();
      await fx.server.nextWriteStarted!.future;

      await fx.auth.logout();
      release.complete();

      final pushRes = await pendingPush;
      expect(pushRes.ok, isFalse);
      expect(fx.sync.enabled, isFalse);
      expect(fx.sync.hasLocalKey, isFalse);
      expect(fx.sync.lastSyncAt, isNull);
      expect(fx.storage.syncLastAt ?? '', isEmpty);
      expect(fx.storage.loadThirdPartyTombstones(), isEmpty);
    });

    test('pull heals a Passkey-poisoned gradescope cloud entry and re-uploads a clean backup', () async {
      final fx = await _Fixture.withSession();
      expect((await fx.sync.setupWithMasterPassword('synthetic-password')).ok, isTrue);
      final writesBefore = fx.server.backupWriteCount;

      final idsBinding = IdsSyncBinding(
        credential: FakeIdsClient.key('synthetic-student'),
        updatedAt: DateTime.utc(2026, 11, 23, 11, 16, 46),
        deviceId: 'legacy-dev',
      );
      final idsJson = idsBinding.toAccount().toJson();
      final poisonedGradescopeJson = {
        ...idsJson,
        'platform': 'gradescope',
      };
      final rawPlaintext = jsonEncode({
        'v': SyncSchema.current,
        'accounts': [poisonedGradescopeJson, idsJson],
        'tombstones': <Object>[],
      });
      final cachedKey = await CachedSyncKey.fromStorageString(
        await fx.storage.loadSyncMasterKey(),
      );
      final encryptedInner = await SyncCrypto.encrypt(rawPlaintext, cachedKey!.key);
      fx.server.properties['techpie_sync'] =
          '${base64.encode(cachedKey.salt)}.$encryptedInner';

      final outcome = await fx.sync.pull();

      expect(outcome.ok, isTrue);
      expect(fx.tpAuth.account(ThirdPartyPlatform.gradescope), isNull);
      expect(outcome.message, contains('IDS'));
      expect(outcome.message, isNot(contains('Gradescope')));
      expect(fx.tpAuth.hasIdsBinding, isTrue);
      expect(fx.server.backupWriteCount, writesBefore + 1);

      // Re-decrypt the uploaded Casdoor blob to verify the poisoned gradescope slot is gone.
      final updatedBlob = fx.server.properties['techpie_sync']!;
      final decrypted = await SyncCrypto.decrypt(
        updatedBlob.substring(updatedBlob.indexOf('.') + 1),
        cachedKey.key,
      );
      final uploadedJson = jsonDecode(decrypted!) as Map<String, dynamic>;
      final uploadedAccounts = (uploadedJson['accounts'] as List).cast<Map<String, dynamic>>();
      expect(uploadedAccounts.map((a) => a['platform']), ['ids']);
      final fresh = await _Fixture.withSession(server: fx.server);
      final restored = await fresh.sync.restoreWithMasterPassword('synthetic-password');
      expect(restored.ok, isTrue);
      expect(restored.message, contains('IDS'));
      expect(restored.message, isNot(contains('Gradescope')));
    });

    test('pull healing preserves unknown future platforms in same-schema backup', () async {
      final fx = await _Fixture.withSession();
      expect((await fx.sync.setupWithMasterPassword('synthetic-password')).ok, isTrue);
      final writesBefore = fx.server.backupWriteCount;

      final idsJson = IdsSyncBinding(
        credential: FakeIdsClient.key('synthetic-student'),
        updatedAt: DateTime.utc(2026, 11, 23, 11, 16, 46),
        deviceId: 'legacy-dev',
      ).toAccount().toJson();
      final poisonedGradescopeJson = {
        ...idsJson,
        'platform': 'gradescope',
      };
      final futurePlatformJson = {
        'platform': 'canvas_future',
        'account': 'alice@canvas.edu',
        'token': 'canvas-tok',
        'boundAt': '2026-11-23T11:16:46.000Z',
        'updatedAt': '2026-11-23T11:16:46.000Z',
        'deviceId': 'devFuture',
      };
      final rawPlaintext = jsonEncode({
        'v': SyncSchema.current,
        'accounts': [poisonedGradescopeJson, futurePlatformJson],
        'tombstones': <Object>[],
      });
      final cachedKey = await CachedSyncKey.fromStorageString(
        await fx.storage.loadSyncMasterKey(),
      );
      final encryptedInner = await SyncCrypto.encrypt(rawPlaintext, cachedKey!.key);
      fx.server.properties['techpie_sync'] =
          '${base64.encode(cachedKey.salt)}.$encryptedInner';

      final outcome = await fx.sync.pull();
      expect(outcome.ok, isTrue);
      expect(fx.server.backupWriteCount, writesBefore + 1);

      final updatedBlob = fx.server.properties['techpie_sync']!;
      final decrypted = await SyncCrypto.decrypt(
        updatedBlob.substring(updatedBlob.indexOf('.') + 1),
        cachedKey.key,
      );
      final uploadedAccounts = ((jsonDecode(decrypted!) as Map<String, dynamic>)['accounts'] as List)
          .cast<Map<String, dynamic>>();
      expect(uploadedAccounts.map((a) => a['platform']).toSet(), {'ids', 'canvas_future'});
    });

    test('pull never sanitizes or re-uploads a newer-schema backup with empty-token accounts', () async {
      final futureVersion = SyncSchema.current + 1;
      final fx = await _Fixture.withSession();
      expect((await fx.sync.setupWithMasterPassword('synthetic-password')).ok, isTrue);
      final writesBefore = fx.server.backupWriteCount;

      final rawPlaintext = jsonEncode({
        'v': futureVersion,
        'accounts': [
          {
            'platform': 'gradescope',
            'account': 'future@example.edu',
            'token': '',
            'autoRenew': false,
            'futureOAuth': {'refreshToken': 'rt-v5'},
            'boundAt': '2027-02-01T00:00:00.000Z',
            'updatedAt': '2027-02-01T00:00:00.000Z',
            'deviceId': 'dev-v5',
          },
          {
            'platform': 'hydro',
            'account': 'alice_hydro',
            'token': 'hydro-v5-tok',
            'boundAt': '2027-02-01T00:00:00.000Z',
            'updatedAt': '2027-02-01T00:00:00.000Z',
            'deviceId': 'dev-v5',
          },
        ],
        'tombstones': <Object>[],
      });
      final cachedKey = await CachedSyncKey.fromStorageString(
        await fx.storage.loadSyncMasterKey(),
      );
      final encryptedInner = await SyncCrypto.encrypt(rawPlaintext, cachedKey!.key);
      final seededBlob = '${base64.encode(cachedKey.salt)}.$encryptedInner';
      fx.server.properties['techpie_sync'] = seededBlob;

      final outcome = await fx.sync.pull();
      expect(outcome.ok, isTrue);
      expect(outcome.message, contains('更新版本'));
      expect(fx.tpAuth.account(ThirdPartyPlatform.hydro)?.token, 'hydro-v5-tok');
      expect(fx.tpAuth.account(ThirdPartyPlatform.gradescope), isNull);
      expect(fx.sync.remoteSchemaTooNew, isTrue);
      expect(fx.sync.remoteNewerSchemaVersion, futureVersion);
      expect(fx.server.backupWriteCount, writesBefore);
      expect(fx.server.properties['techpie_sync'], seededBlob);
    });

    test('loadThirdPartyAccount purges a Passkey-poisoned gradescope slot and its stale renew state', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({
        'third_party_gradescope': jsonEncode({
          ...IdsSyncBinding(
            credential: FakeIdsClient.key('synthetic-student'),
            updatedAt: DateTime.utc(2026, 11, 23, 11, 16, 46),
            deviceId: 'legacy-dev',
          ).toAccount().toJson(),
          'platform': 'gradescope',
        }),
      });
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await storage.saveNextRenewTimestamp('gradescope', DateTime.utc(2027, 10, 24));
      await storage.saveRenewStatus(
        'gradescope',
        RenewStatus(at: DateTime.utc(2026, 11, 23), success: true),
      );

      final loaded = await storage.loadThirdPartyAccount(ThirdPartyPlatform.gradescope);
      expect(loaded, isNull);
      expect(storage.loadNextRenewTimestamp('gradescope'), isNull);
      expect(storage.loadRenewStatus('gradescope'), isNull);
      expect(
        await const FlutterSecureStorage().read(key: 'third_party_gradescope'),
        isNull,
      );
    });
  });
}

// ---------------------------------------------------------------------------
// Test fixture: in-memory Casdoor stand-in + real services backed by it.
// ---------------------------------------------------------------------------

/// In-memory Casdoor reads and versioned TechPie writes.
class _FakeCasdoor {
  final Map<String, String> properties = {};
  bool failNextAccountRead = false;
  int backupWriteCount = 0;
  Map<String, dynamic>? lastWriteBody;
  int? forceSchemaTooNewVersion;
  Completer<void>? nextReadStarted;
  Completer<void>? releaseNextRead;

  void pauseNextRead() {
    nextReadStarted = Completer<void>();
    releaseNextRead = Completer<void>();
  }
  bool rejectUpdateUserWith401 = false;
  String? requiredUpdateToken;
  String? requiredGetAccountToken;
  String? accountRejection;
  Completer<void>? nextWriteStarted;
  Completer<void>? releaseNextWrite;
  void pauseNextWrite() {
    nextWriteStarted = Completer<void>();
    releaseNextWrite = Completer<void>();
  }

  http.Client toHttpClient() {
    return MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/get-account') {
        if (failNextAccountRead) {
          failNextAccountRead = false;
          return http.Response('Unavailable', 503);
        }
        if (requiredGetAccountToken != null &&
            request.headers['Authorization'] != 'Bearer $requiredGetAccountToken') {
          if (accountRejection case final message?) {
            return http.Response(jsonEncode({'status': 'error', 'msg': message, 'data': null}), 200);
          }
          return http.Response('Unauthorized', 401);
        }
        final body = jsonEncode({
          'status': 'ok',
          'data': {
            'owner': 'geekpie',
            'name': 'user',
            'id': 'geekpie/user',
            'properties': Map<String, String>.from(properties),
          },
        });
        if (nextReadStarted case final started? when !started.isCompleted) {
          started.complete();
          await releaseNextRead!.future;
        }
        return http.Response(body, 200);
      }
      if (request.method == 'POST' &&
          request.url.path == '/api/sync/backup') {
        backupWriteCount++;
        if (rejectUpdateUserWith401 ||
            (requiredUpdateToken != null &&
                request.headers['Authorization'] != 'Bearer $requiredUpdateToken')) {
          return http.Response('Unauthorized', 401);
        }
        final decoded = jsonDecode(request.body) as Map<String, dynamic>;
        lastWriteBody = decoded;
        final pause = releaseNextWrite;
        if (pause != null) {
          releaseNextWrite = null;
          nextWriteStarted!.complete();
          await pause.future;
        }
        if (decoded['expected'] != properties['techpie_sync']) {
          return http.Response(jsonEncode({'success': false}), 409);
        }
        if (forceSchemaTooNewVersion != null && decoded['allowDowngrade'] != true) {
          return http.Response(
            jsonEncode({
              'success': false,
              'code': 'SYNC_SCHEMA_TOO_NEW',
              'schemaVersion': forceSchemaTooNewVersion,
              'error': '云端备份来自更新版本的 TechPie（格式 v$forceSchemaTooNewVersion），请先更新应用后再上传',
            }),
            426,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        final value = decoded['value'] as String?;
        if (value == null) {
          properties.remove('techpie_sync');
        } else {
          properties['techpie_sync'] = value;
        }
        return http.Response(jsonEncode({'success': true}), 200);
      }
      if (request.method == 'POST' && request.url.path == '/api/auth/geekpie') {
        return http.Response(
          jsonEncode({'success': true, 'userId': 'user', 'userName': 'User'}),
          200,
        );
      }
      return http.Response('not found', 404);
    });
  }
}

class _Fixture {
  final StorageService storage;
  final AuthService auth;
  final ThirdPartyAuthService tpAuth;
  final SyncService sync;
  final _FakeCasdoor server;

  _Fixture(this.storage, this.auth, this.tpAuth, this.sync, this.server);

  static Future<_Fixture> withSession({
    _FakeCasdoor? server,
    EcardSyncStore? ecard,
    UniAuthService? uniAuth,
    String? refreshToken,
  }) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = StorageService(prefs);
    await storage.saveSession(
      UserSession(
        userId: 'user',
        userName: 'User',
        schoolName: '上海科技大学',
        createdAt: DateTime.utc(2026),
        geekpieToken: 'fake-geekpie-jwt',
        geekpieRefreshToken: refreshToken,
      ),
    );
    final srv = server ?? _FakeCasdoor();
    final logger = DebugLogger();
    final httpClient = LoggingHttpClient(logger);
    final auth = AuthService(storage, httpClient, uniAuth ?? UniAuthService());
    final tpAuth = ThirdPartyAuthService(storage, httpClient, idsClient: FakeIdsClient());
    final sync = SyncService(auth, tpAuth, storage, client: srv.toHttpClient(), ecard: ecard);
    // Mirror main.dart wiring so tombstones are recorded + pushes fire.
    tpAuth.onBindingsChanged = ({force = false}) {
      return force ? sync.forcePush() : sync.pushIfDue();
    };
    tpAuth.onUnbind = sync.recordTombstone;
    await auth.loadSession();
    await tpAuth.initialize();
    await sync.loadCachedKey();
    return _Fixture(storage, auth, tpAuth, sync, srv);
  }
}

class _EcardStore implements EcardSyncStore {
  _EcardStore(this.value);
  EcardSyncBinding? value;
  Future<void> Function()? beforeLock;

  @override
  Future<EcardSyncBinding?> readSyncBinding() async => value;

  @override
  Future<T> withSyncBindingLock<T>(
    Future<T> Function(Future<void> Function(EcardSyncBinding?) apply) action,
  ) async {
    await beforeLock?.call();
    return action((binding) async {
      value = value?.merge(binding) ?? binding;
    });
  }
}
