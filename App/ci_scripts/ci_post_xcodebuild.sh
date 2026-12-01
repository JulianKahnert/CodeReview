#!/bin/zsh
set -e

# Xcode Cloud post-build hook. When the build is App-Store-signed, write the last
# few commit subjects into TestFlight's "What to Test" so a tester sees what moved.
if [ -z "$CI_APP_STORE_SIGNED_APP_PATH" ]; then
  echo "Not an App Store signed build — skipping TestFlight notes."
  exit 0
fi

if [ -n "$CI_PRIMARY_REPOSITORY_PATH" ]; then
  REPO_ROOT="$CI_PRIMARY_REPOSITORY_PATH"
else
  REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fi

TESTFLIGHT_DIR="$REPO_ROOT/TestFlight"
mkdir -p "$TESTFLIGHT_DIR"

# Xcode Cloud clones shallow, so without this the log has one commit to offer and
# the notes come out nearly empty rather than failing visibly.
if [ "$(git -C "$REPO_ROOT" rev-parse --is-shallow-repository)" = "true" ]; then
  # Tester notes are not worth failing an already-signed build over: an unreachable
  # remote leaves the history that is already here.
  git -C "$REPO_ROOT" fetch --deepen 10 || echo "Could not deepen the clone — notes will be shorter."
fi

git -C "$REPO_ROOT" log -10 --pretty=format:"- %s" > "$TESTFLIGHT_DIR/WhatToTest.en-US.txt"
echo "Wrote $TESTFLIGHT_DIR/WhatToTest.en-US.txt"
