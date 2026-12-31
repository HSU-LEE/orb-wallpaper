#!/bin/bash
# 목소리 모델을 돌리는 ONNX Runtime(Microsoft, MIT)을 받아 Xcode가 쓸 수 있는 모양으로 묶는다.
# 저장소에 넣기에는 커서 처음 한 번만 실행한다.
set -euo pipefail
version=1.23.2
sha256=49ae8e3a66ccb18d98ad3fe7f5906b6d7887df8a5edd40f49eb2b14e20885809
target="$(cd "$(dirname "$0")/.." && pwd)/Packages/NaturalVoice/onnxruntime.xcframework"
[ -d "$target" ] && { echo "이미 있습니다: $target"; exit 0; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
curl -fsSL -o ort.tgz "https://github.com/microsoft/onnxruntime/releases/download/v$version/onnxruntime-osx-universal2-$version.tgz"
echo "$sha256  ort.tgz" | shasum -a 256 -c -
tar xzf ort.tgz
source="onnxruntime-osx-universal2-$version"

inside=onnxruntime.framework/Versions/A
mkdir -p "$inside/Resources"
cp "$source/lib/libonnxruntime.$version.dylib" "$inside/onnxruntime"
cp -R "$source/include" "$inside/Headers"
cp "$source/LICENSE" "$source/ThirdPartyNotices.txt" "$inside/Resources/"
cat > "$inside/Resources/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>onnxruntime</string>
<key>CFBundleIdentifier</key><string>com.microsoft.onnxruntime</string>
<key>CFBundleName</key><string>onnxruntime</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
</dict></plist>
PLIST
ln -s A onnxruntime.framework/Versions/Current
for item in onnxruntime Headers Resources; do ln -s "Versions/Current/$item" "onnxruntime.framework/$item"; done
install_name_tool -id "@rpath/$inside/onnxruntime" "$inside/onnxruntime"
codesign --force --sign - onnxruntime.framework
xcodebuild -create-xcframework -framework onnxruntime.framework -output "$target"
