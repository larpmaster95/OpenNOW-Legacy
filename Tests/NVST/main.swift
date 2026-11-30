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

// Packet framing follows the original iOS NvstReceiverFixtures and NvstVideoPacketTests.
func testEncryptedVideo() throws {
    for profile in [NVSTSrtpProfile.aeadAes128Gcm,.aeadAes128Gcm8,.aeadAes256Gcm,.aeadAes256Gcm8] {
        let ssrc: UInt32=0x11223344
        let handoff=NVSTVideoHandoff(clientUDPPort:0,videoPeerIP:"192.0.2.20",videoPeerPort:5004,srtpProfile:profile,srtpAESKey:Data(repeating:0xab,count:profile.masterKeyLength),srtpSalt:Data(repeating:0x9e,count:profile.masterSaltLength),codec:.h264,rtpPayloadType:96,rtpSSRC:ssrc,reorderWindowPackets:32,maxAccessUnitBytes:2*1024*1024,timeoutMilliseconds:5000,pingVersion:nil,pingPayload:"PING",mjolnirUDPPort:0,iceCredentials:nil)
        let receiver=try NvstVideoReceiver(handoff:handoff)
        let key=try SrtpKeyDerivation.derive(key:handoff.srtpAESKey,salt:handoff.srtpSalt,label:0,length:profile.masterKeyLength)
        let salt=try SrtpKeyDerivation.derive(key:handoff.srtpAESKey,salt:handoff.srtpSalt,label:2,length:12)
        let cipher=try SrtpGcm8(key:key)
        func packet(_ sequence:UInt16,_ flags:UInt8,_ media:[UInt8]) throws -> Data {
            var header=Data([0x90,0xe0,UInt8(sequence>>8),UInt8(sequence&0xff),1,2,3,4,0x11,0x22,0x33,0x44,0x47,0x53,0,4])
            for word in [UInt32(sequence)<<8,100,UInt32(flags),0] {
                header.append(contentsOf:withUnsafeBytes(of:word.littleEndian){Array($0)})
            }
            let nonce=try SrtpKeyDerivation.gcmIV(sessionSalt:salt,ssrc:ssrc,rolloverCounter:0,sequenceNumber:sequence)
            return header + (try cipher.seal(iv:nonce,aad:header,plaintext:Data(media),tagLength:profile.authenticationTagLength))
        }
        let start=try packet(10,5,[1,0,0,2,0,0,0,1,0x65]),mid=try packet(11,1,[0x10,0x20]),end=try packet(12,3,[0x80,0x90])
        var damaged=start;damaged[damaged.count-1] ^= 1
        _=receiver.process(datagram:damaged)
        check(receiver.snapshot.unprotectFailures==1,"tampered SRTP video counter")
        let events=receiver.process(datagram:start)+receiver.process(datagram:mid)+receiver.process(datagram:end)
        let frames=events.compactMap { event -> NvstAccessUnit? in if case .frame(let f)=event{return f};return nil }
        check(frames.count==1 && frames.first?.bytes==Data([0,0,0,1,0x65,0x10,0x20,0x80,0x90]),"encrypted frame reassembly \(profile)")
        check(receiver.snapshot.authenticatedPackets==3 && receiver.snapshot.keyframesEmitted==1,"video authentication/frame counters")
        _=receiver.process(datagram:start)
        check(receiver.snapshot.replayFailures==1,"replayed video counter")
    }
    print("PASS: encrypted Mjolnir packets through actual SRTP video receiver and frame assembler (4 profiles); tamper/replay rejected")
}
func testMediaHealth() {
    var h=NvstMediaHealth()
    check(h.diagnosis.contains("DTLS not established"),"no DTLS diagnostic")
    h.dtls=true;check(h.diagnosis.contains("SCTP"),"control diagnostic")
    h.control=true;check(h.diagnosis.contains("No datagrams"),"UDP diagnostic")
    h.udp=10;h.stunOK=10;check(h.diagnosis.contains("non-video"),"STUN-only diagnostic")
    h.rtp=10;h.unprotectErrors=10;check(h.diagnosis.contains("SRTP"),"SRTP diagnostic")
    h.authenticated=1;check(h.diagnosis.contains("reassembly"),"frame assembly diagnostic")
    h.frames=1;h.missingSets=1;check(h.diagnosis.contains("SPS/PPS"),"missing SPS/PPS diagnostic")
    h.submitted=1;h.decoderStatus = -12909;check(h.diagnosis.contains("VideoToolbox") && h.report.contains("-12909"),"decoder diagnostic")
    h.decoded=1;check(h.diagnosis.contains("rendering"),"delivery diagnostic")
    h.rendered=1;check(h.diagnosis.contains("stall"),"frame stall diagnostic")
    print("PASS: media health separates DTLS, SCTP, UDP, SRTP, frame assembly, decoder and delivery")
}
try testEncryptedVideo()
testMediaHealth()

