#!/bin/zsh
set -euo pipefail

script_folder="${0:A:h}"
project_folder="${script_folder:h}"
build_folder="$project_folder/.build"
module_cache="$build_folder/clang-module-cache"
swiftpm_cache="$build_folder/swiftpm-cache"
app_bundle="$project_folder/dist/Yonder.app"
legacy_app_bundle="$project_folder/dist/影迁.app"
legacy_chinese_app_bundle="$project_folder/dist/手机媒体拷贝.app"

mkdir -p "$module_cache" "$swiftpm_cache"
export CLANG_MODULE_CACHE_PATH="$module_cache"

"$script_folder/build-icon.sh"

swift build \
  --disable-sandbox \
  --package-path "$project_folder" \
  --configuration release \
  --scratch-path "$build_folder" \
  --cache-path "$swiftpm_cache"

binary_folder="$(
  swift build \
    --disable-sandbox \
    --package-path "$project_folder" \
    --configuration release \
    --scratch-path "$build_folder" \
    --cache-path "$swiftpm_cache" \
    --show-bin-path
)"

rm -rf "$app_bundle"
rm -rf "$legacy_app_bundle"
rm -rf "$legacy_chinese_app_bundle"
mkdir -p "$app_bundle/Contents/MacOS" "$app_bundle/Contents/Resources"
cp "$binary_folder/PhoneMediaCopier" "$app_bundle/Contents/MacOS/PhoneMediaCopier"
cp "$project_folder/Resources/Info.plist" "$app_bundle/Contents/Info.plist"
cp "$project_folder/Resources/AppIcon.icns" "$app_bundle/Contents/Resources/AppIcon.icns"
cp "$project_folder/Resources/AppIcon.svg" "$app_bundle/Contents/Resources/AppIcon.svg"

/usr/bin/codesign --force --sign - "$app_bundle" >/dev/null

echo "已生成：$app_bundle"
