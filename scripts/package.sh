#!/bin/sh
set -eu

project_dir=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
version=${1:?Usage: ./scripts/package.sh VERSION [OUTPUT_DIR]}
output_dir=${2:-"$project_dir/dist"}

case "$version" in
    ''|*[!a-zA-Z0-9.-]*) printf 'Invalid release version: %s\n' "$version" >&2; exit 1 ;;
esac
bundle_version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$project_dir/Resources/Info.plist")
if [ "${version%%-*}" != "$bundle_version" ]; then
    printf 'Release version must match CFBundleShortVersionString (%s).\n' "$bundle_version" >&2
    exit 1
fi

mkdir -p "$output_dir"
output_dir=$(CDPATH='' cd -- "$output_dir" && pwd)
filename="VirtualDisplay120-$version-macos-arm64.dmg"
checksum="$filename.sha256"
if [ -e "$output_dir/$filename" ] || [ -e "$output_dir/$checksum" ]; then
    printf 'A release named %s already exists here. Use a different output directory.\n' "$version" >&2
    exit 1
fi

stage=$(mktemp -d "$output_dir/.vd120-package.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
trap 'exit 1' HUP INT TERM
"$project_dir/build.sh" "$stage/payload" >&2
ln -s /Applications "$stage/payload/Applications"
hdiutil create -quiet -fs HFS+ -format UDZO -volname 'Virtual Display 120' \
    -srcfolder "$stage/payload" "$stage/$filename"
hdiutil verify "$stage/$filename" >&2
(
    cd "$stage"
    /usr/bin/shasum -a 256 "$filename" > "$checksum"
)
mv "$stage/$filename" "$stage/$checksum" "$output_dir/"
printf '%s\n' "$output_dir/$filename" "$output_dir/$checksum"
