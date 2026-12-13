import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var owner = ""
    @State private var repo = ""
    @State private var branch = ""
    @State private var token = ""
    @State private var ntfy = ""
    @State private var testResult: String?
    @State private var testing = false

    private var draft: GHSettings {
        GHSettings(owner: owner.trimmingCharacters(in: .whitespaces),
                   repo: repo.trimmingCharacters(in: .whitespaces),
                   branch: branch.trimmingCharacters(in: .whitespaces).isEmpty ? "main" : branch.trimmingCharacters(in: .whitespaces),
                   token: token.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Utente GitHub", text: $owner)
                    TextField("Repository privato dati", text: $repo)
                    TextField("Branch", text: $branch)
                    SecureField("Token GitHub (fine-grained)", text: $token)
                } header: {
                    Text("Repository dei dati")
                } footer: {
                    Text("Gli stessi dati inseriti sulla radio. Il token resta nel portachiavi di questo iPhone.")
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                Section {
                    TextField("es. auto-alfa-8f3k2q9x", text: $ntfy)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Notifiche antifurto (ntfy)")
                } footer: {
                    Text("Installa l'app ntfy, iscriviti a questo topic e riceverai l'allarme anche ad app chiusa.")
                }

                Section {
                    Button {
                        testing = true
                        Task {
                            testResult = await model.testConnection(draft)
                            testing = false
                        }
                    } label: {
                        HStack {
                            Text("Prova connessione")
                            Spacer()
                            if testing { ProgressView() }
                        }
                    }
                    .disabled(!draft.isComplete || testing)
                    if let testResult {
                        Text(testResult).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Impostazioni")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Salva") {
                        model.saveSettings(draft, ntfy: ntfy.trimmingCharacters(in: .whitespaces))
                        dismiss()
                    }
                    .bold()
                    .disabled(!draft.isComplete)
                }
            }
            .onAppear {
                owner = model.settings.owner
                repo = model.settings.repo
                branch = model.settings.branch
                token = model.settings.token
                ntfy = model.ntfyTopic
            }
        }
    }
}
