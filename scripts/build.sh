#!/bin/sh
# Build the sandbox image and load it into the sbx VM image store. No push.
set -eu
cd "$(dirname "$0")/.."
IMAGE=127.0.0.1:5411/sbx-pi:local
docker build -t "$IMAGE" .
SOCK=$(sbx daemon status | sed -n "s/.*Socket:[[:space:]]*\(.*\)/\1/p")
docker save "$IMAGE" \
  | curl --unix-socket "$SOCK" -X POST -H "Content-Type: application/x-tar" \
      --data-binary @- "http://localhost/docker/images/load"
echo "loaded $IMAGE into the sbx VM image store"
