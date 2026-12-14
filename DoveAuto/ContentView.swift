import SwiftUI
import MapKit

enum TrackRange: String, CaseIterable, Identifiable {
    case none = "Nascondi", hour = "1 ora", day = "24 ore", all = "Tutto"
    var id: String { rawValue }
    var hours: Double? {
        switch self {
        case .none: return nil
        case .hour: return 1
        case .day: return 24
        case .all: return 1_000_000
        }
    }
}

enum ActiveSheet: String, Identifiable {
    case commands, settings, destination, trips, find
    var id: String { rawValue }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    @State private var camera: MapCameraPosition = .region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 46.4983, longitude: 11.3548),
        span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)))
    @State private var follow = true
    @State private var satellite = false
    @State private var range: TrackRange = .day
    @State private var sheet: ActiveSheet?

    var body: some View {
        ZStack(alignment: .top) {
            map
            topBar
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            StatusPanel(range: $range, onCenter: { center() }, onCommands: { sheet = .commands },
                        onDestination: { sheet = .destination }, onTrips: { sheet = .trips },
                        onFind: { sheet = .find })
        }
        .overlay(alignment: .top) { toastView }
        .sheet(item: $sheet) { s in
            switch s {
            case .commands: CommandsView()
            case .settings: SettingsView()
            case .destination: DestinationView()
            case .trips: TripsView()
            case .find: FindCarView()
            }
        }
        // tocco sulla scheda della radio (ntfy): doveauto://trova
        .onOpenURL { url in
            guard url.scheme == "doveauto" else { return }
            if url.host == "trova" {
                model.dismissAlarm()
                sheet = .find
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { model.showAlarm },
            set: { if !$0 { model.dismissAlarm() } })) {
            AlarmView(onShowMap: {
                model.dismissAlarm()
                center()
            })
            .environment(model)
        }
        .onAppear { if !model.isConfigured { sheet = .settings } }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: model.startPolling()
            case .background: model.stopPolling()
            default: break
            }
        }
        .onChange(of: model.position) { _, p in
            if follow && p != nil { center() }
        }
    }

    // MARK: Mappa

    private var map: some View {
        Map(position: $camera) {
            if let p = model.position {
                if let pts = trackPoints(p), pts.count > 1 {
                    MapPolyline(coordinates: pts)
                        .stroke(Color.brandRed, lineWidth: 4)
                }
                if let acc = p.precisione, acc > 0 {
                    MapCircle(center: p.coordinate, radius: acc)
                        .foregroundStyle(Color.brandRed.opacity(0.12))
                }
                Annotation("La mia auto", coordinate: p.coordinate, anchor: .center) {
                    CarMarker(heading: model.isMoving ? p.direzione : nil)
                }
                .annotationTitles(.hidden)
            }
            if model.guardConfig.armato == true,
               let la = model.guardConfig.armatoLat, let lo = model.guardConfig.armatoLon {
                MapCircle(center: CLLocationCoordinate2D(latitude: la, longitude: lo), radius: AppModel.alarmDistance)
                    .foregroundStyle(Color.orange.opacity(0.06))
                    .stroke(Color.orange, style: StrokeStyle(lineWidth: 1.5, dash: [4, 6]))
            }
        }
        .mapStyle(satellite ? .hybrid(elevation: .realistic)
                            : .standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .mapControls { MapCompass() }
        .ignoresSafeArea()
        .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in follow = false })
    }

    private func trackPoints(_ p: Position) -> [CLLocationCoordinate2D]? {
        guard let h = range.hours, let t = p.traccia else { return nil }
        let from = Date().ms - h * 3_600_000
        var pts = t.filter { $0.count >= 3 && $0[0] >= from }
            .map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[2]) }
        pts.append(p.coordinate)
        return pts
    }

    private func center() {
        guard let p = model.position else { return }
        follow = true
        withAnimation(.easeInOut(duration: 0.6)) {
            camera = .camera(MapCamera(centerCoordinate: p.coordinate, distance: 900))
        }
    }

    // MARK: Barra in alto

    private var topBar: some View {
        HStack(spacing: 10) {
            Text("Dov'è l'auto").font(.system(size: 20, weight: .bold))
            Spacer()
            if model.liveActive {
                HStack(spacing: 6) {
                    Circle().fill(.white).frame(width: 7, height: 7)
                    Text("LIVE").font(.system(size: 12, weight: .bold)).tracking(0.5)
                }
                .padding(.horizontal, 10).frame(height: 30)
                .background(Color.brandRed, in: Capsule())
            }
            CircleIconButton(system: satellite ? "map" : "globe.europe.africa", label: "Cambia mappa") {
                satellite.toggle()
            }
            CircleIconButton(system: "arrow.clockwise", label: "Aggiorna") {
                Task { await model.refresh() }
            }
            .opacity(model.isLoading ? 0.5 : 1)
            CircleIconButton(system: "gearshape", label: "Impostazioni") { sheet = .settings }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 16)
        .background(
            LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .top)
        )
    }

    // MARK: Avvisi brevi

    @ViewBuilder private var toastView: some View {
        if let t = model.toast {
            Text(t)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.line))
                .padding(.top, 64).padding(.horizontal, 24)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: t) {
                    try? await Task.sleep(nanoseconds: 2_800_000_000)
                    withAnimation { model.toast = nil }
                }
        }
    }
}
