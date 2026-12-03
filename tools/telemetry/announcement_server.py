"""Serve TechPie announcements through the Caddy-owned systemd socket."""
import argparse
from contextlib import closing
from hashlib import sha256
import hmac
from html import escape
from http.server import BaseHTTPRequestHandler
import json
import os
from pathlib import Path
import re
import socket
from socketserver import ThreadingUnixStreamServer
import sqlite3
import time
from urllib.parse import parse_qs
from uuid import uuid4

from announcement_admin import parse_create, render_admin

HOSTS = {'techpie.services.geekpie.club', 'manage.techpie.dzhes.app'}
ADMIN = '/dashboard/announcements'
FEED = '/api/announcements'
READ = re.compile(r'/api/announcements/([1-9][0-9]{0,17})/read')
ISSUER = 'https://auth.geekpie.club'
AUDIENCE = '833e27462c104f1f3406'
MAX_FORM = 512 * 1024


class Unauthorized(Exception):
    pass


class IdentityUnavailable(Exception):
    pass


class GeekPieIdentity:
    def __init__(self):
        import jwt
        self.jwt = jwt
        self.keys = jwt.PyJWKClient(ISSUER + '/.well-known/jwks', timeout=5)

    def __call__(self, token):
        jwt = self.jwt
        try:
            header = jwt.get_unverified_header(token)
            if header.get('alg') != 'RS256' or not isinstance(header.get('kid'), str):
                raise Unauthorized()
            key = self.keys.get_signing_key_from_jwt(token)
            claims = jwt.decode(token, key.key, algorithms=['RS256'], audience=AUDIENCE,
                                issuer=ISSUER, options={'require': ['sub', 'exp', 'iss', 'aud']})
        except jwt.exceptions.PyJWKClientConnectionError as exc:
            raise IdentityUnavailable() from exc
        except jwt.PyJWTError as exc:
            raise Unauthorized() from exc
        if (claims.get('tokenType') != 'access-token' or
                not isinstance(claims['sub'], str) or not claims['sub']):
            raise Unauthorized()
        return claims['sub']


def open_db(path):
    db = sqlite3.connect(path, timeout=5)
    db.row_factory = sqlite3.Row
    db.execute('PRAGMA foreign_keys=ON')
    return db


def initialize(db):
    db.execute('PRAGMA journal_mode=WAL')
    db.executescript("""
        CREATE TABLE IF NOT EXISTS announcement (
            id INTEGER PRIMARY KEY, nonce TEXT NOT NULL UNIQUE, title TEXT NOT NULL,
            markdown TEXT NOT NULL, buttons TEXT NOT NULL, min_seconds INTEGER NOT NULL,
            published INTEGER NOT NULL, withdrawn INTEGER
        );
        CREATE TABLE IF NOT EXISTS receipt (
            announcement INTEGER NOT NULL REFERENCES announcement(id), reader BLOB NOT NULL,
            PRIMARY KEY(announcement,reader)
        ) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS identity_key (id INTEGER PRIMARY KEY CHECK(id=1), secret BLOB NOT NULL);
        INSERT OR IGNORE INTO identity_key VALUES (1, randomblob(32));
    """)


def reader_key(db, subject):
    key = db.execute('SELECT secret FROM identity_key WHERE id=1').fetchone()[0]
    return hmac.digest(key, subject.encode(), sha256)


def list_announcements(db, reader=None, admin=False):
    where = '' if admin else 'WHERE a.withdrawn IS NULL'
    rows = db.execute(f"""SELECT a.*, EXISTS(SELECT 1 FROM receipt r
        WHERE r.announcement=a.id AND r.reader=?) AS seen FROM announcement a
        {where} ORDER BY a.id""", (reader,))
    return [dict(id=r['id'], title=r['title'], markdown=r['markdown'], buttons=json.loads(r['buttons']),
                 minReadSeconds=r['min_seconds'], publishedAt=r['published'], read=bool(r['seen']),
                 **({'withdrawnAt': r['withdrawn']} if admin else {})) for r in rows]


