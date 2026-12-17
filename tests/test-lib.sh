#!/bin/sh
# Tests for scripts/lib.sh — pure logic only, no sbx/docker needed.
set -eu
cd "$(dirname "$0")/.."

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export SBX_PI_STATE_DIR="$TMP/state"

. scripts/lib.sh

fail=0
check() { # name expected actual
  if [ "$2" = "$3" ]; then echo "ok   - $1"; else echo "FAIL - $1: expected [$2] got [$3]"; fail=1; fi
}

# --- find_manifest ---
check "no manifest -> empty" "" "$(find_manifest "$TMP")"
printf '[dependencies]\n' > "$TMP/apm.toml"
check "apm.toml found" "$TMP/apm.toml" "$(find_manifest "$TMP")"

# --- manifest_hash / variant_tag ---
h1=$(manifest_hash "$TMP/apm.toml")
check "hash is 64 hex" "64" "$(printf '%s' "$h1" | wc -c | tr -d ' ')"
h2=$(manifest_hash "$TMP/apm.toml")
check "hash deterministic" "$h1" "$h2"
printf 'extra\n' >> "$TMP/apm.toml"
check "hash changes with content" "no" "$([ "$h1" = "$(manifest_hash "$TMP/apm.toml")" ] && echo yes || echo no)"
tag=$(variant_tag "$h1")
check "variant tag format" "127.0.0.1:5411/sbx-pi:local-$(printf '%s' "$h1" | cut -c1-12)" "$tag"
check "variant_hash roundtrip" "$(printf '%s' "$h1" | cut -c1-12)" "$(variant_hash "$tag")"

# --- apm_deps ---
cat > "$TMP/apm.toml" <<'EOF'
[dependencies]
"apm:github.com/foo/skills" = "1.0.0"
"npm:some-pkg" = "^2.0.0"
"git:github.com/bar/baz" = "0.3.1"

[other]
"ignored:ref" = "9.9.9"
EOF
check "apm_deps normalizes refs" "git:github.com/foo/skills
npm:some-pkg
git:github.com/bar/baz" "$(apm_deps "$TMP/apm.toml")"

# --- default_manifest_refs (checkbox defaults for prompt_manifest) ---
check "default refs = tdder + requesty" "git:github.com/t1/tdder
npm:pi-requesty-discover" "$(default_manifest_refs)"

# --- write_manifest: pi refs -> apm.toml (round-trips through apm_deps) ---
WS3="$TMP/ws3"; mkdir -p "$WS3"
write_manifest "$WS3" git:github.com/t1/tdder npm:pi-requesty-discover
check "write_manifest both" "git:github.com/t1/tdder
npm:pi-requesty-discover" "$(apm_deps "$WS3/apm.toml")"
write_manifest "$WS3"
check "write_manifest none -> empty manifest" "" "$(apm_deps "$WS3/apm.toml")"
check "write_manifest none -> file exists" "0" "$( [ -f "$WS3/apm.toml" ] && echo 0 || echo 1 )"

# --- prompt_manifest: writes apm.toml from y/N answers (default Y) ---
WS2="$TMP/ws2"; mkdir -p "$WS2"
printf 'y\nn\n' | prompt_manifest "$WS2" >/dev/null
check "prompt y/n -> tdder only" "git:github.com/t1/tdder" "$(apm_deps "$WS2/apm.toml")"
printf '\nn\n' | prompt_manifest "$WS2" >/dev/null
check "prompt Enter/n -> tdder only (default Y)" "git:github.com/t1/tdder" "$(apm_deps "$WS2/apm.toml")"
printf 'y\ny\n' | prompt_manifest "$WS2" >/dev/null
check "prompt y/y -> both" "git:github.com/t1/tdder
npm:pi-requesty-discover" "$(apm_deps "$WS2/apm.toml")"
printf 'n\nn\n' | prompt_manifest "$WS2" >/dev/null
check "prompt n/n -> empty manifest still written" "0" "$( [ -f "$WS2/apm.toml" ] && echo 0 || echo 1 )"
check "prompt n/n -> no deps" "" "$(apm_deps "$WS2/apm.toml")"

# --- last_used / touch_last_used / is_stale ---
check "last_used missing -> 0" "0" "$(last_used abc123)"
touch_last_used abc123
check "last_used after touch > 0" "yes" "$([ "$(last_used abc123)" -gt 0 ] && echo yes || echo no)"
now=$(date +%s)
check "recently used not stale" "no" "$(is_stale abc123 0 "$now" && echo yes || echo no)"
old=$(( now - 31 * 86400 ))
check "31d unused stale" "yes" "$(is_stale oldhash "$old" "$now" && echo yes || echo no)"
check "recent created, no state -> not stale" "no" "$(is_stale nostate "$now" "$now" && echo yes || echo no)"

[ "$fail" -eq 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
