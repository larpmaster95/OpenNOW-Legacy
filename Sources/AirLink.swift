import Foundation
import Network
import CryptoKit
import GameController
import SwiftUI
import Darwin

/// One Wi-Fi peer for the lifetime of a foreground stream. No saved pairing secrets.
@MainActor
final class AirLink: ObservableObject {
    @Published private(set) var address = ""
    @Published private(set) var code = ""
    @Published private(set) var status = "Off"
    @Published private(set) var paired = false
    private var listener: NWListener?
    private var peer: NWConnection?
    private var watchdog: Task<Void, Never>?
    private var lastFrame = 0.0
    private var sessionKey: SymmetricKey?
    private var sequence: UInt64 = 0
    private var held = Set<String>()
    private var buttons = Set<Int>()
    private weak var input: NativeStreamInputBridge?
    var acceptsInput: () -> Bool = { false }
    var connected: () -> Void = {}

    private static func wifiAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(first) }
        var current = list
        while let item = current?.pointee {
            current = item.ifa_next
            guard String(cString: item.ifa_name) == "en0", let addr = item.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                           nil, 0, NI_NUMERICHOST) == 0 { return String(cString: host) }
        }
        return nil
    }

    func start(input: NativeStreamInputBridge) {
        stop()
        guard let ip = Self.wifiAddress() else { status = "Join Wi-Fi on your iPad first"; return }
        self.input = input
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        options.maximumMessageSize = 512
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.requiredInterfaceType = .wifi
        params.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        do {
            let service = try NWListener(using: params, on: 49716)
            listener = service
            let alphabet = Array("23456789ABCDEFGHJKLMNPQRSTUVWXYZ")
            code = (0..<5).map { _ in String((0..<4).map { _ in alphabet.randomElement()! }) }.joined(separator: "-")
            status = "Starting…"
            service.stateUpdateHandler = { [weak self, weak service] state in
                DispatchQueue.main.async {
                    guard let self, let service, self.listener === service else { return }
                    switch state {
                    case .ready:
                        self.address = ip
                        self.status = "Waiting for PC"
                    case .failed: self.stop("Check Local Network access and Wi-Fi")
                    default: break
                    }
                }
            }
            service.newConnectionHandler = { [weak self, weak service] connection in
                DispatchQueue.main.async {
                    guard let self, let service, self.listener === service, self.peer == nil else {
                        connection.cancel()
                        return
                    }
                    self.accept(connection)
                }
            }
            service.start(queue: .main)
            lastFrame = ProcessInfo.processInfo.systemUptime
            watchdog = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard !Task.isCancelled, let self else { return }
                    let age = ProcessInfo.processInfo.systemUptime - self.lastFrame
                    if !self.acceptsInput() || age > 1 { self.releaseAll() }
                    let deadline: Double = self.paired ? 4 : (self.peer == nil ? 180 : 8)
                    if age > deadline { self.stop("Link timed out • start again"); return }
                }
            }
        } catch { stop("Could not start PC Link") }
    }

    private func accept(_ connection: NWConnection) {
        peer = connection
        lastFrame = ProcessInfo.processInfo.systemUptime
        status = "Checking pairing code…"
        let secret = Data(code.replacingOccurrences(of: "-", with: "").utf8)
        let challenge = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        let proof = HMAC<SHA256>.authenticationCode(for: challenge, using: SymmetricKey(data: secret))
        sessionKey = SymmetricKey(data: SHA256.hash(data: secret + challenge))
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            DispatchQueue.main.async {
                guard let self, let connection, self.peer === connection else { return }
                switch state {
                case .ready:
                    self.send(challenge + Data(proof), to: connection)
                    self.read(connection)
                case .failed, .cancelled: self.stop("Disconnected")
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func send(_ data: Data, to connection: NWConnection) {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .binary)
        let context = NWConnection.ContentContext(identifier: "air", metadata: [metadata])
        connection.send(content: data, contentContext: context, isComplete: true,
                        completion: .contentProcessed { _ in })
    }

    private func read(_ connection: NWConnection) {
        connection.receiveMessage { [weak self, weak connection] data, context, _, error in
            DispatchQueue.main.async {
                guard let self, let connection, self.peer === connection else { return }
                let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
                guard error == nil, meta?.opcode == .binary, let data, (17...160).contains(data.count),
                      let key = self.sessionKey else { self.stop("Disconnected"); return }
                do {
                    var count = self.sequence.bigEndian
                    let iv = Data(repeating: 0, count: 4) + withUnsafeBytes(of: &count) { Data($0) }
                    let box = try AES.GCM.SealedBox(combined: iv + data)
                    let message = try AES.GCM.open(box, using: key)
                    self.sequence += 1
                    self.lastFrame = ProcessInfo.processInfo.systemUptime
                    let line = String(decoding: message, as: UTF8.self)
                    if !self.paired {
                        guard line == "hello" else { self.stop("Pairing failed"); return }
                        self.paired = true
                        self.status = "Connected"
                        self.connected()
                        self.send(Data([1]), to: connection)
                    } else if self.acceptsInput() {
                        self.route(line)
                    } else { self.releaseAll() }
                    self.read(connection)
                } catch { self.stop("Pairing error • start again") }
            }
        }
    }

    private var modifiers: UInt16 {
        var flags: UInt16 = 0
        if held.contains("ShiftLeft") || held.contains("ShiftRight") { flags |= 1 }
        if held.contains("ControlLeft") || held.contains("ControlRight") { flags |= 2 }
        if held.contains("AltLeft") || held.contains("AltRight") { flags |= 4 }
        if held.contains("MetaLeft") || held.contains("MetaRight") { flags |= 8 }
        return flags
    }

    private func key(_ name: String, down: Bool) {
        guard let gc = Self.keys[name], let mapping = NativeStreamKeyboardMapper.mapping(for: gc),
              held.contains(name) != down else { return }
        if down { held.insert(name) } else { held.remove(name) }
        input?.sendKey(mapping: mapping, pressed: down, modifiers: modifiers)
    }

    func releaseAll() {
        for name in held { key(name, down: false) }
        for button in buttons { input?.sendMouseButton(button, pressed: false) }
        buttons.removeAll()
    }

    private func route(_ line: String) {
        if line == "ping" { return }
        if line == "reset" { releaseAll(); return }
        let p = line.split(separator: " ")
        guard p.count == 3 else { return }
        if p[0] == "k", p[2] == "0" || p[2] == "1" {
            key(String(p[1]), down: p[2] == "1")
            return
        }
        guard let x = Int(p[1]), let y = Int(p[2]), (-4096...4096).contains(x), (-4096...4096).contains(y) else { return }
        switch p[0] {
        case "m": input?.coalesceMouse(dx: CGFloat(x), dy: CGFloat(y))
        case "b" where (1...5).contains(x) && (y == 0 || y == 1):
            guard buttons.contains(x) != (y == 1) else { return }
            if y == 1 { buttons.insert(x) } else { buttons.remove(x) }
            input?.sendMouseButton(x, pressed: y == 1)
        case "w": input?.sendMouseWheel(delta: x)
        default: break
        }
    }

    func stop(_ reason: String = "Off") {
        releaseAll()
        watchdog?.cancel()
        watchdog = nil
        peer?.cancel()
        peer = nil
        listener?.cancel()
        listener = nil
        sessionKey = nil
        sequence = 0
        code = ""
        address = ""
        paired = false
        status = reason
    }

    private static let keys: [String: GCKeyCode] = [
        "KeyA": .keyA,
        "KeyB": .keyB,
        "KeyC": .keyC,
        "KeyD": .keyD,
        "KeyE": .keyE,
        "KeyF": .keyF,
        "KeyG": .keyG,
        "KeyH": .keyH,
        "KeyI": .keyI,
        "KeyJ": .keyJ,
        "KeyK": .keyK,
        "KeyL": .keyL,
        "KeyM": .keyM,
        "KeyN": .keyN,
        "KeyO": .keyO,
        "KeyP": .keyP,
        "KeyQ": .keyQ,
        "KeyR": .keyR,
        "KeyS": .keyS,
        "KeyT": .keyT,
        "KeyU": .keyU,
        "KeyV": .keyV,
        "KeyW": .keyW,
        "KeyX": .keyX,
        "KeyY": .keyY,
        "KeyZ": .keyZ,
        "Digit0": .zero,
        "Digit1": .one,
        "Digit2": .two,
        "Digit3": .three,
        "Digit4": .four,
        "Digit5": .five,
        "Digit6": .six,
        "Digit7": .seven,
        "Digit8": .eight,
        "Digit9": .nine,
        "F1": .F1,
        "F2": .F2,
        "F3": .F3,
        "F4": .F4,
        "F5": .F5,
        "F6": .F6,
        "F7": .F7,
        "F8": .F8,
        "F9": .F9,
        "F10": .F10,
        "F11": .F11,
        "F12": .F12,
        "ControlLeft": .leftControl,
        "ShiftLeft": .leftShift,
        "AltLeft": .leftAlt,
        "MetaLeft": .leftGUI,
        "ControlRight": .rightControl,
        "ShiftRight": .rightShift,
        "AltRight": .rightAlt,
        "MetaRight": .rightGUI,
        "ArrowUp": .upArrow,
        "ArrowDown": .downArrow,
        "ArrowLeft": .leftArrow,
        "ArrowRight": .rightArrow,
        "Escape": .escape,
        "Tab": .tab,
        "Backslash": .backslash,
        "Semicolon": .semicolon,
        "Quote": .quote,
        "Comma": .comma,
        "Period": .period,
        "Slash": .slash,
        "CapsLock": .capsLock,
        "PrintScreen": .printScreen,
        "ScrollLock": .scrollLock,
        "Pause": .pause,
        "Insert": .insert,
        "Home": .home,
        "PageUp": .pageUp,
        "End": .end,
        "PageDown": .pageDown,
        "Enter": .returnOrEnter,
        "Backspace": .deleteOrBackspace,
        "Space": .spacebar,
        "Minus": .hyphen,
        "Equal": .equalSign,
        "BracketLeft": .openBracket,
        "BracketRight": .closeBracket,
        "Backquote": .graveAccentAndTilde,
        "Delete": .deleteForward,
        "NumpadEnter": .keypadEnter,
        "ContextMenu": .application,
    ]
}

struct AirLinkPanel: View {
    @ObservedObject var link: AirLink
    let input: NativeStreamInputBridge
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(link.status, systemImage: link.paired ? "checkmark.circle.fill" : "desktopcomputer")
                        .foregroundStyle(link.paired ? Color.mint : Color.primary)
                    if link.code.isEmpty {
                        Button("Start PC Link") { link.start(input: input) }
                    } else {
                        if !link.paired {
                            Text(link.address).font(.title2.monospacedDigit())
                            Text(link.code).font(.headline.monospaced()).minimumScaleFactor(0.65).lineLimit(1)
                        }
                        Button("Disconnect", role: .destructive) { link.stop() }
                    }
                } footer: {
                    Text("Use a trusted Wi-Fi network. The code expires after three minutes. Leaving the app ends the link.")
                }
                Section("Play from your PC") {
                    Text("1. Open AirLink.html from this release in Chrome or Edge on the same network.")
                    Text("2. Enter the iPad address and code. Allow local network access on both devices.")
                    Text("3. Close this sheet and the stream menu. Click Capture on your PC. Press Esc to release, or F8 to send Escape to the game.")
                    Text("For touch-first games, enable Desktop input in Air Deck before launching.")
                }
            }
            .navigationTitle("PC Link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}
