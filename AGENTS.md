# RustStream Guide

RustStream is an independent private P2P screen-streaming desktop client (**Windows x64** and **macOS arm64/x64** Flutter desktop only), forked from [RustDesk 1.5.5](https://github.com/rustdesk/rustdesk/tree/1.5.5) under AGPL-3.0 ([LICENCE](LICENCE)).

- Active integration branch: `master`.
- Non-target platforms (Android, iOS, Linux, Web, Sciter) are unmaintained and stripped from Flutter and build tooling.
- Keep GitHub Actions disabled; build, sign, and test locally.

## Code Map

### RustStream Modules
| Path | Responsibility |
| --- | --- |
| `src/pairing.rs`, `src/pairing/{return_path,split_udp,wire}.rs` | Serverless encrypted one-time WebRTC invite/answer (`RS2.`/`RA2.`) pairing, direct UDP answer return, split-UDP fallback, and `policy()` defaults |
| `src/live_mode.rs` | `PAIR_ONLY` compile policy, HD/60fps viewer defaults (`custom` 240%, 60fps), initial permission rules, and wire-message allowlist |
| `src/live_modifiers.rs` | Releases held modifier keys when host revokes control, viewer disconnects, or viewer enters browse mode |
| `src/live_voice.rs`, `src/live_voice/{capture,echo}.rs` | Persistent bidirectional voice (`ruststream_voice_v1`), CPAL mic capture, RNNoise (`nnnoiseless`), and FFT-based acoustic echo cancellation (`rustfft`) |
| `src/server/audio_service/live_system_audio.rs` | System loopback audio handling (Windows WASAPI playback-reference subtraction) |
| `src/platform/live_audio.m`, `src/platform/live_audio_test.m` | macOS 13+ ScreenCaptureKit system audio capture excluding self playback, plus synthetic audio test |
| `flutter/lib/desktop/widgets/` | `pair_studio.dart`, `live_studio.dart`, `live_voice.dart`, `live_control.dart`, `live_chat.dart`, `live_mac_permissions.dart`, `stream_settings.dart`, `stream_art.dart` |
| `flutter/lib/desktop/pages/` | `desktop_home_page.dart` (`PairStudio` host), `desktop_setting_page.dart` (`general`/`safety`/`display`/`about`), `server_page.dart` (host connection manager with live control + audio) |
| `build.py`, `.github/scripts/{build-windows-live.py,sign-macos-app.sh}`, `.github/patches/` | Local Windows/macOS build, signing, and Flutter 3.24/3.44 patch scripts |
| `PLAN.md`, `docs/manual-pairing.md`, `README.md` | Scope, audio pipeline, protocol boundaries, and manual test matrix |

### Reused Upstream Core
- `src/{server,client,platform,flutter_ffi.rs,tray.rs}` — core runtime, capture/input, FFI, and tray integration.
- `flutter/lib/{desktop,common,models,native}` — shared desktop UI, session state, and native bridge glue.
- `libs/{hbb_common (submodule),base,scrap,enigo,clipboard,virtual_display,portable,remote_printer}` — config/networking/WebRTC core, proto/keys, codecs, input, clipboard, and Windows helpers.

## Hard Invariants (Do Not Break)

### Security & `PAIR_ONLY` Boundaries
- No rendezvous registration, ID lookup, direct IP listener, auto-update, or relay/TURN fallback.
- Wire allowlist in `src/live_mode.rs` and host `SwitchPermission` in `src/server/connection.rs` allow only `keyboard` and `audio`; revoking `keyboard` must release held modifiers via `src/live_modifiers.rs`.
- `src/server/connection.rs` still enforces configured `2FA`, IP whitelist, and ID whitelist — keep those controls accessible in the Security settings tab.

### Audio Dual-Path Isolation
- System loopback audio (WASAPI / ScreenCaptureKit → stereo Opus) and bidirectional mic voice (CPAL → 48 kHz mono → AEC → RNNoise → mono Opus) must stay strictly isolated. **Never** run RNNoise on system loopback audio.
- `nnnoiseless` requires 48 kHz mono, 480-sample (10 ms) `f32` frames scaled to `i16` amplitude `[-32768.0, 32767.0]` (not `[-1.0, 1.0]`). Reuse the resampler and `DenoiseState` across the stream lifetime to avoid click/pop artifacts.

### App Identity vs. Internal ABI Names
- User-facing bundles and services use `RustStream` (`RustStream.exe`, `RustStream.app`, `io.github.solstice621.ruststream`, `ruststream://`).
- Do **not** casually rename internal build/FFI identifiers (`Cargo.toml` `name = "rustdesk"`, `version = "1.5.5"`, `[lib] name = "librustdesk"`; `flutter/pubspec.yaml` `name: flutter_hbb`; MethodChannel `org.rustdesk.rustdesk/host`).
- Preserve `'RustStream Share 2'` in `flutter/lib/desktop/pages/desktop_setting_page.dart` and `RustStream/pair/v2` in `src/pairing/` (asserted by `.github/scripts/build-windows-live.py`).
- Keep `flutter/lib/desktop/widgets/live_studio.dart` and `flutter/test/live_studio_test.dart` passing (executed by `.github/scripts/build-windows-live.py`).

### Flutter Rust Bridge & Build Patch Anchors
- Do **not** run `flutter_rust_bridge_codegen` casually — it requires pinned `flutter_rust_bridge_codegen 1.80.1` and `cargo-expand 1.0.95`.
- Generated bridge files (`src/bridge_generated.rs`, `src/bridge_generated.io.rs`, `flutter/lib/generated_bridge.dart`, `flutter/lib/generated_bridge.freezed.dart`) are gitignored local build outputs.
- Keep committed sources on the **unpatched Windows Flutter 3.24.5 baseline**; never commit mutations applied by `.github/patches/prepare_macos_live.py`.
- Preserve exact patch anchors required by `.github/patches/prepare_macos_live.py` and `.github/patches/apply_flutter_3.44_source_patches.sh`:
  - `build.py`: single `MACOSX_DEPLOYMENT_TARGET=10.14`
  - `Cargo.toml`: `osx_minimum_system_version = "10.14"` (and `res/32x32.png`, `res/128x128*.png`, `res/osx_camera_info.plist`)
  - `flutter/macos/Podfile`: `platform :osx, '10.14'`
  - `flutter/macos/Runner.xcodeproj/project.pbxproj`: `MACOSX_DEPLOYMENT_TARGET = 10.14;` (6 occurrences)
  - `flutter/pubspec.yaml`: `\nflutter:\n  #`, `extended_text: 14.0.0`, `google_fonts: ^6.2.1`
  - `flutter/pubspec.lock`: must apply `.github/patches/flutter_3.44_pubspec.lock.diff` cleanly and pass `--enforce-lockfile`
  - `flutter/lib/common.dart`: `dialogTheme: DialogTheme(`, `tabBarTheme: const TabBarTheme(`
  - `flutter/lib/common/widgets/dialog.dart`: `inputFormatters: inputFormatters,`
  - `flutter/lib/desktop/pages/connection_page.dart`: `controller: fieldTextEditingController,`
  - `vcpkg.json` overlays: retain `res/vcpkg/` and `res/vcpkg-triplets/`.

### Bridge-Free Flutter Testability
- Keep RustStream widgets (especially `stream_settings.dart`, `pair_studio.dart`, and `live_*.dart`) free of `consts.dart`, `common.dart`, and `generated_bridge.dart` imports so the RustStream Flutter test suite runs without generated FFI bindings.

## Build & Verification Commands

| Platform | Toolchain Baseline | Build Command |
| --- | --- | --- |
| Windows x64 | Rust 1.75 + Flutter 3.24.5 | `python build.py --portable --flutter --skip-portable-pack --hwcodec --vram` (packaged by `.github/scripts/build-windows-live.py`) |
| macOS arm64 | Rust 1.81 + Flutter 3.44.9 | Run `python3 .github/patches/prepare_macos_live.py` in an isolated copy, then `python3 build.py --flutter --hwcodec --unix-file-copy-paste --screencapturekit` |

- **Bridge-free Flutter tests** (from `flutter/`):

  ```sh
  flutter test --no-pub test/pair_studio_test.dart test/live_studio_test.dart test/live_voice_test.dart test/live_control_test.dart test/live_chat_test.dart test/live_mac_permissions_test.dart test/stream_settings_test.dart
  ```

- **Dart static analysis** (`flutter analyze --no-pub`): without gitignored `generated_bridge.dart`, only `model.dart`, `native_model.dart`, and `platform_model.dart` emit expected missing-bridge errors; edited files must introduce zero new errors or `unused_*` warnings.
- **macOS patch anchor check**: whenever touching `build.py`, `Cargo.toml`, `flutter/pubspec.*`, `flutter/macos/*`, `common.dart`, `dialog.dart`, or `connection_page.dart`, copy them with `.github/patches/` into a `mktemp -d` directory, run `git init`, and verify `python3 .github/patches/prepare_macos_live.py` exits `0`.
- **macOS ScreenCaptureKit synthetic audio test** (macOS 13+):

  ```sh
  xcrun clang -fobjc-arc -mmacosx-version-min=13 src/platform/live_audio_test.m \
    -framework Foundation -framework ScreenCaptureKit -framework CoreMedia -o "$TMPDIR/ruststream-audio-test"
  "$TMPDIR/ruststream-audio-test"
  ```

- **Rust unit tests** (when `src/bridge_generated.rs` and `VCPKG_ROOT` are available):

  ```sh
  cargo test --locked --release --lib --features "$(python3 build.py <platform flags> --print-features)" pairing:: live_mode live_voice::
  ```

  If native bridge files or `VCPKG_ROOT` are absent, validate manifests via `cargo metadata --no-deps --format-version 1 >/dev/null` and report missing Rust/platform test coverage explicitly.
- When recording local end-to-end results, include commit SHA, platform, outcome, and any missing platform coverage.

## Coding Standards

### Rust
- Avoid `unwrap()` / `expect()` in production code (allowed only in tests and lock poisoning). Prefer `Result` + `?` or explicit handling; never ignore errors silently.
- Avoid unnecessary `.clone()`; prefer borrowing; add dependencies only when needed.
- Fold imports from the same crate into a single braced block (`use base::{fs, message_proto::*};`), splitting only when `#[cfg(...)]` or `pub use` differs.

### Logging
- `debug` and above are written to the log file. Never emit unthrottled `debug`+ logs on hot paths (per packet, frame, input event, loop iteration, or peer-controlled rate).
- Use `log::trace!` for expected debugging details, or `hbb_common::throttled_log!(interval, level, ...)` for recurring faults (`LogThrottle` only when one gate drives multiple calls).

### Tokio
- Assume a Tokio runtime already exists. Never create nested runtimes, call `Runtime::block_on()` in async code, hide runtime creation in helpers, hold locks across `.await`, or call `std::thread::sleep()` in async code.
- Offload blocking work via `spawn_blocking` or dedicated threads.

### Editing & Comments
- Keep diffs minimal and focused; do not refactor unrelated code, reformat untouched lines, or fix unrelated pre-existing bugs unless blocking.
- Write comments only for non-obvious reasons, constraints, or workarounds — never restate what the code does.
- Inspect every modified existing file and runtime path before finishing and report the regression surface explicitly.
- Never commit real IDs, tokens, or personal credentials.

### Localization (`src/lang/*.rs`)
- `template.rs` is the master key list; `en.rs` holds only keys whose English text differs from the key; other locales hold the full key set with `""` for untranslated entries (`it.rs` stays `""` for new keys).
- Append new sentence-case keys (acronyms like ID, IP, 2FA uppercase) to the end of `template.rs` and every `src/lang/*.rs`, preserving `{}` placeholders, escapes (`\n`, `\"`), and technical/brand tokens verbatim.

## License Compliance (AGPL-3.0)
- Retain [LICENCE](LICENCE), upstream copyright notices (`Copyright © ... Purslane Tech Pte. Ltd.`), and the upstream `RustDesk 1.5.5` attribution link in the About page (`flutter/lib/desktop/pages/desktop_setting_page.dart`) and [README.md](README.md).