func testVideoStartupParity() throws {
    check(NvstVideoStartupPolicy.pingVersion(setup:nil,describe:"6")==6,"DESCRIBE ping fallback")
    check(NvstVideoStartupPolicy.pingVersion(setup:nil,describe:nil)==6,"default ping")
    check(!NvstVideoStartupPolicy.ready(dtls:false,authenticatedVideo:0),"send alone is not readiness")
    check(NvstVideoStartupPolicy.ready(dtls:true,authenticatedVideo:0),"DTLS readiness")
    check(NvstVideoStartupPolicy.ready(dtls:false,authenticatedVideo:1),"authenticated media readiness")
    check(NvstVideoStartupPolicy.keepPunching(elapsed:30,received:false),"do not abandon silent path at 7s")
    var clock:TimeInterval=0
    let ready=NvstVideoStartupPolicy.waitForReady(timeout:20,cancelled:{false},ready:{clock>=3},now:{clock},sleep:{clock+=1})
    check(ready && clock==3,"wait for authentication")
    clock=0
    check(!NvstVideoStartupPolicy.waitForReady(timeout:20,cancelled:{false},ready:{false},now:{clock},sleep:{clock+=1}) && clock==20,"bounded wait")
    check(!NvstVideoStartupPolicy.waitForReady(cancelled:{true},ready:{true}),"cancel before PLAY")
    let input=NvstRtspNegotiationInput(sessionID:"fixture",rtspsEndpoints:["rtsps://seat.example.com:322"],resolution:"1280x720",fps:30,codec:"H264")
    let seat=Seat()
    let result=try NvstRtspNegotiator(reserver:Reserve(),connectionFactory:{_,_,_ in seat}).negotiate(input,onAnnounceReady:{ handoff in
        check(seat.methods.last=="ANNOUNCE","readiness callback must precede PLAY")
        var multi=handoff;multi.videoPeerPunchPorts=[48322,48323]
        check(NvstVideoStartupPolicy.punchDestination(multi)==48322,"primary NATT destination")
    })
    check(seat.methods.last=="PLAY","PLAY after readiness callback")
    result.release("test")
    let timeout=Seat()
    do {
        _=try NvstRtspNegotiator(reserver:Reserve(),connectionFactory:{_,_,_ in timeout}).negotiate(input,onAnnounceReady:{_ in throw LegacyNvstRuntimeError.transportReadinessTimeout})
        fatalError("readiness timeout accepted")
    } catch { check(!timeout.methods.contains("PLAY"),"must not PLAY on failed readiness") }
    var gs=Data(repeating:0,count:32);gs[0]=0x90;gs[12]=0x47;gs[13]=0x53;gs[15]=4
    check(NvstVideoStartupPolicy.looksLikeMjolnir(gs),"detect GS video header on bundle")
    check(!NvstVideoStartupPolicy.looksLikeMjolnir(Data([0x80,111])+Data(repeating:0,count:30)),"audio not video")
    print("PASS: authenticated pre-PLAY gate, primary NATT route, unconnected punches and bundle diagnostics")
}
try testVideoStartupParity()

