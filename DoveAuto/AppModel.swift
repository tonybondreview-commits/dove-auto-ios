import Foundation
import SwiftUI
import CoreLocation
import UIKit

@MainActor
@Observable
final class AppModel {
    // Impostazioni
    var settings: GHSettings
    var ntfyTopic: String

    // Dati dal repository
    var position: Position?
    var guardConfig = GuardConfig()
    var commands: [RemoteCommand] = []
    var trips: [Trip] = []
    var recentPlaces: [SavedPlace] = []
    var homePlace: SavedPlace?
    @ObservationIgnored private var tripCache: [String: [[Double]]] = [:]
    @ObservationIgnored private var placeNames: [String: String] = [:]
    var responses: [String: CommandResponse] = [:]

    // Stato interfaccia
    var address = ""
    var errorMessage: String?
    var isLoading = false
    var toast: String?
    var alarmSeenKey: String

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var photoCache: [String: UIImage] = [:]
    @ObservationIgnored private var lastGeocodeKey = ""
    @ObservationIgnored private var lastHapticKey = ""
    @ObservationIgnored private let geocoder = CLGeocoder()
    @ObservationIgnored private var headSha: String?
    @ObservationIgnored private var headEtag: String?
    @ObservationIgnored private var syncing = false

    static let onlineMs: Double = 10 * 60_000
    static let movingMs: Double = 3 * 60_000
    static let alarmDistance: Double = 150

    init() {
        let d = UserDefaults.standard
        settings = GHSettings(owner: d.string(forKey: "owner") ?? "tonybondreview-commits",
                              repo: d.string(forKey: "repo") ?? "autohome-dati",
                              branch: d.string(forKey: "branch") ?? "main",
                              token: Keychain.get("token") ?? "")
        ntfyTopic = d.string(forKey: "ntfy") ?? ""
        alarmSeenKey = d.string(forKey: "alarmSeenKey") ?? ""
        let dec = JSONDecoder()
        recentPlaces = d.data(forKey: "recentPlaces").flatMap { try? dec.decode([SavedPlace].self, from: $0) } ?? []
        homePlace = d.data(forKey: "homePlace").flatMap { try? dec.decode(SavedPlace.self, from: $0) }
        placeNames = (d.dictionary(forKey: "placeNames") as? [String: String]) ?? [:]
    }

    var client: GitHubClient { GitHubClient(s: settings) }
    var isConfigured: Bool { settings.isComplete }

    func saveSettings(_ s: GHSettings, ntfy: String) {
        settings = s
        ntfyTopic = ntfy
        let d = UserDefaults.standard
        d.set(s.owner, forKey: "owner")
        d.set(s.repo, forKey: "repo")
        d.set(s.branch, forKey: "branch")
        d.set(ntfy, forKey: "ntfy")
        Keychain.set(s.token, for: "token")
        Task { await refresh() }
    }

