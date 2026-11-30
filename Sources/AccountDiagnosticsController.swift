import UIKit

final class AccountDiagnosticsController: UIViewController {
    private let report = UITextView()
    private var generation = UUID()
    private var api: CloudAPI?
    override func viewDidLoad() {
        super.viewDidLoad(); title = "Account diagnostics"; view.backgroundColor = background
        navigationItem.largeTitleDisplayMode = .never
        report.backgroundColor = background; report.textColor = .white; report.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        report.isEditable = false; report.isSelectable = true; report.textContainerInset = UIEdgeInsets(top: 18, left: 12, bottom: 24, right: 12)
        report.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(report)
        NSLayoutConstraint.activate([report.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), report.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor), report.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor), report.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor)])
        navigationItem.rightBarButtonItems = [UIBarButtonItem(title: "Refresh", style: .plain, target: self, action: #selector(refresh)), UIBarButtonItem(title: "Copy", style: .plain, target: self, action: #selector(copyReport))]
        refresh()
    }
    @objc private func copyReport() { UIPasteboard.general.string = report.text }
    @objc private func refresh() {
        generation = UUID(); let current = generation
        report.text = "Checking saved authorization…"
        LegacyAccount.auth.fresh { [weak self] result in
            guard let self = self, self.generation == current else { return }
            switch result {
            case .success(let tokens): self.read(tokens, current: current)
            case .failure(let error): self.report.text = error.localizedDescription + "\nSign in again on the Account tab."; self.api = nil
            }
        }
    }
    private func read(_ tokens: LegacyTokens, current: UUID) {
        let device = UserDefaults.standard.string(forKey: "legacyDeviceIdentifier") ?? UUID().uuidString
        UserDefaults.standard.set(device, forKey: "legacyDeviceIdentifier")
        let client = CloudAPI(tokens, device: device); api = client
        report.text = "Reading NVIDIA account information…"
        let scope = AccountDiagnosticsWire.scopeSummary(tokens.grantedScope)
        client.accountDiagnostics { [weak self] text in
            guard let self = self, self.generation == current, LegacyAccount.load()?.accessToken == tokens.accessToken else { return }
            self.report.text = "OpenNOW Legacy 0.7.5\nRead-only account diagnostics\nNative iOS / WebRTC\n\n" + scope + "\nRefresh credential: " + (tokens.refreshToken == nil ? "not supplied" : "provider supplied") + "\nClient credential: " + AuthLifecycle.clientSummary(tokens) + "\nRenewal: " + LegacyAccount.auth.lastOutcome + "\n\n" + text + "\n\nRecent protocol activity (redacted):\n" + ProtocolTrace.shared.report() + "\n\nThese checks do not grant access. NVIDIA may still reject a session for this device or game. Check account and storefront settings using the official client."
            self.report.setContentOffset(.zero, animated: false)
        }
    }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); if isMovingFromParent { generation = UUID(); api = nil } }
}
