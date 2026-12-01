import json
import unittest
from contextlib import nullcontext
from email.message import Message
from urllib.parse import parse_qs, urlsplit
from unittest.mock import patch, Mock

import development_identity as identity


class DevelopmentIdentityTests(unittest.TestCase):
    def verify(self, body, expected="fixture_A"):
        with patch.object(identity, "_read_caller", return_value=body):
            return identity.verify_development_caller(api_token="fixture-api", web_token="fixture-web",
                                                      expected_system_creator=expected)

    def test_exact_system_creator(self):
        body = {"users": [{"userRecordName": "fixture_A", "nameComponents": {"givenName": "Fake"},
                          "lookupInfo": {"emailAddress": "fake@example.test", "userRecordName": "fixture_A"}}]}
        self.assertIsNone(self.verify(json.dumps(body).encode()))

    def test_wrong_creator_never_matches_by_name_or_email(self):
        with self.assertRaisesRegex(identity.IdentityRejected, "^cloudkit_identity_unverified$"):
            self.verify(b'{"users":[{"userRecordName":"fixture_B","nameComponents":{"givenName":"fixture_A"}}]}')

    def test_missing_ambiguous_or_conflicting_identity_rejected(self):
        for body in (b'{"users":[]}', b'{"users":[{},{}]}', b'{"userRecordName":"fixture_A"}',
                     b'{"users":[{"lookupInfo":{"emailAddress":"fake@example.test"}}]}',
                     b'{"users":[{"userRecordName":"fixture_A","lookupInfo":{"userRecordName":"fixture_B"}}]}',
                     b'{"users":[{"userRecordName":"fixture_A","serverErrorCode":"AUTHENTICATION_REQUIRED"}]}'):
            with self.subTest(body=body), self.assertRaises(identity.IdentityRejected):
                self.verify(body)

    def test_malformed_duplicate_and_oversize_response(self):
        for body in (b"\xff", b'{"users":[],"users":[]}', b"{}" * identity.MAX_RESPONSE):
            with self.subTest(length=len(body)), self.assertRaises(identity.IdentityUnavailable):
                self.verify(body)

    def test_empty_input_is_not_sent(self):
        with patch.object(identity, "_read_caller") as upstream:
            with self.assertRaises(identity.IdentityRejected):
                identity.verify_development_caller(api_token="fixture-api", web_token=" ",
                                                   expected_system_creator="fixture_A")
            upstream.assert_not_called()

    def test_fixed_apple_route_tls_and_token_encoding(self):
        response = Mock(status=200, headers=Message())
        response.headers["Content-Type"] = "application/json"
        response.read.return_value = b'{"users":[{"userRecordName":"fixture_A"}]}'
        with patch.object(identity.http.client, "HTTPSConnection") as factory:
            conn = factory.return_value
            conn.getresponse.return_value = nullcontext(response)
            identity.verify_development_caller(api_token="fixture+a/b=", web_token="fixture?x&y=1",
                                               expected_system_creator="fixture_A")
            self.assertEqual(factory.call_args.args, ("api.apple-cloudkit.com",))
            self.assertTrue(factory.call_args.kwargs["context"].check_hostname)
            method, target = conn.request.call_args.args
            parts = urlsplit(target)
            self.assertEqual((method, parts.path), ("GET", identity.CALLER))
            self.assertFalse(parts.netloc)
            self.assertEqual(parse_qs(parts.query), {"ckAPIToken": ["fixture+a/b="],
                                                     "ckWebAuthToken": ["fixture?x&y=1"]})
            response.read.assert_called_once_with(identity.MAX_RESPONSE + 1)
            conn.close.assert_called_once()

    def test_no_redirect_or_retry_and_error_redaction(self):
        for status, error in ((302, identity.IdentityUnavailable), (503, identity.IdentityUnavailable),
                              (401, identity.IdentityRejected)):
            with self.subTest(status=status), patch.object(identity.http.client, "HTTPSConnection") as factory:
                response = Mock(status=status)
                factory.return_value.getresponse.return_value = nullcontext(response)
                with self.assertRaises(error):
                    identity._read_caller(api_token="fixture_api", web_token="fixture_web")
                factory.return_value.request.assert_called_once()
                response.read.assert_not_called()
        with patch.object(identity.http.client, "HTTPSConnection") as factory:
            factory.return_value.request.side_effect = TimeoutError("fixture_web")
            with self.assertRaisesRegex(identity.IdentityUnavailable, "^cloudkit_unavailable$"):
                identity._read_caller(api_token="fixture_api", web_token="fixture_web")
            factory.return_value.close.assert_called_once()


if __name__ == "__main__":
    unittest.main()
