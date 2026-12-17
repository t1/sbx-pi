"""Shared helpers for sbx-pi and build (python3, stdlib only).

Env overrides: SBX_PI_REGISTRY, SBX_PI_STATE_DIR, SBX_PI_PRUNE_AFTER_DAYS,
SBX_PI_MANIFEST_NAME, SBX_PI_SOCK.
"""
import hashlib
import os
import re
import subprocess
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path

REGISTRY = os.environ.get("SBX_PI_REGISTRY", "127.0.0.1:5411")
BASE_IMAGE = f"{REGISTRY}/sbx-pi:local"
STATE_DIR = Path(os.environ.get("SBX_PI_STATE_DIR", Path.home() / ".config/sbx-pi"))
PRUNE_AFTER_DAYS = int(os.environ.get("SBX_PI_PRUNE_AFTER_DAYS", "30"))
MANIFEST_NAME = os.environ.get("SBX_PI_MANIFEST_NAME", "apm.toml")


def default_manifest_refs():
    """Default packages offered when the workspace has no manifest."""
    return ["git:github.com/t1/tdder", "npm:pi-requesty-discover"]


def write_manifest(ws, refs):
    """Write an apm.toml with the given pi refs into the workspace."""
    lines = ["[dependencies]"]
    for r in refs:
        key = f"apm:{r[4:]}" if r.startswith("git:") else r
        lines.append(f'"{key}" = "*"')
    path = Path(ws) / MANIFEST_NAME
    path.write_text("\n".join(lines) + "\n")
    print(f"Wrote {path}")


def find_manifest(ws):
    """Path of the workspace manifest, or None."""
    p = Path(ws) / MANIFEST_NAME
    return str(p) if p.is_file() else None


def manifest_hash(path):
    """Content hash of a manifest (+ its lockfile if present)."""
    h = hashlib.sha256()
    h.update(Path(path).read_bytes())
    lock = Path(str(path) + ".lock")
    if lock.is_file():
        h.update(lock.read_bytes())
    return h.hexdigest()


def variant_tag(hash12full):
    return f"{REGISTRY}/sbx-pi:local-{hash12full[:12]}"


def variant_hash(tag):
    return tag.split(":local-", 1)[1]


def apm_deps(path):
    """Refs from an apm.toml [dependencies] table, normalized to pi refs."""
    refs = []
    in_deps = False
    for line in Path(path).read_text().splitlines():
        if line.startswith("["):
            in_deps = line.strip() == "[dependencies]"
            continue
        m = re.match(r'\s*"([^"]+)"\s*=', line) if in_deps else None
        if m:
            ref = re.sub(r"^apm:", "", m.group(1))
            if not re.match(r"^[a-z]+:", ref):
                ref = "git:" + ref
            refs.append(ref)
    return refs


def last_used(hash_):
    """Last-used epoch for a variant hash: state file mtime, else 0."""
    p = STATE_DIR / "last-used" / hash_
    return int(p.stat().st_mtime) if p.is_file() else 0


def touch_last_used(hash_):
    d = STATE_DIR / "last-used"
    d.mkdir(parents=True, exist_ok=True)
    (d / hash_).touch()


def is_stale(hash_, created, now):
    lu = last_used(hash_) or created
    return lu < now - PRUNE_AFTER_DAYS * 86400


def sbx_sock():
    if os.environ.get("SBX_PI_SOCK"):
        return os.environ["SBX_PI_SOCK"]
    out = subprocess.run(["sbx", "daemon", "status"], capture_output=True, text=True).stdout
    m = re.search(r"Socket:\s*(\S+)", out)
    return m.group(1) if m else ""


def api(method, path, data=None):
    """Talk to the VM's docker daemon via the sandboxd socket.

    data is raw bytes (e.g. a docker save tar) sent via --data-binary @-.
    """
    cmd = ["curl", "-sf", "--unix-socket", sbx_sock(), "-X", method]
    if data is not None:
        cmd += ["--data-binary", "@-"]
    cmd.append("http://localhost" + path)
    return subprocess.run(cmd, input=data, capture_output=True).stdout


def image_exists(tag):
    """Host daemon (variants are always built there first)."""
    return subprocess.run(["docker", "image", "inspect", tag],
                          capture_output=True).returncode == 0


def list_variant_tags():
    """All variant tags in the host daemon (superset of the VM store)."""
    out = subprocess.run(["docker", "images", "--format", "{{.Repository}}:{{.Tag}}"],
                         capture_output=True, text=True).stdout
    return sorted(l for l in out.splitlines() if f"{REGISTRY}/sbx-pi:local-" in l)


def created_epoch(tag):
    """Host daemon Created timestamp (RFC3339) as epoch seconds."""
    out = subprocess.run(["docker", "image", "inspect", "-f", "{{.Created}}", tag],
                         capture_output=True, text=True).stdout.strip()
    t = re.sub(r"\.\d+", "", out).rstrip("Z")
    dt = datetime.strptime(t, "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc)
    return int(dt.timestamp())


def build_variant_image(tag, refs):
    """Build a variant on top of the base image; load it into the VM store."""
    with tempfile.TemporaryDirectory() as tmp:
        lines = [f"FROM {BASE_IMAGE}", "USER agent"]
        # pi install takes exactly one <source>; one RUN per ref
        lines += [f"RUN pi install {r}" for r in refs]
        Path(tmp, "Dockerfile").write_text("\n".join(lines) + "\n")
        subprocess.run(["docker", "build", "-q", "-t", tag, tmp], check=True,
                       capture_output=True)
        saved = subprocess.run(["docker", "save", tag], check=True, capture_output=True)
        api("POST", "/docker/images/load", data=saved.stdout)


def ensure_variant_image(tag, refs):
    if not image_exists(tag):
        build_variant_image(tag, refs)


def prune_variants():
    """Delete variant images unused for more than PRUNE_AFTER_DAYS.

    The base image (no local- suffix) is never pruned. Pruned from both the
    host daemon and the VM store.
    """
    now = int(time.time())
    for tag in list_variant_tags():
        h = variant_hash(tag)
        if is_stale(h, created_epoch(tag), now):
            subprocess.run(["docker", "rmi", "-f", tag], capture_output=True)
            api("DELETE", f"/docker/images/{tag}?force=1")
            p = STATE_DIR / "last-used" / h
            if p.is_file():
                p.unlink()


def select_image(ws):
    """Resolve the image for a workspace: (tag, hash, refs).

    With a manifest: the variant tag for its hash. Without one: the base
    image (hash and refs empty).
    """
    m = find_manifest(ws)
    if m:
        refs = apm_deps(m)
        hash_ = manifest_hash(m)
        return variant_tag(hash_), hash_[:12], refs
    return BASE_IMAGE, "", []
