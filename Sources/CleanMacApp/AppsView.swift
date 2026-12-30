import CleanCore
import SwiftUI

struct AppsView: View {
    @Environment(Store.self) private var store
    @State private var search = ""
    @State private var removing: InstalledApp?

    var body: some View {
        Group {
            if let apps = store.apps {
                let shown = apps.filter { search.isEmpty || $0.name.localizedStandardContains(search) }
                List(shown) { app in
                    HStack(spacing: 12) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.id)).resizable().frame(width: 32, height: 32).accessibilityHidden(true)
                        Text(verbatim: app.name)
                        Spacer()
                        if let opened = app.lastOpened {
                            Text("Opened \(opened, format: .relative(presentation: .named))").foregroundStyle(.secondary)
                        }
                        SizeText(bytes: app.bytes)
                        Button("Uninstall…") { removing = app }
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
                .overlay { if shown.isEmpty { ContentUnavailableView.search(text: search) } }
            } else {
                ProgressView("Measuring your apps").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .searchable(text: $search, prompt: "Find an app")
        .navigationTitle("Apps")
        .task(id: store.apps == nil) { await store.loadApps() }
        .sheet(item: $removing) { UninstallSheet(app: $0) }
        .disabled(store.isWorking)
    }
}

/// Lists every file that would go along with the app, so nothing leaves unseen.
private struct UninstallSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let app: InstalledApp
    @State private var pieces: [Finding]?
    @State private var kept: Set<String> = []

    var body: some View {
        let going = (pieces ?? []).filter { !kept.contains($0.id) }
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Uninstall \(app.name)").font(.title2.weight(.semibold))
                Text("These files belong to the app. Untick anything you want to keep.").foregroundStyle(.secondary)
            }
            if let pieces {
                List(pieces) { piece in
                    HStack {
                        Toggle(isOn: Binding { !kept.contains(piece.id) } set: { if $0 { kept.remove(piece.id) } else { kept.insert(piece.id) } }) {
                            LineLabel(title: piece.title, detail: nil)
                        }
                        .disabled(piece.url == app.url)
                        Spacer()
                        SizeText(bytes: piece.bytes)
                    }
                    .help(Text(verbatim: piece.id))
                }
                .listStyle(.bordered)
                if pieces.contains(where: \.busy) {
                    Label("Quit \(app.name) first, then open this window again.", systemImage: "exclamationmark.triangle")
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Text(verbatim: going.total.asSize).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Move to Trash") {
                    store.trash(going)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(going.isEmpty || going.contains(where: \.busy))
            }
        }
        .padding(20)
        .frame(width: 560, height: 420)
        .task { pieces = await store.pieces(of: app) }
    }
}
