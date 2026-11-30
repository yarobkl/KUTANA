"""Loopback-only Development fixtures. No Apple, CloudKit or APNs requests."""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import secrets
import threading
import time
import uuid
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from metrics import MetricsMixin

MODE = "development-fixture"
CONTAINER = "iCloud.fr.yaroconsulting.kutana"
ENVIRONMENT = "development"
AUDIENCE = "fr.yaroconsulting.kutana.fixture"
ISSUER = "urn:kutana:fixture:apple"
BODY_LIMIT = 12_288


class Rejection(Exception):
    def __init__(self, status: int, code: str):
        super().__init__(code)
        self.status, self.code = status, code


def require(condition, status=400, code="invalid_request"):
    if not condition:
        raise Rejection(status, code)


def token_digest(value):
    require(type(value) is str and 16 <= len(value) <= 8192, 401, "invalid_credential")
    return hashlib.sha256(value.encode()).digest()


def uuid_string(value):
    require(type(value) is str and len(value) == 36)
    try:
        require(str(uuid.UUID(value)) == value)
    except ValueError:
        raise Rejection(400, "invalid_request") from None
    return value


def b64encode(raw):
    return base64.urlsafe_b64encode(raw).decode().rstrip("=")


def b64decode(value):
    require(type(value) is str and 0 < len(value) <= 8192)
    try:
        raw = base64.b64decode(value + "=" * (-len(value) % 4), altchars=b"-_", validate=True)
        require(b64encode(raw) == value)
        return raw
    except (ValueError, UnicodeError):
        raise Rejection(400, "invalid_request") from None


def strict_object(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result)
        result[key] = value
    return result


def fields(body, *keys):
    require(type(body) is dict and set(body) == set(keys))


class FixtureApple:
    """HMAC is a fixture stand-in, not a Sign in with Apple verifier."""

    def __init__(self):
        self._fixture_key = secrets.token_bytes(32)

    def mint(self, *, sub, nonce, now, aud=AUDIENCE, iss=ISSUER, ttl=30):
        claims = {"sub": sub, "nonce": nonce, "exp": now + ttl, "aud": aud, "iss": iss}
        data = b64encode(json.dumps(claims, separators=(",", ":")).encode())
        tag = b64encode(hmac.digest(self._fixture_key, data.encode(), "sha256"))
        return data + "." + tag

    def authenticate(self, token, *, nonce, now):
        try:
            require(type(token) is str and len(token) < 8192, 401, "invalid_apple_fixture")
            data, supplied = token.split(".")
            expected = b64encode(hmac.digest(self._fixture_key, data.encode(), "sha256"))
            require(hmac.compare_digest(supplied, expected), 401, "invalid_apple_fixture")
            claims = json.loads(b64decode(data), object_pairs_hook=strict_object)
            fields(claims, "sub", "nonce", "exp", "aud", "iss")
            require(claims["aud"] == AUDIENCE and claims["iss"] == ISSUER and claims["nonce"] == nonce
                    and type(claims["exp"]) is int and now < claims["exp"] <= now + 60
                    and type(claims["sub"]) is str and 1 <= len(claims["sub"]) <= 64,
                    401, "invalid_apple_fixture")
            return claims["sub"]
        except (ValueError, KeyError, TypeError, UnicodeError, Rejection):
            raise Rejection(401, "invalid_apple_fixture") from None


@dataclass(frozen=True)
class VerifiedListing:
    creator: str
    title: str
    active: bool = True


@dataclass(frozen=True)
class ConfirmedApplication:
    job_id: str
    title: str
    applicant: str
    recruiter: str
    confirmed: bool
    document: str


class FixtureCloudKit:
    def __init__(self, *, listings=None, applications=None):
        self.listings = dict(listings or {})
        self.applications = dict(applications or {})
        self._web = {}
        self._paint = {}

    def mint_web_token(self, *, account, now, environment=ENVIRONMENT, container=CONTAINER, ttl=30):
        token = secrets.token_urlsafe(24)
        self._web[token_digest(token)] = (account, now + ttl, environment, container)
        return token

    def users_caller(self, token, *, now):
        proof = self._web.pop(token_digest(token), None)  # Deliberately one use.
        require(proof is not None, 401, "invalid_cloud_fixture")
        account, expiry, environment, container = proof
        require(now < expiry <= now + 60 and environment == ENVIRONMENT and container == CONTAINER,
                401, "invalid_cloud_fixture")
        return account

    def mint_paint_proof(self, *, application, document, recruiter, rendered, visible, foreground, now):
        """Fixture test harness only; there is no HTTP token-minting route."""
        token = secrets.token_urlsafe(24)
        self._paint[token_digest(token)] = (application, document, recruiter, rendered, visible, foreground, now + 30)
        return token

    def consume_paint_proof(self, token, *, application, document, recruiter, now):
        proof = self._paint.pop(token_digest(token), None)
        require(proof is not None, 403, "invalid_render_fixture")
        app, doc, reader, rendered, visible, foreground, expiry = proof
        require((app, doc, reader) == (application, document, recruiter)
                and rendered is True and visible is True and foreground is True and expiry > now,
                403, "invalid_render_fixture")


