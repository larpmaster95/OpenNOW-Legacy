import Foundation
import Network
import Security

// iOS 12 Network.framework transport. All state is confined to a serial queue.
// No Swift concurrency runtime, certificate exceptions, or raw SDP logging.
final class LegacyNvstControlProbe {
    private let queue = DispatchQueue(label: "org.opennowlegacy.nvst.control")
    private let connection: NWConnection
    private let exchange: LegacyNvstControlExchange
    private let progress: (String) -> Void
    private let completion: (Result<LegacyNvstControlExchange.Report, Error>) -> Void
    private var finished = false, started = false
    private var deadline: DispatchWorkItem?
    init(endpoint: String, sessionID: String, progress: @escaping (String) -> Void, completion: @escaping (Result<LegacyNvstControlExchange.Report, Error>) -> Void) throws {
        guard let target = NvstRtspEndpoints.parse(endpoint: endpoint), let port = NWEndpoint.Port(rawValue: target.port) else { throw CloudFailure(message: "Invalid native RTSP endpoint.") }
        exchange = try LegacyNvstControlExchange(target: target, sessionID: sessionID)
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, target.host)
        // This is the iOS 12 version of the API; use the newer API only on supported OS versions.
        if #available(iOS 13.0, *) { sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12) }
        else { sec_protocol_options_set_tls_min_version(tls.securityProtocolOptions, .tlsProtocol12) }
        connection = NWConnection(host: NWEndpoint.Host(target.host), port: port, using: NWParameters(tls: tls, tcp: NWProtocolTCP.Options()))
        self.progress = progress; self.completion = completion
    }
    func start() {
        queue.async { [weak self] in
            guard let self = self, !self.started, !self.finished else { return }
            self.started = true; self.armDeadline("TLS connection")
            self.notify("NVST: connecting over TLS…")
            self.connection.stateUpdateHandler = { [weak self] state in
                guard let self = self, !self.finished else { return }
                switch state {
                case .ready:
                    self.armDeadline("WebSocket upgrade"); self.notify("NVST: WebSocket upgrade…")
                    self.write(self.exchange.initialRequest()); self.receive()
                case .failed: self.finish(.failure(CloudFailure(message: "NVST TLS connection failed (network or certificate validation).")))
                case .cancelled: self.finish(.failure(CloudFailure(message: "NVST connection cancelled.")))
                default: break
                }
            }
            self.connection.start(queue: self.queue)
        }
    }
    func cancel() { queue.async { self.shutdown() } }
    private func shutdown() { guard !finished else { return }; finished = true; deadline?.cancel(); deadline = nil; connection.stateUpdateHandler = nil; connection.cancel() }
    private func notify(_ message: String) { DispatchQueue.main.async { [progress] in progress(message) } }
    private func armDeadline(_ stage: String) {
        deadline?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.finish(.failure(CloudFailure(message: "NVST \(stage) timed out."))) }
        deadline = work; queue.asyncAfter(deadline: .now() + 20, execute: work)
    }
    private func write(_ data: Data) {
        guard !finished else { return }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if error != nil { self?.finish(.failure(CloudFailure(message: "NVST control write failed."))) }
        })
    }
    private func receive() {
        guard !finished else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self = self, !self.finished else { return }
            do {
                if let data = data, !data.isEmpty {
                    let before = self.exchange.phase
                    let output = try self.exchange.ingest(data)
                    if self.exchange.phase != before {
                        self.armDeadline(self.exchange.phase.rawValue); self.notify("NVST: \(self.exchange.phase.rawValue)…")
                    }
                    if let report = output.report { self.finish(.success(report)); return }
                    output.writes.forEach { self.write($0) }
                }
                if error != nil || complete { self.finish(.failure(CloudFailure(message: "NVST control socket closed during \(self.exchange.phase.rawValue)."))); return }
                self.receive()
            } catch {
                // Only known stage/code errors are shown; do not echo seat SDP, IDs or keys.
                let safe = (error as? LegacyNvstControlExchange.Failure)?.localizedDescription ?? "Malformed NVST control message during \(self.exchange.phase.rawValue)."
                self.finish(.failure(CloudFailure(message: safe)))
            }
        }
    }
    private func finish(_ result: Result<LegacyNvstControlExchange.Report, Error>) {
        guard !finished else { return }; shutdown(); DispatchQueue.main.async { [completion] in completion(result) }
    }
}
