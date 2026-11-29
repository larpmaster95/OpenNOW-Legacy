import Foundation
// Host-only socket stand-ins. Tests supply a recorded control channel explicitly.
public final class NvstRtspConnection: NvstRtspControlChannel, @unchecked Sendable {
    public init(target: NvstRtspEndpoints.Target, timeout: TimeInterval, logger: (@Sendable (String)->Void)?) {}
    public func connect(sessionID:String?) throws { throw LegacyNvstRuntimeError.closed }
    public func request(method:String,uri:String,headers:[(String,String)],body:String)throws->NvstRtspResponse { throw LegacyNvstRuntimeError.closed }
    public func close() {}
}
enum NvstRoutedIPv4 { static func discover() -> String? { "192.0.2.1" } }
