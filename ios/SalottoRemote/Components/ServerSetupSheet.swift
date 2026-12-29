import SwiftUI

/// Foglio nativo di configurazione dell'indirizzo LAN del server Raspberry Pi (o demo locale su Simulatore).
/// Nessun IP o credenziale personale è precompilata nel codice sorgente.
struct ServerSetupSheet: View {
    @Environment(RemoteStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var hostInput: String = ""
    @State private var portInput: String = String(ServerEndpoint.defaultPort)
    @State private var isTesting: Bool = false
    @State private var probeHealth: HealthResponse?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Server Smart TV in rete locale", systemImage: "server.rack")
                            .font(.headline)
                        Text("Inserisci l’indirizzo IPv4 del Raspberry Pi (o del computer che esegue server.py) sulla stessa rete Wi-Fi. La chiave di sessione viene negoziata automaticamente.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                Section("Indirizzo del server") {
                    TextField("Es. 192.168.1.50", text: $hostInput)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.next)

                    HStack {
                        Text("Porta HTTP")
                        Spacer()
                        TextField("8765", text: $portInput)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                }

                Section("Preset rapidi porta") {
                    Button {
                        portInput = String(ServerEndpoint.defaultPort)
                    } label: {
                        LabeledContent("Raspberry Pi (predefinita)", value: "8765")
                    }

                    Button {
                        hostInput = "127.0.0.1"
                        portInput = String(ServerEndpoint.demoPort)
                    } label: {
                        LabeledContent("Demo locale su Simulatore", value: "127.0.0.1:8766")
                    }
                }

                if let health = probeHealth {
                    Section("Connessione verificata") {
                        LabeledContent(health.hostLabel, value: "Online")
                            .foregroundStyle(.green)
                        LabeledContent("Dispositivo", value: health.deviceDisplayName)
                        LabeledContent("Server avviato da", value: HealthResponse.formatUptime(health.serverUptimeSeconds))
                    }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        Task { await testAndSave() }
                    } label: {
                        HStack {
                            Spacer()
                            if isTesting {
                                ProgressView()
                                    .padding(.trailing, 6)
                                Text("Verifica in corso…")
                            } else {
                                Text("Verifica e connetti")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isTesting || parsedCandidate == nil)

                    if errorMessage != nil, parsedCandidate != nil {
                        Button("Salva comunque senza verifica") {
                            saveWithoutVerification()
                        }
                        .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Usa una prenotazione DHCP sul router per mantenere stabile l’indirizzo IP del Raspberry Pi. Questa app funziona solo sulla rete locale.")
                }
            }
            .navigationTitle("Connessione server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if store.isConfigured {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Chiudi", systemImage: "xmark") {
                            dismiss()
                        }
                    }
                }
            }
            .onAppear {
                if hostInput.isEmpty {
                    hostInput = store.serverHost
                }
                portInput = String(store.serverPort)
            }
        }
        .interactiveDismissDisabled(!store.isConfigured)
    }

    private var parsedCandidate: ServerEndpoint? {
        ServerEndpoint.parse(hostInput: hostInput, portInput: portInput)
    }

    private func testAndSave() async {
        guard let candidate = parsedCandidate else {
            errorMessage = "Inserisci un indirizzo IP valido (es. 192.168.1.50) e una porta tra 1 e 65535."
            return
        }
        isTesting = true
        errorMessage = nil
        probeHealth = nil
        defer { isTesting = false }

        do {
            let health = try await store.probeEndpoint(candidate)
            probeHealth = health
            await store.applyServerConfiguration(candidate)
            dismiss()
        } catch {
            errorMessage = "Impossibile contattare \(candidate.displayAddress): \(error.localizedDescription)"
        }
    }

    private func saveWithoutVerification() {
        guard let candidate = parsedCandidate else { return }
        Task {
            await store.applyServerConfiguration(candidate)
            dismiss()
        }
    }
}
