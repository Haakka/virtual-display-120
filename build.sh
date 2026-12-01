#!/bin/sh
set -eu

project_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
output_dir=${1:-"$project_dir/build"}
mkdir -p "$output_dir"
output_dir=$(CDPATH='' cd -- "$output_dir" && pwd)
stage=$(mktemp -d "$output_dir/.vd120-build.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
trap 'exit 1' HUP INT TERM

bundle_name='Virtual Display 120.app'
app="$stage/$bundle_name"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
xcrun clang -fobjc-arc -Os -Wall -Wextra -Wno-unused-parameter -Werror \
    -arch arm64 -mmacosx-version-min=14.0 \
    -framework AppKit -framework CoreGraphics -framework ServiceManagement \
    "$project_dir/Sources/main.m" -o "$app/Contents/MacOS/VirtualDisplay120"
cp "$project_dir/Resources/Info.plist" "$app/Contents/Info.plist"
cp -R "$project_dir/Resources/AppIcon.icns" "$project_dir/Resources/"*.lproj "$app/Contents/Resources/"
cp "$project_dir/LICENSE" "$app/Contents/Resources/LICENSE.txt"
/usr/bin/codesign --force --sign - "$app" >&2
/usr/bin/codesign --verify --strict "$app"

# Move the old build aside after the new bundle has compiled and verified.
destination="$output_dir/$bundle_name"
if [ -e "$destination" ]; then
    mv "$destination" "$stage/previous.app"
fi
if ! mv "$app" "$destination"; then
    if [ -e "$stage/previous.app" ]; then
        if ! mv "$stage/previous.app" "$destination"; then
            trap - EXIT
            printf 'Previous build preserved at %s\n' "$stage/previous.app" >&2
        fi
    fi
    exit 1
fi
printf '%s\n' "$destination"
