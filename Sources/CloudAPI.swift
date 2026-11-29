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
    var errorDescription: String? { message }
}
struct CloudPage {
    let games: [CloudTitle]; let next: String?
    static func parse(_ payload: [String: Any]) throws -> CloudPage {
        guard payload["errors"] == nil, let root = payload["data"] as? [String: Any], let apps = root["apps"] as? [String: Any], let items = apps["items"] as? [[String: Any]], let page = apps["pageInfo"] as? [String: Any], let more = page["hasNextPage"] as? Bool else { throw CloudFailure(message: "NVIDIA catalog query rejected or malformed.") }
        let games = items.compactMap { item -> CloudTitle? in
            guard let id = item["id"] as? String, let title = item["title"] as? String, !title.isEmpty else { return nil }
            let images = item["images"] as? [String: Any] ?? [:]
            let gfn = item["gfn"] as? [String: Any] ?? [:]
            let options = (item["variants"] as? [[String: Any]] ?? []).compactMap { variant -> LaunchVariant? in
                guard let id = variant["id"] as? String, let n = Int(id), n > 0 else { return nil }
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
        guard let request = json["requestStatus"] as? [String: Any], SessionConnectionPolicy.integer(request["statusCode"]) == 1, let session = json["session"] as? [String: Any], let id = session["sessionId"] as? String, !id.isEmpty, id.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_").contains($0) }), let status = SessionConnectionPolicy.integer(session["status"]) else { throw CloudFailure(message: "NVIDIA did not authorize the session. Check your account, membership or region.") }
        return CloudAllocation(id: id, status: status, data: session)
    }
}
final class CloudAPI {
    private let token: String
    private let http = URLSession(configuration: .ephemeral)
    private let client = UUID().uuidString
    private let device: String
    private let base = "https://prod.cloudmatchbeta.nvidiagrid.net"
    init(_ tokens: LegacyTokens, device: String) { token = tokens.idToken ?? tokens.accessToken; self.device = device }
    private func call(_ url: URL, method: String = "GET", body: [String: Any]? = nil, catalog: Bool = false, done: @escaping (Result<[String: Any], Error>) -> Void) {
        var req = URLRequest(url: url, timeoutInterval: 30); req.httpMethod = method
        let headers = ["Accept":"application/json", "Content-Type":"application/json", "Authorization":"GFNJWT \(token)", "nv-client-id": catalog ? "ec7e38d4-03af-4b58-b131-cfb0495903ab" : client, "nv-client-type":"NATIVE", "nv-client-version":"2.0.88.129", "nv-client-streamer":"WEBRTC", "nv-device-os":"IOS", "nv-device-type":"MOBILE", "nv-device-make":"APPLE", "x-device-id":device, "User-Agent":"OpenNOWLegacy/0.3 (iOS)" ]
        headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
        if let body = body { do { req.httpBody = try JSONSerialization.data(withJSONObject: body) } catch { done(.failure(error)); return } }
        http.dataTask(with: req) { data, response, error in
            let result = Result<[String: Any], Error> {
                if let error = error { throw error }; guard let response = response as? HTTPURLResponse else { throw CloudFailure(message: "No server response.") }
                guard (200...299).contains(response.statusCode) else { throw CloudFailure(message: "NVIDIA returned HTTP \(response.statusCode).") }
                if response.statusCode == 204 || method == "DELETE" { return [:] }
                guard let data = data, let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CloudFailure(message: "Malformed service response.") }; return json
            }; DispatchQueue.main.async { done(result) }
        }.resume()
    }
    func catalog(progress: @escaping (Int) -> Void, done: @escaping (Result<[CloudTitle], Error>) -> Void) {
        call(URL(string: base + "/v2/serverInfo")!, catalog: true) { result in
            do {
                let response = try result.get(); let vpc = (response["requestStatus"] as? [String: Any])?["serverId"] as? String ?? "GFN-PC"
                self.page(vpc: vpc, cursor: "", visited: [], games: [], progress: progress, done: done)
            } catch { done(.failure(error)) }
        }
    }
    private func page(vpc: String, cursor: String, visited: Set<String>, games: [CloudTitle], progress: @escaping (Int) -> Void, done: @escaping (Result<[CloudTitle], Error>) -> Void) {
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
        call(URL(string: "https://games.geforce.com/graphql")!, method: "POST", body: ["query":query, "variables":["vpcId":vpc,"cursor":cursor,"filters":[String:Any](),"sort":"itemMetadata.relevance:DESC,sortName:ASC"]], catalog: true) { result in
            do { let page = try CloudPage.parse(result.get()); var seen = Set(games.map{$0.id}); let combined = games + page.games.filter{seen.insert($0.id).inserted}; progress(combined.count)
                if let next = page.next { self.page(vpc: vpc, cursor: next, visited: visited.union([cursor]), games: combined, progress: progress, done: done) } else { done(.success(combined)) }
            } catch { done(.failure(error)) }
        }
    }
    func start(_ game: CloudTitle, variant: LaunchVariant, profile: StreamVideoProfile, done: @escaping (Result<CloudAllocation, Error>) -> Void) {
        // Do not fabricate age, entitlement, ownership or advertising completion.
        let meta = [["key":"SubSessionId","value":UUID().uuidString],["key":"wssignaling","value":"1"],["key":"GSStreamerType","value":"WebRTC"],["key":"preferredLauncher","value":variant.store],["key":"surroundAudioInfo","value":"2"]]
        let data: [String:Any] = ["appId":variant.id,"internalTitle":game.title,"availableSupportedControllers":[2],"networkTestSessionId":NSNull(),"parentSessionId":NSNull(),"clientIdentification":"GFN-PC","deviceHashId":device,"clientVersion":"30.0","sdkVersion":"1.0","streamerVersion":1,"clientPlatformName":"ios","clientRequestMonitorSettings":[["monitorId":0,"positionX":0,"positionY":0,"widthInPixels":profile.width,"heightInPixels":profile.height,"framesPerSecond":profile.fps,"sdrHdrMode":0,"displayData":NSNull(),"hdr10PlusGamingData":NSNull(),"dpi":100]],"useOps":true,"audioMode":2,"metaData":meta,"sdrHdrMode":0,"clientDisplayHdrCapabilities":NSNull(),"surroundAudioInfo":0,"remoteControllersBitmap":0,"clientTimezoneOffset":TimeZone.current.secondsFromGMT()*1000,"enhancedStreamMode":1,"appLaunchMode":2,"secureRTSPSupported":false,"partnerCustomData":"","enablePersistingInGameSettings":false,"requestedStreamingFeatures":["reflex":false,"bitDepth":0,"trueHdr":false,"enabledL4S":false,"supportedHidDevices":0,"profile":0,"fallbackToLogicalResolution":false,"chromaFormat":0,"prefilterMode":0,"prefilterSharpness":0,"prefilterNoiseReduction":0,"hudStreamingMode":0]]
        call(URL(string: base + "/v2/session?keyboardLayout=en-US&languageCode=en-US")!, method: "POST", body: ["sessionRequestData":data]) { done($0.flatMap { json in Result { try CloudAllocation.parse(json) } }) }
    }
    func poll(_ id: String, done: @escaping (Result<CloudAllocation, Error>) -> Void) { call(URL(string: base + "/v2/session/" + id)!) { done($0.flatMap { json in Result { try CloudAllocation.parse(json) } }) } }
    func stop(_ id: String, done: @escaping (Result<[String: Any], Error>) -> Void) { call(URL(string: base + "/v2/session/" + id)!, method: "DELETE", done: done) }
}
