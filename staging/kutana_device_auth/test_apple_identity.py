import time
import unittest

import jwt
from cryptography.hazmat.primitives.asymmetric import rsa
from jwt.algorithms import RSAAlgorithm

from apple_identity import AUDIENCE, ISSUER, AppleIdentityRejected, AppleIdentityUnavailable, verify_apple_identity

NONCE = "a" * 64


class AppleIdentityTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        cls.jwk = dict(RSAAlgorithm.to_jwk(cls.key.public_key(), as_dict=True),
                       kid="fixture", use="sig", alg="RS256")

    def setUp(self):
        self.used = set()
        now = int(time.time())
        self.claims = dict(iss=ISSUER, aud=AUDIENCE, sub="test-subject", nonce=NONCE,
                           iat=now - 20, exp=now + 180, email="never-return@example.test")

    def token(self, **changes):
        return jwt.encode(dict(self.claims, **changes), self.key, algorithm="RS256", headers={"kid": "fixture"})

    def consume(self, nonce):
        if nonce in self.used:
            return False
        self.used.add(nonce)
        return True

    def verify(self, token=None, keys=None):
        return verify_apple_identity(token or self.token(), nonce=NONCE, consume_nonce=self.consume,
                                     load_keys=lambda: [self.jwk] if keys is None else keys)

    def test_only_subject_is_returned_and_challenge_is_single_use(self):
        self.assertEqual(self.verify(), "test-subject")
        with self.assertRaisesRegex(AppleIdentityRejected, "^apple_identity_unverified$"):
            self.verify()

    def test_wrong_issuer_audience_nonce_or_expiry_never_consume(self):
        for changes in ({"iss": "https://example.test"}, {"aud": "fr.yaroconsulting.kutana"},
                        {"aud": [AUDIENCE]}, {"nonce": "b" * 64}, {"exp": 1}, {"iat": "1"}):
            with self.subTest(changes=changes), self.assertRaises(AppleIdentityRejected):
                self.verify(self.token(**changes))
        self.assertFalse(self.used)

    def test_wrong_signature_and_ambiguous_keys_rejected(self):
        other = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        forged = jwt.encode(self.claims, other, algorithm="RS256", headers={"kid": "fixture"})
        for value, keys in ((forged, [self.jwk]), (self.token(), [self.jwk, self.jwk]),
                            (self.token(), [dict(self.jwk, alg="ES256")])):
            with self.assertRaises(AppleIdentityRejected):
                self.verify(value, keys)
        self.assertFalse(self.used)

    def test_token_cannot_choose_key_origin(self):
        token = jwt.encode(self.claims, self.key, algorithm="RS256",
                           headers={"kid": "fixture", "jku": "https://example.test/keys"})
        with self.assertRaises(AppleIdentityRejected):
            self.verify(token)
        self.assertFalse(self.used)

    def test_key_unavailability_does_not_consume_nonce(self):
        def offline():
            raise OSError("private detail")
        with self.assertRaisesRegex(AppleIdentityUnavailable, "^apple_keys_unavailable$"):
            verify_apple_identity(self.token(), nonce=NONCE, consume_nonce=self.consume, load_keys=offline)
        self.assertFalse(self.used)