func testDedicatedVideoRoute() throws {
    let local = NvstRtspIceCredentials(usernameFragment:"abcd",password:"different-local-password")
    let credentials = NVSTHandoffIceCredentials(localUsernameFragment:local.usernameFragment,localPassword:local.password,remoteUsernameFragment:"prefix47999",remotePassword:"test-video-password",remoteDTLSFingerprint:nil)
    let handoff = NVSTVideoHandoff(clientUDPPort:49006,videoPeerIP:"192.0.2.20",videoPeerPort:5004,srtpProfile:.aeadAes256Gcm8,srtpAESKey:Data(repeating:0,count:32),srtpSalt:Data(repeating:0,count:12),codec:.h264,rtpPayloadType:96,rtpSSRC:0,reorderWindowPackets:32,maxAccessUnitBytes:1024,timeoutMilliseconds:5000,pingVersion:6,pingPayload:"prefix47998",mjolnirUDPPort:49006,iceCredentials:credentials)
    let transaction = Data((0..<12).map(UInt8.init))
    let packet = NvstVideoStartupPolicy.videoPunch(handoff, transactionID:transaction)!
    let expected = "000100342112a442000102030405060708090a0b0006001070726566697834373939383a6162636400080014e3dc7721e485945622d05f49464a3895eeb496e780280004e4c920ff"
    check(packet.map{String(format:"%02x",$0)}.joined()==expected,"video NATT wire bytes independent HMAC/CRC fixture")
    let bundle = NvstBundleNattPunch.request(remoteUfrag:credentials.remoteUsernameFragment,localUfrag:credentials.localUsernameFragment,remotePassword:Data(credentials.remotePassword.utf8),transactionID:transaction)!
    check(bundle != packet,"bundle and dedicated video must not share a NATT username")
    let key=Data(credentials.remotePassword.utf8)
    let response=NvstStunHolePunch.buildBindingSuccess(transactionID:transaction,mappedHost:"192.0.2.20",mappedPort:49006,integrityKey:key)!
    check(NvstStunHolePunch.authenticatePunchResponse(response,integrityKey:key,transactionID:transaction),"authenticated STUN success")
    check(!NvstStunHolePunch.authenticatePunchResponse(response,integrityKey:Data(local.password.utf8),transactionID:transaction),"reject wrong password")
    check(!NvstStunHolePunch.authenticatePunchResponse(response,integrityKey:key,transactionID:Data(repeating:0,count:12)),"reject wrong transaction")
    var tampered=response;tampered[25]^=1
    check(!NvstStunHolePunch.authenticatePunchResponse(tampered,integrityKey:key,transactionID:transaction),"reject modified STUN response")
    let explicit=NvstRtspEndpoints.bundleNattUsername("a=x-nv-general.iceUsernameFragment:prefix\r\na=x-nv-general.serverBundlePort:47999\r\n")
    check(explicit=="prefix47999","explicit server bundle identity")
    check(NvstRtspEndpoints.resolveIceRemoteUfrag(pingPayload:"prefix47998",describeUfrag:"prefix",pingVersion:6,bundleUsername:explicit)=="prefix47999","explicit bundle username takes precedence")
    check(NvstRtspEndpoints.bundleNattUsername("a=x-nv-general.iceUsernameFragment:prefix\r\na=x-nv-general.serverBundlePort:0\r\n")==nil,"reject invalid bundle port")
    check(NvstRtspSdp.colorFormat(forColorQuality:"8bit_420").chromaFormat==0,"native SDR chroma flag")
    check(NvstRtspSdp.colorFormat(forColorQuality:"10bit_444").chromaFormat==1,"native 444 flag")
    let seat=Seat(),input=NvstRtspNegotiationInput(sessionID:"fixture",rtspsEndpoints:["rtsps://seat.example.com:322"],resolution:"1280x720",fps:30,codec:"H264",colorQuality:"8bit_420",hdrEnabled:false)
    let result=try NvstRtspNegotiator(reserver:Reserve(),connectionFactory:{_,_,_ in seat}).negotiate(input)
    for line in ["a=x-nv-general.clientPorts.useReserved:1","a=x-nv-general.clientPorts.fallbackDynamic:1","a=x-nv-video[0].chromaFormat:0","a=x-nv-video[0].bitDepth:8","a=x-nv-general.enableUnifiedSocket:0"] {check(seat.announce.components(separatedBy:"\r\n").contains(line),"ANNOUNCE missing \(line)")}
    result.release("test")
    print("PASS: dedicated video NATT wire bytes, authenticated STUN replies, distinct bundle route, desktop native ANNOUNCE flags")
}
try testDedicatedVideoRoute()

func testRemoteKeyboard() {
    let lower=LegacyRemoteKeyboard.events("a")
    check(lower.count==2,"lowercase press and release")
    let upper=LegacyRemoteKeyboard.events("A")
    check(upper.count==4,"shift press and release")
    check(LegacyRemoteKeyboard.ascii("@".unicodeScalars.first!) == .init(vk:0x32,scan:3,modifiers:1),"US shifted punctuation")
    let all=String((32...126).compactMap{Unicode.Scalar($0)}.map(Character.init))
    check(all.unicodeScalars.allSatisfy{LegacyRemoteKeyboard.ascii($0) != nil},"all printable ASCII")
    let raw=LegacyRemoteKeyboard.native(lower[0])[0]
    check(Array(raw.prefix(12)) == [0,0,0,18,3,0,0,0,0,65,0,0],"native key packet")
    let command=LegacyRemoteKeyboard.command(raw,timestamp:42)
    check(command.code == .remoteInput,"reliable remote-input command")
    check(Array(command.payload.prefix(8)) == [0,0,0,44,14,0,0,0],"timestamp envelope")
    let web=LegacyRemoteKeyboard.web(lower[0],version:3,timestamp:42)
    check(Array(web.prefix(14)) == [0x23,0,0,0,0,0,0,0,42,0x22,3,0,0,0],"WebRTC single key framing")
    check(LegacyRemoteKeyboard.web(lower[0],version:2,timestamp:42).count==18,"legacy WebRTC key framing")
    check(LegacyRemoteKeyboard.events("é")==[.unicode("é")],"unicode fallback")
    check(LegacyRemoteKeyboard.native(.unicode("é"))[0].suffix(2)==Data([0xc3,0xa9]),"unicode payload")
    check(LegacyRemoteKeyboard.events("").isEmpty,"empty input")
    print("PASS: ASCII keys, shift transitions, native and WebRTC framing, Unicode input")
}
testRemoteKeyboard()
