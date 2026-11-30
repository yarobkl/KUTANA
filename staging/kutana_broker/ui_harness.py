"""Synthetic-only entry point for the isolated iOS Simulator target."""
import argparse
import json
from pathlib import Path
from broker import Broker, FixtureApple, FixtureCloudKit, FixtureAPNs, LoopbackFixtureHTTP, MODE, VerifiedListing, ConfirmedApplication

SALE = "10000000-0000-4000-8000-000000000001"
JOB = "10000000-0000-4000-8000-000000000002"
APPLICATION = "10000000-0000-4000-8000-000000000003"
DOC = "10000000-0000-4000-8000-000000000004"

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--swift-config", type=Path, required=True)
    file = parser.parse_args().swift_config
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
        server.serve_forever()

if __name__ == "__main__":
    main()
