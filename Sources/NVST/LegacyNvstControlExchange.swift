import Foundation

// Callback-independent state machine for the upstream RTSPS handshake.
// The preview stops after DESCRIBE: do not SETUP/PLAY until real media sockets,
// authenticated SRTP and DTLS/SCTP are available.
final class LegacyNvstControlExchange {
    enum Phase: String { case upgrade = "WebSocket upgrade", options = "OPTIONS", describe = "DESCRIBE", done = "DESCRIBE complete" }
    enum Failure: LocalizedError {
        case badUpgrade(Int), badAccept, response(Int, String), invalidSequence, incompleteOffer, oversized, invalidSession
        var errorDescription: String? {
            switch self {
            case .badUpgrade(let code): return "NVST WebSocket upgrade rejected (HTTP \(code))."
            case .badAccept: return "NVST WebSocket accept validation failed."
            case .response(let code, let phase): return "NVST \(phase) returned RTSP \(code)."
            case .invalidSequence: return "NVST RTSP response sequence mismatch."
            case .incompleteOffer: return "NVST DESCRIBE is missing a session, video, audio or control section."
            case .oversized: return "NVST control message exceeded the size limit."
            case .invalidSession: return "NVST session identifier is invalid."
            }
        }
    }
    struct Report: Equatable {
        let video: Bool, audio: Bool, control: Bool, bundle: Bool, dtlsFingerprint: Bool, ice: Bool
        var text: String {
            "RTSPS upgrade: HTTP 101\nOPTIONS: RTSP 200\nDESCRIBE: RTSP 200\nVideo: \(video ? "offered" : "missing") • Audio: \(audio ? "offered" : "missing")\nControl: \(control ? "offered" : "missing") • Native bundle: \(bundle ? "yes" : "no")\nDTLS fingerprint: \(dtlsFingerprint ? "present" : "not reported") • ICE: \(ice ? "present" : "not reported")"
        }
    }
    struct Output { var writes = [Data](); var report: Report? }
    private let target: NvstRtspEndpoints.Target, sessionID: String, key: String
    private var upgrade = Data(), responseBuffer = Data(), reader = NvstWebSocketFrameReader()
    private(set) var phase = Phase.upgrade
    private var sequence = 0
    init(target: NvstRtspEndpoints.Target, sessionID: String, key: String = NvstWebSocketUpgrade.generateKey()) throws {
        guard !sessionID.isEmpty, sessionID.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_").contains($0) }) else { throw Failure.invalidSession }
        self.target = target; self.sessionID = sessionID; self.key = key
    }
    func initialRequest() -> Data { Data(NvstWebSocketUpgrade.request(host: target.host, port: target.port, secWebSocketKey: key, sessionID: sessionID).utf8) }
    private func request(_ method: String, extra: [(String,String)] = []) -> Data {
        sequence += 1
        let common = [("X-GS-Version","14.2"),("Host","\(target.host):\(target.port)"),("x-nv-sessionid",sessionID)]
        return NvstWebSocketFrame.encodeText(Data(NvstRtspMessage.buildRequest(method: method, uri: target.requestURI, headers: common + extra, cseq: sequence).utf8))
    }
    func ingest(_ data: Data) throws -> Output {
        guard phase != .done else { return Output() }
        var result = Output(), chunk = data
        if phase == .upgrade {
            upgrade.append(chunk)
            guard let response = NvstWebSocketUpgrade.parseResponse(upgrade) else {
                if upgrade.count > 16_384 { throw Failure.oversized }; return result
            }
            guard upgrade.count - response.leftover.count <= 16_384 else { throw Failure.oversized }
            guard response.statusCode == 101 else { throw Failure.badUpgrade(response.statusCode) }
            guard response.headers["sec-websocket-accept"] == NvstWebSocketUpgrade.expectedAccept(for: key) else { throw Failure.badAccept }
            phase = .options; result.writes.append(request("OPTIONS")); chunk = response.leftover; upgrade.removeAll()
        }
        for payload in try reader.push(chunk) {
            responseBuffer.append(payload)
            guard responseBuffer.count <= 4 * 1024 * 1024 + 16_384 else { throw Failure.oversized }
            while let response = try NvstRtspMessage.extractResponse(from: &responseBuffer) {
                guard phase != .done else { break }
                if let raw = response.header("cseq"), Int(raw) != sequence { throw Failure.invalidSequence }
                guard response.statusCode == 200 else { throw Failure.response(response.statusCode, phase.rawValue) }
                switch phase {
                case .options:
                    phase = .describe
                    result.writes.append(request("DESCRIBE", extra: [("Accept","application/sdp"),("x-nv-abtesting","2")]))
                case .describe:
                    let sdp = response.body
                    let video = NvstRtspSdp.mediaControl(sdp, mediaType: "video") != nil
                    let audio = NvstRtspSdp.mediaControl(sdp, mediaType: "audio") != nil
                    let control = NvstRtspSdp.primaryControlStream(NvstRtspSdp.allMediaControls(sdp)) != nil
                    guard let session = response.header("session")?.split(separator: ";").first, !session.isEmpty, video, audio, control else { throw Failure.incompleteOffer }
                    result.report = Report(video: video, audio: audio, control: control,
                        bundle: NvstRtspSdp.attribute(sdp,"general.nativeRtcOnBundlePort") == "1",
                        dtlsFingerprint: (NvstRtspSdp.attribute(sdp,"general.dtlsFingerprintV2") ?? NvstRtspSdp.attribute(sdp,"general.dtlsFingerprint")) != nil,
                        ice: NvstRtspSdp.iceCredentials(sdp) != nil)
                    phase = .done
                default: break
                }
            }
        }
        result.writes += reader.takePings().map { NvstWebSocketFrame.encodePong(payload: $0) }
        return result
    }
}
