import SwiftUI
import CoreLocation
import MapKit
import UIKit

/// Posizione e bussola del telefono, solo mentre «Trova l'auto» è aperta.
@Observable
final class PhoneCompass: NSObject, CLLocationManagerDelegate {
    var location: CLLocation?
    var heading: Double?
    var denied = false
    @ObservationIgnored private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 1
        manager.headingFilter = 2
    }

    func start() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: denied = true
        default: break
        }
        manager.startUpdatingLocation()
        if CLLocationManager.headingAvailable() { manager.startUpdatingHeading() }
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.stopUpdatingHeading()
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        denied = m.authorizationStatus == .denied || m.authorizationStatus == .restricted
        if !denied { m.startUpdatingLocation() }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        if let l = locs.last, l.horizontalAccuracy >= 0 { location = l }
    }

    func locationManager(_ m: CLLocationManager, didUpdateHeading h: CLHeading) {
        guard h.headingAccuracy >= 0 else { return }
        heading = h.trueHeading >= 0 ? h.trueHeading : h.magneticHeading
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}

/// Foto e nota del parcheggio: restano solo su questo telefono e valgono finché l'auto è lì.
enum ParkingMemo {
    private static var file: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("parcheggio.jpg")
    }

    static func isValid(for car: CLLocationCoordinate2D) -> Bool {
        let d = UserDefaults.standard
        guard d.object(forKey: "memoLat") != nil else { return false }
        let at = CLLocation(latitude: d.double(forKey: "memoLat"), longitude: d.double(forKey: "memoLon"))
        return at.distance(from: CLLocation(latitude: car.latitude, longitude: car.longitude)) < 80
    }

    static func note(for car: CLLocationCoordinate2D) -> String {
        isValid(for: car) ? (UserDefaults.standard.string(forKey: "memoNote") ?? "") : ""
    }

    static func photo(for car: CLLocationCoordinate2D) -> UIImage? {
        guard isValid(for: car) else { return nil }
        return UIImage(contentsOfFile: file.path)
    }

    /// L'auto si è spostata: foto e nota del parcheggio vecchio non servono più.
    static func clearIfMoved(car: CLLocationCoordinate2D) {
        let d = UserDefaults.standard
        guard d.object(forKey: "memoLat") != nil, !isValid(for: car) else { return }
        d.removeObject(forKey: "memoLat"); d.removeObject(forKey: "memoLon"); d.removeObject(forKey: "memoNote")
        try? FileManager.default.removeItem(at: file)
    }

    private static func anchor(_ car: CLLocationCoordinate2D) {
        let d = UserDefaults.standard
        if !isValid(for: car) {
            d.removeObject(forKey: "memoNote")
            try? FileManager.default.removeItem(at: file)
        }
        d.set(car.latitude, forKey: "memoLat")
        d.set(car.longitude, forKey: "memoLon")
    }

    static func save(note: String, car: CLLocationCoordinate2D) {
        anchor(car)
        UserDefaults.standard.set(note, forKey: "memoNote")
    }

    static func save(photo: UIImage, car: CLLocationCoordinate2D) {
        anchor(car)
        let img = photo.resized(maxSide: 1600)
        try? img.jpegData(compressionQuality: 0.8)?.write(to: file, options: .atomic)
    }
}

private extension UIImage {
    func resized(maxSide: CGFloat) -> UIImage {
        let s = max(size.width, size.height)
        guard s > maxSide else { return self }
        let k = maxSide / s
        let target = CGSize(width: size.width * k, height: size.height * k)
        return UIGraphicsImageRenderer(size: target).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}

struct FindCarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var compass = PhoneCompass()
    @State private var note = ""
    @State private var photo: UIImage?
    @State private var editingNote = false
    @State private var noteDraft = ""
    @State private var showCamera = false
    @State private var showPhoto = false
    @State private var aligned = false
    @State private var showAR = false

