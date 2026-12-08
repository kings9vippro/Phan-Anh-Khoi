# Native app device and simulator evidence

The new source release has its own identity `com.phamanhkhoi.player`, version **1.0.0 (1)**. Repackaging the retained IPA or passing static checks does not verify the new app. No screenshot was attached in this rebuild turn; the named title/avatar/account-row defects were treated as the bug report, never as asset sources.

## Required record for each device run

- Tester: **not recorded**
- Date/time and commit SHA: **not recorded**
- iPhone model: **not available**
- iOS version: **not recorded**
- App version/build and installed bundle ID: **not recorded on device**
- Signing identity/profile validation: **not performed**
- Original permitted test-audio file and SHA-256: **not recorded**
- Audio route/headphone model and system-volume position: **not recorded**
- Simulator model/runtime and Xcode version, if used: record separately in CI; a simulator run is not an iPhone run.

| Milestone | Exact device steps | Evidence/link | Result | Next action |
|---|---|---|---|---|
| Launch and original identity | Install a privately signed build; cold launch twice; verify Phan Anh Khôi, original artwork, 1.0.0 (1), and absence of old account branding | None | Not started — not run on iPhone | Supply an authorized device/build and record model/iOS |
| Tabs, search, profile, touch | Tap Library, Search, Profile and back; search a known track; dismiss keyboard; open settings and acknowledgments; verify every visible control works or explains why disabled | None | Not started — not run on iPhone | Record taps, VoiceOver labels and at least 44pt targets |
| Import and corruption handling | Import a permitted WAV/M4A/MP3 from Files; import a corrupt audio file and an unavailable provider file; inspect understandable error and intact existing library | None | Not started — not run on iPhone | Record file hashes, formats and results |
| Local playback and mini/full player | Tap imported track, open full player from mini-player, pause/resume, dismiss; state/title/play button must agree in both views | None | Not started — not run on iPhone | Record actual playback and state transitions |
| Queue, next/previous, seek | Import two permitted tracks; play each queue item; test next/previous/end-of-queue; seek to 25%, 50% and near end; confirm elapsed time and audio | None | Not started — not run on iPhone | Record boundary behavior and seek tolerance |
| App-only gain 0/50/100 | Fix iPhone volume and audio route; play the same file at app volume 0%, 50%, 100%; verify silence/attenuation/faithful full gain and unchanged iPhone volume at every setting | None | Not started — not run on iPhone | Record measured output if equipment exists; never infer from UI values |
| Background/lock screen | Start audio, lock screen for at least one minute, pause/resume and seek from lock screen, return to app; compare one authoritative state | None | Not started — not run on iPhone | Record audible continuity and remote-command results |
| Interruption/resumption | While playing, trigger a real call/alarm/interruption; end it; verify allowed resumption. Repeat while manually paused and verify no unexpected auto-play | None | Not started — not run on iPhone | Record interruption source and both outcomes |
| Route changes | Disconnect headphones while playing; verify pause; change between permitted audio routes and confirm state | None | Not started — not run on iPhone | Record routes and actual audio behavior |
| Relaunch/restore | Seek mid-track, pause, terminate app, relaunch; verify library, queue and position restored paused; corrupt/missing library files fail gracefully | None | Not started — not run on iPhone | Record restored state and unavailable-file error |
| Storage/cache bound | Import files near the documented storage limit, then exceed it; verify rejection/error without losing existing tracks; verify no unbounded decoded artwork/cache growth | None | Not started — not run on iPhone | Record actual byte totals and retained library |
| Accessibility | Enable Reduce Transparency, Reduce Motion and VoiceOver; verify solid surfaces, minimal transitions, tab/navigation announcements, sliders and controls | None | Not started — not run on iPhone | Capture permitted screenshots and accessibility observations |
| CPU/RAM/UI frame drops/audio dropouts | Profile the same build, device, file, route, volume, duration and foreground/background conditions; retain Instruments trace and sampling configuration | No measurements | Blocked — not measured | Supply device, Instruments and repeatable baseline; report no numbers until measured |

## Automated simulator scope

`PhanAnhKhoiUITests` exercises the native app through visible accessibility controls. Its `--uitest-fixture` DEBUG path generates original test WAV data and uses the normal import pipeline; it is not production catalog data. The tests do not prove physical speaker level, unchanged hardware volume, Bluetooth/headphone routing, calls, background power use, or app installation on an iPhone. Successful CI result bundles and exact command/commit belong in `docs/STATUS.md`.

## Signing boundary

Keep private keys, P12 passwords, provisioning profiles, device identifiers and signed packages out of public GitHub and Actions. ESign on the user's iPhone is not accessible from the Cloud workspace. Public CI may build/test an unsigned app, but must not claim a signed/installable release. Validate a privately signed output and download its private ZIP before describing it as delivered.
