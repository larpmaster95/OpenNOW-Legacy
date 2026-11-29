import Foundation
#if canImport(CommonCrypto)
import CommonCrypto
#endif

// RFC 6455 handshake digest only. TLS remains responsible for security.
// CommonCrypto is available on iOS 12; the portable branch exists for host tests.
enum LegacyWebSocketSHA1 {
    static func hash(_ data: Data) -> Data {
        #if canImport(CommonCrypto)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        _ = data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in CC_SHA1(raw.baseAddress, CC_LONG(raw.count), &digest) }
        return Data(digest)
        #else
        var bytes = [UInt8](data)
        let bits = UInt64(bytes.count) * 8
        bytes.append(0x80)
        while bytes.count % 64 != 56 { bytes.append(0) }
        for i in (0..<8).reversed() { bytes.append(UInt8(truncatingIfNeeded: bits >> (i * 8))) }
        var h: [UInt32] = [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0]
        func rol(_ x: UInt32, _ n: UInt32) -> UInt32 { (x << n) | (x >> (32 - n)) }
        for offset in stride(from: 0, to: bytes.count, by: 64) {
            var w = [UInt32](repeating: 0, count: 80)
            for i in 0..<16 { for j in 0..<4 { w[i] = (w[i] << 8) | UInt32(bytes[offset + i*4+j]) } }
            for i in 16..<80 { w[i] = rol(w[i-3] ^ w[i-8] ^ w[i-14] ^ w[i-16], 1) }
            var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4]
            for i in 0..<80 {
                let f: UInt32, k: UInt32
                switch i {
                case 0..<20: f = (b & c) | (~b & d); k = 0x5A827999
                case 20..<40: f = b ^ c ^ d; k = 0x6ED9EBA1
                case 40..<60: f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDC
                default: f = b ^ c ^ d; k = 0xCA62C1D6
                }
                let t = rol(a,5) &+ f &+ e &+ k &+ w[i]
                e=d; d=c; c=rol(b,30); b=a; a=t
            }
            for (i,v) in [a,b,c,d,e].enumerated() { h[i] = h[i] &+ v }
        }
        return Data(h.flatMap { x in (0..<4).reversed().map { UInt8(truncatingIfNeeded: x >> ($0*8)) } })
        #endif
    }
}
