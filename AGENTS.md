# RustStream Guide

RustStream is an independent private P2P screen-streaming desktop client (Windows x64 and macOS arm64/x64 Flutter desktop) forked from [RustDesk 1.5.5](https://github.com/rustdesk/rustdesk/tree/1.5.5) and licensed under AGPL-3.0 ([LICENCE](LICENCE)).

## Project Layout

### RustStream Modules
* `src/pairing/` serverless encrypted one-time WebRTC invitation/answer pairing (`return_path.rs`, `split_udp.rs`, `wire.rs`)
* `src/live_mode.rs` `PAIR_ONLY` mode policy, default viewer quality, and wire-message allowlist
* `src/live_modifiers.rs` releases held modifier keys when control is revoked
* `src/live_voice/` bidirectional voice channel, local mic capture, RNNoise (`nnnoiseless`), and speaker echo cancellation (`echo.rs`)
* `src/server/audio_service/live_system_audio.rs` system audio loopback handling for live streaming
* `src/platform/live_audio.m` macOS ScreenCaptureKit system audio capture (with `src/platform/live_audio_test.m`)
* `flutter/lib/desktop/widgets/pair_studio.dart` pairing home screen (share key / reply flow)
* `flutter/lib/desktop/widgets/live_studio.dart` live studio layout and header
* `flutter/lib/desktop/widgets/live_voice.dart` mic controls, noise suppression, and echo cancellation UI
* `flutter/lib/desktop/widgets/live_control.dart` host/viewer control grant UI
* `flutter/lib/desktop/widgets/live_chat.dart` collapsible live chat sidebar
* `flutter/lib/desktop/widgets/live_mac_permissions.dart` macOS permission checklist card
* `flutter/lib/desktop/widgets/stream_settings.dart` RustStream settings theme, navigation, and option filtering
* `flutter/lib/desktop/widgets/stream_art.dart` RustStream visual marks and palette
* `.github/scripts/` local packaging/signing scripts (`build-windows-live.py`, `sign-macos-app.sh`)
* `.github/patches/` Flutter 3.24/3.44 and macOS deployment-target build patches
* `docs/manual-pairing.md` pairing protocol and manual test guide
* `PLAN.md` product scope, audio architecture, and cross-platform acceptance matrix

### Reused Core Layout
* `src/` Rust app (`src/server/`, `src/client.rs`, `src/platform/`, `src/flutter_ffi.rs`, `src/tray.rs`, etc.)
* `flutter/lib/desktop/`, `flutter/lib/common/`, `flutter/lib/models/` shared desktop UI and state
* `libs/hbb_common/` git submodule (config core, sockets, WebRTC, rendezvous proto)
* `libs/base/` client-only option keys (`libs/base/src/config/keys.rs`), message proto, and helpers
* `libs/scrap/` screen capture and codecs
* `libs/enigo/` input simulation
* `libs/clipboard/` clipboard helpers

Upstream core modules are kept for reuse. Non-target platforms (Android, iOS, Linux, Web, Sciter) are not maintained.

## Rust Rules

* Avoid `unwrap()` / `expect()` in production code.
* Exceptions:
  * tests;
  * lock acquisition where failure means poisoning, not normal control flow.
* Otherwise prefer `Result` + `?` or explicit handling.
* Do not ignore errors silently.
* Avoid unnecessary `.clone()`.
* Prefer borrowing when practical.
* Do not add dependencies unless needed.
* Keep code simple and idiomatic.

### Logging

* `debug` and above are written to the log file. A log call that can fire repeatedly (per packet, frame, input event, or loop iteration, or at a rate a peer controls) must not use `debug` or higher unthrottled.
* For such a site, pick one:
  * `log::trace!` when the event is expected and the line only helps while actively debugging;
  * `hbb_common::throttled_log!(interval, level, ...)` when it signals a fault that should still show up in a user's log. Use `hbb_common::log_throttle::LogThrottle` directly only when the decision drives more than one log call.

## Tokio Rules

* Assume a Tokio runtime already exists.
* Never create nested runtimes.
* Never call `Runtime::block_on()` inside Tokio / async code.
* Do not hide runtime creation inside helpers or libraries.
* Do not hold locks across `.await`.
* Prefer `.await`, `tokio::spawn`, channels.
* Use `spawn_blocking` or dedicated threads for blocking work.
* Do not use `std::thread::sleep()` in async code.

## Flutter Rust Bridge & Build Patches

* Do **not** run `flutter_rust_bridge_codegen` casually — it requires pinned versions (`flutter_rust_bridge_codegen 1.80.1`, `cargo-expand 1.0.95`).
* Native bridge files (`flutter/lib/generated_bridge.dart`, `flutter/lib/generated_bridge.freezed.dart`, `src/bridge_generated.rs`, `src/bridge_generated.io.rs`) are gitignored local build outputs.
* Preserve the patch anchors expected by `.github/patches/apply_flutter_3.44_source_patches.sh` and `.github/patches/prepare_macos_live.py` (`Cargo.toml` `osx_minimum_system_version = "10.14"`, `flutter/pubspec.yaml` `\nflutter:\n  #`, `flutter/lib/common.dart`, `flutter/lib/common/widgets/dialog.dart`, `flutter/lib/desktop/pages/connection_page.dart`).
* Preserve the `'RustStream Share 2'` version marker checked by `.github/scripts/build-windows-live.py` and the `RustStream/pair/v2` native marker.
* Keep `flutter/lib/desktop/widgets/stream_settings.dart` free of `consts.dart` / `common.dart` / `generated_bridge.dart` imports so `flutter test --no-pub test/stream_settings_test.dart` runs without generated bridge files.

## Editing Hygiene

* Change only what is required; prefer the smallest valid diff.
* Do not refactor unrelated code or make formatting-only changes.
* Keep naming/style consistent with nearby code.

### Imports

* One `use` per crate in Rust. Fold items from the same crate into a single braced block:

  ```rust
  use base::{fs, message_proto::*};
  ```

* Split only when a `#[cfg(...)]` or `pub use` applies differently.

### Comments

* Avoid comments unless they explain a non-obvious reason, constraint, or workaround.
* Never restate what the code does.

### Minimal Diffs & Regression Surface

* Prefer purely additive hooks and feature-specific modules over restructuring shared code.
* Inspect every modified existing file and runtime path before finishing, and report the regression surface explicitly.
* Do not fix unrelated pre-existing bugs in the same change unless they directly block the task.

## Tests

* Dart tests go in `flutter/test/*_test.dart`. Run the bridge-free RustStream suite from `flutter/`:

  ```sh
  flutter test --no-pub test/pair_studio_test.dart test/live_studio_test.dart test/live_voice_test.dart test/live_control_test.dart test/live_chat_test.dart test/live_mac_permissions_test.dart test/stream_settings_test.dart
  ```

* Rust unit tests go in `#[cfg(test)]` modules beside the code. Run `cargo test --locked --release --lib --features "<features>"` (see `README.md` and `docs/manual-pairing.md` for filters such as `pairing::`, `live_mode`, `live_voice::`).
* Keep regression tests focused on user-visible behavior; avoid adding heavy test infrastructure for small fixes.

## Local End-to-End Tests

* Build and test locally on Windows x64 and macOS (Apple Silicon / Intel). Keep GitHub Actions disabled.
* Record the commit, platform, and results; report missing platform coverage explicitly.
* Do not commit real IDs, tokens, or personal credentials.

## Localization (`src/lang/*.rs`)

Each file maps keys to translations:

* `template.rs` is the master list of every key.
* `en.rs` holds only keys whose English display text differs from the key itself.
* Other locale files hold the full key set; untranslated entries use `""`.
* `it.rs` is left with `""` when adding new keys.
* New keys use sentence case (keep acronyms like ID, IP, 2FA uppercase). Append new keys to `template.rs` and every `src/lang/*.rs` file at the end of the list.
* Preserve placeholders (`{}`) and escape sequences (`\n`, `\"`) exactly, and do not translate technical/brand tokens.

## Compliance (AGPL-3.0)

* Retain `LICENCE`, upstream copyright notices (`Copyright © ... Purslane Tech Pte. Ltd.`), and the upstream `RustDesk 1.5.5` attribution link in the About page and `README.md`.
