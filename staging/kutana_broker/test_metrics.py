import concurrent.futures
import json
import threading
import unittest
import uuid
from urllib.error import HTTPError
from urllib.request import ProxyHandler, Request, build_opener

from broker import (
    Broker, ConfirmedApplication, FixtureAPNs, FixtureApple, FixtureCloudKit,
    LoopbackFixtureHTTP, MODE, Rejection, VerifiedListing,
)
from metrics import MetricsSource


def uid():
    return str(uuid.uuid4())


class MetricsContractSmoke(unittest.TestCase):
    def setUp(self):
        self.now = 1_000
        self.sale, self.job, self.partial, self.unavailable = [uid() for _ in range(4)]
        self.cloud = FixtureCloudKit(listings={
            self.sale: VerifiedListing("cloud-owner", "Vente fictive"),
            self.unavailable: VerifiedListing("cloud-owner", "Vente inactive", active=False),
        }, applications={
            uid(): self.application(self.job, confirmed=True),
            uid(): self.application(self.job, confirmed=False),
            uid(): self.application(self.partial, confirmed=True),
            uid(): self.application(self.job, recruiter="old-owner", confirmed=True),
            uid(): self.application(self.job, applicant="cloud-owner", confirmed=True),
            uid(): self.application(self.job, applicant="cloud-guest", confirmed=True),
        })
        self.source = MetricsSource(jobs={
            self.job: VerifiedListing("cloud-owner", "Emploi fictif"),
            self.partial: VerifiedListing("cloud-owner", "Emploi à preuve incomplète"),
        }, complete_receipt_jobs=frozenset({self.job}))
        self.apple = FixtureApple()
        self.broker = Broker(mode=MODE, apple=self.apple, cloud=self.cloud, apns=FixtureAPNs(),
                             clock=lambda: self.now, metrics_source=self.source)
        self.owner, self.buyer, self.guest = [self.login(who) for who in ("owner", "buyer", "guest")]

    def application(self, job, *, applicant="cloud-buyer", recruiter="cloud-owner", confirmed):
        return ConfirmedApplication(job, "Offre fictive", applicant, recruiter, confirmed, uid())

    def login(self, who):
        _, issued = self.broker.dispatch("POST", "/v1/link/challenge", {})
        nonce = issued["challenge"]
        _, completed = self.broker.dispatch("POST", "/v1/link/complete", {
            "challenge": nonce,
            "apple_token": self.apple.mint(sub="apple-" + who, nonce=nonce, now=self.now),
            "cloud_token": self.cloud.mint_web_token(account="cloud-" + who, now=self.now),
        })
        return completed["session"]

    def call(self, method="GET", action=None, *, auth=None, body=None, kind="sale", publication=None):
        path = f"/v1/metrics/{kind}/{publication or self.sale}"
        if action:
            path += "/" + action
        try:
            return self.broker.dispatch(method, path, {} if body is None else body, auth)
        except Rejection as error:
            return error.status, {"error": error.code}

    def proof(self, *, kind="sale", publication=None, account="cloud-buyer", opening=None,
              visible=True, foreground=True, route="detail"):
        opening = opening or uid()
        return {
            "opening": opening,
            "fixture_detail_proof": self.broker.mint_detail_open_proof(
                kind=kind, publication=publication or self.sale, account=account, opening=opening,
                visible=visible, foreground=foreground, route=route),
        }

    def favorite(self, who, *, active, revision, operation=None, **context):
        return self.call("POST", "favorite", auth=who,
                         body={"operation": operation or uid(), "active": active, "revision": revision}, **context)

    def test_public_aggregate_does_not_expose_actor_and_unavailable_is_not_zero(self):
        self.assertEqual(self.call(), (200, {"views": 0, "favorites": 0}))
        self.assertEqual(self.call(auth=self.owner), (200, {"views": 0, "favorites": 0}))
        self.assertEqual(self.call(publication=self.unavailable)[0], 404)
        self.assertEqual(self.call(publication=uid())[0], 404)
        self.assertEqual(self.call(kind="thread")[0], 404)
        self.assertEqual(self.call(action="owner")[0], 401)
        self.assertEqual(self.call(action="owner", auth=self.buyer)[0], 404)
        self.assertEqual(self.call(action="owner", auth=self.owner), (200, {"views": 0, "favorites": 0}))

    def test_proved_detail_views_only_never_owner_retry_replay_or_rerender(self):
        for rejected in (self.proof(visible=False), self.proof(foreground=False), self.proof(route="list"),
                         self.proof(route="own"), self.proof(route="thread")):
            self.assertEqual(self.call("POST", "views", auth=self.buyer, body=rejected)[0], 403)
        owner_detail = self.proof(account="cloud-owner")
        self.assertEqual(self.call("POST", "views", auth=self.owner, body=owner_detail),
                         (403, {"error": "self_view"}))
        proof = self.proof()
        self.assertEqual(self.call("POST", "views", body=proof)[0], 401)
        self.assertEqual(self.call("POST", "views", auth=self.guest, body=proof)[0], 403)
        self.assertEqual(self.call("POST", "views", auth=self.buyer, body=proof, kind="job", publication=self.job)[0], 403)
        self.assertEqual(self.call("POST", "views", auth=self.buyer, body=proof), (201, {"recorded": True}))
        self.assertEqual(self.call("POST", "views", auth=self.buyer, body=proof), (200, {"recorded": False}))
        replay = dict(proof, opening=uid())
        self.assertEqual(self.call("POST", "views", auth=self.buyer, body=replay)[0], 403)
        self.assertEqual(self.call("POST", "views", auth=self.buyer, body=self.proof(opening=proof["opening"]))[0], 409)
        self.assertEqual(self.call(), (200, {"views": 1, "favorites": 0}))
        self.assertEqual(self.call("POST", "views", auth=self.buyer, body=self.proof())[0], 201)
        expired = self.proof()
        self.now += 31
        self.assertEqual(self.call("POST", "views", auth=self.buyer, body=expired)[0], 403)
        self.assertEqual(self.call(), (200, {"views": 2, "favorites": 0}))

    def test_idempotent_concurrent_detail_retry(self):
        proof = self.proof()
        barrier = threading.Barrier(2)
        def submit():
            barrier.wait(timeout=3)
            return self.call("POST", "views", auth=self.buyer, body=proof)[0]
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            attempts = [pool.submit(submit) for _ in range(2)]
            self.assertCountEqual([future.result(timeout=3) for future in attempts], [201, 200])
        self.assertEqual(self.call(), (200, {"views": 1, "favorites": 0}))

    def test_active_favorites_are_unique_and_stale_device_cannot_undo_removal(self):
        add, remove = uid(), uid()
        self.assertEqual(self.favorite(None, active=True, revision=0)[0], 401)
        self.assertEqual(self.favorite(self.owner, active=True, revision=0)[0], 403)
        self.assertEqual(self.favorite(self.buyer, active=True, revision=0, operation=add), (200, {"active": True, "revision": 1}))
        self.assertEqual(self.favorite(self.buyer, active=True, revision=0, operation=add)[0], 200)
        self.assertEqual(self.favorite(self.buyer, active=False, revision=0, operation=add)[0], 409)
        self.assertEqual(self.favorite(self.buyer, active=True, revision=1)[0], 200)
        self.assertEqual(self.call()[1]["favorites"], 1)
        self.assertEqual(self.favorite(self.guest, active=True, revision=0)[0], 200)
        self.assertEqual(self.call()[1]["favorites"], 2)
        self.assertEqual(self.favorite(self.buyer, active=False, revision=2, operation=remove), (200, {"active": False, "revision": 3}))
        self.assertEqual(self.favorite(self.buyer, active=False, revision=2, operation=remove)[0], 200)
        self.assertEqual(self.favorite(self.buyer, active=True, revision=0, operation=add), (200, {"active": False, "revision": 3}))
        self.assertEqual(self.favorite(self.buyer, active=True, revision=0), (409, {"error": "favorite_revision_conflict"}))
        self.assertEqual(self.call(action="favorite", auth=self.buyer), (200, {"active": False, "revision": 3}))
        self.assertEqual(self.call(action="favorite", auth=self.guest), (200, {"active": True, "revision": 1}))
        self.assertEqual(self.call(), (200, {"views": 0, "favorites": 1}))
        self.assertEqual(self.favorite(self.guest, active=False, revision=1)[0], 200)
        self.assertEqual(self.call()[1]["favorites"], 0)

    def test_application_receipts_confirmed_private_and_complete_or_unavailable(self):
        job = {"kind": "job", "publication": self.job}
        incomplete = {"kind": "job", "publication": self.partial}
        self.assertEqual(self.call(**job), (200, {"views": 0, "favorites": 0}))
        self.assertEqual(self.call(action="owner", auth=self.buyer, **job)[0], 404)
        self.assertEqual(self.call(action="owner", auth=self.owner, **job),
                         (200, {"views": 0, "favorites": 0, "confirmed_applications": 2}))
        self.assertEqual(self.call(action="owner", auth=self.owner, **incomplete),
                         (503, {"error": "application_receipts_unavailable"}))
        self.assertEqual(self.call(**incomplete), (200, {"views": 0, "favorites": 0}))
        self.assertEqual(self.call("POST", "applications", auth=self.owner, body={"confirmed": True}, **job)[0], 404)
        self.assertEqual(self.broker.dispatch("GET", "/v1/inbox", {}, self.owner), (200, {"threads": []}))

    def test_session_auth_revocation_and_nonfixture_stays_closed(self):
        self.broker.dispatch("POST", "/v1/session/revoke", {}, self.buyer)
        self.assertEqual(self.call("POST", "views", auth=self.buyer, body=self.proof())[0], 401)
        closed = Broker(mode="production", apple=self.apple, cloud=self.cloud, apns=FixtureAPNs())
        with self.assertRaisesRegex(Rejection, "fixture_disabled"):
            closed.dispatch("GET", f"/v1/metrics/sale/{self.sale}", {})


    def test_loopback_http_public_aggregate_private_count_and_no_mint_route(self):
        with LoopbackFixtureHTTP(self.broker) as server:
            worker = threading.Thread(target=server.serve_forever,
                                      kwargs={"poll_interval": 0.02}, daemon=True)
            worker.start()
            base = f"http://127.0.0.1:{server.server_port}/v1/metrics/job/{self.job}"
            opener = build_opener(ProxyHandler({}))

            def http(suffix="", *, session=None, body=None):
                headers = {"Content-Type": "application/json"}
                if session:
                    headers["Authorization"] = "Bearer " + session
                data = None if body is None else json.dumps(body).encode()
                try:
                    with opener.open(Request(base + suffix, data=data, headers=headers), timeout=3) as response:
                        self.assertEqual(response.headers["Cache-Control"], "no-store")
                        return response.status, json.loads(response.read())
                except HTTPError as error:
                    return error.code, json.loads(error.read())

            try:
                self.assertEqual(http(), (200, {"views": 0, "favorites": 0}))
                self.assertEqual(http("/owner")[0], 401)
                self.assertEqual(http("/owner", session=self.guest)[0], 404)
                self.assertEqual(http("/owner", session=self.owner)[1]["confirmed_applications"], 2)
                self.assertEqual(http("/proof", session=self.buyer, body={"opening": uid()})[0], 404)
                proof = self.proof(kind="job", publication=self.job)
                self.assertEqual(http("/views", session=self.buyer, body=proof), (201, {"recorded": True}))
                self.assertEqual(http(), (200, {"views": 1, "favorites": 0}))
            finally:
                server.shutdown()
                worker.join(timeout=3)


if __name__ == "__main__":
    unittest.main()
