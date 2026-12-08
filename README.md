# Phan Anh Khôi — IPA maintenance

The original MilYan.ipa is retained on main. This repository contains a compiled application, not its Swift/Objective-C/Rust source. The rebrand workflow extracts the application into individual files, changes the display name and loose icon/branding PNGs, preserves the executable and libraries, and emits an unsigned IPA plus an extracted tree and SHA-256 manifest. The expanded branch is an editable binary/resource tree, not recovered source code.

GitHub Actions: run **Inspect and rebrand IPA**. Signed export is conditional on valid Apple signing assets and compatible entitlements. For privacy, signing is enabled only in a private repository. Configure IOS_P12_BASE64, IOS_P12_PASSWORD, IOS_PROFILE_BASE64 and IOS_SIGNING_IDENTITY in Actions secrets. No credentials are stored in source.

No login bypass, catalog access changes, playback performance modifications or Rust runtime integration are claimed. Those changes need the actual player implementation and permitted guest media sources. Do not delete Swift libraries based solely on their sizes; doing so can break app startup.

## Runtime boundaries and verification

The custom-build developer metadata and bundled CustomBuildCredits.txt use **Nhà Phát Triển Phạm Anh Khôi**, while retaining original author credits. The compiled UIKit credits screen does not read these resources and remains unchanged. `tools/verify_rebrand.py` validates the real output IPA, image CRCs, original executable/framework integrity, metadata and archive manifest. This is packaging regression testing, not iOS UI or playback testing. No Rust library is injected. Obtain the corresponding MilYan Swift/UIKit source and Xcode project before runtime changes; preserve existing working modules and upstream credits.

## Regression coverage

CI runs Python syntax checks, Bash syntax validation, 12 packaging unit tests and real IPA verification. The verifier rejects removed original resources and unapproved resource modifications. These checks do not execute the iOS app. The compiled app credit screen, button behavior, playback, Rust and device signing remain outside the verified scope until corresponding iOS source and signing assets are available.

## Bundle identity migration

The unsigned derivative now uses `com.phamanhkhoi.music`. This is a chosen identifier, not proof of Apple registration or runtime compatibility. Preserve the compiled Swift scene delegate and executable names. Original author attribution is retained. The existing sign script intentionally stops on original application-identity mismatch; source-level entitlement and service migration is required before signing or device release. Legacy launch PNGs are replaced; the compiled launch storyboard is unchanged. See docs/STATUS.md for scope.
