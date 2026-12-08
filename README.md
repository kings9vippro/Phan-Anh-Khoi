# Phan Anh Khôi — IPA maintenance

The original MilYan.ipa is retained on main. This repository contains a compiled application, not its Swift/Objective-C/Rust source. The rebrand workflow extracts the application into individual files, changes the display name and loose icon/branding PNGs, preserves the executable and libraries, and emits an unsigned IPA plus an extracted tree and SHA-256 manifest. The expanded branch is an editable binary/resource tree, not recovered source code.

GitHub Actions: run **Inspect and rebrand IPA**. Signed export is conditional on valid Apple signing assets and compatible entitlements. For privacy, signing is enabled only in a private repository. Configure IOS_P12_BASE64, IOS_P12_PASSWORD, IOS_PROFILE_BASE64 and IOS_SIGNING_IDENTITY in Actions secrets. No credentials are stored in source.

No login bypass, catalog access changes, playback performance modifications or Rust runtime integration are claimed. Those changes need the actual player implementation and permitted guest media sources. Do not delete Swift libraries based solely on their sizes; doing so can break app startup.
