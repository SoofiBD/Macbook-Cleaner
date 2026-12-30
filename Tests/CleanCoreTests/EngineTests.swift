import Foundation
import Testing
@testable import CleanCore

/// A throwaway home folder. Its Trash is inside it, so tests never touch the real one.
final class Home {
    let machine: Machine
    var url: URL { machine.home }

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cleanmac-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        machine = .sandbox(home: folder)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func file(_ path: String, bytes: Int = 2_000_000, daysOld: Int = 0) throws -> URL {
        let target = url.appending(path: path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: target)
        let date = Date.now.addingTimeInterval(-86_400 * Double(daysOld))
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: target.path)
        return target
    }

    func plist(_ path: String, _ contents: [String: Any]) throws {
        let target = try file(path, bytes: 0)
        try PropertyListSerialization.data(fromPropertyList: contents, format: .xml, options: 0).write(to: target)
    }

    func app(_ name: String, id: String) throws {
        try plist("Applications/\(name).app/Contents/Info.plist", ["CFBundleIdentifier": id])
    }

    func scan() async -> [Finding] {
        var found: [Finding] = []
        for await case .found(let finding) in Scanner(machine: machine).scan() { found.append(finding) }
        return found
    }

    func finding(_ path: String) async throws -> Finding {
        try #require(await scan().first { $0.url == url.appending(path: path) }, "\(path) was not found by the scan")
    }

    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: url.appending(path: path).path) }

    func git(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments = ["-C", url.appending(path: "Code/app").path, "-c", "user.name=t", "-c", "user.email=t@t"] + arguments
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }
}

func paths(_ findings: [Finding], in home: Home) -> Set<String> {
    Set(findings.map { String($0.id.dropFirst(home.url.path.count + 1)) })
}

@Suite struct ScanTests {
    @Test func sortsPlacesByWhatRemovingThemCosts() async throws {
        let home = try Home()
        try home.file("Library/Caches/com.example.app/data")
        try home.file("Library/Caches/pip/data")
        try home.file("Library/MobileSync/Backup/device/data")
        let costs = Dictionary(uniqueKeysWithValues: await home.scan().map { ($0.url.lastPathComponent, $0.cost) })
        #expect(costs == ["com.example.app": .nothing, "pip": .time, "device": .yours])
    }

    @Test func leavesSystemLoginAndHistoryDataAlone() async throws {
        let home = try Home()
        try home.file("Library/Caches/com.apple.Safari/data")
        try home.file("Library/Caches/JetBrains/IntelliJIdea2026.1/LocalHistory/changes")
        try home.file("Library/Caches/JetBrains/IntelliJIdea2026.1/index/data")
        try home.file(".cache/huggingface/token")
        try home.file(".cache/huggingface/hub/model")
        let expected: Set = ["Library/Caches/JetBrains/IntelliJIdea2026.1/index", ".cache/huggingface/hub"]
        #expect(paths(await home.scan(), in: home) == expected)
    }

    @Test func neverReportsTheSameBytesTwice() async throws {
        let home = try Home()
        try home.file("Library/Caches/Google/Chrome/data")
        try home.file("Library/Caches/Google/Other/data")
        #expect(paths(await home.scan(), in: home) == ["Library/Caches/Google/Chrome"])
    }

    @Test func offersBuildFoldersOnlyBesideTheirProjectFile() async throws {
        let home = try Home()
        try home.file("Code/web/package.json", bytes: 2)
        try home.file("Code/web/node_modules/dep/index.js", bytes: 12_000_000)
        try home.file("Code/notes/node_modules/dep/index.js", bytes: 12_000_000)
        #expect(paths(await home.scan(), in: home) == ["Code/web/node_modules"])
    }

    @Test func neverOffersBuildFoldersThatGitTracks() async throws {
        let home = try Home()
        try home.file("Code/app/go.mod", bytes: 2)
        try home.file("Code/app/vendor/dep.go", bytes: 12_000_000)
        #expect(await home.scan().isEmpty, "vendor could be source code when there is no Git repository")

        try home.git("init", "-q")
        try home.git("add", "go.mod")
        #expect(paths(await home.scan(), in: home) == ["Code/app/vendor"])

        try home.git("add", "vendor")
        #expect(await home.scan().isEmpty)

        try home.git("update-index", "--index-version", "4")
        #expect(await home.scan().isEmpty, "a compressed index cannot be searched, so assume tracked")
    }

