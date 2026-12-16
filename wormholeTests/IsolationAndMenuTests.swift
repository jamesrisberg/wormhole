import AppKit
import Foundation
import HUDKit
import Testing
@testable import wormhole

struct IsolationAndMenuTests {
    private func makeTempDir(_ prefix: String = "wormhole-iso-test") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - WORMHOLE_HOME environment resolution

    @Test func environmentResolvesHomeSocketAndHotKeys() {
        let empty = [String: String]()
        #expect(WormholeEnvironment.isolatedHome(in: empty) == nil)
        #expect(!WormholeEnvironment.isIsolated(in: empty))
        #expect(WormholeEnvironment.baseDirectory(in: empty).lastPathComponent == "Wormhole")
        #expect(WormholeEnvironment.portalsFileURL(in: empty).lastPathComponent == "portals.json")
        #expect(WormholeEnvironment.socketOverride(in: empty) == nil)
        #expect(WormholeEnvironment.hotKeysEnabled(in: empty))

        // Empty strings behave as unset.
        let blanks = [
            WormholeEnvironment.homeKey: "",
            WormholeEnvironment.socketKey: "",
            WormholeEnvironment.noHotKeysKey: "",
        ]
        #expect(WormholeEnvironment.isolatedHome(in: blanks) == nil)
        #expect(!WormholeEnvironment.isIsolated(in: blanks))
        #expect(WormholeEnvironment.hotKeysEnabled(in: blanks))

        // WORMHOLE_HOME redirects baseDirectory, portals.json and preferences.json, expanding ~.
        let withHome = [WormholeEnvironment.homeKey: "~/tmp/wh-isolated"]
        let home = WormholeEnvironment.isolatedHome(in: withHome)
        #expect(home != nil)
        #expect(home?.path.hasPrefix("/") == true)
        #expect(!home!.path.contains("~"))
        #expect(WormholeEnvironment.isIsolated(in: withHome))
        #expect(WormholeEnvironment.baseDirectory(in: withHome) == home)
        #expect(WormholeEnvironment.portalsFileURL(in: withHome) == home!.appendingPathComponent("portals.json"))
        #expect(WormholeEnvironment.preferencesFileURL(in: withHome) == home!.appendingPathComponent("preferences.json"))
        #expect(PortalFile.defaultFileURL(environment: withHome) == home!.appendingPathComponent("portals.json"))

        // WORMHOLE_SOCKET and WORMHOLE_NO_HOTKEYS.
        let withSocket = [WormholeEnvironment.socketKey: "wormhole-test", WormholeEnvironment.noHotKeysKey: "1"]
        #expect(WormholeEnvironment.isIsolated(in: withSocket))
        #expect(WormholeEnvironment.socketOverride(in: withSocket) == "wormhole-test")
        #expect(PortalHUDController.defaultSocketPath(in: withSocket) == HUDSocket.path(for: "wormhole-test"))
        #expect(PortalHUDController.defaultSocketPath(in: [WormholeEnvironment.socketKey: "/tmp/wh.sock"]) == "/tmp/wh.sock")
        #expect(!WormholeEnvironment.hotKeysEnabled(in: withSocket))
    }

    @Test func filePreferencesStoreRoundTripsInsideHome() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let env = [WormholeEnvironment.homeKey: dir.path]
        let prefs = WormholePreferencesStore.forEnvironment(env)
        let idA = UUID()
        let idB = UUID()

        #expect(prefs.activeSetID == nil)
        #expect(prefs.selectedPortalBySet.isEmpty)
        #expect(!prefs.hasLaunchedBefore)
        #expect(prefs.portalWindowFrame == nil)

        prefs.activeSetID = "publish"
        prefs.selectedPortalBySet = [PortalSet.defaultID: idA, "publish": idB]
        prefs.hasLaunchedBefore = true
        prefs.portalWindowFrame = "100 200 320 240 0 0 1440 900 "

        let prefsFile = dir.appendingPathComponent("preferences.json")
        #expect(FileManager.default.fileExists(atPath: prefsFile.path))

