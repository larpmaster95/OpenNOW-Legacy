import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct LaunchVariant: Codable, Equatable {
    let id: String, store: String
}
struct CloudTitle: Codable, Equatable {
    let id: String, title: String, publisher: String, description: String
    let image: String?
    let variants: [LaunchVariant]
    let state: String?
    var artwork: URL? { guard let image = image, let url = URL(string: image), url.scheme == "https" else { return nil }; return url }
    func matches(_ q: String) -> Bool { q.isEmpty || (title + " " + publisher + " " + variants.map{$0.store}.joined(separator: " ")).localizedCaseInsensitiveContains(q) }
}
struct CloudFailure: LocalizedError {
    let message: String
    var status: Int? = nil
    var errorDescription: String? { message }
}
struct CloudPage {
    let games: [CloudTitle]; let next: String?
    static func parse(_ payload: [String: Any]) throws -> CloudPage {
        guard payload["errors"] == nil, let root = payload["data"] as? [String: Any], let apps = root["apps"] as? [String: Any], let items = apps["items"] as? [[String: Any]], let page = apps["pageInfo"] as? [String: Any], let more = page["hasNextPage"] as? Bool else { throw CloudFailure(message: "NVIDIA catalog query rejected or malformed.") }
        let games = items.compactMap { item -> CloudTitle? in
            guard let id = CloudCatalogWire.identifier(item["id"]), let title = item["title"] as? String, !title.isEmpty else { return nil }
            let images = item["images"] as? [String: Any] ?? [:]
            let gfn = item["gfn"] as? [String: Any] ?? [:]
            let options = (item["variants"] as? [[String: Any]] ?? []).compactMap { variant -> LaunchVariant? in
                guard let id = CloudCatalogWire.identifier(variant["id"]), let n = Int(id), n > 0 else { return nil }
                return LaunchVariant(id: id, store: variant["appStore"] as? String ?? "Auto")
            }
            return CloudTitle(id: id, title: title, publisher: item["publisherName"] as? String ?? "", description: item["shortDescription"] as? String ?? "", image: (images["GAME_BOX_ART"] ?? images["TV_BANNER"] ?? images["HERO_IMAGE"]) as? String, variants: options, state: gfn["playabilityState"] as? String)
        }
        let cursor = page["endCursor"] as? String
        if more && (cursor?.isEmpty != false || items.isEmpty) { throw CloudFailure(message: "Incomplete catalog pagination.") }
        return CloudPage(games: games, next: more ? cursor : nil)
    }
}
struct CloudAllocation {
    let id: String, status: Int, data: [String: Any]
    var adsRequired: Bool {
        let nested = [data, data["sessionProgress"] as? [String: Any] ?? [:], data["progressInfo"] as? [String: Any] ?? [:]]
        return nested.contains { row in ["sessionAdsRequired", "isAdsRequired"].contains { (row[$0] as? Bool) == true || (row[$0] as? String)?.lowercased() == "true" } } || !(data["sessionAds"] as? [[String: Any]] ?? []).isEmpty || (data["opportunity"] as? [String: Any])?["queuePaused"] as? Bool == true
    }
    var route: SessionConnectionPolicy.Route? { SessionConnectionPolicy.resolve(session: data, fallbackHost: nil) }
    var ready: Bool { [2,3].contains(status) && route != nil && !adsRequired }
    static func parse(_ json: [String: Any]) throws -> CloudAllocation {
        guard let request = json["requestStatus"] as? [String: Any], SessionConnectionPolicy.integer(request["statusCode"]) == 1, let session = json["session"] as? [String: Any], let id = session["sessionId"] as? String, !id.isEmpty, id.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_").contains($0) }), let status = SessionConnectionPolicy.integer(session["status"]) else { throw CloudFailure(message: "NVIDIA did not authorize the session. Check your account, membership or region." + CloudSessionDiagnostics.details(json)) }
        return CloudAllocation(id: id, status: status, data: session)
    }
}
// Catalog request profiles follow the supplied upstream iOS and Decky sources.
// Public browsing never carries account credentials or grants session access.
enum CloudCatalogWire {
    enum Endpoint { case serverInfo, authenticated, publicInfo, publicCatalog, session }
    static let upstreamAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36 NVIDIACEFClient/HEAD/debb5919f6 GFN-PC/2.0.88.129"
    static func identifier(_ value: Any?) -> String? {
        if let text = value as? String, !text.isEmpty { return text }
        if let number = value as? Int { return String(number) }
        return nil
    }
    static func headers(_ endpoint: Endpoint, token: String, client: String, device: String) -> [String:String] {
        switch endpoint {
        case .publicInfo, .publicCatalog:
            return ["Accept":"application/json", "Content-Type":"application/json", "User-Agent":"OpenNOWLegacy/0.4.3 (iOS)"]
        case .serverInfo, .authenticated:
            var headers = ["Accept":"application/json", "Authorization":"GFNJWT \(token)", "nv-client-id":"ec7e38d4-03af-4b58-b131-cfb0495903ab", "nv-client-type":"BROWSER", "nv-client-version":"2.0.88.129", "nv-client-streamer":"WEBRTC", "nv-device-os":"WINDOWS", "nv-device-type":"DESKTOP", "User-Agent":upstreamAgent]
            if endpoint == .authenticated {
                headers["Accept"] = "application/json, text/plain, */*"
                headers["Content-Type"] = "application/json"
                headers["Origin"] = "https://play.geforcenow.com"
                headers["Referer"] = "https://play.geforcenow.com/"
                headers["nv-client-type"] = "NATIVE"
                headers["nv-client-streamer"] = "NVIDIA-CLASSIC"
                headers["nv-browser-type"] = "CHROME"
            }
            return headers
        case .session:
            // This client implements WebRTC, not the upstream native NVST transport.
            // Match upstream NativeStreamNVSTConfiguration for the NVIDIA cloudmatch host.
            return ["Accept":"application/json", "Content-Type":"application/json", "Authorization":"GFNJWT \(token)", "nv-client-id":client, "nv-client-type":"BROWSER", "nv-client-version":"2.0.88.129", "nv-client-streamer":"WEBRTC", "nv-device-os":"WINDOWS", "nv-device-type":"DESKTOP", "nv-device-make":"APPLE", "nv-device-model":"iOS", "nv-browser-type":"CHROME", "x-device-id":device, "User-Agent":upstreamAgent]
        }
    }
    static func canUsePublicCatalog(_ error: Error) -> Bool {
        guard let failure = error as? CloudFailure else { return false }
        guard let status = failure.status else { return true }
        return [400, 404, 405, 422].contains(status) || (500...599).contains(status)
    }
    static func canUseDefaultVPC(_ error: Error) -> Bool { canUsePublicCatalog(error) }
    static func vpc(_ response: [String: Any]) -> String? {
        guard let value = (response["requestStatus"] as? [String:Any])?["serverId"] as? String, !value.isEmpty else { return nil }
        return value
    }
    static let publicQuery = """
    query DeckyCatalog($vpcId: String!, $locale: String!, $first: Int!, $after: String!) {
      apps(vpcId: $vpcId, language: $locale, first: $first, after: $after) {
        pageInfo { hasNextPage endCursor }
        items { id title images { GAME_BOX_ART TV_BANNER HERO_IMAGE GAME_LOGO KEY_ART }
          variants { id appStore storeId } }
      }
    }
    """
}
// Only expose bounded codes, machine status labels and coarse categories, never raw response text.
enum CloudSessionDiagnostics {
    static func vendorCode(_ value: Any?) -> UInt32? {
        let code: UInt32?
        if let raw = value as? String {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 12 else { return nil }
            if text.lowercased().hasPrefix("0x") { code = UInt32(text.dropFirst(2), radix: 16) }
            else if text.hasPrefix("-") { code = Int32(text).map { UInt32(bitPattern: $0) } }
            else if text.utf8.allSatisfy({ (48...57).contains($0) }) { code = UInt32(text) }
            else { code = UInt32(text, radix: 16) }
        } else if let n = SessionConnectionPolicy.integer(value) {
            code = UInt32(exactly: n) ?? Int32(exactly: n).map { UInt32(bitPattern: $0) }
        } else { code = nil }
        return code == 0 ? nil : code
    }
    static func machineLabel(_ value: Any?) -> String? {
        guard let text = value as? String, text.count <= 96,
              text.range(of: "^[A-Z][A-Z0-9_]{2,64}( [A-F0-9]{8})?$", options: .regularExpression) != nil,
              !text.contains("\n"), !text.contains("\r"), text.contains("_") else { return nil }
        return text
    }
    static func details(_ data: Data?) -> String {
        guard let data = data, let json = (try? JSONSerialization.jsonObject(with: data)) as? [String:Any] else { return "\nProvider returned no structured error (\(data?.count ?? 0) bytes)." }
        return details(json)
    }
    static func details(_ json: [String:Any]) -> String {
        let status = json["requestStatus"] as? [String:Any] ?? [:]
        let error = json["error"] as? [String:Any] ?? [:]
        var fields = [String]()
        for (label, value) in [("Provider status", status["statusCode"]), ("Provider error", status["errorCode"] ?? error["code"] ?? json["errorCode"])] {
            if let code = SessionConnectionPolicy.integer(value), (-999999999...999999999).contains(code) { fields.append("\(label): \(code)") }
        }
        if let label = machineLabel(status["statusDescription"]) { fields.append("Provider description: " + label) }
        let session = json["session"] as? [String:Any] ?? [:]
        if let code = vendorCode(status["unifiedErrorCode"]) { fields.append(String(format: "Unified error: 0x%08X", code)) }
        if let code = vendorCode(session["errorCode"]) { fields.append(String(format: "Session error: 0x%08X", code)) }
        let text = [status["statusDescription"], error["message"], json["message"], json["error"]].compactMap { $0 as? String }.joined(separator: " ").lowercased()
        let categories = [("age", "Age or account eligibility"), ("parental", "Parental controls"), ("membership", "Membership"), ("entitlement", "Entitlement"), ("region", "Region"), ("capacity", "Capacity"), ("resolution", "Resolution"), ("app id", "Launch ID"), ("appid", "Launch ID"), ("session limit", "Session limit"), ("token", "Authentication"), ("invalid", "Invalid request")]
        if let category = categories.first(where: { text.contains($0.0) }) { fields.append("Provider category: " + category.1) }
        return "\n" + (fields.isEmpty ? "No recognized provider error code." : fields.joined(separator: " • "))
    }
}
enum CloudSessionWire {
    static func body(_ game: CloudTitle, variant: LaunchVariant, profile: StreamVideoProfile, device: String) -> [String:Any] {
        // Match upstream WebRTC-compatible PC allocation protocol. Do not fabricate age,
        // ownership, linked accounts, connected controllers or ad completion.
        let signature = "opennow-ios-stream-v2;res=\(profile.width)x\(profile.height);fps=\(profile.fps);bitrate=\(profile.maxBitrateKbps / 1000);codec=H264;transport=webrtc;color=8bit420;hdr=0;l4s=0;keyboard=en-US;language=en-US"
        let meta = [["key":"SubSessionId","value":UUID().uuidString], ["key":"wssignaling","value":"1"], ["key":"GSStreamerType","value":"WebRTC"], ["key":"networkType","value":"Unknown"], ["key":"ClientImeSupport","value":"0"], ["key":"preferredLauncher","value":variant.store], ["key":"clientPhysicalResolution","value":"{\"horizontalPixels\":\(profile.width),\"verticalPixels\":\(profile.height)}"], ["key":"OpenNOWStreamSettingsSignature","value":signature], ["key":"surroundAudioInfo","value":"2"]]
        let data: [String:Any] = ["appId":variant.id,"internalTitle":game.title,"availableSupportedControllers":[Int](),"networkTestSessionId":NSNull(),"parentSessionId":NSNull(),"clientIdentification":"GFN-PC","deviceHashId":device,"clientVersion":"30.0","sdkVersion":"1.0","streamerVersion":1,"clientPlatformName":"browser","clientRequestMonitorSettings":[["monitorId":0,"positionX":0,"positionY":0,"widthInPixels":profile.width,"heightInPixels":profile.height,"framesPerSecond":profile.fps,"sdrHdrMode":0,"displayData":NSNull(),"hdr10PlusGamingData":NSNull(),"dpi":100]],"useOps":true,"audioMode":2,"metaData":meta,"sdrHdrMode":0,"clientDisplayHdrCapabilities":NSNull(),"surroundAudioInfo":0,"remoteControllersBitmap":0,"clientTimezoneOffset":TimeZone.current.secondsFromGMT()*1000,"enhancedStreamMode":1,"appLaunchMode":2,"secureRTSPSupported":false,"partnerCustomData":"","enablePersistingInGameSettings":false,"requestedStreamingFeatures":["reflex":false,"bitDepth":0,"trueHdr":false,"enabledL4S":false,"supportedHidDevices":0,"profile":0,"fallbackToLogicalResolution":false,"chromaFormat":0,"prefilterMode":0,"prefilterSharpness":0,"prefilterNoiseReduction":0,"hudStreamingMode":0]]
        return ["sessionRequestData":data]
    }
}
// Use only HTTPS CloudMatch locations returned by authenticated provider discovery.
struct CloudRegion: Equatable {
    let name: String
    let base: String
    static func parse(_ json: [String:Any]) -> [CloudRegion] {
        var seen = Set<String>()
        return (json["metaData"] as? [[String:Any]] ?? []).compactMap { item -> CloudRegion? in
            guard let name = item["key"] as? String, !name.isEmpty, !name.lowercased().hasPrefix("gfn-"),
                  let raw = item["value"] as? String, let url = URLComponents(string: raw),
                  url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
                  url.user == nil, url.password == nil, url.port == nil || url.port == 443,
                  url.query == nil, url.fragment == nil, url.path.isEmpty || url.path == "/",
                  ["cloudmatchbeta.nvidiagrid.net", "cloudmatch.nvidiagrid.net"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
            let base = "https://" + host
            guard seen.insert(base).inserted else { return nil }
            return CloudRegion(name: name, base: base)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
final class CloudAPI {
    private let token: String
    private let http: URLSession
    private(set) var catalogSource = "NVIDIA catalog"
    private let client = UUID().uuidString
    private let device: String
    private let base = "https://prod.cloudmatchbeta.nvidiagrid.net"
    private(set) var regions = [CloudRegion]()
    private(set) var selectedRegion: CloudRegion?
    private var sessionBases = [String:String]()
    var regionLabel: String { selectedRegion?.name ?? "Automatic" }
    func selectRegion(_ region: CloudRegion?) {
        if let region = region { guard regions.contains(region) else { return } }
        selectedRegion = region
    }
    func discoverRegions(done: @escaping (Result<[CloudRegion],Error>) -> Void) {
        call(URL(string: base + "/v2/serverInfo")!, endpoint: .serverInfo) { result in
            switch result {
            case .success(let response):
                self.regions = CloudRegion.parse(response)
                if let selected = self.selectedRegion, !self.regions.contains(selected) { self.selectedRegion = nil }
                done(.success(self.regions))
            case .failure(let error):
                self.regions = []; self.selectedRegion = nil; done(.failure(error))
            }
        }
    }
    init(_ tokens: LegacyTokens, device: String, http: URLSession = URLSession(configuration: .ephemeral)) { token = tokens.idToken ?? tokens.accessToken; self.device = device; self.http = http }
    private func call(_ url: URL, method: String = "GET", body: [String: Any]? = nil, endpoint: CloudCatalogWire.Endpoint = .session, done: @escaping (Result<[String: Any], Error>) -> Void) {
        var req = URLRequest(url: url, timeoutInterval: 30); req.httpMethod = method
        var headers = CloudCatalogWire.headers(endpoint, token: token, client: client, device: device)
        if endpoint == .session && method == "POST" {
            headers["Origin"] = "https://play.geforcenow.com"
            headers["Referer"] = "https://play.geforcenow.com/"
        }
        let stage = "\(method) \(url.host ?? "NVIDIA")\(url.path)"
        headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
        if let body = body { do { req.httpBody = try JSONSerialization.data(withJSONObject: body) } catch { done(.failure(error)); return } }
        http.dataTask(with: req) { data, response, error in
            let result = Result<[String: Any], Error> {
                if let error = error { throw error }; guard let response = response as? HTTPURLResponse else { throw CloudFailure(message: "No server response.") }
                guard (200...299).contains(response.statusCode) else {
                    let details = endpoint == .session ? CloudSessionDiagnostics.details(data) + "\nTransport profile: browser / WebRTC (0.4.3)" : ""
                    throw CloudFailure(message: "\(stage): HTTP \(response.statusCode).\(details)", status: response.statusCode)
                }
                if response.statusCode == 204 || method == "DELETE" { return [:] }
                guard let data = data, let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CloudFailure(message: "\(stage): malformed service response.") }; return json
            }; DispatchQueue.main.async { done(result) }
        }.resume()
    }
    func catalog(progress: @escaping (Int) -> Void, done: @escaping (Result<[CloudTitle], Error>) -> Void) {
        catalogSource = "NVIDIA catalog"
        call(URL(string: base + "/v2/serverInfo")!, endpoint: .serverInfo) { result in
            let vpc: String
            switch result {
            case .success(let response): vpc = CloudCatalogWire.vpc(response) ?? "GFN-PC"
            case .failure(let error):
                guard CloudCatalogWire.canUseDefaultVPC(error) else { done(.failure(error)); return }
                vpc = "GFN-PC"
            }
            self.page(vpc: vpc, cursor: "", visited: [], games: [], publicCatalog: false, progress: progress) { result in
                switch result {
                case .success: done(result)
                case .failure(let error):
                    guard CloudCatalogWire.canUsePublicCatalog(error) else { done(.failure(error)); return }
                    self.publicBrowse(previousError: error, progress: progress, done: done)
                }
            }
        }
    }
    private func publicBrowse(previousError: Error, progress: @escaping (Int) -> Void, done: @escaping (Result<[CloudTitle], Error>) -> Void) {
        catalogSource = "NVIDIA public catalog (not your library)"
        progress(0)
        call(URL(string: base + "/v2/serverInfo")!, endpoint: .publicInfo) { result in
            // Same default as upstream Decky's public catalog. Browsing only; never used to select a streaming server.
            let vpc = (try? result.get()).flatMap(CloudCatalogWire.vpc) ?? "NP-AMS-08"
            self.page(vpc: vpc, cursor: "", visited: [], games: [], publicCatalog: true, progress: progress) { result in
                switch result {
                case .success: done(result)
                case .failure(let error): done(.failure(CloudFailure(message: "Account catalog: \(previousError.localizedDescription)\nPublic catalog: \(error.localizedDescription)")))
                }
            }
        }
    }
    private func page(vpc: String, cursor: String, visited: Set<String>, games: [CloudTitle], publicCatalog: Bool, progress: @escaping (Int) -> Void, done: @escaping (Result<[CloudTitle], Error>) -> Void) {
        guard visited.count < 100, !visited.contains(cursor) else { done(.failure(CloudFailure(message: "Catalog pagination stalled."))); return }
        let query = """
        query CompleteCatalog($vpcId: String!, $cursor: String!, $filters: AppFilterFields!, $sort: String!) {
          apps(vpcId: $vpcId, language: "en_US", orderBy: $sort, first: 250, after: $cursor, filters: $filters) {
            pageInfo { hasNextPage endCursor totalCount }
            items { id title shortDescription publisherName images { GAME_BOX_ART TV_BANNER HERO_IMAGE }
              variants { id appStore } gfn { playabilityState } }
          }
        }
        """
        let variables: [String:Any] = publicCatalog ? ["vpcId":vpc,"locale":"en_US","first":250,"after":cursor] : ["vpcId":vpc,"cursor":cursor,"filters":[String:Any](),"sort":"itemMetadata.relevance:DESC,sortName:ASC"]
        let url = URL(string: publicCatalog ? "https://public.games.geforce.com/graphql" : "https://games.geforce.com/graphql")!
        call(url, method: "POST", body: ["query":publicCatalog ? CloudCatalogWire.publicQuery : query,"variables":variables], endpoint: publicCatalog ? .publicCatalog : .authenticated) { result in
            do {
                let page = try CloudPage.parse(result.get()); var seen = Set(games.map{$0.id}); let combined = games + page.games.filter{seen.insert($0.id).inserted}; progress(combined.count)
                if let next = page.next { self.page(vpc: vpc, cursor: next, visited: visited.union([cursor]), games: combined, publicCatalog: publicCatalog, progress: progress, done: done) }
                else if combined.isEmpty { done(.failure(CloudFailure(message: "NVIDIA returned an empty catalog."))) }
                else { done(.success(combined)) }
            } catch { done(.failure(error)) }
        }
    }
    func start(_ game: CloudTitle, variant: LaunchVariant, profile: StreamVideoProfile, done: @escaping (Result<CloudAllocation, Error>) -> Void) {
        guard let id = Int(variant.id), id > 0, game.variants.contains(variant) else {
            done(.failure(CloudFailure(message: "Invalid NVIDIA launch variant. Refresh the catalog and select the game again."))); return
        }
        let payload = CloudSessionWire.body(game, variant: variant, profile: profile, device: device)
        let sessionBase = selectedRegion?.base ?? base
        let regionName = regionLabel
        // A failed allocation is not retried automatically: NVIDIA may have created a session.
        call(URL(string: sessionBase + "/v2/session?keyboardLayout=en-US&languageCode=en-US")!, method: "POST", body: payload) { result in
            done(result.flatMap { json in Result {
                let allocation = try CloudAllocation.parse(json)
                self.sessionBases[allocation.id] = sessionBase
                return allocation
            } }.mapError { error in
                let status = (error as? CloudFailure)?.status
                return CloudFailure(message: "\(error.localizedDescription)\nApp ID: \(variant.id) • \(profile.width)x\(profile.height) @ \(profile.fps) FPS\nCatalog: \(self.catalogSource)\nServer location: \(regionName)", status: status)
            })
        }
    }
    func poll(_ id: String, done: @escaping (Result<CloudAllocation, Error>) -> Void) { call(URL(string: (sessionBases[id] ?? base) + "/v2/session/" + id)!) { done($0.flatMap { json in Result { try CloudAllocation.parse(json) } }) } }
    func stop(_ id: String, done: @escaping (Result<[String: Any], Error>) -> Void) { call(URL(string: (sessionBases[id] ?? base) + "/v2/session/" + id)!, method: "DELETE") { result in
        if case .success = result { self.sessionBases.removeValue(forKey: id) }; done(result)
    } }
}
