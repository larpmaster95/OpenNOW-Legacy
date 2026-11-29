import AVFoundation
import AudioToolbox
import WebRTC

// Playback-only RemoteIO: no AVAudioSourceNode (iOS 13+) or microphone capture.
final class LegacyAudioDevice: NSObject, RTCAudioDevice {
    private var bridge: RTCAudioDeviceDelegate?
    private var unit: AudioUnit?
    private var observer: [NSObjectProtocol] = []
    private var active = false, interrupted = false
    private var outputRequested = false
    private let report: (String)->Void
    init(report: @escaping (String)->Void) { self.report=report; super.init() }
    var deviceInputSampleRate: Double { 48000 }
    var inputIOBufferDuration: TimeInterval { 0.01 }
    var inputNumberOfChannels: Int { 1 }
    var inputLatency: TimeInterval { 0 }
    var deviceOutputSampleRate: Double { 48000 }
    var outputIOBufferDuration: TimeInterval { max(0.005, AVAudioSession.sharedInstance().ioBufferDuration) }
    var outputNumberOfChannels: Int { 2 }
    var outputLatency: TimeInterval { AVAudioSession.sharedInstance().outputLatency }
    private(set) var isInitialized = false, isPlayoutInitialized = false, isPlaying = false, isRecordingInitialized = false, isRecording = false
    func initialize(with delegate: RTCAudioDeviceDelegate) -> Bool {
        bridge=delegate; isInitialized=true
        let center=NotificationCenter.default
        observer.append(center.addObserver(forName:AVAudioSession.interruptionNotification,object:nil,queue:nil) { [weak self] n in
            guard let self=self, let type=(n.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue else{return}
            self.bridge?.dispatchAsync { [weak self] in
                guard let self=self, self.isInitialized else{return}
                if type == AVAudioSession.InterruptionType.began.rawValue { self.interrupted=true; self.dispose(); self.bridge?.notifyAudioOutputInterrupted(); self.report("Audio interrupted") }
                else { self.interrupted=false; if self.outputRequested { _=self.open() } }
            }
        })
        for name in [AVAudioSession.routeChangeNotification,AVAudioSession.mediaServicesWereResetNotification] {
            observer.append(center.addObserver(forName:name,object:nil,queue:nil) { [weak self] _ in
                guard let self=self else{return}; self.bridge?.dispatchAsync { [weak self] in
                    guard let self=self,self.isInitialized,self.outputRequested,!self.interrupted else{return}
                    // Category-change notifications can be caused by our own activation.
                    if name == AVAudioSession.mediaServicesWereResetNotification {
                        self.dispose(); self.bridge?.notifyAudioOutputInterrupted(); _=self.open()
                    } else if self.isPlaying { self.bridge?.notifyAudioOutputParametersChange() }
                }
            })
        }
        return true
    }
    func terminateDevice() -> Bool { outputRequested=false; dispose(); observer.forEach{NotificationCenter.default.removeObserver($0)}; observer.removeAll(); isInitialized=false; isPlayoutInitialized=false; isRecordingInitialized=false; isRecording=false; bridge=nil; return true }
    func initializePlayout() -> Bool { isPlayoutInitialized=isInitialized; return isInitialized }
    func startPlayout() -> Bool { guard isInitialized else{return false}; outputRequested=true; isPlayoutInitialized=true; return open() }
    func stopPlayout() -> Bool { outputRequested=false; dispose(); bridge?.notifyAudioOutputInterrupted(); return true }
    // No capture graph is ever opened. No microphone samples are delivered.
    func initializeRecording() -> Bool { isRecordingInitialized=true; return true }
    func startRecording() -> Bool { isRecording=true; return true }
    func stopRecording() -> Bool { isRecording=false; return true }
    private func open() -> Bool {
        if isPlaying { return true }
        guard bridge != nil, !interrupted else { return false }
        let session=AVAudioSession.sharedInstance()
        do { try session.setCategory(.playback,mode:.default,options:[]); try session.setPreferredIOBufferDuration(0.01); try session.setActive(true); active=true }
        catch { report("Audio session setup failed: \(error.localizedDescription)"); return false }
        var desc=AudioComponentDescription(componentType:kAudioUnitType_Output,componentSubType:kAudioUnitSubType_RemoteIO,componentManufacturer:kAudioUnitManufacturer_Apple,componentFlags:0,componentFlagsMask:0)
        guard let component=AudioComponentFindNext(nil,&desc) else { dispose(); report("RemoteIO unavailable"); return false }
        var instance:AudioUnit?; let created=AudioComponentInstanceNew(component,&instance)
        guard created == noErr,let u=instance else { dispose(); report("AudioUnit creation failed (\(created))"); return false }; unit=u
        var format=AudioStreamBasicDescription(mSampleRate:48000,mFormatID:kAudioFormatLinearPCM,mFormatFlags:kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,mBytesPerPacket:4,mFramesPerPacket:1,mBytesPerFrame:4,mChannelsPerFrame:2,mBitsPerChannel:16,mReserved:0)
        var disabled:UInt32=0
        let inputResult=AudioUnitSetProperty(u,kAudioOutputUnitProperty_EnableIO,kAudioUnitScope_Input,1,&disabled,UInt32(MemoryLayout<UInt32>.size))
        let formatResult=AudioUnitSetProperty(u,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Input,0,&format,UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
        var callback=AURenderCallbackStruct(inputProc: { ref, flags, timestamp, bus, count, list in
            let device=Unmanaged<LegacyAudioDevice>.fromOpaque(ref).takeUnretainedValue()
            guard let list=list else {return noErr}
            guard let delegate=device.bridge else { for buffer in UnsafeMutableAudioBufferListPointer(list) { if let data=buffer.mData { memset(data,0,Int(buffer.mDataByteSize)) } }; return noErr }
            let result=delegate.getPlayoutData(flags,timestamp,Int(bus),count,list)
            if result != noErr { for buffer in UnsafeMutableAudioBufferListPointer(list) { if let data=buffer.mData { memset(data,0,Int(buffer.mDataByteSize)) } } }
            return noErr
        },inputProcRefCon:Unmanaged.passUnretained(self).toOpaque())
        let callbackResult=AudioUnitSetProperty(u,kAudioUnitProperty_SetRenderCallback,kAudioUnitScope_Input,0,&callback,UInt32(MemoryLayout<AURenderCallbackStruct>.size))
        guard inputResult == noErr,formatResult == noErr,callbackResult == noErr else { report("RemoteIO setup failed (\(inputResult), \(formatResult), \(callbackResult))"); dispose(); return false }
        let initialized=AudioUnitInitialize(u); guard initialized == noErr else { report("RemoteIO initialize failed (\(initialized))"); dispose(); return false }
        bridge?.notifyAudioOutputParametersChange()
        let started=AudioOutputUnitStart(u); guard started == noErr else { report("RemoteIO start failed (\(started))"); dispose(); return false }
        isPlaying=true; report("Audio output active • 48 kHz stereo"); return true
    }
    private func dispose() { if let u=unit { AudioOutputUnitStop(u); AudioUnitUninitialize(u); AudioComponentInstanceDispose(u); unit=nil }; isPlaying=false; if active { try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation); active=false } }
}
