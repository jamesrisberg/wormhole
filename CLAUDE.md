# CLAUDE.md

## Project Overview

Wormhole is a native macOS menu bar application with a floating portal window. The built-in portal wraps [Magic Wormhole](https://magic-wormhole.readthedocs.io/en/latest/) for secure file transfers (drag to send, click to enter a receive code). Other portals are user-defined "command portals" that run a shell command on the dropped file. Portals are data in `portals.json`, editable in-app, by hand, or with the bundled `portal` CLI. It is open source (MIT); keep personal paths, domains and identifiers out of code, tests and docs.

## Build Commands

```bash
# Run unit tests (UI tests need a display; skip them)
xcodebuild -project wormhole.xcodeproj -scheme wormhole -destination 'platform=macOS' -only-testing:wormholeTests test
```

Other build commands: README "Build from source" and `.github/workflows/ci.yml`.

## Architecture

Folders are Xcode synchronized groups, so new files in a folder join its target automatically. HUDKit is a local Swift package at `../hudkit` (linked into the app target only). `PortalCore/` is compiled into both the app and the `portal` CLI. Layout: README "Build from source"; design records and release process: `docs/` (index in `docs/README.md`).

On launch the GUI loads `~/Library/Application Support/Wormhole/portals.json`, watches it for external edits, silently symlinks `~/.local/bin/portal` if that name is free, and starts the MacHUD socket. If the file cannot be read (e.g. a newer version) the app never saves over it. When hosting unit tests, `applicationDidFinishLaunching` returns early and does none of this.

### MacHUD contract

`PortalHUDController` (`wormhole/PortalHUD.swift`) implements it; verbs, settings and the `nc -U` recipe are in `docs/CONTRACT.md`. Use `WORMHOLE_HOME`, `WORMHOLE_SOCKET`, `WORMHOLE_NO_HOTKEYS`, and `HUD_NO_ANNOUNCE=1` to run an isolated debug build without touching live UserDefaults, `portals.json`, `menubar.json`, or `~/.local/bin/portal`.

### Wormhole Code Validation

Receive codes are interpolated into a `/bin/zsh -c` command, so they must match pattern `^\d+-[a-z]+-[a-z]+$` (e.g., `7-guitarist-revenge`). This prevents shell injection.

## Releases

Release zips go to GitHub Releases, not git. The Sparkle appcast source is `releases/appcast.xml` (feed URL: `SUFeedURL` in `wormhole/Info.plist`); process in `docs/RELEASING.md`.

## Development Notes

- Launching with the `--show-portal` argument opens the portal window
  shortly after launch, independent of the global hotkey — used by
  `scripts/ax-move-test.sh` for automation.
- Sound effects are `.wav` files in the bundle; every one must be CC0 or CC BY and credited in README "Attributions" (no non-commercial licenses).
- The app is not sandboxed and its entitlements file is intentionally empty; add entitlements only with a concrete need.
- Deployment target is macOS 14.6 for every target.
- Debug logging uses emoji prefixes (🔄 state changes, ❌ errors, ✅ success)
