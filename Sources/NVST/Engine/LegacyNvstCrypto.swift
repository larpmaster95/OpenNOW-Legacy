import Foundation
import OpenSSL

// Uses the pinned upstream OpenSSL library instead of iOS 13 CryptoKit.
// No plaintext is returned until EVP verifies the received GCM tag.
enum LegacyNvstCrypto {
    static func gcm(_ input: Data, key: Data, iv: Data, aad: Data, tag: Data? = nil) throws -> (bytes: Data, tag: Data) {
        guard key.count == 16 || key.count == 32 else { throw SrtpCryptoError.invalidKeyLength }
        guard iv.count == 12 else { throw SrtpCryptoError.invalidNonce }
        guard tag.map({ (4...16).contains($0.count) }) ?? true else { throw SrtpCryptoError.invalidTagLength }
        guard input.count <= Int(Int32.max)-16, aad.count <= Int(Int32.max), let ctx = EVP_CIPHER_CTX_new() else { throw SrtpCryptoError.cryptorError("GCM context") }
        defer { EVP_CIPHER_CTX_free(ctx) }
        let enc: Int32 = tag == nil ? 1 : 0
        let cipher = key.count == 16 ? EVP_aes_128_gcm() : EVP_aes_256_gcm()
        guard EVP_CipherInit_ex(ctx, cipher, nil, nil, nil, enc) == 1,
              EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, Int32(iv.count), nil) == 1,
              key.withUnsafeBytes({ k in iv.withUnsafeBytes { v in EVP_CipherInit_ex(ctx, nil, nil, k.bindMemory(to: UInt8.self).baseAddress, v.bindMemory(to: UInt8.self).baseAddress, enc) } }) == 1 else { throw SrtpCryptoError.cryptorError("GCM init") }
        var len: Int32 = 0
        if !aad.isEmpty {
            guard aad.withUnsafeBytes({ EVP_CipherUpdate(ctx, nil, &len, $0.bindMemory(to: UInt8.self).baseAddress, Int32(aad.count)) }) == 1 else { throw SrtpCryptoError.cryptorError("GCM AAD") }
        }
        var output = [UInt8](repeating: 0, count: input.count + 16)
        var moved: Int32 = 0
        if !input.isEmpty {
            guard input.withUnsafeBytes({ p in EVP_CipherUpdate(ctx, &output, &moved, p.bindMemory(to: UInt8.self).baseAddress, Int32(input.count)) }) == 1 else { throw SrtpCryptoError.cryptorError("GCM payload") }
        }
        if let tag = tag {
            var received = Array(tag)
            guard EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_TAG, Int32(received.count), &received) == 1 else { throw SrtpCryptoError.cryptorError("GCM tag") }
        }
        var final: Int32 = 0
        let ok = output.withUnsafeMutableBufferPointer { EVP_CipherFinal_ex(ctx, $0.baseAddress!.advanced(by: Int(moved)), &final) }
        guard ok == 1 else { output.withUnsafeMutableBytes { raw in OPENSSL_cleanse(raw.baseAddress, raw.count) }; throw SrtpCryptoError.authenticationFailed }
        var resultTag = [UInt8](repeating: 0, count: 16)
        if tag == nil {
            guard EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_GET_TAG, 16, &resultTag) == 1 else { throw SrtpCryptoError.cryptorError("GCM tag output") }
        }
        return (Data(output.prefix(Int(moved+final))), tag == nil ? Data(resultTag) : Data())
    }
    static func aes(_ input: Data, key: Data, iv: Data?) throws -> Data {
        guard key.count == 16 || key.count == 32, iv == nil || iv?.count == 16, input.count <= Int(Int32.max)-16, let ctx = EVP_CIPHER_CTX_new() else { throw SrtpCryptoError.invalidKeyLength }
        defer { EVP_CIPHER_CTX_free(ctx) }
        let cipher = iv == nil ? (key.count == 16 ? EVP_aes_128_ecb() : EVP_aes_256_ecb()) : (key.count == 16 ? EVP_aes_128_ctr() : EVP_aes_256_ctr())
        let nonce = iv ?? Data()
        guard key.withUnsafeBytes({ k in nonce.withUnsafeBytes { v in EVP_EncryptInit_ex(ctx,cipher,nil,k.bindMemory(to: UInt8.self).baseAddress,iv == nil ? nil : v.bindMemory(to: UInt8.self).baseAddress) } }) == 1,
              EVP_CIPHER_CTX_set_padding(ctx,0) == 1 else { throw SrtpCryptoError.cryptorError("AES init") }
        var output = [UInt8](repeating: 0, count: input.count+16), moved: Int32 = 0, final: Int32 = 0
        guard input.withUnsafeBytes({ EVP_EncryptUpdate(ctx,&output,&moved,$0.bindMemory(to: UInt8.self).baseAddress,Int32(input.count)) }) == 1,
              output.withUnsafeMutableBufferPointer({ EVP_EncryptFinal_ex(ctx,$0.baseAddress!.advanced(by:Int(moved)),&final) }) == 1 else { throw SrtpCryptoError.cryptorError("AES transform") }
        return Data(output.prefix(Int(moved+final)))
    }
    static func sha256(_ data: Data) -> Data {
        var out = [UInt8](repeating: 0, count: 32)
        _ = data.withUnsafeBytes { SHA256($0.bindMemory(to:UInt8.self).baseAddress, data.count, &out) }
        return Data(out)
    }
    static func hmacSHA1(_ data: Data, key: Data) -> Data {
        var out = [UInt8](repeating: 0, count: 20), length: UInt32 = 0
        let ok = key.withUnsafeBytes { k in data.withUnsafeBytes { d in HMAC(EVP_sha1(),k.baseAddress,Int32(key.count),d.bindMemory(to:UInt8.self).baseAddress,data.count,&out,&length) != nil } }
        return ok && length == 20 ? Data(out) : Data()
    }
}
