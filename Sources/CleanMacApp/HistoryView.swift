import CleanCore
import SwiftUI

struct HistoryView: View {
    @Environment(Store.self) private var store

    var body: some View {
        List(store.history) { ReceiptRow(receipt: $0) }
            .listStyle(.inset)
            .overlay {
                if store.history.isEmpty {
                    ContentUnavailableView("No clean-ups yet", systemImage: "clock.arrow.circlepath",
                                           description: Text("Everything you move to the Trash is recorded here, so you can put it back."))
                }
            }
            .navigationTitle("History")
            .disabled(store.isWorking)
    }
}

private struct ReceiptRow: View {
    @Environment(Store.self) private var store
    let receipt: Receipt
    @State private var isConfirming = false

    var body: some View {
        DisclosureGroup {
            ForEach(receipt.items) { item in
                HStack {
                    Text(verbatim: item.title).lineLimit(1).truncationMode(.middle).help(Text(verbatim: item.original))
                    Spacer()
                    Text(status(of: item)).foregroundStyle(.secondary)
                    SizeText(bytes: item.bytes)
                }
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(receipt.date, format: .dateTime.day().month(.wide).year().hour().minute())
                    Text("^[\(receipt.items.count) item](inflect: true), \(receipt.bytes.asSize)").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if !receipt.waiting.isEmpty {
                    Button("Undo") { store.undo(receipt) }
                    Button("Erase…") { isConfirming = true }
                }
            }
            .padding(.vertical, 4)
        }
        .eraseConfirmation(receipt, isPresented: $isConfirming)
    }

    private func status(of item: Receipt.Item) -> LocalizedStringKey {
        switch item.state {
        case .restored: "Put back"
        case .erased: "Erased"
        case .trashed: item.isInTrash ? "In the Trash" : "No longer in the Trash"
        }
    }
}