    func testConnection(_ s: GHSettings) async -> String {
        do {
            let f = try await GitHubClient(s: s).get("posizione.json")
            return f == nil ? "Connessione OK, ma la radio non ha ancora inviato posizioni." : "Connessione OK ✓"
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - Stato calcolato

    var radioOnline: Bool {
        guard let p = position else { return false }
        return Date().ms - p.aggiornato < Self.onlineMs
    }

    var isMoving: Bool {
        guard let p = position, radioOnline else { return false }
        return p.stato == "movimento" && Date().ms - p.aggiornato < Self.movingMs
    }

    var statusText: String {
        guard position != nil else { return isConfigured ? "Nessuna posizione ancora" : "Da configurare" }
        if isMoving { return "In movimento" }
        return radioOnline ? "Ferma · radio accesa" : "Parcheggiata"
    }

    var alarm: AlarmInfo? {
        guard guardConfig.armato == true, let p = position else { return nil }
        let since = guardConfig.armatoDa ?? 0
        var dist = 0.0
        if let la = guardConfig.armatoLat, let lo = guardConfig.armatoLon {
            dist = CLLocation(latitude: la, longitude: lo).distance(from: CLLocation(latitude: p.lat, longitude: p.lon))
        }
        let started = (p.avvioRadio ?? 0) > since
        guard started || dist > Self.alarmDistance else { return nil }
        let key = "\(Int64(since)):\(started ? Int64(p.avvioRadio ?? 0) : -1)"
        return AlarmInfo(distance: dist, started: started, key: key)
    }

    var showAlarm: Bool {
        guard let a = alarm else { return false }
        return a.key != alarmSeenKey
    }

    func dismissAlarm() {
        guard let a = alarm else { return }
        alarmSeenKey = a.key
        UserDefaults.standard.set(a.key, forKey: "alarmSeenKey")
    }

    var liveActive: Bool {
        guard let last = commands.last(where: { $0.tipo == "live" || $0.tipo == "stop_live" }),
              last.tipo == "live" else { return false }
        let now = Date().ms
        guard now < last.scade else { return false }
        let start = responses[last.id]?.at ?? last.creato
        let duration = last.parametri?["durata"]?.number ?? 600
        return now < start + duration * 1000
    }

    var latestPhotoPath: String? {
        commands.reversed().compactMap { responses[$0.id]?.risultato?.file }.first
    }

    func state(of c: RemoteCommand) -> String {
        if let r = responses[c.id] { return r.stato }
        return Date().ms > c.scade ? "scaduto" : "attesa"
    }

    func label(of c: RemoteCommand) -> String {
        switch c.tipo {
        case "foto":
            return c.parametri?["camera"]?.string == "strada" ? "Foto strada" : "Foto abitacolo"
        case "naviga":
            return "Naviga: \(c.parametri?["nome"]?.string ?? "destinazione")"
        case "messaggio":
            let t = c.parametri?["testo"]?.string ?? ""
            return "Messaggio: “\(t.prefix(30))\(t.count > 30 ? "…" : "")”"
        default:
            return CommandType(rawValue: c.tipo)?.title ?? c.tipo
        }
    }

    // MARK: - Aggiornamento

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.sync()
                let ms: UInt64 = self.liveActive ? 2_000 : 3_000
                try? await Task.sleep(nanoseconds: ms * 1_000_000)
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// Aggiornamento manuale: rilegge tutto.
    func refresh() async { await sync(force: true) }

    /// Ogni 3 s (2 s in diretta) chiede a GitHub solo "è cambiato qualcosa?".
    /// Se sì, legge i soli file cambiati alla versione esatta del commit: mai dati vecchi.
    func sync(force: Bool = false) async {
        guard isConfigured, !syncing else { return }
        syncing = true
        if force { isLoading = true }
        defer { syncing = false; isLoading = false }
        let c = client
        do {
            guard let head = try await c.head(etag: force ? nil : headEtag) else { return }
            if head.sha == headSha && !force { headEtag = head.etag; return }
            let previous = headSha

            var changedFiles: Set<String>? = nil
            if !force, let previous { changedFiles = await c.changedFiles(from: previous, to: head.sha) }
            let changed = changedFiles
            let needP = changed?.contains("posizione.json") ?? true
            let needG = changed?.contains("config.json") ?? true
            let needQ = changed?.contains("comandi.json") ?? true
            let needR = changed?.contains("risposte.json") ?? true
            let needV = changed?.contains("viaggi.json") ?? true
            let ref = head.sha
            let dec = JSONDecoder()

            async let p = Self.fetch(c, "posizione.json", ref, needP)
            async let g = Self.fetch(c, "config.json", ref, needG)
            async let q = Self.fetch(c, "comandi.json", ref, needQ)
            async let r = Self.fetch(c, "risposte.json", ref, needR)
            async let v = Self.fetch(c, "viaggi.json", ref, needV)
            let (pf, gf, qf, rf, vf) = try await (p, g, q, r, v)

            if needP, let pf, let decoded = try? dec.decode(Position.self, from: pf.data) {
                position = decoded
            }
            if needG {
                guardConfig = gf.flatMap { try? dec.decode(GuardConfig.self, from: $0.data) } ?? GuardConfig()
            }
            if needQ {
                commands = qf.flatMap { try? dec.decode(CommandsFile.self, from: $0.data) }?.coda ?? []
            }
            if needR {
                let list = rf.flatMap { try? dec.decode(ResponsesFile.self, from: $0.data) }?.risposte ?? []
                responses = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            }
            if needV {
                trips = vf.flatMap { try? dec.decode(TripsFile.self, from: $0.data) }?.viaggi ?? []
            }
            errorMessage = nil
            // solo a lettura riuscita: se qualcosa fallisce, al prossimo giro si riprova
            headSha = head.sha
            headEtag = head.etag

            if let pos = position { geocode(pos) }
            if let a = alarm, showAlarm, a.key != lastHapticKey {
                lastHapticKey = a.key
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private nonisolated static func fetch(_ c: GitHubClient, _ path: String, _ ref: String,
                                          _ needed: Bool) async throws -> GitHubClient.RemoteFile? {
        guard needed else { return nil }
        return try await c.get(path, ref: ref)
    }

    private func geocode(_ p: Position) {
        let key = String(format: "%.4f,%.4f", p.lat, p.lon)
        guard key != lastGeocodeKey else { return }
        lastGeocodeKey = key
        Task {
            let loc = CLLocation(latitude: p.lat, longitude: p.lon)
            if let pm = try? await geocoder.reverseGeocodeLocation(loc, preferredLocale: Locale(identifier: "it_IT")).first {
                let road = [pm.thoroughfare, pm.subThoroughfare].compactMap { $0 }.joined(separator: " ")
                address = [road.isEmpty ? nil : road, pm.locality].compactMap { $0 }.joined(separator: ", ")
            } else {
                address = String(format: "%.5f, %.5f", p.lat, p.lon)
            }
        }
    }

    func photo(_ path: String) async -> UIImage? {
        if let img = photoCache[path] { return img }
        guard let data = try? await client.raw(path), let img = UIImage(data: data) else { return nil }
        photoCache[path] = img
        return img
    }

    // MARK: - Antifurto

    func setGuard(_ on: Bool) async {
        let now = Date().ms64
        let lat = position?.lat, lon = position?.lon, topic = ntfyTopic
        do {
            let next = try await client.updateJSON("config.json", message: on ? "antifurto ON" : "antifurto OFF") { base in
                var b = base
                if on {
                    b["armato"] = true
                    b["armatoDa"] = now
                    if let lat, let lon {
                        b["armatoLat"] = lat
                        b["armatoLon"] = lon
                    } else {
                        b["armatoLat"] = NSNull()
                        b["armatoLon"] = NSNull()
                    }
                    b["ntfy"] = topic
                } else {
                    b["armato"] = false
                }
                return b
            }
            if let d = try? JSONSerialization.data(withJSONObject: next),
               let g = try? JSONDecoder().decode(GuardConfig.self, from: d) {
                guardConfig = g
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            toast = on ? "Antifurto attivato" : "Antifurto disattivato"
        } catch {
            toast = error.localizedDescription
        }
    }

    // MARK: - Comandi a distanza

    func send(_ type: CommandType, parametri extra: [String: Any] = [:]) async {
        let now = Date().ms64
        let suffix = String(Int.random(in: 0..<1_679_616), radix: 36)
        let id = String(now, radix: 36) + suffix
        let params = type.defaultParams.merging(extra) { _, new in new }
        let cmd: [String: Any] = ["id": id, "tipo": type.rawValue, "parametri": params,
                                  "creato": now, "scade": now + type.ttlMs, "da": "iphone"]
        do {
            let next = try await client.updateJSON("comandi.json", message: "comando \(type.rawValue)") { base in
                var coda = (base["coda"] as? [[String: Any]]) ?? []
                coda = coda.filter { (($0["scade"] as? NSNumber)?.int64Value ?? 0) > now - 86_400_000 }
                coda.append(cmd)
                if coda.count > 30 { coda.removeFirst(coda.count - 30) }
                return ["v": 1, "coda": coda]
            }
            if let d = try? JSONSerialization.data(withJSONObject: next),
               let f = try? JSONDecoder().decode(CommandsFile.self, from: d) {
                commands = f.coda ?? []
            }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            let name = type == .foto ? "Foto" : type.title
            toast = radioOnline ? "\(name): inviato alla radio" : "\(name): in coda, partirà alla prossima accensione"
        } catch {
            toast = error.localizedDescription
        }
    }

    // MARK: - Manda all'auto

    func sendDestination(_ place: SavedPlace) async {
        await send(.naviga, parametri: ["nome": place.name, "indirizzo": place.address,
                                       "lat": place.lat, "lon": place.lon])
        recentPlaces.removeAll { $0.id == place.id }
        recentPlaces.insert(place, at: 0)
        if recentPlaces.count > 8 { recentPlaces.removeLast(recentPlaces.count - 8) }
        if let d = try? JSONEncoder().encode(recentPlaces) { UserDefaults.standard.set(d, forKey: "recentPlaces") }
    }

    func setHome(_ place: SavedPlace?) {
        homePlace = place.map { SavedPlace(name: "Casa", address: $0.address, lat: $0.lat, lon: $0.lon) }
        if let h = homePlace, let d = try? JSONEncoder().encode(h) {
            UserDefaults.standard.set(d, forKey: "homePlace")
        } else {
            UserDefaults.standard.removeObject(forKey: "homePlace")
        }
    }

    /// La destinazione mandata più di recente e non ancora eseguita dalla radio.
    var pendingDestination: RemoteCommand? {
        guard let c = commands.last(where: { $0.tipo == "naviga" }) else { return nil }
        return state(of: c) == "attesa" ? c : nil
    }

    // MARK: - Diario dei viaggi

    func tripPoints(_ t: Trip) async -> [[Double]] {
        let path = t.file ?? "viaggi/\(Int64(t.id)).json"
        if let p = tripCache[path] { return p }
        guard let f = try? await client.get(path),
              let d = try? JSONDecoder().decode(TripDetail.self, from: f.data) else { return [] }
        let pts = d.punti ?? []
        tripCache[path] = pts
        return pts
    }

    /// Nome breve di un luogo (via o città), calcolato una volta sola e ricordato.
    func placeName(_ c: CLLocationCoordinate2D) async -> String {
        if let h = homePlace,
           CLLocation(latitude: h.lat, longitude: h.lon).distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude)) < 150 {
            return "Casa"
        }
        let key = String(format: "%.4f,%.4f", c.latitude, c.longitude)
        if let n = placeNames[key] { return n }
        let g = CLGeocoder()
        guard let pm = try? await g.reverseGeocodeLocation(CLLocation(latitude: c.latitude, longitude: c.longitude),
                                                            preferredLocale: Locale(identifier: "it_IT")).first else {
            return String(format: "%.4f, %.4f", c.latitude, c.longitude)
        }
        let name = pm.areasOfInterest?.first ?? [pm.thoroughfare, pm.locality].compactMap { $0 }.joined(separator: ", ")
        let n = name.isEmpty ? (pm.locality ?? key) : name
        placeNames[key] = n
        UserDefaults.standard.set(placeNames, forKey: "placeNames")
        return n
    }
}
