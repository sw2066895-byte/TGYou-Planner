#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
test "$(git -C upstream rev-parse HEAD)" = cd3536196018beee73d81664e9e93f409944403c
python3 prepare.py upstream
mkdir -p out/Payload
cd upstream
xcodebuild -version
# 只导出构建机系统自带的公开根证书，不读取个人钥匙串。
roots=App/Resources/python/planner-roots.pem
security find-certificate -a -p /System/Library/Keychains/SystemRootCertificates.keychain > "$roots"
test "$(grep -c 'BEGIN CERTIFICATE' "$roots")" -gt 50
PYTHONDONTWRITEBYTECODE=1 python3 ../Tests/network.py
bash scripts/fetch-python.sh
bash scripts/fetch-alipay.sh
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen generate
xcodebuild archive -quiet -project TGYou.xcodeproj -scheme TGYou \
  -configuration Release -destination "generic/platform=iOS" \
  -archivePath "$PWD/build/Planner.xcarchive" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" CODE_SIGN_ENTITLEMENTS=""
cd ../out
trap 'echo "安装包校验失败，脚本行号 $LINENO"' ERR
cp -R ../upstream/build/Planner.xcarchive/Products/Applications/TGYou.app Payload/
app=Payload/TGYou.app
lib=$app/pyhome/lib/python3.12
rm -rf "$lib/lib-dynload-sim" "$app/_CodeSignature"
widget="$app/PlugIns/TGYouWidget.appex"
test -x "$widget/TGYouWidget"
lipo "$widget/TGYouWidget" -verify_arch arm64
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$widget/Info.plist")" = org.campusplanner.timeline.ios.widget
/usr/libexec/PlistBuddy -c 'Print :NSCalendarsFullAccessUsageDescription' "$app/Info.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Info.plist")" = 250
test -f "$app/NOTICE.txt"
test -x "$app/TGYou"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")" = org.campusplanner.timeline.ios
lipo "$app/TGYou" -verify_arch arm64
lipo "$app/TGYou" -archs
cmp "$app/python/planner-roots.pem" ../upstream/App/Resources/python/planner-roots.pem
cmp "$app/python/requests.py" ../upstream/App/Resources/python/requests.py
cmp "$app/python/urp_bridge.py" ../upstream/App/Resources/python/urp_bridge.py
test "$(find "$lib/lib-dynload" -name '*-iphoneos.so' | wc -l)" -ge 60
test "$(find "$lib" -name '*-iphonesimulator.so' | wc -l)" -eq 0
test ! -e "$app/PowerClient.txt"
echo "已核对教务依赖、扩展目录和主程序"
zip -qry Planner-Widgets.ipa Payload
unzip -tq Planner-Widgets.ipa
rm -rf "$app/PlugIns"
/usr/libexec/PlistBuddy -c 'Set :NSSupportsLiveActivities false' "$app/Info.plist"
test ! -d "$app/PlugIns"
zip -qry Planner.ipa Payload
unzip -tq Planner.ipa
shasum -a 256 Planner.ipa Planner-Widgets.ipa | tee Planner.sha256
