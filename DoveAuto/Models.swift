import Foundation
import CoreLocation

/// posizione.json scritto dalla radio
struct Position: Decodable, Equatable {
    var aggiornato: Double
    var fix: Double?
    var avvioRadio: Double?
    var stato: String?
    var lat: Double
    var lon: Double
    var precisione: Double?
    var velocita: Double?
    var direzione: Double?
    var traccia: [[Double]]?

    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}

/// config.json scritto dall'app (antifurto)
struct GuardConfig: Decodable, Equatable {
    var armato: Bool?
    var armatoDa: Double?
    var armatoLat: Double?
    var armatoLon: Double?
    var ntfy: String?
}

/// Valore JSON generico per i parametri dei comandi
enum JSONValue: Decodable, Equatable {
    case string(String), number(Double), bool(Bool), null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else { self = .string((try? c.decode(String.self)) ?? "") }
    }

    var string: String? { if case .string(let s) = self { return s }; return nil }
    var number: Double? { if case .number(let n) = self { return n }; return nil }
}

struct RemoteCommand: Decodable, Identifiable, Equatable {
    var id: String
    var tipo: String
    var parametri: [String: JSONValue]?
    var creato: Double
    var scade: Double
}

struct CommandsFile: Decodable { var coda: [RemoteCommand]? }

struct CommandResult: Decodable, Equatable {
    var file: String?
    var ms: Double?
    var messaggio: String?
}

struct CommandResponse: Decodable, Equatable {
    var id: String
    var stato: String
    var at: Double?
    var risultato: CommandResult?
    var errore: String?
}

struct ResponsesFile: Decodable { var risposte: [CommandResponse]? }

struct AlarmInfo: Equatable {
    var distance: Double
    var started: Bool
    var key: String
}

/// Comandi che la radio sa eseguire (vedi COMANDI.md)
enum CommandType: String, CaseIterable {
    case posizione, live, stopLive = "stop_live", foto, sirena, messaggio, ping

    var title: String {
        switch self {
        case .posizione: return "Posizione adesso"
        case .live: return "Segui in diretta"
        case .stopLive: return "Ferma diretta"
        case .foto: return "Foto"
        case .sirena: return "Sirena"
        case .messaggio: return "Messaggio"
        case .ping: return "Ping"
        }
    }

    /// Validità del comando se la radio è spenta
    var ttlMs: Int64 {
        switch self {
        case .posizione, .live, .foto: return 24 * 3_600_000
        case .stopLive: return 30 * 60_000
        case .sirena, .messaggio, .ping: return 10 * 60_000
        }
    }

    var defaultParams: [String: Any] {
        switch self {
        case .live: return ["durata": 600, "intervallo": 5]
        case .sirena: return ["secondi": 15]
        default: return [:]
        }
    }
}
