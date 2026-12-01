# Virtual Display 120

[简体中文](README.zh-CN.md) · [Downloads](https://github.com/Haakka/virtual-display-120/releases)

Virtual Display 120 is a small macOS menu bar app that adds a virtual monitor to the signed-in desktop. It supports standard and HiDPI modes, refresh rates up to 120 Hz, and a **2560 × 1600 (16:10)** preset for remote desktops on laptops with matching screens.

## Install and open

1. Download the `macos-arm64.dmg` from [Releases](https://github.com/Haakka/virtual-display-120/releases).
2. Open the disk image, drag **Virtual Display 120** to **Applications**, then open the app there. The refresh-rate badge appears in the macOS menu bar. The new display appears as **QHD 120 Virtual** in **System Settings → Displays**.
3. The prebuilt preview uses ad-hoc signing. If macOS blocks its first launch, follow Apple's instructions for opening an app you trust via **Privacy & Security → Open Anyway**. You can compare the DMG against its accompanying `.sha256` file with `shasum -a 256 -c <filename>.dmg.sha256`. [Apple's first-launch instructions](https://support.apple.com/en-us/102445#if-you-want-to-open-an-app-that-hasnt-been-notarized-or-is-from-an-unidentified-developer)

The downloadable app targets Apple Silicon and macOS 14 or later. The deployment target is macOS 14. Release checks on physical hardware use an Apple Silicon Mac running macOS 27.2.1. See the [verification guide](CONTRIBUTING.md#verification) for the coverage of automated checks and the remaining hardware scenarios.

## Use with RustDesk

1. On the Mac, open the menu bar badge and pick **Standard Resolutions → 2560 × 1600 (16:10)**. The status line shows the resolution and refresh rate macOS is using.
2. In the RustDesk session toolbar on the laptop, select **QHD 120 Virtual** as the single remote display, choose **Adaptive** view, and enter full screen. If the resolution list still reflects the previous screen or session, select the display again or reconnect. [RustDesk view settings](https://rustdesk.com/docs/en/self-host/client-configuration/advanced-settings/#view-style)
3. On first launch the app tries to extend a newly mirrored virtual display. If the display is still mirrored, select **Use as Extended Display** in the menu to set its own resolution. Existing mirror arrangements are preserved. macOS retains control of the primary display and display positions.

The app applies a locally selected mode to the same display and remembers it once macOS confirms the switch. A remote client may temporarily ask macOS to use a different mode. On wake, the app tries its saved mode again. The virtual monitor's refresh rate describes the macOS display mode. Remote viewing frame rate also depends on the viewer, encoder, and connection.

## Display modes

| Standard (1×) | HiDPI desktop size (2×) | HiDPI render size |
| --- | --- | --- |
| 1920 × 1080 | 1280 × 720 | 2560 × 1440 |
| 1920 × 1200 | 1920 × 1080 | 3840 × 2160 |
| 2560 × 1440 | 1920 × 1200 | 3840 × 2400 |
| **2560 × 1600 (16:10)** | 2560 × 1440 | 5120 × 2880 |
| 3440 × 1440 | | |
| 3840 × 2160 | | |

The default is **2560 × 1440 at 120 Hz**. Use **Refresh Rate** to choose 120, 90, or 60 Hz. The menu enables only the combinations reported by macOS for the current display. During startup, the app can fall back to an available mode and retain the saved preference for later.

## Login, recovery, and removal

- **Launch at Login** is optional. The app uses the current macOS login item state. Use **Open Login Items Settings** if macOS requires approval. The app creates the virtual display within the signed-in desktop session. After an unexpected display detach, the running process can retry creation. If the app itself exits, reopen it from Applications.
- When the virtual display is the only active display, disabling or quitting from the menu prompts for confirmation. For unattended or display-less setups, verify that your remote client can reconnect before relying on the virtual display alone.
- To upgrade, quit the old version and replace the app in Applications. Saved display preferences carry over. Early local builds with a manually created user LaunchAgent need the [legacy login item migration](README.zh-CN.md#从旧版本迁移) before enabling the new login item.
- To uninstall, turn off **Launch at Login**, quit the app, then move it from Applications to the Trash. If the menu shows a legacy login item, use the migration steps to remove that item as well.

## Build and contribute

With Xcode or Command Line Tools installed on an Apple Silicon Mac:

```sh
./build.sh
./tests/run.sh
open 'build/Virtual Display 120.app'
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for packaging, tests, and troubleshooting. The app uses macOS's undocumented `CGVirtualDisplay` interface. The app checks for its runtime methods because its availability and behavior can change with macOS updates. Display preferences and diagnostic messages are stored locally. The app performs no screen capture or network communication.

The code, documentation, and original app icon are released under the [MIT License](LICENSE).
