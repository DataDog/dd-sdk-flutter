#!/bin/bash
# Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
# This product includes software developed at Datadog (https://www.datadoghq.com/).
# Copyright 2026-Present Datadog, Inc.

# Pulls or pushes the Session Replay golden images, stored in
# DataDog/dd-mobile-session-replay-snapshots like dd-sdk-ios' snapshots.
#
# Only a pointer per image is committed here: `_snapshots_/pointers/<name>.png.json`,
# containing `{"hash":"<sha1>"}`. The image is at `flutter/goldens/<sha1>.png`
# on the `snapshots` branch, and is copied to the git-ignored `_snapshots_/png/<name>.png`.
#
# Usage: tools/sr_snapshots.sh pull|push
#   pull: replaces the local images with the ones the pointers reference.
#   push: uploads the new local images and rewrites the pointers. Commit them afterwards.
#
# On CI, GH_TOKEN holds a read-only token to clone over HTTPS. Locally, it uses SSH.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SNAPSHOTS="$ROOT/packages/datadog_session_replay/example/golden_test/_snapshots_"
REPO="${SR_SNAPSHOTS_CLONE:-$ROOT/../dd-mobile-session-replay-snapshots}"
BRANCH=snapshots
REMOTE="$REPO/flutter/goldens"

remote_git() {
  if [ -n "${GH_TOKEN:-}" ]; then
    # In a header, so the token isn't saved in the clone's .git/config.
    git -c "http.https://github.com/.extraheader=AUTHORIZATION: basic $(printf 'x-access-token:%s' "$GH_TOKEN" | base64)" "$@"
  else
    git "$@"
  fi
}

update_clone() {
  if [ ! -d "$REPO/.git" ]; then
    local url=git@github.com:DataDog/dd-mobile-session-replay-snapshots.git
    [ -n "${GH_TOKEN:-}" ] && url=https://github.com/DataDog/dd-mobile-session-replay-snapshots.git
    remote_git clone -q --branch "$BRANCH" "$url" "$REPO"
    return
  fi
  if [ -n "$(git -C "$REPO" status --porcelain)" ]; then
    echo "❌ $REPO has uncommitted changes. Commit or discard them first." >&2
    exit 1
  fi
  remote_git -C "$REPO" fetch -q origin "+$BRANCH:refs/remotes/origin/$BRANCH"
  if git -C "$REPO" show-ref --verify --quiet "refs/heads/$BRANCH" &&
    ! git -C "$REPO" merge-base --is-ancestor "$BRANCH" "origin/$BRANCH"; then
    echo "❌ $REPO has unpushed commits on $BRANCH. Push them with \`git -C $REPO push origin $BRANCH\` first." >&2
    exit 1
  fi
  git -C "$REPO" checkout -q -B "$BRANCH" --track "origin/$BRANCH"
}

sha1() {
  if command -v shasum >/dev/null; then shasum -a 1 "$1"; else sha1sum "$1"; fi | cut -d' ' -f1
}

pull() {
  if [ ! -d "$SNAPSHOTS/pointers" ]; then
    echo "❌ No pointers in $SNAPSHOTS/pointers." >&2
    exit 1
  fi
  rm -rf "$SNAPSHOTS/png"
  local count=0
  while IFS= read -r -d '' pointer; do
    local name=${pointer#"$SNAPSHOTS/pointers/"}
    name=${name%.json}
    local hash
    hash=$(sed -E 's/.*"hash":"([0-9a-f]+)".*/\1/' "$pointer")
    local image="$REMOTE/$hash.${name##*.}"
    if [ ! -f "$image" ]; then
      echo "❌ No image for $name ($hash). Whoever changed its pointer must run \`melos sr_snapshots:push\`." >&2
      exit 1
    fi
    mkdir -p "$(dirname "$SNAPSHOTS/png/$name")"
    cp "$image" "$SNAPSHOTS/png/$name"
    count=$((count + 1))
  done < <(find "$SNAPSHOTS/pointers" -type f -name '*.json' -print0)
  echo "✅ Pulled $count image(s)"
}

push() {
  if [ -z "$(find "$SNAPSHOTS/png" -type f -not -path '*/.*' 2>/dev/null)" ]; then
    echo "❌ No images in $SNAPSHOTS/png. Run \`melos sr_snapshots:pull\` or generate them first." >&2
    exit 1
  fi
  # Every committed golden must have a local image, so a partial set of images
  # can't drop pointers. To remove a golden, delete its pointer too.
  local missing=0
  while IFS= read -r -d '' pointer; do
    local name=${pointer#"$SNAPSHOTS/pointers/"}
    name=${name%.json}
    if [ ! -f "$SNAPSHOTS/png/$name" ]; then
      echo "❌ No local image for $name." >&2
      missing=$((missing + 1))
    fi
  done < <(find "$SNAPSHOTS/pointers" -type f -name '*.json' -print0 2>/dev/null)
  if [ "$missing" -gt 0 ]; then
    echo "Run \`melos sr_snapshots:pull\` first. To remove a golden, delete its pointer too." >&2
    exit 1
  fi
  rm -rf "$SNAPSHOTS/pointers"
  while IFS= read -r -d '' image; do
    local name=${image#"$SNAPSHOTS/png/"}
    local hash
    hash=$(sha1 "$image")
    local stored="$REMOTE/$hash.${name##*.}"
    if [ ! -f "$stored" ]; then
      mkdir -p "$(dirname "$stored")"
      cp "$image" "$stored"
    fi
    mkdir -p "$(dirname "$SNAPSHOTS/pointers/$name")"
    printf '{"hash":"%s"}' "$hash" > "$SNAPSHOTS/pointers/$name.json"
  done < <(find "$SNAPSHOTS/png" -type f -not -path '*/.*' -print0)

  git -C "$REPO" add -A
  local count
  count=$(git -C "$REPO" diff --cached --name-only | wc -l | tr -d ' ')
  if [ "$count" -gt 0 ]; then
    git -C "$REPO" commit -q -S -m "Add $count Flutter file(s)"
    git -C "$REPO" push -q origin "$BRANCH"
  fi
  echo "✅ Pushed $count new image(s). Commit the pointers in $SNAPSHOTS/pointers."
}

case "${1:-}" in
  pull) update_clone; pull ;;
  push) update_clone; push ;;
  *) echo "Usage: $0 pull|push" >&2; exit 64 ;;
esac
