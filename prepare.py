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
