import Foundation

// Independent implementation based on the documented Kasumi and Vita poll behavior.
// Retry only reads of an already allocated session, never creation or authorization.
struct SessionPollingPolicy {
    static let interval: TimeInterval = 2
    static let maxFailures = 12
    private(set) var failures = 0
    mutating func reset() { failures = 0 }
    static func waiting(_ status: Int) -> Bool { (0...3).contains(status) }
    mutating func retryDelay(for error: Error) -> TimeInterval? {
        let transient: Bool
        if let failure = error as? CloudFailure {
            // Unknown provider rejections are not safe to retry. Only the generic
            // internal error (4), or a bare transient HTTP response, qualifies.
            let label = failure.providerLabel ?? ""
            transient = [408, 500, 502, 503, 504].contains(failure.status ?? 0)
                && (failure.providerStatus == nil || failure.providerStatus == 4)
                && (label.isEmpty || label.hasPrefix("INTERNAL_ERROR_STATUS"))
        } else if let error = error as? URLError {
            transient = [.timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet, .dnsLookupFailed].contains(error.code)
        } else { transient = false }
        guard transient, failures < Self.maxFailures else { return nil }
        failures += 1
        return Double(min(15, 2 << min(failures - 1, 3)))
    }
    // Only follow an HTTPS control hostname within the existing provider DNS
    // allowlist. Do not send credentials to arbitrary IPs or external domains.
    static func controlBase(_ session: [String:Any]) -> String? {
        guard let control = session["sessionControlInfo"] as? [String:Any] else { return nil }
        let candidates = (control["ip"] as? [String]) ?? [control["ip"] as? String ?? ""]
        for raw in candidates {
            let host = raw.lowercased()
            guard !host.isEmpty, host.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-").contains($0) }),
                  normalizedEndpointHost(from: host) == host,
                  ["cloudmatchbeta.nvidiagrid.net", "cloudmatch.nvidiagrid.net"].contains(where: { host.hasSuffix("." + $0) || host == $0 }) else { continue }
            return "https://" + host
        }
        return nil
    }
}
