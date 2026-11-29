import Foundation

/// SRTP-AES-GCM primitives for the NVST "Mjolnir" video receive path.
///
/// Wire facts (independently derived; OpenNOW's MIT `native-opennow-streamer` documents the
/// same formats):
/// - NVIDIA's `sec_serv_conf_and_auth` + 256-bit keys map to AES-256-GCM with an **8-byte**
///   authentication tag (NIST GCM truncation, not RFC 7714's 16).
/// - Session key/salt derive from the handoff master key/salt per RFC 3711 (§4.3.1):
///   counter-mode AES over the master key with a 16-byte counter IV = master salt, byte 7
///   XORed with the label (0x00 session key, 0x02 session salt).
/// - The packet nonce is the RFC 7714 GCM IV: 12-byte salt XOR (SSRC at 2..6, ROC at 6..10,
///   sequence at 10..12).
/// - AAD is the RTP header + the 16-byte "GS" extension (everything before ciphertext).
///
/// AES block/CTR use CommonCrypto. The truncated-tag GCM AEAD step lives in `SrtpGcm8`; the
/// `GHash` below is a test-only reference implementation of the GHASH convention.

public enum SrtpCryptoError: LocalizedError, Equatable, Sendable {
    case invalidKeyLength
    case invalidNonce
    case invalidTagLength
    case cryptorError(String)
    case authenticationFailed

    public var errorDescription: String? {
        switch self {
        case .invalidKeyLength: "SRTP key must be 16 or 32 bytes."
        case .invalidNonce: "SRTP nonce must be 12 bytes."
        case .invalidTagLength: "SRTP authentication tag must be 4 to 16 bytes."
        case .cryptorError(let reason): "Crypto error: \(reason)"
        case .authenticationFailed: "SRTP authentication tag mismatch."
        }
    }
}

/// GHASH over GF(2^128), NIST GCM convention (no reflection): bytes are MSB-first
/// (byte 0 = x^120..x^127, byte 15 = x^0..x^7); multiplication by x is a right shift of the
/// big-endian value with reduction `0xe1` XORed into byte 0 when the LSB carries out.
public enum GHash {
    static func hash(key h: Data, aad: Data, ciphertext: Data) -> Data {
        var y = [UInt8](repeating: 0, count: 16)
        for block in Self.blocks(aad) + Self.blocks(ciphertext) + [Self.lengthBlock(aadBytes: aad.count, ciphertextBytes: ciphertext.count)] {
            for index in 0..<16 { y[index] ^= block[index] }
            y = Self.multiply([UInt8](h), y)
        }
        return Data(y)
    }

    static func multiply(_ x: [UInt8], _ y: [UInt8]) -> [UInt8] {
        var z = [UInt8](repeating: 0, count: 16)
        var v = y
        for i in 0..<128 {
            // Bit (127 - i): MSB of byte 0 first, down through the big-endian value.
            let byte = i / 8
            let bit = 7 - (i % 8)
            if (x[byte] >> bit) & 1 == 1 {
                for index in 0..<16 { z[index] ^= v[index] }
            }
            let carry = v[15] & 1
            for index in (0..<16).reversed() {
                let next = index == 0 ? 0 : (v[index - 1] & 1)
                v[index] = (v[index] >> 1) | (next << 7)
            }
            if carry == 1 { v[0] ^= 0xe1 }
        }
        return z
    }

    static func blocks(_ data: Data) -> [[UInt8]] {
        var padded = [UInt8](data)
        let remainder = padded.count % 16
        if remainder != 0 { padded.append(contentsOf: [UInt8](repeating: 0, count: 16 - remainder)) }
        guard !padded.isEmpty else { return [] }
        return stride(from: 0, to: padded.count, by: 16).map { Array(padded[$0..<$0 + 16]) }
    }

    static func lengthBlock(aadBytes: Int, ciphertextBytes: Int) -> [UInt8] {
        var block = [UInt8](repeating: 0, count: 16)
        let aadBits = UInt64(aadBytes) * 8
        let ciphertextBits = UInt64(ciphertextBytes) * 8
        for index in 0..<8 { block[index] = UInt8((aadBits >> (8 * (7 - index))) & 0xff) }
        for index in 0..<8 { block[8 + index] = UInt8((ciphertextBits >> (8 * (7 - index))) & 0xff) }
        return block
    }
}

/// AES-256-GCM with an 8-byte auth tag, the NVIDIA SRTP profile, implemented over
/// CommonCrypto ECB + the GHASH above. Correctness pinned against python-cryptography
/// reference vectors in SrtpCryptographyTests.
public struct SrtpGcm8 {
    private let key: Data
    public init(key: Data) throws {
        guard key.count == 16 || key.count == 32 else { throw SrtpCryptoError.invalidKeyLength }; self.key = key
    }
    static func j0(iv: Data) -> Data { iv + Data([0,0,0,1]) }
    public func mask(iv: Data, length: Int) throws -> Data {
        guard length >= 0 else { throw SrtpCryptoError.invalidKeyLength }
        return try LegacyNvstCrypto.gcm(Data(count:length),key:key,iv:iv,aad:Data()).bytes
    }
    public func authenticationTag(iv: Data, aad: Data, ciphertext: Data) throws -> Data {
        let plaintext = try LegacyNvstCrypto.gcm(ciphertext,key:key,iv:iv,aad:Data()).bytes
        return try LegacyNvstCrypto.gcm(plaintext,key:key,iv:iv,aad:aad).tag
    }
    public func seal(iv: Data, aad: Data, plaintext: Data, tagLength: Int = 8) throws -> Data {
        guard (4...16).contains(tagLength) else { throw SrtpCryptoError.invalidTagLength }
        let sealed = try LegacyNvstCrypto.gcm(plaintext,key:key,iv:iv,aad:aad)
        return sealed.bytes + sealed.tag.prefix(tagLength)
    }
    public func decrypt(iv: Data, aad: Data, ciphertext: Data, authenticationTag: Data) throws -> Data {
        try LegacyNvstCrypto.gcm(ciphertext,key:key,iv:iv,aad:aad,tag:authenticationTag).bytes
    }
}
public enum SrtpCryptor {
    public static func blockEncrypt(key: Data, block: Data) throws -> Data {
        guard block.count == 16 else { throw SrtpCryptoError.invalidKeyLength }
        return try LegacyNvstCrypto.aes(block,key:key,iv:nil)
    }
    public static func counterKeystream(key: Data, counter: Data, length: Int) throws -> Data {
        guard length >= 0 else { throw SrtpCryptoError.invalidKeyLength }
        return try LegacyNvstCrypto.aes(Data(count:length),key:key,iv:counter)
    }
}

