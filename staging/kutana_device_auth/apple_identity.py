"""Development-only receipt verification. No endpoint, storage, or session issuance."""
import hmac
import http.client
import json
import re
import ssl
from collections.abc import Callable

import jwt
from jwt.algorithms import RSAAlgorithm

ISSUER = "https://appleid.apple.com"
KEYS_URL = ISSUER + "/auth/keys"
AUDIENCE = "fr.yaroconsulting.kutana.cloudqa"
KEY_ID = re.compile(r"[A-Za-z0-9_-]{1,128}")
NONCE = re.compile(r"[a-z0-9]{64}")


class AppleIdentityRejected(Exception):
    pass


class AppleIdentityUnavailable(Exception):
    pass


def _reject():
    raise AppleIdentityRejected("apple_identity_unverified")


def fetch_apple_public_keys() -> list:
    """Fixed Apple endpoint; no redirects, proxy, cookies, or credential sharing."""
    connection = http.client.HTTPSConnection("appleid.apple.com", timeout=5,
                                              context=ssl.create_default_context())
    try:
        connection.request("GET", "/auth/keys", headers={"Accept": "application/json"})
        with connection.getresponse() as response:
            if response.status != 200 or response.headers.get_content_type() != "application/json":
                raise ValueError
            document = response.read(32769)
            if len(document) > 32768:
                raise ValueError
        payload = json.loads(document)
        if type(payload) is not dict or type(payload.get("keys")) is not list:
            raise ValueError
        return payload["keys"]
    except (OSError, ValueError, RecursionError, http.client.HTTPException):
        raise AppleIdentityUnavailable("apple_keys_unavailable") from None
    finally:
        connection.close()


def verify_apple_identity(
    token: str,
    *,
    nonce: str,
    consume_nonce: Callable[[str], bool],
    load_keys: Callable[[], list] = fetch_apple_public_keys,
) -> str:
    """Return only the signed subject of this CloudQA audience.

    The caller must pass the expected nonce from a server challenge and an atomic
    expiry-checked consume callback. Override Apple HTTPS only for tests or a
    trusted, rate-limited cache bound to KEYS_URL.
    The nonce is passed unchanged to ASAuthorizationAppleIDRequest.nonce.
    No email/name fallback; a caller must still independently verify CloudKit.
    """
    if type(token) is not str or len(token) > 8192 or not token.isascii():
        _reject()
    if type(nonce) is not str or not NONCE.fullmatch(nonce):
        _reject()
    try:
        header = jwt.get_unverified_header(token)
        kid = header.get("kid")
        if (header.get("alg") != "RS256" or type(kid) is not str or not KEY_ID.fullmatch(kid)
                or set(header) - {"alg", "kid", "typ"} or header.get("typ", "JWT") != "JWT"):
            _reject()
    except jwt.PyJWTError:
        _reject()

    try:
        keys = load_keys()
    except Exception:
        raise AppleIdentityUnavailable("apple_keys_unavailable") from None
    if type(keys) is not list or not 1 <= len(keys) <= 32:
        raise AppleIdentityUnavailable("apple_keys_unavailable")
    match = [k for k in keys if type(k) is dict and k.get("kid") == kid]
    if len(match) != 1:
        _reject()
    key = match[0]
    if (key.get("kty"), key.get("use"), key.get("alg")) != ("RSA", "sig", "RS256"):
        _reject()
    try:
        public = RSAAlgorithm.from_jwk(key)
        if public.key_size < 2048:
            _reject()
        payload = jwt.decode(
            token, public, algorithms=["RS256"], issuer=ISSUER, audience=AUDIENCE,
            options={"require": ["iss", "aud", "sub", "exp", "iat", "nonce"], "strict_aud": True},
        )
    except (jwt.PyJWTError, TypeError, ValueError):
        _reject()
    actual, sub = payload["nonce"], payload["sub"]
    if (type(actual) is not str or not actual.isascii() or not hmac.compare_digest(actual, nonce)
            or type(sub) is not str or not 1 <= len(sub) <= 255 or not sub.isascii()
            or any(not "!" <= char <= "~" for char in sub)
            or type(payload["iat"]) is not int or type(payload["exp"]) is not int
            or payload["exp"] <= payload["iat"]):
        _reject()
    try:
        consumed = consume_nonce(nonce)
    except Exception:
        raise AppleIdentityUnavailable("apple_challenge_unavailable") from None
    if consumed is not True:
        _reject()
    return sub
