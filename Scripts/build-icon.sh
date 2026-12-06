#!/bin/zsh
set -euo pipefail

script_folder="${0:A:h}"
project_folder="${script_folder:h}"
build_folder="$project_folder/.build"
module_cache="$build_folder/clang-module-cache"
source_svg="$project_folder/Resources/AppIcon.svg"
output_icns="$project_folder/Resources/AppIcon.icns"

mkdir -p "$module_cache"
export CLANG_MODULE_CACHE_PATH="$module_cache"

work_folder="$(mktemp -d "$build_folder/AppIcon.XXXXXX")"
trap 'rm -rf "$work_folder"' EXIT

base_png="$work_folder/AppIcon-1024.png"

swift "$script_folder/render-icon.swift" "$source_svg" "$base_png"

for size in 16 32 64 128 256 512 1024; do
  /usr/bin/sips -z "$size" "$size" "$base_png" \
    --out "$work_folder/icon-$size.png" >/dev/null
done

swift "$script_folder/make-icns.swift" \
  "$output_icns" \
  "$work_folder/icon-16.png" \
  "$work_folder/icon-32.png" \
  "$work_folder/icon-64.png" \
  "$work_folder/icon-128.png" \
  "$work_folder/icon-256.png" \
  "$work_folder/icon-512.png" \
  "$work_folder/icon-1024.png"

echo "已生成：$output_icns"
