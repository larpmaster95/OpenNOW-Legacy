import UIKit
import AVFoundation
import WebRTC
import Starscream

final class StreamController: UIViewController, WebSocketDelegate, RTCPeerConnectionDelegate {
    private let api: CloudAPI, game: CloudTitle, variant: LaunchVariant
    private let profile = StreamVideoProfile(StreamPreset.choices[StreamPreset.selected])
    private let video = RTCMTLVideoView(frame: .zero), status = UILabel()
    private var socket: WebSocket?, factory: RTCPeerConnectionFactory?, peer: RTCPeerConnection?, track: RTCVideoTrack?
    private var allocation: CloudAllocation?, heartbeat: Timer?, closed = false, connected = false, answerSent = false, remoteReady = false
    private var pendingLocal = [RTCIceCandidate](), pendingRemote = [RTCIceCandidate](), channels = [RTCDataChannel]()
    private var peerID = 0, remoteID = 1, ack = 0
    private let peerName = "peer-" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12))
    init(api: CloudAPI, game: CloudTitle, variant: LaunchVariant) { self.api = api; self.game = game; self.variant = variant; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .black; title = game.title
        video.videoContentMode = .scaleAspectFit; video.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(video)
        status.text = "Requesting cloud session…"; status.textColor = .white; status.backgroundColor = UIColor(white: 0, alpha: 0.7); status.textAlignment = .center; status.numberOfLines = 0; status.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(status)
        NSLayoutConstraint.activate([video.leadingAnchor.constraint(equalTo: view.leadingAnchor),video.trailingAnchor.constraint(equalTo: view.trailingAnchor),video.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),video.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),status.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),status.leadingAnchor.constraint(equalTo: view.leadingAnchor),status.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "End", style: .done, target: self, action: #selector(end))
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        api.start(game, variant: variant, profile: profile) { result in
            if self.closed { if case .success(let value) = result { self.api.stop(value.id) { _ in } }; return }
            self.handle(result)
        }
    }
    private func handle(_ result: Result<CloudAllocation, Error>) {
        guard !closed else { return }
        do {
            let value = try result.get(); allocation = value
            if value.adsRequired { fail("This session requires provider advertisements. Ad playback is not supported in V0.3. Use the official client."); return }
            if let route = value.route, value.ready {
                guard !route.requiresNativeTransport else { fail("This allocation requires NVST/RTSP; V0.3 supports WebRTC only."); return }
                connect(value, route: route); return
            }
            guard [1,2,3].contains(value.status) else { fail("Provider ended the session (status \(value.status))."); return }
            status.text = "Waiting for cloud allocation (status \(value.status))…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in guard let self = self, !self.closed else { return }; self.api.poll(value.id) { [weak self] in self?.handle($0) } }
        } catch { fail(error.localizedDescription) }
    }
    private func connect(_ value: CloudAllocation, route: SessionConnectionPolicy.Route) {
        guard let url = SessionConnectionPolicy.signInURL(base: route.url, peerName: peerName, sessionID: value.id) else { fail("Invalid signaling URL."); return }
        var request = URLRequest(url: url); request.timeoutInterval = 20
        request.setValue("x-nv-sessionid.\(value.id)", forHTTPHeaderField: "Sec-WebSocket-Protocol")
        request.setValue("https://play.geforcenow.com", forHTTPHeaderField: "Origin")
        let ws = WebSocket(request: request); ws.delegate = self; socket = ws; ws.connect(); status.text = "Connecting to cloud stream…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak self] in guard let self = self, !self.closed, !self.connected else { return }; self.fail("No media connection within 45 seconds.") }
    }
    private func send(_ object: [String: Any]) { guard !closed, let d = try? JSONSerialization.data(withJSONObject: object), let s = String(data: d, encoding: .utf8) else { return }; socket?.write(string: s) }
    private func nextAck() -> Int { ack += 1; return ack }
    private func sendPeer(_ payload: [String: Any]) { guard let d = try? JSONSerialization.data(withJSONObject: payload), let s = String(data: d, encoding: .utf8) else { return }; send(["peer_msg":["from":peerID,"to":remoteID,"msg":s],"ackid":nextAck()]) }
    func didReceive(event: WebSocketEvent, client: WebSocketClient) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.closed else { return }
            switch event {
            case .connected:
                self.send(["ackid":self.nextAck(),"peer_info":["browser":"OpenNOW Legacy","browserVersion":"0.3","connected":true,"id":self.peerID,"name":self.peerName,"peerRole":0,"resolution":"\(self.profile.width)x\(self.profile.height)","version":2]])
                self.heartbeat = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.send(["hb":1]) }
            case .text(let text): self.receive(text)
            case .binary(let data): if let text = String(data: data, encoding: .utf8) { self.receive(text) }
            case .disconnected, .cancelled, .error: self.fail("Signaling connection closed or failed.")
            default: break
            }
        }
    }
    private func receive(_ text: String) {
        guard let data = text.data(using: .utf8), let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String:Any] else { return }
        if let info = obj["peer_info"] as? [String:Any], info["name"] as? String == peerName { peerID = SessionConnectionPolicy.integer(info["id"]) ?? peerID }
        if let ack = SessionConnectionPolicy.integer(obj["ackid"]) { send(["ack":ack]) }
        if obj["error"] != nil && !(obj["error"] is NSNull) { fail("Server rejected signaling."); return }
        if obj["hb"] != nil { send(["hb":1]); return }
        guard let msg = obj["peer_msg"] as? [String:Any], let raw = msg["msg"] as? String, let d = raw.data(using: .utf8), let payload = (try? JSONSerialization.jsonObject(with: d)) as? [String:Any] else { return }
        remoteID = SessionConnectionPolicy.integer(msg["from"]) ?? remoteID
        if payload["type"] as? String == "offer", let sdp = payload["sdp"] as? String { offer(sdp) }
        else if let sdp = payload["candidate"] as? String, let n = Int32(exactly: SessionConnectionPolicy.integer(payload["sdpMLineIndex"]) ?? 0), n >= 0 {
            let candidate = RTCIceCandidate(sdp: sdp, sdpMLineIndex: n, sdpMid: payload["sdpMid"] as? String)
            if remoteReady { peer?.add(candidate) { _ in } } else if pendingRemote.count < 256 { pendingRemote.append(candidate) }
        }
    }
    private func offer(_ sdp: String) {
        guard peer == nil, let allocation = allocation else { return }
        RTCInitializeSSL(); let f = RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCVideoDecoderFactoryH264()); factory = f
        let c = RTCConfiguration(); c.sdpSemantics = .unifiedPlan; c.bundlePolicy = .maxBundle; c.rtcpMuxPolicy = .require
        let entries = (allocation.data["iceServerConfiguration"] as? [String:Any])?["iceServers"] as? [[String:Any]] ?? []
        c.iceServers = entries.compactMap { e in let urls = e["urls"] as? [String] ?? (e["urls"] as? String).map{[$0]} ?? []; return urls.isEmpty ? nil : RTCIceServer(urlStrings: urls, username: e["username"] as? String, credential: e["credential"] as? String) }
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let p = f.peerConnection(with: c, constraints: constraints, delegate: self) else { fail("Unable to create WebRTC peer."); return }; peer = p
        let reliable = RTCDataChannelConfiguration(); reliable.isOrdered = true
        let partial = RTCDataChannelConfiguration(); partial.isOrdered = false; partial.maxPacketLifeTime = Int32(NativeStreamSDP.parsePartialReliableThresholdMs(from: sdp))
        channels = [p.dataChannel(forLabel: "input_channel_v1", configuration: reliable), p.dataChannel(forLabel: "input_channel_partially_reliable", configuration: partial)].compactMap{$0}
        let media = SessionConnectionPolicy.mediaEndpoint(session: allocation.data)
        let fixed = NativeStreamSDP.prepareRemoteOffer(sdp, serverIP: allocation.route?.allocationHost, mediaIP: media.ip, mediaPort: media.port)
        let processed = NativeStreamSDP.preferCodec(in: fixed, codec: .h264, preferTenBit: false)
        p.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: processed)) { [weak self] error in DispatchQueue.main.async {
            guard let self = self, !self.closed else { return }; if let error = error { self.fail(error.localizedDescription); return }
            self.remoteReady = true; self.pendingRemote.forEach { p.add($0) { _ in } }; self.pendingRemote.removeAll()
            p.answer(for: constraints) { [weak self] answer, error in DispatchQueue.main.async {
                guard let self = self, !self.closed else { return }; guard let answer = answer, error == nil else { self.fail("Unable to generate WebRTC answer."); return }
                let local = NativeStreamSDP.mungeAnswerSDP(answer.sdp, maxBitrateKbps: self.profile.maxBitrateKbps)
                guard NativeStreamSDP.negotiatesCodec(local, codec: .h264) else { self.fail("No compatible H.264 video offered."); return }
                p.setLocalDescription(RTCSessionDescription(type: .answer, sdp: local)) { [weak self] error in DispatchQueue.main.async {
                    guard let self = self, !self.closed else { return }; if let error = error { self.fail(error.localizedDescription); return }
                    let nvst = NativeStreamSDP.buildNvstSDP(offerSDP: processed, localAnswerSDP: local, profile: self.profile, settings: AppSettings(), codec: .h264)
                    self.sendPeer(["type":"answer","sdp":local,"nvstSdp":nvst]); self.answerSent = true; self.pendingLocal.forEach { self.sendCandidate($0) }; self.pendingLocal.removeAll(); self.status.text = "Waiting for cloud video…"
                }}
            }}
        }}
    }
    private func sendCandidate(_ c: RTCIceCandidate) { sendPeer(["candidate":c.sdp,"sdpMid":c.sdpMid ?? "","sdpMLineIndex":Int(c.sdpMLineIndex)]) }
    private func attach(_ t: RTCVideoTrack?) { guard let t = t, !closed, track !== t else { return }; track?.remove(video); track = t; t.add(video) }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) { DispatchQueue.main.async { [weak self] in self?.attach(stream.videoTracks.first) } }
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) { DispatchQueue.main.async { [weak self] in guard let self = self, !self.closed else { return }; if newState == .connected || newState == .completed { self.connected = true; self.status.text = "Media connected • input not supported in V0.3" } else if newState == .failed { self.fail("ICE media connection failed.") } } }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) { DispatchQueue.main.async { [weak self] in guard let self = self, !self.closed else { return }; if self.answerSent { self.sendCandidate(candidate) } else { self.pendingLocal.append(candidate) } } }
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) { DispatchQueue.main.async { [weak self] in guard let self = self, !self.closed else { return }; self.channels.append(dataChannel) } }
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd receiver: RTCRtpReceiver, streams: [RTCMediaStream]) { DispatchQueue.main.async { [weak self] in self?.attach(receiver.track as? RTCVideoTrack) } }
    private func fail(_ message: String) { guard !closed else { return }; status.text = message; cleanup() }
    private func cleanup() { guard !closed else { return }; closed = true; heartbeat?.invalidate(); socket?.delegate = nil; socket?.disconnect(); track?.remove(video); peer?.close(); channels.removeAll(); if let id = allocation?.id { api.stop(id) { [weak self] result in if case .failure = result { self?.status.text = (self?.status.text ?? "") + "\nCould not end remote session; check the official client." } } }; try? AVAudioSession.sharedInstance().setActive(false) }
    @objc private func end() { cleanup(); navigationController?.popViewController(animated: true) }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); if isMovingFromParent { cleanup() } }
}
