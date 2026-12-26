#!/bin/bash
# 打包發版：測試 → 建置 → 拆成兩種晶片 → 簽章 → 公證 → 製作 DMG → 公證 DMG。
# 只在本機產生檔案，不會推送或建立 release；最後會印出發布指令。
#
#   scripts/release.sh
#
# 版本取自 MindBridgeApp/project.yml 的 MARKETING_VERSION，成品在 dist/<版本>/。
#
# 事前準備（只需一次）：
#   brew install xcodegen
#   鑰匙圈裡要有 Developer ID Application 憑證
#   xcrun notarytool store-credentials mindbridge --team-id <Team ID>
#
# 可用環境變數覆寫：SIGN_IDENTITY（簽章憑證）、NOTARY_PROFILE（公證憑證名稱）
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
NOTARY_PROFILE=${NOTARY_PROFILE:-mindbridge}
VOLUME=/Volumes/MindBridge

die() { echo "錯誤：$*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }

VERSION=$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)".*/\1/p' "$ROOT/MindBridgeApp/project.yml")
[ -n "$VERSION" ] || die "project.yml 裡找不到 MARKETING_VERSION"
DIST="$ROOT/dist/$VERSION"

step "檢查環境（版本 $VERSION）"
command -v xcodegen >/dev/null || die "需要 xcodegen：brew install xcodegen"
[ -z "$(git -C "$ROOT" status --porcelain)" ] || die "有未提交的修改，請先 commit"
[ ! -e "$DIST" ] || die "$DIST 已存在，請先更新版本號，或自行刪除後重跑"
[ ! -e "$VOLUME" ] || die "$VOLUME 已掛載，請先退出"
SIGN_IDENTITY=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning |
    sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)}
[ -n "$SIGN_IDENTITY" ] || die "鑰匙圈裡沒有 Developer ID Application 憑證"
xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null ||
    die "公證憑證 $NOTARY_PROFILE 無法使用，請看檔頭的事前準備"

WORK=$(mktemp -d)
cleanup() {
    [ ! -e "$WORK/mounted" ] || hdiutil detach -quiet "$VOLUME" || true
    rm -rf "$WORK"
}
trap cleanup EXIT

# 送審並等結果；沒通過就印出 Apple 的說明。
notarize() {
    local result id
    result=$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1) || true
    if grep -q 'status: Accepted' <<<"$result"; then echo "公證通過：$(basename "$1")"; return; fi
    echo "$result" >&2
    id=$(sed -n 's/^ *id: //p' <<<"$result" | head -1)
    [ -z "$id" ] || xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
    return 1
}

notarize_both() {
    local first second failed=0
    notarize "$1" & first=$!
    notarize "$2" & second=$!
    wait $first || failed=1
    wait $second || failed=1
    [ $failed = 0 ] || die "公證沒有通過"
}

# DMG 視窗的圖示位置。會短暫開啟 Finder 視窗，第一次執行要允許控制 Finder。
arrange_window() {
    osascript >/dev/null <<'A'
with timeout of 60 seconds
    tell application "Finder" to tell disk "MindBridge"
        open
        set w to container window
        set current view of w to icon view
        set toolbar visible of w to false
        set statusbar visible of w to false
        set bounds of w to {300, 200, 840, 540}
        set o to icon view options of w
        set arrangement of o to not arranged
        set icon size of o to 112
        set position of item "MindBridge.app" of w to {150, 150}
        set position of item "Applications" of w to {390, 150}
        update without registering applications
        delay 2
        close
    end tell
end timeout
A
}

# make_dmg <arch> <輸出檔>
make_dmg() {
    local stage="$WORK/$1/stage"
    mkdir -p "$stage"
    ditto "$WORK/$1/MindBridge.app" "$stage/MindBridge.app"
    ln -s /Applications "$stage/Applications"
    hdiutil create -quiet -volname MindBridge -srcfolder "$stage" -fs HFS+ -format UDRW "$WORK/$1/rw.dmg"
    hdiutil attach -quiet -noautoopen "$WORK/$1/rw.dmg"
    touch "$WORK/mounted"
    arrange_window
    sync
    hdiutil detach -quiet "$VOLUME" || { sleep 3; hdiutil detach -quiet "$VOLUME"; }
    rm "$WORK/mounted"
    hdiutil convert -quiet "$WORK/$1/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$2"
    codesign --timestamp -s "$SIGN_IDENTITY" "$2"
}

step "執行核心測試"
swift test --package-path "$ROOT/MindBridgeCore" >"$WORK/test.log" 2>&1 ||
    { tail -40 "$WORK/test.log" >&2; die "測試沒有通過"; }
grep 'Executed' "$WORK/test.log" | tail -1 || true

step "建置正式版"
(cd "$ROOT/MindBridgeApp" && xcodegen generate --quiet)
xcodebuild -project "$ROOT/MindBridgeApp/MindBridge.xcodeproj" -scheme MindBridge \
    -configuration Release -derivedDataPath "$WORK/build" -destination 'generic/platform=macOS' \
    ONLY_ACTIVE_ARCH=NO ARCHS="arm64 x86_64" CODE_SIGNING_ALLOWED=NO build >"$WORK/build.log" 2>&1 ||
    { grep -E 'error:' "$WORK/build.log" >&2 || tail -40 "$WORK/build.log" >&2; die "建置失敗"; }
APP="$WORK/build/Build/Products/Release/MindBridge.app"

step "拆成兩種晶片並簽章"
for arch in arm64 x86_64; do
    mkdir -p "$WORK/$arch"
    ditto "$APP" "$WORK/$arch/MindBridge.app"
    lipo "$APP/Contents/MacOS/MindBridge" -thin $arch -output "$WORK/$arch/MindBridge.app/Contents/MacOS/MindBridge"
    codesign --force --options runtime --timestamp -s "$SIGN_IDENTITY" "$WORK/$arch/MindBridge.app"
    codesign --verify --deep --strict "$WORK/$arch/MindBridge.app"
    ditto -c -k --sequesterRsrc --keepParent "$WORK/$arch/MindBridge.app" "$WORK/$arch/MindBridge-$arch.zip"
done

step "公證 app（通常要幾分鐘）"
notarize_both "$WORK/arm64/MindBridge-arm64.zip" "$WORK/x86_64/MindBridge-x86_64.zip"
for arch in arm64 x86_64; do xcrun stapler staple -q "$WORK/$arch/MindBridge.app"; done

step "製作 DMG"
mkdir -p "$WORK/out"
ARM="MindBridge-$VERSION-AppleSilicon-arm64.dmg"
INTEL="MindBridge-$VERSION-Intel-x86_64.dmg"
make_dmg arm64 "$WORK/out/$ARM"
make_dmg x86_64 "$WORK/out/$INTEL"

step "公證 DMG"
notarize_both "$WORK/out/$ARM" "$WORK/out/$INTEL"
for dmg in "$WORK/out/$ARM" "$WORK/out/$INTEL"; do
    xcrun stapler staple -q "$dmg"
    spctl -a -t open --context context:primary-signature "$dmg" || die "$(basename "$dmg") 沒有通過 Gatekeeper"
done

mkdir -p "$ROOT/dist"
mv "$WORK/out" "$DIST"
step "完成：$DIST"
(cd "$DIST" && shasum -a 256 ./*.dmg)
cat <<E2

確認 DMG 沒問題、寫好說明檔之後，發布指令：
  gh release create v$VERSION dist/$VERSION/*.dmg --target $(git -C "$ROOT" rev-parse HEAD) --title "MindBridge $VERSION" --notes-file <說明檔>
E2
