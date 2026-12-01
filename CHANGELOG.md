# Changelog

## 1.3.0-beta.1

- Label the 2560 × 1600 standard preset as 16:10. The menu uses actual macOS modes to enable resolution and refresh rate choices.
- Run virtual display creation and settings off the main thread. Keep a single creation request in flight and discard completions from timed-out requests.
- Retain a usable display if a mode fails verification. Try an offered refresh rate at the requested resolution before falling back and keep the saved preference.
- Restore the saved mode on wake. Attempt to extend a newly mirrored screen at first launch and preserve existing mirror arrangements.
- Use macOS Login Items for optional startup. Detect the launch agent from early local builds and provide migration instructions.
- Add an interprocess instance lock, English and Simplified Chinese resources, diagnostic logging, and a prebuilt Apple Silicon DMG.
