# Smash's RustDesk fork

This fork adds two fixes for driving a Windows PC from a phone (Smash, 27 Dec 2026).

## 1. Left-right scrolling in Excel

Excel reads sideways scrolling the other way round from most Windows apps, so swiping left moved the sheet right.

- **On the PC (automatic):** when Excel is the window in front, the PC flips left-right scrolling. The list of apps
  is the option `reverse-hscroll-apps` (default `excel.exe`; comma-separated; `none` turns it off).
  Code: `src/platform/phone_fixes.rs`, `foreground_reverses_hscroll` in `src/platform/windows.rs`,
  `src/server/input_service.rs`.
- **On the phone or PC you connect from (per remote PC):** the toolbar toggle "Reverse left-right scroll", for any
  other app that scrolls the wrong way. Code: `src/ui_session_interface.rs` (`reverse-hscroll`).

## 2. Screen sizes that suit a phone

In the phone app's display menu, a Windows PC now offers: **Fit this phone**, **Original size**, **Custom size...**,
**Portrait** sizes and **4:3** sizes, then all sizes. A portrait size turns the PC's screen (rotation), so windows
readjust to it. When the last connection closes, RustDesk puts the PC's own size and rotation back.
Code: `flutter/lib/common/phone_resolution.dart` (tests in `flutter/test/`), `getResolutionMenu` in
`flutter/lib/mobile/pages/remote_page.dart`, `orientation_for` and `change_resolution_directly` (Windows).

## Other changes

- Android app id `com.smashitout.rustdesk` and name "RustDesk Smash", so it installs beside the store RustDesk.
- RustDesk's own update offer is off (`SMASH_FORK` in `src/common.rs`): updates come from SMASH-IT-OUT/rustdesk-releases.

## Building

BuildBot on Blackbox runs `smash\build.ps1` on every push to `master` (low priority). It builds the APK in Docker
(`smash/linux/`) and the EXE on Windows, and writes `out\rustdesk-V1.<n>.apk` and `.exe`.

The APK signing key is made on the first build in `%LOCALAPPDATA%\BuildBotTools\rustdesk\keys`. **Keep it:** a new
key means the next APK will not install over the old one.

Not done yet: the run-once install and the in-app update check from rustdesk-releases (BUILDRULE rules/19).
