import http.client
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
import sqlite3
import tempfile
import threading
import time
import unittest

from announcement_server import FEED, Handler, Unauthorized, initialize, open_db, publish


class AnnouncementFlowTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        path = Path(self.temp.name) / 'news.sqlite'
        db = open_db(path)
        initialize(db)
        db.close()
        self.server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        self.server.db_path = path

        def identity(token):
            if token not in ('account-A', 'account-B'):
                raise Unauthorized()
            return token

        self.server.verify_identity = identity
        thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        thread.start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def request(self, verb, path, headers=None, body=None):
        con = http.client.HTTPConnection(*self.server.server_address, timeout=3)
        try:
            con.request(verb, path, body=body, headers=headers or {})
            res = con.getresponse()
            return res.status, res.read()
        finally:
            con.close()

    def seed_announcement(self, n):
        with open_db(self.server.db_path) as db:
            publish(db, {
                'nonce': f'{n:032x}',
                'title': '公告 ' + str(n),
                'markdown': '**阅读** [链接](https://example.org/)',
                'buttons': [{'label': '查看', 'url': 'https://example.org/'}],
                'minReadSeconds': 3,
            })

    def withdraw_announcement(self, announcement_id):
        with open_db(self.server.db_path) as db:
            db.execute(
                'UPDATE announcement SET withdrawn=COALESCE(withdrawn,?) WHERE id=?',
                (time.time_ns() // 1_000_000, announcement_id),
            )

    def feed(self, token=None):
        status, body = self.request('GET', FEED, {'Authorization': 'Bearer ' + token} if token else {})
        self.assertEqual(status, 200)
        return json.loads(body)['announcements']

    def test_publish_receipt_across_devices_and_withdraw(self):
        self.seed_announcement(1)
        self.seed_announcement(1)
        self.seed_announcement(2)
        account = {'Authorization': 'Bearer account-A'}
        self.assertEqual([r['id'] for r in self.feed('account-A')], [1, 2])
        self.assertEqual(self.feed()[0]['minReadSeconds'], 3)
        self.assertEqual(self.feed()[0]['buttons'][0]['label'], '查看')
        for _ in range(2):
            self.assertEqual(self.request('POST', FEED + '/1/read', account)[0], 204)
        self.assertEqual([r['read'] for r in self.feed('account-A')], [True, False])
        self.assertFalse(self.feed('account-B')[0]['read'])
        self.assertFalse(self.feed()[0]['read'])
        self.withdraw_announcement(1)
        for token in ('account-A', 'account-B', None):
            self.assertEqual([r['id'] for r in self.feed(token)], [2])
        self.assertEqual(self.request('POST', FEED + '/1/read', account)[0], 410)
        self.assertEqual(self.request('POST', FEED + '/999/read', account)[0], 410)
        with sqlite3.connect(self.server.db_path) as db:
            [(stored,)] = db.execute('SELECT reader FROM receipt')
        self.assertIsInstance(stored, bytes)
        self.assertEqual(len(stored), 32)

    def test_public_api_does_not_expose_dashboard_routes(self):
        self.assertEqual(self.request('GET', '/dashboard/announcements')[0], 404)
        self.assertEqual(self.request('POST', '/dashboard/announcements/create')[0], 404)
        self.assertEqual(self.request('POST', FEED + '/1/read')[0], 401)
        self.assertEqual(self.request('GET', FEED, {'Authorization': 'Bearer invalid'})[0], 401)
        self.assertEqual(self.feed(), [])


class SignedSessionTest(unittest.TestCase):
    def test_only_a_signed_techpie_access_token_can_address_its_own_receipts(self):
        try:
            import jwt
            from cryptography.hazmat.primitives.asymmetric import rsa
        except ImportError:
            self.skipTest('PyJWT and cryptography are required by the production service')
        import time
        from types import SimpleNamespace
        from announcement_server import GeekPieIdentity, ISSUER, AUDIENCE
        key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        identity = GeekPieIdentity()
        identity.keys = SimpleNamespace(get_signing_key_from_jwt=lambda _: SimpleNamespace(key=key.public_key()))
        claims = dict(sub='fixture-user', exp=int(time.time()) + 60, aud=AUDIENCE,
                      iss=ISSUER, tokenType='access-token')

        def signed(fields, signing=key):
            return jwt.encode(fields, signing, algorithm='RS256', headers={'kid': 'fixture'})

        self.assertEqual(identity(signed(claims)), 'fixture-user')
        for delta in ({'aud': 'another-app'}, {'iss': 'https://example.test'}, {'exp': 1},
                      {'tokenType': 'refresh-token'}, {'tokenType': 'id-token'}):
            with self.subTest(delta=delta), self.assertRaises(Unauthorized):
                identity(signed(claims | delta))
        with self.assertRaises(Unauthorized):
            identity(signed(claims, rsa.generate_private_key(public_exponent=65537, key_size=2048)))
