import Foundation
public enum NvstRtspStage: String, Sendable {
    case connecting = "TCP/TLS connection"
    case upgrading = "WebSocket upgrade"
    case options = "OPTIONS"
    case describe = "DESCRIBE"
    case setup = "SETUP"
    case preparingVideo = "Preparing video receiver"
    case preparingBundle = "Preparing audio/control bundle"
    case announce = "ANNOUNCE"
    case play = "PLAY"
}

/// The RTSP control channel the negotiator drives. Abstracted so the handshake can be
/// exercised against recorded seat responses without a socket.
public protocol NvstRtspControlChannel: Sendable {
    func setProgressHandler(_ handler: (@Sendable (NvstRtspStage) -> Void)?)
    func connect(sessionID: String?) throws
    @discardableResult
    func request(method: String, uri: String, headers: [(String, String)], body: String) throws -> NvstRtspResponse
    /// Keeps the control connection alive for the life of the session with periodic RTSP OPTIONS
    /// requests to `uri`, timing each one. A transport that has no such notion can ignore it.
    func startKeepAlive(uri: String, headers: [(String, String)])
    /// Stops the keepalive so a TEARDOWN never collides with an in-flight OPTIONS.
    func stopKeepAlive()
    /// Latest keepalive round trip in milliseconds; -1 when the channel cannot measure one.
    /// A protocol requirement, not just an extension default: the callers hold existentials, and
    /// an extension-only method dispatches statically to the default, silently shadowing the
    /// real implementation.
    func measuredRoundTripMilliseconds() -> Double
    /// Keepalive ping/pong counters for the diagnostic log.
    func keepAliveSummary() -> String
    func close()
}

public extension NvstRtspControlChannel {
    func setProgressHandler(_ handler: (@Sendable (NvstRtspStage) -> Void)?) {}
    func startKeepAlive(uri: String, headers: [(String, String)]) {}
    func stopKeepAlive() {}
    /// Latest keepalive round trip in milliseconds; -1 when the channel cannot measure one.
    func measuredRoundTripMilliseconds() -> Double { -1 }
    func keepAliveSummary() -> String { "" }
}

public extension NvstRtspControlChannel {
    @discardableResult
    func request(method: String, uri: String, headers: [(String, String)] = []) throws -> NvstRtspResponse {
        try request(method: method, uri: uri, headers: headers, body: "")
    }
}


struct LegacyNvstCancelled: Error {}
enum LegacyNvstRuntimeError: LocalizedError {
    case transportReadinessTimeout, bundlePreparation, unsupportedCodec, missingPeerFingerprint, closed, timeout, badResponse, oversized
    var errorDescription: String? {
        switch self {
        case .transportReadinessTimeout: return "NVST transport did not authenticate within 20 seconds after ANNOUNCE; PLAY not sent."
        case .bundlePreparation: return "NVST could not prepare the audio/control bundle."
        case .unsupportedCodec: return "Native iOS 12 NVST requires H.264."
        case .missingPeerFingerprint: return "NVST peer fingerprint was missing or invalid."
        case .closed: return "Native RTSP connection closed."
        case .timeout: return "Native RTSP control timed out."
        case .badResponse: return "Unexpected native RTSP response."
        case .oversized: return "Native RTSP message exceeded the size limit."
        }
    }
}
