#!/bin/sh
# Tests for the image-store functions in scripts/lib.sh, with sbx/docker/curl
# stubbed on PATH. The curl stub emulates the VM docker API from $FAKE_IMAGES.
set -eu
cd "$(dirname "$0")/.."

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export SBX_PI_STATE_DIR="$TMP/state"
export SBX_PI_SOCK="$TMP/fake.sock"
mkdir -p "$TMP/bin"

# --- stubs ---
cat > "$TMP/bin/sbx" <<'EOF'
#!/bin/sh
echo "Socket: $SBX_PI_SOCK"
EOF
cat > "$TMP/bin/docker" <<'EOF'
#!/bin/sh
echo "docker $*" >> "$CALL_LOG"
case "$1" in
  image)
    shift 2  # drop "image inspect"
    tag=
    for a in "$@"; do case "$a" in -*) ;; '{{'*}}) ;; *) tag=$a;; esac; done
    if grep -q "\"$tag\"" "$FAKE_DIR/images.json" 2>/dev/null; then
      case " $* " in *" -f "*) grep "\"$tag\"" "$FAKE_DIR/images.json" | grep -o '"Created":"[^"]*"' | cut -d'"' -f4;; esac
      exit 0
    fi
    exit 1;;
  images)
    grep -o '"[^"]*local-[a-f0-9]*"' "$FAKE_DIR/images.json" 2>/dev/null | tr -d '"';;
esac
EOF
# curl stub: emulates image inspect/list/load/delete against $FAKE_DIR
cat > "$TMP/bin/curl" <<'EOF'
#!/bin/sh
# parse args: --unix-socket S -X METHOD [--data-binary D|-@-] URL
method=GET; url=
while [ $# -gt 0 ]; do
  case "$1" in
    -X) method=$2; shift 2;;
    --unix-socket) shift 2;;
    -H|--data-binary) shift 2;;
    -s|-f|-sf) shift;;
    -@|-*) shift;;
    http*) url=$1; shift;;
    *) shift;;
  esac
done
echo "curl $method $url" >> "$CALL_LOG"
case "$url" in
  */images/json)
    cat "$FAKE_DIR/images.json";;
  */images/load)
    echo "loaded";;
  */images/*/json)
    tag=${url#*/images/}; tag=${tag%/json}
    line=$(grep "\"$tag\"" "$FAKE_DIR/images.json" || true)
    if [ -n "$line" ]; then
      created=$(printf '%s\n' "$line" | grep -o '"Created":"[^"]*"' | cut -d'"' -f4)
      printf '{"Created":"%s"}\n' "$created"
    else
      exit 22
    fi;;
  */images/*)
    tag=${url%%\?*}; tag=${tag#*/images/}
    echo "deleted $tag" >> "$CALL_LOG";;
esac
EOF
chmod +x "$TMP/bin/"*
export PATH="$TMP/bin:$PATH"
export CALL_LOG="$TMP/calls.log"; : > "$CALL_LOG"
export FAKE_DIR="$TMP/fake"; mkdir -p "$FAKE_DIR"

. scripts/lib.sh

fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   - $1"; else echo "FAIL - $1: expected [$2] got [$3]"; fail=1; fi; }

# --- select_image ---
WS="$TMP/ws"; mkdir -p "$WS"
out=$(select_image "$WS")
tag=$(printf '%s' "$out" | cut -d' ' -f1)
check "no manifest -> default variant tag" "127.0.0.1:5411/sbx-pi:local-$(printf 'git:github.com/t1/tdder\nnpm:pi-requesty-discover\n' | sha256 | cut -d' ' -f1 | cut -c1-12)" "$tag"
check "default refs in select_image" "git:github.com/t1/tdder npm:pi-requesty-discover" "$(printf '%s' "$out" | cut -d' ' -f3-)"

cat > "$WS/apm.toml" <<'EOF'
[dependencies]
"apm:github.com/foo/skills" = "1.0.0"
EOF
out=$(select_image "$WS")
check "apm.toml -> its hash tag" "127.0.0.1:5411/sbx-pi:local-$(manifest_hash "$WS/apm.toml" | cut -c1-12)" "$(printf '%s' "$out" | cut -d' ' -f1)"
check "apm.toml refs normalized" "git:github.com/foo/skills" "$(printf '%s' "$out" | cut -d' ' -f3-)"

# --- image_exists / ensure_variant_image ---
iso=$(date -u +%Y-%m-%dT%H:%M:%SZ)
cat > "$FAKE_DIR/images.json" <<EOF
{"Created":"$iso","RepoTags":["127.0.0.1:5411/sbx-pi:local"]}
{"Created":"$iso","RepoTags":["127.0.0.1:5411/sbx-pi:local-aaa111222333"]}
EOF
check "base image exists" "yes" "$(image_exists 127.0.0.1:5411/sbx-pi:local && echo yes || echo no)"
check "missing variant not exists" "no" "$(image_exists 127.0.0.1:5411/sbx-pi:local-bbb111222333 && echo yes || echo no)"
: > "$CALL_LOG"
ensure_variant_image 127.0.0.1:5411/sbx-pi:local-aaa111222333 git:github.com/x/y
check "existing variant: no build" "no" "$(grep -q 'docker build' "$CALL_LOG" && echo yes || echo no)"
ensure_variant_image 127.0.0.1:5411/sbx-pi:local-bbb111222333 git:github.com/x/y
check "missing variant: builds+saves" "yes" "$(grep -q 'docker build' "$CALL_LOG" && grep -q 'docker save' "$CALL_LOG" && echo yes || echo no)"

# --- prune_variants ---
old_iso=$(date -u -d '40 days ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-40d +%Y-%m-%dT%H:%M:%SZ)
cat > "$FAKE_DIR/images.json" <<EOF
{"Created":"$old_iso","RepoTags":["127.0.0.1:5411/sbx-pi:local-ccc111222333"]}
{"Created":"$iso","RepoTags":["127.0.0.1:5411/sbx-pi:local-ddd111222333"]}
{"Created":"$old_iso","RepoTags":["127.0.0.1:5411/sbx-pi:local"]}
EOF
touch_last_used ddd111222333   # recently used -> keep despite list
: > "$CALL_LOG"
prune_variants
check "stale variant pruned" "yes" "$(grep -q 'deleted 127.0.0.1:5411/sbx-pi:local-ccc111222333' "$CALL_LOG" && echo yes || echo no)"
check "recently-used variant kept" "no" "$(grep -q 'deleted .*local-ddd111222333' "$CALL_LOG" && echo yes || echo no)"
check "base image never pruned" "no" "$(grep -q 'deleted 127.0.0.1:5411/sbx-pi:local?' "$CALL_LOG" && echo yes || echo no)"

[ "$fail" -eq 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
