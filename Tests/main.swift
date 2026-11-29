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
