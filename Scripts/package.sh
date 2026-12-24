#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# 默认构建不附带第三方组件的标准版。离线包必须明确传入本机已获取的正式客户端。
set -eu
mode=standard
out=dist
if [[ $# == 2 && "$1" == "--personal" ]]; then
    mode=personal
    helper=$(cd "$2" && pwd -P)
    out=local/Offline
elif [[ $# != 0 ]]; then
    echo "用法：bash Scripts/package.sh [--personal /path/to/usbip.app]" >&2
    exit 2
fi
cd "$(dirname "$0")/.."
mkdir -p .build "$out"
work=$(mktemp -d "$PWD/.build/package.XXXXXXXX")
cleanup() {
    if [[ -d "$work/previous.app" && ! -e "$out/MicOnDeck.app" ]]; then
        mv "$work/previous.app" "$out/MicOnDeck.app"
    fi
    rm -rf "$work"
}
trap cleanup EXIT
stage="$work/MicOnDeck"
app="$stage/MicOnDeck.app"
resources="$app/Contents/Resources"
mkdir -p "$resources" "$app/Contents/MacOS" "$work/AppIcon.iconset"

for arch in arm64 x86_64; do
    opts=(--scratch-path ".build/$arch" --triple "$arch-apple-macosx15.0" --configuration release)
    swift build "${opts[@]}" --product MicOnDeck
    bin=$(swift build "${opts[@]}" --show-bin-path)
    cp "$bin/MicOnDeck" "$work/$arch"
    lipo -verify_arch "$arch" "$work/$arch"
done
lipo -create "$work/arm64" "$work/x86_64" -output "$app/Contents/MacOS/MicOnDeck"
# 清除链接器写入的本机构建路径，然后对最终应用签名。保留 .build 中的调试信息。
/usr/bin/strip -S "$app/Contents/MacOS/MicOnDeck"
if LC_ALL=C grep -aEq '/Users/|/Volumes/|/private/var/folders/' "$app/Contents/MacOS/MicOnDeck"; then
    echo "发行程序仍包含本机构建路径，请检查编译参数。" >&2
    exit 1
fi
swift Scripts/DrawIcon.swift "$work/AppIcon.iconset"
iconutil --convert icns --output "$resources/AppIcon.icns" "$work/AppIcon.iconset"
cp Packaging/Info.plist "$app/Contents/"
cp LICENSE THIRD_PARTY_NOTICES.md "$resources/"
plutil -lint "$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
ln -s /Applications "$stage/Applications"
embedded="$app/Contents/Helpers/usbip.app"
if [[ "$mode" == personal ]]; then
    swift build --product DeviceCheck
    check="$(swift build --show-bin-path)/DeviceCheck"
    "$check" --verify-only "$helper"
    mkdir -p "$app/Contents/Helpers"
    ditto --qtn "$helper" "$embedded"
    cp Packaging/离线版说明.txt "$stage/安装说明.txt"
    dmg="MicOnDeck-$version-personal.dmg"
else
    cp Packaging/安装说明.txt "$stage/"
    dmg="MicOnDeck-$version.dmg"
    test ! -e "$embedded"
fi
# 只签最外层，绝不递归重签带有原作者授权的嵌套程序。
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
if [[ "$mode" == personal ]]; then
    "$check" --verify-only "$embedded"
    cmp "$helper/Contents/embedded.provisionprofile" "$embedded/Contents/embedded.provisionprofile"
    cmp "$helper/Contents/MacOS/usbip-macos" "$embedded/Contents/MacOS/usbip-macos"
fi
if diskutil image create from --help >/dev/null 2>&1; then
    diskutil image create from --format UDZO --volumeName MicOnDeck "$stage" "$work/$dmg"
else
    hdiutil create -quiet -volname MicOnDeck -srcfolder "$stage" -format UDZO "$work/$dmg"
fi
# 仅替换本脚本的输出。标准版和自用版互不覆盖。
if [[ -e "$out/MicOnDeck.app" ]]; then
    test "$(plutil -extract CFBundleIdentifier raw "$out/MicOnDeck.app/Contents/Info.plist")" = com.blueskyxn.micondeck
    mv "$out/MicOnDeck.app" "$work/previous.app"
fi
mv "$work/$dmg" "$out/"
mv "$app" "$out/"
printf '已构建 %s/MicOnDeck.app 和 %s/%s\n' "$out" "$out" "$dmg"
