import AppIntents
import SwiftUI

/// Tab Sistema: diagnostica di sola lettura del Raspberry Pi / server Python,
/// anteprima e accesso al Terminale comandi live, configurazione IP server e preferenze app.
struct SystemView: View {
    @Environment(RemoteStore.self) private var store

    var body: some View {
        @Bindable var bindableStore = store

        NavigationStack {
            List {
                // Connessione & Azioni rapide
                Section("Server locale") {
                    LabeledContent("Indirizzo") {
                        Text(store.dashboardDisplayURL)
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }

                    Button {
                        store.showServerSetup = true
                    } label: {
                        Label("Cambia indirizzo IP / porta", systemImage: "wifi")
                    }

                    Button {
                        Task { await store.refreshAllNow() }
                    } label: {
                        Label("Verifica ora", systemImage: "arrow.clockwise")
                    }
                    .disabled(!store.isConfigured)

                    Button {
                        Task { await store.reloadSessionKey() }
                    } label: {
                        Label("Ricarica sessione server", systemImage: "key.horizontal")
                    }
                    .disabled(!store.isConfigured || store.isCommandPending)
                }

                // Stato Raspberry Pi e processo Python
                Section {
                    LabeledContent(store.health?.hostLabel ?? "Dispositivo server") {
                        statusBadge(
                            text: store.isHealthReachable ? "Online" : "Non raggiungibile",
                            color: store.isHealthReachable ? .green : .orange
                        )
                    }

                    LabeledContent("Applicativo server") {
                        if let health = store.health, store.isHealthReachable {
                            Text(health.commandBusy ? "Funzionante · comando in corso" : "Funzionante · API risponde")
                                .foregroundStyle(.green)
                        } else if let err = store.healthError {
                            Text("Non raggiungibile · \(err)")
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.trailing)
                        } else {
                            Text("Verifica in corso…")
                                .foregroundStyle(.secondary)
                        }
                    }

                    LabeledContent("Collegamento TV", value: store.tvHealthSummary)
                    LabeledContent("Dispositivo", value: store.health?.deviceDisplayName ?? "—")
                    LabeledContent("Acceso da", value: HealthResponse.formatUptime(store.health?.hostUptimeSeconds))
                    LabeledContent("Server avviato da", value: HealthResponse.formatUptime(store.health?.serverUptimeSeconds))

                    LabeledContent("Memoria server") {
                        if let rss = store.health?.processMemoryMB {
                            Text("\(rss.formatted(.number.precision(.fractionLength(1)))) MB")
                                .monospacedDigit()
                        } else {
                            Text("Non disponibile").foregroundStyle(.secondary)
                        }
                    }

                    LabeledContent("RAM disponibile") {
                        if let avail = store.health?.memory?.availableMB, let total = store.health?.memory?.totalMB {
                            Text("\(avail.formatted(.number.precision(.fractionLength(1)))) / \(total.formatted(.number.precision(.fractionLength(1)))) MB")
                                .monospacedDigit()
                        } else {
                            Text("Non disponibile").foregroundStyle(.secondary)
                        }
                    }

                    LabeledContent("Avvio automatico") {
                        let svc = store.health?.service
                        if let svc, svc.available {
                            let enabledText = (svc.enabled == true) ? "Abilitato" : "Non abilitato"
                            let activeText = svc.active ?? "—"
                            Text("\(enabledText) · \(activeText)")
                                .foregroundStyle(svc.enabled == true ? .green : .orange)
                        } else {
                            Text("Non verificabile")
                                .foregroundStyle(.secondary)
                        }
                    }

                    LabeledContent("Refresh giornaliero") {
                        let timer = store.health?.refreshTimer
                        if let timer, timer.available, timer.enabled == true, timer.active == "active" {
                            let nextText = timer.nextRun.map { " · prossimo: \($0)" } ?? ""
                            Text("Attivo · ore 11:00 Italia\(nextText)")
                                .foregroundStyle(.green)
                                .multilineTextAlignment(.trailing)
                        } else {
                            Text("Non attivo / non verificabile")
                                .foregroundStyle(.secondary)
                        }
                    }

                    LabeledContent("Ultima risposta") {
                        if let checked = store.health?.checkedAt {
                            Text(formatCheckedTimestamp(checked))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        } else {
                            Text("—").foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Stato Raspberry e server")
                } footer: {
                    Text("\(store.healthNote)\nIP stabile: prenotazione DHCP sul router per il Raspberry. Avvio al boot e refresh sono gestiti dal servizio di sistema.")
                }

                // Terminale comandi live
                Section {
                    NavigationLink {
                        CommandTerminalView()
                    } label: {
                        HStack {
                            Label("Terminale comandi", systemImage: "terminal.fill")
                            Spacer()
                            Text("\(store.logs.count) righe")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let latest = store.logs.last {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(latest.clockDisplay) · \(latest.sender)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                            Text(latest.message)
                                .font(.caption.monospaced())
                                .foregroundStyle(latest.level == .error ? .red : latest.level == .warning ? .orange : .primary)
                                .lineLimit(2)
                        }
                        .padding(.vertical, 2)
                    }

                    Button {
                        store.copyLogsToPasteboard()
                    } label: {
                        Label("Copia log negli appunti", systemImage: "doc.on.doc")
                    }
                    .disabled(store.logs.isEmpty)
                } header: {
                    Text("Diagnostica comandi")
                } footer: {
                    Text(store.logHealthMessage)
                }

                // Siri e Comandi Rapidi
                Section {
                    ShortcutsLink()
                        .shortcutsLinkStyle(.automatic)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Esempi vocali con Siri")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("• «Accendi TV» / «Spegni TV» / «Muta TV»")
                        Text("• «Netflix in TV» / «YouTube in TV»")
                        Text("• «Canale 8 in TV» / «Rai 1 in TV»")
                        Text("• «Volume TV 20»")
                        Text("• «Cosa c’è su Rai 1 in TV»")
                        Text("Se Siri apre l’app Apple TV, prova «Tele» o «Salotto» al posto di «TV».")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .padding(.vertical, 2)
                } header: {
                    Text("Siri e Comandi Rapidi")
                } footer: {
                    Text("Puoi anche assegnare questi comandi al Tasto Azione o creare automazioni nell’app Comandi Rapidi.")
                }

                // Preferenze app
                Section("Preferenze") {
                    Picker("Aspetto", selection: $bindableStore.appearance) {
                        ForEach(AppAppearance.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }

                    Toggle("Feedback aptico", isOn: $bindableStore.hapticsEnabled)
                }

                Section {
                    LabeledContent("Rete", value: "Solo rete locale")
                    LabeledContent("TV di riferimento", value: "Samsung KS7000")
                } header: {
                    Text("Informazioni")
                }
            }
            .listStyle(.insetGrouped)
            .refreshable {
                await store.refreshAllNow()
            }
            .navigationTitle("Sistema")
            .navigationBarTitleDisplayMode(.large)
        }
    }

    private func statusBadge(text: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(text)
                .foregroundStyle(color)
                .fontWeight(.medium)
        }
    }

    private func formatCheckedTimestamp(_ iso: String) -> String {
        let date = ISO8601DateFormatter.fractionalSeconds.date(from: iso)
            ?? ISO8601DateFormatter.standard.date(from: iso)
        guard let date else { return iso }
        let formatter = DateFormatter()
        formatter.locale = ItalyDateFormatting.italianLocale
        formatter.timeZone = ItalyDateFormatting.romeTimeZone
        formatter.dateStyle = .short
        formatter.timeStyle = .medium
        return formatter.string(from: date)
    }
}