    @Test func findsInstallersAndBackgroundItemsWithoutAProgram() async throws {
        let home = try Home()
        try home.file("Downloads/Tool.dmg", bytes: 12_000_000)
        try home.file("Downloads/thesis.pdf", bytes: 12_000_000)
        try home.plist("Library/LaunchAgents/com.gone.plist", ["ProgramArguments": ["/bin/bash", "/nowhere/clean_mac.sh"]])
        try home.plist("Library/LaunchAgents/com.fine.plist", ["ProgramArguments": ["/bin/bash", "-c", "true"]])
        try home.plist("Library/LaunchAgents/com.away.plist", ["Program": "/Volumes/Disk/tool"])
        #expect(paths(await home.scan(), in: home) == ["Downloads/Tool.dmg", "Library/LaunchAgents/com.gone.plist"])
    }

    @Test func recognisesDataFromRemovedApps() async throws {
        let home = try Home()
        try home.app("Editor", id: "com.maker.editor")
        try home.file("Library/Application Support/com.gone.tool/data")
        try home.file("Library/Application Support/com.maker.helper/data")
        try home.file("Library/Application Support/Something/data")
        #expect(paths(await home.scan(), in: home) == ["Library/Application Support/com.gone.tool"])
    }

    @Test func respectsIgnoredFolders() async throws {
        let home = try Home()
        try home.file("Library/Caches/one/data")
        try home.file("Library/Caches/two/data")
        try home.machine.setIgnored([home.url.appending(path: "Library/Caches/one").path])
        #expect(paths(await home.scan(), in: home) == ["Library/Caches/two"])
    }

    @Test func countsHardLinksOnce() throws {
        let home = try Home()
        let original = try home.file("data/a", bytes: 4_000_000)
        try FileManager.default.linkItem(at: original, to: home.url.appending(path: "data/b"))
        #expect(measure(home.url.appending(path: "data").path).bytes < 5_000_000)
    }
}

@Suite struct PlannerTests {
    func finding(_ name: String, _ cost: Cost, _ bytes: Int64, daysOld: Double = 60, busy: Bool = false) -> Finding {
        Finding(url: URL(filePath: "/x/\(name)"), title: name, group: "", why: "", cost: cost, bytes: bytes,
                lastUsed: .now.addingTimeInterval(-daysOld * 86_400), busy: busy,
                identity: FileIdentity("/")!, owner: nil, guardPath: "")
    }

    func names(_ findings: [Finding]) -> [String] { findings.map(\.title).sorted() }

    @Test func takesFreeThingsBeforeSlowOnes() {
        let all = [finding("npm", .time, 100), finding("cache", .nothing, 10)]
        #expect(names(Planner.pick(from: all, toFree: 5)) == ["cache"])
        #expect(names(Planner.pick(from: all, toFree: 50)) == ["npm"], "the cache adds nothing once npm is needed")
        #expect(names(Planner.pick(from: all, toFree: 105)) == ["cache", "npm"])
    }

    @Test func prefersWhatHasNotBeenTouchedLately() {
        let all = [finding("today", .time, 100, daysOld: 0), finding("old", .time, 50)]
        #expect(names(Planner.pick(from: all, toFree: 40)) == ["old"])
    }

    @Test func neverPicksPersonalOrBusyItems() {
        let all = [finding("backup", .yours, 1000), finding("open", .nothing, 1000, busy: true), finding("cache", .nothing, 1)]
        #expect(names(Planner.pick(from: all, toFree: 500)) == ["cache"])
    }

    @Test func picksNothingForNothing() {
        #expect(Planner.pick(from: [finding("cache", .nothing, 1)], toFree: 0).isEmpty)
    }
}

@Suite struct CleanerTests {
    let path = "Library/Caches/com.example.app"

