# Changelog

<p>
  <a href="./CHANGELOG.md"><img src="https://img.shields.io/badge/Language-English-6E63D6?style=flat-square" alt="English" /></a>
  <a href="./CHANGELOG.zh-CN.md"><img src="https://img.shields.io/badge/%E8%AF%AD%E8%A8%80-%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-292827?style=flat-square" alt="简体中文" /></a>
  &nbsp;·&nbsp;
  <a href="./README.md">Back to README</a>
</p>

All notable changes to **NonStopWork** are documented in this file.

---

## [1.6.0] - 2026-12-05

### Changed
- Replaced manual backlight dimming with native display standby (`pmset displaysleepnow`) on lid close, letting macOS manage display brightness and auto-brightness directly.
- Added display wake requests via `IOPMAssertionDeclareUserActivity` upon lid open, with automatic retry if a standby command finishes after opening.
- Preserved both display toggle preferences on upgrade while discarding legacy saved brightness values.
- Updated screenshots and refined the product page footer download button sizing.

## [1.5.0] - 2026-12-04

### Added
- Added **Sleep external displays on lid close** option when external monitors are connected (available in both Settings and the menu bar right-click menu).
- Added drag-to-install macOS DMG packaging (`Scripts/build-dmg.sh`) and versioned COS product page asset generation (`Scripts/build-cos-site.py`).
- Added native menu bar screenshot and lid-sleep explanation on the product page.

## [1.4.3] - 2026-12-04

### Changed
- Adopted the new aperture app icon (`Brand/AppIcon.svg`) and PingFang SC wordmark (`Brand/NonStopWork.svg`).
- Moved compatibility details next to the primary download section on the product page.

## [1.4.2] - 2026-12-04

### Changed
- Displayed `--:--:--` for both timers whenever **Keep Mac awake** is turned off.
- Removed the redundant header status text from the Settings window.

## [1.4.1] - 2026-12-04

### Changed
- Simplified the app mark and rebuilt the product page around a reflective MacBook Pro hero photograph.

## [1.4.0] - 2026-12-04

### Added
- Introduced a refreshed visual identity and dedicated Settings window styling (`SettingsAppearance.swift`).
- Added the initial product website (`Website/` and `Scripts/build-site.sh`).

## [1.3.0] - 2026-12-04

### Added
- Added system sleep history tracking (`SystemSleepHistory.swift`) to flag **Interrupted by sleep** under timers whenever system sleep occurred during a recorded period.
- Showed dashes (`--:--:--`) when both switches are off.

## [1.2.1] - 2026-12-04

### Fixed
- Kept native macOS switches responsive during asynchronous power and display brightness state changes.

## [1.2.0] - 2026-12-04

### Added
- Added **Since last enabled** and **Last screen-off duration** live timers (`ScreenOffTimer.swift`).
- Added custom menu bar status icon rendering (`StatusIcon.swift`) with active (`∞`) and inactive states.

## [1.1.0] - 2026-12-04

### Added
- Implemented one-time per-account authorization (`SleepAuthorization.swift`) via a scoped `sudoers.d` rule restricted to the two `pmset -a disablesleep` commands.
- Added unit tests for authorization rules (`AuthorizationTests.swift`).

## [1.0.0] - 2026-12-04

### Added
- Initial release of **NonStopWork**, a native macOS 13+ menu bar app written in Swift.
- Prevented system sleep with `pmset -a disablesleep 1` and `caffeinate -i -w`.
- Added lid-close display control, Settings window, menu bar controls, English & Simplified Chinese localization, universal app build script, and unit tests.
