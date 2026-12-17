# Shared helpers for sbx-pi, sourced by scripts/sbx-pi and the tests.
# POSIX sh (dash-safe).

SBX_PI_REGISTRY="${SBX_PI_REGISTRY:-127.0.0.1:5411}"
SBX_PI_BASE_IMAGE="$SBX_PI_REGISTRY/sbx-pi:local"
SBX_PI_STATE_DIR="${SBX_PI_STATE_DIR:-$HOME/.config/sbx-pi}"
SBX_PI_PRUNE_AFTER_DAYS="${SBX_PI_PRUNE_AFTER_DAYS:-30}"
SBX_PI_MANIFEST_NAME="${SBX_PI_MANIFEST_NAME:-apm.toml}"

# Default packages when the workspace has no manifest: everything the base
# image used to bake in.
default_manifest_refs() {
  printf '%s\n' 'git:github.com/t1/tdder' 'npm:pi-requesty-discover'
}

# Path of the workspace manifest, or empty if none.
find_manifest() {
  local f="$1/$SBX_PI_MANIFEST_NAME"
  [ -f "$f" ] && printf '%s\n' "$f"
}

sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; }

# mtime of a file in epoch seconds, 0 if missing (macOS/Linux stat).
mtime() {
  local f=$1
  [ -f "$f" ] || { echo 0; return; }
  if stat -c %Y "$f" >/dev/null 2>&1; then stat -c %Y "$f"; else stat -f %m "$f"; fi
}

# Content hash of a manifest (+ its lockfile if present).
manifest_hash() {
  { cat "$1"; [ -f "$1.lock" ] && cat "$1.lock"; } | sha256 | cut -d' ' -f1
}

# Image tag for a manifest hash: <registry>/sbx-pi:local-<hash12>
variant_tag() {
  printf '%s/sbx-pi:local-%s\n' "$SBX_PI_REGISTRY" "$(printf '%s' "$1" | cut -c1-12)"
}

# Hash suffix of a variant tag.
variant_hash() { printf '%s' "$1" | sed 's/.*:local-//'; }

# Refs from an apm.toml [dependencies] table, normalized to pi refs.
apm_deps() {
  awk '
    /^\[dependencies\]/ { in_deps = 1; next }
    /^\[/               { in_deps = 0 }
    in_deps && match($0, /"[^"]+"/ ) {
      ref = substr($0, RSTART + 1, RLENGTH - 2)
      sub(/^apm:/, "", ref)
      if (ref !~ /^[a-z]+:/) ref = "git:" ref
      print ref
    }
  ' "$1"
}

# Last-used epoch for a variant hash: state file mtime, else 0.
last_used() { mtime "$SBX_PI_STATE_DIR/last-used/$1"; }

# Record a variant hash as used now.
touch_last_used() {
  local d="$SBX_PI_STATE_DIR/last-used"
  mkdir -p "$d"
  touch "$d/$1"
}

# Is a variant stale? args: hash created_epoch now_epoch
is_stale() {
  local hash=$1 created=$2 now=$3 lu cutoff
  lu=$(last_used "$hash")
  [ "$lu" -eq 0 ] && lu=$created
  cutoff=$(( now - SBX_PI_PRUNE_AFTER_DAYS * 86400 ))
  [ "$lu" -lt "$cutoff" ]
}
