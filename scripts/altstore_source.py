import argparse
import hashlib
import json
import plistlib
from datetime import datetime, timezone
from pathlib import Path
from zipfile import ZipFile


def main():
    parser = argparse.ArgumentParser(description="Generate an AltStore Classic source from a magShorts IPA.")
    parser.add_argument("ipa", type=Path)
    parser.add_argument("repository")
    parser.add_argument("commit")
    parser.add_argument("tag")
    args = parser.parse_args()

    with ZipFile(args.ipa) as archive:
        info = plistlib.loads(archive.read("Payload/MagShorts.app/Info.plist"))
    with args.ipa.open("rb") as ipa:
        sha256 = hashlib.file_digest(ipa, "sha256").hexdigest()

    repository_url = f"https://github.com/{args.repository}"
    icon_url = (
        f"https://raw.githubusercontent.com/{args.repository}/{args.commit}"
        "/MagShorts/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
    )
    source = {
        "name": "magShorts",
        "website": repository_url,
        "apps": [{
            "name": "magShorts",
            "bundleIdentifier": info["CFBundleIdentifier"],
            "developerName": args.repository.split("/")[0],
            "localizedDescription": "Read articles from your own magShorts server on iPhone and iPad.",
            "iconURL": icon_url,
            "tintColor": "#C96442",
            "versions": [{
                "version": info["CFBundleShortVersionString"],
                "buildVersion": info["CFBundleVersion"],
                "date": datetime.now(timezone.utc).isoformat(timespec="seconds"),
                "downloadURL": f"{repository_url}/releases/download/{args.tag}/{args.ipa.name}",
                "size": args.ipa.stat().st_size,
                "sha256": sha256,
                "minOSVersion": info["MinimumOSVersion"],
            }],
            "appPermissions": {
                "entitlements": [],
                "privacy": {
                    key: value for key, value in info.items()
                    if key.startswith("NS") and key.endswith("UsageDescription")
                },
            },
        }],
        "news": [],
    }
    print(json.dumps(source, indent=2))


if __name__ == "__main__":
    main()
