import UIKit
import Security
import SafariServices

// Tokens remain in the device-only Keychain, never in UserDefaults or logs.
enum LegacyAccount {
    static let auth = AuthCoordinator(load: { LegacyAccount.load() }, save: { try LegacyAccount.save($0) }, invalidate: { try LegacyAccount.removeStored() })
    private static var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "org.opennowlegacy.client", kSecAttrAccount as String: "nvidia"] }
    static func load() -> LegacyTokens? {
        var request = query; request[kSecReturnData as String] = true; request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &value) == errSecSuccess, let data = value as? Data else { return nil }
        return try? JSONDecoder().decode(LegacyTokens.self, from: data)
    }
    static func save(_ tokens: LegacyTokens) throws {
        let attributes: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(tokens), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return }
        if status == errSecItemNotFound {
            var item = query; attributes.forEach { item[$0.key] = $0.value }
            if SecItemAdd(item as CFDictionary, nil) == errSecSuccess { return }
        }
        throw LoginError.storage
    }
    static func clear() throws {
        auth.cancel(); try removeStored()
    }
    static func removeStored() throws {
        ProtocolTrace.shared.clear()
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw LoginError.storage }
    }
}
final class AccountController: UIViewController {
    private let login = DeviceLogin()
    private let status = UILabel(), code = UILabel(), start = UIButton(type: .system), browser = UIButton(type: .system), cancel = UIButton(type: .system)
    private let diagnostics = UIButton(type: .system)
    private var prompt: LoginPrompt?
    private var busy = false
    override func viewDidLoad() {
        super.viewDidLoad(); title = "NVIDIA account"; view.backgroundColor = background
        status.textColor = .white; status.numberOfLines = 0; status.textAlignment = .center
        code.textColor = mint; code.font = .monospacedDigitSystemFont(ofSize: 30, weight: .bold); code.textAlignment = .center
        for button in [start, browser, cancel, diagnostics] { button.tintColor = mint; button.backgroundColor = panel; button.layer.cornerRadius = 9; button.heightAnchor.constraint(equalToConstant: 48).isActive = true }
        start.addTarget(self, action: #selector(begin), for: .touchUpInside)
        browser.setTitle("Open NVIDIA verification", for: .normal); browser.addTarget(self, action: #selector(openVerification), for: .touchUpInside)
        cancel.addTarget(self, action: #selector(stop), for: .touchUpInside)
        diagnostics.setTitle("Account & entitlement diagnostics", for: .normal); diagnostics.addTarget(self, action: #selector(openDiagnostics), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [status, code, start, browser, cancel, diagnostics]); stack.axis = .vertical; stack.spacing = 16; stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack); NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 28), stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20), stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20)])
        reset()
    }
    private func reset(message: String? = nil) {
        busy = false; prompt = nil; code.text = nil; code.isHidden = true; browser.isHidden = true; start.isHidden = false
        let authenticated = LegacyAccount.load() != nil
        start.setTitle(authenticated ? "Sign out on this device" : "Get sign-in code", for: .normal)
        cancel.isHidden = true; diagnostics.isHidden = !authenticated
        status.text = message ?? (authenticated ? "Saved NVIDIA account. Return to Games to refresh and load the catalog if needed." : "Sign in on NVIDIA's own website. No password is collected by this app.")
    }
    @objc private func begin() {
        if LegacyAccount.load() != nil {
            do { try LegacyAccount.clear(); reset() } catch { reset(message: error.localizedDescription) }; return
        }
        guard !busy else { return }; diagnostics.isHidden = true; busy = true; start.isHidden = true; cancel.isHidden = false; cancel.setTitle("Cancel sign-in", for: .normal); status.text = "Requesting a sign-in code…"
        let key = "legacyDeviceIdentifier"
        let device = UserDefaults.standard.string(forKey: key) ?? UUID().uuidString
        UserDefaults.standard.set(device, forKey: key)
        login.start(deviceID: device, onPrompt: { [weak self] value in
            guard let self = self else { return }; self.prompt = value; self.code.text = value.code; self.code.isHidden = false; self.browser.isHidden = false
            self.status.text = "Enter this code on NVIDIA's verification page. Return here after approval."
        }, done: { [weak self] result in
            guard let self = self else { return }
            do { try LegacyAccount.save(result.get()); self.reset() } catch { self.reset(message: error.localizedDescription) }
        })
    }
    @objc private func openDiagnostics() { navigationController?.pushViewController(AccountDiagnosticsController(), animated: true) }
    @objc private func openVerification() {
        guard let prompt = prompt, Date() < prompt.expires else { stop(); return }
        present(SFSafariViewController(url: prompt.url), animated: true)
    }
    @objc private func stop() { login.cancel(); reset(message: "Sign-in cancelled.") }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); if isMovingFromParent { login.cancel(); reset() } }
    deinit { login.cancel() }
}