def publish(db, record):
    with db:
        db.execute("""INSERT INTO announcement(nonce,title,markdown,buttons,min_seconds,published)
            VALUES(?,?,?,?,?,?) ON CONFLICT(nonce) DO NOTHING""",
                   (record['nonce'], record['title'], record['markdown'], json.dumps(record['buttons']),
                    record['minReadSeconds'], time.time_ns() // 1_000_000))


def acknowledge(db, number, reader):
    # Serialize against withdrawal, including the visibility check and idempotent receipt.
    with db:
        db.execute('BEGIN IMMEDIATE')
        if not db.execute('SELECT 1 FROM announcement WHERE id=? AND withdrawn IS NULL', (number,)).fetchone():
            return False
        db.execute('INSERT OR IGNORE INTO receipt(announcement,reader) VALUES(?,?)', (number, reader))
        return True


class Handler(BaseHTTPRequestHandler):
    timeout = 10

    def log_message(self, *_):
        pass

    def send(self, code, data=b'', mime='application/json; charset=utf-8', *, location=None):
        if isinstance(data, dict):
            data = json.dumps(data, ensure_ascii=False).encode()
        elif isinstance(data, str):
            data = data.encode()
        self.send_response(code)
        self.send_header('Cache-Control', 'private, no-store')
        self.send_header('Content-Type', mime)
        self.send_header('X-Content-Type-Options', 'nosniff')
        self.send_header('Referrer-Policy', 'no-referrer')
        if self.path.startswith(FEED):
            self.send_header('Access-Control-Allow-Origin', '*')
            self.send_header('Access-Control-Allow-Headers', 'Authorization, Content-Type')
            self.send_header('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
        else:
            self.send_header('Content-Security-Policy', "default-src 'none'; style-src 'unsafe-inline'; "
                             "form-action 'self'; frame-ancestors 'none'; base-uri 'none'")
        if location:
            self.send_header('Location', location)
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        if data:
            self.wfile.write(data)

    def identity(self, db, required):
        if 'Authorization' not in self.headers and not required:
            return None
        values = self.headers.get_all('Authorization', [])
        if len(values) != 1 or not re.fullmatch(r'Bearer [a-zA-Z0-9_.-]{1,16384}', values[0]):
            raise Unauthorized()
        return reader_key(db, self.server.verify_identity(values[0][7:]))

    def do_OPTIONS(self):
        self.send(204 if self.path == FEED or READ.fullmatch(self.path) else 404)

    def do_GET(self):
        self.handle_api('GET')

    def do_POST(self):
        self.handle_api('POST')

    def handle_api(self, method):
        try:
            with closing(open_db(self.server.db_path)) as db:
                if method == 'GET' and self.path == FEED:
                    reader = self.identity(db, False)
                    self.send(200, {'announcements': list_announcements(db, reader)})
                elif method == 'POST' and (match := READ.fullmatch(self.path)):
                    reader = self.identity(db, True)
                    self.send(204 if acknowledge(db, int(match[1]), reader) else 410)
                elif self.path in (ADMIN, ADMIN + '/create', ADMIN + '/withdraw'):
                    self.admin(db, method)
                else:
                    self.send(404)
        except Unauthorized:
            self.send(401)
        except (IdentityUnavailable, sqlite3.OperationalError):
            self.send(503)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def admin(self, db, method):
        # Only Caddy can access the socket. It replaces this header after Basic authentication.
        if self.headers.get('X-TechPie-Admin') != 'dzhes':
            return self.send(403)
        if self.path == ADMIN and method == 'GET':
            return self.send(200, render_admin(list_announcements(db, admin=True)[::-1], uuid4().hex),
                             'text/html; charset=utf-8')
        if method != 'POST' or self.path == ADMIN:
            return self.send(405)
        host = self.headers.get('Host', '')
        if host not in HOSTS or self.headers.get('Origin') != 'https://' + host:
            return self.send(403)
        if self.headers.get_content_type() != 'application/x-www-form-urlencoded':
            return self.send(415)
        lengths = self.headers.get_all('Content-Length', [])
        if 'Transfer-Encoding' in self.headers or len(lengths) != 1 or not re.fullmatch('[0-9]{1,9}', lengths[0]):
            return self.send(411)
        length = int(lengths[0])
        if length > MAX_FORM:
            return self.send(413)
        try:
            raw = self.rfile.read(length)
            if len(raw) != length:
                return self.send(400)
            fields = parse_qs(raw.decode(), keep_blank_values=True, errors='strict', max_num_fields=32)
            if self.path.endswith('/create'):
                publish(db, parse_create(fields))
            else:
                ids = fields.get('id', [])
                if len(ids) != 1 or not re.fullmatch('[1-9][0-9]{0,17}', ids[0]):
                    raise ValueError('无效的公告编号。')
                with db:
                    updated = db.execute("""UPDATE announcement SET withdrawn=COALESCE(withdrawn,?)
                        WHERE id=?""", (time.time_ns() // 1_000_000, int(ids[0]))).rowcount
                if not updated:
                    return self.send(404)
        except (ValueError, UnicodeError) as error:
            return self.send(400, '<!doctype html><html lang="zh-CN"><meta charset="utf-8"><title>公告未保存</title>'
                             '<h1>公告未保存</h1><p>' + escape(str(error)) + '</p><a href="' + ADMIN +
                             '">返回公告管理</a></html>', 'text/html; charset=utf-8')
        self.send(303, location=ADMIN)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--db', required=True, type=Path)
    args = parser.parse_args()
    with closing(open_db(args.db)) as db:
        initialize(db)
    if os.environ.get('LISTEN_PID') != str(os.getpid()) or os.environ.get('LISTEN_FDS') != '1':
        parser.error('Start using the techpie-announcements systemd socket.')
    with ThreadingUnixStreamServer('', Handler, bind_and_activate=False) as server:
        server.socket.close()
        server.socket = socket.socket(fileno=3)
        server.db_path = args.db
        server.verify_identity = GeekPieIdentity()
        server.serve_forever()


if __name__ == '__main__':
    main()
