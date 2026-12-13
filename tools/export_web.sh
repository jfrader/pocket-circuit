#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
output_dir=build/web

if [[ -L build || -L "$output_dir" ]]; then
    printf 'Refusing to export through a symlink: %s\n' "$output_dir" >&2
    exit 1
fi

rm -rf -- "$output_dir"
mkdir -p -- "$output_dir"
godot --headless --export-release "Web" "$output_dir/index.html"

for asset in index.html index.js index.wasm index.pck index.icon.png index.apple-touch-icon.png; do
    if [[ ! -s "$output_dir/$asset" ]]; then
        printf 'Missing web export asset: %s/%s\n' "$output_dir" "$asset" >&2
        exit 1
    fi
done

printf '\nWeb export sizes (bytes):\n'
wc -c -- "$output_dir"/*
