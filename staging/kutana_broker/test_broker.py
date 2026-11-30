import json
import threading
import unittest
import uuid
from urllib.error import HTTPError
from urllib.request import ProxyHandler, Request, build_opener

from broker import (
    Broker, ConfirmedApplication, FixtureAPNs, FixtureApple, FixtureCloudKit,
    LoopbackFixtureHTTP, MODE, Rejection, VerifiedListing, b64encode,
)


def uid():
    return str(uuid.uuid4())


class LoopbackBrokerSmoke(unittest.TestCase):
    def setUp(self):
        self.now = 1_000
        self.listing, self.job, self.app, self.doc, self.other_app = [uid() for _ in range(5)]
        self.apple, self.apns = FixtureApple(), FixtureAPNs()
        self.cloud = FixtureCloudKit(listings={
            self.listing: VerifiedListing("cloud-seller", "Annonce fictive")
        }, applications={
            self.app: ConfirmedApplication(self.job, "Offre fictive", "cloud-buyer", "cloud-seller", True, self.doc),
            self.other_app: ConfirmedApplication(self.job, "Offre fictive", "cloud-buyer", "cloud-seller", False, uid())
        })
        self.broker = Broker(mode=MODE, apple=self.apple, cloud=self.cloud, apns=self.apns, clock=lambda: self.now)
        self.server = LoopbackFixtureHTTP(self.broker)
        self.worker = threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True)
        self.worker.start()
        self.opener = build_opener(ProxyHandler({}))
        self.base = f"http://127.0.0.1:{self.server.server_port}"

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.worker.join(timeout=3)

    def call(self, method, path, body=None, token=None):
        data = None if body is None else json.dumps(body).encode()
        headers = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = "Bearer " + token
        req = Request(self.base + path, data=data, headers=headers, method=method)
        try:
            with self.opener.open(req, timeout=4) as response:
                self.assertEqual(response.headers["Cache-Control"], "no-store")
                return response.status, json.loads(response.read())
        except HTTPError as error:
            return error.code, json.loads(error.read())

    def credentials(self, sub, account, **kwargs):
        status, response = self.call("POST", "/v1/link/challenge", {})
        self.assertEqual(status, 200)
        nonce = response["challenge"]
        apple_options = kwargs.pop("apple_options", {})
        web = self.cloud.mint_web_token(account=account, now=self.now, **kwargs)
        apple = self.apple.mint(sub=sub, nonce=nonce, now=self.now, **apple_options)
        return {"challenge": nonce, "apple_token": apple, "cloud_token": web}

    def linked(self, sub, account):
        status, result = self.call("POST", "/v1/link/complete", self.credentials(sub, account))
        self.assertEqual(status, 200)
        return result["session"]

    def test_explicit_mode_loopback_and_one_time_identity_binding(self):
        self.assertEqual(self.server.server_address[0], "127.0.0.1")
        for mode in (None, "production", "development"):
            closed = Broker(mode=mode, apple=self.apple, cloud=self.cloud, apns=self.apns)
            with self.assertRaisesRegex(Rejection, "fixture_disabled"):
                LoopbackFixtureHTTP(closed)
        self.assertEqual(self.call("GET", "/v1/inbox")[0], 401)
        valid = self.credentials("apple-buyer", "cloud-buyer")
        status, completed = self.call("POST", "/v1/link/complete", valid)
        self.assertEqual(status, 200)
        self.assertEqual(completed["expires_in"], 180)
        self.assertEqual(self.call("POST", "/v1/link/complete", valid)[0], 401)
        reused = self.credentials("apple-buyer", "cloud-buyer")
        reused["cloud_token"] = valid["cloud_token"]
        self.assertEqual(self.call("POST", "/v1/link/complete", reused)[0], 401)
        switched = self.credentials("apple-buyer", "cloud-other")
        self.assertEqual(self.call("POST", "/v1/link/complete", switched)[0], 409)
        other_apple = self.credentials("apple-other", "cloud-buyer")
        self.assertEqual(self.call("POST", "/v1/link/complete", other_apple)[0], 409)
        for kwargs in ({"environment": "production"}, {"container": "iCloud.wrong"},
                       {"apple_options": {"aud": "wrong"}}, {"apple_options": {"ttl": -1}}):
            self.assertEqual(self.call("POST", "/v1/link/complete", self.credentials("apple-buyer", "cloud-buyer", **kwargs))[0], 401)
        wrong_nonce = self.credentials("apple-buyer", "cloud-buyer")
        wrong_nonce["apple_token"] = self.apple.mint(sub="apple-buyer", nonce=uid(), now=self.now)
        self.assertEqual(self.call("POST", "/v1/link/complete", wrong_nonce)[0], 401)
        expired_challenge = self.credentials("apple-other", "cloud-other")
        self.now += 46
        self.assertEqual(self.call("POST", "/v1/link/complete", expired_challenge)[0], 401)
        self.now += 180
        self.assertEqual(self.call("GET", "/v1/inbox", token=completed["session"])[0], 401)
        self.assertEqual(self.call("GET", "/v1/inbox?token=forbidden")[0], 400)

    def test_sale_private_both_directions_idempotence_and_fake_APNs(self):
        buyer = self.linked("apple-buyer", "cloud-buyer")
        seller = self.linked("apple-seller", "cloud-seller")
        outsider = self.linked("apple-other", "cloud-other")
        alleged = {"kind": "sale", "context": self.listing, "recipient": "cloud-other"}
        self.assertEqual(self.call("POST", "/v1/threads", alleged, buyer)[0], 400)
        reference = {"kind": "sale", "context": self.listing}
        self.assertEqual(self.call("POST", "/v1/threads", reference, seller)[0], 403)
        status, sale = self.call("POST", "/v1/threads", reference, buyer)
        self.assertEqual(status, 200)
        self.assertEqual(self.call("POST", "/v1/threads", reference, buyer)[1]["id"], sale["id"])
        thread = "/v1/threads/" + sale["id"]
        self.assertEqual(self.call("GET", thread, token=outsider)[0], 404)
        self.assertEqual(self.call("GET", "/v1/inbox", token=outsider)[1]["threads"], [])
        device = self.apns.mint_device()
        self.assertEqual(self.call("POST", "/v1/devices", {"fixture_device": device, "allowed": True}, seller)[0], 200)
        self.assertEqual(self.call("POST", "/v1/devices", {"fixture_device": device, "allowed": True}, outsider)[0], 403)
        send = {"operation": uid(), "opaque_packet": b64encode(b"opaque-a"), "confirmed": False}
        self.assertEqual(self.call("POST", thread + "/messages", send, buyer)[0], 403)
        self.broker.flush_fixture_outbox()
        self.assertEqual(self.apns.deliveries, [])
        send["confirmed"] = True
        status, committed = self.call("POST", thread + "/messages", send, buyer)
        self.assertEqual(status, 201)
        self.assertEqual(self.call("POST", thread + "/messages", send, buyer), (200, committed))
        self.assertEqual(self.call("POST", thread + "/messages", send | {"opaque_packet": b64encode(b"changed")}, buyer)[0], 409)
        self.broker.flush_fixture_outbox()
        self.assertEqual(len(self.apns.deliveries), 1)
        token, push = self.apns.deliveries[0]
        self.assertEqual(token, device)
        self.assertEqual(set(push), {"aps", "thread"})
        self.assertNotIn(send["opaque_packet"], json.dumps(push))
        self.assertNotIn("cloud-buyer", json.dumps(push))
        self.assertEqual(self.call("GET", "/v1/inbox", token=seller)[1]["threads"][0]["timeline"], [committed])
        reply = {"operation": uid(), "opaque_packet": b64encode(b"opaque-b"), "confirmed": True}
        status, answered = self.call("POST", thread + "/messages", reply, seller)
        self.assertEqual(status, 201)
        self.assertEqual(self.call("GET", thread, token=buyer)[1]["timeline"], [committed, answered])
        self.assertEqual(self.call("POST", "/v1/session/revoke", {}, buyer)[0], 200)
        self.assertEqual(self.call("GET", thread, token=buyer)[0], 401)

    def test_private_events_reject_unconfirmed_and_deduplicate_true_draw_only(self):
        applicant = self.linked("apple-buyer", "cloud-buyer")
        employer = self.linked("apple-seller", "cloud-seller")
        outsider = self.linked("apple-other", "cloud-other")
        reach = {"kind": "application", "context": self.app}
        self.assertEqual(self.call("POST", "/v1/threads", reach | {"context": self.other_app}, applicant)[0], 404)
        self.assertEqual(self.call("POST", "/v1/threads", reach, outsider)[0], 404)
        _, private_thread = self.call("POST", "/v1/threads", reach, applicant)
        profile = "/v1/applications/" + self.app + "/events"
        render = dict(application=self.app, document=self.doc, recruiter="cloud-seller", rendered=True, visible=True,
                      foreground=True, now=self.now)
        for override in ({"visible": False}, {"foreground": False}, {"rendered": False}, {"document": uid()}):
            invalid = self.cloud.mint_paint_proof(**(render | override))
            self.assertEqual(self.call("POST", profile, {"kind": "pdf_displayed", "fixture_paint_proof": invalid}, employer)[0], 403)
        self.assertEqual(self.call("POST", profile, {"kind": "interested", "confirmed": True}, applicant)[0], 403)
        self.assertEqual(self.call("POST", profile, {"kind": "interested", "confirmed": False}, employer)[0], 403)
        self.assertEqual(self.call("POST", profile, {"kind": "interested", "confirmed": True}, employer)[0], 201)
        current = self.call("GET", "/v1/threads/" + private_thread["id"], token=applicant)[1]
        self.assertTrue(current["card"]["interested"])
        self.assertFalse(current["card"]["pdf_displayed"])
        proof = self.cloud.mint_paint_proof(**render)
        self.assertEqual(self.call("POST", profile, {"kind": "pdf_displayed", "fixture_paint_proof": proof}, employer),
                         (201, {"recorded": True}))
        self.assertEqual(self.call("POST", profile, {"kind": "pdf_displayed", "fixture_paint_proof": proof}, employer)[0], 403)
        sequel = self.cloud.mint_paint_proof(**render)
        self.assertEqual(self.call("POST", profile, {"kind": "pdf_displayed", "fixture_paint_proof": sequel}, employer),
                         (200, {"recorded": False}))
        current = self.call("GET", "/v1/threads/" + private_thread["id"], token=applicant)[1]
        self.assertEqual([x["kind"] for x in current["timeline"]], ["interested", "pdf_displayed"])
        self.assertNotIn(self.doc, json.dumps(current))

    def test_device_410_unenrolls_without_removing_inbox_delivery(self):
        buyer = self.linked("apple-buyer", "cloud-buyer")
        seller = self.linked("apple-seller", "cloud-seller")
        device = self.apns.mint_device()
        self.assertEqual(self.call("POST", "/v1/devices", {"fixture_device": device, "allowed": True}, seller)[0], 200)
        self.apns.expired.add(device)
        _, sale = self.call("POST", "/v1/threads", {"kind": "sale", "context": self.listing}, buyer)
        route = f"/v1/threads/{sale['id']}/messages"
        for index in range(2):
            self.assertEqual(self.call("POST", route, {"operation": uid(), "opaque_packet": b64encode(str(index).encode()),
                                                       "confirmed": True}, buyer)[0], 201)
            self.broker.flush_fixture_outbox()
            self.apns.expired.clear()
        self.assertEqual(self.apns.deliveries, [])
        self.assertEqual(len(self.call("GET", "/v1/inbox", token=seller)[1]["threads"][0]["timeline"]), 2)


if __name__ == "__main__":
    unittest.main()
