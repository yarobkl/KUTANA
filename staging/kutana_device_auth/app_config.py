"""WSGI factory. Deploy only behind a trusted TLS edge with request throttling."""
import json
import os
from pathlib import Path

from private_link import PrivateLink


def create_app():
    if os.environ.get("KUTANA_MODE") != "development-private-two-device":
        raise RuntimeError("development_configuration_required")
    volume = Path(os.environ["KUTANA_PRIVATE_DB"])
    if not volume.is_absolute() or not volume.parent.is_dir():
        raise RuntimeError("private_volume_required")
    os.umask(0o077)
    return PrivateLink(volume, os.environ["KUTANA_STORAGE_KEY"].encode("ascii"),
                       json.loads(os.environ["KUTANA_APPLE_CLOUD_TEST_PAIRS"]),
                       os.environ["KUTANA_CLOUDKIT_DEVELOPMENT_TOKEN"])
