import AppKit
import Darwin
import os

public enum ScanEvent: Sendable {
    case found(Finding)
    case advice(Advice)
}

/// Read-only. Looks at the places in `Rules`, then walks the home folder once for build folders, installers and big files.
public struct Scanner: Sendable {
    let machine: Machine
    public init(machine: Machine) { self.machine = machine }

    static let smallestShown: Int64 = 1_000_000
    static let smallestArtifact: Int64 = 10_000_000
    static let bigFile: Int64 = 500_000_000

    /// Results arrive as they are measured. Cancelling the consuming task stops the scan.
    public func scan() -> AsyncStream<ScanEvent> {
        AsyncStream { continuation in
            let stop = StopFlag()
            continuation.onTermination = { _ in stop.set() }
            DispatchQueue.global(qos: .userInitiated).async {
                run(stop: stop) { continuation.yield($0) }
                continuation.finish()
            }
        }
    }

    private struct Candidate: Sendable {
        let url: URL
        let title: String
        let rule: Rule
        let owner: String?
        let guardPath: String
        var smallest = Scanner.smallestShown
        var activity: Date?
    }

    private func run(stop: StopFlag, emit: @escaping @Sendable (ScanEvent) -> Void) {
        // Never download iCloud files just to look at them.
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)

        let ignored = machine.ignored()
        let activity = Activity()
        let isIgnored: @Sendable (String) -> Bool = { path in
            ignored.contains { isInside(path, $0) || isInside($0, path) }
        }
        let measureAndEmit: @Sendable (Candidate) -> Void = { candidate in
            guard !stop.isSet, !isIgnored(candidate.url.path), let identity = FileIdentity(candidate.url.path) else { return }
            let size = measure(candidate.url.path, stop: stop)
            guard !stop.isSet, size.bytes >= candidate.smallest else { return }
            emit(.found(Finding(
                url: candidate.url, title: candidate.title, group: localized(candidate.rule.group),
                why: localized(candidate.rule.why), cost: candidate.rule.cost, bytes: size.bytes,
                lastUsed: max(size.newest, candidate.activity ?? .distantPast),
                busy: activity.isBusy(owner: candidate.owner, guardPath: candidate.guardPath),
                identity: identity, owner: candidate.owner, guardPath: candidate.guardPath)))
        }

