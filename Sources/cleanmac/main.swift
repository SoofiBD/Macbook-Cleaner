import CleanCore
import Foundation

let usage = """
cleanmac \(cleanMacVersion)

  cleanmac                 Show what is using space and what each thing costs to remove
  cleanmac --json          The same, for scripts
  cleanmac free 20GB       Pick the least costly things that free 20 GB, then ask
  cleanmac free 20GB -y    The same without asking
  cleanmac undo            Put back everything from the last clean-up
  cleanmac erase           Erase the last clean-up from the Trash, which frees the space

Things only you can decide about are listed but never picked.
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("cleanmac: \(message)\n".utf8))
    exit(1)
}

func parseSize(_ text: String) -> Int64? {
    guard let match = text.uppercased().wholeMatch(of: /([0-9]+(?:\.[0-9]+)?)(MB|GB|TB|M|G|T)/), let number = Double(match.1) else { return nil }
    let units: [Character: Double] = ["M": 1e6, "G": 1e9, "T": 1e12]
    let bytes = number * (match.2.first.flatMap { units[$0] } ?? 0)
    return bytes > 0 && bytes < 1e18 ? Int64(bytes) : nil
}

func confirm(_ question: String) -> Bool {
    print("\(question) [y/N] ", terminator: "")
    return ["y", "yes"].contains(readLine()?.lowercased() ?? "")
}

func scan() async -> (findings: [Finding], advice: [Advice]) {
    var findings: [Finding] = []
    var advice: [Advice] = []
    let showsProgress = isatty(STDERR_FILENO) == 1
    for await event in Scanner(machine: .current).scan() {
        switch event {
        case .found(let finding): findings.append(finding)
        case .advice(let item): advice.append(item)
        }
        if showsProgress {
            FileHandle.standardError.write(Data("\r\u{1B}[KScanning, \(findings.count) found".utf8))
        }
    }
    if showsProgress { FileHandle.standardError.write(Data("\r\u{1B}[K".utf8)) }
    return (findings.sorted { $0.bytes > $1.bytes }, advice)
}

func column(_ bytes: Int64) -> String {
    let text = bytes.asSize
    return String(repeating: " ", count: max(0, 10 - text.count)) + text
}

func report(_ skipped: [Skipped]) {
    for item in skipped { print("  Skipped \(item.title): \(item.reason)") }
}

func lastReceipt() -> Receipt {
    guard let receipt = Cleaner(machine: .current).history().first(where: { !$0.waiting.isEmpty }) else {
        fail("nothing from an earlier clean-up is in the Trash")
    }
    return receipt
}

var arguments = Array(CommandLine.arguments.dropFirst())
let assumeYes = arguments.contains { ["-y", "--yes"].contains($0) }
arguments.removeAll { ["-y", "--yes"].contains($0) }
let cleaner = Cleaner(machine: .current)

do {
    switch arguments.first {
    case nil:
        let (findings, advice) = await scan()
        let titles: [Cost: String] = [.nothing: "Nothing to lose", .time: "Costs a little time", .yours: "Only you can decide"]
        for cost in Cost.allCases {
            let groups = Dictionary(grouping: findings.filter { $0.cost == cost }, by: \.group)
                .map { (name: $0.key, items: $0.value, bytes: $0.value.reduce(0) { $0 + $1.bytes }) }
                .sorted { $0.bytes > $1.bytes }
            guard !groups.isEmpty else { continue }
            print("\n\(titles[cost]!)")
            for group in groups {
                let detail = group.items.count == 1 ? group.items[0].title : "\(group.items.count) items"
                print("\(column(group.bytes))  \(group.name) (\(detail))")
            }
        }
        if !advice.isEmpty { print("\nManaged by other tools") }
        for item in advice { print("\(column(item.bytes))  \(item.title): \(item.command)") }
        print("\n\(column(Machine.current.disk().free))  free now")

    case "--json":
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        print(String(decoding: try encoder.encode(await scan().findings), as: UTF8.self))

    case "free":
        guard arguments.count == 2, let target = parseSize(arguments[1]) else { fail("say how much, for example: cleanmac free 20GB") }
        let picked = Planner.pick(from: await scan().findings, toFree: target)
        let sum = picked.reduce(0) { $0 + $1.bytes }
        guard !picked.isEmpty else { fail("found nothing that is safe to pick for you") }
        for finding in picked { print("\(column(finding.bytes))  \(finding.group): \(finding.title)") }
        print("\(column(sum))  in total")
        if sum < target { print("That is everything Clean Mac can pick for you. The rest is up to you: run cleanmac to see it.") }
        guard assumeYes || confirm("Move these to the Trash?") else { exit(0) }

        let result = try cleaner.trash(picked)
        report(result.skipped)
        guard !result.receipt.items.isEmpty else { fail("nothing was moved") }
        print("Moved \(result.receipt.bytes.asSize) to the Trash.")
        print("Run cleanmac erase to free the space, or cleanmac undo to put it back.")

    case "undo":
        let result = try cleaner.undo(lastReceipt())
        report(result.skipped)
        print("Put back \(result.receipt.items.filter { $0.state == .restored }.count) items.")

    case "erase":
        let receipt = lastReceipt()
        let bytes = receipt.waiting.reduce(0) { $0 + $1.bytes }
        guard assumeYes || confirm("Erase \(receipt.waiting.count) items (\(bytes.asSize)) for good? This cannot be undone.") else { exit(0) }
        let result = try cleaner.erase(receipt)
        report(result.skipped)
        print("Erased \(result.receipt.items.filter { $0.state == .erased }.count) items.")

    case "--version": print(cleanMacVersion)
    case "--help", "-h", "help": print(usage)
    default: fail("unknown command \(arguments[0])\n\n\(usage)")
    }
} catch {
    fail(error.localizedDescription)
}
