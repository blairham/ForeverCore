#!/bin/sh
# Extracts the game data (dbc, gt, cameras, maps, vmaps and mmaps) from the game client mounted at /wow into
# /opt/trinitycore/data, with this image's own extractors, which match its server. Run it on a machine that has the
# client installed, e.g.
#   docker run --rm -v "<client folder>:/wow:ro" -v "$PWD/data:/opt/trinitycore/data" <image> extract
# then upload data/ to the data bucket under the flavor's prefix (ForeverDeploy flavors/<flavor>/README.md).
#   CASC_PRODUCT    the client's product in .build.info (a CASC client: master and the Classic branches), when the
#                   extractor's own default is not the one installed
#   EXTRACT_MMAPS=0 skips the navigation mesh (mmaps), which MMAP_PATHFINDING=1 needs; it takes the longest
set -eu

WOW=/wow
OUT=/opt/trinitycore/data
BIN=/opt/trinitycore/bin

say() { echo "[extract] $*"; }
die() {
    echo "[extract] ERROR: $*" >&2
    exit 1
}

[ -d "$WOW" ] || die "mount the client's folder at $WOW"
mkdir -p "$OUT"
cd "$OUT"

# A CASC client (.build.info) takes the product; a 3.3.5 client (Data/*.MPQ) has none, and its tools no -p
product=""
if [ -f "$WOW/.build.info" ] && [ -n "${CASC_PRODUCT:-}" ]; then
    product="$CASC_PRODUCT"
fi

say "=== 1/4 mapextractor (dbc, gt, cameras, maps)"
if [ -n "$product" ]; then
    "$BIN/mapextractor" -i "$WOW" -o "$OUT" -p "$product"
else
    "$BIN/mapextractor" -i "$WOW" -o "$OUT"
fi
# mapextractor exits 0 even when it could not open the client
[ -d "$OUT/dbc" ] && [ -d "$OUT/maps" ] || die "mapextractor produced no dbc/maps: see the messages above"

say "=== 2/4 vmap4extractor"
rm -rf "$OUT/.work" && mkdir -p "$OUT/.work" && cd "$OUT/.work"
if [ -n "$product" ]; then
    "$BIN/vmap4extractor" -d "$WOW" -p "$product"
else
    "$BIN/vmap4extractor" -d "$WOW"
fi

say "=== 3/4 vmap4assembler"
rm -rf "$OUT/vmaps" && mkdir -p "$OUT/vmaps"
"$BIN/vmap4assembler" Buildings "$OUT/vmaps"
cd "$OUT" && rm -rf "$OUT/.work"
[ -n "$(ls "$OUT/vmaps" 2>/dev/null)" ] || die "vmap4assembler wrote no vmaps"

if [ "${EXTRACT_MMAPS:-1}" = 1 ]; then
    say "=== 4/4 mmaps_generator (the navigation mesh; takes a while)"
    mkdir -p "$OUT/mmaps"
    # master and the Classic branches take --input/--output; 3.3.5's works in the current folder
    if "$BIN/mmaps_generator" --help 2>&1 | grep -q -- '--input'; then
        "$BIN/mmaps_generator" --input "$OUT" --output "$OUT" --threads "$(nproc)" --silent
    else
        "$BIN/mmaps_generator" --threads "$(nproc)" --silent
    fi
    [ -n "$(ls "$OUT/mmaps/" 2>/dev/null)" ] || die "mmaps_generator produced nothing"
fi

say "done:"
du -sh "$OUT"/* 2>/dev/null || true
