import SwiftUI
import MapKit

/// «Manda all'auto»: cerchi un posto sull'iPhone e la radio avvia la navigazione (subito o alla prossima accensione).
struct DestinationView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [SavedPlace] = []
    @State private var poiKinds: [String: MKPointOfInterestCategory] = [:]
    @State private var searching = false
    @State private var selected: SavedPlace?

    var body: some View {
        NavigationStack {
            List {
                if !results.isEmpty {
                    Section {
                        ForEach(results) { p in
                            placeRow(p, icon: icon(for: poiKinds[p.id]), tint: tint(for: poiKinds[p.id]), subtitle: p.address)
                        }
                    } header: { sectionTitle("RISULTATI") }
                } else if !query.trimmingCharacters(in: .whitespaces).isEmpty && !searching {
                    Text("Nessun risultato").foregroundStyle(.secondary)
                }

                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    if let h = model.homePlace {
                        Section {
                            placeRow(h, icon: "house.fill", tint: Color(red: 0.44, green: 0.88, blue: 0.64), subtitle: h.address)
                        } header: { sectionTitle("CASA") }
                    }
                    if !model.recentPlaces.isEmpty {
                        Section {
                            ForEach(model.recentPlaces) { p in
                                placeRow(p, icon: "clock", tint: Color(white: 0.79), subtitle: p.address)
                            }
                        } header: { sectionTitle("RECENTI") }
                    }
                    if model.homePlace == nil && model.recentPlaces.isEmpty {
                        Text("Cerca un posto o un indirizzo: la radio parte con la navigazione appena accendi l'auto (o subito, se è già accesa).")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.plain)
            .overlay { if searching && results.isEmpty { ProgressView() } }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Cerca un posto o un indirizzo")
            .autocorrectionDisabled()
            .task(id: query) { await search() }
            .navigationTitle("Manda all'auto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Annulla") { dismiss() } } }
            .navigationDestination(item: $selected) { p in
                DestinationDetail(place: p) { dismiss() }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s).font(.system(size: 13, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
    }

    private func placeRow(_ p: SavedPlace, icon: String, tint: Color, subtitle: String) -> some View {
        Button { selected = p } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 36, height: 36)
                    .background(tint.opacity(0.16), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let d = distanceFromCar(p) {
                    Text(Fmt.distance(d)).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func distanceFromCar(_ p: SavedPlace) -> Double? {
        guard let car = model.position else { return nil }
        return CLLocation(latitude: car.lat, longitude: car.lon).distance(from: CLLocation(latitude: p.lat, longitude: p.lon))
    }

    /// Ricerca di Apple Mappe vicino all'auto, mentre scrivi (con una piccola pausa).
    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { results = []; return }
        try? await Task.sleep(nanoseconds: 350_000_000)
        if Task.isCancelled { return }
        searching = true
        defer { searching = false }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = q
        req.resultTypes = [.pointOfInterest, .address]
        if let p = model.position {
            req.region = MKCoordinateRegion(center: p.coordinate, latitudinalMeters: 60_000, longitudinalMeters: 60_000)
        }
        guard let resp = try? await MKLocalSearch(request: req).start(), !Task.isCancelled else { return }
        var kinds: [String: MKPointOfInterestCategory] = [:]
        let list: [SavedPlace] = resp.mapItems.prefix(15).map { item in
            let pm = item.placemark
            let street = [pm.thoroughfare, pm.subThoroughfare].compactMap { $0 }.joined(separator: " ")
            let address = [street.isEmpty ? nil : street, pm.locality].compactMap { $0 }.joined(separator: ", ")
            let p = SavedPlace(name: item.name ?? address, address: address,
                               lat: pm.coordinate.latitude, lon: pm.coordinate.longitude)
            if let c = item.pointOfInterestCategory { kinds[p.id] = c }
            return p
        }
        poiKinds = kinds
        results = list
    }

    private func icon(for cat: MKPointOfInterestCategory?) -> String {
        guard let c = cat else { return "mappin" }
        switch c {
        case .hospital, .pharmacy: return "cross.fill"
        case .gasStation: return "fuelpump.fill"
        case .evCharger: return "bolt.car.fill"
        case .restaurant, .cafe, .bakery: return "fork.knife"
        case .parking: return "parkingsign"
        case .store, .foodMarket: return "bag.fill"
        case .hotel: return "bed.double.fill"
        default: return "mappin.circle.fill"
        }
    }

    private func tint(for cat: MKPointOfInterestCategory?) -> Color {
        guard let c = cat else { return Color(red: 0.61, green: 0.75, blue: 1) }
        switch c {
        case .hospital, .pharmacy: return Color.brandRedLight
        case .gasStation, .evCharger: return Color(red: 0.96, green: 0.77, blue: 0.42)
        default: return Color(red: 0.61, green: 0.75, blue: 1)
        }
    }
}

/// Conferma: mappa con auto e meta, distanza e pulsante «Manda all'auto».
struct DestinationDetail: View {
    @Environment(AppModel.self) private var model
    let place: SavedPlace
    var onSent: () -> Void
    @State private var sending = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Map(initialPosition: .automatic) {
                    if let car = model.position {
                        MapPolyline(coordinates: [car.coordinate, place.coordinate])
                            .stroke(Color(red: 0.3, green: 0.55, blue: 1),
                                    style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [1, 9]))
                        Annotation("La mia auto", coordinate: car.coordinate, anchor: .center) {
                            CarMarker(heading: nil)
                        }
                        .annotationTitles(.hidden)
                    }
                    Marker(place.name, coordinate: place.coordinate).tint(Color.brandRed)
                }
                .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                .frame(height: 300)
                .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(place.name).font(.system(size: 24, weight: .bold))
                        if !place.address.isEmpty {
                            Text(place.address).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 8) {
                        StatBox(title: "Dall'auto, in linea d'aria", value: distanceText)
                        StatBox(title: "Auto", value: model.statusText)
                    }

                    Button {
                        guard !sending else { return }
                        sending = true
                        Task {
                            await model.sendDestination(place)
                            sending = false
                            onSent()
                        }
                    } label: {
                        Label(sending ? "Invio…" : "Manda all'auto", systemImage: "location.north.line.fill")
                            .font(.system(size: 17, weight: .bold))
                            .panelLabel(primary: true, height: 56)
                    }
                    .buttonStyle(.plain)
                    .disabled(sending)

                    Label {
                        Text(model.radioOnline
                             ? "La radio è accesa: la navigazione parte subito."
                             : "La radio è spenta: appena accendi l'auto la navigazione parte da sola verso questa destinazione (vale 12 ore).")
                    } icon: {
                        Image(systemName: model.radioOnline ? "checkmark.circle.fill" : "moon.zzz.fill")
                    }
                    .font(.footnote)
                    .foregroundStyle(model.radioOnline ? Color(red: 0.44, green: 0.88, blue: 0.64)
                                                       : Color(red: 0.96, green: 0.77, blue: 0.42))
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(model.radioOnline ? Color(red: 0.06, green: 0.16, blue: 0.11)
                                                  : Color(red: 0.16, green: 0.12, blue: 0.03),
                                in: RoundedRectangle(cornerRadius: 12))

                    if place.name != "Casa" {
                        Button {
                            model.setHome(place)
                            model.toast = "Salvata come Casa"
                        } label: {
                            Label("Imposta come Casa", systemImage: "house")
                                .font(.subheadline)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("Manda all'auto")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var distanceText: String {
        guard let car = model.position else { return "–" }
        let d = CLLocation(latitude: car.lat, longitude: car.lon)
            .distance(from: CLLocation(latitude: place.lat, longitude: place.lon))
        return Fmt.distance(d)
    }
}
