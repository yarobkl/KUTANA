"""Synthetic-only entry point for the isolated iOS Simulator target."""
import argparse
import json
import subprocess
import threading
from pathlib import Path
from broker import Broker, FixtureApple, FixtureCloudKit, FixtureAPNs, LoopbackFixtureHTTP, MODE, VerifiedListing, ConfirmedApplication

SALE = "10000000-0000-4000-8000-000000000001"
JOB = "10000000-0000-4000-8000-000000000002"
APPLICATION = "10000000-0000-4000-8000-000000000003"
DOC = "10000000-0000-4000-8000-000000000004"

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--swift-config", type=Path, required=True)
    parser.add_argument("--xcode-test", action="store_true")
    args = parser.parse_args()
    file = args.swift_config
    broker = Broker(mode=MODE, apple=FixtureApple(), cloud=FixtureCloudKit(
        listings={SALE: VerifiedListing("cloud-seller", "Annonce de recette")},
        applications={APPLICATION: ConfirmedApplication(JOB, "Offre de recette",
            "cloud-buyer", "cloud-seller", True, DOC)}), apns=FixtureAPNs(),
        simulator_harness=True)
    with LoopbackFixtureHTTP(broker) as server:
        config = f'''// Generated locally for Simulator-only UI tests, no credentials.
enum FixtureConfiguration {{
    static let port = {server.server_port}
    static let sale = {json.dumps(SALE)}
    static let application = {json.dumps(APPLICATION)}
}}
'''
        with file.open("x") as handle:
            handle.write(config)
        if not args.xcode_test:
            server.serve_forever()
            return
        worker = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.1}, daemon=True)
        worker.start()
        try:
            run_simulator(file.resolve().parent.parent)
        finally:
            server.shutdown()
            worker.join(timeout=3)
            file.unlink(missing_ok=True)

def run_simulator(recipe):
    import os
    result = Path(os.environ["RUNNER_TEMP"]) / "kutana-private-recipe.xcresult"
    print("Loopback fixture ready; generating separate simulator project.", flush=True)
    subprocess.run(["xcodegen", "generate"], cwd=recipe, check=True)
    inventory = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
    runtimes = inventory["devices"]
    device = next(row["udid"] for runtime in sorted(runtimes, reverse=True) if ".iOS-" in runtime
                  for row in runtimes[runtime] if row["name"].startswith("iPhone") and row["isAvailable"])
    subprocess.run(["xcodebuild", "-project", "KutanaDirectFixture.xcodeproj", "-scheme", "KutanaDirectFixture",
        "-configuration", "Debug", "-destination", f"platform=iOS Simulator,id={device}",
        "-parallel-testing-enabled", "NO", "CODE_SIGNING_ALLOWED=NO",
        "-resultBundlePath", str(result), "test"], cwd=recipe, check=True)

if __name__ == "__main__":
    main()
