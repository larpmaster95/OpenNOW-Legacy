import UIKit
import WebRTC

private final class LabNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

/// Standard WebRTC peer, independent of the NVIDIA account and signaling stack.
final class LiveRTCLabController: UIViewController, RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    private let video = RTCMTLVideoView(frame: .zero), pad = TouchGamepad(frame: .zero), probe = VideoFrameProbe(), status = UILabel()
    private let encoder = LegacyPadEncoder()
    private var factory: RTCPeerConnectionFactory?, peer: RTCPeerConnection?, audioDevice: LegacyAudioDevice?, videoTrack: RTCVideoTrack?, audioTrack: RTCAudioTrack?, channel: RTCDataChannel?
    private var endpoint: RTCLabEndpoint?, session: URLSession?, timer: Timer?, stopped = false, answerSent = false, localReady = false, ice = false, muted = false
    private var audioStatus = "Waiting for audio", stage = "Enter PC address and code", sent = 0, echoed = 0, lastFrames = 0, state = LegacyPadState()
    private var expectedEchoes = [Data]()
    private var previousIdle = false, lastFrameTime = Date(), fps = 0
    override func viewDidLoad() {
        super.viewDidLoad(); title = "Live WebRTC lab"; navigationItem.largeTitleDisplayMode = .never; view.backgroundColor = .black
        video.videoContentMode = .scaleAspectFit; status.textColor = .white; status.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular); status.numberOfLines = 0; status.textAlignment = .center
        for v in [video as UIView, pad as UIView, status as UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([video.topAnchor.constraint(equalTo:safe.topAnchor),video.leadingAnchor.constraint(equalTo:safe.leadingAnchor),video.trailingAnchor.constraint(equalTo:safe.trailingAnchor),video.bottomAnchor.constraint(equalTo:status.topAnchor,constant:-4),pad.topAnchor.constraint(equalTo:video.topAnchor),pad.bottomAnchor.constraint(equalTo:video.bottomAnchor),pad.leadingAnchor.constraint(equalTo:video.leadingAnchor),pad.trailingAnchor.constraint(equalTo:video.trailingAnchor),status.leadingAnchor.constraint(equalTo:safe.leadingAnchor,constant:6),status.trailingAnchor.constraint(equalTo:safe.trailingAnchor,constant:-6),status.bottomAnchor.constraint(equalTo:safe.bottomAnchor,constant:-4),status.heightAnchor.constraint(equalToConstant:112)])
        navigationItem.rightBarButtonItems = [UIBarButtonItem(title:"End",style:.done,target:self,action:#selector(end)),UIBarButtonItem(title:"Mute",style:.plain,target:self,action:#selector(toggleMute))]
        pad.onChange = { [weak self] s in self?.state = s; self?.sendPad() }
        NotificationCenter.default.addObserver(self,selector:#selector(releasePad),name:UIApplication.willResignActiveNotification,object:nil)
        previousIdle=UIApplication.shared.isIdleTimerDisabled; UIApplication.shared.isIdleTimerDisabled=true; update()
    }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); if endpoint == nil && !stopped { prompt() } }
    private func prompt() {
        let a=UIAlertController(title:"Connect to PC",message:"Start tools/rtc-lab/server.py on your PC, open its local page and press Start test. Both devices must be on the same trusted LAN.",preferredStyle:.alert)
        a.addTextField { $0.placeholder="PC IPv4:8765"; $0.keyboardType = .numbersAndPunctuation; $0.autocorrectionType = .no; $0.autocapitalizationType = .none }
        a.addTextField { $0.placeholder="16-character pairing code"; $0.autocorrectionType = .no; $0.autocapitalizationType = .none }
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel) { [weak self] _ in self?.end() })
        a.addAction(UIAlertAction(title:"Connect",style:.default) { [weak self, weak a] _ in
            guard let self=self, let fields=a?.textFields else{return}
            guard let e=RTCLabEndpoint(address:fields.first?.text ?? "",code:fields.last?.text ?? "") else { self.stage="Invalid private IPv4 address or pairing code"; self.update(); DispatchQueue.main.asyncAfter(deadline:.now()+0.25){ [weak self] in self?.prompt() }; return }
            self.start(e)
        }); present(a,animated:true)
    }
    private func start(_ e: RTCLabEndpoint) {
        endpoint=e; stage="Fetching local offer"; update()
        let config=URLSessionConfiguration.ephemeral; config.urlCache=nil; config.httpShouldSetCookies=false; config.requestCachePolicy = .reloadIgnoringLocalCacheData; config.connectionProxyDictionary=[:]
        session=URLSession(configuration:config,delegate:LabNoRedirect(),delegateQueue:nil)
        guard let request=e.request() else { fail("Invalid offer request"); return }
        perform(request) { [weak self] data in guard let self=self else{return}; guard let offer=RTCLabEndpoint.offer(data) else { self.fail("Invalid local SDP offer");return }; self.negotiate(offer) }
        timer=Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in self?.update() }; if let t=timer { RunLoop.main.add(t,forMode:.common) }
        DispatchQueue.main.asyncAfter(deadline:.now()+40) { [weak self] in guard let self=self,!self.stopped,self.probe.snapshot().0==0 else{return}; self.stage="No decoded frame after 40s; check ICE / codec / PC firewall"; self.update() }
    }
    private func perform(_ request:URLRequest, completion:@escaping(Data)->Void) {
        session?.dataTask(with:request) { [weak self] data,response,error in DispatchQueue.main.async {
            guard let self=self,!self.stopped else{return}
            if let error=error { self.fail("LAN HTTP: \(error.localizedDescription)");return }
            guard let r=response as? HTTPURLResponse,r.statusCode==200,let d=data else { let code=(response as? HTTPURLResponse)?.statusCode ?? 0; self.fail("LAN HTTP \(code) — check PC Start test / pairing code");return }
            completion(d)
        }}.resume()
    }
    private func negotiate(_ offer:String) {
        stage="Negotiating H.264 / Opus"; update()
        let device=LegacyAudioDevice { [weak self] text in DispatchQueue.main.async { guard let self=self,!self.stopped else{return};self.audioStatus=text;self.update() } }; audioDevice=device
        let f=RTCPeerConnectionFactory(encoderFactory:RTCDefaultVideoEncoderFactory(),decoderFactory:RTCVideoDecoderFactoryH264(),audioDevice:device); factory=f
        let c=RTCConfiguration(); c.sdpSemantics = .unifiedPlan; c.bundlePolicy = .maxBundle; c.rtcpMuxPolicy = .require; c.iceServers=[]
        let constraints=RTCMediaConstraints(mandatoryConstraints:nil,optionalConstraints:nil)
        guard let p=f.peerConnection(with:c,constraints:constraints,delegate:self) else { fail("Native peer creation failed");return }; peer=p
        p.setRemoteDescription(RTCSessionDescription(type:.offer,sdp:offer)) { [weak self] error in DispatchQueue.main.async {
            guard let self=self,!self.stopped else{return}; if let error=error { self.fail("Remote SDP: \(error.localizedDescription)");return }
            p.answer(for:constraints) { [weak self] answer,error in DispatchQueue.main.async {
                guard let self=self,!self.stopped else{return}; guard let answer=answer,error==nil else { self.fail("Native SDP answer failed");return }
                guard NativeStreamSDP.negotiatesCodec(answer.sdp,codec:.h264),answer.sdp.lowercased().contains("opus/48000") else { self.fail("H.264 / Opus not negotiated");return }
                p.setLocalDescription(answer) { [weak self] error in DispatchQueue.main.async {
                    guard let self=self,!self.stopped else{return}; if let error=error { self.fail("Local SDP: \(error.localizedDescription)");return }; self.localReady=true;self.stage="Gathering LAN ICE";self.update();self.submitAnswer()
                }}
            }}
        }}
    }
    private func submitAnswer() {
        guard !stopped,!answerSent,localReady,let p=peer,p.iceGatheringState == .complete,let s=p.localDescription?.sdp,let request=endpoint?.request(answer:s) else{return}
        answerSent=true;perform(request) { [weak self] _ in self?.stage="Answer sent; awaiting ICE";self?.update() }
    }
    private func attach(_ t:RTCMediaStreamTrack?) {
        guard !stopped else{return}; if let v=t as? RTCVideoTrack,videoTrack !== v { videoTrack?.remove(video);videoTrack?.remove(probe);videoTrack=v;v.isEnabled=true;v.add(video);v.add(probe) }
        if let a=t as? RTCAudioTrack { audioTrack=a;a.isEnabled = !muted }
    }
    func peerConnection(_ peerConnection:RTCPeerConnection,didChange stateChanged:RTCSignalingState) {}
    func peerConnection(_ peerConnection:RTCPeerConnection,didAdd stream:RTCMediaStream) { DispatchQueue.main.async { [weak self] in self?.attach(stream.videoTracks.first);self?.attach(stream.audioTracks.first) } }
    func peerConnection(_ peerConnection:RTCPeerConnection,didRemove stream:RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection:RTCPeerConnection) {}
    func peerConnection(_ peerConnection:RTCPeerConnection,didChange newState:RTCIceConnectionState) { DispatchQueue.main.async { [weak self] in guard let self=self,!self.stopped else{return}; self.ice=newState == .connected || newState == .completed; if self.ice {self.stage="ICE connected"} else if newState == .failed {self.fail("ICE failed — check LAN isolation / firewall");return} else if newState == .disconnected {self.stage="ICE disconnected"};self.update() } }
    func peerConnection(_ peerConnection:RTCPeerConnection,didChange newState:RTCIceGatheringState) { DispatchQueue.main.async { [weak self] in self?.submitAnswer() } }
    func peerConnection(_ peerConnection:RTCPeerConnection,didGenerate candidate:RTCIceCandidate) {}
    func peerConnection(_ peerConnection:RTCPeerConnection,didRemove candidates:[RTCIceCandidate]) {}
    func peerConnection(_ peerConnection:RTCPeerConnection,didOpen dataChannel:RTCDataChannel) { DispatchQueue.main.async { [weak self] in guard let self=self,!self.stopped,dataChannel.label=="legacy-lab" else{return};self.channel=dataChannel;dataChannel.delegate=self;self.sendPad();self.update() } }
    func peerConnection(_ peerConnection:RTCPeerConnection,didAdd receiver:RTCRtpReceiver,streams:[RTCMediaStream]) { DispatchQueue.main.async { [weak self] in self?.attach(receiver.track) } }
    func peerConnection(_ peerConnection:RTCPeerConnection,didStartReceivingOn transceiver:RTCRtpTransceiver) { DispatchQueue.main.async { [weak self] in self?.attach(transceiver.receiver.track) } }
    func dataChannelDidChangeState(_ dataChannel:RTCDataChannel) { DispatchQueue.main.async { [weak self] in self?.sendPad();self?.update() } }
    func dataChannel(_ dataChannel:RTCDataChannel,didReceiveMessageWith buffer:RTCDataBuffer) { DispatchQueue.main.async { [weak self] in guard let self=self,!self.stopped,buffer.isBinary else{return};if let index=self.expectedEchoes.firstIndex(of:buffer.data){ self.expectedEchoes.remove(at:index);self.echoed+=1 };self.update() } }
    private func sendPad() { guard !stopped,let c=channel,c.readyState == .open,c.bufferedAmount<4096 else{return};let data=encoder.packet(state,partial:false);if c.sendData(RTCDataBuffer(data:data,isBinary:true)){sent+=1;expectedEchoes.append(data);if expectedEchoes.count>128{expectedEchoes.removeFirst()}} }
    @objc private func releasePad(){pad.reset();state=LegacyPadState();sendPad()}
    @objc private func toggleMute(){muted.toggle();audioTrack?.isEnabled = !muted;navigationItem.rightBarButtonItems?.last?.title=muted ? "Unmute":"Mute";update()}
    private func update(){let (n,w,h)=probe.snapshot();let now=Date(),dt=now.timeIntervalSince(lastFrameTime);if dt>=1 {fps=Int(Double(max(0,n-lastFrames))/dt);lastFrames=n;lastFrameTime=now};status.text="\(stage) • \(ice ? "ICE OK":"ICE pending")\nVideo: \(n>0 ? "\(w)×\(h) / \(fps) FPS / \(n) frames":"no decoded frames")\nAudio: \(muted ? "muted":audioStatus)\nAudio track: \(audioTrack == nil ? "waiting":"received; listen for tone")\nController: \(sent) sent / \(echoed) echoed"}
    private func fail(_ message:String){stage=message;cleanup();update()}
    @objc private func end(){cleanup();navigationController?.popViewController(animated:true)}
    private func cleanup(){guard !stopped else{return};releasePad();stopped=true;timer?.invalidate();timer=nil;session?.invalidateAndCancel();session=nil;channel?.delegate=nil;channel?.close();channel=nil;videoTrack?.remove(video);videoTrack?.remove(probe);videoTrack=nil;audioTrack=nil;peer?.delegate=nil;peer?.close();peer=nil;factory=nil;audioDevice=nil;UIApplication.shared.isIdleTimerDisabled=previousIdle;NotificationCenter.default.removeObserver(self)}
    override func viewWillDisappear(_ animated:Bool){super.viewWillDisappear(animated);if isMovingFromParent || navigationController?.isBeingDismissed == true {cleanup()}}
    deinit { NotificationCenter.default.removeObserver(self) }
}
