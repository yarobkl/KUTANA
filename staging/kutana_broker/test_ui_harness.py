import json
import threading
import unittest
import uuid
from urllib.request import ProxyHandler, Request, build_opener
from broker import Broker, FixtureApple, FixtureCloudKit, FixtureAPNs, LoopbackFixtureHTTP, MODE, VerifiedListing

class SimulatorHarnessSmoke(unittest.TestCase):
    def test_notifications_require_prior_consent_and_can_resume_after_relogin(self):
        listing = str(uuid.uuid4())
        broker = Broker(mode=MODE, apple=FixtureApple(), cloud=FixtureCloudKit(
            listings={listing: VerifiedListing("cloud-seller", "Synthetic")}), apns=FixtureAPNs(),
            simulator_harness=True)
        with LoopbackFixtureHTTP(broker) as server:
            rpc = build_opener(ProxyHandler({}))
            t = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": .02}, daemon=True)
            t.start()
            try:
                def request(route, session=None, data=None):
                    headers = {"Content-Type": "application/json"}
                    if session:
                        headers["Authorization"] = "Bearer " + session["session"]
                    req = Request(f"http://127.0.0.1:{server.server_port}" + route,
                                  data=json.dumps(data).encode() if data is not None else None, headers=headers)
                    with rpc.open(req, timeout=4) as response:
                        return json.load(response)
                def login(role):
                    return request("/fixture/simulator/login", data={"role":role})
                buyer, seller = login("buyer"), login("seller")
                thread_id = request("/v1/threads", buyer, {"kind":"sale","context":listing})["id"]
                def send():
                    request(f"/v1/threads/{thread_id}/messages", buyer, {
                        "operation": str(uuid.uuid4()), "opaque_packet":"Zml4dHVyZQ", "confirmed":True})
                def permission(allowed):
                    request("/v1/devices", seller, {"fixture_device":seller["fixture_device"],"allowed":allowed})
                def alert():
                    return request("/fixture/simulator/notification", seller)["thread"]
                send()
                permission(True)
                self.assertIsNone(alert())
                send()
                self.assertEqual(alert(), thread_id)
                send()
                permission(False)
                permission(True)
                self.assertIsNone(alert())
                new_seller = login("seller")
                self.assertEqual(request("/v1/inbox", new_seller)["threads"][0]["id"], thread_id)
                self.assertEqual(request("/v1/inbox", login("outsider"))["threads"], [])
            finally:
                server.shutdown()
                t.join(timeout=3)
