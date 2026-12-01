# Development and verification

## Build

Use an Apple Silicon Mac with Xcode or Command Line Tools. `./build.sh` compiles the Objective-C app, copies the English and Simplified Chinese resources, applies ad-hoc signing, and checks the app bundle. The result is `build/Virtual Display 120.app`. The optional first argument selects another build directory.

`Sources/main.m` owns the menu, display lifecycle, and mode selection. The app resolves the private virtual display types at runtime. It serializes creation requests in the app and performs virtual display creation off the AppKit thread. CoreGraphics mode switches target the existing display and use session-scoped display transactions. The saved mode stores desktop width, height, render scale, and refresh rate. A fallback does not overwrite that preference.

The icon was drawn for this project. To regenerate it:

```sh
mkdir -p build
xcrun swift scripts/create-icon.swift build/AppIcon.iconset
iconutil --convert icns build/AppIcon.iconset --output Resources/AppIcon.icns
```

## Verification

Run `./tests/run.sh`. The tests use fake CoreGraphics display modes and cover creation timeout, late completion, fallback refresh rate, failed mode rollback, first-launch extension, existing mirror preservation, wake restoration, and the single-instance lock. They can run with an active remote session because they do not create a real display or register a login item.

When testing on a Mac with local access, use the same DMG users will download:

- Mount the DMG and drag the app to Applications. Open the installed copy and verify the menu bar badge, online virtual display, and bundle version.
- Select `2560 × 1600 (16:10)` and confirm the listed mode with `system_profiler SPDisplaysDataType`. Open a RustDesk session and check the laptop's full-screen view and pointer mapping.
- Try 90 Hz and 60 Hz. Verify a failed mode selection keeps a usable desktop. Check restart, sleep and wake, and reconnection while keeping the 16:10 preference.
- Test when a physical display is attached and when the virtual display is the last active display. Verify that an intentionally mirrored layout stays mirrored until you choose **Use as Extended Display**.
- Enable the login item and check the result after logging out and back in. Disable it and make sure the current display stays online. Repeat after upgrading the app.

The deployment target is macOS 14. Repeat the hardware checks on each macOS version listed as verified. The release uses only the `arm64` slice.

## Package a release

```sh
./tests/run.sh
./scripts/package.sh 1.3.0-beta.1
```

The package script validates the release version and builds a DMG plus a SHA-256 sidecar in `dist/`. For a pre-release, keep the Git tag and package filename on the same version. The preview uses ad-hoc signing and may require Apple's per-app confirmation on first launch. Record the tested OS and hardware alongside the release assets.

## Troubleshooting

`system_profiler SPDisplaysDataType` shows the display name, resolution, refresh rate, and whether macOS considers it the main display. To inspect app events:

```sh
log show --last 15m --info --predicate 'subsystem == "local.qhd120.virtualdisplay"'
```

When reporting an issue, include the app version, macOS version, Mac architecture, requested and actual mode, and whether another display or a display adapter was attached. For RustDesk issues, include the client platform and version and say whether the session selected the virtual display or all displays. A short excerpt of relevant app logs is enough.
