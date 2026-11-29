import Foundation
let fixture = """
[{"id":"a","title":"Example Game","store":"Steam","status":"AVAILABLE","steamUrl":"https://store.steampowered.com/app/620/Example/"},{"id":7,"title":"Another Game","status":"AVAILABLE"},{"id":"gone","title":"Unavailable","status":"MAINTENANCE"},{"id":"a","title":"Example Game","store":"Steam","status":"AVAILABLE","steamUrl":"https://store.steampowered.com/app/620/Example/"}]
"""
let games = try CatalogParser.parse(Data(fixture.utf8))
precondition(games.count == 2)
precondition(games[0].id == "7")
precondition(games[1].id == "620" && games[1].matches("steam"))
precondition(games[1].artwork?.absoluteString.contains("/620/") == true)
do { _ = try CatalogParser.parse(Data("[]".utf8)); fatalError("empty catalog accepted") } catch CatalogError.empty {}
do { _ = try CatalogParser.parse(Data("{}".utf8)); fatalError("object accepted") } catch CatalogError.invalidResponse {}
precondition(StreamPreset.choices[0].fps == 30)
print("PASS: catalog filtering, deduplication, ordering, search, artwork, invalid data and preset checks")
let now = Date(timeIntervalSince1970: 1000)
let prompt = try DeviceAuthWire.prompt(["device_code":"private","user_code":"ABCD","verification_uri":"https://login.nvidia.com/device","interval":1,"expires_in":60], now: now)
precondition(prompt.code == "ABCD" && prompt.interval == 5 && prompt.expires.timeIntervalSince(now) == 60)
for invalid in ["http://login.nvidia.com/device", "https://nvidia.com.bad.example/device", "https://nvidia.com@bad.example/device"] {
    do { _ = try DeviceAuthWire.prompt(["device_code":"x", "user_code":"y", "verification_uri":invalid]); fatalError("Unsafe verification URL accepted") } catch LoginError.malformed {}
}
precondition(String(data: DeviceAuthWire.form(["a":"x+y & z"]), encoding: .utf8) == "a=x%2By%20%26%20z")
if case .pending = try DeviceAuthWire.poll(["error":"authorization_pending"], status: 400) {} else { fatalError("pending") }
if case .slowDown = try DeviceAuthWire.poll(["error":"slow_down"], status: 400) {} else { fatalError("slow down") }
if case .success(let token) = try DeviceAuthWire.poll(["access_token":"fixture", "expires_in":120], status: 200, now: now) { precondition(token.expiresAt.timeIntervalSince(now) == 120) } else { fatalError("token") }
do { _ = try DeviceAuthWire.poll(["error":"expired_token"], status: 400); fatalError("expired accepted") } catch LoginError.expired {}
do { _ = try DeviceAuthWire.poll(["error":"access_denied"], status: 400); fatalError("denied accepted") } catch LoginError.denied {}
do { _ = try DeviceAuthWire.poll([:], status: 200); fatalError("missing token accepted") } catch LoginError.malformed {}
print("PASS: OAuth form, verification URL restrictions, prompt expiry, pending, slow down, success, expired, denied and malformed responses")
let page = try CloudPage.parse(["data":["apps":["items":[["id":"catalog-id","title":"Test game","variants":[["id":"1234","appStore":"STEAM"],["id":"invalid"]],"images":["GAME_BOX_ART":"https://example.org/cover.png"]]],"pageInfo":["hasNextPage":true,"endCursor":"next"]]]])
precondition(page.games.count == 1 && page.games[0].variants == [LaunchVariant(id:"1234", store:"STEAM")] && page.next == "next")
let routeFixture: [String:Any] = ["sessionId":"session-1","status":2,"connectionInfo":[["usage":14,"resourcePath":"wss://example.org/nvst/"]]]
let a = try CloudAllocation.parse(["requestStatus":["statusCode":1],"session":routeFixture]); precondition(a.ready && a.route?.requiresNativeTransport == false)
var ads = routeFixture; ads["isAdsRequired"] = true
let adAllocation = try CloudAllocation.parse(["requestStatus":["statusCode":1],"session":ads]); precondition(!adAllocation.ready && adAllocation.adsRequired)
let url = SessionConnectionPolicy.signInURL(base:"wss://example.org/nvst/",peerName:"peer-test",sessionID:"session-1")!; precondition(url.path == "/nvst/sign_in")
let sdp = NativeStreamSDP.buildNvstSDP(offerSDP:"", localAnswerSDP:"", profile:StreamVideoProfile(StreamPreset.choices[0]), settings:AppSettings(), codec:.h264)
precondition(sdp.contains("a=video.clientViewportWd:640") && sdp.contains("a=vqos.bw.maximumBitrateKbps:3000"))
print("PASS: authenticated catalog parsing, launch variant IDs, session readiness, ad requirement, signaling URL and low-bitrate SDP")

