#!/usr/bin/env python3
"""Tests for the image-store functions in scripts/lib.py, with sbx/docker/curl
stubbed on PATH. The stubs emulate the host docker daemon and the VM docker
API from $FAKE_DIR/images.json."""
import os
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO / "scripts"))

TMP = Path(tempfile.mkdtemp())
os.environ["SBX_PI_STATE_DIR"] = str(TMP / "state")
os.environ["SBX_PI_SOCK"] = str(TMP / "fake.sock")

BIN = TMP / "bin"
BIN.mkdir()
(BIN / "sbx").write_text('#!/bin/sh\necho "Socket: $SBX_PI_SOCK"\n')
(BIN / "docker").write_text("""#!/bin/sh
echo "docker $*" >> "$CALL_LOG"
case "$1" in
  image)
    shift 2
    tag=
    for a in "$@"; do case "$a" in -*) ;; '{{'*}}) ;; *) tag=$a;; esac; done
    if grep -q "\\"$tag\\"" "$FAKE_DIR/images.json" 2>/dev/null; then
      case " $* " in *" -f "*) grep "\\"$tag\\"" "$FAKE_DIR/images.json" | grep -o '"Created":"[^"]*"' | cut -d'"' -f4;; esac
      exit 0
    fi
    exit 1;;
  images)
    grep -o '"[^"]*local-[a-f0-9]*"' "$FAKE_DIR/images.json" 2>/dev/null | tr -d '"';;
esac
""")
(BIN / "curl").write_text("""#!/bin/sh
method=GET; url=
while [ $# -gt 0 ]; do
  case "$1" in
    -X) method=$2; shift 2;;
    --unix-socket|-H|--data-binary) shift 2;;
    -s|-f|-sf|-@|-*) shift;;
    http*) url=$1; shift;;
    *) shift;;
  esac
done
echo "curl $method $url" >> "$CALL_LOG"
case "$url" in
  */images/json)
    # VM image store: $FAKE_DIR/vm-images.json if present, else host images.json
    if [ -f "$FAKE_DIR/vm-images.json" ]; then cat "$FAKE_DIR/vm-images.json";
    else cat "$FAKE_DIR/images.json" 2>/dev/null || echo "[]"; fi;;
  */images/load) echo "loaded";;
  */images/*) echo "deleted ${url%%\\?*}" >> "$CALL_LOG";;
esac
""")
for f in BIN.iterdir():
    f.chmod(f.stat().st_mode | stat.S_IEXEC)

os.environ["PATH"] = f"{BIN}:{os.environ['PATH']}"
os.environ["CALL_LOG"] = str(TMP / "calls.log")
os.environ["FAKE_DIR"] = str(TMP / "fake")
(TMP / "fake").mkdir()
Path(os.environ["CALL_LOG"]).write_text("")

import lib  # noqa: E402

FAKE = Path(os.environ["FAKE_DIR"])
ISO = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
OLD = (datetime.now(timezone.utc) - timedelta(days=40)).strftime("%Y-%m-%dT%H:%M:%SZ")


def calls():
    return Path(os.environ["CALL_LOG"]).read_text()


class ImageTest(unittest.TestCase):
    def setUp(self):
        Path(os.environ["CALL_LOG"]).write_text("")
        self.ws = TMP / "ws"
        self.ws.mkdir(exist_ok=True)
        for f in self.ws.iterdir():
            f.unlink()

    def test_image_exists(self):
        (FAKE / "images.json").write_text(
            f'{{"Created":"{ISO}","RepoTags":["127.0.0.1:5411/sbx-pi:local"]}}\n'
            f'{{"Created":"{ISO}","RepoTags":["127.0.0.1:5411/sbx-pi:local-aaa111222333"]}}\n')
        self.assertTrue(lib.image_exists("127.0.0.1:5411/sbx-pi:local"))
        self.assertFalse(lib.image_exists("127.0.0.1:5411/sbx-pi:local-bbb111222333"))

    def test_vm_image_exists(self):
        (FAKE / "vm-images.json").write_text(
            f'[{{"RepoTags":["127.0.0.1:5411/sbx-pi:local-aaa111222333"]}}]\n')
        self.assertTrue(lib.vm_image_exists("127.0.0.1:5411/sbx-pi:local-aaa111222333"))
        self.assertFalse(lib.vm_image_exists("127.0.0.1:5411/sbx-pi:local-bbb111222333"))
        (FAKE / "vm-images.json").unlink()  # falls back to host images.json
        (FAKE / "images.json").write_text(
            f'[{{"RepoTags":["127.0.0.1:5411/sbx-pi:local"]}}]\n')
        self.assertTrue(lib.vm_image_exists("127.0.0.1:5411/sbx-pi:local"))

    def test_ensure_variant_image(self):
        (FAKE / "images.json").write_text(
            f'{{"Created":"{ISO}","RepoTags":["127.0.0.1:5411/sbx-pi:local-aaa111222333"]}}\n')
        lib.ensure_variant_image("127.0.0.1:5411/sbx-pi:local-aaa111222333",
                                 ["git:github.com/x/y"])
        self.assertNotIn("docker build", calls())
        lib.ensure_variant_image("127.0.0.1:5411/sbx-pi:local-bbb111222333",
                                 ["git:github.com/x/y"])
        self.assertIn("docker build", calls())
        self.assertIn("docker save", calls())
        self.assertIn("curl POST http://localhost/docker/images/load", calls())

    def test_ensure_variant_image_host_only_transfers_without_build(self):
        # On the host daemon but not in the VM store: save+load, no build.
        (FAKE / "images.json").write_text(
            f'{{"Created":"{ISO}","RepoTags":["127.0.0.1:5411/sbx-pi:local-aaa111222333"]}}\n')
        (FAKE / "vm-images.json").write_text("[]\n")
        lib.ensure_variant_image("127.0.0.1:5411/sbx-pi:local-aaa111222333",
                                 ["git:github.com/x/y"])
        c = calls()
        self.assertNotIn("docker build", c)
        self.assertIn("docker save", c)
        self.assertIn("curl POST http://localhost/docker/images/load", c)

    def test_prune_variants(self):
        (FAKE / "images.json").write_text(
            f'{{"Created":"{OLD}","RepoTags":["127.0.0.1:5411/sbx-pi:local-ccc111222333"]}}\n'
            f'{{"Created":"{ISO}","RepoTags":["127.0.0.1:5411/sbx-pi:local-ddd111222333"]}}\n'
            f'{{"Created":"{OLD}","RepoTags":["127.0.0.1:5411/sbx-pi:local"]}}\n')
        lib.touch_last_used("ddd111222333")  # recently used -> keep despite age
        lib.prune_variants()
        c = calls()
        self.assertIn("deleted http://localhost/docker/images/127.0.0.1:5411/sbx-pi:local-ccc111222333", c)
        self.assertIn("docker rmi -f 127.0.0.1:5411/sbx-pi:local-ccc111222333", c)
        self.assertNotIn("local-ddd111222333?force=1", c)
        self.assertNotIn("local?force=1", c)  # base never pruned
        self.assertFalse((lib.STATE_DIR / "last-used" / "ccc111222333").exists())


if __name__ == "__main__":
    unittest.main(verbosity=1)
