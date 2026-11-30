import UIKit

final class SettingsController: UITableViewController {
    override func viewDidLoad() {
        super.viewDidLoad(); title = "Settings"; tableView.backgroundColor = background; tableView.separatorColor = panel
    }
    override func numberOfSections(in tableView: UITableView) -> Int { 3 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { section == 0 ? StreamPreset.choices.count : (section == 2 ? 3 : 1) }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { ["Streaming presets", "Account", "About"][section] }
    override func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) { (view as? UITableViewHeaderFooterView)?.textLabel?.textColor = muted }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.backgroundColor = panel; cell.textLabel?.textColor = .white; cell.detailTextLabel?.textColor = muted; cell.tintColor = mint
        if indexPath.section == 0 {
            let preset = StreamPreset.choices[indexPath.row]
            cell.textLabel?.text = preset.name
            cell.detailTextLabel?.text = "\(preset.height)p • \(preset.fps) FPS • \(preset.bitrateMbps) Mbps • H.264"
            cell.accessoryType = StreamPreset.selected == indexPath.row ? .checkmark : .none
        } else if indexPath.section == 1 {
            cell.textLabel?.text = "Open NVIDIA account website"; cell.detailTextLabel?.text = "Manage your account on NVIDIA"; cell.accessoryType = .disclosureIndicator
        } else if indexPath.row == 0 {
            cell.textLabel?.text = "Local media and controls test"; cell.detailTextLabel?.text = "Offline H.264, audio and controller preview"; cell.accessoryType = .disclosureIndicator
        } else if indexPath.row == 1 {
            cell.textLabel?.text = "Live WebRTC lab"; cell.detailTextLabel?.text = "PC-to-iPad H.264 / Opus / input test"; cell.accessoryType = .disclosureIndicator
        } else {
            cell.textLabel?.text = "OpenNOW Legacy 0.7.3"; cell.detailTextLabel?.text = "iOS 12 target • Unofficial • NVST + WebRTC experimental"; cell.selectionStyle = .none
        }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 { StreamPreset.selected = indexPath.row; tableView.reloadData() }
        if indexPath.section == 2 && indexPath.row == 0 { navigationController?.pushViewController(LocalMediaTestController(), animated: true) }
        if indexPath.section == 2 && indexPath.row == 1 { navigationController?.pushViewController(LiveRTCLabController(), animated: true) }
        if indexPath.section == 1, let url = URL(string: "https://www.nvidia.com/en-us/account/") { UIApplication.shared.open(url, options: [:], completionHandler: nil) }
    }
}
