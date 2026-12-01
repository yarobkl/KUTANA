"""Private two-account Development relay. No public catalog or APNs routes."""
from contextlib import contextmanager
import hashlib
import hmac
import json
import re
import secrets
import sqlite3
import time
import uuid

from cryptography.fernet import Fernet
from apple_identity import AppleIdentityRejected, AppleIdentityUnavailable, verify_apple_identity
from development_identity import IdentityRejected, IdentityUnavailable, verify_development_caller

SUB_RE = re.compile(r"[A-Za-z0-9._-]{1,255}")
CLOUD_RE = re.compile(r"[A-Za-z0-9_-]{1,256}")
TOKEN_RE = re.compile(r"[A-Za-z0-9_-]{43}")
TEXTS = {
    "availability": "Bonjour, cet article est-il toujours disponible ?",
    "available": "Bonjour, oui, l’article est toujours disponible.",
    "followUp": "Bonjour, avez-vous pu examiner ma candidature ?",
    "reviewing": "Bonjour, votre candidature est en cours d’examen.",
}
MAX_BODY = 18_432


class ResponseError(Exception):
    def __init__(self, status, code):
        self.status, self.code = status, code


def check(ok, status=400, code="invalid_request"):
    if not ok:
        raise ResponseError(status, code)


def digest(value):
    return hashlib.sha256(value.encode("ascii")).digest()


def read_operation(value):
    check(type(value) is str and len(value) == 36)
    try:
        check(str(uuid.UUID(value)) == value)
    except ValueError:
        raise ResponseError(400, "invalid_request") from None
    return value


