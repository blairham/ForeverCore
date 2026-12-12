#!/bin/bash
# Extracts the game data (dbc, gt, cameras, maps, vmaps and optionally mmaps) from the WoW client
# mounted at /wow into /opt/trinitycore/data.
#   EXTRACT_MMAPS=1 (default) also generates mmaps, the navigation mesh: world bots are only placed where it exists, and
#                   MMAP_PATHFINDING=1 uses it. 0 skips it.
#   MMAPS_ONLY=1    only (re)generates the mmaps from the maps and vmaps already in /opt/trinitycore/data (no client
#                   needed): for an install extracted before the bots.
set -euo pipefail

WOW=/wow
OUT=/opt/trinitycore/data
BIN=/opt/trinitycore/bin
# Since client 1.60.1.70790 the Forever client is its own CASC product, wowf (_forever_). An install from before
# that (_classic_beta_) needs CASC_PRODUCT=wow_classic_beta.
PRODUCT="${CASC_PRODUCT:-wowf}"

generate_mmaps() {
    if [ ! -d "$OUT/dbc" ] || [ ! -d "$OUT/maps" ] || [ ! -f "$OUT/vmaps/GameObjectModels.dtree" ]; then
        echo "[extract] ERROR: mmaps need the dbc, maps and vmaps in $OUT; run the full extraction first."
        exit 1
    fi
    echo "[extract] === mmaps_generator (navigation mesh for bots and pathfinding; takes a while)"
    mkdir -p "$OUT/mmaps"
    # --silent: never wait for a key press on error or at the end (there is no terminal here)
    "$BIN/mmaps_generator" --input "$OUT" --output "$OUT" --threads "$(nproc)" --silent
    ls "$OUT/mmaps/"*.mmap >/dev/null 2>&1 || { echo "[extract] ERROR: mmaps_generator produced no .mmap files"; exit 1; }
}

if [ "${MMAPS_ONLY:-0}" = 1 ]; then
    cd "$OUT"
    generate_mmaps
    echo "[extract] done: $(ls "$OUT/mmaps" | wc -l) mmaps files, $(du -sh "$OUT/mmaps" | cut -f1)"
    exit 0
fi

if [ ! -f "$WOW/.build.info" ] || [ ! -d "$WOW/Data" ]; then
    echo "[extract] ERROR: $WOW must be the 'World of Warcraft' folder (with .build.info and Data). Check WOW_DIR in .env."
    exit 1
fi

cd "$OUT"
echo "[extract] === 1/3 mapextractor (dbc, gt, cameras, maps) - product $PRODUCT"
"$BIN/mapextractor" -i "$WOW" -o "$OUT" -p "$PRODUCT"
# mapextractor exits 0 even when it cannot open the CASC storage
if [ ! -d "$OUT/dbc" ] || [ ! -d "$OUT/maps" ]; then
    echo "[extract] ERROR: mapextractor produced no dbc/maps, see the messages above."
    exit 1
fi

echo "[extract] === 2/3 vmap4extractor"
rm -rf "$OUT/.work" && mkdir -p "$OUT/.work" && cd "$OUT/.work"
"$BIN/vmap4extractor" -d "$WOW" -p "$PRODUCT"

echo "[extract] === 3/3 vmap4assembler"
rm -rf "$OUT/vmaps" && mkdir -p "$OUT/vmaps"
"$BIN/vmap4assembler" Buildings "$OUT/vmaps"
[ -f "$OUT/vmaps/GameObjectModels.dtree" ] || { echo "[extract] ERROR: vmaps incomplete (no GameObjectModels.dtree)"; exit 1; }
cd "$OUT" && rm -rf "$OUT/.work"

if [ "${EXTRACT_MMAPS:-1}" = 1 ]; then
    generate_mmaps
fi

echo "[extract] done:"
du -sh "$OUT"/* 2>/dev/null
