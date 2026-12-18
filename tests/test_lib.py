#!/usr/bin/env python3
"""Tests for scripts/lib.py — pure logic only, no sbx/docker needed."""
import os
import sys
import tempfile
import time
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO / "scripts"))

TMP = tempfile.mkdtemp()
os.environ["SBX_PI_STATE_DIR"] = str(Path(TMP) / "state")
import lib  # noqa: E402


class LibTest(unittest.TestCase):
    def setUp(self):
        self.ws = Path(tempfile.mkdtemp(dir=TMP))

    def test_find_manifest(self):
        self.assertIsNone(lib.find_manifest(self.ws))
        (self.ws / "apm.toml").write_text("[dependencies]\n")
        self.assertEqual(lib.find_manifest(self.ws), str(self.ws / "apm.toml"))

    def test_manifest_hash_and_tag(self):
        p = self.ws / "apm.toml"
        p.write_text("[dependencies]\n")
        h1 = lib.manifest_hash(str(p))
        self.assertEqual(len(h1), 64)
        self.assertEqual(h1, lib.manifest_hash(str(p)))
        p.write_text("[dependencies]\nextra\n")
        self.assertNotEqual(h1, lib.manifest_hash(str(p)))
        tag = lib.variant_tag(h1)
        self.assertEqual(tag, f"127.0.0.1:5411/sbx-pi:local-{h1[:12]}")
        self.assertEqual(lib.variant_hash(tag), h1[:12])

    def test_manifest_hash_includes_lockfile(self):
        p = self.ws / "apm.toml"
        p.write_text("[dependencies]\n")
        h1 = lib.manifest_hash(str(p))
        Path(str(p) + ".lock").write_text("lock\n")
        self.assertNotEqual(h1, lib.manifest_hash(str(p)))
        Path(str(p) + ".lock").unlink()

    def test_apm_deps_normalizes(self):
        p = self.ws / "apm.toml"
        p.write_text('[dependencies]\n'
                     '"apm:github.com/foo/skills" = "1.0.0"\n'
                     '"npm:some-pkg" = "^2.0.0"\n'
                     '"git:github.com/bar/baz" = "0.3.1"\n'
                     '\n[other]\n"ignored:ref" = "9.9.9"\n')
        self.assertEqual(lib.apm_deps(str(p)),
                         ["git:github.com/foo/skills", "npm:some-pkg",
                          "git:github.com/bar/baz"])

    def test_default_refs(self):
        self.assertEqual(lib.default_manifest_refs(),
                         ["git:github.com/t1/tdder", "npm:pi-requesty-discover"])

    def test_write_manifest_roundtrip(self):
        lib.write_manifest(self.ws, ["git:github.com/t1/tdder", "npm:pi-requesty-discover"])
        self.assertEqual(lib.apm_deps(str(self.ws / "apm.toml")),
                         ["git:github.com/t1/tdder", "npm:pi-requesty-discover"])
        lib.write_manifest(self.ws, [])
        self.assertEqual(lib.apm_deps(str(self.ws / "apm.toml")), [])
        self.assertTrue((self.ws / "apm.toml").is_file())

    def test_last_used_and_stale(self):
        self.assertEqual(lib.last_used("abc123"), 0)
        lib.touch_last_used("abc123")
        self.assertGreater(lib.last_used("abc123"), 0)
        now = int(time.time())
        self.assertFalse(lib.is_stale("abc123", 0, now))
        self.assertTrue(lib.is_stale("oldhash", now - 31 * 86400, now))
        self.assertFalse(lib.is_stale("nostate", now, now))

    def test_require_docker_exits_when_daemon_down(self):
        class FakeCompleted:
            returncode = 1
        orig = lib.subprocess.run
        lib.subprocess.run = lambda *a, **k: FakeCompleted()
        try:
            with self.assertRaises(SystemExit) as cm:
                lib.require_docker()
            self.assertIn("docker daemon", str(cm.exception))
        finally:
            lib.subprocess.run = orig

    def test_require_docker_ok_when_daemon_up(self):
        class FakeCompleted:
            returncode = 0
        orig = lib.subprocess.run
        lib.subprocess.run = lambda *a, **k: FakeCompleted()
        try:
            lib.require_docker()  # must not raise
        finally:
            lib.subprocess.run = orig

    def test_select_image(self):
        tag, hash_, refs = lib.select_image(self.ws)
        self.assertEqual((tag, hash_, refs), ("127.0.0.1:5411/sbx-pi:local", "", []))
        (self.ws / "apm.toml").write_text('[dependencies]\n"apm:github.com/foo/skills" = "1.0.0"\n')
        tag, hash_, refs = lib.select_image(self.ws)
        h = lib.manifest_hash(str(self.ws / "apm.toml"))
        self.assertEqual(tag, f"127.0.0.1:5411/sbx-pi:local-{h[:12]}")
        self.assertEqual(refs, ["git:github.com/foo/skills"])


if __name__ == "__main__":
    unittest.main(verbosity=1)
