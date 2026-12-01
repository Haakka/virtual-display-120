#!/bin/sh
set -eu

project_dir=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
stage=$(mktemp -d "${TMPDIR:-/tmp}/vd120-tests.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
trap 'exit 1' HUP INT TERM

plutil -lint "$project_dir/Resources/Info.plist" "$project_dir/Resources/"*.lproj/Localizable.strings
xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Werror \
    -arch arm64 -mmacosx-version-min=14.0 \
    -framework AppKit -framework CoreGraphics -framework ServiceManagement \
    "$project_dir/tests/DisplayLifecycleTests.m" -o "$stage/run-tests"
"$stage/run-tests"
