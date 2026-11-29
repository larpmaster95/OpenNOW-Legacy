import Foundation

// Deliberately stores only endpoint categories, verbs, HTTP codes and durations.
// No URL paths, headers, IDs, token claims, payloads or raw response text.
final class ProtocolTrace {
    static let shared = ProtocolTrace()
    private var lines = [String]()
    func record(endpoint: CloudCatalogWire.Endpoint, method: String, status: Int?, elapsed: TimeInterval) {
        let category: String
        switch endpoint {
        case .userInfo: category = "Identity"
        case .serverInfo: category = "Server discovery"
        case .authenticated: category = "Account catalog"
        case .publicInfo: category = "Public discovery"
        case .publicCatalog: category = "Public catalog"
        case .accountInfo: category = "Storefront"
        case .membership: category = "Membership"
        case .session: category = "Session"
        }
        let verb = ["GET","POST","DELETE"].contains(method) ? method : "OTHER"
        let code = status.map { "HTTP \($0)" } ?? "Network error"
        let ms = Int(min(300000,max(0,elapsed.isFinite ? elapsed * 1000 : 0)))
        lines.append("\(verb) \(category): \(code) (\(ms) ms)")
        if lines.count > 30 { lines.removeFirst(lines.count - 30) }
    }
    func report() -> String { lines.isEmpty ? "No requests recorded." : lines.joined(separator: "\n") }
    func clear() { lines.removeAll() }
}
