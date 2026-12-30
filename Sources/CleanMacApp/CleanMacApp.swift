import CleanCore
import SwiftUI

@main
struct CleanMacApp: App {
    @State private var store = Store()

    var body: some Scene {
        Window("Clean Mac", id: "main") {
            RootView()
                .environment(store)
                .frame(minWidth: 820, minHeight: 560)
                .task { store.scan() }
        }
        .defaultSize(width: 980, height: 720)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Scan Again") { store.scan() }
                    .keyboardShortcut("r")
                    .disabled(store.isScanning || store.isWorking)
            }
        }

        Settings { SettingsView().environment(store) }
    }
}

struct RootView: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        NavigationSplitView {
            List(selection: $store.page) {
                Label("Free up space", systemImage: "internaldrive").tag(Store.Page.space)
                Label("Apps", systemImage: "square.grid.2x2").tag(Store.Page.apps)
                Label("History", systemImage: "clock.arrow.circlepath").tag(Store.Page.history)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
            .safeAreaInset(edge: .bottom) {
                if !store.hasFullDiskAccess { AccessNote() }
            }
        } detail: {
            Group {
                switch store.page {
                case .space: SpaceView()
                case .apps: AppsView()
                case .history: HistoryView()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let result = store.result { ResultBar(result: result) }
            }
        }
        .alert("Something went wrong", isPresented: Binding { store.problem != nil } set: { if !$0 { store.problem = nil } }) {
        } message: {
            Text(verbatim: store.problem ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.refresh() }
    }
}

/// Optional. The app works without it and says what it cannot see.
private struct AccessNote: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Some folders are hidden").font(.callout.weight(.medium))
            Text("Allow Full Disk Access to include device backups and data that belongs to other apps.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Link("Open System Settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                .font(.caption)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Says honestly that moving to the Trash has not freed anything yet, and offers both ways on.
private struct ResultBar: View {
    @Environment(Store.self) private var store
    let result: Store.Result
    @State private var isConfirming = false
    @State private var showsSkipped = false

    var body: some View {
        let waiting = result.receipt.waiting
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if waiting.isEmpty {
                    Text("Nothing was moved")
                } else {
                    Text("\(waiting.reduce(0) { $0 + $1.bytes }.asSize) is in the Trash")
                    Text("It still takes up space until you erase it.").font(.callout).foregroundStyle(.secondary)
                }
            }
            if !result.skipped.isEmpty {
                Button("^[\(result.skipped.count) item](inflect: true) skipped") { showsSkipped = true }
                    .buttonStyle(.link)
                    .popover(isPresented: $showsSkipped) { SkippedList(skipped: result.skipped) }
            }
            Spacer()
            if waiting.isEmpty {
                Button("Close") { store.result = nil }
            } else {
                Button("Keep in Trash") { store.result = nil }
                Button("Undo") { store.undo(result.receipt) }
                Button("Erase…") { isConfirming = true }.buttonStyle(.borderedProminent)
            }
        }
        .disabled(store.isWorking)
        .padding(16)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .eraseConfirmation(result.receipt, isPresented: $isConfirming)
    }
}

private struct SkippedList: View {
    let skipped: [Skipped]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(skipped) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.title)
                        Text(verbatim: item.reason).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 360).frame(maxHeight: 300)
    }
}

extension View {
    func eraseConfirmation(_ receipt: Receipt, isPresented: Binding<Bool>) -> some View {
        modifier(EraseConfirmation(receipt: receipt, isPresented: isPresented))
    }
}

private struct EraseConfirmation: ViewModifier {
    @Environment(Store.self) private var store
    let receipt: Receipt
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        let waiting = receipt.waiting
        content.confirmationDialog("Erase \(waiting.reduce(0) { $0 + $1.bytes }.asSize) for good?", isPresented: $isPresented) {
            Button("Erase", role: .destructive) { store.erase(receipt) }
        } message: {
            Text("This erases only the ^[\(waiting.count) item](inflect: true) Clean Mac moved, not the rest of your Trash. It cannot be undone.")
        }
    }
}

struct SettingsView: View {
    @Environment(Store.self) private var store

    var body: some View {
        Form {
            Section("Never suggest") {
                if store.ignored.isEmpty {
                    Text("Right-click anything in the list and choose Never Suggest This to keep it here.").foregroundStyle(.secondary)
                }
                ForEach(store.ignored, id: \.self) { path in
                    LabeledContent {
                        Button("Remove") { store.stopIgnoring(path) }
                    } label: {
                        Text(verbatim: path).lineLimit(1).truncationMode(.middle).help(Text(verbatim: path))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 320)
    }
}