        let known = ruleCandidates() + orphanCandidates() + brokenAgentCandidates()
        let group = DispatchGroup()
        let queue = DispatchQueue.global(qos: .userInitiated)
        queue.async(group: group) {
            DispatchQueue.concurrentPerform(iterations: known.count) { measureAndEmit(known[$0]) }
        }
        queue.async(group: group) {
            let projects = homeCandidates(stop: stop, ignored: ignored)
            DispatchQueue.concurrentPerform(iterations: projects.count) { measureAndEmit(projects[$0]) }
        }
        queue.async(group: group) { advice(stop: stop).forEach { emit(.advice($0)) } }
        group.wait()
    }

    // MARK: Fixed places

    private func ruleCandidates() -> [Candidate] {
        var claimed: [String] = []
        var result: [Candidate] = []
        for rule in Rules.all {
            for pattern in rule.paths {
                for match in expand(pattern) where !claimed.contains(where: { isInside($0, match.url.path) || isInside(match.url.path, $0) }) {
                    claimed.append(match.url.path)
                    result.append(Candidate(
                        url: match.url, title: title(of: match.url, wildcard: match.wildcard), rule: rule,
                        owner: rule.owner ?? match.wildcard, guardPath: match.guardPath))
                }
            }
        }
        return result
    }

    private func expand(_ pattern: String) -> [(url: URL, wildcard: String?, guardPath: String)] {
        var matches: [(url: URL, wildcard: String?)] = [(machine.home, nil)]
        var wildcardFolder: [String: String] = [:]
        for part in pattern.split(separator: "/").map(String.init) {
            matches = matches.flatMap { match -> [(url: URL, wildcard: String?)] in
                guard part == "*" else { return [(match.url.appending(path: part), match.wildcard)] }
                return children(of: match.url).filter { !Rules.isOffLimits($0.lastPathComponent) }
                    .map { ($0, match.wildcard ?? $0.lastPathComponent) }
            }
            if part == "*" { for match in matches { wildcardFolder[match.url.path] = match.url.path } }
        }
        return matches.filter { FileIdentity($0.url.path) != nil }.map { match in
            // An app may hold files open beside its cache, so the whole matched folder has to be quiet.
            let guardPath = wildcardFolder.keys.filter { isInside(match.url.path, $0) }.min { $0.count < $1.count }
            return (match.url, match.wildcard, guardPath ?? match.url.path)
        }
    }

    private func title(of url: URL, wildcard: String?) -> String {
        if url.deletingLastPathComponent().lastPathComponent == "DerivedData" {
            // Xcode names the folder "Project-hash" and records the real project inside.
            let info = NSDictionary(contentsOf: url.appending(path: "info.plist"))
            if let workspace = info?["WorkspacePath"] as? String {
                return URL(filePath: workspace).deletingPathExtension().lastPathComponent
            }
        }
        if url.path.contains("/MobileSync/Backup/"),
           let info = NSDictionary(contentsOf: url.appending(path: "Info.plist")), let device = info["Device Name"] as? String {
            return device
        }
        guard let wildcard else {
            return "~/" + url.path.dropFirst(machine.home.path.count + 1)
        }
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: wildcard) {
            return app.deletingPathExtension().lastPathComponent
        }
        return wildcard == url.lastPathComponent ? wildcard : "\(wildcard), \(url.lastPathComponent)"
    }

    /// Data folders named after a bundle identifier that no app on this Mac uses, from a vendor with no other app here.
    private func orphanCandidates() -> [Candidate] {
        let installed = AppCatalog(machine: machine).bundles().compactMap { $0.bundleID?.lowercased() }
        // An empty list means we could not read the folder, not that no apps are installed.
        guard !installed.isEmpty else { return [] }
        func vendor(_ id: String) -> String { id.split(separator: ".").prefix(2).joined(separator: ".") }
        let vendors = Set(installed.map(vendor))
        let rule = Rule(group: "Data from apps you removed", why: "No app on this Mac matches this folder. It may hold settings or documents from the old app.",
                        cost: .yours, paths: [])
        return children(of: machine.home.appending(path: "Library/Application Support")).compactMap { url in
            let id = url.lastPathComponent.lowercased()
            guard id.split(separator: ".").count >= 3, !id.contains(" "), !Rules.isOffLimits(id), !vendors.contains(vendor(id)),
                  NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) == nil else { return nil }
            return Candidate(url: url, title: url.lastPathComponent, rule: rule, owner: id, guardPath: url.path)
        }
    }

    private func brokenAgentCandidates() -> [Candidate] {
        let rule = Rule(group: "Broken background items", why: "macOS tries to start these, but the program they point to is gone.", cost: .nothing, paths: [])
        return children(of: machine.home.appending(path: "Library/LaunchAgents")).compactMap { url in
            guard url.pathExtension == "plist", !Rules.isOffLimits(url.lastPathComponent),
                  let job = NSDictionary(contentsOf: url) else { return nil }
            let arguments = job["ProgramArguments"] as? [String] ?? []
            var programs = [job["Program"] as? String ?? arguments.first].compactMap { $0 }
            // For "/bin/bash script.sh" the script is what can go missing.
            if let shell = programs.first, ["sh", "bash", "zsh"].contains(URL(filePath: shell).lastPathComponent), arguments.count > 1 {
                programs.append(arguments[1])
            }
            // A program on a disk that is not connected right now is not broken.
            let missing = programs.contains {
                $0.hasPrefix("/") && !$0.hasPrefix("/Volumes/") && lstatError($0) == ENOENT
            }
            guard missing else { return nil }
            return Candidate(url: url, title: url.deletingPathExtension().lastPathComponent, rule: rule, owner: nil,
                             guardPath: url.path, smallest: 0)
        }
    }

    // MARK: The home folder

    private func homeCandidates(stop: StopFlag, ignored: [String]) -> [Candidate] {
        let builds = Rule(group: "Project build folders", why: "Your project recreates these when you install or build again. Nothing in them is tracked by Git.", cost: .time, paths: [])
        let installers = Rule(group: "Installers in Downloads", why: "Usually not needed once the app is installed.", cost: .yours, paths: [])
        let bigFiles = Rule(group: "Big files", why: "Your own files. Listed only because of their size.", cost: .yours, paths: [])
        let downloads = machine.home.appending(path: "Downloads").path
        var result: [Candidate] = []

        let roots = children(of: machine.home).filter { !["Library", "Applications"].contains($0.lastPathComponent) }
        walk(roots.map(\.path), stop: stop) { entry, info in
            let path = String(cString: entry.pointee.fts_path)
            let url = URL(filePath: path)
            let name = url.lastPathComponent
            if info.st_mode & S_IFMT == S_IFDIR {
                if ignored.contains(where: { isInside(path, $0) }) { return false }
                if let markers = Rules.artifacts[name] {
                    let project = url.deletingLastPathComponent()
                    let marker = markers.map { project.appending(path: $0) }.first { FileManager.default.fileExists(atPath: $0.path) }
                    if let marker {
                        let tracked = Safety.mayBeTracked(url, home: machine.home)
                        let inRepository = Safety.lastGitActivity(url, home: machine.home)
                        if !tracked || (inRepository == nil && !Rules.ambiguousArtifacts.contains(name)) {
                            let edited = (try? marker.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                            result.append(Candidate(
                                url: url, title: "\(project.lastPathComponent), \(name)", rule: builds, owner: nil, guardPath: path,
                                smallest: Self.smallestArtifact, activity: [inRepository, edited].compactMap { $0 }.max()))
                        }
                        return false
                    }
                }
                if name.hasPrefix(".") || name == "node_modules" { return false }
                // Photo libraries, app bundles and the like are single documents to the person using them.
                if name.contains("."), (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { return false }
                return true
            }
            guard info.st_mode & S_IFMT == S_IFREG else { return true }
            let bytes = Int64(info.st_blocks) * 512
            if url.deletingLastPathComponent().path == downloads, Rules.installerExtensions.contains(url.pathExtension.lowercased()),
               bytes >= Self.smallestArtifact {
                result.append(Candidate(url: url, title: name, rule: installers, owner: nil, guardPath: path))
            } else if bytes >= Self.bigFile {
                result.append(Candidate(url: url, title: name, rule: bigFiles, owner: nil, guardPath: path))
            }
            return true
        }
        return result
    }

    // MARK: Other tools' data

    private func advice(stop: StopFlag) -> [Advice] {
        let docker = machine.home.appending(path: "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw").path
        let simulators = machine.home.appending(path: "Library/Developer/CoreSimulator/Devices").path
        return [
            Advice(title: localized("Docker"), why: localized("Images and containers live in one disk file that only Docker can shrink. This removes unused images and keeps your volumes."),
                   command: "docker system prune --all", bytes: measure(docker, stop: stop).bytes),
            Advice(title: localized("Simulator devices"), why: localized("This removes only the simulators your Xcode version can no longer run."),
                   command: "xcrun simctl delete unavailable", bytes: measure(simulators, stop: stop).bytes),
        ].filter { $0.bytes >= Self.bigFile }
    }
}

// MARK: File system helpers

final class StopFlag: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)
    var isSet: Bool { state.withLock { $0 } }
    func set() { state.withLock { $0 = true } }
}

