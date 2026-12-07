#!/bin/bash
# Phát hành bản mới lên GitHub + cài thẳng vào máy này.
#   ./release.sh 1.2 "Ghi chú thay đổi"
# App của mọi người (bản 1.1 trở lên) sẽ tự thấy bản mới và hỏi cập nhật.
set -euo pipefail
cd "$(dirname "$0")"
REPO=tiannguyen14/sidebox
V="${1:?Cần số phiên bản, vd: ./release.sh 1.2 \"ghi chú\"}"
NOTES="${2:-}"
export PATH="$HOME/.local/bin:$PATH"
command -v gh >/dev/null || { echo "Chưa có lệnh gh (GitHub CLI)."; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "Chưa đăng nhập GitHub: chạy  gh auth login"; exit 1; }

if git rev-parse -q --verify "refs/tags/v$V" >/dev/null; then echo "Đã có bản v$V rồi, chọn số khác"; exit 1; fi
BUILD=$(( $(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" Info.plist) + 1 ))
/usr/libexec/PlistBuddy -c "Set CFBundleShortVersionString $V" -c "Set CFBundleVersion $BUILD" Info.plist

./build.sh dmg
ZIP="build/Sidebox-$V.zip"
rm -f "$ZIP"
ditto -c -k --keepParent build/Sidebox.app "$ZIP"

git add -A
git commit -m "Sidebox $V" -m "$NOTES" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>" || true
git tag "v$V"
git push origin HEAD --tags
gh release create "v$V" "$ZIP" "build/Sidebox-$V.dmg" --repo "$REPO" --title "Sidebox $V" --notes "${NOTES:-Sidebox $V}"
echo "✓ Đã phát hành v$V: https://github.com/$REPO/releases/tag/v$V"

# Máy này: cài thẳng luôn
pkill -x Sidebox 2>/dev/null || true
for i in 1 2 3 4 5 6 7 8 9 10; do pgrep -x Sidebox >/dev/null || break; sleep 0.5; done
rm -rf /Applications/Sidebox.app
cp -R build/Sidebox.app /Applications/
open /Applications/Sidebox.app
echo "✓ Đã cài v$V vào /Applications"