class FixtureAPNs:
    def __init__(self):
        self.devices = set()
        self.expired = set()
        self.deliveries = []

    def mint_device(self):
        token = secrets.token_urlsafe(24)
        self.devices.add(token)
        return token

    def submit(self, token, payload):
        if token in self.expired:
            return 410
        if token not in self.devices:
            return 400
        self.deliveries.append((token, payload))
        return 200  # Fake handoff, never proof of delivery or reading.


class Broker(MetricsMixin):
    def __init__(self, *, mode=None, apple=None, cloud=None, apns=None, clock=time.time, simulator_harness=False, metrics_source=None):
        self.enabled = mode == MODE and all((type(apple) is FixtureApple, type(cloud) is FixtureCloudKit,
                                              type(apns) is FixtureAPNs))
        self.apple, self.cloud, self.apns, self.clock = apple, cloud, apns, clock
        self._lock = threading.RLock()
        self._challenges, self._sessions = {}, {}
        self._apple_to_cloud, self._cloud_to_apple = {}, {}
        self._threads, self._context = {}, {}
        self._devices, self._outbox = {}, []
        self._ui_harness = simulator_harness is True
        self._ui_devices = {}
        if self.enabled:
            self.configure_metrics(metrics_source)

    def _active(self):
        require(self.enabled, 503, "fixture_disabled")
        return int(self.clock())

    def _prune(self, now):
        self._challenges = {key: expiry for key, expiry in self._challenges.items() if expiry > now}
        self._sessions = {key: row for key, row in self._sessions.items() if row[1] > now}
        self._devices = {device: row for device, row in self._devices.items() if row[1] in self._sessions}
        for key in list(self._ui_devices):
            if key not in self._sessions:
                device = self._ui_devices.pop(key)
                self.apns.devices.discard(device)
                self.apns.deliveries[:] = [(token, alert) for token, alert in self.apns.deliveries if token != device]

    def _session(self, bearer, now):
        key = token_digest(bearer)
        row = self._sessions.get(key)
        require(row is not None and row[1] > now, 401, "invalid_session")
        return row[0], key

    def _thread(self, thread_id, account):
        thread = self._threads.get(uuid_string(thread_id))
        require(thread is not None and account in thread["members"], 404, "private_thread_not_found")
        return thread

    def _create_thread(self, key, members, card):
        if key in self._context:
            return self._threads[self._context[key]]
        require(len(self._threads) < 128, 429, "fixture_limit")
        thread_id = str(uuid.uuid4())
        thread = {"id": thread_id, "members": members, "card": card, "timeline": [], "dedup": {}, "milestones": set()}
        self._context[key] = thread_id
        self._threads[thread_id] = thread
        return thread

    def _view(self, thread, account):
        return {"id": thread["id"], "card": thread["card"].copy(),
                "timeline": [entry.copy() for entry in thread["timeline"]],
                "own_side": "first" if account == thread["members"][0] else "second"}

    def _append(self, thread, account, event):
        require(len(thread["timeline"]) < 256, 429, "fixture_limit")
        thread["timeline"].append(event)
        peer = next(x for x in thread["members"] if x != account)
        # The outbox payload is generic, no ciphertext, CV, phone, owner, or link.
        payload = {"aps": {"alert": {"title": "KUTANA", "body": "Nouvelle activité privée"}},
                   "thread": thread["id"]}
        # Opt-in must precede the event. Opt-out also cancels already queued handoffs.
        for device, row in self._devices.items():
            if row[0] == peer:
                self._outbox.append((device, row, payload))

    def flush_fixture_outbox(self):
        with self._lock:
            now = self._active()
            self._prune(now)
            queued, self._outbox = self._outbox, []
            for device, enrolled, payload in queued:
                if self._devices.get(device) == enrolled and self.apns.submit(device, payload) == 410:
                    del self._devices[device]

    def dispatch(self, method, path, body, bearer=None):
        with self._lock:
            now = self._active()
            self._prune(now)
            if path.startswith("/v1/metrics/"):
                return self.dispatch_metrics(method, path, body, bearer)
            if method == "POST" and path == "/v1/link/challenge":
                fields(body)
                require(len(self._challenges) < 128, 429, "fixture_limit")
                challenge = secrets.token_urlsafe(24)
                self._challenges[token_digest(challenge)] = now + 45
                return 200, {"challenge": challenge, "expires_in": 45}
            if method == "POST" and path == "/v1/link/complete":
                fields(body, "challenge", "apple_token", "cloud_token")
                challenge = body["challenge"]
                expiry = self._challenges.pop(token_digest(challenge), None)
                require(expiry is not None and expiry > now, 401, "invalid_challenge")
                identity = self.apple.authenticate(body["apple_token"], nonce=challenge, now=now)
                cloud_account = self.cloud.users_caller(body["cloud_token"], now=now)
                require(self._apple_to_cloud.get(identity, cloud_account) == cloud_account
                        and self._cloud_to_apple.get(cloud_account, identity) == identity, 409, "account_binding_conflict")
                require(len(self._sessions) < 128, 429, "fixture_limit")
                self._apple_to_cloud[identity], self._cloud_to_apple[cloud_account] = cloud_account, identity
                token = secrets.token_urlsafe(32)
                self._sessions[token_digest(token)] = (cloud_account, now + 180)
                return 200, {"session": token, "expires_in": 180}

            if self._ui_harness and method == "POST" and path == "/fixture/simulator/login":
                fields(body, "role")
                role = body["role"]
                require(type(role) is str and role in ("buyer", "seller", "outsider"))
                fake = {"buyer": "cloud-buyer", "seller": "cloud-seller", "outsider": "cloud-other"}[role]
                _, pending = self.dispatch("POST", "/v1/link/challenge", {})
                challenge = pending["challenge"]
                _, result = self.dispatch("POST", "/v1/link/complete", {
                    "challenge": challenge,
                    "apple_token": self.apple.mint(sub="fixture:" + role, nonce=challenge, now=now),
                    "cloud_token": self.cloud.mint_web_token(account=fake, now=now),
                })
                device = self.apns.mint_device()
                self._ui_devices[token_digest(result["session"])] = device
                return 200, result | {"fixture_device": device}

            account, owner_session = self._session(bearer, now)
            if self._ui_harness and method == "GET" and path == "/fixture/simulator/notification":
                device = self._ui_devices.get(owner_session)
                require(device is not None, 403, "invalid_fixture_device")
                self.flush_fixture_outbox()
                for index, (recipient, alert) in enumerate(self.apns.deliveries):
                    if recipient == device:
                        self.apns.deliveries.pop(index)
                        return 200, {"thread": alert["thread"]}
                return 200, {"thread": None}

            if method == "POST" and path == "/v1/session/revoke":
                fields(body)
                del self._sessions[owner_session]
                self._prune(now)
                return 200, {"revoked": True}
            if method == "POST" and path == "/v1/devices":
                fields(body, "fixture_device", "allowed")
                device = body["fixture_device"]
                require(type(device) is str and device in self.apns.devices and type(body["allowed"]) is bool)
                existing = self._devices.get(device)
                require(existing is None or existing == (account, owner_session), 403, "device_wrong_session")
                if body["allowed"]:
                    self._devices[device] = (account, owner_session)
                else:
                    self._devices.pop(device, None)
                    self._outbox[:] = [(d, row, p) for d, row, p in self._outbox if d != device]
                    if self._ui_harness:
                        self.apns.deliveries[:] = [(d, p) for d, p in self.apns.deliveries if d != device]
                return 200, {"allowed": body["allowed"]}
            if method == "GET" and path == "/v1/inbox":
                return 200, {"threads": [self._view(t, account) for t in self._threads.values() if account in t["members"]]}
            if method == "POST" and path == "/v1/threads":
                fields(body, "kind", "context")
                context = uuid_string(body["context"])
                if body["kind"] == "sale":
                    listing = self.cloud.listings.get(context)
                    require(listing is not None and listing.active, 404, "listing_not_available")
                    require(account != listing.creator, 403, "self_contact")
                    card = {"kind": "sale", "publication": context, "title": listing.title, "status": "available"}
                    thread = self._create_thread(("sale", context, account), (account, listing.creator), card)
                elif body["kind"] == "application":
                    application = self._require_application(context, account)
                    thread = self._application_thread(context, application)
                else:
                    raise Rejection(400, "invalid_context_kind")
                return 200, self._view(thread, account)

            parts = path.split("/")
            if len(parts) == 4 and parts[:3] == ["", "v1", "threads"] and method == "GET":
                return 200, self._view(self._thread(parts[3], account), account)
            if len(parts) == 5 and parts[:3] == ["", "v1", "threads"] and parts[-1] == "messages" and method == "POST":
                fields(body, "operation", "opaque_packet", "confirmed")
                thread = self._thread(parts[3], account)
                require(body["confirmed"] is True, 403, "confirmation_required")
                operation = uuid_string(body["operation"])
                packet = body["opaque_packet"]
                require(1 <= len(b64decode(packet)) <= 4096)
                key = (account, operation)
                if old := thread["dedup"].get(key):
                    require(hmac.compare_digest(old["opaque_packet"], packet), 409, "conflicting_retry")
                    return 200, old.copy()
                event = {"id": str(uuid.uuid4()), "kind": "message",
                         "side": "first" if account == thread["members"][0] else "second",
                         "opaque_packet": packet}
                self._append(thread, account, event)
                thread["dedup"][key] = event
                return 201, event.copy()
            if len(parts) == 5 and parts[:3] == ["", "v1", "applications"] and parts[-1] == "events" and method == "POST":
                context = uuid_string(parts[3])
                application = self._require_application(context, account)
                require(account == application.recruiter, 403, "recruiter_required")
                require(type(body) is dict and body.get("kind") in ("pdf_displayed", "interested"))
                kind = body["kind"]
                if kind == "pdf_displayed":
                    fields(body, "kind", "fixture_paint_proof")
                    self.cloud.consume_paint_proof(body["fixture_paint_proof"],
                        application=context, document=application.document, recruiter=account, now=now)
                else:
                    fields(body, "kind", "confirmed")
                    require(body["confirmed"] is True, 403, "confirmation_required")
                thread = self._application_thread(context, application)
                if kind in thread["milestones"]:
                    return 200, {"recorded": False}
                self._append(thread, account, {"id": str(uuid.uuid4()), "kind": kind})
                thread["milestones"].add(kind)
                thread["card"][kind] = True
                return 201, {"recorded": True}
            raise Rejection(404, "unknown_route")

    def _require_application(self, context, account):
        entry = self.cloud.applications.get(context)
        require(entry is not None and entry.confirmed and entry.applicant != entry.recruiter
                and account in (entry.applicant, entry.recruiter), 404, "private_application_not_found")
        return entry

    def _application_thread(self, context, application):
        card = {"kind": "application", "publication": application.job_id, "title": application.title,
                "confirmed": True, "pdf_displayed": False, "interested": False}
        return self._create_thread(("application", context), (application.applicant, application.recruiter), card)