/// Visible children, without following links.
func children(of folder: URL) -> [URL] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    return names.filter { !$0.hasPrefix(".") }.sorted().map { folder.appending(path: $0) }
}

func lstatError(_ path: String) -> Int32 {
    var info = stat()
    return lstat(path, &info) == 0 ? 0 : errno
}

/// Space used on disk and the most recent change inside. Files with several hard links count once.
func measure(_ path: String, stop: StopFlag = StopFlag()) -> (bytes: Int64, newest: Date) {
    var blocks: Int64 = 0
    var newest = 0
    var linked: Set<UInt64> = []
    walk([path], stop: stop) { _, info in
        let isFolder = info.st_mode & S_IFMT == S_IFDIR
        if !isFolder, info.st_nlink > 1, !linked.insert(info.st_ino).inserted { return true }
        blocks += Int64(info.st_blocks)
        newest = max(newest, info.st_mtimespec.tv_sec)
        return true
    }
    return (blocks * 512, Date(timeIntervalSince1970: TimeInterval(newest)))
}

/// Visits files and folders on the same volume without following links. Return false to skip a folder's contents.
func walk(_ roots: [String], stop: StopFlag, visit: (UnsafeMutablePointer<FTSENT>, stat) -> Bool) {
    guard !roots.isEmpty else { return }
    var arguments: [UnsafeMutablePointer<CChar>?] = roots.map { strdup($0) } + [nil]
    defer { arguments.forEach { free($0) } }
    guard let stream = fts_open(&arguments, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return }
    defer { fts_close(stream) }
    while !stop.isSet, let entry = fts_read(stream) {
        let kind = Int32(entry.pointee.fts_info)
        guard kind == FTS_D || kind == FTS_F, let info = entry.pointee.fts_statp?.pointee else { continue }
        if !visit(entry, info), kind == FTS_D { fts_set(stream, entry, FTS_SKIP) }
    }
}
