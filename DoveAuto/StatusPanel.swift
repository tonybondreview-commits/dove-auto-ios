import SwiftUI
import MapKit

struct StatusPanel: View {
    @Environment(AppModel.self) private var model
    @Binding var range: TrackRange
    var onCenter: () -> Void
    var onCommands: () -> Void
    var onDestination: () -> Void
    var onTrips: () -> Void
    @State private var askNoNtfy = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { _ in
            content
        }
    }

    private var dotColor: Color {
        if model.isMoving { return .brandRed }
        return model.radioOnline ? .green : .gray
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            Capsule().fill(Color.white.opacity(0.2))
                .frame(width: 38, height: 5)
                .frame(maxWidth: .infinity)

            HStack(spacing: 10) {
                Circle().fill(dotColor).frame(width: 10, height: 10).shadow(color: dotColor, radius: 5)
                Text(model.statusText).font(.system(size: 17, weight: .semibold))
                Spacer()
                if let p = model.position {
                    Text(Fmt.ago(p.aggiornato)).font(.footnote).foregroundStyle(.secondary)
                }
            }

            if let err = model.errorMessage {
                Text(err).font(.subheadline).foregroundStyle(.orange)
            } else {
                Text(addressText).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }

            HStack(spacing: 8) {
                StatBox(title: "Velocità", value: "\(Int(model.isMoving ? (model.position?.velocita ?? 0) : 0)) km/h")
                StatBox(title: "Precisione", value: model.position?.precisione.map { "±\(Int($0)) m" } ?? "–")
                StatBox(title: model.radioOnline ? "Radio accesa" : "Ultimo invio",
                        value: Fmt.time(model.radioOnline ? model.position?.avvioRadio : model.position?.aggiornato))
            }

            Picker("Percorso", selection: $range) {
                ForEach(TrackRange.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                Button(action: onCenter) { Text("Centra").panelLabel() }
                Button(action: openInMaps) { Text("Portami lì").panelLabel(primary: true) }
                if let url = shareURL {
                    ShareLink(item: url, subject: Text("Posizione auto")) { Text("Condividi").panelLabel() }
                } else {
                    Text("Condividi").panelLabel().opacity(0.4)
                }
            }
            .buttonStyle(.plain)

            if let c = model.pendingDestination {
                Label {
                    Text("In attesa della radio: \(c.parametri?["nome"]?.string ?? "destinazione")")
                        .lineLimit(1)
                } icon: {
                    Image(systemName: "location.north.line.fill")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(red: 0.61, green: 0.75, blue: 1))
            }

            HStack(spacing: 8) {
                Button(action: onDestination) {
                    Label("Manda all'auto", systemImage: "location.north.line.fill").panelLabel()
                }
                Button(action: onTrips) {
                    Label("Viaggi", systemImage: "point.topleft.down.to.point.bottomright.curvepath.fill").panelLabel()
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                Button(action: toggleGuard) {
                    Label(guardText, systemImage: model.guardConfig.armato == true ? "shield.fill" : "shield")
                        .font(.system(size: 15, weight: .bold))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(model.guardConfig.armato == true ? Color.brandRedLight : .primary)
                        .background(model.guardConfig.armato == true ? Color(red: 0.23, green: 0.05, blue: 0.04) : Color(white: 0.11),
                                    in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14)
                            .stroke(model.guardConfig.armato == true ? Color.brandRed : Color.line))
                }
                Button(action: onCommands) {
                    Label("Comandi", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 15, weight: .bold))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(Color(red: 0.61, green: 0.75, blue: 1))
                        .background(Color(red: 0.07, green: 0.13, blue: 0.21), in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(red: 0.14, green: 0.25, blue: 0.43)))
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                .fill(.ultraThinMaterial)
                .overlay(UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                    .fill(Color.panel.opacity(0.6)))
                .ignoresSafeArea(edges: .bottom)
        }
        .alert("Notifiche non configurate", isPresented: $askNoNtfy) {
            Button("Annulla", role: .cancel) {}
            Button("Attiva comunque") { Task { await model.setGuard(true) } }
        } message: {
            Text("Senza topic ntfy non riceverai notifiche push: vedrai l'allarme solo aprendo l'app.")
        }
    }

    private var addressText: String {
        if !model.address.isEmpty { return model.address }
        if let p = model.position { return String(format: "%.5f, %.5f", p.lat, p.lon) }
        return " "
    }

    private var guardText: String {
        model.guardConfig.armato == true ? "Attivo · \(Fmt.time(model.guardConfig.armatoDa))" : "Antifurto"
    }

    private var shareURL: URL? {
        guard let p = model.position else { return nil }
        return URL(string: "https://maps.apple.com/?q=La%20mia%20auto&ll=\(p.lat),\(p.lon)")
    }

    private func toggleGuard() {
        let on = model.guardConfig.armato != true
        if on && model.ntfyTopic.isEmpty { askNoNtfy = true; return }
        Task { await model.setGuard(on) }
    }

    private func openInMaps() {
        guard let p = model.position else { return }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: p.coordinate))
        item.name = "La mia auto"
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }
}
