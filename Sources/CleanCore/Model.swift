import Foundation

public let cleanMacVersion = "3.0.0"

/// What removing something costs the person. This is the only classification in the app.
public enum Cost: Int, Codable, CaseIterable, Comparable, Sendable {
    /// Recreated automatically; nobody notices.
    case nothing
    /// Has to be downloaded or built again.
    case time
    /// Cannot be recreated. Never picked automatically.
    case yours

    public static func < (a: Cost, b: Cost) -> Bool { a.rawValue < b.rawValue }
}

/// Survives a rename or a move to the Trash, but not a delete and recreate.
public struct FileIdentity: Codable, Hashable, Sendable {
    let inode: UInt64
    let bornSeconds: Int
    let bornNanoseconds: Int

    init?(_ path: String) {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        inode = info.st_ino
        bornSeconds = info.st_birthtimespec.tv_sec
        bornNanoseconds = info.st_birthtimespec.tv_nsec
    }
}

/// One file or folder that could go, with the reason it is on the list.
public struct Finding: Identifiable, Hashable, Codable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let title: String
    /// Findings with the same group are shown as one row.
    public let group: String
    public let why: String
    public let cost: Cost
    public let bytes: Int64
    public let lastUsed: Date
    /// Something has files open here right now, so it cannot be removed.
    public let busy: Bool

    let identity: FileIdentity
    /// Bundle identifier or name of the app that owns this data.
    let owner: String?
    /// Folder that must have no open files before `url` may go.
    let guardPath: String
}

/// Space that belongs to another tool. We show the tool's own command and never run it.
public struct Advice: Identifiable, Sendable {
    public var id: String { command }
    public let title: String
    public let why: String
    public let command: String
    public let bytes: Int64
}

/// The parts of the Mac the engine touches, so tests and demos can run in a throwaway home folder.
public struct Machine: Sendable {
    public let home: URL
    let applicationFolders: [URL]
    let moveToTrash: @Sendable (URL) throws -> URL

    /// The real Mac, or a sandbox when CLEANMAC_HOME names another folder.
    public static let current: Machine = {
        if let path = ProcessInfo.processInfo.environment["CLEANMAC_HOME"], !path.isEmpty {
            return sandbox(home: URL(filePath: path))
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        return Machine(home: home, applicationFolders: [URL(filePath: "/Applications"), home.appending(path: "Applications")]) { url in
            var result: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &result)
            guard let result else { throw CocoaError(.fileNoSuchFile) }
            return result as URL
        }
    }()

    /// Everything, the Trash included, stays inside `home`.
    public static func sandbox(home: URL) -> Machine {
        let home = URL(filePath: realPath(home.path) ?? home.path)
        return Machine(home: home, applicationFolders: [home.appending(path: "Applications")]) { url in
            let trash = home.appending(path: ".Trash")
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            var target = trash.appending(path: url.lastPathComponent)
            if FileIdentity(target.path) != nil {
                target = trash.appending(path: "\(url.lastPathComponent) \(UUID().uuidString)")
            }
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
    }

    var supportFolder: URL { home.appending(path: "Library/Application Support/Clean Mac") }

    public struct Disk: Sendable {
        public let total: Int64
        public let free: Int64
    }

    public func disk() -> Disk {
        // A fresh URL each time: resource values are cached per instance.
        let values = try? URL(filePath: home.path).resourceValues(
            forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        return Disk(total: Int64(values?.volumeTotalCapacity ?? 0),
                    free: values?.volumeAvailableCapacityForImportantUsage ?? 0)
    }

    /// Without Full Disk Access macOS hides some folders, such as device backups.
    public var hasFullDiskAccess: Bool {
        let probe = open(home.appending(path: "Library/Application Support/com.apple.TCC/TCC.db").path, O_RDONLY)
        if probe >= 0 { close(probe); return true }
        return errno == ENOENT
    }

    // MARK: Things the person never wants to see again

    private var ignoredFile: URL { supportFolder.appending(path: "ignored.json") }

    public func ignored() -> [String] {
        (try? JSONDecoder().decode([String].self, from: Data(contentsOf: ignoredFile))) ?? []
    }

    public func setIgnored(_ paths: [String]) throws {
        try FileManager.default.createDirectory(at: supportFolder, withIntermediateDirectories: true)
        try JSONEncoder().encode(paths.sorted()).write(to: ignoredFile, options: .atomic)
    }
}

public extension Int64 {
    var asSize: String { formatted(.byteCount(style: .file, spellsOutZero: false)) }
}

/// Translated when running inside the app bundle, English everywhere else.
func localized(_ text: String) -> String {
    Bundle.main.localizedString(forKey: text, value: text, table: nil)
}

func realPath(_ path: String) -> String? {
    guard let resolved = realpath(path, nil) else { return nil }
    defer { free(resolved) }
    return String(cString: resolved)
}

func isInside(_ path: String, _ folder: String) -> Bool {
    path == folder || path.hasPrefix(folder + "/")
}