    private var car: CLLocationCoordinate2D? { model.position?.coordinate }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let car {
                ScrollView {
                    VStack(spacing: 0) {
                        dial(car: car)
                        distanceText(car: car)
                        memoCard
                        actions(car: car)
                    }
                    .padding(.bottom, 20)
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                Spacer()
                Text("La radio non ha ancora mandato la posizione dell'auto.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(30)
                Spacer()
            }
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear {
            compass.start()
            if let car {
                ParkingMemo.clearIfMoved(car: car)
                note = ParkingMemo.note(for: car)
                photo = ParkingMemo.photo(for: car)
            }
        }
        .onDisappear { compass.stop() }
        .alert("Nota sul parcheggio", isPresented: $editingNote) {
            TextField("Es. piano -2, colonna B", text: $noteDraft)
            Button("Annulla", role: .cancel) {}
            Button("Salva") {
                guard let car else { return }
                note = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                ParkingMemo.save(note: note, car: car)
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { img in
                guard let car else { return }
                ParkingMemo.save(photo: img, car: car)
                photo = ParkingMemo.photo(for: car)
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $showAR) {
            ARFindView(compass: compass)
        }
        .fullScreenCover(isPresented: $showPhoto) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                closeButton { showPhoto = false }.padding(16)
            }
        }
    }

    // MARK: Parti

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Trova l'auto").font(.system(size: 24, weight: .bold))
                Spacer()
                closeButton { dismiss() }
            }
            Text(subtitle).font(.system(size: 16)).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 6)
    }

    private func closeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .background(Color(white: 0.12), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Chiudi")
    }

    private var subtitle: String {
        let street = model.address.isEmpty ? "Posizione dell'auto" : model.address
        if model.isMoving { return "\(street) · in movimento" }
        guard let at = parkedAt else { return street }
        return "\(street) · parcheggiata \(Fmt.dayTime(at))"
    }

    /// Ora del parcheggio: fine dell'ultimo viaggio se finisce lì, altrimenti l'ultimo invio della radio.
    private var parkedAt: Double? {
        guard let p = model.position else { return nil }
        let here = CLLocation(latitude: p.lat, longitude: p.lon)
        if let t = model.trips.max(by: { $0.fine < $1.fine }),
           CLLocation(latitude: t.to.latitude, longitude: t.to.longitude).distance(from: here) < 200 {
            return t.fine
        }
        return p.aggiornato
    }

    private func geometry(car: CLLocationCoordinate2D) -> (dist: Double, rel: Double?)? {
        guard let me = compass.location else { return nil }
        let dist = me.distance(from: CLLocation(latitude: car.latitude, longitude: car.longitude))
        let b = bearing(from: me.coordinate, to: car)
        guard let h = compass.heading else { return (dist, nil) }
        var rel = (b - h).truncatingRemainder(dividingBy: 360)
        if rel > 180 { rel -= 360 }
        if rel < -180 { rel += 360 }
        return (dist, rel)
    }

    private func isNear(_ dist: Double) -> Bool { Self.isNear(dist, compass: compass) }

    static func isNear(_ dist: Double, compass: PhoneCompass) -> Bool {
        dist < max(12, min(compass.location?.horizontalAccuracy ?? 12, 25))
    }

    private func dial(car: CLLocationCoordinate2D) -> some View {
        let g = geometry(car: car)
        let rel = g?.rel ?? 0
        let near = g.map { isNear($0.dist) } ?? false
        return ZStack {
            Circle().fill(Color(white: 0.05))
            Circle().stroke(Color(white: 0.17), lineWidth: 2)
            ForEach(0..<8) { i in
                Capsule()
                    .fill(Color(white: i % 2 == 0 ? 0.33 : 0.2))
                    .frame(width: 2, height: i % 2 == 0 ? 14 : 8)
                    .offset(y: -132)
                    .rotationEffect(.degrees(Double(i) * 45))
            }
            if g?.rel != nil && !near {
                ArcShape(from: min(0, rel), to: max(0, rel))
                    .stroke(Color.brandRed, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .padding(4)
            }
            if near {
                VStack(spacing: 6) {
                    Image(systemName: "car.fill").font(.system(size: 64))
                    Text("È qui intorno").font(.system(size: 20, weight: .semibold))
                }
                .foregroundStyle(Color.brandRed)
            } else if g == nil {
                VStack(spacing: 8) {
                    ProgressView()
                    Text(compass.denied ? "Consenti la posizione nelle impostazioni dell'iPhone" : "Cerco la tua posizione…")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(40)
            } else {
                ArrowShape()
                    .fill(Color.brandRed)
                    .overlay(ArrowHalfShape().fill(Color.brandRedLight.opacity(0.45)))
                    .frame(width: 108, height: 170)
                    .rotationEffect(.degrees(rel))
                    .animation(.easeOut(duration: 0.25), value: rel)
                    .opacity(g?.rel == nil ? 0.35 : 1)
            }
        }
        .frame(width: 290, height: 290)
        .padding(.top, 18)
        .onChange(of: abs(rel) < 12) { _, ok in
            if ok && !aligned { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            aligned = ok
        }
    }

    private func distanceText(car: CLLocationCoordinate2D) -> some View {
        let g = geometry(car: car)
        return VStack(spacing: 6) {
            if let g {
                let (num, unit) = Self.distanceParts(g.dist)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(num).font(.system(size: 64, weight: .bold)).monospacedDigit()
                    Text(unit).font(.system(size: 28, weight: .semibold)).foregroundStyle(.secondary)
                }
                Text(directionText(g))
                    .font(.system(size: 16)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let acc = compass.location?.horizontalAccuracy, acc > 40 {
                    Text("GPS del telefono impreciso (±\(Int(acc)) m)")
                        .font(.footnote.weight(.semibold)).foregroundStyle(.orange)
                }
            }
        }
        .padding(.top, 14).padding(.horizontal, 16)
    }

    private func directionText(_ g: (dist: Double, rel: Double?)) -> String {
        Self.directionText(dist: g.dist, rel: g.rel, compass: compass)
    }

    static func directionText(dist: Double, rel: Double?, compass: PhoneCompass) -> String {
        if isNear(dist, compass: compass) { return "Sei arrivato: guardati intorno" }
        guard let r = rel else { return "in linea d'aria · bussola non disponibile" }
        let a = abs(r), side = r > 0 ? "destra" : "sinistra"
        let dir: String
        switch a {
        case ..<15: dir = "dritto davanti a te"
        case ..<45: dir = "avanti e leggermente a \(side)"
        case ..<110: dir = "sulla tua \(side)"
        case ..<155: dir = "dietro di te, a \(side)"
        default: dir = "dietro di te"
        }
        return "in linea d'aria · \(dir)"
    }

    static func distanceParts(_ m: Double) -> (String, String) {
        if m < 1000 { return ("\(max(5, Int((m / 5).rounded()) * 5))", "m") }
        let km = m / 1000
        return (km < 10 ? String(format: "%.1f", km).replacingOccurrences(of: ".", with: ",") : "\(Int(km.rounded()))", "km")
    }

    private var memoCard: some View {
        HStack(spacing: 12) {
            Button { if photo != nil { showPhoto = true } else { showCamera = true } } label: {
                ZStack {
                    Color(white: 0.13)
                    if let photo {
                        Image(uiImage: photo).resizable().scaledToFill()
                    } else {
                        Image(systemName: "camera").font(.system(size: 26)).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 92, height: 92)
                .clipShape(RoundedRectangle(cornerRadius: 11))
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 4) {
                Text(note.isEmpty ? "Ricordati dov'è" : note)
                    .font(.system(size: 17, weight: .semibold)).lineLimit(3)
                Text(note.isEmpty && photo == nil
                     ? "Scatta una foto o scrivi una nota (piano, colonna, uscita)."
                     : "Foto e nota tue, solo su questo telefono. Si cancellano quando l'auto riparte.")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.line))
        .padding(.horizontal, 16).padding(.top, 18)
    }

    private func actions(car: CLLocationCoordinate2D) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button { showCamera = true } label: {
                    Label(photo == nil ? "Foto" : "Nuova foto", systemImage: "camera.fill").panelLabel(height: 52)
                }
                Button { noteDraft = note; editingNote = true } label: {
                    Label("Nota", systemImage: "pencil").panelLabel(height: 52)
                }
            }
            if ARFinder.supported {
                Button { showAR = true } label: {
                    Label("Cerca con la fotocamera (AR)", systemImage: "arkit").panelLabel(height: 52)
                }
            }
            Button { walk(to: car) } label: {
                Text("Indicazioni a piedi in Mappe").font(.system(size: 16, weight: .bold)).panelLabel(primary: true, height: 54)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.top, 12)
    }

    private func walk(to car: CLLocationCoordinate2D) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: car))
        item.name = "La mia auto"
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }

    private func bearing(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        Self.bearing(from: a, to: b)
    }

    static func bearing(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let la1 = a.latitude * .pi / 180, la2 = b.latitude * .pi / 180
        let dl = (b.longitude - a.longitude) * .pi / 180
        let y = sin(dl) * cos(la2)
        let x = cos(la1) * sin(la2) - sin(la1) * cos(la2) * cos(dl)
        let deg = atan2(y, x) * 180 / .pi
        return (deg + 360).truncatingRemainder(dividingBy: 360)
    }
}

// MARK: - Forme

/// Freccia a punta (verso l'alto).
struct ArrowShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.midX, y: r.minY + r.height * 0.81))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Metà sinistra della freccia, più chiara (effetto rilievo).
struct ArrowHalfShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX, y: r.minY + r.height * 0.81))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Arco sul bordo del quadrante, da [from] a [to] gradi (0 = in alto, senso orario).
struct ArcShape: Shape {
    var from: Double
    var to: Double
    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(from, to) }
        set { from = newValue.first; to = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.addArc(center: CGPoint(x: r.midX, y: r.midY), radius: min(r.width, r.height) / 2,
                 startAngle: .degrees(from - 90), endAngle: .degrees(to - 90), clockwise: false)
        return p
    }
}

// MARK: - Fotocamera

struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        c.delegate = context.coordinator
        return c
    }

    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onImage(img) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
