#!/usr/bin/env bash
# Reproduce a CrossDesk release build with the local ICE candidate filter applied.
#
# The filter lives in patches/0001-ice-exclude-cidrs.patch because deps/submodules/
# minirtc is pinned to an upstream commit. `git submodule update` always resets the
# submodule to that pin, so every update reapplies the patch instead of carrying a
# fork branch that has to be rebased.
#
# usage: scripts/update-and-build.sh <tag> [app-version]
#   scripts/update-and-build.sh v1.7.8-1-20261201 1.7.8
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PATCH_FILE="$ROOT/patches/0001-ice-exclude-cidrs.patch"
SUBMODULE="deps/submodules/minirtc"

if [ "$#" -lt 1 ]; then
  echo "usage: $0 <tag> [app-version]" >&2
  echo >&2
  echo "recent tags:" >&2
  git -C "$ROOT" tag --sort=-creatordate | head -5 | sed 's/^/  /' >&2
  exit 1
fi

TAG="$1"
VERSION="${2:-${TAG#v}}"

command -v xmake >/dev/null 2>&1 || {
  echo "xmake not found; install Xmake 3.1.1 or newer first" >&2
  exit 1
}
[ -f "$PATCH_FILE" ] || {
  echo "missing patch: $PATCH_FILE" >&2
  exit 1
}

cd "$ROOT"

# The patched submodule always shows up as modified, and patches/ plus this
# script are untracked; neither should block an update.
DIRTY="$(git status --porcelain --untracked-files=no | grep -v " deps/submodules/minirtc\$" || true)"
if [ -n "$DIRTY" ]; then
  echo "tracked files are modified; commit or stash them before updating:" >&2
  echo "$DIRTY" >&2
  exit 1
fi

echo "==> fetching tags"
git fetch --tags --prune

echo "==> checking out $TAG"
git checkout "$TAG"

echo "==> syncing $SUBMODULE to the pinned commit"
git submodule update --init --force "$SUBMODULE"

echo "==> applying the ICE candidate filter patch"
if git -C "$SUBMODULE" apply --check --3way "$PATCH_FILE"; then
  git -C "$SUBMODULE" apply --3way "$PATCH_FILE"
else
  cat >&2 <<EOF
the patch no longer applies to this release.

resolve it by hand:
  git -C $SUBMODULE log --oneline -5
  git -C $SUBMODULE apply --3way $PATCH_FILE
then rebuild with:
  xmake f -c -m release --target_minver=14.0 --CROSSDESK_VERSION=$VERSION --USE_CUDA=false -y
  xmake b -vy crossdesk

the only touched area is PreferUnscopedLocalAddresses() in
$SUBMODULE/src/ice/ice_agent.cpp
EOF
  exit 1
fi

echo "==> configuring $VERSION"
xmake f -c -m release --target_minver=14.0 --CROSSDESK_VERSION="$VERSION" --USE_CUDA=false -y

echo "==> building"
xmake b -vy crossdesk

cat <<EOF

build finished.
package it with:
  ./apps/desktop/scripts/macos/pkg_arm64.sh $VERSION   # Apple Silicon
  ./apps/desktop/scripts/macos/pkg_x64.sh $VERSION     # Intel

the build is ad-hoc signed, so replacing a Developer ID install usually
requires granting screen recording and accessibility permissions again.
EOF
