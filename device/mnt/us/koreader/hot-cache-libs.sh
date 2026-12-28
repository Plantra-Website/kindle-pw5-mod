#!/bin/sh
# Build the /var/local ext3 cache of KOReader's libs/ and common/ for the
# current git-rev. The early boot hook binds these read-only dirs from the
# cache when present (shared-library loads are faster from ext3 than through
# the /mnt/us FUSE+vfat stack). Run manually after editing files under libs/
# or common/ without changing git-rev (remove the existing cache dir first).
set -e
SRC=/mnt/us/koreader
[ -d /mnt/base-us/koreader ] && SRC=/mnt/base-us/koreader
REV=$(cat "$SRC/git-rev" 2>/dev/null)
[ -n "$REV" ] || { echo "hot-cache: missing git-rev" >&2; exit 1; }
BASE=/var/local
DST="$BASE/koreader-hot-$REV"
TMP="$DST.tmp.$$"
if [ -d "$DST/libs" ] && [ -d "$DST/common" ]; then
    exit 0
fi
rm -rf "$TMP"
mkdir -p "$TMP" || exit 1
cp -a "$SRC/libs" "$TMP/libs" || { rm -rf "$TMP"; exit 1; }
cp -a "$SRC/common" "$TMP/common" || { rm -rf "$TMP"; exit 1; }
rm -rf "$DST"
mv "$TMP" "$DST"
exit 0
