import Foundation

public enum Planner {
    /// The least costly set of findings that frees at least `target` bytes, or everything eligible if that is not enough.
    /// Order: free before slow, untouched for two weeks before recent, big before small. Never picks `.yours` or busy items.
    public static func pick(from findings: [Finding], toFree target: Int64, now: Date = .now) -> [Finding] {
        guard target > 0 else { return [] }
        let recent = now.addingTimeInterval(-14 * 86_400)
        func rank(_ f: Finding) -> (Int, Int, Int64, String) {
            (f.cost.rawValue, f.lastUsed > recent ? 1 : 0, -f.bytes, f.id)
        }
        let eligible = findings.filter { $0.cost != .yours && !$0.busy }.sorted { rank($0) < rank($1) }

        var picked: [Finding] = []
        var sum: Int64 = 0
        for finding in eligible where sum < target {
            picked.append(finding)
            sum += finding.bytes
        }
        // A big late pick can make earlier or costlier ones unnecessary. Drop the costliest first.
        for finding in picked.reversed() where sum - finding.bytes >= target {
            picked.removeAll { $0.id == finding.id }
            sum -= finding.bytes
        }
        return picked
    }
}
