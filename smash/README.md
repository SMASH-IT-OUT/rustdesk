# Smash's RustDesk fork

This fork adds fixes for driving a Windows PC from a phone (Smash, 27 Dec 2026).

## 1. Scrolling the PC from the phone, up-down and left-right

What was wrong (found 29 Dec 2026): the phone app could only scroll the PC up and down (three fingers). It sent no
left-right scroll at all. A two-finger swipe never reached the PC: it moved the phone's own picture of the PC.

Table 1: touch gestures on the phone

| Gesture | What it does |
|---|---|
| Three-finger swipe, any direction | Scrolls the PC up-down or left-right. The page follows your fingers. |
| Two-finger swipe or pinch | Moves or zooms the phone's picture of the PC. The PC does not scroll. |
| Two-finger swipe with **Lock canvas** on (display menu) | Scrolls the PC, like three fingers. The picture stays put. |

- **If left-right goes the wrong way for you:** turn on the toolbar toggle "Reverse left-right scroll". It is kept
  per remote PC and works from the phone and from a PC. Code: `src/ui_session_interface.rs` (`reverse-hscroll`).
- **One app only:** the PC can flip left-right scrolling while a named app is in front. Set the option
  `reverse-hscroll-apps` on that PC, for example `excel.exe` (comma-separated). It is empty by default: the first
  version flipped Excel on a guess that was never tested. Code: `src/platform/phone_fixes.rs`,
  `foreground_reverses_hscroll` in `src/platform/windows.rs`, `src/server/input_service.rs`.
- Code for the gestures: `flutter/lib/common/touch_scroll.dart` (tests in `flutter/test/`),
  `_scrollPeerByTouch` in `flutter/lib/common/widgets/remote_input.dart`.

## 2. Screen sizes that suit a phone

In the phone app's display menu, a Windows PC now offers: **Fit this phone**, **Original size**, **Custom size...**,
**Portrait** sizes and **4:3** sizes, then all sizes. A portrait size turns the PC's screen (rotation), so windows
readjust to it. When the last connection closes, RustDesk puts the PC's own size and rotation back.
Code: `flutter/lib/common/phone_resolution.dart` (tests in `flutter/test/`), `getResolutionMenu` in
`flutter/lib/mobile/pages/remote_page.dart`, `orientation_for` and `change_resolution_directly` (Windows).

## 3. Shortcuts that connect straight to one PC

RustDesk already had this; the fork only makes the shortcut easier to find and keeps it up to date.

- **On a Windows PC:** in RustDesk's list of PCs (Recent, Favorites or Address book), open the menu on a PC's card
  (the three dots, or right-click) and choose **Create desktop shortcut**. A shortcut appears on the desktop, named
  by the PC's alias or host name and its ID, such as `Office PC (123456789)`. Double-click it to connect. If you
  saved the password for that PC, it connects with no questions. The shortcut starts the installed copy
  (`%LOCALAPPDATA%\Programs\RustDesk Smash\rustdesk.exe --connect <id>`), so it uses the newest build.
- **By hand, anywhere on Windows:** make your own shortcut to `rustdesk.exe --connect <id>`.
- **A link (PC or phone):** `rustdesk://<id>` opens RustDesk and connects to that PC. On the phone, save the link
  as a bookmark or a home-screen shortcut in the browser. If the store RustDesk is also installed, Android asks
  which app to open.

Code: `create_shortcut` in `src/platform/windows.rs`, `connect_shortcut_name` and `connect_shortcut_target` in
`src/platform/phone_fixes.rs`.

## Other changes

- Android app id `com.smashitout.rustdesk` and name "RustDesk Smash", so it installs beside the store RustDesk.

## Building

BuildBot on Blackbox runs `smash\build.ps1` on every push to `master` (low priority). It builds the APK in Docker
(`smash/linux/`) and the EXE on Windows, and writes `out\rustdesk-V1.<n>.apk` and `.exe`.

The APK signing key is made on the first build in `%LOCALAPPDATA%\BuildBotTools\rustdesk\keys`. **Keep it:** a new
key means the next APK will not install over the old one.

## Installs and updates itself (BUILDRULE rules/19)

- **Run once from anywhere (Windows):** the downloaded `rustdesk-V1.<n>.exe` copies itself to
  `%LOCALAPPDATA%\Programs\RustDesk Smash\rustdesk.exe`, adds Start menu and desktop shortcuts "RustDesk Smash",
  starts that copy and closes. No admin rights. Running it again is harmless; a newer download replaces the installed
  copy. `--portable-here` runs a download where it is. Code: `libs/portable/src/smash_install.rs`.
- **Updates:** at start and every 4 hours the app asks SMASH-IT-OUT/rustdesk-releases for a newer build. The card
  "Update available (V1.<n>)" appears. On Windows, Update downloads the EXE, checks its SHA-256, swaps it in (the old
  one kept as `.old`) and restarts. On the phone, Download opens the APK in the browser. Code: `src/smash_update.rs`,
  `flutter/lib/common/smash_update.dart`.
- **Token:** BuildBot bakes in a read-only token (`APP_UPDATE_TOKEN`) and the build number (`SMASH_BUILD_NUMBER`).
  A token typed in Settings > About > Update token wins. A build without a build number never offers updates.
- Upstream's update check and auto-updater are off (`SMASH_FORK` in `src/common.rs`).
