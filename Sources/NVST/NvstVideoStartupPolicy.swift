import Foundation

/// Desktop NVST parity: the primary SETUP port receives NATT, the advertised
/// range is for inbound media. PLAY follows authenticated transport readiness.
enum NvstVideoStartupPolicy {
    static func pingVersion(setup: String?, describe: String?) -> Int {
        setup.flatMap(Int.init) ?? describe.flatMap(Int.init) ?? 6
    }
    static func ready(dtls: Bool, authenticatedVideo: UInt64) -> Bool {
        dtls || authenticatedVideo > 0
    }
    static func punchDestination(_ handoff: NVSTVideoHandoff) -> UInt16 { handoff.videoPeerPort }
    static func looksLikeMjolnir(_ data: Data) -> Bool {
        guard data.count >= 32, data[data.startIndex] & 0xd0 == 0x90 else { return false }
        let offset = 12 + Int(data[data.startIndex] & 0x0f) * 4
        guard data.count >= offset + 20 else { return false }
        let i = data.startIndex + offset
        return data[i] == 0x47 && data[i + 1] == 0x53 && data[i + 2] == 0 && data[i + 3] == 4
    }
    static func keepPunching(elapsed: TimeInterval, received: Bool) -> Bool {
        // Do not abandon an unestablished mapping after seven seconds.
        // The runtime watchdog bounds the startup attempt.
        !received || elapsed <= 7
    }
    static func waitForReady(timeout: TimeInterval = 20,
                             cancelled: () -> Bool,
                             ready: () -> Bool,
                             now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                             sleep: () -> Void = { Thread.sleep(forTimeInterval: 0.02) }) -> Bool {
        let deadline = now() + timeout
        while !cancelled() {
            if ready() { return true }
            if now() >= deadline { return false }
            sleep()
        }
        return false
    }
}
