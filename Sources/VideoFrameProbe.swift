import Foundation
import WebRTC

final class VideoFrameProbe: NSObject, RTCVideoRenderer {
    private let lock=NSLock()
    private var frames=0, width=0, height=0
    func setSize(_ size: CGSize) {}
    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame=frame else{return}; lock.lock(); frames += 1; width=Int(frame.width); height=Int(frame.height); lock.unlock()
    }
    func snapshot() -> (Int,Int,Int) { lock.lock(); defer{lock.unlock()}; return (frames,width,height) }
}
