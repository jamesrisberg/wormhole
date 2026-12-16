# Wormhole's MacHUD contract

Wormhole implements the MacHUD contract through HUDKit (see HUDKit's README).
MacHUD reads `wormhole.app/Contents/Resources/machud.json` without launching the
app and talks to the running app over a Unix socket. The implementation is
`PortalHUDController` in [`wormhole/PortalHUD.swift`](../wormhole/PortalHUD.swift).

- Manifest: [`wormhole/machud.json`](../wormhole/machud.json): app `JER.wormhole`,
  socket `wormhole`, one panel `portal` (title "Portal", symbol `circle.dotted`,
  default 220x220, compact 72x72, capability `acceptsFileDrop`, verbs `show`,
  `hide`, `toggle`, `frame`, `mode`, `select-set`, `send`, `drop`, `kind: windowed`),
  and `commands` (`toggle` with default shortcut `⌃⌥P`, `select-set` with `input`).
  No app-specific `settings.json`; `settings schema` serves `menuBar.consumed`
  provided by `HUDStatusItemPolicy`.
- Kind: **windowed**. The portal is an ordinary movable, resizable window that
  keeps its frame between launches; it is not a hover panel and does not slide out
  of the dock (`panel show` ignores `from=`/`anchor=`).
- Modes: `full` is the portal window. `parked` slides it off the nearest screen
  edge (or the `edge=` MacHUD asks for) leaving a 12 pt sliver (or `peek=`).
  `compact` shrinks it to a 72 pt button showing the selected portal, which still
  accepts file drops. `show` on a parked portal restores `full`; `hide` always
  returns to `full` first, so the next show is normal. Only the resting full-mode
  frame is saved.
- Socket: `~/Library/Application Support/MacHUD/sockets/wormhole.sock` (0600), one
  JSON object per line: `{"command": "...", "args": {...}}` in, `{"ok": true, ...}`
  or `{"ok": false, "error": "..."}` out.
- CLI: Wormhole has no socket CLI; drive the socket with `nc -U`. Its `portal`
  CLI edits `portals.json` (portals and sets), not the running app; see the
  README and [portal-cli-design.md](portal-cli-design.md).

```sh
S=~/Library/Application\ Support/MacHUD/sockets/wormhole.sock
echo '{"command":"hello"}' | nc -U "$S"
echo '{"command":"panel","args":{"action":"mode","id":"portal","mode":"parked","edge":"right"}}' | nc -U "$S"
echo '{"command":"action","args":{"name":"send","path":"~/report.pdf"}}' | nc -U "$S"
```

## Verbs

| Command | Args | Result |
|---|---|---|
| `hello` | | `{app, name, hudkit, version, panels, verbs, statusItem?, hotkeys?}`: `hudkit` is the contract version, `version` the app's (`MARKETING_VERSION`); `verbs` includes `menu` and `menu-invoke`; `statusItem` reports menu bar consolidation state; `hotkeys` reports shortcut handoff state when `HUDCommandHotKeys` is attached |
| `state` | | `{panels: [{id: "portal", visible, mode, badge, status}], hotkeys?}`: `badge` is `"1"` while a transfer is pending or running; `status` is e.g. `idle, set default`, `waiting for peer`, `sending 42%`, `done`, `failed: …` |
| `subscribe` | | acknowledged, then `{"event": "state", ...}` on panel changes and `{"event": "hotkeys", ...}` on shortcut handoff changes |
| `panel show` / `hide` / `toggle` | `id=portal` | show or hide the portal window; `{visible, mode}` |
| `panel frame` | `id=portal x= y= w= h=` | set the window frame (AppKit screen coordinates, positive size); while parked it becomes the frame to return to |
| `panel mode` | `id=portal mode=full\|compact\|parked`, `edge=` and `peek=` (optional, for `parked`) | see Modes; `{visible, mode}` |
| `settings get` | `key=` (optional) | `{settings: {activeSet, sets, menuBar.consumed}}`; `sets` is read-only |
| `settings set` | `activeSet=<set>`, `menuBar.consumed=<bool>` | switches the base set or menu bar consolidation opt-out; unknown keys are rejected |
| `settings schema` | | `{schema}` listing `menuBar.consumed` (provided by `HUDStatusItemPolicy`) |
| `menu` | | `{items: [...]}` serialized status bar menu for MacHUD menu bar consolidation |
| `menu-invoke` | `id=<path>` `title=` (optional) | invokes the named status menu item on the main thread |
| `action select-set` | `set=<name or id>` (or `action select-set name=<set>`) | switch the base set; `{activeSet}` |
| `action send` | `path=<file>` (`~` expanded) | shows the portal and starts a Wormhole send; replies `{code}` once the code is known, `{code: null, status: "pending"}` after 30 s, or an error (`busy`, no such file, send failed) |
| `action drop` | `paths=<HUDDrop.encode>` | accepts a file dropped on Wormhole's MacHUD dock button (`acceptsFileDrop`), shows the portal, and dispatches the first file to the active portal (Wormhole send or command portal); replies `{path, portal}` once accepted, or an error (`drop needs paths=`, `no such file`, `busy`) |
| `quit` | | replies, then quits |

## Settings

| Key | Type | Default | Stored as |
|---|---|---|---|
| `activeSet` | set name or id | `default` | UserDefaults `activeSetID` (or `<WORMHOLE_HOME>/preferences.json` when isolated) |
| `menuBar.consumed` | bool | `true` | `<home>/menubar.json` (via `HUDStatusItemPolicy.Store.home`) |

Shortcut registration (`⌃⌥P` by default) is declared in `machud.json` `commands` and managed by `HUDCommandHotKeys` (hosted by MacHUD when running, standalone fallback otherwise). Menu bar visibility is managed by `HUDStatusItemPolicy`, hiding Wormhole's status item while MacHUD hosts menus unless `menuBar.consumed` is `false`.

In normal runs, app preferences live in UserDefaults (`JER.wormhole`), `menuBar.consumed` lives in `~/Library/Application Support/Wormhole/menubar.json`, and portals and sets live in `~/Library/Application Support/Wormhole/portals.json`.

## Environment

- `WORMHOLE_HOME` redirects Wormhole's data directory (`portals.json`, `preferences.json`, and `menubar.json`, honoured by both the app and the `portal` CLI), isolates preferences and window frame persistence from `UserDefaults.standard`, skips Sparkle update checks and the first-launch wizard, and skips updating `~/.local/bin/portal`.
- `WORMHOLE_SOCKET` overrides the socket name (and skips Sparkle update checks and updating `~/.local/bin/portal`).
- `WORMHOLE_NO_HOTKEYS` disables standalone global shortcut registration.
- When it is the unit-test host (`XCTestConfigurationFilePath` set) it skips every launch side effect.

## Launch flags

| Flag | Effect |
|---|---|
| `--show-portal` | open the portal window 0.5 s after launch (used by `scripts/ax-move-test.sh`) |

There is no `--snapshot`.
