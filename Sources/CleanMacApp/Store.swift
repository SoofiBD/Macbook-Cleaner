import CleanCore
import SwiftUI

@MainActor @Observable
final class Store {
    enum Page: Hashable { case space, apps, history }

    struct Row: Identifiable {
        var id: String { name }
        let name: String
        let why: String
        let items: [Finding]
        let bytes: Int64
    }

    struct Result {
        let receipt: Receipt
        let skipped: [Skipped]
    }

    let machine = Machine.current
    var page = Page.space

    private(set) var findings: [Finding] = []
    private(set) var advice: [Advice] = []
    private(set) var disk: Machine.Disk
    private(set) var isScanning = false
    private(set) var isWorking = false
    private(set) var history: [Receipt] = []
    private(set) var apps: [InstalledApp]?
    private(set) var ignored: [String]
    var hasFullDiskAccess: Bool
    var selection: Set<String> = []
    /// The clean-up that just finished, until the person deals with it or dismisses it.
    var result: Result?
    var problem: String?

    private var scanTask: Task<Void, Never>?
    private var cleaner: Cleaner { Cleaner(machine: machine) }

    init() {
        disk = machine.disk()
        ignored = machine.ignored()
        hasFullDiskAccess = machine.hasFullDiskAccess
        history = Cleaner(machine: machine).history()
    }

    // MARK: Scan

    func scan() {
        scanTask?.cancel()
        findings = []
        advice = []
        selection = []
        isScanning = true
        refresh()
        scanTask = Task {
            // Shown all at once, so nothing moves under the pointer.
            var findings: [Finding] = []
            var advice: [Advice] = []
            for await event in Scanner(machine: machine).scan() {
                guard !Task.isCancelled else { return }
                switch event {
                case .found(let finding): findings.append(finding)
                case .advice(let item): advice.append(item)
                }
            }
            guard !Task.isCancelled else { return }
            self.findings = findings
            self.advice = advice
            isScanning = false
        }
    }

    func refresh() {
        disk = machine.disk()
        hasFullDiskAccess = machine.hasFullDiskAccess
        history = cleaner.history()
    }

    func rows(for cost: Cost) -> [Row] {
        Dictionary(grouping: findings.filter { $0.cost == cost }, by: \.group).map { name, items in
            Row(name: name, why: items[0].why, items: items.sorted { $0.bytes > $1.bytes }, bytes: items.total)
        }.sorted { $0.bytes > $1.bytes }
    }

    // MARK: Selection

    var selected: [Finding] { findings.filter { selection.contains($0.id) } }

    /// The most the handle can reach: everything we may pick, plus personal things already ticked by hand.
    var reachable: Int64 { findings.filter { !$0.busy && ($0.cost != .yours || selection.contains($0.id)) }.total }

    /// Ticks the least costly things that free `target` bytes. Personal things ticked by hand stay ticked.
    func aim(for target: Int64) {
        let chosen = selected.filter { $0.cost == .yours }
        let picked = Planner.pick(from: findings, toFree: target - chosen.total)
        selection = Set((chosen + picked).map(\.id))
    }

    func isSelected(_ finding: Finding) -> Binding<Bool> {
        Binding {
            self.selection.contains(finding.id)
        } set: { on in
            if on, !finding.busy { self.selection.insert(finding.id) } else { self.selection.remove(finding.id) }
        }
    }

    // MARK: Changes

    func trash(_ items: [Finding]) {
        perform { cleaner in try cleaner.trash(items) } then: { store, result in
            let moved = Set(result.receipt.items.map(\.original))
            store.findings.removeAll { moved.contains($0.id) }
            store.apps?.removeAll { moved.contains($0.id) }
            store.selection = []
        }
    }

    func undo(_ receipt: Receipt) {
        perform { cleaner in try cleaner.undo(receipt) } then: { store, result in
            store.showOnlyIfSkipped(result)
            store.apps = nil
            store.scan()
        }
    }

    func erase(_ receipt: Receipt) {
        perform { cleaner in try cleaner.erase(receipt) } then: { store, result in store.showOnlyIfSkipped(result) }
    }

    private func showOnlyIfSkipped(_ result: Result) {
        if result.skipped.isEmpty { self.result = nil }
    }

    private func perform(_ work: @escaping @Sendable (Cleaner) throws -> (receipt: Receipt, skipped: [Skipped]),
                         then finish: @escaping (Store, Result) -> Void) {
        guard !isWorking else { return }
        isWorking = true
        let cleaner = cleaner
        Task {
            do {
                let output = try await Task.detached { try work(cleaner) }.value
                let result = Result(receipt: output.receipt, skipped: output.skipped)
                self.result = result
                finish(self, result)
            } catch {
                problem = error.localizedDescription
            }
            isWorking = false
            refresh()
        }
    }

    // MARK: Ignored places

    func ignore(_ finding: Finding) {
        setIgnored(ignored + [finding.id])
        findings.removeAll { $0.id == finding.id }
        selection.remove(finding.id)
    }

    func stopIgnoring(_ path: String) {
        setIgnored(ignored.filter { $0 != path })
        scan()
    }

    private func setIgnored(_ paths: [String]) {
        do {
            try machine.setIgnored(paths)
            ignored = machine.ignored()
        } catch { problem = error.localizedDescription }
    }

    // MARK: Apps

    func loadApps() async {
        guard apps == nil else { return }
        let catalog = AppCatalog(machine: machine)
        apps = await Task.detached { catalog.apps() }.value
    }

    func pieces(of app: InstalledApp) async -> [Finding] {
        let catalog = AppCatalog(machine: machine)
        return await Task.detached { catalog.pieces(of: app) }.value
    }
}

extension [Finding] {
    var total: Int64 { reduce(0) { $0 + $1.bytes } }
}

extension Cost {
    var title: LocalizedStringKey {
        switch self {
        case .nothing: "Nothing to lose"
        case .time: "Costs a little time"
        case .yours: "Only you can decide"
        }
    }

    var explanation: LocalizedStringKey {
        switch self {
        case .nothing: "Apps make these again on their own. You will not notice."
        case .time: "Downloaded or built again the next time you need it."
        case .yours: "Nothing can recreate these, so Clean Mac never picks them for you."
        }
    }

    var color: Color {
        switch self {
        case .nothing: .teal
        case .time: .orange
        case .yours: .pink
        }
    }
}