    @Test func undoPutsEverythingBack() async throws {
        let home = try Home()
        try home.file("\(path)/data")
        let cleaner = Cleaner(machine: home.machine)

        let moved = try cleaner.trash([try await home.finding(path)])
        #expect(moved.skipped.isEmpty)
        #expect(!home.exists(path) && home.exists(".Trash/com.example.app/data"))
        #expect(cleaner.history().map(\.id) == [moved.receipt.id])

        let undone = try cleaner.undo(try #require(cleaner.history().first))
        #expect(undone.skipped.isEmpty)
        #expect(home.exists("\(path)/data"))
        #expect(cleaner.history().first?.items.first?.state == .restored)
    }

    @Test func undoNeverOverwritesANewerCopy() async throws {
        let home = try Home()
        try home.file("\(path)/data")
        let cleaner = Cleaner(machine: home.machine)
        let moved = try cleaner.trash([try await home.finding(path)])
        try home.file("\(path)/new")
        #expect(try cleaner.undo(moved.receipt).skipped.count == 1)
        #expect(home.exists("\(path)/new") && home.exists(".Trash/com.example.app/data"))
    }

    @Test func eraseRemovesOnlyWhatItMoved() async throws {
        let home = try Home()
        try home.file("\(path)/data")
        let cleaner = Cleaner(machine: home.machine)
        let moved = try cleaner.trash([try await home.finding(path)])
        // The person empties the Trash and later throws away something with the same name.
        try FileManager.default.removeItem(at: home.url.appending(path: ".Trash/com.example.app"))
        try home.file(".Trash/com.example.app/precious")
        #expect(try cleaner.erase(moved.receipt).skipped.count == 1)
        #expect(home.exists(".Trash/com.example.app/precious"))
    }

    @Test func eraseHandlesReadOnlyFolders() async throws {
        let home = try Home()
        let file = try home.file("go/pkg/mod/lib/code.go")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: file.deletingLastPathComponent().path)
        let cleaner = Cleaner(machine: home.machine)
        let erased = try cleaner.erase(try cleaner.trash([try await home.finding("go/pkg/mod")]).receipt)
        #expect(erased.skipped.isEmpty && !home.exists(".Trash/mod"))
    }

