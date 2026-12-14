import SwiftUI
import MapKit

/// Diario dei viaggi registrati dalla radio (viaggi.json).
struct TripsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section { monthSummary.listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }

                if model.trips.isEmpty {
                    Text("Nessun viaggio ancora. La radio registra ogni viaggio da sola: compare qui quando togli la chiave (serve internet sulla radio in quel momento, altrimenti arriva alla prossima accensione).")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }

                ForEach(days, id: \.day) { group in
                    Section {
                        ForEach(group.trips) { t in
                            NavigationLink(value: t) { TripRow(trip: t) }
                        }
                    } header: {
                        Text(group.title.uppercased())
                            .font(.system(size: 13, weight: .semibold)).tracking(0.6)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .refreshable { await model.refresh() }
            .navigationTitle("Viaggi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Chiudi") { dismiss() } } }
            .navigationDestination(for: Trip.self) { TripDetailView(trip: $0) }
        }
        .presentationDragIndicator(.visible)
    }

    // MARK: Riepilogo del mese

    private var monthTrips: [Trip] {
        let cal = Calendar.current
        return model.trips.filter {
            cal.isDate(Date(timeIntervalSince1970: $0.inizio / 1000), equalTo: Date(), toGranularity: .month)
        }
    }

    private var monthName: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "LLLL"
        return f.string(from: Date()).capitalized
    }

    private var monthSummary: some View {
        let list = monthTrips
        let km = list.reduce(0) { $0 + $1.km }
        let sec = list.reduce(0) { $0 + $1.durata }
        return VStack(alignment: .leading, spacing: 8) {
            Text(monthName.uppercased())
                .font(.system(size: 13, weight: .semibold)).tracking(0.6)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                StatBox(title: "Km", value: Fmt.km(km).replacingOccurrences(of: " km", with: ""))
                StatBox(title: "Viaggi", value: "\(list.count)")
                StatBox(title: "Alla guida", value: list.isEmpty ? "–" : Fmt.duration(sec))
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: Raggruppati per giorno, dal più recente

    private struct DayGroup { let day: Date; let title: String; let trips: [Trip] }

    private var days: [DayGroup] {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: model.trips) {
            cal.startOfDay(for: Date(timeIntervalSince1970: $0.inizio / 1000))
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "EEEE d MMMM"
        return grouped.keys.sorted(by: >).map { day in
            let title = cal.isDateInToday(day) ? "Oggi" : cal.isDateInYesterday(day) ? "Ieri" : f.string(from: day)
            return DayGroup(day: day, title: title, trips: grouped[day]!.sorted { $0.inizio > $1.inizio })
        }
    }
}

/// Una riga: partenza → arrivo, orari, km e durata.
struct TripRow: View {
    @Environment(AppModel.self) private var model
    let trip: Trip
    @State private var from = "…"
    @State private var to = "…"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(from).lineLimit(1)
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                Text(to).lineLimit(1)
            }
            .font(.system(size: 16, weight: .semibold))
            Text("\(Fmt.hm(trip.inizio))–\(Fmt.hm(trip.fine)) · \(Fmt.km(trip.km)) · \(Fmt.duration(trip.durata))")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .task(id: trip.id) {
            from = await model.placeName(trip.from)
            to = await model.placeName(trip.to)
        }
    }
}

/// Dettaglio: percorso sulla mappa e numeri del viaggio.
struct TripDetailView: View {
    @Environment(AppModel.self) private var model
    let trip: Trip
    @State private var points: [CLLocationCoordinate2D] = []
    @State private var loaded = false
    @State private var from = "…"
    @State private var to = "…"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Map(initialPosition: .automatic) {
                    if points.count > 1 {
                        MapPolyline(coordinates: points)
                            .stroke(Color.brandRed, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    }
                    Annotation("Partenza", coordinate: trip.from, anchor: .center) {
                        Circle().fill(Color(red: 0.44, green: 0.88, blue: 0.64)).frame(width: 14, height: 14)
                            .overlay(Circle().stroke(.white, lineWidth: 3))
                    }
                    .annotationTitles(.hidden)
                    Marker(to, systemImage: "flag.checkered", coordinate: trip.to).tint(Color.brandRed)
                }
                .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                .frame(height: 340)
                .overlay { if !loaded { ProgressView() } }
                .id(points.count)        // ricentra quando arriva il percorso

                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        place(color: Color(red: 0.44, green: 0.88, blue: 0.64), name: from, time: Fmt.time(trip.inizio))
                        place(color: Color.brandRed, name: to, time: Fmt.time(trip.fine))
                    }

                    HStack(spacing: 8) {
                        StatBox(title: "Distanza", value: Fmt.km(trip.km))
                        StatBox(title: "Durata", value: Fmt.duration(trip.durata))
                    }
                    HStack(spacing: 8) {
                        StatBox(title: "Media", value: trip.vmedia.map { "\(Int($0)) km/h" } ?? "–")
                        StatBox(title: "Massima", value: trip.vmax.map { "\(Int($0)) km/h" } ?? "–")
                    }

                    Text("Km misurati dal GPS della radio.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(16)
            }
        }
        .navigationTitle(dayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: trip.id) {
            let pts = await model.tripPoints(trip)
            points = pts.filter { $0.count >= 3 }.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[2]) }
            loaded = true
            from = await model.placeName(trip.from)
            to = await model.placeName(trip.to)
        }
    }

    private func place(color: Color, name: String, time: String) -> some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
            Spacer()
            Text(time).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var dayTitle: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "EEEE d MMMM"
        return f.string(from: Date(timeIntervalSince1970: trip.inizio / 1000)).capitalized
    }
}
