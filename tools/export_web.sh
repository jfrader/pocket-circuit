#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
export_preset=Web
output_dir=build/web
required_assets=(index.html index.js index.wasm index.pck index.icon.png index.apple-touch-icon.png)
case "${1:-}" in
    --threads)
        export_preset='Web (threads)'
        output_dir=build/web-threads
        required_assets+=(index.audio.worklet.js index.audio.position.worklet.js)
        shift
        ;;
esac
if (( $# != 0 )); then
    printf 'Usage: %s [--threads]\n' "$0" >&2
    exit 2
fi

if [[ -L build || -L "$output_dir" ]]; then
    printf 'Refusing to export through a symlink: %s\n' "$output_dir" >&2
    exit 1
fi

rm -rf -- "$output_dir"
mkdir -p -- "$output_dir"
godot --headless --export-release "$export_preset" "$output_dir/index.html"

for asset in "${required_assets[@]}"; do
    if [[ ! -s "$output_dir/$asset" ]]; then
        printf 'Missing web export asset: %s/%s\n' "$output_dir" "$asset" >&2
        exit 1
    fi
done

printf '\nWeb export sizes (bytes):\n'
wc -c -- "$output_dir"/*
