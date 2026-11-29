import UIKit
import AVFoundation

/// Offline device-level test; does not make a cloud request or test WebRTC transport.
final class LocalMediaTestController: UIViewController {
    private let surface = UIView(), pad = TouchGamepad(frame: .zero), status = UILabel(), encoder = LegacyPadEncoder()
    private let layer = AVPlayerLayer()
    private var player: AVPlayer?, observer: NSObjectProtocol?, ticker: Timer?, packets = 0
    private var state = LegacyPadState(), audioReady = false, started = false, muted = false
    override func viewDidLoad() {
        super.viewDidLoad(); title = "Local media test"; view.backgroundColor = background; navigationItem.largeTitleDisplayMode = .never
        surface.backgroundColor = .black; layer.videoGravity = .resizeAspect; surface.layer.addSublayer(layer)
        surface.translatesAutoresizingMaskIntoConstraints = false; pad.translatesAutoresizingMaskIntoConstraints = false; status.translatesAutoresizingMaskIntoConstraints = false
        status.textColor = .white; status.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular); status.numberOfLines = 0; status.textAlignment = .center
        view.addSubview(surface); view.addSubview(pad); view.addSubview(status)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([surface.leadingAnchor.constraint(equalTo: safe.leadingAnchor), surface.trailingAnchor.constraint(equalTo: safe.trailingAnchor),surface.topAnchor.constraint(equalTo: safe.topAnchor),surface.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -8),pad.leadingAnchor.constraint(equalTo: surface.leadingAnchor),pad.trailingAnchor.constraint(equalTo: surface.trailingAnchor),pad.topAnchor.constraint(equalTo: surface.topAnchor),pad.bottomAnchor.constraint(equalTo: surface.bottomAnchor),status.leadingAnchor.constraint(equalTo: safe.leadingAnchor,constant: 8),status.trailingAnchor.constraint(equalTo: safe.trailingAnchor,constant: -8),status.bottomAnchor.constraint(equalTo: safe.bottomAnchor,constant: -8),status.heightAnchor.constraint(equalToConstant: 110)])
        pad.onChange = { [weak self] value in guard let self = self else { return }; self.state = value; self.packets += 1; self.updateStatus() }
        navigationItem.rightBarButtonItems = [UIBarButtonItem(title:"Mute",style:.plain,target:self,action:#selector(toggleMute)), UIBarButtonItem(title:"Reset",style:.plain,target:self,action:#selector(resetPad))]
        status.text = "Offline test • No NVIDIA connection"
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); layer.frame = surface.bounds }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated); guard !started else { return }; started = true
        if let url = Bundle.main.url(forResource:"LegacyTestClip",withExtension:"mp4") {
            do { try AVAudioSession.sharedInstance().setCategory(.playback, mode:.moviePlayback, options: []); try AVAudioSession.sharedInstance().setActive(true); audioReady = true } catch { audioReady = false }
            let p = AVPlayer(url:url); player=p; layer.player=p; p.volume=0.2; p.isMuted=muted
            observer = NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:p.currentItem,queue:.main) { [weak p] _ in p?.seek(to:.zero); p?.play() }; p.play()
        }
        ticker = Timer.scheduledTimer(withTimeInterval:0.5,repeats:true) { [weak self] _ in self?.updateStatus() }; updateStatus()
    }
    private func updateStatus() {
        let video = layer.isReadyForDisplay ? "frame ready" : (player == nil ? "asset missing" : (player?.currentItem?.status == .failed ? "failed" : "waiting"))
        let packet = encoder.packet(state,partial:false)
        status.text = "Offline H.264/AAC test (not WebRTC)\nVideo: \(video) • Audio: \(muted ? "muted" : (audioReady ? "listen for tone" : "unavailable"))\nTouch changes: \(packets) • Packet: \(packet.count) bytes\nButtons: \(String(state.buttons,radix:16)) • L: \(state.lx),\(state.ly) R: \(state.rx),\(state.ry)\nTriggers: \(state.lt),\(state.rt)"
    }
    @objc private func toggleMute() { muted.toggle(); player?.isMuted=muted; navigationItem.rightBarButtonItems?.first?.title=muted ? "Unmute" : "Mute"; updateStatus() }
    @objc private func resetPad() { pad.reset(); packets=0; updateStatus() }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated); ticker?.invalidate(); ticker=nil; player?.pause(); layer.player=nil; player=nil
        if let observer=observer { NotificationCenter.default.removeObserver(observer); self.observer=nil }
        if audioReady { try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation) }; audioReady=false; started=false
    }
}
