import SwiftUI

/// Terminale comandi live (`App → Server → TV`, ultime 200 righe) con auto-scroll,
/// codifica cromatica di warning/errori e copia rapida negli appunti.
struct CommandTerminalView: View {
    @Environment(RemoteStore.self) private var store
    @State private var autoScroll: Bool = true

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if store.logs.isEmpty {
                            Text("In attesa di eventi dal server…")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .padding()
                        } else {
                            ForEach(store.logs) { entry in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Text(entry.clockDisplay)
                                        Text("·")
                                        Text(entry.sender)
                                        if let shortId = entry.shortRequestId {
                                            Text("· #\(shortId)")
                                        }
                                    }
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)

                                    Text(entry.message)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(color(for: entry.level))
                                        .textSelection(.enabled)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 4)
                                .id(entry.id)

                                Divider()
                            }
                        }
                    }
                    .padding(14)
                }
                .onChange(of: store.logs.last?.id) { _, lastId in
                    guard autoScroll, let lastId else { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(lastId, anchor: .bottom)
                    }
                }
                .onAppear {
                    if let lastId = store.logs.last?.id {
                        proxy.scrollTo(lastId, anchor: .bottom)
                    }
                }
            }

            Divider()

            HStack {
                Text(store.logHealthMessage)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Text("\(store.logs.count)/200")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemGroupedBackground))
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Terminale comandi")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    autoScroll.toggle()
                } label: {
                    Image(systemName: autoScroll ? "arrow.down.to.line.circle.fill" : "arrow.down.to.line.circle")
                }
                .accessibilityLabel(autoScroll ? "Disattiva scorrimento automatico" : "Attiva scorrimento automatico")

                Button("Copia log", systemImage: "doc.on.doc") {
                    store.copyLogsToPasteboard()
                }
                .disabled(store.logs.isEmpty)
            }
        }
    }

    private func color(for level: LocalLogEntry.Level) -> Color {
        switch level {
        case .info: .primary
        case .warning: .orange
        case .error: .red
        }
    }
}
