#!/bin/zsh
set -euo pipefail

script_folder="${0:A:h}"
project_folder="${script_folder:h}"
repository_name="yonder"
release_tag="v1.0.0"
release_notes="$project_folder/RELEASE_NOTES.md"
dmg_path="$project_folder/dist/Yonder-1.0.0-arm64.dmg"
checksum_path="$dmg_path.sha256"

if ! command -v gh >/dev/null 2>&1; then
  echo "未找到 GitHub CLI。请先安装 gh，并运行：gh auth login" >&2
  exit 1
fi

if ! gh auth status >/dev/null 2>&1; then
  echo "GitHub CLI 尚未登录。请先运行：gh auth login" >&2
  exit 1
fi

if [[ ! -f "$dmg_path" || ! -f "$checksum_path" ]]; then
  "$script_folder/build-dmg.sh"
fi

cd "$project_folder"

owner="$(gh api user --jq .login)"
repository="$owner/$repository_name"

if gh repo view "$repository" >/dev/null 2>&1; then
  if git remote get-url origin >/dev/null 2>&1; then
    git remote set-url origin "https://github.com/$repository.git"
  else
    git remote add origin "https://github.com/$repository.git"
  fi
else
  gh repo create "$repository" \
    --public \
    --source . \
    --remote origin \
    --push \
    --description "Native macOS app for browsing, filtering, and transferring iPhone photos and videos."
fi

git push -u origin main

if ! git rev-parse "$release_tag" >/dev/null 2>&1; then
  git tag -a "$release_tag" -m "Yonder 1.0.0"
fi
git push origin "$release_tag"

if gh release view "$release_tag" --repo "$repository" >/dev/null 2>&1; then
  gh release upload "$release_tag" \
    "$dmg_path" \
    "$checksum_path" \
    --repo "$repository" \
    --clobber
else
  gh release create "$release_tag" \
    "$dmg_path" \
    "$checksum_path" \
    --repo "$repository" \
    --title "Yonder 1.0.0" \
    --notes-file "$release_notes" \
    --verify-tag
fi

echo "GitHub 仓库：https://github.com/$repository"
echo "Release：https://github.com/$repository/releases/tag/$release_tag"
