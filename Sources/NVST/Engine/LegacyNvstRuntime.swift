import Darwin
import Foundation
import CoreMedia
import CoreVideo
import WebRTC

// The upstream NativeStreamNVST transport's H264/stereo subset. Control ownership lives
// on a serial worker instead of an actor. Media callbacks use the upstream bounded queues.
final class LegacyNvstRuntime: @unchecked Sendable {
    private let worker=DispatchQueue(label:"legacy.nvst.runtime",qos:.userInitiated)
    private let lock=NSLock(), clock=NvstSessionClock(), feedback=NvstFeedbackSender()
    private var cancelled=false, latestPad=LegacyPadState(), padConnected=true, mute=false
    private var control: NvstRtspSession?, reserver:NvstLocalBundleReserver?, receiver:NvstMjolnirReceiver?, bundle:NvstNativeBundle?, decoder:NvstVideoToolboxDecoder?, pipeline:NvstVideoPipeline?
    private var timer:DispatchSourceTimer?, activated=false, sequence:UInt16=0, bitmap=NvstGamepadPacket.connectedBitmap
    private var generation:UInt64=0, lastPing=Date.distantPast,lastKeyframe=Date.distantPast,lastQos=Date.distantPast
    private var qosSequence:UInt32=0,lastQosBytes:UInt64=0,lastDelay:UInt32=0,lastAudio=Date.distantPast
    private var startedAt=Date(),lastFrameAt=Date(), gotFrame=false
    private var deliveredFrames: UInt64=0
    private var playOutcome="not reached"
    private var negotiatedRoute: String = "not reached"
    private var prePlayReadiness = "not reached"
    private let endpoint:String,id:String,profile:StreamVideoProfile
    private let onProgress:(String)->Void,onFrame:(RTCVideoFrame)->Void,onReady:()->Void,onAudio:(String)->Void,onInput:(Bool)->Void,onHealth:(String)->Void,onError:(String)->Void
    init(endpoint:String,id:String,profile:StreamVideoProfile,progress:@escaping(String)->Void,frame:@escaping(RTCVideoFrame)->Void,ready:@escaping()->Void,audio:@escaping(String)->Void,input:@escaping(Bool)->Void,health:@escaping(String)->Void,failure:@escaping(String)->Void){
        self.endpoint=endpoint;self.id=id;self.profile=profile;onProgress=progress;onFrame=frame;onReady=ready;onAudio=audio;onInput=input;onHealth=health;onError=failure
    }
    private var stopped:Bool{lock.lock();defer{lock.unlock()};return cancelled}
    func start(){worker.async{[weak self] in self?.run()}}
    private func run(){
        guard !stopped else{return};clock.start()
        let reservation=NvstLocalBundleReserver(bundleProvider:{[weak self] handoff,_ in self?.prepareBundle(handoff)})
        reserver=reservation
        let request=NvstRtspNegotiationInput(sessionID:id,rtspsEndpoints:[endpoint],resolution:"\(profile.width)x\(profile.height)",fps:profile.fps,codec:"H264",bitrateKbps:profile.maxBitrateKbps,maximumBitrateKbps:profile.maxBitrateKbps,colorQuality:"8bit_420",hdrEnabled:false,audioChannelCount:2,rtcpOnSctp:true,disablesOwdCongestionControl:false,vsyncMode:.adaptive,announceOverrides:[("x-nv-vqos[0].dfc.enable","0")])
        do{
            let negotiated=try NvstRtspNegotiator(reserver:reservation,isCancelled:{[weak self] in self?.stopped ?? true},onProgress:{[weak self] stage in self?.onProgress("NVST: \(stage.rawValue)…")}).negotiate(request,onVideoReady:{[weak self] handoff in
                guard let self=self,!self.stopped else{throw LegacyNvstCancelled()};try self.startVideo(handoff)
            },onAnnounceReady:{[weak self] _ in
                guard let self=self,!self.stopped else{throw LegacyNvstCancelled()}
                self.receiver?.beginHolePunch()
                self.prePlayReadiness = "waiting"
                self.onProgress("NVST: authenticating media transport before PLAY…")
                let ready = NvstVideoStartupPolicy.waitForReady(cancelled: { self.stopped }, ready: {
                    NvstVideoStartupPolicy.ready(dtls: self.bundle?.isDTLSReady ?? false, authenticatedVideo: self.receiver?.stats.authenticatedPackets ?? 0)
                })
                guard !self.stopped else { throw LegacyNvstCancelled() }
                guard ready else { self.prePlayReadiness = "timeout"; throw LegacyNvstRuntimeError.transportReadinessTimeout }
                self.prePlayReadiness = self.bundle?.isDTLSReady == true ? "authenticated DTLS" : "authenticated video"
            })
            control=negotiated
            playOutcome=negotiated.steps.contains("play") ? "PLAY 200" : negotiated.steps.contains("play-455") ? "PLAY 455 (ANNOUNCE-only)" : "PLAY skipped by seat"
            guard !stopped else{shutdown();return}
            startedAt=Date();lock.legacyWithLock { lastFrameAt=Date() };onReady();startTimer()
        }catch{
            // Do not echo raw SDP, credentials, or provider response bodies to UI.
            let message:String
            if let e=error as? NvstRtspNegotiationError, case .requestFailed(let method,let code,_) = e { message="Native RTSP \(method) rejected (\(code))." }
            else if error is LegacyNvstRuntimeError {message=error.localizedDescription}
            else if error is NvstRtspNegotiationError {message="Native RTSP negotiation failed: \(String(describing:type(of:error)))."}
            else {message="Native NVST preparation failed (\(String(describing:type(of:error))))."}
            fail(message)
        }
    }
    private func startVideo(_ handoff:NVSTVideoHandoff)throws{
        guard handoff.codec == .h264 else{throw LegacyNvstRuntimeError.unsupportedCodec}
        negotiatedRoute = "dedicated video; offered unified=\(handoff.unifiedSocketOffered) offered bundle video=\(handoff.nativeBundleVideoOffered) official=\(handoff.officialCloudPath) SETUP empty transport=\(handoff.emptySetupTransport) local video port=\(handoff.clientUDPPort) peer primary port=\(handoff.videoPeerPort) offered port count=\(handoff.effectiveVideoPeerPunchPorts.count) ping version=\(handoff.pingVersion.map(String.init) ?? "unknown") ping payload bytes=\(handoff.pingPayload.utf8.count) video/bundle identities distinct=\(handoff.iceCredentials.map { $0.remoteUsernameFragment != handoff.pingPayload } ?? false)"
        generation &+= 1;let g=generation
        feedback.stop();receiver?.stop();pipeline?.stop();decoder?.invalidate();bundle?.close();bundle=nil;activated=false
        let decoder=NvstVideoToolboxDecoder();self.decoder=decoder
        decoder.onPixelBuffer={[weak self] buffer,time,_ in
            guard let self=self,!self.stopped else{return}
            let seconds=CMTimeGetSeconds(time);guard seconds.isFinite else{return}
            let frame=RTCVideoFrame(buffer:RTCCVPixelBuffer(pixelBuffer:buffer),rotation:._0,timeStampNs:Int64(seconds*1_000_000_000))
            frame.timeStamp=Int32(truncatingIfNeeded:CMTimeConvertScale(time,timescale:90000,method:.default).value)
            self.onFrame(frame)
            self.lock.lock();self.gotFrame=true;self.deliveredFrames &+= 1;self.lastFrameAt=Date();self.lock.unlock()
        }
        let pipeline=NvstVideoPipeline(decoder:decoder,clock:clock,frameTimeMicroseconds:UInt32(1_000_000/max(1,profile.fps)),displayVsyncMicroseconds:16667,logger:nil,mediaSink:nil,onKeyframeNeeded:{[weak self] in self?.enqueue(g){$0.requestKeyframe()}},onFatalDecodeError:{[weak self] _ in self?.enqueue(g){$0.fail("Native H.264 decoding failed repeatedly.")}})
        self.pipeline=pipeline
        let fd=reserver?.takeMjolnirDescriptor() ?? -1
        guard fd>=0 else{throw LegacyNvstRuntimeError.bundlePreparation}
        let receiver: NvstMjolnirReceiver
        do {receiver=try NvstMjolnirReceiver(handoff:handoff,sendsReceiverReports:false,existingDescriptor:fd)} catch {Darwin.close(fd);throw error}
        self.receiver=receiver
        receiver.onAccessUnit={unit in pipeline.submit(unit)}
        receiver.onRecoveryNeeded={[weak self] _ in self?.enqueue(g){$0.requestKeyframe()}}
        feedback.setReportProvider{[weak receiver] in receiver?.receiverReportBlock()}
        try receiver.start()
    }
    private func enqueue(_ g:UInt64,_ action:@escaping(LegacyNvstRuntime)->Void){worker.async{[weak self] in guard let self=self,!self.stopped,self.generation==g else{return};action(self)}}
    private func prepareBundle(_ handoff:NVSTVideoHandoff)->NvstBundleReservation?{
        guard !stopped,let fingerprint=handoff.iceCredentials?.remoteDTLSFingerprint else{return nil}
        let cleaned=fingerprint.replacingOccurrences(of:":",with:"")
        guard cleaned.count==64,cleaned.allSatisfy({$0.isHexDigit}) else{return nil}
        do{
            let native=NvstNativeBundle(handoff:handoff,identity:try NvstDtlsIdentity(),logger:nil);bundle=native;let g=generation
            feedback.configure(channelWriter:{[weak native] data in _=native?.sendFeedback(data)},senderSSRC:NvstVideoReceiver.clientSSRC,mediaSSRC:0)
            native.onControlChannelOpen={[weak self] in self?.enqueue(g){ s in _=s.bundle?.sendControl(.windowStateChange());_=s.bundle?.sendControl(.systemStateChange());s.requestKeyframe() }}
            native.onFeedbackChannelOpen={[weak self] in self?.enqueue(g){ s in
                if let ssrc=s.receiver?.stats.boundSSRC { s.feedback.updateMediaSSRC(ssrc) }
                s.feedback.start();s.requestKeyframe()
            }}
            native.onInputProtocolNegotiated={[weak self] _ in self?.enqueue(g){$0.activateInput()}}
            native.onFailure={[weak self] _ in self?.enqueue(g){$0.fail("Native NVST DTLS, SCTP or audio bundle failed.")}}
            native.onSeatTermination={[weak self] _ in self?.enqueue(g){$0.fail("NVIDIA ended the native session.")}}
            native.onSessionLimitUpdate={[weak self] update in self?.onProgress("NVIDIA session time remaining: \(update.remainingSeconds)s")}
            let identity=try native.prepare(microphone:nil,audioChannelCount:2)
            pipeline?.attach(bundle:native)
            return NvstBundleReservation(bundlePort:identity.bundlePort,mjolnirPort:handoff.mjolnirUDPPort ?? handoff.clientUDPPort,localAddress:identity.localAddress,iceCredentials:reserver?.localIceCredentials,dtlsFingerprint:identity.dtlsFingerprint)
        }catch{return nil}
    }
    private func startTimer(){
        let t=DispatchSource.makeTimerSource(queue:worker);t.schedule(deadline:.now(),repeating:.milliseconds(16),leeway:.milliseconds(3));t.setEventHandler{[weak self] in self?.tick()};timer=t;t.resume()
    }
    private func tick(){
        guard !stopped else{shutdown();return};let now=Date()
        lock.lock();let pad=latestPad,connected=padConnected,muted=mute,seen=gotFrame,last=lastFrameAt;lock.unlock()
        if now.timeIntervalSince(startedAt)>60 && (!seen || now.timeIntervalSince(last)>60){
            fail((seen ? "NVST video stopped for 60 seconds." : "NVST did not deliver a decoded video frame within 60 seconds."));return
        }
        guard let bundle=bundle else{return}
        if !activated && bundle.isInputReady {activateInput()}
        if activated {sendPad(pad,connected:connected)}
        if now.timeIntervalSince(lastPing)>=3{lastPing=now;_=bundle.sendControl(.pingBackAck(streamValue:UInt32(truncatingIfNeeded:receiver?.feedbackCounters.framesEmitted ?? 0)))}
        if let ssrc=receiver?.stats.boundSSRC{feedback.updateMediaSSRC(ssrc)}
        if now.timeIntervalSince(lastQos)>=NvstQosReport.interval{lastQos=now;sendQos()}
        if now.timeIntervalSince(lastAudio)>=1{lastAudio=now;onHealth(mediaHealth().compact);bundle.setRemoteAudioMuted(muted);if let a=bundle.audioReception(){onAudio("NVST audio: \(a.packets) packets • \(a.samples) samples")};if now.timeIntervalSince(last)>5{requestKeyframe()}}
    }
    private func sendQos(){
        guard let bundle=bundle,let receiver=receiver else{return}
        let counters=receiver.feedbackCounters,stats=receiver.stats;qosSequence &+= 1
        let delay=UInt32(clamping:Int(Double(stats.lastJitter)*1_000_000/90_000)),delta=counters.bytesReceived>=lastQosBytes ? counters.bytesReceived-lastQosBytes:0
        let report=NvstQosReport(sequence:qosSequence,framesReceived:UInt32(truncatingIfNeeded:counters.framesEmitted),bytesReceived:UInt32(truncatingIfNeeded:counters.bytesReceived),linkCapabilityKbps:UInt16(clamping:max(Int(NvstQosReport.defaultLinkCapabilityKbps),profile.maxBitrateKbps)),rtpTimestamp:counters.lastRtpTimestamp,previousBytesReceived:UInt32(truncatingIfNeeded:lastQosBytes),delayMicroseconds:delay,delayTrendMicroseconds:delay>lastDelay ? delay-lastDelay:lastDelay-delay,intervalBits:UInt32(clamping:delta*8),isWarmedUp:clock.elapsedMicroseconds()>=1_900_000)
        _=bundle.sendPartiallyReliableControl(report.command);lastQosBytes=counters.bytesReceived;lastDelay=delay
    }
    private func activateInput(){
        guard !activated,let bundle=bundle,bundle.isInputReady else{return}
        let commands:[NvstControlCommand]=[NvstInputActivation.enableInput(counter:1,isEnabled:false),NvstInputActivation.deviceDescriptor(timestampMicroseconds:clock.elapsedMicroseconds(),connectedBitmap:bitmap),NvstInputActivation.mouseCursorCapture(isEnabled:true),NvstInputActivation.mimicRemoteCursor(isEnabled:true),.windowStateChange(),.systemStateChange(),NvstInputActivation.enableInput(counter:UInt32(clamping:(pipeline?.snapshot.frameAcksSent ?? 0)+1))]
        activated=commands.map{bundle.sendControl($0)}.allSatisfy{$0};onInput(activated)
    }
    private func sendPad(_ state:LegacyPadState,connected:Bool){
        guard let bundle=bundle else{return};let desired:UInt16=connected ? NvstGamepadPacket.connectedBitmap:0
        if desired != bitmap{bitmap=desired;_=bundle.sendControl(NvstInputActivation.deviceDescriptor(timestampMicroseconds:clock.elapsedMicroseconds(),connectedBitmap:bitmap))}
        sequence &+= 1;let p=connected ? state:LegacyPadState()
        let packet=NvstGamepadPacket(sequence:sequence,timestampMicroseconds:clock.elapsedMicroseconds(),buttons:p.buttons,leftTrigger:p.lt,rightTrigger:p.rt,leftStickX:p.lx,leftStickY:p.ly,rightStickX:p.rx,rightStickY:p.ry,gamepadIndex:0,connectedBitmap:bitmap)
        if let bytes=try? packet.command.encoded{_=bundle.sendInput(bytes)}
    }
    func updatePad(_ state:LegacyPadState,connected:Bool){lock.lock();latestPad=state;padConnected=connected;lock.unlock()}
    // Reliable keyboard/mouse commands use the original native RI envelope on stream 0.
    func sendRemoteEvents(_ events:[LegacyRemoteKeyboard.Event]) {
        worker.async { [weak self] in
            guard let self=self,!self.stopped,self.activated,let bundle=self.bundle else{return}
            for event in events {
                for packet in LegacyRemoteKeyboard.native(event) {
                    _=bundle.sendControl(LegacyRemoteKeyboard.command(packet,timestamp:self.clock.elapsedMicroseconds()))
                }
            }
        }
    }
    func clickRemote(x:UInt16,y:UInt16,width:UInt16,height:UInt16) {
        worker.async { [weak self] in
            guard let self=self,!self.stopped,self.activated,let bundle=self.bundle else{return}
            let packets=[NvstRemoteInput.absoluteMouseMove(x:x,y:y,viewportWidth:width,viewportHeight:height),NvstRemoteInput.mouseButton(.left,isPressed:true),NvstRemoteInput.mouseButton(.left,isPressed:false)]
            for packet in packets { _=bundle.sendControl(LegacyRemoteKeyboard.command(packet,timestamp:self.clock.elapsedMicroseconds())) }
        }
    }
    func setMuted(_ value:Bool){lock.lock();mute=value;lock.unlock()}
    private func requestKeyframe(){
        guard Date().timeIntervalSince(lastKeyframe)>=0.25 else{return};lastKeyframe=Date()
        if bundle?.sendControl(.idrRequest()) != true {receiver?.requestKeyframe()}
        if bundle?.isFeedbackChannelOpen==true{
            if let ssrc=receiver?.stats.boundSSRC {feedback.updateMediaSSRC(ssrc)}
            // Upstream sends immediate PLI as well as arming the next periodic feedback tick.
            try? feedback.sendKeyframeRequestNow();feedback.requestKeyframe()
        }
    }
    private func mediaHealth()->NvstMediaHealth {
        var h=NvstMediaHealth();h.play=playOutcome;h.route=negotiatedRoute;h.prePlay=prePlayReadiness
        h.rendered=lock.legacyWithLock {deliveredFrames}
        if let b=bundle {
            h.bundleVideoCandidates=b.bundleVideoCandidates;h.dtls=b.isDTLSReady;h.control=b.isControlChannelOpen;h.feedback=b.isFeedbackChannelOpen;h.input=b.isInputReady;h.sctpPackets=b.receivedSCTPPackets
            let wire=b.mediaHealthCounters;h.bundleStun=wire.stun;h.bundleDTLSPackets=wire.dtls;h.bundlePunches=wire.punches;h.bundleSendFailures=wire.failures
            if let audio=b.audioReception(){h.audioPackets=audio.packets;h.audioSamples=audio.samples}
        }
        if let r=receiver {
            let wire=r.inbound,video=r.stats
            h.udp=wire.total;h.stunOK=wire.stunSuccessResponses;h.authenticatedPunchReplies=wire.authenticatedPunchReplies;h.rtp=wire.rtp;h.punches=wire.punchesSent;h.sendErrors=wire.sendFailures;h.sendErrno=wire.firstSendError
            h.authenticated=video.authenticatedPackets;h.unprotectErrors=video.unprotectFailures;h.parseErrors=video.parseFailures;h.replayErrors=video.replayFailures;h.frames=video.framesEmitted;h.keyframes=video.keyframesEmitted
        }
        h.missingSets=pipeline?.snapshot.missingParameterSetFrames ?? 0
        if let d=decoder?.diagnostics {h.submitted=d.submitted;h.decoded=d.decoded;h.rejected=d.rejected;h.decoderStatus=d.status;h.decoderFailure=d.failure}
        return h
    }
    func cancel(){lock.lock();let was=cancelled;cancelled=true;lock.unlock();if !was{worker.async{[self] in shutdown()}}}
    private func fail(_ message:String){let shouldReport = !stopped;let report=(receiver != nil || bundle != nil) ? message+"\n\n"+mediaHealth().report : message;lock.lock();cancelled=true;lock.unlock();shutdown();if shouldReport{onError(report)}}
    private func shutdown(){timer?.cancel();timer=nil;if activated{sendPad(LegacyPadState(),connected:false)};activated=false;feedback.stop();receiver?.stop();receiver=nil;pipeline?.stop();pipeline=nil;decoder?.invalidate();decoder=nil;bundle?.close();bundle=nil;reserver?.release();reserver=nil;let session=control;control=nil;session?.release("client ended")}
}
