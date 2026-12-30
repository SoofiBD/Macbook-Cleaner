import AppKit
import CoreServices

public struct InstalledApp: Identifiable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let bundleID: String?
    public let bytes: Int64
    /// From Spotlight. nil when macOS has no record of it being opened.
    public let lastOpened: Date?
}

/// Third-party apps and the files that belong to them.
public struct AppCatalog: Sendable {
    let machine: Machine
    public init(machine: Machine) { self.machine = machine }

    struct Bundle: Sendable {
        let url: URL
        let bundleID: String?
        var name: String { url.deletingPathExtension().lastPathComponent }
    }

    /// Apps at the top level or one vendor folder down.
    func bundles() -> [Bundle] {
        machine.applicationFolders.flatMap { root in
            children(of: root).flatMap { $0.pathExtension == "app" ? [$0] : children(of: $0).filter { $0.pathExtension == "app" } }
        }.map { url in
            let info = NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist"))
            let id = info?["CFBundleIdentifier"] as? String
            return Bundle(url: url, bundleID: id.flatMap(Self.isSafe) == true ? id : nil)
        }
    }

    /// The identifier becomes part of a path, so anything unusual is treated as no identifier at all.
    private static func isSafe(_ id: String) -> Bool {
        id.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_-]*(\.[A-Za-z0-9_-]+)+/) != nil
    }

    public func apps() -> [InstalledApp] {
        let bundles = bundles().filter { bundle in
            !(bundle.bundleID?.lowercased().hasPrefix("com.apple.") ?? false) && bundle.name != "Clean Mac"
                && Safety.objection(to: bundle.url, on: machine) == nil
        }
        let sizes = concurrentMap(bundles) { measure($0.url.path).bytes }
        return zip(bundles, sizes).map { bundle, bytes in
            let item = MDItemCreateWithURL(nil, bundle.url as CFURL)
            let opened = item.flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) } as? Date
            return InstalledApp(url: bundle.url, name: bundle.name, bundleID: bundle.bundleID, bytes: bytes, lastOpened: opened)
        }.sorted { $0.bytes > $1.bytes }
    }

    /// The app followed by every file that belongs to it, matched by exact identifier or exact name.
    public func pieces(of app: InstalledApp) -> [Finding] {
        var locations = [app.url]
        let library = machine.home.appending(path: "Library")
        // A second copy of the app still needs the shared data.
        let isShared = app.bundleID != nil && bundles().contains { $0.bundleID == app.bundleID && $0.url != app.url }
        if !isShared {
            var names = ["Application Support", "Caches", "Logs"].map { "\($0)/\(app.name)" }
            if let id = app.bundleID {
                names += ["Application Support", "Caches", "Logs", "Containers", "Application Scripts", "HTTPStorages", "WebKit"].map { "\($0)/\(id)" }
                names += ["Cookies/\(id).binarycookies", "LaunchAgents/\(id).plist", "Preferences/\(id).plist",
                          "Saved Application State/\(id).savedState"]
                // Shared containers are named "TEAMID.identifier" or "group.identifier".
                names += children(of: library.appending(path: "Group Containers")).map(\.lastPathComponent)
                    .filter { $0 == id || $0.hasSuffix(".\(id)") }.map { "Group Containers/\($0)" }
            }
            var seen: Set<FileIdentity> = []
            locations += names.map { library.appending(path: $0) }.filter { url in
                // APFS ignores case, so two spellings can be the same folder.
                guard Safety.objection(to: url, on: machine) == nil, let identity = FileIdentity(url.path) else { return false }
                return seen.insert(identity).inserted
            }
        }
        let activity = Activity()
        let running = activity.isRunning(app.bundleID ?? app.name)
        return concurrentMap(locations) { url in
            guard let identity = FileIdentity(url.path) else { return nil }
            let size = measure(url.path)
            return Finding(
                url: url, title: url == app.url ? app.name : "~/" + url.path.dropFirst(machine.home.path.count + 1),
                group: app.name, why: "", cost: .yours, bytes: size.bytes, lastUsed: size.newest,
                busy: running, identity: identity, owner: app.bundleID ?? app.name, guardPath: url.path)
        }.compactMap { $0 }
    }
}

private func concurrentMap<Input: Sendable, Output: Sendable>(_ input: [Input], _ transform: @Sendable (Input) -> Output) -> [Output] {
    nonisolated(unsafe) var output = [Output?](repeating: nil, count: input.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: input.count) { index in
        let value = transform(input[index])
        lock.withLock { output[index] = value }
    }
    return output.compactMap { $0 }
}
