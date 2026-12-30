import AppKit
import Darwin

/// The last word before anything moves. Every check fails closed.
enum Safety {
    /// Second-level folders of ~/Library that may be touched. Mail, Messages, Photos, Keychains and iCloud are absent on purpose.
    private static let libraryFolders: Set = [
        "Caches", "Developer", "Logs", "Application Support", "LaunchAgents", "MobileSync", "pnpm", "Containers",
        "Group Containers", "Application Scripts", "Preferences", "HTTPStorages", "WebKit", "Cookies",
        "Saved Application State",
    ]

    /// Why `url` must not be moved to the Trash, or nil when it may be.
    static func objection(to url: URL, on machine: Machine) -> String? {
        // The item itself must be a real file or folder, never a link to one.
        guard let kind = fileKind(url.path), kind != S_IFLNK else { return localized("The path goes through a link.") }
        return objection(toPath: url, isFolder: kind == S_IFDIR, on: machine)
    }

    /// The same rules for a place that is empty because its item is in the Trash.
    static func objection(toRestoring url: URL, on machine: Machine) -> String? {
        objection(toPath: url, isFolder: false, on: machine)
    }

    private static func objection(toPath url: URL, isFolder: Bool, on machine: Machine) -> String? {
        let refused = localized("This location is protected.")
        let path = url.path
        guard ![".", "..", ""].contains(url.lastPathComponent), let home = realPath(machine.home.path) else { return refused }

        // Resolving the parent exposes relative paths, ".." and links that lead somewhere else.
        let parent = url.deletingLastPathComponent().path
        guard realPath(parent) == parent else { return localized("The path goes through a link.") }

        if machine.applicationFolders.contains(where: { isInside(path, $0.path) }) {
            return path.hasSuffix(".app") ? nil : refused
        }
        guard path.hasPrefix(home + "/") else { return refused }

        let parts = path.dropFirst(home.count + 1).split(separator: "/").map(String.init)
        if parts.count == 1 { return isFolder ? refused : nil }
        if parts[0] == ".Trash" { return refused }
        if parts[0] == "Library" {
            guard parts.count > 2, libraryFolders.contains(parts[1]),
                  !parts[2].lowercased().hasPrefix("com.apple."), parts[2] != "Clean Mac" else { return refused }
        }
        return nil
    }

    private static func fileKind(_ path: String) -> mode_t? {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_mode & S_IFMT : nil
    }

    // MARK: Git

    /// True unless we can show that Git does not track anything inside `folder`.
    static func mayBeTracked(_ folder: URL, home: URL) -> Bool {
        guard let (root, gitFolder) = repository(containing: folder, home: home) else { return true }
        let shared = (try? FileManager.default.contentsOfDirectory(atPath: gitFolder.path))?
            .contains { $0.hasPrefix("sharedindex.") } ?? true
        if shared { return true }
        let index = gitFolder.appending(path: "index")
        guard FileManager.default.fileExists(atPath: index.path) else { return false }
        guard let data = try? Data(contentsOf: index, options: .mappedIfSafe), data.count > 12 else { return true }
        // Versions 2 and 3 store full paths. Version 4 compresses them, so a search would miss some.
        guard data[7] == 2 || data[7] == 3 else { return true }
        let relative = String(folder.path.dropFirst(root.path.count + 1)) + "/"
        return data.range(of: Data(relative.utf8)) != nil
    }

    /// When the project was last worked on, judging by its Git index.
    static func lastGitActivity(_ folder: URL, home: URL) -> Date? {
        guard let (_, gitFolder) = repository(containing: folder, home: home) else { return nil }
        let attributes = try? FileManager.default.attributesOfItem(atPath: gitFolder.appending(path: "index").path)
        return attributes?[.modificationDate] as? Date
    }

    private static func repository(containing folder: URL, home: URL) -> (root: URL, gitFolder: URL)? {
        var root = folder.deletingLastPathComponent()
        while isInside(root.path, home.path) {
            let git = root.appending(path: ".git")
            switch fileKind(git.path) {
            case S_IFDIR: return (root, git)
            case S_IFREG:
                // Worktrees and submodules keep a pointer file instead of the folder.
                guard let text = try? String(contentsOf: git, encoding: .utf8), text.hasPrefix("gitdir: ") else { return nil }
                let target = text.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
                return (root, target.hasPrefix("/") ? URL(filePath: target) : root.appending(path: target).standardizedFileURL)
            default: root.deleteLastPathComponent()
            }
        }
        return nil
    }
}

/// What is running and which files are open at one moment.
struct Activity: Sendable {
    /// nil when the system would not tell us, in which case everything counts as busy.
    private let openPaths: [String]?
    private let runningApps: Set<String>

    init() {
        openPaths = Self.openFiles()
        runningApps = Set(NSWorkspace.shared.runningApplications
            .flatMap { [$0.bundleIdentifier, $0.localizedName] }
            .compactMap { $0?.lowercased() })
    }

    func isRunning(_ owner: String?) -> Bool {
        owner.map { runningApps.contains($0.lowercased()) } ?? false
    }

    func isBusy(owner: String?, guardPath: String) -> Bool {
        guard let openPaths else { return true }
        if isRunning(owner) { return true }
        let real = realPath(guardPath) ?? guardPath
        return openPaths.contains { isInside($0, real) }
    }

    private static func openFiles() -> [String]? {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(capacity) + 64)
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard found > 0 else { return nil }

        var paths: Set<String> = []
        let entrySize = MemoryLayout<proc_fdinfo>.size
        for pid in pids.prefix(Int(found)) where pid != getpid() {
            let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard needed > 0 else { continue } // Another user's process.
            var entries = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / entrySize + 16)
            let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &entries, Int32(entries.count * entrySize))
            guard filled > 0 else { continue }
            for entry in entries.prefix(Int(filled) / entrySize) where entry.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var info = vnode_fdinfowithpath()
                let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
                guard proc_pidfdinfo(pid, entry.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { continue }
                let path = withUnsafeBytes(of: &info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                if !path.isEmpty { paths.insert(path) }
            }
        }
        // At least one other process of ours always has a file open.
        return paths.isEmpty ? nil : Array(paths)
    }
}
