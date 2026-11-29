import Foundation
import LegacyOpus

// The native receive pipeline expects 48 kHz interleaved stereo PCM. Use the
// Xiph decoder directly rather than relying on the OS's AudioConverter Opus support.
public final class NvstOpusDecoder: @unchecked Sendable {
    public enum DecoderError: LocalizedError, Equatable, Sendable {
        case converterUnavailable(Int32), decodeFailed(Int32)
        public var errorDescription: String? {
            switch self {
            case .converterUnavailable(let code): return "Opus decoder initialization failed (\(code))."
            case .decodeFailed(let code): return "Opus packet decoding failed (\(code))."
            }
        }
    }
    public static let sampleRate: Double = 48000
    public static let channels: UInt32 = 2
    public let framesPerPacket: Int
    private let decoder: OpaquePointer
    private let lock = NSLock()
    // Opus allows at most 120 ms per packet (5760 samples per channel at 48 kHz).
    private var output = [Float](repeating:0,count:5760*2)
    public init(framesPerPacket: Int = 240) throws {
        self.framesPerPacket=framesPerPacket
        var status:Int32=0
        guard let d=opus_decoder_create(48000,2,&status),status==0 else {throw DecoderError.converterUnavailable(status)}
        decoder=d
    }
    deinit { opus_decoder_destroy(decoder) }
    public func decode(_ packet: Data) throws -> [Float]? {
        guard !packet.isEmpty,packet.count<=4096 else{return nil}
        lock.lock();defer{lock.unlock()}
        let decoded: Int32 = packet.withUnsafeBytes { raw in
            output.withUnsafeMutableBufferPointer { dest -> Int32 in
                // libopus marks the PCM pointer nonnull in its public headers.
                // Both buffers must remain valid for the duration of the call.
                guard let input = raw.bindMemory(to: UInt8.self).baseAddress,
                      let pcm = dest.baseAddress else { return -1 } // OPUS_BAD_ARG
                return opus_decode_float(decoder, input, Int32(raw.count), pcm, 5760, 0)
            }
        }
        guard decoded>=0 else{throw DecoderError.decodeFailed(decoded)}
        return decoded==0 ? nil : Array(output.prefix(Int(decoded)*2))
    }
}