class LoopbackFixtureHTTP(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, broker):
        require(type(broker) is Broker and broker.enabled, 503, "fixture_disabled")
        self.broker = broker
        super().__init__(("127.0.0.1", 0), FixtureHandler)  # No host/port override.


class FixtureHandler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass  # No credentials, packet bodies, identities or URLs in logs.

    def do_GET(self):
        self._handle("GET")

    def do_POST(self):
        self._handle("POST")

    def _handle(self, method):
        self.connection.settimeout(3)
        try:
            require(self.headers.get_all("Host") == [f"127.0.0.1:{self.server.server_port}"], 403, "invalid_host")
            require("?" not in self.path and "#" not in self.path and len(self.path) <= 200)
            require(self.headers.get("Transfer-Encoding") is None)
            credentials = self.headers.get_all("Authorization", [])
            require(len(credentials) <= 1, 401, "invalid_credential")
            auth = credentials[0] if credentials else ""
            require(not auth or auth.startswith("Bearer "), 401, "invalid_credential")
            bearer = auth.removeprefix("Bearer ") if auth else None
            body = {}
            if method == "POST":
                lengths = self.headers.get_all("Content-Length", [])
                require(len(lengths) == 1 and lengths[0].isdigit())
                limit = int(lengths[0])
                require(1 <= limit <= BODY_LIMIT, 413, "body_too_large")
                require(self.headers.get("Content-Type") == "application/json", 415, "json_required")
                request = self.rfile.read(limit)
                require(len(request) == limit)
                body = json.loads(request, object_pairs_hook=strict_object)
            status, response = self.server.broker.dispatch(method, self.path, body, bearer)
        except Rejection as error:
            status, response = error.status, {"error": error.code}
        except (ValueError, UnicodeError, TimeoutError, RecursionError):
            status, response = 400, {"error": "invalid_request"}
        raw = json.dumps(response, separators=(",", ":")).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        try:
            self.wfile.write(raw)
        except (BrokenPipeError, ConnectionResetError):
            pass
