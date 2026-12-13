import SwiftUI

private struct CommandTile: Identifiable {
    let id: String
    let type: CommandType
    let params: [String: Any]
    let title: String
    let subtitle: String
    let icon: String
    var danger = false
}

private let tiles: [CommandTile] = [
    .init(id: "pos", type: .posizione, params: [:], title: "Posizione adesso", subtitle: "Invio immediato dal GPS", icon: "location.fill"),
    .init(id: "live", type: .live, params: [:], title: "Segui in diretta", subtitle: "Ogni 5 s per 10 minuti", icon: "dot.radiowaves.left.and.right"),
    .init(id: "fotoI", type: .foto, params: ["camera": "interna"], title: "Foto abitacolo", subtitle: "Telecamera interna", icon: "camera.fill"),
    .init(id: "fotoS", type: .foto, params: ["camera": "strada"], title: "Foto strada", subtitle: "Telecamera anteriore", icon: "road.lanes"),
    .init(id: "sirena", type: .sirena, params: [:], title: "Sirena", subtitle: "Suono forte per 15 s", icon: "light.beacon.max.fill", danger: true),
    .init(id: "msg", type: .messaggio, params: [:], title: "Messaggio", subtitle: "A schermo e a voce", icon: "text.bubble.fill"),
    .init(id: "ping", type: .ping, params: [:], title: "Ping", subtitle: "La radio risponde?", icon: "waveform.path.ecg"),
    .init(id: "stop", type: .stopLive, params: [:], title: "Ferma diretta", subtitle: "Torna agli invii normali", icon: "stop.circle.fill", danger: true)
]

struct CommandsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var askSiren = false
    @State private var askMessage = false
    @State private var messageText = "Questo veicolo è localizzato via GPS. La polizia è stata avvisata."
    @State private var openPhoto: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !model.radioOnline {
                        Label {
                            Text("La radio è spenta o senza rete: i comandi restano in coda e partono alla prossima accensione. Foto e posizione valgono 24 ore, sirena e messaggi 10 minuti.")
                        } icon: {
                            Image(systemName: "moon.zzz.fill")
                        }
                        .font(.footnote)
                        .foregroundStyle(Color(red: 0.96, green: 0.77, blue: 0.42))
                        .padding(12)
                        .background(Color(red: 0.16, green: 0.12, blue: 0.03), in: RoundedRectangle(cornerRadius: 12))
                    }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(tiles) { t in
                            Button { tap(t) } label: { tileView(t) }
                                .buttonStyle(.plain)
                        }
                    }

                    Text("ULTIMI COMANDI")
                        .font(.system(size: 13, weight: .semibold)).tracking(0.6)
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)

                    if model.commands.isEmpty {
                        Text("Nessun comando inviato.").foregroundStyle(.secondary).font(.subheadline)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(model.commands.reversed().prefix(12))) { c in
                                row(c)
                                Divider().overlay(Color.line)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .refreshable { await model.refresh() }
            .navigationTitle("Comandi a distanza")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Chiudi") { dismiss() } }
            }
            .alert("Far suonare la sirena?", isPresented: $askSiren) {
                Button("Annulla", role: .cancel) {}
                Button("Suona", role: .destructive) { Task { await model.send(.sirena) } }
            } message: {
                Text("La radio suona a tutto volume per 15 secondi.")
            }
            .alert("Messaggio sulla radio", isPresented: $askMessage) {
                TextField("Testo", text: $messageText)
                Button("Annulla", role: .cancel) {}
                Button("Invia") {
                    let t = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { Task { await model.send(.messaggio, parametri: ["testo": t]) } }
                }
            } message: {
                Text("Compare a tutto schermo sulla radio e viene letto ad alta voce.")
            }
            .sheet(item: Binding(get: { openPhoto.map { PhotoRef(path: $0) } }, set: { openPhoto = $0?.path })) { ref in
                PhotoViewer(path: ref.path)
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func tap(_ t: CommandTile) {
        switch t.type {
        case .sirena: askSiren = true
        case .messaggio: askMessage = true
        default: Task { await model.send(t.type, parametri: t.params) }
        }
    }

    private func tileView(_ t: CommandTile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: t.icon)
                .font(.system(size: 22))
                .foregroundStyle(t.danger ? Color.brandRedLight : Color(red: 0.3, green: 0.55, blue: 1))
            Spacer(minLength: 0)
            Text(t.title).font(.system(size: 15, weight: .semibold))
            Text(t.subtitle).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
        .padding(12)
        .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.line))
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder private func row(_ c: RemoteCommand) -> some View {
        let r = model.responses[c.id]
        let st = model.state(of: c)
        HStack(spacing: 12) {
            if let file = r?.risultato?.file {
                Button { openPhoto = file } label: {
                    RemotePhoto(path: file).frame(width: 54, height: 54).clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(model.label(of: c)).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                Text(detail(c, r)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(st.uppercased())
                .font(.system(size: 11, weight: .bold)).tracking(0.4)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .foregroundStyle(badgeColors(st).0)
                .background(badgeColors(st).1, in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(.vertical, 10)
    }

    private func detail(_ c: RemoteCommand, _ r: CommandResponse?) -> String {
        var parts = [Fmt.time(c.creato)]
        if let m = r?.risultato?.messaggio { parts.append(m) }
        if let ms = r?.risultato?.ms { parts.append(String(format: "risposta in %.1f s", ms / 1000)) }
        if let e = r?.errore { parts.append(e) }
        return parts.joined(separator: " · ")
    }

    private func badgeColors(_ s: String) -> (Color, Color) {
        switch s {
        case "eseguito": return (Color(red: 0.44, green: 0.88, blue: 0.64), Color(red: 0.06, green: 0.16, blue: 0.11))
        case "ricevuto": return (Color(red: 0.61, green: 0.75, blue: 1), Color(red: 0.07, green: 0.13, blue: 0.21))
        case "errore", "scaduto": return (Color(red: 1, green: 0.56, blue: 0.53), Color(red: 0.23, green: 0.05, blue: 0.04))
        default: return (Color(white: 0.79), Color(white: 0.17))
        }
    }
}

struct PhotoRef: Identifiable {
    let path: String
    var id: String { path }
}

struct PhotoViewer: View {
    var path: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            RemotePhoto(path: path, contentMode: .fit)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle((path as NSString).lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Chiudi") { dismiss() } } }
        }
    }
}
