import Foundation

// WebRTC input framing based on the supplied OpenNOW NativeStreamInput protocol.
struct LegacyPadState: Equatable {
    var buttons: UInt16 = 0
    var lt: UInt8 = 0, rt: UInt8 = 0
    var lx: Int16 = 0, ly: Int16 = 0, rx: Int16 = 0, ry: Int16 = 0
    static func axis(_ value: Double) -> Int16 {
        guard value.isFinite else { return 0 }
        let v = min(1, max(-1, value))
        return Int16((v * (v < 0 ? 32768 : 32767)).rounded())
    }
}
final class LegacyPadEncoder {
    var version = 3
    private var sequence: UInt16 = 1
    private func stamp() -> UInt64 { UInt64(ProcessInfo.processInfo.systemUptime * 1_000_000) }
    private func bytes(_ value: UInt64, _ count: Int, big: Bool = false) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: value >> ((big ? count - 1 - $0 : $0) * 8)) }
    }
    func handshake(_ data: Data) -> Bool {
        let b = Array(data); guard let first = b.first, first == 14 else { return false }
        let word = b.count >= 2 ? Int(first) | Int(b[1]) << 8 : Int(first)
        let v = word == 526 ? (b.count >= 4 ? Int(b[2]) | Int(b[3]) << 8 : 3) : word
        version = min(255, max(1, v)); sequence = 1; return true
    }
    func heartbeat() -> Data { Data([2,0,0,0]) }
    func packet(_ s: LegacyPadState, connected: Bool = true, partial: Bool, time: UInt64? = nil) -> Data {
        let t = time ?? stamp()
        var p = bytes(12,4) + bytes(26,2) + bytes(0,2) + bytes(connected ? 257 : 0,2) + bytes(20,2)
        p += bytes(UInt64(s.buttons),2) + [s.lt,s.rt]
        for v in [s.lx,s.ly,s.rx,s.ry] { p += bytes(UInt64(UInt16(bitPattern:v)),2) }
        p += bytes(0,2) + bytes(85,2) + bytes(0,2) + bytes(t,8)
        guard version > 2 else { return Data(p) }
        var h = [UInt8(0x23)] + bytes(t,8,big:true)
        if partial { h += [0x26,0] + bytes(UInt64(sequence),2,big:true); sequence &+= 1 }
        h += [0x21] + bytes(UInt64(p.count),2,big:true)
        return Data(h+p)
    }
}
