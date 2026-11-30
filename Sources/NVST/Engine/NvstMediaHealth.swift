import Foundation

// Scalar, redacted observations only. Never include endpoints, packet contents or keys.
struct NvstMediaHealth {
    var dtls = false, control = false, feedback = false, input = false
    var sctpPackets: UInt64 = 0
    var bundleVideoCandidates: UInt64 = 0
    var bundleStun: UInt64 = 0, bundleDTLSPackets: UInt64 = 0, bundlePunches: UInt64 = 0, bundleSendFailures: UInt64 = 0
    var udp = 0, stunOK = 0, rtp = 0, punches = 0, sendErrors = 0, sendErrno: Int32 = 0
    var authenticatedPunchReplies = 0
    var authenticated: UInt64 = 0, unprotectErrors: UInt64 = 0, parseErrors: UInt64 = 0, replayErrors: UInt64 = 0
    var frames: UInt64 = 0, keyframes: UInt64 = 0, missingSets = 0
    var submitted: UInt64 = 0, decoded: UInt64 = 0, rendered: UInt64 = 0, rejected: UInt64 = 0
    var decoderStatus: Int32 = 0, decoderFailure = "none"
    var audioPackets: UInt64 = 0, audioSamples: UInt64 = 0
    var play = "not reached"
    var route = "not reached", prePlay = "not reached"

    var diagnosis: String {
        if rendered > 0 { return "Video previously delivered; check frame stall." }
        if decoded > 0 { return "Decoder returned video; check frame delivery/rendering." }
        if submitted > 0 || rejected > 0 { return "H.264 access units reached VideoToolbox; inspect decoder output/status." }
        if frames > 0 { return "Compressed frames reached the pipeline; check keyframe/SPS/PPS and queue." }
        if authenticated > 0 { return "Video packets accepted; frame reassembly has not produced an access unit." }
        if rtp > 0 { return "UDP media arrived but no video packet was accepted; inspect SRTP or packet parsing." }
        if !dtls { return "DTLS not established and no video RTP; inspect bundle/UDP connectivity." }
        if !control { return "DTLS connected but control channel not open; inspect SCTP." }
        if bundleVideoCandidates > 0 && udp == 0 { return "Possible Mjolnir traffic on the bundle instead of the dedicated video socket; shared video routing is not implemented." }
        if udp == 0 { return "No datagrams received on the video socket; inspect negotiated UDP path." }
        return "Video socket received non-video traffic only; inspect relay and stream startup."
    }

    var compact: String {
        "DTLS \(dtls ? "OK" : "waiting") • control \(control ? "open" : "waiting") • feedback \(feedback ? "open" : "waiting")\nUDP \(udp) • RTP \(rtp) • accepted \(authenticated) • frames \(frames) • decoded \(decoded)"
    }

    var report: String {
        """
        \(diagnosis)
        RTSP: \(play) • pre-PLAY: \(prePlay)
        Video route: \(route)
        Bundle: DTLS=\(dtls) control=\(control) feedback=\(feedback) input=\(input) SCTP packets=\(sctpPackets)
        Bundle UDP: STUN=\(bundleStun) DTLS packets=\(bundleDTLSPackets) punches=\(bundlePunches) send failures=\(bundleSendFailures) video candidates=\(bundleVideoCandidates)
        Video UDP: total=\(udp) STUN OK=\(stunOK) authenticated video punches=\(authenticatedPunchReplies) RTP=\(rtp) punches=\(punches) send failures=\(sendErrors) errno=\(sendErrno)
        Video SRTP: accepted=\(authenticated) unprotect failures=\(unprotectErrors) parse failures=\(parseErrors) replay=\(replayErrors)
        Frame assembly: frames=\(frames) keyframes=\(keyframes) missing parameter sets=\(missingSets)
        VideoToolbox: submitted=\(submitted) decoded=\(decoded) delivered=\(rendered) failures=\(rejected) last status=\(decoderStatus) stage=\(decoderFailure)
        Audio: packets=\(audioPackets) samples=\(audioSamples)
        """
    }
}
