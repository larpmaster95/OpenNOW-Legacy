import Foundation
import Network
import Security

// Synchronous interface on a dedicated worker; NWConnection callbacks are on a separate queue.
// No Swift async runtime. The only blocked threads are the worker and keepalive worker.
public final class NvstRtspConnection: NvstRtspControlChannel, @unchecked Sendable {
    private let target: NvstRtspEndpoints.Target, timeout: TimeInterval
    private let io = DispatchQueue(label:"legacy.nvst.rtsp.io")
    private let requestLock = NSLock(), state = NSCondition()
    private let connection: NWConnection
    private var buffer = Data(), failure: Error?, ready = false, upgraded = false
    private var sequence = 0, responses = [NvstRtspResponse](), frameReader = NvstWebSocketFrameReader(), responseBytes = Data()
    private var progress: (@Sendable (NvstRtspStage) -> Void)?
    private let keepQueue = DispatchQueue(label:"legacy.nvst.rtsp.keepalive")
    private var keepTimer: DispatchSourceTimer?, lastRTT = -1.0
    public init(target: NvstRtspEndpoints.Target, timeout: TimeInterval = 20, logger: (@Sendable (String)->Void)? = nil) {
        self.target = target; self.timeout = min(30,max(1,timeout))
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions,target.host)
        if #available(iOS 13.0,*) { sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions,.TLSv12) }
        else { sec_protocol_options_set_tls_min_version(tls.securityProtocolOptions,.tlsProtocol12) }
        connection = NWConnection(host:NWEndpoint.Host(target.host),port:NWEndpoint.Port(rawValue:target.port)!,using:NWParameters(tls:tls,tcp:NWProtocolTCP.Options()))
    }
    deinit { connection.cancel() }
    public func setProgressHandler(_ handler: (@Sendable (NvstRtspStage)->Void)?) { progress=handler }
    private func wait(_ predicate:()->Bool) throws {
        let deadline=Date().addingTimeInterval(timeout)
        state.lock(); defer {state.unlock()}
        while !predicate() {
            if let error=failure {throw error}
            guard state.wait(until:deadline) else {throw LegacyNvstRuntimeError.timeout}
        }
        if let error=failure {throw error}
    }
    private func signalFailure(_ error: Error) { state.lock(); if failure == nil {failure=error}; state.broadcast(); state.unlock() }
    private func write(_ data:Data) {
        connection.send(content:data,completion:.contentProcessed{ [weak self] error in if error != nil {self?.signalFailure(LegacyNvstRuntimeError.closed)} })
    }
    public func connect(sessionID:String?) throws {
        progress?(.connecting)
        connection.stateUpdateHandler = { [weak self] event in
            guard let self=self else{return}
            switch event {
            case .ready: self.state.lock(); self.ready=true; self.state.broadcast(); self.state.unlock(); self.receive()
            case .failed, .cancelled: self.signalFailure(LegacyNvstRuntimeError.closed)
            default: break
            }
        }
        connection.start(queue:io)
        try wait { ready }
        progress?(.upgrading)
        let key=NvstWebSocketUpgrade.generateKey()
        guard sessionID.map({ !$0.isEmpty && $0.unicodeScalars.allSatisfy { CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_").contains($0) } }) ?? false else { throw LegacyNvstRuntimeError.badResponse }
        write(Data(NvstWebSocketUpgrade.request(host:target.host,port:target.port,secWebSocketKey:key,sessionID:sessionID).utf8))
        try wait { NvstWebSocketUpgrade.parseResponse(buffer) != nil }
        state.lock(); defer{state.unlock()}
        guard let response=NvstWebSocketUpgrade.parseResponse(buffer),response.statusCode==101,response.headers["sec-websocket-accept"]==NvstWebSocketUpgrade.expectedAccept(for:key) else {throw LegacyNvstRuntimeError.badResponse}
        buffer.removeAll(); upgraded=true
        try ingestLocked(response.leftover)
    }
    private func receive() {
        connection.receive(minimumIncompleteLength:1,maximumLength:65536){[weak self] data,_,complete,error in
            guard let self=self else{return}
            self.state.lock()
            do {
                if let data=data,!data.isEmpty {
                    if self.upgraded {try self.ingestLocked(data)} else {self.buffer.append(data); if self.buffer.count>16384 {throw LegacyNvstRuntimeError.oversized}}
                }
                if error != nil || complete {self.failure=LegacyNvstRuntimeError.closed}
            } catch { self.failure=error }
            self.state.broadcast(); let more=self.failure==nil; self.state.unlock()
            if more {self.receive()}
        }
    }
    // state lock held. Writes pongs asynchronously; no locks are taken in write itself.
    private func ingestLocked(_ data:Data) throws {
        for payload in try frameReader.push(data) {
            responseBytes.append(payload)
            guard responseBytes.count <= 4*1024*1024+16384 else {throw LegacyNvstRuntimeError.oversized}
            while let response=try NvstRtspMessage.extractResponse(from:&responseBytes) {
                guard responses.count<32 else{throw LegacyNvstRuntimeError.oversized}
                responses.append(response)
            }
        }
        for ping in frameReader.takePings() {write(NvstWebSocketFrame.encodePong(payload:ping))}
    }
    public func request(method:String,uri:String,headers:[(String,String)],body:String) throws -> NvstRtspResponse {
        requestLock.lock(); defer{requestLock.unlock()}
        switch method {case "OPTIONS":progress?(.options);case "DESCRIBE":progress?(.describe);case "SETUP":progress?(.setup);case "ANNOUNCE":progress?(.announce);case "PLAY":progress?(.play);default:break}
        state.lock(); let error=failure; state.unlock(); if let error=error {throw error}
        sequence+=1; let expected=sequence, sent=Date()
        let message=NvstRtspMessage.buildRequest(method:method,uri:uri,headers:headers,body:body,cseq:expected)
        write(NvstWebSocketFrame.encodeText(Data(message.utf8)))
        try wait{!responses.isEmpty}
        state.lock(); defer{state.unlock()}
        let response=responses.removeFirst()
        if let value=response.header("cseq"),Int(value) != expected {throw LegacyNvstRuntimeError.badResponse}
        lastRTT=Date().timeIntervalSince(sent)*1000
        return response
    }
    public func startKeepAlive(uri:String,headers:[(String,String)]) {
        stopKeepAlive()
        let timer=DispatchSource.makeTimerSource(queue:keepQueue)
        timer.schedule(deadline:.now()+5,repeating:5)
        timer.setEventHandler{[weak self] in guard let self=self else{return}; do{ _=try self.request(method:"OPTIONS",uri:uri,headers:headers) }catch{self.signalFailure(error);self.connection.cancel()} }
        keepTimer=timer; timer.resume()
    }
    public func stopKeepAlive(){keepTimer?.cancel();keepTimer=nil}
    public func measuredRoundTripMilliseconds()->Double{state.lock();defer{state.unlock()};return lastRTT}
    public func keepAliveSummary()->String{"RTSP control active"}
    public func close(){stopKeepAlive();signalFailure(LegacyNvstRuntimeError.closed);connection.cancel()}
}
