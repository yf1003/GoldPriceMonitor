#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")" && pwd)"
product_name="GoldPriceMonitor"
dist_dir="$project_dir/dist"
app_path="$dist_dir/$product_name.app"

swift build --package-path "$project_dir" --configuration release --product "$product_name"
products_dir="$(swift build --package-path "$project_dir" --configuration release --show-bin-path)"

mkdir -p "$dist_dir"
staging_dir="$(mktemp -d "$dist_dir/.build.XXXXXX")"
backup_dir="$staging_dir/previous"
previous_app="$backup_dir/$product_name.app"

cleanup_staging() {
    if [[ ! -e "$app_path" && ! -L "$app_path" ]] && [[ -e "$previous_app" || -L "$previous_app" ]]; then
        if ! mv "$previous_app" "$dist_dir/"; then
            printf 'Previous app retained at %s\n' "$previous_app" >&2
            return
        fi
    fi
    rm -r "$staging_dir"
}
trap cleanup_staging EXIT

staged_app="$staging_dir/$product_name.app"
mkdir -p "$staged_app/Contents/MacOS"
install -m 755 "$products_dir/$product_name" "$staged_app/Contents/MacOS/$product_name"
install -m 644 "$project_dir/Info.plist" "$staged_app/Contents/Info.plist"

/usr/bin/plutil -lint "$staged_app/Contents/Info.plist"
/usr/bin/codesign --force --sign - --timestamp=none "$staged_app"
/usr/bin/codesign --verify --strict "$staged_app"

if [[ -e "$app_path" || -L "$app_path" ]]; then
    mkdir "$backup_dir"
    mv "$app_path" "$backup_dir/"
fi
mv "$staged_app" "$dist_dir/"
printf '%s\n' "$app_path"
