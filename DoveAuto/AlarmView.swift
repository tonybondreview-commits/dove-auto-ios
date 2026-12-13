import SwiftUI

/// Schermata a tutto schermo quando l'antifurto scatta (UI "C").
struct AlarmView: View {
    @Environment(AppModel.self) private var model
    var onShowMap: () -> Void
    @State private var pulse = false
    @State private var askSiren = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { _ in
            ScrollView {
                VStack(spacing: 14) {
                    HStack {
                        Text("A3 · GUARDIA").font(.system(size: 14, weight: .bold)).tracking(2)
                        Spacer()
                        Text(model.radioOnline ? "radio online" : "radio offline").font(.footnote)
                    }
                    .foregroundStyle(.secondary)

                    ring.padding(.top, 18)

                    Text(title)
                        .font(.system(size: 30, weight: .heavy))
                        .foregroundStyle(Color.brandRedLight)
                        .padding(.top, 14)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Color(white: 0.79))
                        .multilineTextAlignment(.center)

                    HStack(spacing: 0) {
                        stat("Velocità", "\(Int(model.isMoving ? (model.position?.velocita ?? 0) : 0)) km/h")
                        Divider().overlay(Color.line)
                        stat("Distanza", Fmt.distance(model.alarm?.distance ?? 0))
                        Divider().overlay(Color.line)
                        stat("Aggiornata", model.position.map { Fmt.ago($0.aggiornato) } ?? "–")
                    }
                    .frame(height: 62)
                    .background(Color(white: 0.07), in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.line))

                    if let photo = model.latestPhotoPath {
                        RemotePhoto(path: photo)
                            .frame(height: 190)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.line))
                    }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        Link(destination: URL(string: "tel:112")!) {
                            Label("Chiama il 112", systemImage: "phone.fill").panelLabel(primary: true, height: 52)
                        }
                        Button { Task { await model.send(.live) } } label: {
                            Label("Segui l'auto", systemImage: "dot.radiowaves.left.and.right").panelLabel(height: 52)
                        }
                        Button {
                            Task {
                                await model.send(.foto, parametri: ["camera": "interna"])
                                await model.send(.foto, parametri: ["camera": "strada"])
                            }
                        } label: {
                            Label("Scatta foto", systemImage: "camera.fill").panelLabel(height: 52)
                        }
                        Button { askSiren = true } label: {
                            Label("Sirena", systemImage: "light.beacon.max.fill").panelLabel(height: 52)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 8)

                    Button(action: onShowMap) { ghost("Vedi sulla mappa") }.buttonStyle(.plain)
                    Button { Task { await model.setGuard(false) } } label: { ghost("Sono io · disattiva antifurto") }
                        .buttonStyle(.plain)
                }
                .padding(18)
            }
        }
        .background(Color(red: 0.027, green: 0.027, blue: 0.03).ignoresSafeArea())
        .overlay(alignment: .top) {
            if let t = model.toast {
                Text(t).font(.subheadline)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.black.opacity(0.9), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.top, 8)
                    .task(id: t) {
                        try? await Task.sleep(nanoseconds: 2_800_000_000)
                        model.toast = nil
                    }
            }
        }
        .alert("Far suonare la sirena?", isPresented: $askSiren) {
            Button("Annulla", role: .cancel) {}
            Button("Suona", role: .destructive) { Task { await model.send(.sirena) } }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.8).repeatForever()) { pulse = true }
        }
    }

    private var title: String {
        guard let a = model.alarm else { return "Allarme" }
        if a.distance > AppModel.alarmDistance { return "Auto spostata" }
        return model.isMoving ? "Auto in movimento" : "Auto accesa"
    }

    private var subtitle: String {
        guard let a = model.alarm else { return "" }
        let first = a.started ? "Accesa alle \(Fmt.time(model.position?.avvioRadio))" : "Spostata"
        return first + " con l'antifurto attivo"
    }

    private var ring: some View {
        ZStack {
            Circle().fill(Color.brandRed.opacity(pulse ? 0.10 : 0.05)).frame(width: 196, height: 196)
            Circle().fill(Color.brandRed.opacity(pulse ? 0.20 : 0.12)).frame(width: 162, height: 162)
            Circle().fill(Color.black).frame(width: 132, height: 132)
            Circle().stroke(Color.brandRed, lineWidth: 2).frame(width: 132, height: 132)
            Image(systemName: "exclamationmark.shield")
                .font(.system(size: 52, weight: .regular))
                .foregroundStyle(Color.brandRed)
        }
        .frame(height: 196)
        .accessibilityHidden(true)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased()).font(.system(size: 11, weight: .medium)).tracking(0.5).foregroundStyle(.secondary)
            Text(value).font(.system(size: 19, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
    }

    private func ghost(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color(white: 0.79))
            .frame(maxWidth: .infinity, minHeight: 46)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.line))
            .contentShape(Rectangle())
    }
}
