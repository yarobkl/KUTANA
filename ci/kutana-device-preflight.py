"""Check an isolated Apple development QA build without exposing signing data."""
import argparse
import datetime as dt
import plistlib
import sys

BUNDLE = "fr.yaroconsulting.kutana.cloudqa"
CONTAINER = "iCloud.fr.yaroconsulting.kutana"
TEAM = "UK4UQCQ57G"
ENVIRONMENT = "com.apple.developer.icloud-container-environment"
CONTAINERS = "com.apple.developer.icloud-container-identifiers"
SERVICES = "com.apple.developer.icloud-services"
APPLE_SIGN_IN = "com.apple.developer.applesignin"
APPLE_TEAM = "com.apple.developer.team-identifier"
PUSH = "aps-environment"


def values(field):
    return field if isinstance(field, list) else [field]


def verify(info, signature, profile, now, *, push_recipe=False):
    failures = []
    app_id = f"{TEAM}.{BUNDLE}"
    allowed = profile.get("Entitlements", {})
    expiration = profile.get("ExpirationDate")
    if isinstance(expiration, dt.datetime) and expiration.tzinfo is None:
        expiration = expiration.replace(tzinfo=dt.timezone.utc)

    checks = (
        (info.get("CFBundleIdentifier") == BUNDLE, "Not the isolated CloudQA bundle"),
        (signature.get("application-identifier") == app_id, "Unexpected signed application identifier"),
        (allowed.get("application-identifier") == app_id, "Provisioning profile is not scoped to CloudQA"),
        (signature.get(APPLE_TEAM) == TEAM and TEAM in values(profile.get("TeamIdentifier")), "Unexpected Apple team"),
        (signature.get("get-task-allow") is True and allowed.get("get-task-allow") is True,
         "Expected development signing, not distribution"),
        (bool(profile.get("ProvisionedDevices")) and not profile.get("ProvisionsAllDevices"),
         "Expected an individually registered target device"),
        (isinstance(expiration, dt.datetime) and expiration > now, "Expired or missing provisioning profile"),
        (signature.get(ENVIRONMENT) == "Development" and "Development" in values(allowed.get(ENVIRONMENT)),
         "Not authorized for the Development CloudKit environment"),
        (signature.get(CONTAINERS) == [CONTAINER] and CONTAINER in values(allowed.get(CONTAINERS)),
         "Expected only the designated KUTANA iCloud container"),
        ("CloudKit" in values(signature.get(SERVICES)) and "CloudKit" in values(allowed.get(SERVICES)),
         "CloudKit capability missing"),
        ("Default" in values(signature.get(APPLE_SIGN_IN)) and "Default" in values(allowed.get(APPLE_SIGN_IN)),
         "Sign in with Apple capability missing"),
    )
    if push_recipe:
        devices = profile.get("ProvisionedDevices")
        ios_platforms = info.get("CFBundleSupportedPlatforms")
        transport = info.get("NSAppTransportSecurity", {})
        # No debug transport exceptions in an artifact with real identity/push.
        checks += (
            (signature.get(PUSH) == "development" and allowed.get(PUSH) == "development",
             "Signed app and profile must both use APNs Sandbox"),
            (type(devices) is list and all(type(d) is str and d.strip() == d and d for d in devices)
             and len({d.casefold() for d in devices}) == 2,
             "Expected exactly two distinct registered devices"),
            (ios_platforms == ["iPhoneOS"], "Expected an iPhoneOS device artifact"),
            (type(transport) is dict and not transport, "ATS exceptions are not allowed for the push recipe"),
        )
    for valid, reason in checks:
        if not valid:
            failures.append(reason)
    return failures


def self_test():
    now = dt.datetime.now(dt.timezone.utc)
    rights = {
        "application-identifier": f"{TEAM}.{BUNDLE}", APPLE_TEAM: TEAM, "get-task-allow": True,
        ENVIRONMENT: "Development", CONTAINERS: [CONTAINER], SERVICES: ["CloudKit"], APPLE_SIGN_IN: ["Default"],
    }
    profile = {
        "TeamIdentifier": [TEAM], "Entitlements": dict(rights), "ProvisionedDevices": ["synthetic"],
        "ExpirationDate": now + dt.timedelta(days=1),
    }
    info = {"CFBundleIdentifier": BUNDLE}
    assert not verify(info, rights, profile, now)
    assert verify(info, dict(rights, **{ENVIRONMENT: "Production"}), profile, now)
    assert verify(info, dict(rights, **{CONTAINERS: [CONTAINER, "iCloud.other"]}), profile, now)
    assert verify({"CFBundleIdentifier": "fr.yaroconsulting.kutana"}, rights, profile, now)
    assert verify(info, rights, dict(profile, ExpirationDate=now), now)
    print("CloudQA signing preflight predicates passed on synthetic inputs")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Check an isolated signed CloudQA development artifact.")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--push-recipe", action="store_true")
    parser.add_argument("plists", nargs="*")
    args = parser.parse_args()
    if args.self_test and not args.plists and not args.push_recipe:
        self_test()
    elif len(args.plists) == 3 and not args.self_test:
        try:
            blobs = []
            for path in args.plists:
                with open(path, "rb") as source:
                    blob = plistlib.load(source)
                if type(blob) is not dict:
                    raise ValueError
                blobs.append(blob)
            if type(blobs[2].get("Entitlements")) is not dict:
                raise ValueError
        except (OSError, ValueError, TypeError, plistlib.InvalidFileException):
            raise SystemExit("CloudQA preflight: unreadable signing input") from None
        failures = verify(*blobs, dt.datetime.now(dt.timezone.utc), push_recipe=args.push_recipe)
        if failures:
            for reason in failures:
                print(f"CloudQA preflight: {reason}", file=sys.stderr)
            sys.exit(1)
        if args.push_recipe:
            print("Signed CloudQA development entitlements verified for APNs Sandbox")
        else:
            print("Signed CloudQA development entitlements verified")
    else:
        parser.error("Provide Info.plist, signed entitlements and profile plist, or --self-test")
