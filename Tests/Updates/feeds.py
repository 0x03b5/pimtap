"""Run the real publisher against an in-memory repository and synthetic feeds."""

import base64
import hashlib
import importlib.util
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("publisher", Path("scripts/publish-beta-feed.py"))
publisher = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publisher)
repo = "sample/PimTap"


class FeedTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.addCleanup(os.chdir, Path.cwd())
        os.chdir(work.name)
        self.files = {}
        self.writes = []
        self.prepare("v1.0.0-beta.1", 10)
        mock = patch.object(publisher, "api", self.api)
        mock.start()
        self.addCleanup(mock.stop)

    def prepare(self, tag, build):
        self.tag, self.build = tag, build
        beta = "-" in tag
        self.release = {"draft": False, "prerelease": beta, "tag_name": tag, "assets": []}
        url = f"https://github.com/{repo}/releases/download/{tag}/"
        channel = "<s:channel>beta</s:channel>" if beta else ""
        for name, arch in publisher.FEEDS.items():
            archive = f"PimTap-{tag[1:]}-{arch}-update.zip"
            Path(archive).write_bytes(b"zip")
            Path(name).write_text(f'''<rss xmlns:s="{publisher.SP[1:-1]}"><channel>
              <s:bundleIdentifier>org.pimtap.app</s:bundleIdentifier><item>{channel}
              <s:version>{build}</s:version><s:shortVersionString>{tag[1:]}</s:shortVersionString>
              <enclosure url="{url}{archive}" s:edSignature="fixture" length="3"/>
              </item></channel></rss><!-- sparkle-signatures: fixture -->''')
            for file in [name, archive]:
                digest = hashlib.sha256(Path(file).read_bytes()).hexdigest()
                self.release["assets"].append(dict(name=file, browser_download_url=url + file,
                                                   digest="sha256:" + digest, state="uploaded"))

    def api(self, target, path, payload=None, method="POST"):
        self.assertEqual(target, repo)
        if path == "releases/tags/" + self.tag:
            return self.release
        if path == "git/matching-refs/heads/updates-beta":
            return [{"ref": publisher.REF, "object": {"sha": "tip"}}] if self.files else []
        if path == "git/trees/tip":
            return {"truncated": False, "tree": [dict(path=k, mode="100644", sha=k) for k in self.files]}
        if path.startswith("git/blobs/"):
            return {"content": base64.b64encode(self.files[path.split("/")[-1]])}
        self.writes.append(path)
        if path == "git/trees":
            self.next = {x["path"]: x["content"].encode() for x in payload["tree"]}
            self.assertEqual(self.next, {k: Path(k).read_bytes() for k in publisher.FEEDS})
            return {"sha": "tree"}
        if path == "git/commits":
            self.assertEqual(payload["parents"], ["tip"] if self.files else [])
            return {"sha": "new"}
        if self.files:
            self.assertEqual((path, method, payload), ("git/refs/heads/updates-beta", "PATCH", {"sha": "new", "force": False}))
        else:
            self.assertEqual((path, method, payload), ("git/refs", "POST", {"sha": "new", "ref": publisher.REF}))
        self.files = self.next
        return {"ref": publisher.REF, "object": {"sha": "new"}}

    def publish(self, write=True):
        publisher.advance(repo, self.tag, self.build, write)

    def test_publish_both_once_then_stable(self):
        self.publish(False)
        self.assertEqual(self.writes, [])
        self.publish()
        self.publish()
        self.assertEqual(len(self.writes), 3)
        self.prepare("v1.0.0", 11)
        self.publish()
        self.assertEqual(len(self.writes), 6)
        for build in (11, 9):
            self.prepare("v1.0.1-beta.1", build)
            self.assertRaises(SystemExit, self.publish, False)
            self.assertRaises(SystemExit, self.publish)
        self.assertEqual(len(self.writes), 6)

    def test_incomplete_or_wrong_release(self):
        for field, value in [("draft", True), ("prerelease", False), ("assets", [])]:
            with patch.dict(self.release, {field: value}):
                self.assertRaises(SystemExit, self.publish)
        self.release["assets"][-1]["digest"] = "wrong"
        self.assertRaises(SystemExit, self.publish)
        path = Path("appcast.xml")
        path.write_text(path.read_text().replace("<s:channel>beta</s:channel>", ""))
        self.assertRaises(SystemExit, self.publish, False)
        self.assertEqual(self.writes, [])


if __name__ == "__main__":
    unittest.main()
