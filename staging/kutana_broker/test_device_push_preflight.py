import copy
import datetime as dt
import runpy
import unittest
from pathlib import Path

check = runpy.run_path(str(Path(__file__).resolve().parents[2] / "ci" / "kutana-device-preflight.py"))


class DevicePushPreflightTests(unittest.TestCase):
    def setUp(self):
        team, bundle, container = (check[x] for x in ("TEAM", "BUNDLE", "CONTAINER"))
        self.now = dt.datetime.now(dt.timezone.utc)
        self.info = {"CFBundleIdentifier": bundle, "CFBundleSupportedPlatforms": ["iPhoneOS"]}
        self.signature = {
            "application-identifier": f"{team}.{bundle}", check["APPLE_TEAM"]: team,
            "get-task-allow": True, check["PUSH"]: "development",
            check["ENVIRONMENT"]: "Development", check["CONTAINERS"]: [container],
            check["SERVICES"]: ["CloudKit"], check["APPLE_SIGN_IN"]: ["Default"],
        }
        self.profile = {"TeamIdentifier": [team], "Entitlements": copy.deepcopy(self.signature),
                        "ProvisionedDevices": ["fixture-A", "fixture-B"],
                        "ExpirationDate": self.now + dt.timedelta(days=1)}

    def problems(self, *, push_recipe=True):
        return check["verify"](self.info, self.signature, self.profile, self.now, push_recipe=push_recipe)

    def test_isolated_device_profile_passes(self):
        self.assertEqual(self.problems(), [])

    def test_sandbox_required_in_signature_and_profile(self):
        for node in (self.signature, self.profile["Entitlements"]):
            node[check["PUSH"]] = "production"
            self.assertTrue(any("Sandbox" in issue for issue in self.problems()))
            del node[check["PUSH"]]
            self.assertTrue(any("Sandbox" in issue for issue in self.problems()))
            node[check["PUSH"]] = "development"

    def test_production_cloudkit_stays_blocked_even_with_sandbox_push(self):
        self.signature[check["ENVIRONMENT"]] = "Production"
        self.assertTrue(any("Development CloudKit" in issue for issue in self.problems()))

    def test_legacy_cloudqa_check_without_push_is_unchanged(self):
        del self.signature[check["PUSH"]]
        self.assertFalse(self.problems(push_recipe=False))
        self.assertTrue(self.problems())

    def test_signed_build_must_be_scoped_to_two_registered_devices(self):
        for field in (["fixture-A"], ["fixture-A", "fixture-a"],
                      ["fixture-A", "fixture-B", "fixture-C"], "fixture-A fixture-B"):
            self.profile["ProvisionedDevices"] = field
            self.assertTrue(any("distinct" in issue for issue in self.problems()))

    def test_no_simulator_or_transport_exception(self):
        self.info["CFBundleSupportedPlatforms"] = ["iPhoneSimulator"]
        self.info["NSAppTransportSecurity"] = {"NSAllowsLocalNetworking": True}
        result = self.problems()
        self.assertTrue(any("iPhoneOS" in issue for issue in result))
        self.assertTrue(any("ATS" in issue for issue in result))

    def test_distribution_signing_rejected(self):
        self.signature["get-task-allow"] = False
        self.assertTrue(any("distribution" in issue for issue in self.problems()))


if __name__ == "__main__":
    unittest.main()
