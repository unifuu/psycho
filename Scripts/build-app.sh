#!/bin/zsh
set -euo pipefail

project_root="${0:A:h:h}"
app_path="$project_root/Psycho.app"
binary_path="$project_root/.build/release/Psycho"

cd "$project_root"
swift build -c release

rm -rf "$app_path"
mkdir -p "$app_path/Contents/MacOS"
mkdir -p "$app_path/Contents/Resources"
cp "$project_root/AppBundle/Info.plist" "$app_path/Contents/Info.plist"
cp "$binary_path" "$app_path/Contents/MacOS/Psycho"
cp "$project_root/config.json" "$app_path/Contents/Resources/config.json"
asset_info="$app_path/Contents/asset-info.plist"
xcrun actool --compile "$app_path/Contents/Resources" --output-partial-info-plist "$asset_info" --platform macosx --minimum-deployment-target 14.0 --app-icon AppIcon "$project_root/Assets/Psycho.xcassets"
/usr/libexec/PlistBuddy -c "Merge $asset_info" "$app_path/Contents/Info.plist"
rm "$asset_info"
codesign --force --sign - "$app_path"

echo "Built $app_path"
