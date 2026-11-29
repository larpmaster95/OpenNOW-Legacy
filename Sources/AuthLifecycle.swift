import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Refresh only using credentials explicitly returned by the same OAuth provider.
enum AuthLifecycle {
    static func needsRefresh(_ tokens: LegacyTokens, now: Date = Date()) -> Bool {
        tokens.expiresAt.timeIntervalSince(now) <= 120
    }
    static func merge(_ json: [String:Any], previous: LegacyTokens, now: Date = Date()) throws -> LegacyTokens {
        guard let access = json["access_token"] as? String, !access.isEmpty,
              let lifetime = (json["expires_in"] as? NSNumber)?.doubleValue, lifetime.isFinite, lifetime > 0 else { throw LoginError.malformed }
        func nonempty(_ value: Any?) -> String? { guard let s = value as? String, !s.isEmpty else { return nil }; return s }
        return LegacyTokens(accessToken: access, idToken: nonempty(json["id_token"]) ?? previous.idToken,
                            expiresAt: now.addingTimeInterval(lifetime), grantedScope: nonempty(json["scope"]) ?? previous.grantedScope,
                            refreshToken: nonempty(json["refresh_token"]) ?? previous.refreshToken)
    }
    static func request(_ tokens: LegacyTokens) throws -> URLRequest {
        guard let refresh = tokens.refreshToken, !refresh.isEmpty else { throw LoginError.expired }
        var req = URLRequest(url: URL(string: "https://login.nvidia.com/token")!, timeoutInterval: 30)
        req.httpMethod = "POST"; req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = DeviceAuthWire.form(["grant_type":"refresh_token", "refresh_token":refresh, "client_id":DeviceAuthWire.clientID])
        return req
    }
}
// Main-queue coordinator. Concurrent callers join one refresh, sign-out cancels it.
final class AuthCoordinator {
    typealias Completion = (Result<LegacyTokens,Error>) -> Void
    private let load: () -> LegacyTokens?, save: (LegacyTokens) throws -> Void, http: URLSession
    private var task: URLSessionDataTask?, pending = [Completion](), generation = UUID()
    init(load: @escaping () -> LegacyTokens?, save: @escaping (LegacyTokens) throws -> Void, http: URLSession = URLSession(configuration: .ephemeral)) {
        self.load = load; self.save = save; self.http = http
    }
    func cancel() {
        generation = UUID(); task?.cancel(); task = nil
        let callbacks = pending; pending.removeAll(); callbacks.forEach { $0(.failure(LoginError.expired)) }
    }
    func fresh(_ done: @escaping Completion) {
        guard let tokens = load() else { done(.failure(LoginError.expired)); return }
        if !AuthLifecycle.needsRefresh(tokens) || (tokens.valid && tokens.refreshToken == nil) { done(.success(tokens)); return }
        if task != nil { pending.append(done); return }
        let request: URLRequest
        do { request = try AuthLifecycle.request(tokens) } catch { done(.failure(error)); return }
        pending.append(done); let current = generation
        task = http.dataTask(with: request) { [weak self] data, response, error in
            let result = Result<LegacyTokens,Error> {
                if let error = error { throw error }
                guard let code = (response as? HTTPURLResponse)?.statusCode else { throw LoginError.malformed }
                guard code == 200 else { throw LoginError.http(code) }
                guard let data = data, let json = try JSONSerialization.jsonObject(with: data) as? [String:Any] else { throw LoginError.malformed }
                return try AuthLifecycle.merge(json, previous: tokens)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.generation == current else { return }
                self.task = nil; let callbacks = self.pending; self.pending.removeAll()
                let saved = result.flatMap { fresh in Result { try self.save(fresh); return fresh } }
                callbacks.forEach { $0(saved) }
            }
        }; task?.resume()
    }
}