class PrivateLink:
    def __init__(self, db, encryption_key, apple_cloud_accounts, cloud_api_token, *,
                 apple_check=verify_apple_identity, cloud_check=verify_development_caller, clock=time.time):
        if (type(apple_cloud_accounts) is not dict or len(apple_cloud_accounts) != 2
                or any(type(a) is not str or type(c) is not str or not SUB_RE.fullmatch(a)
                       or not CLOUD_RE.fullmatch(c) for a, c in apple_cloud_accounts.items())
                or len(set(apple_cloud_accounts.values())) != 2
                or type(cloud_api_token) is not str or not cloud_api_token):
            raise ValueError("two_development_accounts_required")
        self.db = db
        self.box = Fernet(encryption_key)
        self.cloud_api_token = cloud_api_token
        self.members = dict(apple_cloud_accounts)
        self.apple_check, self.cloud_check, self.clock = apple_check, cloud_check, clock
        with self.transaction() as cx:
            cx.execute("CREATE TABLE IF NOT EXISTS challenges (token BLOB PRIMARY KEY, expires INTEGER NOT NULL)")
            cx.execute("CREATE TABLE IF NOT EXISTS sessions (token BLOB PRIMARY KEY, account BLOB NOT NULL, expires INTEGER NOT NULL)")
            cx.execute("CREATE TABLE IF NOT EXISTS messages (seq INTEGER PRIMARY KEY, account BLOB NOT NULL, operation TEXT NOT NULL, event TEXT NOT NULL, payload BLOB NOT NULL, UNIQUE(account,operation))")
            cx.execute("CREATE TABLE IF NOT EXISTS pairing (fingerprint BLOB NOT NULL)")
            fingerprint = hashlib.sha256(json.dumps(sorted(self.members.items()), separators=(",", ":")).encode()).digest()
            stored = cx.execute("SELECT fingerprint FROM pairing").fetchone()
            if stored is None:
                cx.execute("INSERT INTO pairing VALUES (?)", (fingerprint,))
            elif not hmac.compare_digest(stored[0], fingerprint):
                raise ValueError("development_database_pairing_changed")

    @contextmanager
    def transaction(self):
        cx = sqlite3.connect(self.db, isolation_level=None, timeout=3)
        try:
            cx.execute("BEGIN IMMEDIATE")
            yield cx
            cx.commit()
        except BaseException:
            cx.rollback()
            raise
        finally:
            cx.close()

    def now(self):
        return int(self.clock())

    def challenge(self):
        token = secrets.token_hex(32)
        now = self.now()
        with self.transaction() as cx:
            cx.execute("DELETE FROM challenges WHERE expires <= ?", (now,))
            check(cx.execute("SELECT count(*) FROM challenges").fetchone()[0] < 64, 429, "try_later")
            cx.execute("INSERT INTO challenges VALUES (?,?)", (digest(token), now + 90))
        return 200, {"challenge": token, "expires_in": 90}

    def consume(self, nonce):
        with self.transaction() as cx:
            return cx.execute("DELETE FROM challenges WHERE token = ? AND expires > ?",
                              (digest(nonce), self.now())).rowcount == 1

    def link(self, body):
        check(set(body) == {"challenge", "apple_token", "cloud_token"})
        try:
            sub = self.apple_check(body["apple_token"], nonce=body["challenge"], consume_nonce=self.consume)
            creator = self.members.get(sub)
            check(creator is not None, 401, "identity_unverified")
            self.cloud_check(api_token=self.cloud_api_token, web_token=body["cloud_token"],
                             expected_system_creator=creator)
        except (AppleIdentityRejected, IdentityRejected):
            raise ResponseError(401, "identity_unverified") from None
        except (AppleIdentityUnavailable, IdentityUnavailable):
            raise ResponseError(503, "identity_unavailable") from None
        token = secrets.token_urlsafe(32)
        now = self.now()
        identity = digest(sub)
        with self.transaction() as cx:
            cx.execute("DELETE FROM sessions WHERE expires <= ? OR account = ?", (now, identity))
            cx.execute("INSERT INTO sessions VALUES (?,?,?)", (digest(token), identity, now + 900))
        return 200, {"session": token, "expires_in": 900}

    def require_session(self, header, cx):
        check(type(header) is str and header.startswith("Bearer ") and TOKEN_RE.fullmatch(header[7:]),
              401, "session_required")
        sid = digest(header[7:])
        row = cx.execute("SELECT account FROM sessions WHERE token = ? AND expires > ?", (sid, self.now())).fetchone()
        check(row is not None, 401, "session_required")
        return sid, row[0]

    def dispatch(self, method, path, body, bearer):
        if method == "POST" and path == "/v1/link/challenge":
            check(not body)
            return self.challenge()
        if method == "POST" and path == "/v1/link/complete":
            return self.link(body)
        with self.transaction() as cx:
            sid, account = self.require_session(bearer, cx)
            if method == "POST" and path == "/v1/session/revoke":
                check(not body)
                cx.execute("DELETE FROM sessions WHERE token = ?", (sid,))
                return 200, {"revoked": True}
            if method == "GET" and path == "/v1/recipe/messages":
                rows = cx.execute("SELECT account,event,payload FROM messages ORDER BY seq DESC LIMIT 100").fetchall()
                return 200, {"messages": [
                    {"id": event, "mine": author == account, "text": self.box.decrypt(payload).decode("utf-8")}
                    for author, event, payload in reversed(rows)
                ]}
            if method == "POST" and path == "/v1/recipe/messages":
                check(set(body) == {"operation", "choice", "confirmed"})
                check(body["confirmed"] is True, 403, "confirmation_required")
                operation = read_operation(body["operation"])
                choice = body["choice"]
                check(type(choice) is str and choice in TEXTS)
                raw = TEXTS[choice].encode("utf-8")
                old = cx.execute("SELECT event,payload FROM messages WHERE account = ? AND operation = ?",
                                 (account, operation)).fetchone()
                if old is not None:
                    check(hmac.compare_digest(self.box.decrypt(old[1]), raw), 409, "conflicting_retry")
                    return 200, {"id": old[0]}
                check(cx.execute("SELECT count(*) FROM messages").fetchone()[0] < 512, 429, "recipe_limit")
                event = str(uuid.uuid4())
                cx.execute("INSERT INTO messages(account,operation,event,payload) VALUES (?,?,?,?)",
                           (account, operation, event, self.box.encrypt(raw)))
                return 201, {"id": event}
        raise ResponseError(404, "not_found")

    def __call__(self, env, start_response):
        try:
            check(env.get("wsgi.url_scheme") == "https", 400, "https_required")
            check(not env.get("QUERY_STRING"))
            method, path = env.get("REQUEST_METHOD"), env.get("PATH_INFO")
            check(method in ("GET", "POST") and type(path) is str and len(path) <= 64)
            body = {}
            if method == "POST":
                check(env.get("CONTENT_TYPE", "").split(";", 1)[0].strip() == "application/json", 415, "expected_json")
                size = env.get("CONTENT_LENGTH", "")
                check(size.isascii() and size.isdigit() and len(size) <= 5 and 1 <= int(size) <= MAX_BODY, 413, "body_limit")
                body = json.loads(env["wsgi.input"].read(int(size)))
                check(type(body) is dict)
            status, out = self.dispatch(method, path, body, env.get("HTTP_AUTHORIZATION"))
        except ResponseError as exc:
            status, out = exc.status, {"error": exc.code}
        except (UnicodeError, ValueError, RecursionError):
            status, out = 400, {"error": "invalid_request"}
        except Exception:
            status, out = 503, {"error": "service_unavailable"}
        names = {200:"OK",201:"Created",400:"Bad Request",401:"Unauthorized",403:"Forbidden",
                 404:"Not Found",409:"Conflict",413:"Content Too Large",415:"Unsupported Media Type",
                 429:"Too Many Requests",503:"Service Unavailable"}
        response = json.dumps(out, ensure_ascii=False).encode("utf-8")
        start_response(f"{status} {names[status]}", [("Content-Type","application/json; charset=utf-8"),
                       ("Cache-Control","no-store"), ("Content-Length", str(len(response)))])
        return [response]
