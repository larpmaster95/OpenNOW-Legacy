"""Apply Air changes to a fresh checkout of the pinned upstream revision."""
from pathlib import Path

root = Path("upstream/ios/OpenNOWiOS")
project = root / "OpenNOWiOS.xcodeproj/project.pbxproj"
project.write_text(project.read_text().replace("com.opencloudgaming.opennow", "io.github.larpmaster95.opennowair"))
# The iOS 27-only Dynamic Island width environment key is absent in Xcode 26.
widget = root / "OpenNOWWidget/QueueLiveActivityWidget.swift"
code = widget.read_text()
start = code.index("if #available(iOS 27.0, *)")
end = code.index("if leading {\n            QueueStatusEmblem", start)
widget.write_text(code[:start] + code[end:])

import plistlib
import shutil

app = root / "OpenNOWiOS"


def edit(name, before, after):
    path = app / (name + ".swift")
    text = path.read_text()
    if text.count(before) != 1:
        raise RuntimeError(f"Upstream changed in {name}: {before!r}")
    path.write_text(text.replace(before, after))


# Register the two files in the same group and app target as StreamerView.
text = project.read_text()
for idx, source in enumerate(sorted(Path("Sources").glob("*.swift")), 1):
    shutil.copyfile(source, app / source.name)
    lines = []
    for line in text.splitlines(keepends=True):
        lines.append(line)
        if "/* StreamerView.swift" in line:
            lines.append(line.replace("StreamerView.swift", source.name)
                         .replace("BB000000000000000000001A", f"A1F{idx:021X}")
                         .replace("BB000000000000000000000A", f"A2F{idx:021X}"))
    text = "".join(lines)
    assert text.count(source.name) == 6, source
project.write_text(text)

info = app / "Info.plist"
data = plistlib.loads(info.read_bytes())
data["CFBundleDisplayName"] = "OpenNOW Air"
data["NSLocalNetworkUsageDescription"] = "PC Link receives keyboard and mouse input from your paired PC during a game on Wi-Fi."
info.write_bytes(plistlib.dumps(data, sort_keys=False))

edit("OpenNOWStore", "Self.loadSettings(from: defaults) ?? .default",
     "Self.loadSettings(from: defaults) ?? AirProfile.initial")
edit("HomeView", "            let remoteSessions = store.resumableSessions.map { candidate in",
     "            AirDeck()\n            let remoteSessions = store.resumableSessions.map { candidate in")
edit("SettingsView", "    private var streamQualitySection: some View {\n        Section {",
     "    private var streamQualitySection: some View {\n        Section {\n            AirDeck()")
edit("NativeStreamInput", "private func coalesceMouse(dx:", "func coalesceMouse(dx:")


def stream(before, after):
    edit("StreamerView", before, after)


stream("    @State private var keyboardPresented = false",
       "    @State private var keyboardPresented = false\n    @State private var linkPresented = false")
stream("                if keyboardPresented { keyboardPresented = false }",
       """                if linkPresented { linkPresented = false }
                else if keyboardPresented { keyboardPresented = false }""")
stream("} else if !keyboardPresented && !controllerMappingsPresented", "} else if !linkPresented && !keyboardPresented && !controllerMappingsPresented")
stream("        .sheet(isPresented: $keyboardPresented) {",
       """        .sheet(isPresented: $linkPresented) {
            AirLinkPanel(link: coordinator.airLink, input: coordinator.inputBridge)
        }
        .sheet(isPresented: $keyboardPresented) {""")
stream('                NativeStreamActionRow(title: "Mouse & touch input",',
       '''                NativeStreamActionRow(title: "PC Link", value: coordinator.airLink.paired ? "Connected" : "Keyboard & mouse", actionLabel: "Open") {
                    linkPresented = true
                }
                NativeStreamActionRow(title: "Mouse & touch input",''')
stream("    let inputBridge = NativeStreamInputBridge()", """    let inputBridge = NativeStreamInputBridge()
    let airLink = AirLink()""")
stream("        inputBridge.sink = self", """        inputBridge.sink = self
        airLink.acceptsInput = { [weak self] in
            guard let self else { return false }
            return !self.stopped && self.videoActive && self.canCaptureScreenTouches
        }
        airLink.connected = { [weak self] in
            guard let self else { return }
            self.streamInputMode = .keyboardMouse
            self.pendingInputModePrompt = nil
            self.inputModePrompt = nil
            self.objectWillChange.send()
        }""")
stream("        didSet { inputBridge.setControllerHUDActive(controlsPanelVisible) }",
       """        didSet {
            if controlsPanelVisible { airLink.releaseAll() }
            inputBridge.setControllerHUDActive(controlsPanelVisible)
        }""")
stream("    func handleScenePhase(_ phase: ScenePhase) {",
       """    func handleScenePhase(_ phase: ScenePhase) {
        if phase != .active { airLink.releaseAll() }
        if phase == .background { airLink.stop() }""")
stream("    func stop() {\n        guard !stopped else { return }",
       "    func stop() {\n        guard !stopped else { return }\n        airLink.stop()")
stream("        videoActive = false\n        renderedFrameCount",
       "        airLink.releaseAll()\n        videoActive = false\n        renderedFrameCount")
stream("        isPictureInPictureActive = active",
       "        if active { airLink.stop() }\n        isPictureInPictureActive = active")