        // A second store pointed at the same WORMHOLE_HOME reads the persisted values back.
        let reloaded = WormholePreferencesStore.forEnvironment(env)
        #expect(reloaded.activeSetID == "publish")
        #expect(reloaded.selectedPortalBySet == [PortalSet.defaultID: idA, "publish": idB])
        #expect(reloaded.hasLaunchedBefore)
        #expect(reloaded.portalWindowFrame == "100 200 320 240 0 0 1440 900 ")
    }

    @Test func defaultsPreferencesStoreSyncsLegacyKeys() {
        let suiteName = "wormhole.tests.prefs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Legacy selectedPortalID is picked up when selectedPortalBySet is absent.
        let legacyID = UUID()
        defaults.set(legacyID.uuidString, forKey: WormholePreferencesStore.legacySelectedPortalKey)
        let store = WormholePreferencesStore(backend: .defaults(defaults))
        #expect(store.selectedPortalBySet[PortalSet.defaultID] == legacyID)

        // Writing updates both new and legacy keys plus NSWindow Frame PortalWindow.
        let nextID = UUID()
        store.activeSetID = "work"
        store.selectedPortalBySet = [PortalSet.defaultID: nextID]
        store.hasLaunchedBefore = true
        store.portalWindowFrame = "50 60 320 240 0 0 1440 900 "

        #expect(defaults.string(forKey: WormholePreferencesStore.activeSetKey) == "work")
        #expect(defaults.string(forKey: WormholePreferencesStore.legacySelectedPortalKey) == nextID.uuidString)
        #expect(defaults.bool(forKey: WormholePreferencesStore.hasLaunchedBeforeKey))
        #expect(defaults.string(forKey: WormholePreferencesStore.portalWindowFrameKey) == "50 60 320 240 0 0 1440 900 ")
    }

    @MainActor @Test func appDelegateIsolatesStoreAndPreferencesUnderWormholeHome() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let env = [WormholeEnvironment.homeKey: dir.path]
        let app = AppDelegate(environment: env)
        #expect(app.portalStore.fileURL == dir.appendingPathComponent("portals.json"))

        var loaded = try app.portalStore.load()
        try loaded.createSet(name: "work")
        try app.portalStore.save(loaded)
        app.library = loaded
        try app.selectBaseSet("work")
        app.selectedPortalID = PortalDefinition.copyPath.id

        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("portals.json").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("preferences.json").path))

        // Reload in a fresh AppDelegate pointed at the same WORMHOLE_HOME.
        let app2 = AppDelegate(environment: env)
        #expect(app2.baseSetID == "work")
        #expect(app2.preferences.selectedPortalBySet["work"] == PortalDefinition.copyPath.id)
    }

    @Test func portalCLIBinaryHonorsWormholeHome() throws {
        let dir = try makeTempDir("wormhole-cli-home")
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/portal")
        #expect(FileManager.default.isExecutableFile(atPath: url.path))

        func runCLI(_ args: [String]) throws -> (status: Int32, stdout: String, stderr: String) {
            let proc = Process()
            proc.executableURL = url
            proc.arguments = args
            var env = ProcessInfo.processInfo.environment
            env[WormholeEnvironment.homeKey] = dir.path
            proc.environment = env
            let out = Pipe()
            let err = Pipe()
            proc.standardOutput = out
            proc.standardError = err
            try proc.run()
            proc.waitUntilExit()
            return (
                proc.terminationStatus,
                String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "",
                String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            )
        }

        let added = try runCLI(["add", "--name", "isolated-test", "--cmd", "echo \"{path}\""])
        #expect(added.status == 0, "stderr: \(added.stderr)")
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("portals.json").path))

        let listed = try runCLI(["list"])
        #expect(listed.status == 0)
        #expect(listed.stdout.contains("isolated-test"))
    }

    // MARK: - HUDStatusItemPolicy and menuProvider consolidation

    @MainActor @Test func menuProviderAndStatusItemPolicyWireThroughRouter() throws {
        let dir = try makeTempDir("wormhole-menu-policy")
        defer { try? FileManager.default.removeItem(at: dir) }

        let env = [WormholeEnvironment.homeKey: dir.path]
        let app = AppDelegate(environment: env)
        let controller = PortalHUDController(app: app, socketPath: dir.appendingPathComponent("unused.sock").path)
        let menu = app.makeStatusMenu()
        controller.router.menuProvider = { menu }

        let hostURL = dir.appendingPathComponent("host.json")
        var itemVisible = true
        let policy = HUDStatusItemPolicy(
            appID: controller.manifest.id,
            hostURL: hostURL,
            store: .home(WormholeEnvironment.baseDirectory(in: env)),
            ownPID: 99999,
            isAlive: { $0.pid == 42424 },
            apply: { itemVisible = $0 }
        )
        controller.router.statusItemPolicy = policy
        policy.evaluate()

        func call(_ verb: String, _ args: [String: String] = [:]) -> [String: Any] {
            var reply: [String: Any] = [:]
            controller.router.handle(verb, args: args) { reply = $0 }
            return reply
        }

        // Standalone (no host.json): icon stays visible.
        #expect(itemVisible)
        let helloStandalone = call("hello")
        let verbs = try #require(helloStandalone["verbs"] as? [String])
        #expect(verbs.contains("menu"))
        #expect(verbs.contains("menu-invoke"))
        let statusInfo = try #require(helloStandalone["statusItem"] as? [String: Any])
        #expect(statusInfo["visible"] as? Bool == true)
        #expect(statusInfo["consumed"] as? Bool == true)
        #expect(statusInfo["store"] as? String == dir.appendingPathComponent("menubar.json").path)

        // Menu serialization exposes Wormhole's menu items and keeps them enabled.
        let menuReply = call("menu")
        #expect(menuReply["ok"] as? Bool == true)
        let items = HUDMenuBridge.Item.list(menuReply["items"])
        let titles = items.filter { $0.kind == .item }.map(\.title)
        #expect(titles.contains("Portal"))
        #expect(titles.contains("Configure Portals…"))
        #expect(titles.contains("Quit"))
        let portalItem = try #require(items.first { $0.title == "Portal" })
        #expect(portalItem.enabled)

        // menu-invoke guards against bad ids, separators, and stale titles.
        #expect(call("menu-invoke", [:])["ok"] as? Bool == false)
        #expect(call("menu-invoke", ["id": "99"])["ok"] as? Bool == false)
        #expect(call("menu-invoke", ["id": portalItem.id, "title": "Wrong Title"])["ok"] as? Bool == false)
        let sep = try #require(items.first { $0.kind == .separator })
        #expect(call("menu-invoke", ["id": sep.id])["ok"] as? Bool == false)

        // MacHUD running with hostsMenus: false keeps standalone icon visible.
        try HUDMenuHost(pid: 42424, bundleID: "xyz.machud.machud", hostsMenus: false, hostsHotkeys: true).write(to: hostURL)
        policy.evaluate()
        #expect(itemVisible)

        // MacHUD running with hostsMenus: true hides the icon.
        try HUDMenuHost(pid: 42424, bundleID: "xyz.machud.machud", hostsMenus: true, hostsHotkeys: true).write(to: hostURL)
        policy.evaluate()
        #expect(!itemVisible)

        // settings get / schema include menuBar.consumed, and settings set persists to <WORMHOLE_HOME>/menubar.json.
        let getBefore = try #require(call("settings", ["action": "get"])["settings"] as? [String: Any])
        #expect(getBefore[HUDStatusItemPolicy.consumedKey] as? Bool == true)

        let schemaReply = call("settings", ["action": "schema"])
        #expect(schemaReply["ok"] as? Bool == true)
        let schemaObj = try #require(schemaReply["schema"] as? [String: Any])
        let schemaSettings = try #require(schemaObj["settings"] as? [[String: Any]])
        #expect(schemaSettings.contains { $0["key"] as? String == HUDStatusItemPolicy.consumedKey })

        // Opting out restores the status item even while MacHUD hosts menus, and writes menubar.json inside WORMHOLE_HOME.
        let setFalse = call("settings", ["action": "set", HUDStatusItemPolicy.consumedKey: "false"])
        #expect(setFalse["ok"] as? Bool == true)
        #expect(itemVisible)
        let menubarFile = dir.appendingPathComponent("menubar.json")
        #expect(FileManager.default.fileExists(atPath: menubarFile.path))

        // Re-enabling consumption hides the icon again while host is alive.
        let setTrue = call("settings", ["action": "set", HUDStatusItemPolicy.consumedKey: "true"])
        #expect(setTrue["ok"] as? Bool == true)
        #expect(!itemVisible)

        // Dead MacHUD pid restores standalone visibility.
        try HUDMenuHost(pid: 11111, bundleID: "xyz.machud.machud", hostsMenus: true, hostsHotkeys: true).write(to: hostURL)
        policy.evaluate()
        #expect(itemVisible)
    }
}
