import CleanCore
import SwiftUI

struct SpaceView: View {
    @Environment(Store.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            header.padding(24)
            Divider()
            if store.isScanning {
                ProgressView("Scanning").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.findings.isEmpty && store.advice.isEmpty {
                ContentUnavailableView("Nothing worth removing", systemImage: "checkmark.circle",
                                       description: Text("Clean Mac looked everywhere it is allowed to and found nothing to clean up."))
            } else {
                list
            }
            if store.result == nil { footer }
        }
        .navigationTitle("Free up space")
        .toolbar {
            Button("Scan Again", systemImage: "arrow.clockwise") { store.scan() }
                .disabled(store.isScanning || store.isWorking)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(store.disk.free.asSize) free").font(.largeTitle.weight(.semibold))
                    .foregroundStyle(store.selection.isEmpty ? .primary : .secondary)
                if !store.selection.isEmpty {
                    Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityLabel("becomes")
                    Text(verbatim: (store.disk.free + store.selected.total).asSize)
                        .font(.largeTitle.weight(.semibold))
                }
            }
            .monospacedDigit()
            DiskBar()
            Text("Drag the handle left to say how much space you want. Clean Mac ticks the least costly things first.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var list: some View {
        List {
            ForEach(Cost.allCases, id: \.self) { cost in
                let rows = store.rows(for: cost)
                if !rows.isEmpty {
                    Section {
                        ForEach(rows) { RowView(row: $0) }
                    } header: {
                        SectionHeader(cost: cost, bytes: rows.reduce(0) { $0 + $1.bytes })
                    }
                }
            }
            if !store.advice.isEmpty {
                Section {
                    ForEach(store.advice) { AdviceView(advice: $0) }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Managed by other tools").font(.headline).foregroundStyle(.primary)
                        Text("Clean Mac does not touch these. Run the command yourself if you want the space.").font(.callout)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .listStyle(.inset)
        .disabled(store.isWorking)
    }

    private var footer: some View {
        HStack {
            if store.selection.isEmpty {
                Text("Nothing ticked yet").foregroundStyle(.secondary)
            } else {
                Text("^[\(store.selection.count) item](inflect: true), \(store.selected.total.asSize)").monospacedDigit()
                Button("Clear") { store.selection = [] }.buttonStyle(.link)
            }
            Spacer()
            if store.isWorking { ProgressView().controlSize(.small) }
            Button("Move to Trash") { store.trash(store.selected) }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(store.selection.isEmpty || store.isWorking)
        }
        .padding(16)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

/// The whole disk in one strip: what stays, what is about to go, and what is free. The edge of the free part can be dragged.
private struct DiskBar: View {
    @Environment(Store.self) private var store
    private let height: CGFloat = 40

    var body: some View {
        GeometryReader { proxy in
            let perByte = proxy.size.width / CGFloat(max(store.disk.total, 1))
            let selected = store.selected
            let going = CGFloat(selected.total) * perByte
            let free = CGFloat(store.disk.free) * perByte
            let used = max(0, proxy.size.width - free - going)

            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    Color.secondary.opacity(0.45).frame(width: used)
                    ForEach(Cost.allCases, id: \.self) { cost in
                        cost.color.frame(width: CGFloat(selected.filter { $0.cost == cost }.total) * perByte)
                    }
                    Color.secondary.opacity(0.12)
                }
                .frame(height: height)
                .clipShape(.rect(cornerRadius: 8))

                Capsule().fill(.white).stroke(.black.opacity(0.25), lineWidth: 1)
                    .frame(width: 10, height: height + 12)
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                    .offset(x: min(max(used - 5, 0), proxy.size.width - 10))
                    .opacity(store.reachable > 0 ? 1 : 0)
            }
            .overlay {
                DragSurface { x in
                    let target = Int64(max(0, proxy.size.width - free - x) / perByte)
                    store.aim(for: min(target, store.reachable))
                }
                .allowsHitTesting(!store.isWorking)
            }
        }
        .frame(height: height + 12)
        .focusable(!store.isWorking)
        .onMoveCommand { direction in
            switch direction {
            case .left: step(1)
            case .right: step(-1)
            default: break
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Space to free")
        .accessibilityValue(Text(verbatim: store.selected.total.asSize))
        .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
    }

    private func step(_ direction: Int64) {
        guard !store.isWorking else { return }
        let size = max(store.reachable / 20, 1)
        store.aim(for: min(max(0, store.selected.total + direction * size), store.reachable))
    }
}

/// Reports the horizontal position while the mouse is down. AppKit gives us the resize cursor and works on the first click.
private struct DragSurface: NSViewRepresentable {
    let onDrag: (CGFloat) -> Void

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.onDrag = onDrag }

    final class Surface: NSView {
        var onDrag: (CGFloat) -> Void = { _ in }

        override func mouseDown(with event: NSEvent) { report(event) }
        override func mouseDragged(with event: NSEvent) { report(event) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

        private func report(_ event: NSEvent) { onDrag(convert(event.locationInWindow, from: nil).x) }
    }
}

private struct SectionHeader: View {
    let cost: Cost
    let bytes: Int64

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(cost.color).frame(width: 9, height: 9).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(cost.title).font(.headline).foregroundStyle(.primary)
                Text(cost.explanation).font(.callout)
            }
            Spacer()
            Text(verbatim: bytes.asSize).font(.headline).foregroundStyle(.primary).monospacedDigit()
        }
        .padding(.vertical, 6)
    }
}

private struct RowView: View {
    @Environment(Store.self) private var store
    let row: Store.Row

    var body: some View {
        if row.items.count == 1 {
            ItemLine(finding: row.items[0], title: "\(row.name): \(row.items[0].title)", detail: row.why)
        } else {
            DisclosureGroup {
                ForEach(row.items) { ItemLine(finding: $0, title: $0.title, detail: nil) }
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    Toggle(sources: row.items.filter { !$0.busy }.map(store.isSelected), isOn: \.self) {
                        LineLabel(title: row.name, detail: row.why)
                    }
                    .disabled(row.items.allSatisfy(\.busy))
                    Spacer()
                    Text("^[\(row.items.count) item](inflect: true)").foregroundStyle(.secondary)
                    SizeText(bytes: row.bytes)
                }
                .padding(.vertical, 4)
            }
        }
    }
}

private struct ItemLine: View {
    @Environment(Store.self) private var store
    let finding: Finding
    let title: String
    let detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Toggle(isOn: store.isSelected(finding)) { LineLabel(title: title, detail: detail) }
                .disabled(finding.busy)
            Spacer()
            Group {
                if finding.busy {
                    Text("In use now").help("Quit the app that uses it, then scan again.")
                } else {
                    Text(finding.lastUsed, format: .relative(presentation: .named)).help("Last changed")
                }
            }
            .foregroundStyle(.secondary)
            SizeText(bytes: finding.bytes)
        }
        .padding(.vertical, 4)
        .help(Text(verbatim: finding.id))
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([finding.url]) }
            Button("Never Suggest This") { store.ignore(finding) }
        }
    }
}

struct LineLabel: View {
    let title: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title).lineLimit(1).truncationMode(.middle)
            if let detail { Text(verbatim: detail).font(.callout).foregroundStyle(.secondary) }
        }
        .padding(.leading, 4)
    }
}

struct SizeText: View {
    let bytes: Int64

    var body: some View {
        Text(verbatim: bytes.asSize).monospacedDigit().frame(width: 90, alignment: .trailing)
    }
}

private struct AdviceView: View {
    let advice: Advice

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: advice.title)
                Text(verbatim: advice.why).font(.callout).foregroundStyle(.secondary)
                Text(verbatim: advice.command).font(.callout.monospaced()).textSelection(.enabled)
            }
            Spacer()
            Button("Copy Command") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(advice.command, forType: .string)
            }
            SizeText(bytes: advice.bytes)
        }
        .padding(.vertical, 4)
    }
}
