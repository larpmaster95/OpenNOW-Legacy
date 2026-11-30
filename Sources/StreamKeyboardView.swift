import UIKit

// A keyboard responder, not an editable password buffer. No text is stored locally.
final class StreamKeyboardView: UIView, UIKeyInput {
    var onText: ((String)->Void)?
    var onKey: ((LegacyRemoteKeyboard.Key)->Void)?
    var onHide: (() -> Void)?
    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { true }
    var keyboardType: UIKeyboardType = .asciiCapable
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var autocorrectionType: UITextAutocorrectionType = .no
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var isSecureTextEntry: Bool = true
    var returnKeyType: UIReturnKeyType = .default
    func insertText(_ text: String) { onText?(text) }
    func deleteBackward() { onKey?(LegacyRemoteKeyboard.backspace) }
    private lazy var toolbar: UIToolbar = {
        let bar=UIToolbar();bar.sizeToFit()
        bar.items = [UIBarButtonItem(title:"Esc",style:.plain,target:self,action:#selector(escape)),UIBarButtonItem(title:"Tab",style:.plain,target:self,action:#selector(tab)),UIBarButtonItem(title:"Enter",style:.plain,target:self,action:#selector(enter)),UIBarButtonItem(barButtonSystemItem:.flexibleSpace,target:nil,action:nil),UIBarButtonItem(title:"Hide",style:.done,target:self,action:#selector(hide))]
        return bar
    }()
    override var inputAccessoryView: UIView? { toolbar }
    @objc private func escape(){onKey?(LegacyRemoteKeyboard.escape)}
    @objc private func tab(){onKey?(LegacyRemoteKeyboard.tab)}
    @objc private func enter(){onKey?(LegacyRemoteKeyboard.enter)}
    @objc private func hide(){_ = resignFirstResponder();onHide?()}
}
