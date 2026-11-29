import Foundation
import CoreFoundation

// All values in the shareable report are bounded provider enums or coarse states.
// No token, subject ID, account name, store identifier, or raw response is exported.
enum AccountDiagnosticsWire {
    static let accountQuery = "{ userAccount { subscriptions { id } storesData { store accountLinkingData { expiresIn userIdentifier } } } }"
    static func accountBody(minimal: Bool = false) -> [String:Any] {
        ["query": minimal ? minimalAccountQuery : accountQuery]
    }
    // Never export arbitrary GraphQL messages, extension strings or paths.
    static func graphQLErrorSummary(_ json: [String:Any]) -> String? {
        guard let errors = json["errors"] as? [[String:Any]], !errors.isEmpty else { return nil }
        let allowed = Set(["GRAPHQL_VALIDATION_FAILED", "GRAPHQL_PARSE_FAILED", "BAD_USER_INPUT", "UNAUTHENTICATED", "FORBIDDEN", "INTERNAL_SERVER_ERROR", "BAD_REQUEST", "NOT_FOUND", "UNAUTHORIZED"])
        let codes = Set(errors.compactMap { ($0["extensions"] as? [String:Any])?["code"] as? String }.filter { allowed.contains($0) })
        return "GraphQL errors: \(errors.count) • Codes: \(codes.isEmpty ? "not reported" : codes.sorted().joined(separator: ", "))"
    }
    static func authorizationRejected(_ json: [String:Any]) -> Bool {
        let errors = json["errors"] as? [[String:Any]] ?? []
        let denied = Set(["UNAUTHENTICATED", "FORBIDDEN", "UNAUTHORIZED"])
        return errors.contains { row in
            guard let code = (row["extensions"] as? [String:Any])?["code"] as? String else { return false }
            return denied.contains(code)
        }
    }
    static func canRetryRead(_ json: [String:Any]) -> Bool {
        guard let errors = json["errors"] as? [[String:Any]], !errors.isEmpty else { return false }
        // Only a validation/parse rejection warrants trying a narrower query.
        let retryable = Set(["GRAPHQL_VALIDATION_FAILED", "GRAPHQL_PARSE_FAILED", "BAD_USER_INPUT", "BAD_REQUEST"])
        return errors.allSatisfy { error in
            guard let code = (error["extensions"] as? [String:Any])?["code"] as? String else { return false }
            return retryable.contains(code)
        }
    }
    static let minimalAccountQuery = "{ userAccount { storesData { store } } }"
    static func scopeSummary(_ granted: String?) -> String {
        let expected = DeviceAuthWire.requestedScope.split(separator: " ").map(String.init)
        guard let granted = granted, granted.count <= 4096 else { return "Requested scopes: " + expected.joined(separator: ", ") + "\nGranted scopes: not reported; no inference from token contents." }
        let actual = Set(granted.split(whereSeparator: { $0.isWhitespace }).map(String.init))
        let present = expected.filter { actual.contains($0) }.joined(separator: ", ")
        let missing = expected.filter { !actual.contains($0) }.joined(separator: ", ")
        return "Requested scopes: \(expected.joined(separator: ", "))\nGranted requested scopes: \(present)\nMissing requested scopes: \(missing)"
    }
    static func label(_ value: Any?) -> String? {
        guard let s = value as? String, s.count <= 48, s.range(of: "^[A-Za-z][A-Za-z0-9_ -]*$", options: .regularExpression) != nil else { return nil }
        return s
    }
    static func account(_ json: [String:Any]) -> [String:Any]? {
        guard (json["errors"] == nil || (json["errors"] as? [[String:Any]])?.isEmpty == true), let data = json["data"] as? [String:Any], let account = data["userAccount"] as? [String:Any] else { return nil }
        return account
    }
    static func stores(_ json: [String:Any]) -> [[String:Any]]? {
        guard let rows = account(json)?["storesData"] as? [[String:Any]], rows.count <= 128 else { return nil }; return rows
    }
    static func normalizeStore(_ value: String) -> String {
        let name = value.uppercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_")
        return ["EPIC", "EGS", "EPIC_GAMES", "EPIC_GAMES_STORE"].contains(name) ? "EPIC" : name
    }
    static func linkState(_ entry: [String:Any]) -> String {
        guard let link = entry["accountLinkingData"] as? [String:Any] else { return "reported (details unavailable)" }
        if let expiry = SessionConnectionPolicy.integer(link["expiresIn"]), expiry < -1 { return "reported (expired)" }
        return "reported"
    }
    static func accountSummary(_ json: [String:Any]) -> String {
        guard let rows = stores(json) else { return "Store connections: unavailable (GraphQL response incomplete or rejected)." + (graphQLErrorSummary(json).map { "\n" + $0 } ?? "") }
        let known = Set(["STEAM","EPIC","GOG","XBOX","UBISOFT","UBISOFT_CONNECT","EA","EA_APP","BATTLE_NET","BATTLENET","HOYOVERSE","MICROSOFT","RIOT","RIOT_GAMES"])
        let lines = rows.compactMap { entry -> String? in
            guard let raw = entry["store"] as? String else { return nil }; let name = normalizeStore(raw)
            guard known.contains(name) else { return nil }; return "\(name): \(linkState(entry))"
        }.sorted()
        let subscriptions = (account(json)?["subscriptions"] as? [[String:Any]]).flatMap { $0.count <= 128 ? $0.count : nil }
        return "Store connections: \(rows.count) reported\n" + (lines.isEmpty ? "No recognized store entries returned." : lines.joined(separator: "\n")) + "\nSubscription records: \(subscriptions.map(String.init) ?? "unknown")\nStore connection does not establish game ownership."
    }
    static func subscriptionURL(subject: String, vpc: String) -> URL? {
        guard !subject.isEmpty, subject.count <= 256, !vpc.isEmpty, vpc.count <= 128 else { return nil }
        var url = URLComponents(string: "https://mes.geforcenow.com/v4/subscriptions")!
        url.queryItems = [URLQueryItem(name:"serviceName",value:"gfn_pc"),URLQueryItem(name:"languageCode",value:"en_US"),URLQueryItem(name:"vpcId",value:vpc),URLQueryItem(name:"userId",value:subject)]
        return url.url
    }
    static func gameplayAllowed(_ json: [String:Any]) -> Bool? {
        let nested = (json["currentSubscriptionState"] as? [String:Any])?["isGamePlayAllowed"] as? Bool
        let root = json["isGamePlayAllowed"] as? Bool
        if nested == false || root == false { return false }
        return nested ?? root
    }
    static func membershipSummary(_ json: [String:Any]) -> String {
        let state = json["currentSubscriptionState"] as? [String:Any] ?? [:]
        let allowed = gameplayAllowed(json).map { $0 ? "Yes" : "No" } ?? "Unknown"
        let features = json["features"] as? [String:Any] ?? [:]
        let resolutions = (features["resolutions"] as? [[String:Any]] ?? []).compactMap { row -> String? in
            guard row["isEntitled"] as? Bool == true, let w = SessionConnectionPolicy.integer(row["widthInPixels"]), let h = SessionConnectionPolicy.integer(row["heightInPixels"]), let f = SessionConnectionPolicy.integer(row["framesPerSecond"]), (1...16384).contains(w), (1...16384).contains(h), (1...1000).contains(f) else { return nil }; return "\(w)×\(h) @ \(f) FPS"
        }
        let remaining = (json["remainingTimeInMinutes"] as? NSNumber).flatMap { number -> String? in
            guard CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite, (0...10000000).contains(number.doubleValue) else { return nil }
            return String(format:"%g min", number.doubleValue)
        } ?? "Unknown"
        let shape = "Membership fields: state \(json["currentSubscriptionState"] == nil ? "absent" : "present") • remaining time \(json["remainingTimeInMinutes"] == nil ? "absent" : "present")"
        return "\(shape)\nMembership: \(label(json["membershipTier"]) ?? "Unknown")\nSubscription state: \(label(state["state"]) ?? "Unknown")\nGameplay allowed: \(allowed)\nRemaining playtime: \(remaining)\nEntitled video modes: \(resolutions.isEmpty ? "Not reported" : Array(Set(resolutions)).sorted().prefix(128).joined(separator: ", "))"
    }
    static func requestFailure(_ error: Error) -> String {
        if let failure = error as? CloudFailure, let status = failure.status { return "HTTP \(status)" + (failure.safeDetails.map { " • " + $0 } ?? "") }
        return "Unavailable (network or invalid response)"
    }
}
