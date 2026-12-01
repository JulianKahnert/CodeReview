#!/bin/zsh
set -e

# Xcode Cloud discovers ci_scripts as a sibling of the .xcodeproj, so this file
# lives in App/ci_scripts. Locate the repo root without assuming a working
# directory or shell: Xcode Cloud sets CI_PRIMARY_REPOSITORY_PATH; otherwise
# derive it from this script's location (App/ci_scripts → ../.. = repo root).
# POSIX-only so it behaves identically under zsh (Xcode Cloud) and bash (pr.yml).
if [ -n "$CI_PRIMARY_REPOSITORY_PATH" ]; then
  REPO_ROOT="$CI_PRIMARY_REPOSITORY_PATH"
else
  REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fi

# The snapshot references are stored in Git LFS. Xcode Cloud's clone does not
# fetch LFS objects, so without this a test run would read pointer text files as
# image data. Best-effort on purpose: `|| true` under `set -e`, because a missing
# git-lfs must not fail an app build that never reads a reference image. pr.yml
# already checks out with `lfs: true`, where this is a no-op.
if command -v git-lfs >/dev/null 2>&1 && [ -f "$REPO_ROOT/.gitattributes" ]; then
  (cd "$REPO_ROOT" && git lfs pull) || true
fi

# libgit2 is a submodule, and SwiftPM does not initialise submodules for anyone. Without
# this the build stops at "Source files for target CGit2 should be located under
# CodeReviewKit/Vendor/libgit2", which says nothing about the cause. Not best-effort: an
# uninitialised submodule cannot produce a working build, so failing here is the point.
(cd "$REPO_ROOT" && git submodule update --init --recursive)

# https://stackoverflow.com/a/78572430 — approve the SwiftPM macro fingerprints
# so Xcode Cloud does not stop on "Macro … must be enabled before it can be used".
mkdir -p ~/Library/org.swift.swiftpm/security/

# The app build resolves against the app project's workspace Package.resolved
# (committed, and kept in sync with the package's own via the Renovate workflow),
# so its revisions are exactly the fingerprints macro validation checks against.
PACKAGE_RESOLVED="$REPO_ROOT/App/CodeReview.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
if [ ! -f "$PACKAGE_RESOLVED" ]; then
  # Before the app project has ever been resolved, fall back to the package's own.
  PACKAGE_RESOLVED="$REPO_ROOT/CodeReviewKit/Package.resolved"
fi

# One "packageIdentity targetName" pair per macro-providing target this project
# uses. The symptom of a missing line is a build error naming the macro.
PACKAGES="
swift-dependencies DependenciesMacrosPlugin
swift-composable-architecture ComposableArchitectureMacros
swift-case-paths CasePathsMacros
swift-perception PerceptionMacros
swift-navigation SwiftNavigationMacros
"

# Built into a temporary file first. Piping the loop into `jq` would run it in a
# subshell, where `exit 1` on a missing fingerprint kills only the subshell: the
# script would still exit 0 and overwrite a good macros.json with a truncated one,
# and the build would fail much later with an opaque "Macro … must be enabled".
ENTRIES="$(mktemp)"
trap 'rm -f "$ENTRIES"' EXIT

while read -r pkg target; do
  [ -z "$pkg" ] && continue

  fingerprint=$(jq -r --arg pkg "$pkg" \
    '.pins[] | select(.identity == $pkg) | .state.revision' \
    "$PACKAGE_RESOLVED")

  if [ -z "$fingerprint" ] || [ "$fingerprint" = "null" ]; then
    echo "Error: Could not find fingerprint for package '$pkg' in $PACKAGE_RESOLVED" >&2
    exit 1
  fi

  jq -n \
    --arg fp "$fingerprint" \
    --arg pkg "$pkg" \
    --arg target "$target" \
    '{fingerprint: $fp, packageIdentity: $pkg, targetName: $target}' >> "$ENTRIES"
done <<EOF
$PACKAGES
EOF

jq -s '.' "$ENTRIES" > ~/Library/org.swift.swiftpm/security/macros.json