// Exercise the actual HTTP request flow without NVIDIA credentials or network access.
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
let infoHeaders = CloudCatalogWire.headers(.serverInfo, token: "fixture", client: "client", device: "device")
let graphqlHeaders = CloudCatalogWire.headers(.authenticated, token: "fixture", client: "client", device: "device")
precondition(infoHeaders["nv-client-type"] == "BROWSER" && infoHeaders["nv-client-streamer"] == "WEBRTC")
precondition(graphqlHeaders["nv-client-streamer"] == "NVIDIA-CLASSIC" && graphqlHeaders["Origin"] == "https://play.geforcenow.com")
precondition(CloudCatalogWire.headers(.publicCatalog, token: "fixture", client: "client", device: "device")["Authorization"] == nil)
precondition(!CloudCatalogWire.canUsePublicCatalog(CloudFailure(message: "denied", status: 403)))
final class CatalogStub: URLProtocol {
    static var handler: ((URLRequest) -> (Int, [String:Any]))!
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (code, body) = Self.handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
func testCatalog(_ handler: @escaping (URLRequest) -> (Int, [String:Any]), check: (Result<[CloudTitle],Error>, String) -> Void) {
    CatalogStub.handler = handler
    let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [CatalogStub.self]
    let session = URLSession(configuration: configuration)
    let api = CloudAPI(LegacyTokens(accessToken:"access-fixture", idToken:"id-fixture", expiresAt:Date().addingTimeInterval(100)), device:"device", http:session)
    var output: Result<[CloudTitle],Error>?
    api.catalog(progress: {_ in}, done: {output = $0})
    let deadline = Date().addingTimeInterval(5)
    while output == nil && Date() < deadline { _ = RunLoop.current.run(mode:.default, before:Date().addingTimeInterval(0.02)) }
    guard let result = output else { fatalError("catalog callback timed out") }
    check(result, api.catalogSource); session.invalidateAndCancel()
}
let catalogFixture: [String:Any] = ["data":["apps":["items":[["id":"game","title":"Fixture Game","variants":[["id":1234,"appStore":"STEAM"]]]],"pageInfo":["hasNextPage":false]]]]
var calls = 0
testCatalog({ request in
    calls += 1
    if request.url!.path == "/v2/serverInfo" { precondition(request.value(forHTTPHeaderField:"nv-client-type") == "BROWSER"); return (400, [:]) }
    precondition(request.url!.host == "games.geforce.com" && request.value(forHTTPHeaderField:"Origin") == "https://play.geforcenow.com")
    return (200, catalogFixture)
}, check: { result, source in
    precondition((try! result.get()).first?.variants.first?.id == "1234" && source == "NVIDIA catalog" && calls == 2)
})
calls = 0
testCatalog({ request in
    calls += 1
    if request.url!.path == "/v2/serverInfo" { return (200,["requestStatus":["serverId":"fixture-vpc"]]) }
    if request.url!.host == "games.geforce.com" { return (400, [:]) }
    precondition(request.url!.host == "public.games.geforce.com" && request.value(forHTTPHeaderField:"Authorization") == nil)
    return (200,catalogFixture)
}, check: { result, source in
    precondition((try! result.get()).count == 1 && source.contains("public") && calls == 4)
})
calls = 0
testCatalog({ _ in calls += 1; return (403, [:]) }, check: { result, _ in
    if case .failure(let error) = result { precondition(error.localizedDescription.contains("serverInfo: HTTP 403")) } else { fatalError("403 accepted") }
    precondition(calls == 1)
})
print("PASS: upstream headers, server-info HTTP 400 recovery, public catalog fallback without credentials, numeric IDs and 403 handling")

let sessionGame = try CloudPage.parse(catalogFixture).games[0]
let sessionVariant = sessionGame.variants[0]
let profile = StreamVideoProfile(StreamPreset.choices[1])
let sessionBody = try CloudSessionWire.body(sessionGame, variant: sessionVariant, profile: profile, device:"device")["sessionRequestData"] as! [String:Any]
precondition(sessionBody["appId"] as? Int64 == 1234 && !(sessionBody["appId"] is String))
precondition(sessionBody["preferredController"] as? Int == 2 && sessionBody["partnerCustomData"] is NSNull)
let features = sessionBody["requestedStreamingFeatures"] as! [String:Any]
precondition(features["cloudGsync"] as? Bool == false && features["mouseMovementFlags"] as? Int == 0 && features["hidDevices"] is NSNull)
precondition((features["dlssOverrides"] as? [String:Int]) == ["srMode":0,"srModel":0,"srScale":100,"rrModel":0,"fgMode":0,"fgModel":0])
precondition(sessionBody["transport"] == nil && sessionBody["requestedAudioFormat"] == nil)
precondition((try? CloudSessionWire.body(sessionGame, variant:LaunchVariant(id:"not-a-number",store:"STEAM"),profile:profile,device:"device")) == nil)
precondition(sessionBody["clientPlatformName"] as? String == "iOS" && sessionBody["appLaunchMode"] as? Int == 1)
precondition(sessionBody["userAge"] == nil && sessionBody["accountLinked"] == nil)
precondition(sessionBody["remoteControllersBitmap"] as? Int == 1 && sessionBody["availableSupportedControllers"] as? [Int] == [2])
precondition(sessionBody["enablePersistingInGameSettings"] as? Bool == false)
precondition(sessionBody["secureRTSPSupported"] as? Bool == false)
let metadata = Dictionary(uniqueKeysWithValues: (sessionBody["metaData"] as! [[String:String]]).map { ($0["key"]!, $0["value"]!) })
precondition(Set(metadata.keys) == Set(["wssignaling","SubSessionId","surroundAudioInfo","GSStreamerType"]))
precondition(metadata["GSStreamerType"] == "WebRTC" && metadata["wssignaling"] == "1" && UUID(uuidString:metadata["SubSessionId"] ?? "") != nil)
func testStart(_ variant: LaunchVariant, inspect: ((URLRequest) -> Void)? = nil, handler: @escaping (URLRequest) -> (Int, [String:Any]), check: (Result<CloudAllocation,Error>) -> Void) {
    CatalogStub.handler = { request in
        if request.url!.path == "/userinfo" {
            precondition(request.value(forHTTPHeaderField:"Authorization") == "Bearer access-fixture")
            return (200,["age":17])
        }
        if request.url!.path == "/graphql" { return (200,["data":["userAccount":["storesData":[["store":"STEAM","accountLinkingData":NSNull()]]]]]) }
        return handler(request)
    }
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [CatalogStub.self]
    let session = URLSession(configuration: config)
    let api = CloudAPI(LegacyTokens(accessToken:"access-fixture", idToken:"id-fixture", expiresAt:Date().addingTimeInterval(100)), device:"device", http:session)
    api.inspectRequestForTests = inspect
    var output: Result<CloudAllocation,Error>?
    api.start(sessionGame, variant: variant, profile: profile) { output = $0 }
    let deadline = Date().addingTimeInterval(5)
    while output == nil && Date() < deadline { _ = RunLoop.current.run(mode:.default, before:Date().addingTimeInterval(0.02)) }
    guard let result = output else { fatalError("start callback timed out") }
    check(result); session.invalidateAndCancel()
}
calls = 0
var inspectedSessionBodies = 0
testStart(sessionVariant, inspect: { request in
    guard request.httpMethod == "POST", request.url?.path == "/v2/session" else { return }
    inspectedSessionBodies += 1
    guard let bytes = request.httpBody,
          let body = (try? JSONSerialization.jsonObject(with: bytes)) as? [String:Any],
          let allocation = body["sessionRequestData"] as? [String:Any] else {
        fatalError("Missing or invalid serialized sessionRequestData before URLSession dispatch")
    }
    precondition(allocation["userAge"] as? Int == 17 && allocation["accountLinked"] == nil)
    precondition(allocation["remoteControllersBitmap"] as? Int == 1)
    precondition(allocation["appId"] as? Int == 1234 && !(allocation["appId"] is String))
    precondition(allocation["partnerCustomData"] is NSNull && allocation["preferredController"] as? Int == 2)
    precondition((allocation["requestedStreamingFeatures"] as? [String:Any])?["hidDevices"] is NSNull)
}, handler: { request in
    calls += 1
    precondition(request.httpMethod == "POST" && request.url!.path == "/v2/session")
    precondition(request.value(forHTTPHeaderField:"nv-client-streamer") == "NVIDIA-CLASSIC")
    precondition(request.value(forHTTPHeaderField:"nv-client-type") == "NATIVE")
    precondition(request.value(forHTTPHeaderField:"nv-device-os") == "IOS")
    precondition(request.value(forHTTPHeaderField:"nv-device-type") == "MOBILE")
    precondition(request.value(forHTTPHeaderField:"nv-client-id") == CloudCatalogWire.catalogClientID)
    precondition(request.value(forHTTPHeaderField:"Content-Type") == "text/plain")
    precondition(request.value(forHTTPHeaderField:"Origin") == nil && request.value(forHTTPHeaderField:"Referer") == nil)
    precondition(request.value(forHTTPHeaderField:"nv-browser-type") == nil)
    precondition(request.value(forHTTPHeaderField:"x-nv-client-identity") == CloudCatalogWire.legacyAgent)
    return (500,["requestStatus":["statusCode":42,"statusDescription":"Invalid resolution private-token"],"secret":"not for logs"])
}, check: { result in
    guard case .failure(let error) = result else { fatalError("500 accepted") }
    let message = error.localizedDescription
    precondition(message.contains("HTTP 500") && message.contains("Provider status: 42") && message.contains("App ID: 1234") && message.contains("1280x720"))
    precondition(message.contains("native iOS / WebRTC (0.6.2)") && message.contains("age provider supplied") && !message.contains("17") && message.contains("store link unknown"))
    precondition(!message.contains("private-token") && !message.contains("not for logs") && calls == 1 && inspectedSessionBodies == 1)
})
testStart(sessionVariant, handler: { _ in (200,["requestStatus":["statusCode":1],"session":routeFixture]) }, check: { result in precondition((try! result.get()).ready) })
testStart(LaunchVariant(id:"9999",store:"STEAM"), handler: { _ in fatalError("unknown launch variant sent") }, check: { result in
    guard case .failure(let error) = result else { fatalError("unknown variant accepted") }
    precondition(error.localizedDescription.contains("Invalid NVIDIA launch variant"))
})
print("PASS: session body, headers, launch variant validation, HTTP 500 diagnostics, no automatic POST retry, successful allocation fixture")

// Reference wire fixtures: slot zero, both presence bits, mixed-endian envelope.
let padEncoder = LegacyPadEncoder()
var padFixture = LegacyPadState(); padFixture.buttons=0x1100; padFixture.lt=255; padFixture.rt=1; padFixture.lx = -32768; padFixture.ry=32767
let padTime: UInt64 = 0x0102030405060708
let wire = Array(padEncoder.packet(padFixture, partial:false,time:padTime))
precondition(wire.count == 50 && Array(wire.prefix(12)) == [0x23,1,2,3,4,5,6,7,8,0x21,0,38])
precondition(Array(wire[12..<28]) == [12,0,0,0,26,0,0,0,1,1,20,0,0,17,255,1])
precondition(Array(wire[28..<36]) == [0,128,0,0,0,0,255,127])
precondition(Array(wire.suffix(8)) == [8,7,6,5,4,3,2,1])
let partialWire=Array(padEncoder.packet(padFixture,partial:true,time:padTime))
precondition(partialWire.count == 54 && Array(partialWire[9..<16]) == [0x26,0,0,1,0x21,0,38])
precondition(Array(padEncoder.packet(padFixture,partial:true,time:padTime))[12] == 2)
precondition(padEncoder.handshake(Data([14,2,2,0])) && padEncoder.version == 2)
precondition(padEncoder.packet(padFixture,partial:false,time:padTime).count == 38)
precondition(padEncoder.handshake(Data([14,2,3,0])) && padEncoder.version == 3)
precondition(Array(padEncoder.packet(LegacyPadState(),connected:false,partial:true,time:padTime))[12] == 1)
precondition(Array(padEncoder.packet(LegacyPadState(),connected:false,partial:false,time:padTime))[20...21].allSatisfy{$0==0})
precondition(!padEncoder.handshake(Data([1,2,3])) && LegacyPadState.axis(-2) == -32768 && LegacyPadState.axis(2) == 32767 && LegacyPadState.axis(.nan) == 0)
print("PASS: gamepad wire framing, handshake, sequence, disconnect, axis saturation")

let status4 = CloudSessionDiagnostics.details(["requestStatus":["statusCode":4,"statusDescription":"INTERNAL_ERROR_STATUS","unifiedErrorCode":3237290244],"session":["errorCode":"4AF1201E"],"token":"secret"])
precondition(status4.contains("Provider status: 4") && status4.contains("INTERNAL_ERROR_STATUS"))
precondition(status4.contains("Unified error: 0xC0F52104") && status4.contains("Session error: 0x4AF1201E") && !status4.contains("secret"))
precondition(CloudSessionDiagnostics.vendorCode("0xFFFFFFFF") == UInt32.max)
precondition(CloudSessionDiagnostics.vendorCode(-1) == UInt32.max)
precondition(CloudSessionDiagnostics.vendorCode("0") == nil && CloudSessionDiagnostics.vendorCode(true) == nil)
precondition(CloudSessionDiagnostics.machineLabel("INTERNAL_ERROR_STATUS 4AF1201E") != nil)
precondition(CloudSessionDiagnostics.machineLabel("TOKEN private text") == nil)
print("PASS: status 4 diagnostics, full-width unified/session error codes and safe status labels")

let regionFixture: [String:Any] = ["metaData":[["key":"Example region","value":"https://fixture.cloudmatchbeta.nvidiagrid.net/"],["key":"gfn-regions","value":"https://other.cloudmatchbeta.nvidiagrid.net/"],["key":"unsafe","value":"https://cloudmatchbeta.nvidiagrid.net.example.org/"],["key":"unsafe-user","value":"https://user@fixture.cloudmatchbeta.nvidiagrid.net/"],["key":"unsafe-path","value":"https://fixture.cloudmatchbeta.nvidiagrid.net/other"]]]
let region = CloudRegion(name:"Example region",base:"https://fixture.cloudmatchbeta.nvidiagrid.net")
precondition(CloudRegion.parse(regionFixture) == [region])
let regionalConfig = URLSessionConfiguration.ephemeral; regionalConfig.protocolClasses = [CatalogStub.self]
let regionalHTTP = URLSession(configuration: regionalConfig)
let regionalAPI = CloudAPI(LegacyTokens(accessToken:"access-fixture",idToken:"id-fixture",expiresAt:Date().addingTimeInterval(100)),device:"device",http:regionalHTTP)
var regionCalls = [String](), finished = false
CatalogStub.handler = { request in
    if request.url!.path == "/userinfo" || request.url!.path == "/graphql" { return (200,[:]) }
    regionCalls.append(request.httpMethod! + " " + request.url!.host! + request.url!.path)
    if request.url!.path == "/v2/serverInfo" { return (200,regionFixture) }
    precondition(request.url!.host == "fixture.cloudmatchbeta.nvidiagrid.net")
    if request.httpMethod == "DELETE" { return (200,[:]) }
    return (200,["requestStatus":["statusCode":1],"session":routeFixture])
}
regionalAPI.discoverRegions { result in
    precondition((try! result.get()) == [region]); regionalAPI.selectRegion(region)
    regionalAPI.start(sessionGame,variant:sessionVariant,profile:profile) { result in
        let allocation = try! result.get()
        regionalAPI.selectRegion(nil)
        regionalAPI.poll(allocation.id) { result in
            precondition((try! result.get()).id == allocation.id)
            regionalAPI.stop(allocation.id) { result in _ = try! result.get(); finished = true }
        }
    }
}
let regionDeadline = Date().addingTimeInterval(5)
while !finished && Date() < regionDeadline { _ = RunLoop.current.run(mode:.default,before:Date().addingTimeInterval(0.02)) }
precondition(finished && regionCalls.count == 4)
regionalHTTP.invalidateAndCancel()
print("PASS: authenticated region discovery, safe host validation and session endpoint pinning")

precondition(CloudLaunchFacts.providerAge(["age":16]) == 16 && CloudLaunchFacts.providerAge(["age":true]) == nil && CloudLaunchFacts.providerAge([:]) == nil)
let linkedFixture: [String:Any] = ["data":["userAccount":["storesData":[["store":"EPIC_GAMES_STORE","accountLinkingData":["userIdentifier":"private-fixture","expiresIn":100]]]]]]
precondition(CloudLaunchFacts.providerLink(linkedFixture,store:"EPIC") == true && CloudLaunchFacts.providerLink(linkedFixture,store:"STEAM") == nil)
precondition(CloudLaunchFacts.providerLink(["errors":[[:]]],store:"EPIC") == nil)
print("PASS: explicit provider age/link metadata, unknown omitted, virtual gamepad allocation, no private fields in diagnostics")

func testPreflight(_ responseCode: Int, cancelled: Bool) {
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [CatalogStub.self]
    let http = URLSession(configuration: config)
    let api = CloudAPI(LegacyTokens(accessToken:"access-fixture",idToken:"id-fixture",expiresAt:Date().addingTimeInterval(100)),device:"device",http:http)
    var seen = [String](), output: Result<CloudAllocation,Error>?
    CatalogStub.handler = { request in
        seen.append(request.url!.path)
        if request.url!.path == "/userinfo" { return (responseCode,[:]) }
        if request.url!.path == "/graphql" { return (200,[:]) }
        fatalError("Allocation after cancellation or denied authorization")
    }
    api.start(sessionGame,variant:sessionVariant,profile:profile,isCancelled:{cancelled}) { output = $0 }
    let end = Date().addingTimeInterval(5)
    while output == nil && Date() < end { _ = RunLoop.current.run(mode:.default,before:Date().addingTimeInterval(0.02)) }
    guard case .failure(let error)? = output else { fatalError("Expected failure") }
    if cancelled { precondition(error.localizedDescription.contains("cancelled") && seen == ["/userinfo","/graphql"]) }
    else { precondition(error.localizedDescription.contains("HTTP 403") && seen == ["/userinfo"]) }
    http.invalidateAndCancel()
}
testPreflight(403,cancelled:false)
testPreflight(200,cancelled:true)
print("PASS: authorization failure and cancelled preflight do not create sessions")

let richFixture: [String:Any] = ["data":["apps":["items":[["id":"game","title":"Fixture Game","gfn":["playabilityState":"PLAYABLE","minimumMembershipTierLabel":"Free"],"variants":[["id":1234,"appStore":"STEAM","gfn":["status":"AVAILABLE","library":["status":"PLATFORM_SYNC"]]]]]],"pageInfo":["hasNextPage":false]]]]
let richGame = try CloudPage.parse(richFixture).games[0]
let richVariant = richGame.variants[0]
precondition(richVariant.inLibrary == true && richGame.minimumTier == "Free")
let richBody = try CloudSessionWire.body(richGame, variant: richVariant, profile: profile, device: "device", facts: CloudLaunchFacts(age:nil,linked:false))["sessionRequestData"] as! [String:Any]
precondition(richBody["accountLinked"] as? Bool == true)
precondition(LaunchVariant(id:"1234",store:"STEAM",libraryStatus:"NOT_OWNED").inLibrary == false)
precondition(LaunchVariant(id:"1234",store:"STEAM",libraryStatus:"UNKNOWN").inLibrary == nil)
precondition(CloudLaunchFacts.providerLink(["data":["userAccount":["storesData":[["store":"STEAM","accountLinkingData":NSNull()]]]]],store:"STEAM") == nil)
precondition(AccountDiagnosticsWire.scopeSummary(nil).contains("not reported"))
precondition(!AccountDiagnosticsWire.scopeSummary("openid secret-scope").contains("secret-scope"))
let oldTokens = LegacyTokens(accessToken:"fixture",idToken:nil,expiresAt:Date())
let decodedOld = try JSONDecoder().decode(LegacyTokens.self,from:JSONEncoder().encode(oldTokens)); precondition(decodedOld.grantedScope == nil)
let membershipFixture: [String:Any] = ["membershipTier":"FREE","currentSubscriptionState":["state":"OK","isGamePlayAllowed":false],"remainingTimeInMinutes":45,"features":["resolutions":[["widthInPixels":1280,"heightInPixels":720,"framesPerSecond":60,"isEntitled":true],["widthInPixels":3840,"heightInPixels":2160,"framesPerSecond":120,"isEntitled":false]]]]
let membershipText = AccountDiagnosticsWire.membershipSummary(membershipFixture)
precondition(membershipText.contains("Gameplay allowed: No") && membershipText.contains("1280×720 @ 60 FPS") && !membershipText.contains("3840"))
precondition(AccountDiagnosticsWire.membershipSummary([:]).contains("Gameplay allowed: Unknown"))
let config47 = URLSessionConfiguration.ephemeral; config47.protocolClasses = [CatalogStub.self]
let http47 = URLSession(configuration:config47)
let api47 = CloudAPI(LegacyTokens(accessToken:"access-fixture",idToken:"id-fixture",expiresAt:Date().addingTimeInterval(100)),device:"device",http:http47)
var report47: String?; var calls47 = [String]()
CatalogStub.handler = { request in
    calls47.append(request.url!.path)
    switch request.url!.path {
    case "/userinfo": return (200,["sub":"PRIVATE-SUBJECT","age":17])
    case "/graphql":
        precondition(request.value(forHTTPHeaderField:"Origin") == "https://play.geforcenow.com")
        precondition(request.value(forHTTPHeaderField:"nv-device-os") == "IOS")
        if calls47.filter({$0 == "/graphql"}).count == 1 { return (400,[:]) }
        return (200,["data":["userAccount":["storesData":[["store":"STEAM"]]]]])
    case "/v2/serverInfo": return (200,["requestStatus":["serverId":"fixture-vpc"]])
    case "/v4/subscriptions":
        precondition(request.httpMethod == "GET" && request.url!.host == "mes.geforcenow.com")
        precondition(request.value(forHTTPHeaderField:"Authorization") == "GFNJWT id-fixture")
        precondition(request.value(forHTTPHeaderField:"nv-device-os") == "IOS")
        precondition(URLComponents(url:request.url!,resolvingAgainstBaseURL:false)?.queryItems?.contains(URLQueryItem(name:"userId",value:"PRIVATE-SUBJECT")) == true)
        return (200,membershipFixture)
    default: fatalError("Unexpected write or request")
    }
}
api47.accountDiagnostics { report47 = $0 }
let deadline47 = Date().addingTimeInterval(5)
while report47 == nil && Date() < deadline47 { _ = RunLoop.current.run(mode:.default,before:Date().addingTimeInterval(0.02)) }
precondition(calls47 == ["/userinfo","/graphql","/graphql","/v2/serverInfo","/v4/subscriptions"])
precondition(report47?.contains("Gameplay allowed: No") == true && report47?.contains("STEAM: reported") == true && report47?.contains("PRIVATE-") == false)
http47.invalidateAndCancel()
print("PASS: separate library and store connection, scope reporting, membership read-only requests and redacted diagnostic report")

let readinessVariant = LaunchVariant(id:"1234",store:"STEAM",libraryStatus:"MANUAL",availability:"AVAILABLE",librarySelected:true)
precondition(LaunchReadiness.restriction(readinessVariant) == nil)
precondition(LaunchReadiness.restriction(LaunchVariant(id:"1234",store:"STEAM",libraryStatus:"NOT_OWNED")) != nil)
precondition(LaunchReadiness.restriction(LaunchVariant(id:"1234",store:"STEAM",librarySelected:false)) != nil)
precondition(LaunchReadiness.restriction(LaunchVariant(id:"1234",store:"STEAM",availability:"PATCHING")) != nil)
precondition(LaunchReadiness.restriction(LaunchVariant(id:"1234",store:"STEAM",availability:"SERVER_MAINTENANCE")) != nil)
precondition(LaunchReadiness.restriction(LaunchVariant(id:"1234",store:"STEAM",playStatus:"NOT_PLAYABLE")) != nil)
precondition(LaunchReadiness.summary(readinessVariant).contains("Selected in library: yes"))
precondition(LaunchReadiness.summary(LaunchVariant(id:"1234",store:"STEAM")).contains("Selected in library: unknown"))
precondition(AccountDiagnosticsWire.membershipSummary([:]).contains("state absent"))
print("PASS: provider variant readiness and selection diagnostics")

let expiring = LegacyTokens(accessToken:"old-access",idToken:"old-id",expiresAt:now.addingTimeInterval(30),grantedScope:"openid",refreshToken:"old-refresh")
precondition(AuthLifecycle.needsRefresh(expiring,now:now))
let renewed = try AuthLifecycle.merge(["access_token":"new-access","expires_in":3600,"refresh_token":"new-refresh"],previous:expiring,now:now)
precondition(renewed.refreshToken == "new-refresh" && renewed.idToken == "old-id" && renewed.expiresAt.timeIntervalSince(now) == 3600)
let retained = try AuthLifecycle.merge(["access_token":"new-access","expires_in":3600],previous:expiring,now:now)
precondition(retained.refreshToken == "old-refresh" && retained.grantedScope == "openid")
let refreshRequest = try AuthLifecycle.request(expiring)
precondition(refreshRequest.url?.absoluteString == "https://login.nvidia.com/token" && refreshRequest.httpMethod == "POST")
precondition(String(data:refreshRequest.httpBody ?? Data(),encoding:.utf8)?.contains("grant_type=refresh_token") == true)
do { _ = try AuthLifecycle.request(oldTokens); fatalError("missing refresh token accepted") } catch LoginError.expired {}
do { _ = try AuthLifecycle.merge(["expires_in":3600],previous:expiring); fatalError("missing access token accepted") } catch LoginError.malformed {}
let oldJSON = Data("{\"accessToken\":\"fixture\",\"expiresAt\":0}".utf8)
precondition((try! JSONDecoder().decode(LegacyTokens.self,from:oldJSON)).refreshToken == nil)
let config50 = URLSessionConfiguration.ephemeral; config50.protocolClasses = [CatalogStub.self]
let http50 = URLSession(configuration:config50)
var saved50 = LegacyTokens(accessToken:"old",idToken:nil,expiresAt:Date().addingTimeInterval(-10),refreshToken:"refresh-fixture")
var results50 = [LegacyTokens](), calls50 = 0
let coordinator50 = AuthCoordinator(load:{saved50},save:{saved50=$0},http:http50)
CatalogStub.handler = { request in
    precondition(request.url?.host == "login.nvidia.com"); calls50 += 1
    return (200,["access_token":"new", "expires_in":3600])
}
coordinator50.fresh { if case .success(let tokens)=$0 { results50.append(tokens) } }
coordinator50.fresh { if case .success(let tokens)=$0 { results50.append(tokens) } }
let until50 = Date().addingTimeInterval(5)
while results50.count < 2 && Date() < until50 { _ = RunLoop.current.run(mode:.default,before:Date().addingTimeInterval(0.02)) }
precondition(results50.count == 2 && calls50 == 1 && saved50.accessToken == "new")
http50.invalidateAndCancel()
print("PASS: OAuth refresh request, rotation, saved-token migration and shared refresh coordinator")
let queue50 = CloudAllocation(id:"test",status:1,data:["seatSetupInfo":["queuePosition":50]])
precondition(queue50.queuePosition == 50 && !queue50.ready)
precondition(CloudAllocation(id:"test",status:1,data:["queuePosition":-1]).queuePosition == nil)
let trace50 = ProtocolTrace(); for _ in 0..<32 { trace50.record(endpoint:.session,method:"POST",status:403,elapsed:0.123) }
precondition(trace50.report().split(separator:"\n").count == 30 && trace50.report().contains("POST Session: HTTP 403")); trace50.clear(); precondition(trace50.report() == "No requests recorded.")
print("PASS: queue position and bounded redacted protocol activity")

let privateGraph: [String:Any] = ["errors":[["message":"private-message", "extensions":["code":"GRAPHQL_VALIDATION_FAILED"]],["message":"private-token","extensions":["code":"PRIVATE_CODE"]]]]
precondition(AccountDiagnosticsWire.graphQLErrorSummary(privateGraph)?.contains("GRAPHQL_VALIDATION_FAILED") == true)
precondition(AccountDiagnosticsWire.graphQLErrorSummary(privateGraph)?.contains("private") == false)
precondition(AccountDiagnosticsWire.graphQLErrorSummary(privateGraph)?.contains("PRIVATE_CODE") == false)
precondition(!AccountDiagnosticsWire.canRetryRead(privateGraph))
precondition(AccountDiagnosticsWire.canRetryRead(["errors":[["extensions":["code":"GRAPHQL_VALIDATION_FAILED"]]]]))
precondition(!AccountDiagnosticsWire.canRetryRead(["errors":[["extensions":["code":"FORBIDDEN"]]]]))
precondition(AccountDiagnosticsWire.accountBody().count == 1 && AccountDiagnosticsWire.accountBody()["query"] as? String == AccountDiagnosticsWire.accountQuery)
precondition(AccountDiagnosticsWire.authorizationRejected(["errors":[["extensions":["code":"FORBIDDEN"]]]]))
precondition(!AccountDiagnosticsWire.authorizationRejected(["errors":[["extensions":["code":"GRAPHQL_VALIDATION_FAILED"]]]]))
precondition(AccountDiagnosticsWire.gameplayAllowed(["isGamePlayAllowed":false]) == false)
precondition(AccountDiagnosticsWire.gameplayAllowed(["isGamePlayAllowed":true,"currentSubscriptionState":["isGamePlayAllowed":false]]) == false)
precondition(AccountDiagnosticsWire.membershipSummary(["remainingTimeInMinutes":12.5]).contains("12.5 min"))
print("PASS: GraphQL privacy, query envelopes, denial handling and fractional membership minutes")

precondition(AccountDiagnosticsWire.membershipSummary(["remainingTimeInMinutes":true]).contains("Remaining playtime: Unknown"))
var deniedCalls51 = 0
testStart(sessionVariant,handler:{ _ in
    deniedCalls51 += 1
    return (403,["requestStatus":["statusCode":18,"statusDescription":"ENTITLEMENT_FAILURE_STATUS 8A91000C"]])
},check:{ result in
    guard case .failure(let error) = result else { fatalError("Denied session accepted") }
    precondition(deniedCalls51 == 1 && error.localizedDescription.contains("8A91000C") && error.localizedDescription.contains("no automatic retry"))
})
print("PASS: exact entitlement rejection retained and no automatic session retry")

// LAN laboratory only accepts private numeric hosts and a one-time pairing code.
let labCode = "0123456789abcdef"
for invalid in ["8.8.8.8", "172.32.0.1", "127.0.0.1", "192.168.0.1:0", "192.168.0.1:65536", "192.168.0.1/path", "192.168.00.1", "https://192.168.1.1", "169.254.1.1"] {
    precondition(RTCLabEndpoint(address: invalid, code: labCode) == nil)
}
let lab = RTCLabEndpoint(address: "192.168.1.10:8765", code: labCode)!
precondition(lab.base.absoluteString == "http://192.168.1.10:8765")
precondition(lab.request()?.value(forHTTPHeaderField: "X-Lab-Code") == labCode)
precondition(lab.request(answer: "v=0\r\n")?.httpMethod == "POST")
precondition(lab.request(answer: "invalid") == nil)
precondition(RTCLabEndpoint(address: "10.0.0.2", code: "short") == nil)
let sampleOffer = try! JSONSerialization.data(withJSONObject: ["type":"offer", "sdp":"v=0\r\n"])
precondition(RTCLabEndpoint.offer(sampleOffer) == "v=0\r\n")
precondition(RTCLabEndpoint.offer(Data()) == nil)
print("LAN RTC endpoint tests passed")

// Kasumi/Vita-inspired session lifecycle regression cases.
precondition(SessionPollingPolicy.waiting(0) && SessionPollingPolicy.waiting(1) && !SessionPollingPolicy.waiting(4))
var queued60 = routeFixture; queued60["status"] = 0; queued60["queuePosition"] = 50; queued60["seatSetupInfo"] = ["queuePosition":45]
let parsed60 = try CloudAllocation.parse(["requestStatus":["statusCode":1], "session":queued60, "queuePosition":42])
precondition(parsed60.status == 0 && !parsed60.ready && parsed60.queuePosition == 42)
precondition(CloudAllocation(id:"t",status:0,data:queued60).queuePosition == 45)
var recovery60 = SessionPollingPolicy()
let busy60 = CloudFailure(message:"busy",status:503)
for expected in [2,4,8,15,15,15,15,15,15,15,15,15] { precondition(recovery60.retryDelay(for:busy60) == Double(expected)) }
precondition(recovery60.retryDelay(for:busy60) == nil)
recovery60.reset()
precondition(recovery60.retryDelay(for:URLError(.networkConnectionLost)) == 2)
precondition(recovery60.retryDelay(for:CloudFailure(message:"denied",status:403,providerStatus:18)) == nil)
precondition(recovery60.retryDelay(for:CloudFailure(message:"denied",status:503,providerStatus:18,providerLabel:"ENTITLEMENT_FAILURE_STATUS 8A91000C")) == nil)
precondition(recovery60.retryDelay(for:URLError(.serverCertificateUntrusted)) == nil)
precondition(SessionPollingPolicy.controlBase(["sessionControlInfo":["ip":["rig.cloudmatchbeta.nvidiagrid.net"]]]) == "https://rig.cloudmatchbeta.nvidiagrid.net")
for invalid in ["1.2.3.4","cloudmatchbeta.nvidiagrid.net.example.org","evil@example.org","https://rig.cloudmatchbeta.nvidiagrid.net","a..cloudmatchbeta.nvidiagrid.net"] {
    precondition(SessionPollingPolicy.controlBase(["sessionControlInfo":["ip":invalid]]) == nil)
}
print("PASS: queue status zero, queue position priority, bounded read recovery, permanent denial and safe control hostname")

// Verify that session routing changes only when a successful response identifies
// the same session and a valid NVIDIA control hostname.
let migrationConfig = URLSessionConfiguration.ephemeral
migrationConfig.protocolClasses = [CatalogStub.self]
let migrationHTTP = URLSession(configuration:migrationConfig)
let migrationAPI = CloudAPI(LegacyTokens(accessToken:"fixture",idToken:"fixture",expiresAt:Date().addingTimeInterval(100)),device:"fixture",http:migrationHTTP)
var migrationCalls = [String](), migrationDone = false
CatalogStub.handler = { request in
    let path = request.url!.path, host = request.url!.host!, method = request.httpMethod!
    if path == "/userinfo" || path == "/graphql" { return (200,[:]) }
    migrationCalls.append(method + " " + host)
    if method == "DELETE" { return (204,[:]) }
    var session = routeFixture
    session["status"] = 0
    session["sessionControlInfo"] = ["ip":method == "POST" ? "first.cloudmatchbeta.nvidiagrid.net" : "second.cloudmatchbeta.nvidiagrid.net"]
    return (200,["requestStatus":["statusCode":1],"session":session])
}
migrationAPI.start(sessionGame,variant:sessionVariant,profile:profile) { result in
    let initial = try! result.get()
    migrationAPI.poll(initial.id) { result in
        precondition((try! result.get()).id == initial.id)
        migrationAPI.stop(initial.id) { result in _ = try! result.get(); migrationDone = true }
    }
}
let migrationDeadline = Date().addingTimeInterval(5)
while !migrationDone && Date() < migrationDeadline { _ = RunLoop.current.run(mode:.default,before:Date().addingTimeInterval(0.02)) }
precondition(migrationDone && migrationCalls == ["POST prod.cloudmatchbeta.nvidiagrid.net","GET first.cloudmatchbeta.nvidiagrid.net","DELETE second.cloudmatchbeta.nvidiagrid.net"])
migrationHTTP.invalidateAndCancel()
print("PASS: mocked allocation, control migration, queue poll and cleanup")

// A GraphQL denial may arrive in an HTTP 200 response; never proceed to allocation.
do {
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [CatalogStub.self]
    let http = URLSession(configuration: config)
    let api = CloudAPI(LegacyTokens(accessToken:"access-fixture",idToken:"id-fixture",expiresAt:Date().addingTimeInterval(100)),device:"device",http:http)
    var seen = [String](), output: Result<CloudAllocation,Error>?
    CatalogStub.handler = { request in
        seen.append(request.url!.path)
        if request.url!.path == "/userinfo" { return (200,["age":17]) }
        if request.url!.path == "/graphql" { return (200,["errors":[["extensions":["code":"FORBIDDEN"]]]]) }
        fatalError("Allocation after explicit storefront denial")
    }
    api.start(sessionGame,variant:sessionVariant,profile:profile) { output = $0 }
    let end = Date().addingTimeInterval(5)
    while output == nil && Date() < end { _ = RunLoop.current.run(mode:.default,before:Date().addingTimeInterval(0.02)) }
    guard case .failure(let error)? = output else { fatalError("Expected denial") }
    precondition((error as? CloudFailure)?.status == 403 && seen == ["/userinfo","/graphql"])
    http.invalidateAndCancel()
}
print("PASS: GraphQL HTTP 200 authorization refusal stops launch")

// Local fixtures only: no provider requests, no credentials from real accounts.
func expiryFixture(_ epoch: Int) -> String {
    let data = Data("{\"exp\":\(epoch)}".utf8).base64EncodedString().replacingOccurrences(of:"=",with:"").replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_")
    return "fixture.\(data).fixture"
}
let earlyID = LegacyTokens(accessToken:"opaque",idToken:expiryFixture(1200),expiresAt:now.addingTimeInterval(3600),refreshToken:"fixture-refresh")
precondition(AuthLifecycle.effectiveExpiry(earlyID) == Date(timeIntervalSince1970:1200))
precondition(AuthLifecycle.needsRefresh(earlyID,now:now))
precondition(!AuthLifecycle.needsRefresh(LegacyTokens(accessToken:"opaque",idToken:nil,expiresAt:now.addingTimeInterval(601)),now:now))
precondition(AuthLifecycle.needsRefresh(LegacyTokens(accessToken:"opaque",idToken:nil,expiresAt:now.addingTimeInterval(600)),now:now))
do { _ = try AuthLifecycle.merge(["access_token":"new", "expires_in":3600],previous:earlyID,now:Date(timeIntervalSince1970:1201)); fatalError("expired ID reused") } catch LoginError.expired {}
let clientFixture = try AuthLifecycle.merge(["access_token":"new", "expires_in":3600,"client_token":expiryFixture(1100)],previous:expiring,now:now)
precondition(AuthLifecycle.clientSummary(clientFixture,now:now) == "provider supplied; expires within 5 minutes")
precondition(!AuthLifecycle.clientSummary(clientFixture,now:now).contains(expiryFixture(1100)))
let noClientLifetime = try AuthLifecycle.merge(["access_token":"new", "expires_in":3600,"client_token":"opaque-fixture"],previous:expiring,now:now)
precondition(noClientLifetime.clientTokenExpiresAt == nil)
let clockResponse = HTTPURLResponse(url:URL(string:"https://login.nvidia.com/token")!,statusCode:200,httpVersion:nil,headerFields:["Date":"Thu, 01 Jan 1970 00:16:40 GMT"])!
try AuthLifecycle.checkClock(clockResponse,now:now.addingTimeInterval(300))
let lowercaseClockResponse = HTTPURLResponse(url:URL(string:"https://login.nvidia.com/token")!,statusCode:200,httpVersion:nil,headerFields:["dAtE":"Thu, 01 Jan 1970 00:16:40 GMT"])!
do { try AuthLifecycle.checkClock(lowercaseClockResponse,now:now.addingTimeInterval(301)); fatalError("case-insensitive Date header not checked") } catch LoginError.clockSkew(let seconds) { precondition(seconds == 301) }
let missingClockResponse = HTTPURLResponse(url:URL(string:"https://login.nvidia.com/token")!,statusCode:200,httpVersion:nil,headerFields:[:])!
try AuthLifecycle.checkClock(missingClockResponse,now:now.addingTimeInterval(301))
let invalidClockResponse = HTTPURLResponse(url:URL(string:"https://login.nvidia.com/token")!,statusCode:200,httpVersion:nil,headerFields:["Date":"invalid"])!
try AuthLifecycle.checkClock(invalidClockResponse,now:now.addingTimeInterval(301))
do { try AuthLifecycle.checkClock(clockResponse,now:now.addingTimeInterval(301)); fatalError("clock skew accepted") } catch LoginError.clockSkew(let seconds) { precondition(seconds == 301) }
do { try AuthLifecycle.checkClock(clockResponse,now:now.addingTimeInterval(-301)); fatalError("negative clock skew accepted") } catch LoginError.clockSkew(let seconds) { precondition(seconds == -301) }
print("PASS: independent ID expiry, ten-minute renewal window, provider-issued client credential metadata, clock skew boundaries")

func renewalScenario(_ status:Int, _ body:[String:Any], expiresIn:TimeInterval, expectedSuccess:Bool, expectedRevocation:Bool, expectedBackoff:Bool) {
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [CatalogStub.self]
    let http = URLSession(configuration:config)
    var stored:LegacyTokens? = LegacyTokens(accessToken:"original",idToken:nil,expiresAt:Date().addingTimeInterval(expiresIn),refreshToken:"test-refresh")
    var calls = 0, invalidated = false
    let coordinator = AuthCoordinator(load:{stored},save:{stored=$0},invalidate:{stored=nil;invalidated=true},http:http)
    CatalogStub.handler = { _ in calls += 1; return (status,body) }
    var result:Result<LegacyTokens,Error>?
    coordinator.fresh { result = $0 }
    let deadline = Date().addingTimeInterval(5)
    while result == nil && Date() < deadline { _ = RunLoop.current.run(mode:.default,before:Date().addingTimeInterval(0.02)) }
    guard let final = result else { fatalError("renewal callback timed out") }
    precondition(((try? final.get()) != nil) == expectedSuccess && invalidated == expectedRevocation && calls == 1)
    if expectedBackoff {
        var second:Result<LegacyTokens,Error>?
        coordinator.fresh { second=$0 }; precondition((try? second?.get())?.accessToken == "original" && calls == 1)
    }
    http.invalidateAndCancel()
}
renewalScenario(503,[:],expiresIn:120,expectedSuccess:true,expectedRevocation:false,expectedBackoff:true)
renewalScenario(503,[:],expiresIn:-1,expectedSuccess:false,expectedRevocation:false,expectedBackoff:false)
renewalScenario(403,[:],expiresIn:120,expectedSuccess:false,expectedRevocation:false,expectedBackoff:false)
renewalScenario(400,["error":"invalid_grant"],expiresIn:120,expectedSuccess:false,expectedRevocation:true,expectedBackoff:false)
print("PASS: transient refresh backoff, expired credential refusal, HTTP 403 refusal, provider revocation invalidation")
let modernURL = SessionConnectionPolicy.signInURL(base:"wss://example.org/nvst/",peerName:"local",sessionID:"test-seat")!
let modernQuery = URLComponents(url:modernURL,resolvingAgainstBaseURL:false)?.queryItems ?? []
precondition(modernQuery.contains(URLQueryItem(name:"version",value:"3.0")))
let modernPeer = SessionConnectionPolicy.peerInfo(ack:1,peerID:0,peerName:"local",width:1280,height:720,appVersion:"0.6.2")["peer_info"] as! [String:Any]
precondition(modernPeer["peer_role"] as? Int == 1 && modernPeer["version"] as? Int == 3 && modernPeer["signalingVersion"] as? String == "3.0" && modernPeer["browser"] as? String == "OpenNOW Legacy")
print("PASS: upstream signaling v3 URL and peer message schema")

// NVST control-plane regression fixtures, based on upstream RTSP and GS packet tests.
let nativeFixture: [String:Any] = ["sessionId":"seat-test","status":2,"connectionInfo":[["usage":16,"resourcePath":"rtsps://seat.example.org:322"]]]
let nativeSeat = try CloudAllocation.parse(["requestStatus":["statusCode":1],"session":nativeFixture])
precondition(nativeSeat.ready && nativeSeat.route?.requiresNativeTransport == true)
precondition(nativeSeat.route?.url == "rtsps://seat.example.org:322")
let alternateNative = SessionConnectionPolicy.resolve(session:["connectionInfo":[["usage":2,"resourcePath":"rtsps://seat.example.org:48322"]]],fallbackHost:nil)
precondition(alternateNative?.url == "rtsps://seat.example.org:48322")
precondition(SessionConnectionPolicy.resolve(session:["connectionInfo":[["usage":16,"ip":"seat.example.org","port":322]]],fallbackHost:nil)?.url == "rtsps://seat.example.org:322")
precondition(SessionConnectionPolicy.resolve(session:["connectionInfo":[["usage":16,"resourcePath":"rtsps://user@seat.example.org:322"]]],fallbackHost:nil) == nil)
precondition(SessionConnectionPolicy.resolve(session:["connectionInfo":[]],fallbackHost:nil) == nil)
print("PASS: NVST endpoint routing preserves advertised RTSP ports; no fabricated empty-poll routes")

let fixtureKey = "dGhlIHNhbXBsZSBub25jZQ=="
precondition(NvstWebSocketUpgrade.expectedAccept(for: fixtureKey) == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
let nativeTarget = NvstRtspEndpoints.Target(host:"seat.example.org",port:322)
func nativeExchange() throws -> LegacyNvstControlExchange { try LegacyNvstControlExchange(target:nativeTarget,sessionID:"seat-test",key:fixtureKey) }
func serverFrame(_ data: Data, opcode: UInt8 = 1, final: Bool = true) -> Data {
    var w = NvstByteWriter(); w.u8((final ? 0x80 : 0) | opcode)
    if data.count < 126 { w.u8(UInt8(data.count)) } else { w.u8(126); w.u16BE(UInt16(data.count)) }
    w.bytes(data); return w.data
}
func unmaskRequest(_ data: Data) throws -> String {
    var r = NvstWebSocketFrameReader(); let messages = try r.push(data)
    return String(data:messages.first ?? Data(),encoding:.utf8) ?? ""
}
func rtspReply(_ sequence: Int, status: Int = 200, headers: String = "", body: String = "") -> Data {
    serverFrame(Data("RTSP/1.0 \(status) Test\r\nCSeq: \(sequence)\r\n\(headers)Content-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8))
}
let upgradeResponse = Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n".utf8)
let ex = try nativeExchange()
let upgradeRequest = String(data:ex.initialRequest(),encoding:.utf8)!
precondition(upgradeRequest.hasPrefix("GET /rtsp HTTP/1.1\r\n"))
precondition(upgradeRequest.contains("Host: seat.example.org:322\r\n") && upgradeRequest.contains("x-nv-sessionid: seat-test\r\n"))
let upgradePart = try ex.ingest(Data(upgradeResponse.prefix(20))); precondition(upgradePart.writes.isEmpty)
let optionsOut = try ex.ingest(Data(upgradeResponse.dropFirst(20))); precondition(optionsOut.writes.count == 1)
let optionsRequest = try unmaskRequest(optionsOut.writes[0]); precondition(optionsRequest.hasPrefix("OPTIONS rtsps://seat.example.org:322 RTSP/1.0\r\n") && optionsRequest.contains("CSeq: 1\r\n"))
let describeOut = try ex.ingest(rtspReply(1)); precondition(describeOut.writes.count == 1)
let describeRequest = try unmaskRequest(describeOut.writes[0]); precondition(describeRequest.hasPrefix("DESCRIBE ") && describeRequest.contains("x-nv-abtesting: 2\r\n") && describeRequest.contains("CSeq: 2\r\n"))
let syntheticOffer = "v=0\r\na=x-nv-general.nativeRtcOnBundlePort:1\r\na=x-nv-general.dtlsFingerprint:fake-fingerprint\r\na=ice-ufrag:fake\r\na=ice-pwd:private-test-credential\r\nm=video 0 RTP/AVP 96\r\na=control:streamid=video/0\r\nm=audio 0 RTP/AVP 111\r\na=control:streamid=audio/0\r\nm=application 0 UDP/DTLS/SCTP webrtc-datachannel\r\na=control:streamid=control/0\r\n"
let descReply = rtspReply(2,headers:"Session: private-session;timeout=60\r\n",body:syntheticOffer)
let descPartial = try ex.ingest(Data(descReply.prefix(10))); precondition(descPartial.report == nil)
let done = try ex.ingest(Data(descReply.dropFirst(10)))
precondition(done.report?.bundle == true && done.report?.ice == true && done.report?.dtlsFingerprint == true && ex.phase == .done)
precondition(done.report?.text.contains("private-") == false && done.report?.text.contains("fake-") == false)
precondition(done.writes.isEmpty) // No pretend SETUP or PLAY.
print("PASS: actual upstream-shaped upgrade, OPTIONS and DESCRIBE, split network messages and redacted report")

let deniedExchange = try nativeExchange()
do { _ = try deniedExchange.ingest(Data("HTTP/1.1 403 Forbidden\r\n\r\n".utf8)); preconditionFailure("must reject denied upgrade") } catch LegacyNvstControlExchange.Failure.badUpgrade(403) {}
let wrongAccept = try nativeExchange()
do { _ = try wrongAccept.ingest(Data("HTTP/1.1 101 Switching Protocols\r\nSec-WebSocket-Accept: wrong\r\n\r\n".utf8)); preconditionFailure("must validate upgrade") } catch LegacyNvstControlExchange.Failure.badAccept {}
let wrongSequence = try nativeExchange(); _ = try wrongSequence.ingest(upgradeResponse)
do { _ = try wrongSequence.ingest(rtspReply(5)); preconditionFailure("must reject unrelated CSeq") } catch LegacyNvstControlExchange.Failure.invalidSequence {}
let incompleteOffer = try nativeExchange(); _ = try incompleteOffer.ingest(upgradeResponse); _ = try incompleteOffer.ingest(rtspReply(1))
do { _ = try incompleteOffer.ingest(rtspReply(2,body:"v=0\r\n")); preconditionFailure("must not accept incomplete SDP") } catch LegacyNvstControlExchange.Failure.incompleteOffer {}
var fragmentedReader = NvstWebSocketFrameReader()
let firstFragment = try fragmentedReader.push(serverFrame(Data("abc".utf8),final:false)); precondition(firstFragment.isEmpty)
let pingFragment = try fragmentedReader.push(serverFrame(Data([1]),opcode:9)); precondition(pingFragment.isEmpty && fragmentedReader.takePings() == [Data([1])])
let lastFragment = try fragmentedReader.push(serverFrame(Data("def".utf8),opcode:0)); precondition(lastFragment == [Data("abcdef".utf8)])
print("PASS: RTSP permission failure, malformed upgrade, wrong sequence, missing SDP and fragmented WebSocket frames")

func gsFixture(_ seq: UInt16, frame: UInt32, flags: UInt8, media: [UInt8]) -> Data {
    var w = NvstByteWriter(); w.u8(0x90); w.u8(0xe0); w.u16BE(seq); w.u32BE(0x01020304); w.u32BE(0x11223344)
    w.u16BE(0x4753); w.u16BE(4); w.u32LE(UInt32(seq)<<8); w.u32LE(frame); w.u32LE(UInt32(flags)); w.u32LE(0); w.bytes(media); return w.data
}
let assembler = NvstFrameReassembler()
let gsStart = try NvstVideoPacketParser.parse(gsFixture(10,frame:100,flags:5,media:[1,0,0,2,0,0,0,1,0x65]))
let gsMiddle = try NvstVideoPacketParser.parse(gsFixture(11,frame:100,flags:1,media:[0x10,0x20]))
let gsEnd = try NvstVideoPacketParser.parse(gsFixture(12,frame:100,flags:3,media:[0x80,0x90]))
let gsA = try assembler.push(gsStart); let gsB = try assembler.push(gsMiddle); let gsC = try assembler.push(gsEnd)
precondition(gsA == nil && gsB == nil && gsC?.bytes == Data([0,0,0,1,0x65,0x10,0x20,0x80,0x90]) && gsC?.isKeyframe == true)
_ = try assembler.push(gsStart)
do { _ = try assembler.push(gsEnd); preconditionFailure("must drop incomplete access unit") } catch NvstReassemblyDrop.sequenceGap(expected:11,received:12,frameIndex:100) {}
print("PASS: upstream Mjolnir packet parse, Annex-B H.264 reassembly and loss rejection (plaintext fixtures)")
