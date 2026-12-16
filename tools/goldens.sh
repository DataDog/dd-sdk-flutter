#!/bin/bash
# Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
# This product includes software developed at Datadog (https://www.datadoghq.com/).
# Copyright 2026-Present Datadog, Inc.

# Pulls or pushes the Session Replay golden images, stored in
# DataDog/dd-mobile-session-replay-snapshots like dd-sdk-ios' snapshots.
#
# Only a pointer per image is committed here: `goldens/pointers/<name>.png.json`,
# containing `{"hash":"<sha1>"}`. The image is at `flutter/<first hash char>/<sha1>.png`, like iOS,
# on the `snapshots` branch, and is copied to the git-ignored `goldens/png/<name>.png`.
#
# Usage: tools/goldens.sh pull|push
#   pull: replaces the local images with the ones the pointers reference.
#   push: uploads the new local images and rewrites the pointers. Commit them afterwards.
#
# Locally, both commands use an SSH clone of the snapshots repository.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
GOLDENS="$ROOT/packages/datadog_session_replay/example/golden_test/goldens"
REPO="${GOLDENS_CLONE:-$ROOT/../dd-mobile-session-replay-snapshots}"
BRANCH=snapshots
REMOTE="$REPO/flutter"
TARBALL=https://api.github.com/repos/DataDog/dd-mobile-session-replay-snapshots/tarball/$BRANCH

# On CI, GH_TOKEN holds a read-only token. Instead of cloning, this downloads
# the branch through the GitHub API into a temporary folder, because CI runners
# route git's github.com traffic through a mirror that doesn't serve this
# private repository to public ones. The iOS images are skipped.
download_snapshots() {
  REPO=$(mktemp -d)
  trap 'rm -rf "$REPO"' EXIT
  curl -fsSL --retry 3 -H "Authorization: Bearer $GH_TOKEN" "$TARBALL" |
    tar -xzf - -C "$REPO" --strip-components=1 --exclude='*/ios/*'
}

update_clone() {
  if [ ! -d "$REPO/.git" ]; then
    git clone -q --branch "$BRANCH" git@github.com:DataDog/dd-mobile-session-replay-snapshots.git "$REPO"
    return
  fi
  if [ -n "$(git -C "$REPO" status --porcelain)" ]; then
    echo "❌ $REPO has uncommitted changes. Commit or discard them first." >&2
    exit 1
  fi
  git -C "$REPO" fetch -q origin "+$BRANCH:refs/remotes/origin/$BRANCH"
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

# Copies the stored image <hash>.<extension> to <target>. Fails if it isn't
# stored or its content doesn't match the hash.
fetch_image() {
  local hash=$1 extension=$2 target=$3
  local path="$REPO/flutter/${hash:0:1}/$hash.$extension"
  [ -f "$path" ] && cp "$path" "$target" && [ "$(sha1 "$target")" = "$hash" ]
}

pull() {
  if [ ! -d "$GOLDENS/pointers" ]; then
    echo "❌ No pointers in $GOLDENS/pointers." >&2
    exit 1
  fi
  rm -rf "$GOLDENS/png"
  local count=0
  while IFS= read -r -d '' pointer; do
    local name=${pointer#"$GOLDENS/pointers/"}
    name=${name%.json}
    local hash
    hash=$(sed -E 's/.*"hash":"([0-9a-f]+)".*/\1/' "$pointer")
    mkdir -p "$(dirname "$GOLDENS/png/$name")"
    if ! fetch_image "$hash" "${name##*.}" "$GOLDENS/png/$name"; then
      echo "❌ No image for $name ($hash). Whoever changed its pointer must run \`melos goldens:push\`." >&2
      exit 1
    fi
    count=$((count + 1))
  done < <(find "$GOLDENS/pointers" -type f -name '*.json' -print0)
  echo "✅ Pulled $count image(s)"
}

push() {
  if [ -z "$(find "$GOLDENS/png" -type f -not -path '*/.*' 2>/dev/null)" ]; then
    echo "❌ No images in $GOLDENS/png. Run \`melos goldens:pull\` or generate them first." >&2
    exit 1
  fi
  # Every committed golden must have a local image, so a partial set of images
  # can't drop pointers. To remove a golden, delete its pointer too.
  local missing=0
  while IFS= read -r -d '' pointer; do
    local name=${pointer#"$GOLDENS/pointers/"}
    name=${name%.json}
    if [ ! -f "$GOLDENS/png/$name" ]; then
      echo "❌ No local image for $name." >&2
      missing=$((missing + 1))
    fi
  done < <(find "$GOLDENS/pointers" -type f -name '*.json' -print0 2>/dev/null)
  if [ "$missing" -gt 0 ]; then
    echo "Run \`melos goldens:pull\` first. To remove a golden, delete its pointer too." >&2
    exit 1
  fi
  rm -rf "$GOLDENS/pointers"
  while IFS= read -r -d '' image; do
    local name=${image#"$GOLDENS/png/"}
    local hash
    hash=$(sha1 "$image")
    local stored="$REMOTE/${hash:0:1}/$hash.${name##*.}"
    if [ ! -f "$stored" ]; then
      mkdir -p "$(dirname "$stored")"
      cp "$image" "$stored"
    fi
    mkdir -p "$(dirname "$GOLDENS/pointers/$name")"
    printf '{"hash":"%s"}' "$hash" > "$GOLDENS/pointers/$name.json"
  done < <(find "$GOLDENS/png" -type f -not -path '*/.*' -print0)

  git -C "$REPO" add -A
  local count
  count=$(git -C "$REPO" diff --cached --name-only | wc -l | tr -d ' ')
  if [ "$count" -gt 0 ]; then
    git -C "$REPO" commit -q -S -m "Add $count Flutter file(s)"
    git -C "$REPO" push -q origin "$BRANCH"
  fi
  echo "✅ Pushed $count new image(s). Commit the pointers in $GOLDENS/pointers."
}

case "${1:-}" in
  pull)
    if [ -n "${GH_TOKEN:-}" ]; then download_snapshots; else update_clone; fi
    pull
    ;;
  push) update_clone; push ;;
  *) echo "Usage: $0 pull|push" >&2; exit 64 ;;
esac
