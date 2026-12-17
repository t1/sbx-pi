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

# Write an apm.toml with the given pi refs into the workspace.
write_manifest() { # workspace ref...
  local ws=$1 r
  shift
  {
    printf '[dependencies]\n'
    for r in "$@"; do
      case $r in
        git:*) printf '"apm:%s" = "*"\n' "${r#git:}";;
        *)     printf '"%s" = "*"\n' "$r";;
      esac
    done
  } > "$ws/$SBX_PI_MANIFEST_NAME"
  printf 'Wrote %s\n' "$ws/$SBX_PI_MANIFEST_NAME"
}

# Interactively ask which default packages to include (Y/n per line, both
# pre-selected) and write the chosen refs as apm.toml into the workspace.
# Fallback for hosts without python3 — scripts/sbx-pi prefers the curses
# checkbox TUI (scripts/prompt_manifest.py) when available.
prompt_manifest() { # workspace
  local ws=$1 r ans refs=""
  printf 'No %s in %s — include default packages? (Y/n per line)\n' "$SBX_PI_MANIFEST_NAME" "$ws"
  for r in $(default_manifest_refs); do
    case $r in
      git:*) key="apm:${r#git:}";;
      *)     key=$r;;
    esac
    printf '  include %s? [Y/n] ' "$key"
    read ans
    case $ans in n|N) ;; *) refs="$refs $r";; esac
  done
  write_manifest "$ws" $refs
}

# Path of the workspace manifest, or empty if none. Always exits 0.
find_manifest() {
  local f="$1/$SBX_PI_MANIFEST_NAME"
  if [ -f "$f" ]; then printf '%s\n' "$f"; fi
  return 0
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

# --- VM image store access via the sandboxd docker socket ---

sbx_sock() {
  if [ -n "${SBX_PI_SOCK:-}" ]; then printf '%s\n' "$SBX_PI_SOCK"; return; fi
  sbx daemon status | sed -n 's/.*Socket:[[:space:]]*\(.*\)/\1/p'
}

# api METHOD PATH [DATA] — talk to the VM's docker daemon.
api() {
  local method=$1 path=$2
  if [ $# -ge 3 ]; then
    curl -sf --unix-socket "$(sbx_sock)" -X "$method" --data-binary "$3" "http://localhost$path"
  else
    curl -sf --unix-socket "$(sbx_sock)" -X "$method" "http://localhost$path"
  fi
}

image_exists() { # tag — host daemon (variants are always built there first)
  docker image inspect "$1" >/dev/null 2>&1
}

# All variant tags in the host daemon (superset of the VM store; the runner
# builds on the host, then loads into the VM).
list_variant_tags() {
  docker images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null \
    | grep "$SBX_PI_REGISTRY/sbx-pi:local-" | sort -u || true
}

# Docker's RFC3339 Created -> epoch seconds (GNU/BSD date). Reads arg or stdin.
iso8601_epoch() {
  local t=${1:-}
  [ -n "$t" ] || read t
  t=${t%.*}; t=${t%Z}
  if date -d "$t" +%s >/dev/null 2>&1; then date -d "$t" +%s; else date -j -f '%Y-%m-%dT%H:%M:%S' "$t" +%s; fi
}

created_epoch() { # tag — host daemon Created timestamp
  docker image inspect -f '{{.Created}}' "$1" 2>/dev/null | iso8601_epoch
}
# Build a variant image on top of the base image and load it into the VM
# store (same flow as scripts/build.sh). args: tag refs...
build_variant_image() {
  local tag=$1; shift
  local tmp; tmp=$(mktemp -d)
  {
    printf 'FROM %s\nUSER agent\n' "$SBX_PI_BASE_IMAGE"
    local r
    # pi install takes exactly one <source>; one RUN per ref (as in the base Dockerfile)
    for r in "$@"; do printf 'RUN pi install %s\n' "$r"; done
  } > "$tmp/Dockerfile"
  docker build -q -t "$tag" "$tmp"
  docker save "$tag" \
    | curl -sf --unix-socket "$(sbx_sock)" -X POST \
        -H 'Content-Type: application/x-tar' --data-binary @- \
        "http://localhost/docker/images/load"
  rm -rf "$tmp"
}

# Ensure the variant image for a manifest exists in the VM store.
ensure_variant_image() { # tag refs...
  local tag=$1; shift
  image_exists "$tag" || build_variant_image "$tag" "$@"
}

# Delete variant images unused for more than SBX_PI_PRUNE_AFTER_DAYS.
# The base image (no local- suffix) is never pruned. Pruned from both the
# host daemon and the VM store.
prune_variants() {
  local now tag h created
  now=$(date +%s)
  for tag in $(list_variant_tags); do
    h=$(variant_hash "$tag")
    created=$(created_epoch "$tag")
    if is_stale "$h" "$created" "$now"; then
      docker rmi -f "$tag" >/dev/null 2>&1 || true
      api DELETE "/docker/images/$tag?force=1" >/dev/null 2>&1 || true
      rm -f "$SBX_PI_STATE_DIR/last-used/$h"
    fi
  done
}

# Resolve the image to run for a workspace: variant tag for its manifest
# (apm.toml); without a manifest the base image is used as-is (it already
# bakes the default refs). Echoes one line: "tag hash ref1 ref2 ..."
# (hash and refs are empty for the base image).
select_image() { # workspace
  local ws=$1 m refs hash tag
  m=$(find_manifest "$ws")
  if [ -n "$m" ]; then
    refs=$(apm_deps "$m" | tr '\n' ' ')
    hash=$(manifest_hash "$m")
    tag=$(variant_tag "$hash")
    refs=${refs% }
  else
    tag=$SBX_PI_BASE_IMAGE
    hash=
    refs=
  fi
  printf '%s %s %s\n' "$tag" "$hash" "$refs"
}
