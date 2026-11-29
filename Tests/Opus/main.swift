import Foundation
let decoder=try NvstOpusDecoder()
let packet=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
guard let samples=try decoder.decode(packet),samples.count==480,samples.allSatisfy({$0.isFinite}) else {fatalError("Wrong Opus frame shape")}
print("PASS: actual 5 ms Opus packet decoded into 480 stereo float samples")

for rejected in [Data(), Data(repeating: 0, count: 4097)] {
    let result = try decoder.decode(rejected)
    guard result == nil else { fatalError("Invalid packet size accepted") }
}
print("PASS: empty and oversized packets rejected")
for _ in 0..<16 {
    guard let samples = try decoder.decode(packet), samples.count == 480,
          samples.allSatisfy({ $0.isFinite }) else { fatalError("Repeated decode failed") }
}
print("PASS: repeated decoding with reusable PCM buffer")
