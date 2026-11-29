import Foundation
import CoreFoundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Use expiry metadata only to shorten the local lifetime; never to grant permissions.
enum AuthLifecycle {
    static func nonempty(_ value: Any?) -> String? { guard let s = value as? String, !s.isEmpty else { return nil }; return s }
    static func jwtExpiry(_ token: String?) -> Date? {
        guard let parts = token?.split(separator: ".", omittingEmptySubsequences: false), parts.count == 3, parts[1].count < 65536 else { return nil }
        var base64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64), let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String:Any],
              let n = payload["exp"] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite, n.doubleValue > 0 else { return nil }
        return Date(timeIntervalSince1970: n.doubleValue)
    }
    static func effectiveExpiry(_ tokens: LegacyTokens) -> Date {
        [tokens.expiresAt, jwtExpiry(tokens.accessToken), jwtExpiry(tokens.idToken)].compactMap { $0 }.min() ?? tokens.expiresAt
    }
    static func needsRefresh(_ tokens: LegacyTokens, now: Date = Date()) -> Bool {
        effectiveExpiry(tokens).timeIntervalSince(now) <= 600
    }
    static func clientExpiry(_ json: [String:Any], now _: Date) -> Date? {
        guard let token = nonempty(json["client_token"]) else { return nil }
        // Device/refresh responses do not document a separate client-token lifetime.
        // Use an embedded expiry only as a local hint, otherwise report it as unknown.
        return jwtExpiry(token)
    }
    static func clientSummary(_ tokens: LegacyTokens, now: Date = Date()) -> String {
        guard nonempty(tokens.clientToken) != nil else { return "not supplied" }
        guard let expiry = tokens.clientTokenExpiresAt else { return "provider supplied; expiry unknown" }
        let remaining = expiry.timeIntervalSince(now)
        return remaining <= 0 ? "provider supplied; expired" : remaining <= 300 ? "provider supplied; expires within 5 minutes" : "provider supplied; not near expiry"
    }
    static func checkClock(_ response: HTTPURLResponse, now: Date = Date()) throws {
        // HTTPURLResponse.value(forHTTPHeaderField:) requires iOS 13.
        // HTTP field names are case-insensitive; allHeaderFields works on iOS 12.
        guard let header = response.allHeaderFields.first(where: { field in
            guard let name = field.key.base as? String else { return false }
            return name.caseInsensitiveCompare("Date") == .orderedSame
        })?.value as? String else { return }
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        guard let date = formatter.date(from: header) else { return }
        let skew = now.timeIntervalSince(date)
        if abs(skew) > 300 && abs(skew) < Double(Int.max) { throw LoginError.clockSkew(Int(skew.rounded())) }
    }
    static func merge(_ json: [String:Any], previous: LegacyTokens, now: Date = Date()) throws -> LegacyTokens {
        guard let access = nonempty(json["access_token"]), let number = json["expires_in"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite, number.doubleValue > 0 else { throw LoginError.malformed }
        let suppliedClient = nonempty(json["client_token"])
        let tokens = LegacyTokens(accessToken: access, idToken: nonempty(json["id_token"]) ?? previous.idToken,
                            expiresAt: now.addingTimeInterval(number.doubleValue), grantedScope: nonempty(json["scope"]) ?? previous.grantedScope,
                            refreshToken: nonempty(json["refresh_token"]) ?? previous.refreshToken,
                            clientToken: suppliedClient ?? previous.clientToken,
                            clientTokenExpiresAt: suppliedClient == nil ? previous.clientTokenExpiresAt : clientExpiry(json, now: now))
        guard effectiveExpiry(tokens) > now else { throw LoginError.expired }
        return tokens
    }
    static func responseError(code: Int, data: Data?) -> LoginError {
        let json = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String:Any] }
        if ["invalid_grant", "invalid_token", "token_revoked"].contains(json?["error"] as? String ?? "") { return .revoked }
        return .http(code)
    }
    static func isTemporary(_ error: Error) -> Bool {
        if case LoginError.http(let code) = error { return code == 408 || code == 429 || (500...599).contains(code) }
        if let network = error as? URLError { return [.timedOut, .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed].contains(network.code) }
        return false
    }
    static func request(_ tokens: LegacyTokens) throws -> URLRequest {
        guard let refresh = nonempty(tokens.refreshToken) else { throw LoginError.expired }
        var req = URLRequest(url: URL(string: "https://login.nvidia.com/token")!, timeoutInterval: 30)
        req.httpMethod = "POST"; req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = DeviceAuthWire.form(["grant_type":"refresh_token", "refresh_token":refresh, "client_id":DeviceAuthWire.clientID])
        return req
    }
}
// Main-queue coordinator. Never reuse an expired or explicitly revoked credential.
final class AuthCoordinator {
    typealias Completion = (Result<LegacyTokens,Error>) -> Void
    private let load: () -> LegacyTokens?, save: (LegacyTokens) throws -> Void, invalidate: () throws -> Void, http: URLSession
    private var task: URLSessionDataTask?, pending = [Completion](), generation = UUID()
    private var retryAfter: Date?, retryAccessToken: String?
    private(set) var lastOutcome = "not attempted"
    init(load: @escaping () -> LegacyTokens?, save: @escaping (LegacyTokens) throws -> Void, invalidate: @escaping () throws -> Void = {}, http: URLSession = URLSession(configuration: .ephemeral)) {
        self.load = load; self.save = save; self.invalidate = invalidate; self.http = http
    }
    func cancel() {
        generation = UUID(); task?.cancel(); task = nil; retryAfter = nil; retryAccessToken = nil; lastOutcome = "not attempted"
        let callbacks = pending; pending.removeAll(); callbacks.forEach { $0(.failure(LoginError.expired)) }
    }
    func fresh(_ done: @escaping Completion) {
        guard let tokens = load() else { done(.failure(LoginError.expired)); return }
        if !AuthLifecycle.needsRefresh(tokens) || (tokens.valid && AuthLifecycle.nonempty(tokens.refreshToken) == nil) { lastOutcome = "saved credential still valid"; done(.success(tokens)); return }
        if tokens.valid, retryAccessToken == tokens.accessToken, let deadline = retryAfter, deadline > Date() { lastOutcome = "temporary renewal backoff; saved credential still valid"; done(.success(tokens)); return }
        if task != nil { pending.append(done); return }
        let request: URLRequest
        do { request = try AuthLifecycle.request(tokens) } catch { done(.failure(error)); return }
        pending.append(done); let current = generation
        task = http.dataTask(with: request) { [weak self] data, response, error in
            let result = Result<LegacyTokens,Error> {
                if let error = error { throw error }
                guard let response = response as? HTTPURLResponse else { throw LoginError.malformed }
                try AuthLifecycle.checkClock(response)
                guard response.statusCode == 200 else { throw AuthLifecycle.responseError(code: response.statusCode, data: data) }
                guard let data = data, let json = try JSONSerialization.jsonObject(with: data) as? [String:Any] else { throw LoginError.malformed }
                return try AuthLifecycle.merge(json, previous: tokens)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.generation == current else { return }
                self.task = nil; let callbacks = self.pending; self.pending.removeAll()
                let saved: Result<LegacyTokens,Error>
                if self.load()?.accessToken != tokens.accessToken { saved = .failure(LoginError.expired); self.lastOutcome = "account changed" }
                else { switch result {
                case .success(let fresh):
                    self.retryAfter = nil; self.retryAccessToken = nil
                    saved = Result { try self.save(fresh); return fresh }; self.lastOutcome = (try? saved.get()) == nil ? "secure storage failed" : "renewed"
                case .failure(let error):
                    if case LoginError.revoked = error { saved = Result { try self.invalidate(); throw LoginError.revoked }; self.lastOutcome = "provider revoked saved authorization" }
                    else if tokens.valid && AuthLifecycle.isTemporary(error) {
                        self.retryAfter = Date().addingTimeInterval(30); self.retryAccessToken = tokens.accessToken; self.lastOutcome = "temporary renewal failure; saved credential still valid"; saved = .success(tokens)
                    } else { self.lastOutcome = "renewal failed"; saved = .failure(error) }
                } }
                callbacks.forEach { $0(saved) }
            }
        }; task?.resume()
    }
}
