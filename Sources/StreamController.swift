import UIKit
import AVFoundation
import WebRTC
import Starscream

final class StreamController: UIViewController, WebSocketDelegate, RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    private let api: CloudAPI, game: CloudTitle, variant: LaunchVariant
    private let profile = StreamVideoProfile(StreamPreset.choices[StreamPreset.selected])
    private let video = RTCMTLVideoView(frame: .zero), status = UILabel()
    private let streamKeyboard = StreamKeyboardView(frame:.zero)
    private var keyboardButton: UIBarButtonItem?
    private let pad = TouchGamepad(frame: .zero), probe = VideoFrameProbe(), encoder = LegacyPadEncoder()
    private var audioDevice: LegacyAudioDevice?, audioTrack: RTCAudioTrack?, audioStatus = "Waiting for audio", muted = false
    private var padState = LegacyPadState(), partialPad = false, padTimer: Timer?, monitor: Timer?, lastFrameCount = 0, lastFrameTime = Date(), mediaStarted: Date?, lastPadRefresh = Date.distantPast
    private var controlsVisible = true, showStats = false, inputPrimed = false
    private var lastFrameArrival = Date()
    private var reliable: RTCDataChannel? { channels.first { $0.label == "input_channel_v1" && $0.readyState == .open } }
    private var partial: RTCDataChannel? { channels.first { $0.label == "input_channel_partially_reliable" && $0.readyState == .open } }
    private var socket: WebSocket?, factory: RTCPeerConnectionFactory?, peer: RTCPeerConnection?, track: RTCVideoTrack?
    private var nvstRuntime: LegacyNvstRuntime?
    private var nativeInputReady = false
    private var nativeHealth = "Waiting for media counters"
    private var pollWork: DispatchWorkItem?
    private var pollPolicy = SessionPollingPolicy()
    private var allocation: CloudAllocation?, heartbeat: Timer?, closed = false, connected = false, answerSent = false, remoteReady = false
    private var pendingLocal = [RTCIceCandidate](), pendingRemote = [RTCIceCandidate](), channels = [RTCDataChannel]()
    private var peerID = 0, remoteID = 1, ack = 0
    private let peerName = "peer-" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12))
    init(api: CloudAPI, game: CloudTitle, variant: LaunchVariant) { self.api = api; self.game = game; self.variant = variant; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .black; title = game.title; navigationItem.largeTitleDisplayMode = .never; UIApplication.shared.isIdleTimerDisabled = true
        video.videoContentMode = .scaleAspectFit; video.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(video)
        pad.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(pad); pad.isHidden = true
        NSLayoutConstraint.activate([pad.leadingAnchor.constraint(equalTo: video.leadingAnchor),pad.trailingAnchor.constraint(equalTo: video.trailingAnchor),pad.topAnchor.constraint(equalTo: video.topAnchor),pad.bottomAnchor.constraint(equalTo: video.bottomAnchor)])
        pad.onChange = { [weak self] state in guard let self=self else{return}; self.padState=state; self.sendPad(connected:self.controlsVisible) }
        status.text = "Requesting cloud session…"; status.textColor = .white; status.backgroundColor = UIColor(white: 0, alpha: 0.7); status.textAlignment = .center; status.numberOfLines = 0; status.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(status)
        NSLayoutConstraint.activate([video.leadingAnchor.constraint(equalTo: view.leadingAnchor),video.trailingAnchor.constraint(equalTo: view.trailingAnchor),video.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),video.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),status.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),status.leadingAnchor.constraint(equalTo: view.leadingAnchor),status.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "End", style: .done, target: self, action: #selector(end))
        navigationItem.leftItemsSupplementBackButton = true
        navigationItem.rightBarButtonItems = [UIBarButtonItem(title: "End", style: .done, target: self, action: #selector(end)), UIBarButtonItem(title: "Controls", style: .plain, target: self, action: #selector(toggleControls)), UIBarButtonItem(title: "Audio", style: .plain, target: self, action: #selector(toggleAudio)), UIBarButtonItem(title: "Stats", style: .plain, target: self, action: #selector(toggleStats))]
        let keyboardItem=UIBarButtonItem(title:"Keyboard",style:.plain,target:self,action:#selector(toggleKeyboard));keyboardItem.isEnabled=false;keyboardButton=keyboardItem
        navigationItem.rightBarButtonItems?.append(keyboardItem)
        streamKeyboard.frame=CGRect(x:0,y:0,width:1,height:1);streamKeyboard.isUserInteractionEnabled=true;view.addSubview(streamKeyboard)
        streamKeyboard.onText={[weak self] text in self?.sendKeyboard(LegacyRemoteKeyboard.events(text))}
        streamKeyboard.onKey={[weak self] key in self?.sendKeyboard(LegacyRemoteKeyboard.tap(key))}
        streamKeyboard.onHide={[weak self] in self?.keyboardButton?.title="Keyboard"}
        video.isUserInteractionEnabled=true
        video.addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(tapVideo(_:))))
        NotificationCenter.default.addObserver(self, selector: #selector(releaseControls), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self,selector:#selector(hideKeyboard),name:UIApplication.willResignActiveNotification,object:nil)
        padTimer = Timer.scheduledTimer(withTimeInterval: 1.0/60.0, repeats: true) { [weak self] _ in self?.tickPad() }
        if let t=padTimer { RunLoop.main.add(t,forMode:.common) }
        monitor = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.checkMedia() }
        if let t=monitor { RunLoop.main.add(t,forMode:.common) }
        api.start(game, variant: variant, profile: profile, isCancelled: { [weak self] in self?.closed ?? true }) { result in
            if self.closed { if case .success(let value) = result { self.api.stop(value.id) { _ in } }; return }
            self.handle(result)
        }
    }
    private func handle(_ result: Result<CloudAllocation, Error>) {
        guard !closed else { return }
        do {
            let value = try result.get(); allocation = value; pollPolicy.reset()
            if value.adsRequired { fail("This session requires provider advertisements. Ad playback is not supported in this build. Use the official client."); return }
            if let route = value.route, value.ready {
                if route.requiresNativeTransport { connectNative(value, route: route); return }
                connect(value, route: route); return
            }
            guard SessionPollingPolicy.waiting(value.status) else { fail("Provider ended the session (status \(value.status))."); return }
            status.text = value.queuePosition.map { "NVIDIA queue position: \($0)" } ?? "Waiting for cloud allocation (status \(value.status))…"
            schedulePoll(id: value.id, delay: SessionPollingPolicy.interval)
        } catch {
            // Initial POST errors have no allocation and must never be retried here.
            if let id = allocation?.id, let delay = pollPolicy.retryDelay(for: error) {
                status.text = "Temporary queue connection issue. Retrying in \(Int(delay))s (\(pollPolicy.failures)/\(SessionPollingPolicy.maxFailures))…"
                schedulePoll(id: id, delay: delay)
            } else { fail(error.localizedDescription) }
        }
    }
    private func schedulePoll(id: String, delay: TimeInterval) {
        pollWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.closed else { return }
            self.api.poll(id) { [weak self] in self?.handle($0) }
        }
        pollWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    private func connectNative(_ value: CloudAllocation, route: SessionConnectionPolicy.Route) {
        status.text = "Native NVST seat allocated. Preparing media…"
        let runtime=LegacyNvstRuntime(endpoint:route.url,id:value.id,profile:profile,progress:{[weak self] message in DispatchQueue.main.async{guard let self=self,!self.closed else{return};self.status.text=message}},frame:{[weak video=self.video,weak probe=self.probe] frame in video?.renderFrame(frame);probe?.renderFrame(frame)},ready:{[weak self] in DispatchQueue.main.async{guard let self=self,!self.closed else{return};self.connected=true;self.mediaStarted=Date();self.status.text="NVST control ready; waiting for decoded video…"}},audio:{[weak self] message in DispatchQueue.main.async{self?.audioStatus=message}},input:{[weak self] ready in DispatchQueue.main.async{self?.nativeInputReady=ready}},health:{[weak self] message in DispatchQueue.main.async{self?.nativeHealth=message}},failure:{[weak self] message in DispatchQueue.main.async{self?.fail(message)}})
        nvstRuntime=runtime;runtime.start()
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
                self.send(SessionConnectionPolicy.peerInfo(ack:self.nextAck(), peerID:self.peerID, peerName:self.peerName, width:self.profile.width, height:self.profile.height, appVersion:"0.6.2"))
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
        if let ack = SessionConnectionPolicy.integer(obj["ackid"]), SessionConnectionPolicy.integer((obj["peer_info"] as? [String:Any])?["id"]) != peerID { send(["ack":ack]) }
        if obj["error"] != nil && !(obj["error"] is NSNull) { fail("Server rejected signaling."); return }
        if let hb = SessionConnectionPolicy.integer(obj["hb"]), hb != 0 { send(["hb":1]); return }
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
        RTCInitializeSSL()
        let device = LegacyAudioDevice { [weak self] message in DispatchQueue.main.async { guard let self=self,!self.closed else{return}; self.audioStatus=message } }; audioDevice=device
        let f = RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCVideoDecoderFactoryH264(), audioDevice: device); factory = f
        encoder.version = NativeStreamSDP.parseInputProtocolVersion(from:sdp); partialPad = (NativeStreamSDP.parsePartiallyReliableGamepadMask(from:sdp) & 1) != 0
        let c = RTCConfiguration(); c.sdpSemantics = .unifiedPlan; c.bundlePolicy = .maxBundle; c.rtcpMuxPolicy = .require
        let entries = (allocation.data["iceServerConfiguration"] as? [String:Any])?["iceServers"] as? [[String:Any]] ?? []
        c.iceServers = entries.compactMap { e in let urls = e["urls"] as? [String] ?? (e["urls"] as? String).map{[$0]} ?? []; return urls.isEmpty ? nil : RTCIceServer(urlStrings: urls, username: e["username"] as? String, credential: e["credential"] as? String) }
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let p = f.peerConnection(with: c, constraints: constraints, delegate: self) else { fail("Unable to create WebRTC peer."); return }; peer = p
        let reliable = RTCDataChannelConfiguration(); reliable.isOrdered = true
        let partial = RTCDataChannelConfiguration(); partial.isOrdered = false; partial.maxPacketLifeTime = Int32(NativeStreamSDP.parsePartialReliableThresholdMs(from: sdp))
        let stats = RTCDataChannelConfiguration(); stats.isOrdered = false; stats.maxRetransmits = 0
        channels = [p.dataChannel(forLabel: "stats_channel", configuration: stats), p.dataChannel(forLabel: "input_channel_v1", configuration: reliable), p.dataChannel(forLabel: "input_channel_partially_reliable", configuration: partial)].compactMap{$0}
        channels.forEach { $0.delegate = self }; let media = SessionConnectionPolicy.mediaEndpoint(session: allocation.data)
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
                    self.sendPeer(["type":"answer","sdp":local,"nvstSdp":nvst]); self.answerSent = true; self.mediaStarted = Date(); self.pendingLocal.forEach { self.sendCandidate($0) }; self.pendingLocal.removeAll(); self.status.text = "Waiting for cloud video…"
                }}
            }}
        }}
    }
    private func sendCandidate(_ c: RTCIceCandidate) { sendPeer(["candidate":c.sdp,"sdpMid":c.sdpMid ?? "","sdpMLineIndex":Int(c.sdpMLineIndex)]) }
    private func attach(_ t: RTCVideoTrack?) { guard let t = t, !closed, track !== t else { return }; track?.remove(video); track?.remove(probe); track = t; t.isEnabled = true; t.add(video); t.add(probe) }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) { DispatchQueue.main.async { [weak self] in self?.attach(stream.videoTracks.first); self?.attachMedia(stream.audioTracks.first) } }
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) { DispatchQueue.main.async { [weak self] in guard let self = self, !self.closed else { return }; if newState == .connected || newState == .completed { self.connected = true; self.status.text = "ICE connected • waiting for decoded video…" } else if newState == .failed { self.fail("ICE media connection failed.") } } }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) { DispatchQueue.main.async { [weak self] in guard let self = self, !self.closed else { return }; if self.answerSent { self.sendCandidate(candidate) } else { self.pendingLocal.append(candidate) } } }
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) { DispatchQueue.main.async { [weak self] in guard let self = self, !self.closed else { return }; self.channels.append(dataChannel); dataChannel.delegate = self; self.primeInput() } }
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd receiver: RTCRtpReceiver, streams: [RTCMediaStream]) { DispatchQueue.main.async { [weak self] in self?.attachMedia(receiver.track) } }
    func peerConnection(_ peerConnection: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) { DispatchQueue.main.async { [weak self] in self?.attachMedia(transceiver.receiver.track) } }
    private func attachMedia(_ track: RTCMediaStreamTrack?) {
        guard !closed else{return}; if let v=track as? RTCVideoTrack { attach(v) }; if let a=track as? RTCAudioTrack { audioTrack=a; a.isEnabled = !muted }
    }
    private func sendInput(_ data:Data, on channel:RTCDataChannel?) -> Bool { guard !closed, let c=channel,c.readyState == .open,c.bufferedAmount < 4096 else{return false}; return c.sendData(RTCDataBuffer(data:data,isBinary:true)) }
    private func primeInput() { guard reliable != nil,!inputPrimed else{return}; inputPrimed=sendInput(encoder.heartbeat(),on:reliable); sendPad(connected:controlsVisible) }
    private func sendPad(connected:Bool=true) {
        guard !closed else{return}
        if let runtime=nvstRuntime {runtime.updatePad(padState,connected:connected);return}
        guard inputPrimed else{return}
        let c = partialPad ? partial : reliable
        guard c != nil else{return}; _=sendInput(encoder.packet(connected ? padState : LegacyPadState(),connected:connected,partial:partialPad),on:c)
    }
    private func tickPad() {
        guard !closed else{return}; if nvstRuntime != nil {sendPad(connected:controlsVisible);return}; primeInput(); guard inputPrimed else{return}
        let now=Date(); if now.timeIntervalSince(lastPadRefresh)>=1 { _=sendInput(encoder.heartbeat(),on:reliable); lastPadRefresh=now }
        // State snapshots refresh held buttons and repair lost partial packets, including releases.
        sendPad(connected:controlsVisible)
    }
    func dataChannelDidChangeState(_ dataChannel:RTCDataChannel) { DispatchQueue.main.async { [weak self] in guard let self=self,!self.closed else{return}; if dataChannel.label == "input_channel_v1",dataChannel.readyState != .open { self.inputPrimed=false; self.pad.reset() }; self.primeInput() } }
    func dataChannel(_ dataChannel:RTCDataChannel,didReceiveMessageWith buffer:RTCDataBuffer) { DispatchQueue.main.async { [weak self] in guard let self=self,!self.closed,buffer.isBinary,dataChannel.label == "input_channel_v1" else{return}; if self.encoder.handshake(buffer.data) { self.inputPrimed=false; self.primeInput() } } }
    private func sendKeyboard(_ events:[LegacyRemoteKeyboard.Event]) {
        guard !closed, !events.isEmpty else{return}
        if let runtime=nvstRuntime { if nativeInputReady {runtime.sendRemoteEvents(events)};return }
        guard inputPrimed else{return}
        for event in events {
            let stamp=UInt64(ProcessInfo.processInfo.systemUptime*1_000_000)
            _=sendInput(LegacyRemoteKeyboard.web(event,version:encoder.version,timestamp:stamp),on:reliable)
        }
    }
    @objc private func hideKeyboard(){ _=streamKeyboard.resignFirstResponder();keyboardButton?.title="Keyboard" }
    @objc private func toggleKeyboard(){
        guard !closed, nvstRuntime != nil ? nativeInputReady : inputPrimed else{return}
        if streamKeyboard.isFirstResponder {hideKeyboard();return}
        // Release held controller buttons before the keyboard takes focus.
        releaseControls()
        if streamKeyboard.becomeFirstResponder(){keyboardButton?.title="Hide keys"}
    }
    @objc private func tapVideo(_ recognizer:UITapGestureRecognizer){
        guard !closed,!controlsVisible,nativeInputReady,let runtime=nvstRuntime else{return}
        let (count,w,h)=probe.snapshot();guard count>0,w>0,h>0 else{return}
        let rect=AVMakeRect(aspectRatio:CGSize(width:CGFloat(w),height:CGFloat(h)),insideRect:video.bounds)
        let point=recognizer.location(in:video);guard rect.width>=1,rect.height>=1,rect.contains(point) else{return}
        let width=UInt16(clamping:Int(rect.width.rounded())),height=UInt16(clamping:Int(rect.height.rounded()))
        let x=UInt16(clamping:Int((point.x-rect.minX)/rect.width*CGFloat(max(0,Int(width)-1))))
        let y=UInt16(clamping:Int((point.y-rect.minY)/rect.height*CGFloat(max(0,Int(height)-1))))
        runtime.clickRemote(x:x,y:y,width:width,height:height)
    }
    @objc private func releaseControls() { pad.reset(); padState=LegacyPadState(); sendPad(connected:controlsVisible) }
    @objc private func toggleControls() { controlsVisible.toggle(); releaseControls(); sendPad(connected:controlsVisible); pad.isHidden = !controlsVisible || probe.snapshot().0 == 0 }
    @objc private func toggleAudio() { muted.toggle(); nvstRuntime?.setMuted(muted); audioTrack?.isEnabled = !muted; navigationItem.rightBarButtonItems?[2].title = muted ? "Muted" : "Audio" }
    @objc private func toggleStats() { showStats.toggle(); checkMedia() }
    private func checkMedia() {
        guard !closed else{return}; let (count,w,h)=probe.snapshot(); let now=Date(); let interval=max(0.01,now.timeIntervalSince(lastFrameTime)); let fps=Double(max(0,count-lastFrameCount))/interval
        if count != lastFrameCount { lastFrameArrival=now }; if interval>=0.8 { lastFrameCount=count; lastFrameTime=now }
        guard mediaStarted != nil else{return}
        let inputReady = nvstRuntime != nil ? nativeInputReady : inputPrimed && (!partialPad || partial != nil)
        keyboardButton?.isEnabled = nvstRuntime != nil ? nativeInputReady : inputPrimed
        if count>0 { pad.isHidden = !controlsVisible; status.isHidden = !showStats && inputReady && now.timeIntervalSince(lastFrameArrival)<5; status.text = "Decoded \(w)×\(h) • ~\(Int(fps.rounded())) FPS • input \(inputReady ? "ready" : "waiting")\n\(muted ? "Muted" : audioStatus)"; if now.timeIntervalSince(lastFrameArrival)>=5 { status.text = (status.text ?? "") + "\nNo new video frames for 5s" } }
        else if nvstRuntime != nil {status.isHidden=false;status.text="NVST control ready • waiting for video\n\(nativeHealth)\n\(audioStatus)"}
        else { status.isHidden=false; status.text = "\(connected ? "ICE connected" : "Negotiating ICE") • no decoded frames\nVideo track: \(track == nil ? "waiting" : "received") • Audio track: \(audioTrack == nil ? "waiting" : "received")\n\(audioStatus)"; if now.timeIntervalSince(mediaStarted ?? now)>60 { status.text = (status.text ?? "") + "\nNo video after 60s. End and try Balanced." } }
    }
    private func fail(_ message: String) {
        guard !closed else { return }; status.isHidden = false; status.text = message; cleanup()
        navigationItem.rightBarButtonItems = [UIBarButtonItem(title: "End", style: .done, target: self, action: #selector(end)), UIBarButtonItem(title: "Copy error", style: .plain, target: self, action: #selector(copyError))]
    }
    @objc private func copyError() { UIPasteboard.general.string = status.text }
    private func cleanup() { guard !closed else { return }; hideKeyboard(); releaseControls(); sendPad(connected:false); closed = true; nvstRuntime?.cancel(); nvstRuntime = nil; pollWork?.cancel(); pollWork = nil; pad.isHidden=true; padTimer?.invalidate(); monitor?.invalidate(); NotificationCenter.default.removeObserver(self); UIApplication.shared.isIdleTimerDisabled=false; heartbeat?.invalidate(); socket?.delegate = nil; socket?.disconnect(); track?.remove(video); track?.remove(probe); audioTrack?.isEnabled=false; channels.forEach{$0.delegate=nil; $0.close()}; peer?.close(); peer=nil; factory=nil; audioDevice=nil; channels.removeAll(); if let id = allocation?.id { api.stop(id) { [weak self] result in if case .failure = result { self?.status.text = (self?.status.text ?? "") + "\nCould not end remote session; check the official client." } } } }
    @objc private func end() { cleanup(); navigationController?.popViewController(animated: true) }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); if isMovingFromParent { cleanup() } }
}
