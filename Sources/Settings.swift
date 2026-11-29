import Foundation

struct StreamPreset: Codable, Equatable {
    let name: String
    let width: Int
    let height: Int
    let fps: Int
    let bitrateMbps: Int
    static let choices = [StreamPreset(name: "Low data", width: 640, height: 360, fps: 30, bitrateMbps: 3), StreamPreset(name: "Balanced", width: 1280, height: 720, fps: 30, bitrateMbps: 8), StreamPreset(name: "Performance", width: 1280, height: 720, fps: 60, bitrateMbps: 12), StreamPreset(name: "Full HD", width: 1920, height: 1080, fps: 60, bitrateMbps: 20)]
    static var selected: Int {
        get { guard UserDefaults.standard.object(forKey: "streamPreset") != nil else { return 1 }; let value = UserDefaults.standard.integer(forKey: "streamPreset"); return choices.indices.contains(value) ? value : 1 }
        set { if choices.indices.contains(newValue) { UserDefaults.standard.set(newValue, forKey: "streamPreset") } }
    }
}

// Minimal fixed H.264/SDR adapter for the upstream SDP helpers.
struct AppSettings {
    let preferredCodec = "H264"
    let preferredColorQuality = "8bit420"
    let hdrEnabled = false
}
enum StreamColorQuality: String {
    case eightBit420 = "8bit420"
    var bitDepth: Int { 8 }
}
struct StreamVideoProfile {
    let width: Int, height: Int, fps: Int, maxBitrateKbps: Int
    init(_ preset: StreamPreset) {
        width = preset.width; height = preset.height; fps = preset.fps; maxBitrateKbps = preset.bitrateMbps * 1000
    }
}
