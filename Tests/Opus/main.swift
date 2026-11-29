import Foundation
let decoder=try NvstOpusDecoder()
let packet=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
guard let samples=try decoder.decode(packet),samples.count==480,samples.allSatisfy({$0.isFinite}) else {fatalError("Wrong Opus frame shape")}
print("PASS: actual 5 ms Opus packet decoded into 480 stereo float samples")
