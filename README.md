# Phan Anh Khôi

An original SwiftUI iOS music app for user-imported audio from Files. No account, service login, streaming bypass, third-party SDK, legacy binary wrapper or Rust audio path is included. The new source target is `ios/PhanAnhKhoi.xcodeproj`, scheme **PhanAnhKhoi**, bundle ID `com.phamanhkhoi.player`, iOS 17+, version 1.0.0 (1).

Open the project in Xcode 16 or later. Import an audio file from Home, Library or Search, tap a track, and use the shared mini-player/full player. Profile has local settings and acknowledgments, no dead account control. The player uses native AVAudioPlayer; its gain slider changes app audio only, independently of system volume. Imported originals stay in the sandbox, subject to a 512 MiB storage cap. They are not a disposable cache; deleting a track is an explicit user action. No network/artwork cache is needed for this local-only release.

```sh
python3 tools/generate_xcode_project.py
python3 tools/verify_source_app.py
xcodebuild -project ios/PhanAnhKhoi.xcodeproj -scheme PhanAnhKhoi -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build/Release CODE_SIGNING_ALLOWED=NO build
xcodebuild -project ios/PhanAnhKhoi.xcodeproj -scheme PhanAnhKhoi -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO test
```

Use an installed simulator name or UDID from `xcrun simctl list devices available`. The project generator uses Python's standard library; no dependency manager is required. Regenerate after adding Swift files. Original icon source is `tools/generate_app_icon.py`; app artwork uses native vector shapes, not the legacy IPA or a screenshot.

[STATUS](docs/STATUS.md) separates implementation, CI, simulator and physical iPhone evidence. [Device tests](docs/DEVICE_TESTS.md) must be completed on real hardware before stability claims. Public CI builds and tests the new source, uploads unsigned outputs and test evidence only, and never imports signing assets. A private Apple signing environment, registered identity/profile and actual device tests are still required. ESign on an unconnected personal phone is not a signing environment this agent can verify.

The root GPL-3.0 LICENSE applies to new source; it is bundled in acknowledgments. [NOTICE](ios/NOTICE.md) documents the independent implementation. Historical `MilYan.ipa` remains unchanged, SHA-256 `b63a24b135e9f7f32af38573619b3814bf17bf1eee5493dd5db2a382b57426fd`. Its packaging tools are retained for history, not used to build this app. [Legacy status](docs/LEGACY_STATUS.md) and [Actions 48070086752](https://github.com/kings9vippro/Phan-Anh-Khoi/actions/runs/48070086752) describe unsigned repackaging, not UI/audio runtime tests. The legacy workflow is manual input-integrity checking only.
