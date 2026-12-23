#!/bin/bash
# Local CI: test → release build → bundle → distributable zip.
# Exits non-zero on any failure. Usage: ./ci.sh [version]
# (Version defaults to the latest git tag, e.g. v1.0.0 → 1.0.0.)
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${1:-}"
if [ -z "$VERSION" ]; then
    VERSION="$(git describe --tags --abbrev=0 2>/dev/null || echo v0.0.0)"
    VERSION="${VERSION#v}"
fi

echo "── SpamReply local CI (v$VERSION) ─────────────────────────"

echo "▶ Tests"
swift run SpamReplyTests

echo "▶ Release build"
swift build -c release

echo "▶ Layout check"
# Shows every pane in an off-screen window with long sample data and fails on
# any overlap, clipping, or content spilling out of its card.
.build/release/SpamReply --layout-test --render-dir=build/layout-check

echo "▶ Bundle app"
./make-app.sh release

echo "▶ Package distributable"
mkdir -p build/dist
ARTIFACT="build/dist/SpamReply-${VERSION}-macos.zip"
rm -f "$ARTIFACT"
# ditto preserves the code signature and Finder metadata in the zip.
ditto -c -k --keepParent build/SpamReply.app "$ARTIFACT"

echo
echo "── CI green ────────────────────────────────────────────────"
echo "Artifact: $ARTIFACT"
ls -lh "$ARTIFACT"
