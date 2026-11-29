import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Callback-based port of the upstream NVIDIA device authorization flow.
struct LegacyTokens: Codable {
    let accessToken: String
    let idToken: String?
    let expiresAt: Date
    var grantedScope: String? = nil
    var refreshToken: String? = nil
    // Optional credential issued by the provider, never synthesized. Retained only in Keychain.
    var clientToken: String? = nil
    var clientTokenExpiresAt: Date? = nil
    var valid: Bool { AuthLifecycle.effectiveExpiry(self) > Date() }
}
struct LoginPrompt {
    let code: String
    let url: URL
    let expires: Date
    let deviceCode: String
    let interval: TimeInterval
}
enum LoginError: LocalizedError {
    case malformed, expired, denied, revoked, clockSkew(Int), http(Int), storage
    var errorDescription: String? {
        switch self {
        case .malformed: return "NVIDIA returned an unexpected response."
        case .expired: return "Sign-in expired. Start a new code."
        case .denied: return "NVIDIA declined the sign-in."
        case .http(let status): return "NVIDIA sign-in HTTP error \(status)."
        case .revoked: return "NVIDIA rejected the saved authorization. Sign in again."
        case .clockSkew(let seconds): return "Device clock is \(Int(ceil(abs(Double(seconds)) / 60))) minutes \(seconds > 0 ? "ahead of" : "behind") NVIDIA. Enable automatic date and time, then sign in again."
        case .storage: return "Unable to save the session securely."
        }
    }
}
enum DeviceAuthWire {
    static let requestedScope = "openid consent email tk_client age"
    static let clientID = "q61ddeJrVt7O90Nl-P-N7I36yctih4Ml6FyXLrb6j-U"
    static let providerID = "PDiAhv2kJTFeQ7WOPqiQ2tRZ7lGhR2X11dXvM4TZSxg"
    static func form(_ fields: [String: String]) -> Data {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        func escape(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        return Data(fields.keys.sorted().map { "\(escape($0))=\(escape(fields[$0]!))" }.joined(separator: "&").utf8)
    }
    static func prompt(_ json: [String: Any], now: Date = Date()) throws -> LoginPrompt {
        guard let device = json["device_code"] as? String, !device.isEmpty,
              let code = json["user_code"] as? String, !code.isEmpty,
              let raw = (json["verification_uri_complete"] ?? json["verification_uri"] ?? json["verification_url"]) as? String,
              let url = URL(string: raw), url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              let host = url.host?.lowercased(), host == "nvidia.com" || host.hasSuffix(".nvidia.com") || host == "geforcenow.com" || host.hasSuffix(".geforcenow.com") || host == "nvda.com" || host.hasSuffix(".nvda.com") || host == "gfn.link" else { throw LoginError.malformed }
        let lifetime = min(3600, max(1, (json["expires_in"] as? NSNumber)?.doubleValue ?? 600))
        let interval = max(5, (json["interval"] as? NSNumber)?.doubleValue ?? 5)
        return LoginPrompt(code: code, url: url, expires: now.addingTimeInterval(lifetime), deviceCode: device, interval: interval)
    }
    enum PollResult { case pending, slowDown, success(LegacyTokens) }
    static func poll(_ json: [String: Any], status: Int, now: Date = Date()) throws -> PollResult {
        if (200..<300).contains(status) {
            guard let token = json["access_token"] as? String, !token.isEmpty else { throw LoginError.malformed }
            let seconds = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
            guard seconds.isFinite, seconds > 0 else { throw LoginError.malformed }
            return .success(LegacyTokens(accessToken: token, idToken: json["id_token"] as? String, expiresAt: now.addingTimeInterval(seconds), grantedScope: json["scope"] as? String, refreshToken: json["refresh_token"] as? String,
                clientToken: AuthLifecycle.nonempty(json["client_token"]), clientTokenExpiresAt: AuthLifecycle.clientExpiry(json, now: now)))
        }
        switch json["error"] as? String {
        case "authorization_pending": return .pending
        case "slow_down": return .slowDown
        case "access_denied": throw LoginError.denied
        case "expired_token": throw LoginError.expired
        default: throw LoginError.http(status)
        }
    }
}
// All callbacks and state changes run on the main queue. Generation IDs discard late replies.
final class DeviceLogin {
    private let session: URLSession
    private var generation = UUID()
    private var task: URLSessionDataTask?
    private var scheduled: DispatchWorkItem?
    init(session: URLSession = URLSession(configuration: .ephemeral)) { self.session = session }
    func cancel() { generation = UUID(); task?.cancel(); task = nil; scheduled?.cancel(); scheduled = nil }
    func start(deviceID: String, onPrompt: @escaping (LoginPrompt) -> Void, done: @escaping (Result<LegacyTokens, Error>) -> Void) {
        cancel(); let current = generation
        send(path: "device/authorize", fields: ["client_id": DeviceAuthWire.clientID, "scope": DeviceAuthWire.requestedScope, "device_id": deviceID, "display_name": "OpenNOW Legacy", "idp_id": DeviceAuthWire.providerID], current: current) { result in
            do {
                let (json, status) = try result.get()
                guard (200..<300).contains(status) else { throw LoginError.http(status) }
                let prompt = try DeviceAuthWire.prompt(json)
                onPrompt(prompt)
                self.schedule(prompt, interval: prompt.interval, current: current, done: done)
            } catch { done(.failure(error)) }
        }
    }
    private func schedule(_ prompt: LoginPrompt, interval: TimeInterval, current: UUID, done: @escaping (Result<LegacyTokens, Error>) -> Void) {
        guard current == generation else { return }
        let remaining = prompt.expires.timeIntervalSinceNow
        guard remaining > 0 else { done(.failure(LoginError.expired)); return }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, current == self.generation else { return }
            guard Date() < prompt.expires else { done(.failure(LoginError.expired)); return }
            self.send(path: "token", fields: ["grant_type": "urn:ietf:params:oauth:grant-type:device_code", "device_code": prompt.deviceCode, "client_id": DeviceAuthWire.clientID], current: current) { result in
                do {
                    let (json, status) = try result.get()
                    switch try DeviceAuthWire.poll(json, status: status) {
                    case .pending: self.schedule(prompt, interval: interval, current: current, done: done)
                    case .slowDown: self.schedule(prompt, interval: interval + 5, current: current, done: done)
                    case .success(let tokens): done(.success(tokens))
                    }
                } catch { done(.failure(error)) }
            }
        }
        scheduled = work; DispatchQueue.main.asyncAfter(deadline: .now() + min(interval, remaining), execute: work)
    }
    private func send(path: String, fields: [String: String], current: UUID, done: @escaping (Result<([String: Any], Int), Error>) -> Void) {
        var request = URLRequest(url: URL(string: "https://login.nvidia.com/\(path)")!, timeoutInterval: 30)
        request.httpMethod = "POST"; request.httpBody = DeviceAuthWire.form(fields)
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        task = session.dataTask(with: request) { [weak self] data, response, error in
            let result: Result<([String: Any], Int), Error> = Result {
                if let error = error { throw error }
                guard let http = response as? HTTPURLResponse, let data = data else { throw LoginError.malformed }
                try AuthLifecycle.checkClock(http)
                guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw LoginError.http(http.statusCode) }
                return (json, http.statusCode)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.generation == current else { return }
                self.task = nil; done(result)
            }
        }; task?.resume()
    }
}
