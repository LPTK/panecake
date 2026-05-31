#!/bin/bash
# Builds Panecake.app from source with only the Xcode Command Line Tools: no Xcode, no CocoaPods, no prebuilt binaries.
# The vendored pods (ShortcutRecorder, LetsMove, SwiftyBeaver) are compiled from their sources in Pods/.
#
# Usage: scripts/build.sh
# Environment:
#   ARCHS="arm64 x86_64"   architectures to build; both by default (universal app)
#   OUT=build              output directory
#   SIGN_IDENTITY=-        "-" signs ad hoc; or a "Developer ID Application: …" identity from your keychain,
#                          which also enables the hardened runtime and a secure timestamp, as notarization requires
#   ZIP=1                  also write OUT/Panecake-<version>.zip, ready to upload as a release asset
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME=Panecake
read -r -a ARCHS <<<"${ARCHS:-arm64 x86_64}"
MIN_MACOS=11.0
OUT="${OUT:-build}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
APP="$OUT/$APP_NAME.app"
FW="$OUT/frameworks"
OBJ="$OUT/obj"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
SWIFT_FLAGS=(-sdk "$SDK" -swift-version 5 -O -whole-module-optimization)
CLANG_FLAGS=(-isysroot "$SDK" "-mmacosx-version-min=$MIN_MACOS" -O2 -fmodules -DCOCOAPODS=1)
for arch in "${ARCHS[@]}"; do CLANG_FLAGS+=(-arch "$arch"); done

rm -rf "$OUT"
mkdir -p "$FW" "$OBJ"

info_plist() { # path name bundle-id version package-type
  cat >"$1" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key><string>en</string>
	<key>CFBundleExecutable</key><string>$2</string>
	<key>CFBundleIdentifier</key><string>$3</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleName</key><string>$2</string>
	<key>CFBundlePackageType</key><string>$5</string>
	<key>CFBundleShortVersionString</key><string>$4</string>
	<key>CFBundleVersion</key><string>$4</string>
	<key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
</dict>
</plist>
EOF
}

# versioned framework layout: Versions/A/{binary,Headers,Modules,Resources}, with the usual symlinks
framework_skeleton() { # name bundle-id version
  local dir="$FW/$1.framework"
  mkdir -p "$dir/Versions/A/Resources" "$dir/Versions/A/Headers" "$dir/Versions/A/Modules"
  ln -sfh A "$dir/Versions/Current"
  for f in "$1" Headers Modules Resources; do ln -sfh "Versions/Current/$f" "$dir/$f"; done
  info_plist "$dir/Versions/A/Resources/Info.plist" "$1" "$2" "$3" FMWK
}

