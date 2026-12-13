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
                await self.refresh()
                let seconds: UInt64 = self.liveActive ? 5 : 20
                try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    func refresh() async {
        guard isConfigured else { return }
        isLoading = true
        defer { isLoading = false }
        let c = client
        do {
            async let p = c.get("posizione.json")
            async let g = c.get("config.json")
            async let q = c.get("comandi.json")
            async let r = c.get("risposte.json")
            let (pf, gf, qf, rf) = try await (p, g, q, r)

            let dec = JSONDecoder()
            if let pf, let decoded = try? dec.decode(Position.self, from: pf.data) { position = decoded }
            guardConfig = gf.flatMap { try? dec.decode(GuardConfig.self, from: $0.data) } ?? GuardConfig()
            commands = qf.flatMap { try? dec.decode(CommandsFile.self, from: $0.data) }?.coda ?? []
            let list = rf.flatMap { try? dec.decode(ResponsesFile.self, from: $0.data) }?.risposte ?? []
            responses = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            errorMessage = nil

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
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            await refresh()
        } catch {
            toast = error.localizedDescription
        }
    }
}
