import Foundation

/// Isolation switches for tests and parallel instances (docs/CONTRACT.md):
///
/// - `WORMHOLE_HOME`: base directory for everything Wormhole reads and writes
///   (`portals.json`, `preferences.json` when isolated, and `menubar.json`);
///   default `~/Library/Application Support/Wormhole`. When set, the app keeps
///   its preferences and saved window frame in `<home>/preferences.json` instead
///   of `UserDefaults.standard` and skips updating `~/.local/bin/portal`.
/// - `WORMHOLE_SOCKET`: socket name under MacHUD's sockets directory (or an
///   absolute path); default `wormhole`. When set, also skips updating
///   `~/.local/bin/portal`.
/// - `WORMHOLE_NO_HOTKEYS`: non-empty to skip standalone global shortcut
///   registration.
enum WormholeEnvironment {
    static let homeKey = "WORMHOLE_HOME"
    static let socketKey = "WORMHOLE_SOCKET"
    static let noHotKeysKey = "WORMHOLE_NO_HOTKEYS"

    static func isolatedHome(in environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        guard let raw = nonEmpty(homeKey, in: environment) else { return nil }
        return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
    }

    static func baseDirectory(in environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let home = isolatedHome(in: environment) {
            return home
        }
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return root.appendingPathComponent("Wormhole", isDirectory: true)
    }

    static func portalsFileURL(in environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        baseDirectory(in: environment).appendingPathComponent("portals.json")
    }

    static func preferencesFileURL(in environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        baseDirectory(in: environment).appendingPathComponent("preferences.json")
    }

    /// True when `WORMHOLE_HOME` or `WORMHOLE_SOCKET` marks this as an isolated instance.
    static func isIsolated(in environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        isolatedHome(in: environment) != nil || nonEmpty(socketKey, in: environment) != nil
    }

    static func socketOverride(in environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        nonEmpty(socketKey, in: environment)
    }

    static func hotKeysEnabled(in environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        nonEmpty(noHotKeysKey, in: environment) == nil
    }

    private static func nonEmpty(_ key: String, in environment: [String: String]) -> String? {
        environment[key].flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// Persists Wormhole's app preferences (`activeSetID`, selected portal per set,
/// first-launch flag, and resting portal window frame).
///
/// Normal runs use `UserDefaults.standard` with the historical keys so existing
/// installs keep all preferences seamlessly. Isolated runs (`WORMHOLE_HOME` set)
/// read and write `<WORMHOLE_HOME>/preferences.json` instead, never reading or
/// mutating the user's live `UserDefaults.standard`.
final class WormholePreferencesStore {
    static let activeSetKey = "activeSetID"
    static let selectionsKey = "selectedPortalBySet"
    static let legacySelectedPortalKey = "selectedPortalID"
    static let hasLaunchedBeforeKey = "hasLaunchedBefore"
    static let portalWindowFrameKey = "NSWindow Frame PortalWindow"

    enum Backend {
        case defaults(UserDefaults)
        case file(URL)
    }

    private struct FileDocument: Codable {
        var activeSetID: String?
        var selectedPortalBySet: [String: String]?
        var hasLaunchedBefore: Bool?
        var portalWindowFrame: String?
    }

    let backend: Backend

    init(backend: Backend) {
        self.backend = backend
    }

    static func forEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> WormholePreferencesStore {
        if let home = WormholeEnvironment.isolatedHome(in: environment) {
            return WormholePreferencesStore(backend: .file(home.appendingPathComponent("preferences.json")))
        }
        return WormholePreferencesStore(backend: .defaults(.standard))
    }

    var activeSetID: String? {
        get {
            switch backend {
            case .defaults(let defaults):
                return defaults.string(forKey: Self.activeSetKey)
            case .file(let url):
                return loadDocument(from: url).activeSetID
            }
        }
        set {
            switch backend {
            case .defaults(let defaults):
                defaults.set(newValue, forKey: Self.activeSetKey)
            case .file(let url):
                updateDocument(at: url) { $0.activeSetID = newValue }
            }
        }
    }

    var selectedPortalBySet: [String: UUID] {
        get {
            switch backend {
            case .defaults(let defaults):
                let raw = defaults.dictionary(forKey: Self.selectionsKey) as? [String: String] ?? [:]
                var result = raw.compactMapValues(UUID.init(uuidString:))
                if result[PortalSet.defaultID] == nil,
                   let legacy = defaults.string(forKey: Self.legacySelectedPortalKey).flatMap(UUID.init(uuidString:)) {
                    result[PortalSet.defaultID] = legacy
                }
                return result
            case .file(let url):
                let raw = loadDocument(from: url).selectedPortalBySet ?? [:]
                return raw.compactMapValues(UUID.init(uuidString:))
            }
        }
        set {
            let raw = newValue.mapValues(\.uuidString)
            switch backend {
            case .defaults(let defaults):
                defaults.set(raw, forKey: Self.selectionsKey)
                // Older builds read this key; keep it in step with the default set.
                if let id = newValue[PortalSet.defaultID] {
                    defaults.set(id.uuidString, forKey: Self.legacySelectedPortalKey)
                }
            case .file(let url):
                updateDocument(at: url) { $0.selectedPortalBySet = raw }
            }
        }
    }

    var hasLaunchedBefore: Bool {
        get {
            switch backend {
            case .defaults(let defaults):
                return defaults.bool(forKey: Self.hasLaunchedBeforeKey)
            case .file(let url):
                return loadDocument(from: url).hasLaunchedBefore ?? false
            }
        }
        set {
            switch backend {
            case .defaults(let defaults):
                defaults.set(newValue, forKey: Self.hasLaunchedBeforeKey)
            case .file(let url):
                updateDocument(at: url) { $0.hasLaunchedBefore = newValue }
            }
        }
    }

    var portalWindowFrame: String? {
        get {
            switch backend {
            case .defaults(let defaults):
                return defaults.string(forKey: Self.portalWindowFrameKey)
            case .file(let url):
                return loadDocument(from: url).portalWindowFrame
            }
        }
        set {
            switch backend {
            case .defaults(let defaults):
                defaults.set(newValue, forKey: Self.portalWindowFrameKey)
            case .file(let url):
                updateDocument(at: url) { $0.portalWindowFrame = newValue }
            }
        }
    }

    private func loadDocument(from url: URL) -> FileDocument {
        guard let data = try? Data(contentsOf: url),
              let doc = try? JSONDecoder().decode(FileDocument.self, from: data) else {
            return FileDocument()
        }
        return doc
    }

    private func updateDocument(at url: URL, mutate: (inout FileDocument) -> Void) {
        var doc = loadDocument(from: url)
        mutate(&doc)
        let dir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(doc)
            try data.write(to: url, options: .atomic)
        } catch {
            print("❌ failed to save preferences to \(url.path): \(error.localizedDescription)")
        }
    }
}
