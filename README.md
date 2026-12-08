# Phan Anh Khôi — IPA maintenance

The original MilYan.ipa is retained on main. This repository contains a compiled application, not its Swift/Objective-C/Rust source. The rebrand workflow extracts the application into individual files, changes the display name and loose icon/branding PNGs, preserves the executable and libraries, and emits an unsigned IPA plus an extracted tree and SHA-256 manifest. The expanded branch is an editable binary/resource tree, not recovered source code.

GitHub Actions: **Inspect and rebrand IPA** tests the PR revision with read-only repository permissions and emits unsigned packaging artifacts. Only main can publish the expanded resource branch. Signing and signed uploads are disabled in CI, including private repositories. Never upload certificates, passwords or provisioning profiles to this public repository or its artifacts. A separately reviewed private signing environment, verified Apple identity/profile and identity migration are prerequisites; see docs/STATUS.md. A green packaging job is not an installable release.

No login bypass, catalog access changes, playback performance modifications or Rust runtime integration are claimed. Those changes need the actual player implementation and permitted guest media sources. Do not delete Swift libraries based solely on their sizes; doing so can break app startup.

## Runtime boundaries and verification

The custom-build developer metadata and bundled CustomBuildCredits.txt use **Nhà Phát Triển Phạm Anh Khôi**, while retaining original author credits. The compiled UIKit credits screen does not read these resources and remains unchanged. `tools/verify_rebrand.py` validates the real output IPA, image CRCs, original executable/framework integrity, metadata and archive manifest. This is packaging regression testing, not iOS UI or playback testing. No Rust library is injected. Obtain the corresponding MilYan Swift/UIKit source and Xcode project before runtime changes; preserve existing working modules and upstream credits.

## Regression coverage

CI runs Python syntax checks, Bash syntax validation, 18 packaging unit tests and identity/launch auditing and real IPA verification. The verifier rejects removed original resources and unapproved resource modifications. These checks do not execute the iOS app. The compiled app credit screen, button behavior, playback, Rust and device signing remain outside the verified scope until corresponding iOS source and signing assets are available.

## Bundle identity migration

The unsigned derivative now uses `com.phamanhkhoi.music`. This is a chosen identifier, not proof of Apple registration or runtime compatibility. Preserve the compiled Swift scene delegate and executable names. Original author attribution is retained. The local sign script refuses CI, missing review acknowledgement, absent original entitlements and original application-identity mismatch; source-level entitlement and service migration is required before signing or device release. Legacy launch PNGs are replaced; the compiled launch storyboard is unchanged. See docs/STATUS.md for scope.


The read-only `tools/audit_ipa.py ORIGINAL.ipa DERIVATIVE.ipa audit.json` inspects the Mach-O signature structure, launch resources and specific legacy UI string candidates. It does not validate an Apple signature or execute UIKit. The current executable contains no XML/DER entitlement or CMS slots; identity registration and service migration remain unverified. No signed ZIP or iPhone installation is claimed.


## Verified review ZIP

Run `python3 tools/package_release.py MilYan.ipa build/review` with a new output directory. This creates `Phan-Anh-Khoi-unsigned-review.zip` containing the unsigned IPA, original/output SHA-256 manifest, verification and deep dependency inventory, license, status and checksums. It verifies the IPA before packaging and reads back every ZIP member. It does not sign or test iOS behavior. `tools/deep_inspect.py` inventories every packaged file and all arm64 Mach-O dependencies without removing libraries or exposing arbitrary embedded strings.
