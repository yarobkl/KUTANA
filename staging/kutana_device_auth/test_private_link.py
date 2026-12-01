import concurrent.futures
import json
from pathlib import Path
import ssl
import subprocess
import tempfile
import threading
import unittest
from urllib.error import HTTPError
from urllib.request import Request, urlopen
import uuid
from wsgiref.simple_server import make_server, WSGIRequestHandler

from cryptography.fernet import Fernet
from apple_identity import AppleIdentityRejected
from development_identity import IdentityRejected
from private_link import PrivateLink, TEXTS


class LocalHTTPS(WSGIRequestHandler):
    def get_environ(self):
        return super().get_environ() | {"HTTPS": "on"}

    def log_message(self, *_):
        pass


class PrivateLinkTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        base = Path(self.temp.name)
        cert, key = base / "cert.pem", base / "key.pem"
        subprocess.run(["openssl", "req", "-x509", "-nodes", "-newkey", "rsa:2048",
                        "-keyout", str(key), "-out", str(cert), "-days", "1",
                        "-subj", "/CN=localhost", "-addext", "subjectAltName=IP:127.0.0.1"],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.client_tls = ssl.create_default_context(cafile=str(cert))
        server_tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        server_tls.minimum_version = ssl.TLSVersion.TLSv1_2
        server_tls.load_cert_chain(cert, key)
        self.db = base / "test.sqlite"
        self.key = Fernet.generate_key()
        self.accounts = {"buyer": "cloud-buyer", "seller": "cloud-seller"}
        self.time = 1000
        self.service = self.new_service()
        self.server = make_server("127.0.0.1", 0, self.service, handler_class=LocalHTTPS)
        self.server.socket = server_tls.wrap_socket(self.server.socket, server_side=True)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.addCleanup(self.stop)
        self.origin = f"https://127.0.0.1:{self.server.server_port}"

    def stop(self):
        self.server.shutdown()
        self.thread.join(timeout=3)
        self.server.server_close()

    def new_service(self):
        def apple(token, *, nonce, consume_nonce):
            if token not in ("buyer", "seller", "outsider") or not consume_nonce(nonce):
                raise AppleIdentityRejected
            return token
        def cloud(*, api_token, web_token, expected_system_creator):
            if api_token != "fixture" or web_token != expected_system_creator:
                raise IdentityRejected
        return PrivateLink(self.db, self.key, self.accounts, "fixture",
                           apple_check=apple, cloud_check=cloud, clock=lambda: self.time)

    def call(self, endpoint, body=None, token=None):
        headers = {"Accept":"application/json"}
        if token:
            headers["Authorization"] = "Bearer " + token
        if body is not None:
            headers["Content-Type"] = "application/json"
        request = Request(self.origin + endpoint, None if body is None else json.dumps(body).encode(), headers)
        try:
            response = urlopen(request, context=self.client_tls, timeout=5)
        except HTTPError as exc:
            response = exc
        with response:
            self.assertEqual(response.headers["Cache-Control"], "no-store")
            return response.status, json.load(response)

    def credentials(self, who, creator=None):
        status, body = self.call("/v1/link/challenge", {})
        self.assertEqual(status, 200)
        return dict(challenge=body["challenge"], apple_token=who, cloud_token=creator or "cloud-"+who)

    def login(self, who):
        status, body = self.call("/v1/link/complete", self.credentials(who))
        self.assertEqual(status, 200)
        return body["session"]

    def test_roundtrip_persists_and_retry_does_not_duplicate(self):
        a,b = self.login("buyer"),self.login("seller")
        path = "/v1/recipe/messages"
        post = {"operation":str(uuid.uuid4()),"choice":"availability","confirmed":True}
        status, result = self.call(path, post, a)
        self.assertEqual(status, 201)
        self.assertEqual(self.call(path, post, a), (200, result))
        self.assertEqual(self.call(path, post | {"choice":"available"}, a)[0], 409)
        self.assertEqual(self.call(path, post | {"confirmed":False}, a)[0], 403)
        self.server.set_app(self.new_service())
        self.assertEqual(self.call(path, token=b), (200, {"messages":[{"id":result["id"],"mine":False,
                                                                       "text":TEXTS["availability"]}]}))
        for account, choice in ((b,"available"),):
            self.assertEqual(self.call(path, dict(post, operation=str(uuid.uuid4()),choice=choice), account)[0], 201)
        self.assertEqual(len(self.call(path,token=a)[1]["messages"]), 2)
        self.assertNotIn(TEXTS["availability"].encode("utf-8"), self.db.read_bytes())

    def test_wrong_accounts_revocation_expiry_and_replay(self):
        self.assertEqual(self.call("/v1/link/complete",self.credentials("outsider"))[0],401)
        self.assertEqual(self.call("/v1/link/complete",self.credentials("buyer","cloud-seller"))[0],401)
        creds = self.credentials("buyer")
        self.assertEqual(self.call("/v1/link/complete",creds)[0],200)
        self.assertEqual(self.call("/v1/link/complete",creds)[0],401)
        sid = self.login("buyer")
        self.assertEqual(self.call("/v1/recipe/messages")[0],401)
        self.assertEqual(self.call("/v1/session/revoke",{},sid)[0],200)
        self.assertEqual(self.call("/v1/recipe/messages",token=sid)[0],401)
        sid = self.login("buyer")
        self.time += 901
        self.assertEqual(self.call("/v1/recipe/messages",token=sid)[0],401)

    def test_nonce_is_atomic(self):
        nonce = self.credentials("buyer")["challenge"]
        with concurrent.futures.ThreadPoolExecutor(5) as pool:
            self.assertEqual(sum(pool.map(self.service.consume, [nonce] * 5)),1)

    def test_reject_reconfigured_database(self):
        with self.assertRaisesRegex(ValueError, "pairing_changed"):
            PrivateLink(self.db,self.key,{"unknown":"cloud-buyer","seller":"cloud-seller"},"fixture")
