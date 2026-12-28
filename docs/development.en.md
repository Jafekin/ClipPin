# Local builds and diagnostics

[Back to the README](../README.en.md) · [中文](development.md)

## Build from source

You need macOS 14 or later and Xcode Command Line Tools. [Package.swift](../Package.swift) specifies Swift tools version 5.10. The test suite requires a toolchain that includes Swift Testing. Quit any running copy of ClipPin first.

```bash
git clone https://github.com/Jafekin/ClipPin.git
cd ClipPin
bash scripts/build_app.sh && open ~/Applications/ClipPin.app
```

The [build script](../scripts/build_app.sh) creates `dist/ClipPin.app`, signs and verifies it using the pinned release identity when available or an ad hoc signature otherwise, then replaces `~/Applications/ClipPin.app`. Set `CLIPPIN_SCRATCH_PATH` to change the default build directory, `/tmp/clippin-build-release`.

The [icon generator](../scripts/generate_icon.swift) and the app share the [paper clip drawing and three palettes](../Sources/ClipPinCore/AppIconStyle.swift). Local builds use your last choice, defaulting to blue on porcelain. Changing the color while the app is running updates the in-app icon and optional color menu bar icon without modifying the signed bundle.

## Preview and snapshots

Run `swift build` and `swift test` at the repository root before opening a preview or exporting snapshots.

```bash
.build/debug/ClipPin --demo-preview
.build/debug/ClipPin --snapshot-suite /tmp/clippin-shots
```

The first command opens the clipboard, settings and a pin with sample data. Quit the preview before running the second command. It exports light and dark PNGs and exits. Both modes leave clipboard monitoring and global shortcuts off. Preview, snapshots, self-tests and bare SwiftPM executables skip the updater.

Preview mode still initializes a storage directory. To keep documentation snapshots separate from your everyday history, point the debug process at a temporary home.

```bash
work=$(mktemp -d)
HOME="$work" CFFIXED_USER_HOME="$work" .build/debug/ClipPin --snapshot-suite "$work/shots"
```

The README uses a fictional screening poster throughout. The screenshot example uses [CaptureOverlayView](../Sources/ClipPinCapture/CaptureOverlayWindow.swift) and the annotation toolbar. The scrolling capture panel comes from `capture_longshot_paused_hud`. The clipboard and pin use the `clipboard_search` and `pin_image` snapshots. The text panel shows the on-device recognition result for that pin. Layout sources are in [assets/readme/src](../assets/readme/src/).

## Automatic releases

Set [VERSION](../VERSION) to a new three-part version such as `1.0.1` and push the change to `master` with the code. Optionally include `docs/releases/v1.0.1.md` to add release highlights. Ordinary pushes that leave the version unchanged skip publishing.

[Publish ClipPin](../.github/workflows/release.yml) runs the tests, builds for arm64 and x86_64, combines the binaries and verifies the signed app after extraction. Once the checks pass, it creates a tag such as `v1.0.1` at the tested commit and publishes the universal ZIP, SHA-256 checksum and signed `appcast.xml` on [GitHub Releases](https://github.com/Jafekin/ClipPin/releases). If an attempt is interrupted, run the workflow manually on `master` in Actions. Existing tags stay on their original commits.

### Update signing

- The workflow imports an encrypted PKCS#12 identity into a temporary keychain using the `CLIPPIN_CERTIFICATE_BASE64` and `CLIPPIN_CERTIFICATE_PASSWORD` Actions secrets. Release builds require the pinned certificate and verify the resulting identity. Keeping the certificate and bundle ID stable helps macOS recognize later builds, though macOS can still request permissions again.
- The [feed script](../scripts/make_appcast.sh) uses Sparkle and a separate `CLIPPIN_SPARKLE_KEY` to sign and verify both the ZIP and the feed. Clients read the feed from the latest stable release, download the ZIP for its specific tag and verify it before extraction. Back up both private keys securely and reuse them for subsequent releases. Plan a compatible migration before changing the update key.
- To rehearse a release locally, run `swift test`, `CLIPPIN_REQUIRE_RELEASE_SIGNING=1 bash scripts/build_app.sh --archive` and `bash scripts/make_appcast.sh`. The last command defaults to the Sparkle private key under the `com.jafekin.ClipPin` keychain account. Forks should replace the fingerprint, public key, feed and download URLs first.

Run `bash scripts/build_app.sh --archive` to produce the same archive format in `dist/` without installing the app. To verify a download, save the ZIP and matching `.sha256` file in the same directory and run the following command there.

```bash
shasum -a 256 -c ClipPin-*-macOS-universal.zip.sha256
```

## Diagnostics

Quit any running instance first. Diagnostics start clipboard monitoring and global shortcuts with your usual settings and storage.

```bash
~/Applications/ClipPin.app/Contents/MacOS/ClipPin --self-test-exit-after 3.5
```

After about three seconds ClipPin prints a JSON line with menu bar status, shortcut conflicts, Screen Recording and Accessibility permissions, and a memory sample. With `--self-test` alone the process continues until you quit. One sample cannot establish long-term memory usage.
