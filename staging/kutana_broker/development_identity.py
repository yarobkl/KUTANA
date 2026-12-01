"""Private Development CloudKit identity check. Not imported by the fixture broker."""
from __future__ import annotations

import http.client
import json
import re
import secrets
import ssl
from urllib.parse import urlencode

HOST = "api.apple-cloudkit.com"
CALLER = "/database/1/iCloud.fr.yaroconsulting.kutana/development/public/users/caller"
MAX_RESPONSE = 16_384
RECORD_NAME = re.compile(r"[A-Za-z0-9_-]{1,256}")


class IdentityRejected(Exception):
    """External responses should use this fixed message, never upstream details."""


class IdentityUnavailable(Exception):
    """A network failure is not a negative identity assertion."""


def _unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate response key")
        result[key] = value
    return result


def _cloudkit_record(body):
    if type(body) is not bytes or len(body) > MAX_RESPONSE:
        raise IdentityUnavailable("cloudkit_unavailable")
    try:
        envelope = json.loads(body.decode("utf-8"), object_pairs_hook=_unique_pairs)
    except (UnicodeError, ValueError, RecursionError):
        raise IdentityUnavailable("cloudkit_unavailable") from None
    if type(envelope) is not dict or set(envelope) != {"users"}:
        raise IdentityRejected("cloudkit_identity_unverified")
    users = envelope["users"]
    if type(users) is not list or len(users) != 1 or type(users[0]) is not dict:
        raise IdentityRejected("cloudkit_identity_unverified")
    user = users[0]
    record = user.get("userRecordName")
    if "serverErrorCode" in user or type(record) is not str or not RECORD_NAME.fullmatch(record):
        raise IdentityRejected("cloudkit_identity_unverified")
    # Ignore all name, email and phone values. Reject any conflicting record ID.
    if "lookupInfo" in user:
        info = user["lookupInfo"]
        if type(info) is not dict or ("userRecordName" in info and info["userRecordName"] != record):
            raise IdentityRejected("cloudkit_identity_unverified")
    return record


def _valid_token(value):
    return type(value) is str and 1 <= len(value) <= 8192 and all("!" <= c <= "~" for c in value)


def _read_caller(*, api_token, web_token):
    # No redirect following, proxy discovery, endpoint override, or application retry.
    target = CALLER + "?" + urlencode({"ckAPIToken": api_token, "ckWebAuthToken": web_token})
    conn = http.client.HTTPSConnection(HOST, timeout=6, context=ssl.create_default_context())
    try:
        conn.request("GET", target, headers={"Accept": "application/json", "Cache-Control": "no-store"})
        with conn.getresponse() as response:
            if response.status in (400, 401, 403):
                raise IdentityRejected("cloudkit_identity_unverified")
            if response.status != 200 or response.headers.get_content_type() != "application/json":
                raise IdentityUnavailable("cloudkit_unavailable")
            return response.read(MAX_RESPONSE + 1)
    except (OSError, http.client.HTTPException):
        raise IdentityUnavailable("cloudkit_unavailable") from None
    finally:
        conn.close()


def verify_development_caller(*, api_token, web_token, expected_system_creator):
    """Compare with a server-established record only, never an iPhone input.

    Caller must independently verify Sign in with Apple and resolve the expected
    system creator from a pre-approved synthetic account pairing. Never use this
    function to create a pairing or issue sessions automatically. A rejected or
    uncertain check needs a fresh iPhone token, not a retry of the same request.
    """
    if not _valid_token(api_token):
        raise IdentityUnavailable("cloudkit_unavailable")
    if (not _valid_token(web_token) or type(expected_system_creator) is not str
            or not RECORD_NAME.fullmatch(expected_system_creator)):
        raise IdentityRejected("cloudkit_identity_unverified")
    actual = _cloudkit_record(_read_caller(api_token=api_token, web_token=web_token))
    if not secrets.compare_digest(actual, expected_system_creator):
        raise IdentityRejected("cloudkit_identity_unverified")
