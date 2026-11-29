import Foundation

// Only block explicit provider denials. Unknown metadata stays unknown.
enum LaunchReadiness {
    static func restriction(_ variant: LaunchVariant) -> String? {
        if variant.libraryStatus == "NOT_OWNED" { return "NVIDIA reports that this store version is not owned. Check your library in the official client." }
        if variant.librarySelected == false { return "This store version is not selected in your NVIDIA library. Choose the version in the official client, then refresh." }
        if variant.playStatus == "NOT_PLAYABLE" { return "NVIDIA reports that this store version is not playable." }
        switch variant.availability {
        case "PATCHING": return "This store version is being patched. Try again later."
        case "SERVER_MAINTENANCE": return "This store version is under maintenance. Try again later."
        default: return nil
        }
    }
    static func summary(_ variant: LaunchVariant) -> String {
        let selection = variant.librarySelected.map { $0 ? "yes" : "no" } ?? "unknown"
        return "Variant availability: \(AccountDiagnosticsWire.label(variant.availability) ?? "unknown") • Selected in library: \(selection) • Variant play status: \(AccountDiagnosticsWire.label(variant.playStatus) ?? "unknown")"
    }
}
