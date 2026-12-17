#!/bin/sh
# End-to-end test for sbx-pi's variant-image mechanism. Runs on the HOST with
# the real sbx CLI + VM image store (unlike test_lib.py/test_image.py, which
# stub everything). Requires: sbx, docker, curl, and a built base image
# (./scripts/build; skip with SKIP_BUILD=1).
#
# Usage: sh tests/e2e.sh
set -eu
cd "$(dirname "$0")/.."
REPO=$PWD

SBX_PI_STATE_DIR=${SBX_PI_STATE_DIR:-$HOME/.config/sbx-pi}
SKIP_BUILD=${SKIP_BUILD:-0}
NAME="e2e-$$"
WS=$(mktemp -d)
CREATED_TAGS=""
fail=0

cleanup() {
  sbx rm --force "$NAME" >/dev/null 2>&1 || true
  sbx rm --force "$NAME-2" >/dev/null 2>&1 || true
  for t in $CREATED_TAGS; do
    sock=$(sbx daemon status | sed -n 's/.*Socket:[[:space:]]*\(.*\)/\1/p')
    curl -sf --unix-socket "$sock" -X DELETE "http://localhost/docker/images/$t?force=1" >/dev/null 2>&1 || true
  done
  rm -rf "$WS"
}
trap cleanup EXIT

check() { # name expected actual
  if [ "$2" = "$3" ]; then echo "ok   - $1"; else echo "FAIL - $1: expected [$2] got [$3]"; fail=1; fi
}

img_exists() { # tag — host daemon (variants are built there before VM load)
  docker image inspect "$1" >/dev/null 2>&1
}

list_variants() {
  docker images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | grep 'sbx-pi:local-' || true
}

[ "$SKIP_BUILD" = 0 ] && python3 "$REPO/scripts/build" >/dev/null

# sanity: base image must be visible to the host daemon
check "base image present" "yes" "$(img_exists 127.0.0.1:5411/sbx-pi:local && echo yes || echo no)"

# --- 1. workspace with apm.toml -> variant image built, package loaded ---
cat > "$WS/apm.toml" <<'EOF'
[dependencies]
"apm:github.com/t1/tdder" = "*"
EOF
HASH1=$( (cat "$WS/apm.toml"; [ -f "$WS/apm.toml.lock" ] && cat "$WS/apm.toml.lock"; ) | { command -v sha256sum >/dev/null 2>&1 && sha256sum || shasum -a 256; } | cut -d' ' -f1 | cut -c1-12)
TAG1="127.0.0.1:5411/sbx-pi:local-$HASH1"
CREATED_TAGS="$TAG1"

( cd "$WS" && python3 "$REPO/scripts/sbx-pi" --detach --name "$NAME" ) >"$WS/run1.log" 2>&1 || { echo "runner failed, run1.log:"; cat "$WS/run1.log"; exit 1; }
check "variant image in VM store" "yes" "$(img_exists "$TAG1" && echo yes || { echo "no; variants on host: [$(list_variants | tr '\n' ' ')]"; echo no; })"
check "last-used state file" "yes" "$([ -f "$SBX_PI_STATE_DIR/last-used/$HASH1" ] && echo yes || echo no)"
out=
for i in 1 2 3 4 5 6 7 8 9 10; do
  out=$(sbx exec "$NAME" sh -c 'ls /home/agent/.pi/agent/packages 2>&1; echo ---; grep -o "git:github.com/t1/tdder" /home/agent/.pi/agent/settings.json 2>&1' 2>&1) && break
  sleep 2
done
check "tdder package installed in sandbox" "yes" "$(printf '%s' "$out" | grep -q tdder && echo yes || { echo "no; exec output: [$out]"; echo no; })"

# --- 2. manifest change -> new hash -> new image ---
printf '"npm:pi-requesty-discover" = "*"\n' >> "$WS/apm.toml"
HASH2=$( (cat "$WS/apm.toml") | { command -v sha256sum >/dev/null 2>&1 && sha256sum || shasum -a 256; } | cut -d' ' -f1 | cut -c1-12)
TAG2="127.0.0.1:5411/sbx-pi:local-$HASH2"
CREATED_TAGS="$CREATED_TAGS $TAG2"
[ "$HASH1" != "$HASH2" ] && r=yes || r=no
check "manifest change -> new hash" "yes" "$r"
( cd "$WS" && python3 "$REPO/scripts/sbx-pi" --detach --name "$NAME-2" ) >/dev/null
check "new variant image in VM store" "yes" "$(img_exists "$TAG2" && echo yes || echo no)"

# --- 3. pruning: backdate last-used 40d -> variant pruned on next start ---
touch -d '40 days ago' "$SBX_PI_STATE_DIR/last-used/$HASH1" 2>/dev/null \
  || touch -t "$(date -v-40d +%Y%m%d%H%M)" "$SBX_PI_STATE_DIR/last-used/$HASH1"
( cd "$WS" && python3 "$REPO/scripts/sbx-pi" --detach --name "$NAME-2" ) >/dev/null 2>&1 || true
check "stale variant pruned" "no" "$(img_exists "$TAG1" && echo yes || echo no)"
check "recent variant kept" "yes" "$(img_exists "$TAG2" && echo yes || echo no)"

sbx rm --force "$NAME" >/dev/null 2>&1 || true
sbx rm --force "$NAME-2" >/dev/null 2>&1 || true

[ "$fail" -eq 0 ] && echo "E2E ALL PASS" || { echo "E2E FAILURES"; exit 1; }
