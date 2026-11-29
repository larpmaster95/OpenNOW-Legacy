import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Only private IPv4 LAN addresses; no cloud hosts, credentials, or arbitrary URLs.
struct RTCLabEndpoint {
    let base: URL
    let code: String
    init?(address: String, code: String) {
        let parts = address.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        let octets = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return nil }
        let nums = octets.compactMap { UInt8($0) }
        guard nums.count == 4, zip(octets, nums).allSatisfy({ String($0.1) == String($0.0) }) else { return nil }
        guard nums[0] == 10 || (nums[0] == 172 && (16...31).contains(nums[1])) || (nums[0] == 192 && nums[1] == 168) else { return nil }
        let port = parts.count == 2 ? Int(parts[1]) : 8765
        guard let p = port, (1...65535).contains(p) else { return nil }
        let key = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard key.utf8.count == 16, key.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        var c = URLComponents(); c.scheme = "http"; c.host = String(parts[0]); c.port = p
        guard let u = c.url else { return nil }; base = u; self.code = key
    }
    func request(answer: String? = nil) -> URLRequest? {
        var request = URLRequest(url: base.appendingPathComponent(answer == nil ? "offer" : "answer")); request.timeoutInterval = 12
        request.setValue(code, forHTTPHeaderField: "X-Lab-Code")
        if let s = answer {
            guard s.hasPrefix("v=0"), s.utf8.count <= 200000 else { return nil }
            request.httpMethod = "POST"; request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["type":"answer", "sdp":s]); guard request.httpBody != nil else { return nil }
        }
        return request
    }
    static func offer(_ data: Data) -> String? {
        guard data.count <= 240000, let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], object["type"] as? String == "offer", let s = object["sdp"] as? String, s.hasPrefix("v=0"), s.utf8.count <= 200000 else { return nil }
        return s
    }
}
