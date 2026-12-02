#!/usr/bin/env bash
# Refreshes Sources/CImageProcessingSDK from the upstream ImageProcessingSDK repository.
# The sources are copied as they are.
#
# WARNING: the copy in this repository carries local changes (sleeping workers,
# ipsdk_process_*_ex with progress and cancel; see README "Changes to the SDK").
# Running this script overwrites them, and the package then no longer builds
# until they are applied again.
#
#   Scripts/sync-sdk.sh                  latest main from GitHub
#   Scripts/sync-sdk.sh <commit|tag>     a specific revision
#   SDK_DIR=~/src/ImageProcessingSDK Scripts/sync-sdk.sh    a local checkout
set -euo pipefail
cd "$(dirname "$0")/.."

DEST="Sources/CImageProcessingSDK"
REF="${1:-main}"

if [[ -n "${SDK_DIR:-}" ]]; then
    SRC="$SDK_DIR"
else
    TMP="$(mktemp -d)"
    trap 'rm -rf "$TMP"' EXIT
    git clone --quiet https://github.com/sonne120/ImageProcessingSDK.git "$TMP/sdk"
    git -C "$TMP/sdk" checkout --quiet "$REF"
    SRC="$TMP/sdk"
fi

LIB="$SRC/ImageProcessingSDK"
[[ -f "$LIB/include/ImageProcessingSDK.h" ]] || { echo "error: $LIB does not look like the SDK"; exit 1; }

mkdir -p "$DEST/include" "$DEST/internal" "$DEST/src"
for header in "$LIB"/include/*.h; do
    case "$(basename "$header")" in
        ImageProcessingSDK.h) cp -f "$header" "$DEST/include/" ;;   # the C API, visible to Swift
        CompositTask.h)       ;;                                     # stale duplicate, not built upstream either
        *)                    cp -f "$header" "$DEST/internal/" ;;   # C++ headers, private to the target
    esac
done
cp -f "$LIB"/src/*.cpp "$DEST/src/"

echo "Synced $DEST from $(git -C "$SRC" rev-parse --short HEAD 2>/dev/null || echo "$SRC")"
