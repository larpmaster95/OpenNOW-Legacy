import Foundation
func check(_ value: Bool, _ label: String) { if !value { fatalError(label) } }
func pump(_ client: NvstDtlsHandshake, _ server: NvstDtlsHandshake) throws -> Bool {
    var toClient:Data?, toServer:Data?
    for _ in 0..<48 {
        if !client.isConnected { let out=try client.handshakeStep(received:toServer);toServer=nil;if let out=out{toClient=out} }
        if !server.isConnected { let out=try server.handshakeStep(received:toClient);toClient=nil;if let out=out{toServer=out} }
        if client.isConnected && server.isConnected { return true }
    };return false
}
func testCrypto() throws {
    let sealed=try LegacyNvstCrypto.gcm(Data(repeating:0,count:16),key:Data(repeating:0,count:16),iv:Data(repeating:0,count:12),aad:Data())
    check(sealed.bytes.map{String(format:"%02x",$0)}.joined()=="0388dace60b6a392f328c2b971b2fe78","AES GCM ciphertext")
    check(sealed.tag.map{String(format:"%02x",$0)}.joined()=="ab6e47d42cec13bdf53a67b21257bddf","AES GCM tag")
    let profiles: [NVSTSrtpProfile] = [.aeadAes128Gcm,.aeadAes128Gcm8,.aeadAes256Gcm,.aeadAes256Gcm8,.aesCm128HmacSha1_32,.aesCm128HmacSha1_80,.aesCm256HmacSha1_32,.aesCm256HmacSha1_80]
    for profile in profiles {
        let crypto=try NvstAudioSrtp(masterKey:Data(repeating:1,count:profile.masterKeyLength),masterSalt:Data(repeating:2,count:profile.masterSaltLength),profile:profile)
        let plain=Data([1,2,3,4]),header=NvstAudioRtpPacket.headerBytes(payloadType:111,marker:false,sequenceNumber:42,timestamp:960,ssrc:1)
        let encrypted=try crypto.protect(header+plain)
        check(try crypto.unprotect(encrypted).payload==plain,"SRTP roundtrip \(profile)")
        var damaged=encrypted;damaged[damaged.count-1]^=1
        do { _=try crypto.unprotect(damaged);fatalError("Accepted invalid SRTP tag") } catch {}
    }
    print("PASS: AES-GCM known vector and eight SRTP profiles with authentication rejection")
}
func testDTLS() throws {
    let c=try NvstDtlsIdentity(),s=try NvstDtlsIdentity()
    let client=try NvstDtlsHandshake(role:.client,identity:c,expectedPeerFingerprint:s.fingerprint)
    let server=try NvstDtlsHandshake(role:.server,identity:s,expectedPeerFingerprint:c.fingerprint)
    check(try pump(client,server),"DTLS did not establish")
    check(try client.exportKeyingMaterial(length:88)==server.exportKeyingMaterial(length:88),"DTLS exporter mismatch")
    let wrong=try NvstDtlsHandshake(role:.client,identity:c,expectedPeerFingerprint:String(repeating:"AB:",count:31)+"AB")
    let other=try NvstDtlsHandshake(role:.server,identity:s,expectedPeerFingerprint:c.fingerprint)
    do { _=try pump(wrong,other);fatalError("Wrong peer fingerprint not rejected") } catch {}
    check(!wrong.isConnected,"Unexpected authenticated state")
    print("PASS: real local DTLS handshake, SRTP exporter agreement and wrong peer rejection")
}
final class Seat: NvstRtspControlChannel, @unchecked Sendable {
    var methods:[String]=[], announce="", closed=false
    let denied:Bool
    init(denied:Bool=false){self.denied=denied}
    func connect(sessionID:String?)throws{}
    func request(method:String,uri:String,headers:[(String,String)],body:String)throws->NvstRtspResponse {
        methods.append(method)
        var responseHeaders:[String:String]=[:], text=""
        switch method {
        case "OPTIONS": responseHeaders=["x-gs-version":"14.2"]
        case "DESCRIBE": responseHeaders=["session":"S123;timeout=60"];text=describeBody
        case "SETUP": responseHeaders=["session":"S123","transport":"unicast;X-GS-ServerPort=48322;source=10.20.30.40","x-nv-ping":"6","x-nv-ping-payload":"0998"]
        case "ANNOUNCE": announce=body
        default:break
        }
        let code=denied && method=="PLAY" ? 403:200
        return NvstRtspResponse(statusCode:code,statusText:code==200 ? "OK":"Denied",headers:responseHeaders,body:text)
    }
    func close(){closed=true}
}
struct Reserve: NvstBundleReserving {
    let value=NvstBundleReservation(bundlePort:49005,mjolnirPort:49006,localAddress:"192.168.1.20",iceCredentials:NvstRtspIceCredentials(usernameFragment:"abcd",password:String(repeating:"p",count:22)),dtlsFingerprint:String(repeating:"AA:",count:31)+"AA")
    func reserveBundle()throws->NvstBundleReservation{value}
    func bundleIdentity(for handoff:NVSTVideoHandoff,microphoneOfferedOnBundle:Bool)->NvstBundleReservation?{value}
}
let describeBody = """
v=0
o=- 0 0 IN IP4 0.0.0.0
s=NVIDIA Streaming Server
k=HMAC:0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF
a=x-nv-general.dtlsFingerprintV2:AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99
a=x-nv-general.iceUserNameFragmentV2:sEaT
a=x-nv-general.icePasswordV2:seatPasswordThatIsLong
a=x-nv-general.pingVersion:6
a=x-nv-general.disablePlay:0
a=x-nv-general.nativeRtcOnBundlePort:1
a=x-nv-general.serverTransport:1
a=x-nv-srtpProfile:AEAD_AES_256_GCM
m=video 5004
a=control:streamid=video/0
m=audio 5006
a=control:streamid=audio/0
m=application 0
a=control:streamid=control/0
""".replacingOccurrences(of: "\n", with: "\r\n")
func testNegotiation()throws{
    let seat=Seat(), input=NvstRtspNegotiationInput(sessionID:"fixture",rtspsEndpoints:["rtsps://seat.example.com:322"],resolution:"1280x720",fps:30,codec:"H264")
    let result=try NvstRtspNegotiator(reserver:Reserve(),connectionFactory:{_,_,_ in seat}).negotiate(input)
    check(seat.methods==["OPTIONS","DESCRIBE","SETUP","ANNOUNCE","PLAY"],"RTSP ordering: \(seat.methods)")
    check(seat.announce.contains("49005") && seat.announce.contains("runtime.encryptionKey"),"ANNOUNCE negotiated identity/key")
    result.release("test")
    check(seat.methods.last=="TEARDOWN" && seat.closed,"RTSP teardown")
    let denied=Seat(denied:true)
    do{_=try NvstRtspNegotiator(reserver:Reserve(),connectionFactory:{_,_,_ in denied}).negotiate(input);fatalError("Accepted denied PLAY")}catch{}
    check(denied.closed,"denied PLAY closed")
    print("PASS: full mocked RTSP handshake, ANNOUNCE identity and key, teardown and denied PLAY")
}
try testCrypto()
try testDTLS()
try testNegotiation()
