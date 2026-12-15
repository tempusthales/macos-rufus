# macos-rufus Swift app (scaffold)

Native SwiftUI front-end and privileged helper for [macos-rufus](../README.md).
The Python CLI/GUI (`rufus.py`, `gui.py`, `rufus_worker.py`) is unchanged.

This pass is a **working scaffold**, not polish: local `.iso` / `.img` only, core
logic under test, SMAppService + XPC helper sketched for real hardware validation
on a Mac.

## Layout

| Path | Role |
|------|------|
| `Package.swift` + `Sources/RufusCore` | Portable engine: plist parsing, safety checks, FAT32 math, write plan, progress protocol |
| `Tests/RufusCoreTests` | Hardware-free unit tests (`swift test`) |
| `Apps/MacosRufus` | SwiftUI app (disk picker, image picker, options, progress) |
| `Apps/RufusHelper` | Privileged helper — validates disks itself, then writes |
| `Apps/Shared` | Shared XPC protocol header |
| `project.yml` | XcodeGen project (app + helper); generate on a Mac |

## Requirements

- macOS 13+ to build/run the app and helper (Xcode 15+; developed against modern
  Xcode / Swift 5.9+)
- Swift 5.9+ toolchain to run `swift test` (Linux or macOS)
- Homebrew `wimlib` on the Mac when flashing Windows ISOs whose `install.wim`
  exceeds the FAT32 file limit: `brew install wimlib`
- Gilbert’s Apple Developer ID for signing / notarization (placeholders below)

## Run package tests (no disks, no macOS UI)

```bash
cd swift
swift test
```

These tests use XML plist fixtures and synthetic image bytes only. They must
never open `/dev/disk*`.

## Build the app on a Mac

1. Install [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
2. Fill in **SIGNING PLACEHOLDERS** (search the tree for `YOUR_TEAM_ID` and
   `com.example.macos-rufus`):
   - `Apps/MacosRufus/MacosRufusApp.swift` → `SigningPlaceholders`
   - `Apps/RufusHelper/HelperIdentity.swift`
   - `Apps/*/Resources/Info.plist`, entitlements, LaunchDaemon plist
   - `project.yml` → `DEVELOPMENT_TEAM` / bundle IDs
3. Generate and open the project:

```bash
cd swift
xcodegen generate   # re-run after pulling project.yml changes
open MacosRufus.xcodeproj
```

Both **MacosRufus** and **RufusHelper** depend on the local `RufusCore` package product.

4. Build & run the **MacosRufus** scheme (unsigned is fine for local smoke tests:
   `xcodebuild -scheme MacosRufus CODE_SIGNING_ALLOWED=NO`).
5. Confirm the app bundle layout (required for `SMAppService`):

```text
MacosRufus.app/
  Contents/
    MacOS/
      MacosRufus                          # app binary
      RufusHelper                         # helper tool (Copy Files → Executables)
    Library/
      LaunchDaemons/
        com.example.macos-rufus.helper.plist   # Copy Files → Wrapper / Contents/Library/LaunchDaemons
    Info.plist
```

   - `SMAppService.daemon(plistName:)` uses the **filename only**:
     `com.example.macos-rufus.helper.plist` (see `SigningPlaceholders.helperLaunchDaemonPlistName`).
   - That plist’s `BundleProgram` is `Contents/MacOS/RufusHelper`, matching where
     the helper binary is embedded.
6. On first flash, click **Register helper** so `SMAppService` installs the
   LaunchDaemon (System Settings may prompt).

### Helper model

- App is unprivileged; writes go through **RufusHelper** over **XPC**.
- Helper is registered with **SMAppService** (LaunchDaemon), not `sudo` /
  `osascript`. `project.yml` copies the launchd plist into
  `Contents/Library/LaunchDaemons/` via a Copy Files (wrapper) build phase.
- Before any erase/write, the helper:
  1. Re-lists `diskutil list -plist external physical`
  2. Re-reads `diskutil info -plist` for the claimed BSD name
  3. Resolves the boot whole disk from `diskutil info -plist /`
  4. Matches **BSD name + device node + size + media name + DiskUUID** (not
     node alone — fixes the upstream worker trust issue)
  5. Rejects internal, non-physical, non-whole, boot, or too-small disks
- UI asks for a typed BSD-name confirmation on large (≥ 64 GiB) or non-removable
  external disks.

## Intentional fixes vs upstream Python

| Issue | Upstream | Swift |
|-------|----------|-------|
| Worker trusts `disk_node` from JSON as root | `rufus_worker.py` ~L106 | Helper re-validates identity |
| Windows path skips capacity check | `rufus.py` CLI | UI + helper both check `imageSize ≤ disk.totalSize` |
| `FAT32_LIMIT = 4 GiB` exact | split only if `size > 4 GiB` | Max file size = **4 GiB − 1**; split when larger |

## What still needs testing on real hardware

- [ ] SMAppService registration + approval UX on a fresh Mac
- [ ] XPC from notarized / Developer ID–signed app ↔ helper
- [ ] Linux hybrid ISO DD write + optional verify on a spare USB
- [ ] Linux file-copy (MBR/GPT) path
- [ ] Windows ISO FAT32+MBR, bootsect/VBR, file copy
- [ ] `install.wim` > 4 GiB − 1 with `wimlib-imagex` split
- [ ] Solid LZMS WIM fallback (wimlib exit **68** → export LZX → split)
- [ ] Missing wimlib messaging (`brew install wimlib`)
- [ ] Strong confirmation path for Thunderbolt / large external disks
- [ ] Bundle contains `Contents/Library/LaunchDaemons/com.example.macos-rufus.helper.plist`
      and `Contents/MacOS/RufusHelper` after a clean `xcodegen generate` + build

## Out of scope (this pass)

- **ISO downloading** (upstream GUI uses Playwright for Windows ISOs) — leave
  as TODO in the UI
- Polished visual design / localization
- Replacing or removing the Python tool

## Decisions for Gilbert

1. Final bundle IDs and Team ID (replace every `com.example…` / `YOUR_TEAM_ID`).
2. Whether the helper stays a LaunchDaemon (`SMAppService.daemon`) or should be
   an agent — daemon is assumed here for root disk I/O.
3. Code-signing strategy for the helper’s `SMAuthorizedClients` requirement
   string once the Team ID is known.
4. When to propose this tree upstream to `yaviral17/macos-rufus` (after Mac QA).