objc_framework() { # name bundle-id version arc-flag umbrella-header headers-dir sources...
  local name=$1 id=$2 version=$3 arc=$4 umbrella=$5 headers=$6 dir="$FW/$1.framework/Versions/A"
  shift 6
  framework_skeleton "$name" "$id" "$version"
  # links, not copies: sources include the same headers both as "X.h" and <Name/X.h>, which must resolve to one file
  for header in "$headers"/*.h; do ln -s "$PWD/$header" "$dir/Headers/"; done
  printf 'framework module %s {\n  umbrella header "%s"\n  export *\n  module * { export * }\n}\n' "$name" "$umbrella" >"$dir/Modules/module.modulemap"
  xcrun clang "${CLANG_FLAGS[@]}" $arc -dynamiclib -F "$FW" -fmodule-name="$name" -framework Cocoa -framework Carbon \
    -install_name "@rpath/$name.framework/Versions/A/$name" -o "$dir/$name" "$@"
}

echo "==> ShortcutRecorder"
SR=Pods/ShortcutRecorder
objc_framework ShortcutRecorder com.kulakov.ShortcutRecorder 3.1.0 -fobjc-arc ShortcutRecorder.h "$SR/Library" "$SR"/Library/*.m
SR_RES="$FW/ShortcutRecorder.framework/Versions/A/Resources"
cp -R "$SR"/Resources/*.lproj "$SR_RES/"
# no actool without Xcode: the asset catalog's images and data files are copied loose (see SRRecorderControlStyle.m)
find "$SR/Resources/Images.xcassets" -path '*.imageset/*.png' -exec cp {} "$SR_RES/" \;
for dataset in "$SR"/Resources/Images.xcassets/*.dataset; do
  cp "$dataset/info.json" "$SR_RES/$(basename "$dataset" .dataset).json"
done

echo "==> LetsMove"
objc_framework LetsMove org.cocoapods.LetsMove 1.24.0 -fno-objc-arc LetsMove.h Pods/LetsMove Pods/LetsMove/PFMoveApplication.m
for lproj in Pods/LetsMove/*.lproj; do
  mkdir -p "$FW/LetsMove.framework/Versions/A/Resources/$(basename "$lproj")"
  cp "$lproj"/*.strings "$FW/LetsMove.framework/Versions/A/Resources/$(basename "$lproj")/"
done

echo "==> SwiftyBeaver"
framework_skeleton SwiftyBeaver org.cocoapods.SwiftyBeaver 1.9.0
SB="$FW/SwiftyBeaver.framework/Versions/A"
mkdir -p "$SB/Modules/SwiftyBeaver.swiftmodule"
for arch in "${ARCHS[@]}"; do
  xcrun swiftc "${SWIFT_FLAGS[@]}" -target "$arch-apple-macos$MIN_MACOS" -parse-as-library -module-name SwiftyBeaver \
    -emit-library -emit-module -emit-module-path "$SB/Modules/SwiftyBeaver.swiftmodule/$arch-apple-macos.swiftmodule" \
    -Xlinker -install_name -Xlinker @rpath/SwiftyBeaver.framework/Versions/A/SwiftyBeaver \
    -o "$OBJ/SwiftyBeaver-$arch" Pods/SwiftyBeaver/Sources/*.swift
done
lipo -create "$OBJ"/SwiftyBeaver-* -output "$SB/SwiftyBeaver"
rm -f "$SB/Modules/SwiftyBeaver.swiftmodule"/*.swiftdoc "$SB/Modules/SwiftyBeaver.swiftmodule"/*.swiftsourceinfo

echo "==> $APP_NAME"
# same file set as the app target of upstream's Xcode project (src/experimentations is mostly excluded)
sources=()
while IFS= read -r f; do sources+=("$f"); done < <(find src -name '*.swift' ! -name IOKit.swift ! -name PrivateApis.swift ! -name TabbedWindowDetection.swift | sort)
objc_sources=()
while IFS= read -r f; do objc_sources+=("$f"); done < <(find src -name '*.m' | sort)
for arch in "${ARCHS[@]}"; do
  # the Objective-C helpers declared in the bridging header are compiled here and linked into the app
  objects=()
  for m in ${objc_sources[@]+"${objc_sources[@]}"}; do
    object="$OBJ/$(basename "$m" .m)-$arch.o"
    xcrun clang -isysroot "$SDK" -target "$arch-apple-macos$MIN_MACOS" -O2 -fmodules -fobjc-arc -c "$m" -o "$object"
    objects+=("$object")
  done
  xcrun swiftc "${SWIFT_FLAGS[@]}" -target "$arch-apple-macos$MIN_MACOS" -module-name "$APP_NAME" -D COCOAPODS \
    -import-objc-header alt-tab-macos-Bridging-Header.h -F "$FW" -F "$SDK/System/Library/PrivateFrameworks" \
    -framework LetsMove -framework ShortcutRecorder -framework SwiftyBeaver -framework SkyLight -framework SystemConfiguration -framework Carbon \
    -Xlinker -weak_framework -Xlinker ScreenCaptureKit -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    -o "$OBJ/$APP_NAME-$arch" "${sources[@]}" ${objects[@]+"${objects[@]}"}
done

echo "==> Bundle"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
lipo -create "$OBJ/$APP_NAME"-* -output "$APP/Contents/MacOS/$APP_NAME"
cp Info.plist "$APP/Contents/Info.plist"
printf 'APPL????' >"$APP/Contents/PkgInfo"
for name in ShortcutRecorder LetsMove SwiftyBeaver; do
  # headers and modules are only needed to compile against the frameworks
  rsync -a --exclude Headers --exclude Modules "$FW/$name.framework" "$APP/Contents/Frameworks/"
  rm -f "$APP/Contents/Frameworks/$name.framework"/{Headers,Modules}
done
RES="$APP/Contents/Resources"
cp resources/icons/app/app.icns resources/icons/menubar/*.png resources/illustrations/* docs/acknowledgments.md docs/contributors.md "$RES/"
# translations come from upstream; the app's name in them is replaced with ours. Strings a language lacks (upstream
# only translates new strings in some languages) get their English value, so the app's name is replaced in them too
python3 - resources/l10n "$RES" <<'EOF'
import pathlib, plistlib, re, subprocess, sys
source, destination = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
def load(strings):
    return plistlib.loads(subprocess.run(["plutil", "-convert", "xml1", "-o", "-", str(strings)], check=True, capture_output=True).stdout)
for strings in sorted(source.glob("*.lproj/*.strings")):
    english = source / "en.lproj" / strings.name
    table = {**(load(english) if english.exists() else {}), **load(strings)}
    table = {key: re.sub(r"(?i)alt-?tab", "Panecake", value) for key, value in table.items()}
    out = destination / strings.parent.name / strings.name
    out.parent.mkdir(exist_ok=True)
    out.write_bytes(plistlib.dumps(table, fmt=plistlib.FMT_BINARY))
EOF

echo "==> Sign ($SIGN_IDENTITY)"
sign_flags=(--force --sign "$SIGN_IDENTITY")
[ "$SIGN_IDENTITY" = "-" ] || sign_flags+=(--options runtime --timestamp)
for framework in "$APP"/Contents/Frameworks/*.framework; do
  codesign "${sign_flags[@]}" "$framework"
done
codesign "${sign_flags[@]}" --entitlements alt_tab_macos.entitlements "$APP"
codesign --verify --deep --strict "$APP"

if [ "${ZIP:-0}" = 1 ]; then
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/$APP_NAME-$VERSION.zip"
  echo "Wrote $OUT/$APP_NAME-$VERSION.zip"
fi
echo "Built $APP ($VERSION, ${ARCHS[*]})"
