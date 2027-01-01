import SwiftUI
import GameController

enum AirProfile: String, CaseIterable {
    case classic = "Air 4:3"
    case fast = "Widescreen"
    case saver = "Low data"

    var resolution: String { self == .fast ? "1280x720" : "1024x768" }
    var fps: Int { self == .saver ? 30 : 60 }
    var rate: Int { self == .saver ? 5 : (self == .fast ? 12 : 10) }
    var symbol: String { self == .saver ? "leaf.fill" : (self == .fast ? "rectangle.wide" : "ipad.landscape") }
    var detail: String { "\(resolution)  ·  \(fps) fps  ·  \(rate) Mbps" }

    func applying(to original: AppSettings) -> AppSettings {
        var s = original
        s.streamPreset = .custom
        s.preferredAspectRatio = self == .fast ? "16:9" : "4:3"
        s.preferredResolution = resolution
        s.preferredFPS = fps
        s.preferredCodec = "H264"
        s.preferredColorQuality = StreamColorQuality.eightBit420.rawValue
        s.hdrEnabled = false
        s.metal4Enabled = false
        s.metalFXUpscalingEnabled = false
        s.metalFXQualityPreset = .manual
        s.streamSharpeningEnabled = false
        s.streamerPreferences.stretchStreamToFill = false
        s.maxBitrateMbps = rate
        s.normalizeStreamDefaults()
        return s
    }

    static var initial: AppSettings {
        var s = classic.applying(to: .default)
        s.streamStatsMetrics.packetLoss = true
        s.streamStatsMetrics.displayedFPS = true
        s.consoleHomeEnabled = true
        s.mouseAcceleration = 0
        return s
    }
}

struct AirDeck: View {
    @EnvironmentObject private var store: OpenNOWStore
    @State private var open = false
    @State private var previous: AppSettings?
    @State private var saved: AppSettings?
    @State private var testing = false
    @State private var desktopPrevious: NativeTouchMode = .automatic
    private let mint = Color(red: 0.41, green: 1, blue: 0.79)
    private let ink = Color(red: 0.045, green: 0.08, blue: 0.14)

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "slider.horizontal.3").font(.title3.bold())
                    .foregroundStyle(ink).frame(width: 44, height: 44).background(mint, in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text("Air Deck").font(.headline)
                    Text("\(store.settings.preferredResolution)  ·  \(store.settings.preferredFPS) fps  ·  \(store.settings.preferredCodec)")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.78))
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(mint)
            }
            .padding(16).foregroundStyle(.white)
            .background(LinearGradient(colors: [ink, Color(red: 0.05, green: 0.25, blue: 0.28)],
                                       startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $open) { panel }
    }

    private func change(_ mutate: (inout AppSettings) -> Void) {
        var next = store.settings
        mutate(&next)
        store.settings = next
        store.persistSettings()
    }

    private var panel: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(AirProfile.allCases, id: \.rawValue) { profile in
                        Button {
                            previous = store.settings
                            change { $0 = profile.applying(to: $0) }
                            saved = store.settings
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: profile.symbol).font(.title2).frame(width: 32).foregroundStyle(mint)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(profile.rawValue).font(.headline)
                                    Text(profile.detail).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if profile.applying(to: store.settings) == store.settings {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(mint)
                                }
                            }.padding(.vertical, 6)
                        }.tint(.white)
                    }
                    if let previous, saved == store.settings {
                        Button("Undo profile change") {
                            store.settings = previous
                            store.persistSettings()
                            self.previous = nil
                        }
                    }
                } header: { Text("Next stream") } footer: {
                    Text("H.264 SDR with video effects off. Air 4:3 matches the iPad screen. Use Widescreen if a game adds black bars. A game-specific profile can take priority.")
                }
                if store.settings.maxBitrateMbps > 0 {
                    let gb = Double(store.settings.maxBitrateMbps) * 0.45
                    Label(String(format: "At the video cap • %.2f GB per hour", gb), systemImage: "antenna.radiowaves.left.and.right")
                        .font(.subheadline)
                }
                Section {
                    Toggle("Desktop input", isOn: Binding(get: {
                        store.settings.touch.nativeTouchMode == .never
                    }, set: { on in
                        if on { desktopPrevious = store.settings.touch.nativeTouchMode }
                        change { $0.touch.nativeTouchMode = on ? .never : desktopPrevious }
                    }))
                    Toggle("Controller passthrough", isOn: Binding(get: {
                        store.settings.streamerPreferences.physicalControllerPassthrough
                    }, set: { on in change { $0.streamerPreferences.physicalControllerPassthrough = on } }))
                    DisclosureGroup("Test controller", isExpanded: $testing) {
                        if testing { AirControllerTest() }
                    }
                } header: { Text("Input") } footer: {
                    Text("Desktop input disables native game touch. To use a computer, open Stream Controls → PC Link after launch. Finger mouse and gamepads still work.")
                }
                Section("After play") {
                    Toggle("Show session report", isOn: Binding(get: {
                        store.settings.showSessionReportAfterStream
                    }, set: { on in change { $0.showSessionReportAfterStream = on } }))
                }
            }
            .navigationTitle("Air Deck")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { open = false } } }
        }.tint(mint).preferredColorScheme(.dark)
    }
}

private struct AirControllerTest: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.06)) { _ in
            if let controller = GCController.controllers().first(where: { $0.extendedGamepad != nil }),
               let pad = controller.extendedGamepad {
                VStack(spacing: 12) {
                    Text(controller.vendorName ?? "Connected").font(.headline)
                    HStack(spacing: 20) {
                        stick(pad.leftThumbstick)
                        VStack {
                            ProgressView("LT", value: pad.leftTrigger.value)
                            ProgressView("RT", value: pad.rightTrigger.value)
                        }
                        stick(pad.rightThumbstick)
                    }
                    HStack {
                        ForEach(["A", "B", "X", "Y", "LB", "RB"].indices, id: \.self) { i in
                            let button = [pad.buttonA, pad.buttonB, pad.buttonX, pad.buttonY, pad.leftShoulder, pad.rightShoulder][i]
                            Text(["A", "B", "X", "Y", "LB", "RB"][i]).font(.caption.bold())
                                .frame(width: 32, height: 32)
                                .background(button.isPressed ? Color.mint : Color.gray.opacity(0.3), in: Circle())
                                .foregroundStyle(button.isPressed ? Color.black : Color.white)
                        }
                    }
                }.padding(.vertical, 10)
            } else { Text("Pair a gamepad in iPad Settings → Bluetooth to see inputs here.") }
        }
    }

    private func stick(_ pad: GCControllerDirectionPad) -> some View {
        Circle().stroke(.secondary).frame(width: 60, height: 60)
            .overlay(Circle().fill(.mint).frame(width: 12, height: 12)
                .offset(x: CGFloat(pad.xAxis.value) * 24, y: -CGFloat(pad.yAxis.value) * 24))
    }
}
