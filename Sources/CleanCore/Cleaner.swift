import Foundation

/// A record of one clean-up. It is what makes undo and erase possible, so it is written after every single move.
public struct Receipt: Codable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable { case trashed, restored, erased }

    public struct Item: Codable, Identifiable, Sendable {
        public let id: UUID
        public let title: String
        public let original: String
        public let trashed: String
        public let bytes: Int64
        public internal(set) var state: State
        let identity: FileIdentity

        /// False once the person has emptied the Trash themselves.
        public var isInTrash: Bool { state == .trashed && lstatError(trashed) != ENOENT }
    }

    public let id: UUID
    public let date: Date
    public internal(set) var items: [Item]

    public var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    public var waiting: [Item] { items.filter(\.isInTrash) }
}

public struct Skipped: Identifiable, Sendable {
    public let id = UUID()
    public let title: String
    public let reason: String
}

/// The only code that changes the disk. It can do three things: move a finding to the Trash, move it back,
/// and erase something it moved there itself. It cannot delete anything directly.
public struct Cleaner: Sendable {
    let machine: Machine
    public init(machine: Machine) { self.machine = machine }

    private var folder: URL { machine.supportFolder.appending(path: "Receipts") }

    // MARK: Move to Trash

    public func trash(_ findings: [Finding]) throws -> (receipt: Receipt, skipped: [Skipped]) {
        var receipt = Receipt(id: UUID(), date: .now, items: [])
        var skipped: [Skipped] = []
        // If this fails nothing has moved yet, and nothing will.
        try save(receipt)
        defer { if receipt.items.isEmpty { try? FileManager.default.removeItem(at: file(receipt.id)) } }

        var activity = Activity()
        var checkedAt = Date.now
        for finding in findings {
            if Date.now.timeIntervalSince(checkedAt) > 1 {
                activity = Activity()
                checkedAt = .now
            }
            func skip(_ reason: String) { skipped.append(Skipped(title: finding.title, reason: reason)) }

            if let objection = Safety.objection(to: finding.url, on: machine) { skip(objection); continue }
            if activity.isBusy(owner: finding.owner, guardPath: finding.guardPath) {
                skip(localized("An app is using it right now.")); continue
            }
            guard FileIdentity(finding.url.path) == finding.identity else {
                skip(localized("It changed since the scan.")); continue
            }
            do {
                let destination = try machine.moveToTrash(finding.url)
                receipt.items.append(Receipt.Item(
                    id: UUID(), title: finding.title, original: finding.url.path, trashed: destination.path,
                    bytes: finding.bytes, state: .trashed, identity: finding.identity))
                do { try save(receipt) } catch {
                    // Without a record there is no undo, so put it back and stop.
                    receipt.items.removeLast()
                    try FileManager.default.moveItem(at: destination, to: finding.url)
                    throw error
                }
            } catch let error as CocoaError where [.fileWriteNoPermission, .fileReadNoPermission].contains(error.code) {
                skip(localized("macOS did not allow it. Check Full Disk Access, or move it to the Trash in Finder."))
            } catch {
                skip(error.localizedDescription)
            }
        }
        return (receipt, skipped)
    }

    // MARK: Undo and erase

    public func undo(_ receipt: Receipt) throws -> (receipt: Receipt, skipped: [Skipped]) {
        try update(receipt, to: .restored) { item in
            let original = URL(filePath: item.original)
            guard lstatError(item.original) == ENOENT else {
                throw Problem(localized("A newer copy is already in its place, so this one stays in the Trash."))
            }
            try FileManager.default.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let objection = Safety.objection(toRestoring: original, on: machine) { throw Problem(objection) }
            try FileManager.default.moveItem(at: URL(filePath: item.trashed), to: original)
        }
    }

    public func erase(_ receipt: Receipt) throws -> (receipt: Receipt, skipped: [Skipped]) {
        try update(receipt, to: .erased) { item in
            do {
                try FileManager.default.removeItem(atPath: item.trashed)
            } catch {
                // Go marks its downloads read-only, which blocks removal of the folders around them.
                unlock(item.trashed)
                try FileManager.default.removeItem(atPath: item.trashed)
            }
        }
    }

    private struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private func update(_ receipt: Receipt, to state: Receipt.State, action: (Receipt.Item) throws -> Void) throws -> (receipt: Receipt, skipped: [Skipped]) {
        var receipt = receipt
        var skipped: [Skipped] = []
        for index in receipt.items.indices where receipt.items[index].state == .trashed {
            let item = receipt.items[index]
            if lstatError(item.trashed) == ENOENT { continue }
            do {
                // The receipt is a plain file and the Trash belongs to the person, so prove this is the item we moved.
                let folder = URL(filePath: item.trashed).deletingLastPathComponent()
                let trashNames: Set = [".Trash", ".Trashes"]
                guard realPath(folder.path) == folder.path,
                      trashNames.contains(folder.lastPathComponent) || trashNames.contains(folder.deletingLastPathComponent().lastPathComponent),
                      FileIdentity(item.trashed) == item.identity else {
                    throw Problem(localized("The item in the Trash is not the one Clean Mac moved, or macOS will not let us check. Full Disk Access may help."))
                }
                try action(item)
                receipt.items[index].state = state
            } catch {
                skipped.append(Skipped(title: item.title, reason: error.localizedDescription))
            }
            try save(receipt)
        }
        return (receipt, skipped)
    }

    private func unlock(_ path: String) {
        walk([path], stop: StopFlag()) { entry, info in
            if info.st_mode & S_IFMT == S_IFDIR { chmod(entry.pointee.fts_path, 0o700) }
            return true
        }
    }

    // MARK: Receipts

    /// Newest first.
    public func history() -> [Receipt] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        return files.compactMap { try? decoder.decode(Receipt.self, from: Data(contentsOf: $0)) }
            .filter { !$0.items.isEmpty }
            .sorted { $0.date > $1.date }
    }

    private func file(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).json") }

    private func save(_ receipt: Receipt) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(receipt).write(to: file(receipt.id), options: .atomic)
    }
}