/// SRTP key derivation (RFC 3711 §4.3.1): Counter-mode AES keyed by the master key with the
/// 16-byte counter IV = master salt (byte 7 XOR label).
public enum SrtpKeyDerivation {
    public static func derive(key masterKey: Data, salt masterSalt: Data, label: UInt8, length: Int) throws -> Data {
        guard masterKey.count == 16 || masterKey.count == 32 else {
            throw SrtpCryptoError.invalidKeyLength
        }
        var iv = [UInt8](repeating: 0, count: 16)
        for index in 0..<min(16, masterSalt.count) { iv[index] = masterSalt[index] }
        iv[7] ^= label
        return try SrtpCryptor.counterKeystream(key: masterKey, counter: Data(iv), length: length)
    }

    /// RFC 7714 §9.1: 12-byte nonce = session salt XOR (SSRC at 2..6, ROC at 6..10, seq at 10..12).
    public static func gcmIV(sessionSalt: Data, ssrc: UInt32, rolloverCounter: UInt32, sequenceNumber: UInt16) throws -> Data {
        guard sessionSalt.count == 12 else { throw SrtpCryptoError.invalidNonce }
        var iv = [UInt8](sessionSalt)
        let ssrcBytes = Self.bigEndianBytes(ssrc)
        let rocBytes = Self.bigEndianBytes(rolloverCounter)
        let seqBytes = Self.bigEndianBytes(sequenceNumber)
        for index in 0..<4 { iv[2 + index] ^= ssrcBytes[index] }
        for index in 0..<4 { iv[6 + index] ^= rocBytes[index] }
        for index in 0..<2 { iv[10 + index] ^= seqBytes[index] }
        return Data(iv)
    }

    private static func bigEndianBytes<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
        var big = value.bigEndian
        return withUnsafeBytes(of: &big) { Array($0) }
    }
}

/// Replay window for the video stream (64 packets, matching the observed vendor behavior).
public struct SrtpReplayWindow {
    private var highestIndex: UInt64?
    private var seen: UInt64 = 0

    public init() {}

    /// The extended index a sequence number most plausibly belongs to (RFC 3711 §3.3.1).
    ///
    /// Total for every input: the previous-epoch branch is skipped while `roc` is zero, because a
    /// stream has no epoch before its first packet. Wrapping `roc - 1` there returned an index
    /// whose ROC was `0xffff_ffff_ffff_ffff`, and the receiver's `UInt32` conversion of it trapped
    /// — one datagram on the video socket whose sequence number sat more than 32,768 above the
    /// highest accepted one terminated the process, before authentication and with no key. Such a
    /// packet has no epoch to belong to, so it estimates into the current one and is then held to
    /// the ordinary replay and authentication checks.
    public func estimatedIndex(for sequenceNumber: UInt16) -> UInt64 {
        guard let highest = highestIndex else { return UInt64(sequenceNumber) }
        let roc = highest >> 16
        let highestSequence = UInt16(truncatingIfNeeded: highest & 0xffff)
        let delta = Int32(sequenceNumber) - Int32(highestSequence)
        if delta < -32_768 {
            return ((roc &+ 1) << 16) | UInt64(sequenceNumber)
        } else if delta > 32_768, roc > 0 {
            return ((roc - 1) << 16) | UInt64(sequenceNumber)
        }
        return (roc << 16) | UInt64(sequenceNumber)
    }

    /// Whether `accept` would take this index, without advancing the window. RFC 3711 §3.3.2:
    /// the replay check runs before decryption so replays never pay the GCM cost, but the list
    /// must not update until the packet authenticates — a forged packet must not be able to
    /// advance the window and age out real ones.
    public func wouldAccept(_ index: UInt64) -> Bool {
        guard let highest = highestIndex else { return true }
        if index > highest { return true }
        let age = highest - index
        return age < 64 && (seen & (1 << age)) == 0
    }

    public mutating func accept(_ index: UInt64) -> Bool {
        guard let highest = highestIndex else {
            highestIndex = index
            seen = 1 // the highest itself is already seen (age 0)
            return true
        }
        if index > highest {
            let delta = index - highest
            // Every known index ages by delta; the previous highest becomes age delta.
            seen = (delta >= 64) ? 0 : (seen << delta) | (1 << delta)
            highestIndex = index
            seen |= 1
            return true
        }
        let age = highest - index
        if age >= 64 || (seen & (1 << age)) != 0 { return false }
        seen |= (1 << age)
        return true
    }
}
