"""Advance both opt-in Sparkle feeds together, after the release is live."""

import argparse
import base64
import hashlib
import json
from pathlib import Path
import plistlib
import re
import subprocess
import xml.etree.ElementTree as ET


FEEDS = {"appcast.xml": "arm64", "appcast-x86_64.xml": "x86_64"}
REF = "refs/heads/updates-beta"
SP = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"


def require(condition, reason):
    if not condition:
        raise SystemExit(reason)


def api(repo, path, payload=None, method="POST"):
    args = ["gh", "api", f"repos/{repo}/{path}"]
    if payload is not None:
        args.extend(["--method", method, "--input", "-"])
    response = subprocess.run(args, check=True, stdout=subprocess.PIPE, text=True,
                              input=json.dumps(payload) if payload is not None else None)
    return json.loads(response.stdout)


def parse(data):
    rss = ET.fromstring(data)
    require(len(rss.findall("channel/item")) == 1 and
            rss.findtext(f"channel/{SP}bundleIdentifier") == "org.pimtap.app" and
            b"<!-- sparkle-signatures:" in data, "Invalid signed appcast")
    item = rss.find("channel/item")
    return item, int(item.findtext(SP + "version"))


def local_feeds(repo, tag, build):
    feeds, assets = {}, []
    for name, arch in FEEDS.items():
        data = Path(name).read_bytes()
        item, number = parse(data)
        archive = f"PimTap-{tag[1:]}-{arch}-update.zip"
        link = f"https://github.com/{repo}/releases/download/{tag}/{archive}"
        require(number == build and item.findtext(SP + "shortVersionString") == tag[1:] and
                item.findtext(SP + "channel") == ("beta" if "-" in tag else None),
                f"Wrong build or channel in {name}")
        enclosure = item.find("enclosure")
        require(len(item.findall("enclosure")) == 1 and enclosure.get("url") == link and
                enclosure.get(SP + "edSignature") and
                enclosure.get("length") == str(Path(archive).stat().st_size),
                f"Wrong update archive in {name}")
        feeds[name] = data
        assets.extend([name, archive])
    return feeds, assets


def verify_release(repo, tag, names):
    release = api(repo, f"releases/tags/{tag}")
    require(not release["draft"] and release["tag_name"] == tag and
            release["prerelease"] == ("-" in tag), "Release is not live on the expected channel")
    assets = {asset["name"]: asset for asset in release["assets"]}
    for name in names:
        asset = assets.get(name)
        digest = hashlib.sha256(Path(name).read_bytes()).hexdigest()
        require(asset and asset["state"] == "uploaded" and asset["digest"] == "sha256:" + digest and
                asset["browser_download_url"] == f"https://github.com/{repo}/releases/download/{tag}/{name}",
                f"Release asset missing or different: {name}")


def advance(repo, tag, build, publish):
    feeds, assets = local_feeds(repo, tag, build)
    if publish:
        verify_release(repo, tag, assets)

    refs = api(repo, "git/matching-refs/heads/updates-beta")
    parent = next((ref["object"]["sha"] for ref in refs if ref["ref"] == REF), None)
    if parent:
        tree = api(repo, f"git/trees/{parent}")
        entries = {entry["path"]: entry for entry in tree["tree"]}
        require(not tree["truncated"] and entries.keys() == feeds.keys(), "Unexpected beta branch contents")
        previous = {}
        for name, entry in entries.items():
            require(entry["mode"] == "100644", "Expected a regular file")
            blob = api(repo, "git/blobs/" + entry["sha"])
            previous[name] = base64.b64decode(blob["content"])
        if previous == feeds:
            print("Beta feeds already match", tag)
            return
        require(all(parse(data)[1] < build for data in previous.values()),
                "Refusing to replace the same or a newer build")
    if not publish:
        return

    # Create an independent root on first publish. A non-fast-forward update
    # fails if another publisher advances the branch between the read and write.
    tree = api(repo, "git/trees", {"tree": [
        {"path": name, "mode": "100644", "type": "blob", "content": data.decode("utf-8")}
        for name, data in feeds.items()
    ]})
    metadata = {"message": "Update Sparkle feeds for " + tag,
                "tree": tree["sha"], "parents": [parent] if parent else []}
    if repo == "0x03b5/pimtap":
        metadata["author"] = metadata["committer"] = {
            "name": "0x03b5", "email": "81892709+0x03b5@users.noreply.github.com"}
    commit = api(repo, "git/commits", metadata)
    if parent:
        updated = api(repo, "git/" + REF, {"sha": commit["sha"], "force": False}, "PATCH")
    else:
        updated = api(repo, "git/refs", {"ref": REF, "sha": commit["sha"]})
    require(updated["ref"] == REF and updated["object"]["sha"] == commit["sha"], "Feed publication failed")
    print("Published both beta feeds for", tag, commit["sha"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("repo")
    parser.add_argument("tag")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--publish", action="store_true")
    args = parser.parse_args()
    require(re.fullmatch(r"[A-Za-z0-9-]+/[A-Za-z0-9_.-]+", args.repo), "Invalid repository")
    info = plistlib.loads((Path(__file__).resolve().parents[1] / "Resources/Info.plist").read_bytes())
    version = info["CFBundleShortVersionString"]
    suffix = info.get("PimTapPrerelease", "")
    require(args.tag == "v" + version + ("-" + suffix if suffix else ""), "Tag does not match source")
    advance(args.repo, args.tag, int(info["CFBundleVersion"]), args.publish)
