# Phan Anh Khôi — source rebuild status

Baseline: main `fa6505b19c20d3b16f715eb097333426b4622af910cb44cea3b61237ec7194c8`.
Branch: `source/native-music-rebuild`. Prior binary-maintenance work remains on its separate branch/PR. Historical main status is preserved in [LEGACY_STATUS.md](LEGACY_STATUS.md).

Statuses: **Not started**, **Implemented**, **CI verified**, **Device verified**, **Blocked**. “Implemented” means code exists, not that it has run on iOS.

| milestone | code/files | exact validation command or device steps | evidence/link | result | next action |
|---|---|---|---|---|---|
| Phase 1: checkout/source audit | Git history, README, retained IPA, LICENSE | `git fetch origin`; `git log --all --oneline -15`; `git status --porcelain`; `rg --files -g '*.swift' -g '*.pbxproj' -g '*.rs'`; `sha256sum MilYan.ipa` | Baseline SHA above; original hash `b63a24b135e9f7f32af38573619b3814bf17bf1eee5493dd5db2a382b57426fd` | Implemented — clean baseline; no original Swift/Xcode/Rust source; hash unchanged (exit 0); no applicable AGENTS.md found | Build original Swift app, independent identity/assets |
| Phase 1: legacy CI interpretation | Existing `.github/workflows/ipa.yml` | Read job 147490293406 log and run artifacts listing | [run 48070086752](https://github.com/kings9vippro/Phan-Anh-Khoi/actions/runs/48070086752); unsigned artifact 16170449988, expanded 16171487403 | CI verified **packaging only** — 12 tests, 13 images, ZIP checks; signing/upload signed skipped. No UI/audio/device evidence | Keep legacy output out of new build |
| Phase 1: license and rebuild decision | LICENSE, `ios/NOTICE.md` | Inspect GPL-3.0 license and actual available source/resources | Root GPL license unchanged; no verified original app source available | Implemented — new original source under repo GPL-3.0; no proprietary resource reuse or binary wrapping | Maintain license notice in acknowledgments |
| Phase 2: SwiftUI screens/accessibility | UI workstream in progress | Xcode build + UI tests (commands recorded after integration) | Actual delegated UI agent, separate audio and independent QA agents | Not started — implementation underway | Integrate and run build/tests |
| Phase 3: native local player | Audio/storage workstream in progress | Unit/integration/UI tests (commands recorded after integration) | Native AVAudioPlayer plan; one PlayerStore; no streaming, DSP or Rust | Not started — implementation underway | Integrate and run tests |
| Signing / physical device | No signing assets in new target or public CI | `uname -s`; `command -v swift`; `command -v xcodebuild`; environment bindings check | Current machine Linux; no Swift/Xcode; no configured signing secrets. ESign on user's device is not connected | Blocked — signing and physical-device tests not run | Authorized private Apple signing environment and iPhone needed |

Checkpoint P1: audit complete; rebuilding from original Swift source starts immediately. No screenshot file is attached to this turn; the named title/avatar/account-row defects are treated as the bug report, never as assets. UI, audio and independent QA are real delegated workstreams. No CPU/RAM/FPS/dropout measurements have been taken.
