import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct Game: Codable, Equatable {
    let id: String
    let title: String
    let store: String
    let publisher: String
    let steamID: String?
    var favoriteKey: String { "\(id)|\(store)" }
    var artwork: URL? {
        guard let steamID = steamID else { return nil }
        return URL(string: "https://cdn.cloudflare.steamstatic.com/steam/apps/\(steamID)/library_600x900_2x.jpg")
    }
    func matches(_ query: String) -> Bool {
        query.isEmpty || "\(title) \(store) \(publisher)".localizedCaseInsensitiveContains(query)
    }
}

enum CatalogError: LocalizedError {
    case invalidResponse, http(Int), empty
    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "Unexpected catalog response."
        case .http(let code): return "Catalog HTTP error \(code)."
        case .empty: return "The server returned no available games."
        }
    }
}

enum CatalogParser {
    static func parse(_ data: Data) throws -> [Game] {
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw CatalogError.invalidResponse }
        var seen = Set<String>()
        let games = rows.compactMap { row -> Game? in
            guard row["status"] as? String == "AVAILABLE", let raw = row["title"] as? String else { return nil }
            let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            let publisher = row["publisher"] as? String ?? ""
            let rawStore = (row["store"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let store = rawStore.isEmpty ? (publisher.lowercased().contains("ncsoft") ? "NCSoft" : "Unknown") : rawStore
            var steamID: String?
            if let rawURL = row["steamUrl"] as? String, let url = URL(string: rawURL), url.host?.lowercased() == "store.steampowered.com" {
                let parts = url.pathComponents
                if let idx = parts.firstIndex(of: "app"), idx + 1 < parts.count {
                    let value = parts[idx + 1]
                    if !value.isEmpty && value.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) { steamID = value }
                }
            }
            let id = steamID ?? (row["id"] as? String) ?? (row["id"] as? NSNumber)?.stringValue ?? title
            let game = Game(id: id, title: title, store: store, publisher: publisher, steamID: steamID)
            return seen.insert(game.favoriteKey).inserted ? game : nil
        }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        guard !games.isEmpty else { throw CatalogError.empty }
        return games
    }
}

final class CatalogService {
    private let endpoint = URL(string: "https://static.nvidiagrid.net/supported-public-game-list/locales/gfnpc-en-US.json")!
    private let session = URLSession(configuration: .ephemeral)
    private let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!.appendingPathComponent("legacy-catalog.json")
    func cached() -> [Game] { (try? JSONDecoder().decode([Game].self, from: Data(contentsOf: cache))) ?? [] }
    @discardableResult func fetch(_ done: @escaping (Result<[Game], Error>) -> Void) -> URLSessionDataTask {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let task = session.dataTask(with: request) { data, response, error in
            let result: Result<[Game], Error> = Result {
                if let error = error { throw error }
                guard let http = response as? HTTPURLResponse, let data = data else { throw CatalogError.invalidResponse }
                guard (200...299).contains(http.statusCode) else { throw CatalogError.http(http.statusCode) }
                let games = try CatalogParser.parse(data)
                if let encoded = try? JSONEncoder().encode(games) {
                    try? FileManager.default.createDirectory(at: self.cache.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: nil)
                    try? encoded.write(to: self.cache, options: .atomic)
                }
                return games
            }
            DispatchQueue.main.async { done(result) }
        }
        task.resume(); return task
    }
}
