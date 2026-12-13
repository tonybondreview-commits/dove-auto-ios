import Foundation

struct GHSettings: Equatable {
    var owner: String
    var repo: String
    var branch: String
    var token: String

    var isComplete: Bool { !owner.isEmpty && !repo.isEmpty && !token.isEmpty }
}

enum GHError: LocalizedError {
    case notConfigured, unauthorized, conflict, http(Int), badResponse

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Inserisci utente, repository e token nelle impostazioni"
        case .unauthorized: return "Token non valido o scaduto"
        case .conflict: return "Il file è cambiato nel frattempo, riprova"
        case .http(let code): return "GitHub ha risposto con errore \(code)"
        case .badResponse: return "Risposta non valida da GitHub"
        }
    }
}

/// Legge e scrive file nel repository privato dei dati (GitHub Contents API).
struct GitHubClient {
    let s: GHSettings

    struct RemoteFile {
        let data: Data
        let sha: String
    }

    private func contentsURL(_ path: String, query: [URLQueryItem] = []) -> URL {
        var c = URLComponents()
        c.scheme = "https"
        c.host = "api.github.com"
        c.path = "/repos/\(s.owner)/\(s.repo)/contents/\(path)"
        if !query.isEmpty { c.queryItems = query }
        return c.url!
    }

    private func request(_ url: URL, method: String = "GET",
                         accept: String = "application/vnd.github+json") -> URLRequest {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 20)
        r.httpMethod = method
        r.setValue("Bearer \(s.token)", forHTTPHeaderField: "Authorization")
        r.setValue(accept, forHTTPHeaderField: "Accept")
        r.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        return r
    }

    private func readQuery() -> [URLQueryItem] {
        [URLQueryItem(name: "ref", value: s.branch),
         URLQueryItem(name: "_", value: String(Date().ms64))]
    }

    private func status(_ resp: URLResponse) -> Int { (resp as? HTTPURLResponse)?.statusCode ?? 0 }

    /// Il file, oppure nil se non esiste ancora.
    func get(_ path: String) async throws -> RemoteFile? {
        guard s.isComplete else { throw GHError.notConfigured }
        let (data, resp) = try await URLSession.shared.data(for: request(contentsURL(path, query: readQuery())))
        switch status(resp) {
        case 200:
            guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let content = j["content"] as? String,
                  let sha = j["sha"] as? String,
                  let decoded = Data(base64Encoded: content.replacingOccurrences(of: "\n", with: ""))
            else { throw GHError.badResponse }
            return RemoteFile(data: decoded, sha: sha)
        case 404: return nil
        case 401: throw GHError.unauthorized
        case let code: throw GHError.http(code)
        }
    }

    func put(_ path: String, data: Data, sha: String?, message: String) async throws {
        guard s.isComplete else { throw GHError.notConfigured }
        var body: [String: Any] = ["message": message, "content": data.base64EncodedString(), "branch": s.branch]
        if let sha { body["sha"] = sha }
        var r = request(contentsURL(path), method: "PUT")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (_, resp) = try await URLSession.shared.data(for: r)
        switch status(resp) {
        case 200, 201: return
        case 409, 422: throw GHError.conflict
        case 401: throw GHError.unauthorized
        case let code: throw GHError.http(code)
        }
    }

    /// Contenuto grezzo (per le foto).
    func raw(_ path: String) async throws -> Data {
        guard s.isComplete else { throw GHError.notConfigured }
        let r = request(contentsURL(path, query: [URLQueryItem(name: "ref", value: s.branch)]),
                        accept: "application/vnd.github.raw+json")
        let (data, resp) = try await URLSession.shared.data(for: r)
        guard status(resp) == 200 else { throw GHError.http(status(resp)) }
        return data
    }

    /// Legge-modifica-scrive un file JSON, riprovando se nel frattempo è cambiato.
    func updateJSON(_ path: String, message: String,
                    mutate: ([String: Any]) -> [String: Any]) async throws -> [String: Any] {
        for attempt in 0..<3 {
            let file = try await get(path)
            var current: [String: Any] = [:]
            if let file, let obj = try? JSONSerialization.jsonObject(with: file.data) as? [String: Any] {
                current = obj
            }
            let next = mutate(current)
            let out = try JSONSerialization.data(withJSONObject: next, options: [.prettyPrinted, .sortedKeys])
            do {
                try await put(path, data: out, sha: file?.sha, message: message)
                return next
            } catch GHError.conflict where attempt < 2 {
                continue
            }
        }
        throw GHError.conflict
    }
}
