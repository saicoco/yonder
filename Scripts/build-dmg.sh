#!/bin/zsh
set -euo pipefail

script_folder="${0:A:h}"
project_folder="${script_folder:h}"
build_folder="$project_folder/.build"
app_bundle="$project_folder/dist/Yonder.app"
dmg_path="$project_folder/dist/Yonder-1.0.0-arm64.dmg"
checksum_path="$dmg_path.sha256"

"$script_folder/build-app.sh"

work_folder="$(mktemp -d "$build_folder/YonderDMG.XXXXXX")"
trap 'rm -rf "$work_folder"' EXIT
staging_folder="$work_folder/source"
hybrid_path="$work_folder/Yonder-hybrid.iso"
mkdir -p "$staging_folder"

ditto "$app_bundle" "$staging_folder/Yonder.app"
ln -s /Applications "$staging_folder/Applications"
cp "$project_folder/Resources/AppIcon.icns" "$staging_folder/.VolumeIcon.icns"

if [[ -x /usr/bin/SetFile ]]; then
  /usr/bin/SetFile -a C "$staging_folder"
fi

rm -f "$dmg_path" "$checksum_path"
/usr/bin/hdiutil makehybrid \
  -o "$hybrid_path" \
  -hfs \
  -joliet \
  -iso \
  -ov \
  -default-volume-name "Yonder" \
  "$staging_folder"

/usr/bin/hdiutil convert \
  -format UDZO \
  -o "$dmg_path" \
  "$hybrid_path"

/usr/bin/hdiutil verify "$dmg_path"
(
  cd "${dmg_path:h}"
  LC_ALL=C /usr/bin/shasum -a 256 "${dmg_path:t}" > "${checksum_path:t}"
)

echo "已生成：$dmg_path"
echo "校验文件：$checksum_path"