    @Test func eraseRefusesAForgedReceipt() async throws {
        let home = try Home()
        let precious = try home.file("Documents/thesis.pdf")
        let forged = Receipt(id: UUID(), date: .now, items: [Receipt.Item(
            id: UUID(), title: "x", original: precious.path, trashed: precious.path, bytes: 1, state: .trashed,
            identity: try #require(FileIdentity(precious.path)))])
        #expect(try Cleaner(machine: home.machine).erase(forged).skipped.count == 1)
        #expect(home.exists("Documents/thesis.pdf"))
    }

    @Test func skipsWhatChangedSinceTheScan() async throws {
        let home = try Home()
        try home.file("\(path)/data")
        let finding = try await home.finding(path)
        try FileManager.default.removeItem(at: finding.url)
        try home.file("\(path)/different")
        let result = try Cleaner(machine: home.machine).trash([finding])
        #expect(result.receipt.items.isEmpty && result.skipped.count == 1 && home.exists("\(path)/different"))
    }

    @Test func skipsFilesThatAreOpen() async throws {
        let home = try Home()
        let file = try home.file("\(path)/data")
        let before = try await home.finding(path)
        #expect(!before.busy)

        let reader = Process()
        reader.executableURL = URL(filePath: "/usr/bin/tail")
        reader.arguments = ["-f", file.path]
        reader.standardOutput = FileHandle.nullDevice
        try reader.run()
        defer { reader.terminate() }
        for _ in 0..<50 where !Activity().isBusy(owner: nil, guardPath: before.id) { try await Task.sleep(for: .milliseconds(50)) }

        #expect(try await home.finding(path).busy)
        #expect(try Cleaner(machine: home.machine).trash([before]).skipped.count == 1)
        #expect(home.exists("\(path)/data"))
    }

    /// Uses the Mac's own Trash with a file made here. Off by default: CLEANMAC_REAL_TRASH=1 swift test
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CLEANMAC_REAL_TRASH"] == "1"))
    func worksWithTheRealTrash() throws {
        let machine = Machine.current
        let folder = machine.home.appending(path: "Library/Caches/cleanmac-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("test".utf8).write(to: folder.appending(path: "data"))
        let finding = Finding(url: folder, title: "test", group: "", why: "", cost: .nothing, bytes: 4, lastUsed: .now, busy: false,
                              identity: try #require(FileIdentity(folder.path)), owner: nil, guardPath: folder.path)
        let cleaner = Cleaner(machine: machine)

        let first = try cleaner.trash([finding])
        defer { try? FileManager.default.removeItem(at: machine.supportFolder.appending(path: "Receipts/\(first.receipt.id.uuidString).json")) }
        #expect(first.skipped.map(\.reason) == [] && lstatError(folder.path) == ENOENT)
        #expect(try cleaner.undo(first.receipt).skipped.map(\.reason) == [])
        #expect(try Data(contentsOf: folder.appending(path: "data")) == Data("test".utf8))

        let second = try cleaner.trash([finding])
        defer { try? FileManager.default.removeItem(at: machine.supportFolder.appending(path: "Receipts/\(second.receipt.id.uuidString).json")) }
        #expect(try cleaner.erase(second.receipt).skipped.map(\.reason) == [])
        #expect(second.receipt.items.allSatisfy { lstatError($0.trashed) == ENOENT })
    }

    @Test func movesNothingWithoutAReceipt() async throws {
        let home = try Home()
        try home.file("\(path)/data")
        let finding = try await home.finding(path)
        try home.file("Library/Application Support/Clean Mac", bytes: 1) // A file where the folder should go.
        #expect(throws: (any Error).self) { try Cleaner(machine: home.machine).trash([finding]) }
        #expect(home.exists("\(path)/data"))
    }
}

@Suite struct SafetyTests {
    @Test(arguments: ["Documents", "Library", "Library/Caches", "Library/Keychains/login", "Library/Mail/V10",
                      "Library/Caches/com.apple.Safari", "Library/Mobile Documents/x", ".Trash/x"])
    func refusesProtectedPlaces(_ path: String) throws {
        let home = try Home()
        try home.file("\(path)/file", bytes: 1)
        #expect(Safety.objection(to: home.url.appending(path: path), on: home.machine) != nil)
    }

    @Test func refusesLinksAndEverythingOutsideHome() throws {
        let home = try Home()
        try home.file("Documents/real/file", bytes: 1)
        try home.file("Library/Caches/placeholder", bytes: 1)
        let link = home.url.appending(path: "Library/Caches/link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: home.url.appending(path: "Documents/real"))
        #expect(Safety.objection(to: link, on: home.machine) != nil)
        #expect(Safety.objection(to: link.appending(path: "file"), on: home.machine) != nil)
        #expect(Safety.objection(to: URL(filePath: "/usr/bin/true"), on: home.machine) != nil)
        #expect(Safety.objection(to: home.url.deletingLastPathComponent(), on: home.machine) != nil)
        #expect(Safety.objection(to: home.url.appending(path: "Library/Caches/placeholder"), on: home.machine) == nil)
    }
}

@Suite struct AppTests {
    @Test func collectsExactlyWhatBelongsToTheApp() async throws {
        let home = try Home()
        try home.app("Editor", id: "com.maker.editor")
        try home.file("Library/Application Support/Editor/data")
        try home.file("Library/Preferences/com.maker.editor.plist")
        try home.file("Library/Group Containers/TEAM.com.maker.editor/data")
        try home.file("Library/Application Support/Editor Pro/data")
        try home.file("Library/Preferences/com.maker.editor2.plist")
        let catalog = AppCatalog(machine: home.machine)
        let app = try #require(catalog.apps().first)
        let expected: Set = ["Applications/Editor.app", "Library/Application Support/Editor",
                             "Library/Preferences/com.maker.editor.plist", "Library/Group Containers/TEAM.com.maker.editor"]
        #expect(paths(catalog.pieces(of: app), in: home) == expected)
    }

    @Test func keepsDataThatAnotherCopyStillUses() throws {
        let home = try Home()
        try home.app("Editor", id: "com.maker.editor")
        try home.app("Editor Beta", id: "com.maker.editor")
        try home.file("Library/Preferences/com.maker.editor.plist")
        let catalog = AppCatalog(machine: home.machine)
        let app = try #require(catalog.apps().first)
        #expect(catalog.pieces(of: app).map(\.url) == [app.url])
    }

    @Test func hidesAppleApps() throws {
        let home = try Home()
        try home.app("Pages", id: "com.apple.iWork.Pages")
        #expect(AppCatalog(machine: home.machine).apps().isEmpty)
    }
}
