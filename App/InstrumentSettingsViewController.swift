import UIKit
import AVFoundation

/// 与 iPhone 设置一致的系统分组表单；连接页和设置页写入同一份配置。
final class InstrumentSettingsViewController: UITableViewController, UITextFieldDelegate {
    enum Purpose { case settings, connect }
    private let purpose: Purpose
    private var draft: InstrumentSettings
    private let ssid = UITextField()
    private let password = UITextField()
    private let host = UITextField()
    private let channel = UITextField()
    private let carPlayPort = UITextField()
    private let background = UISwitch()
    private let liveActivity = UISwitch()
    private let silentAudio = UISwitch()
    private let autoConnect = UISwitch()
    private let autoStart = UISwitch()
    private let squareCarPlay = UISwitch()
    private let drivingSide = UISegmentedControl(items: ["左舵", "右舵"])
    private var routeObserver: NSObjectProtocol?
    private let learningScope = UUID()
    private var learningID: UUID?
    private var learningAlert: UIAlertController?
    var onSaved: ((InstrumentSettings) -> Void)?
    var onConnect: ((InstrumentSettings) -> Void)?

    init(settings: InstrumentSettings, purpose: Purpose) {
        draft = settings; self.purpose = purpose
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = purpose == .settings ? "设置" : "连接仪表"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "取消", style: .plain, target: self, action: #selector(cancel))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: purpose == .settings ? "完成" : "连接", style: .done, target: self, action: #selector(save))
        ssid.text = draft.ssid; password.text = draft.password; host.text = draft.host; channel.text = String(draft.wifiChannel)
        ssid.placeholder = "输入 Wi-Fi 名称"; password.placeholder = "开放网络可留空"
        host.placeholder = draft.discoverInstrument ? "留空自动发现仪表" : "例如 192.168.137.1"
        for field in [ssid, password, host, channel] {
            field.font = .preferredFont(forTextStyle: .body); field.textAlignment = .right
            field.autocorrectionType = .no; field.autocapitalizationType = .none
            field.clearButtonMode = .whileEditing; field.delegate = self
            field.accessibilityLabel = field === ssid ? "Wi-Fi 名称" : field === password ? "Wi-Fi 密码" : field === host ? "仪表 IP 地址" : "Wi-Fi 信道"
        }
        password.isSecureTextEntry = true; host.keyboardType = .decimalPad; channel.keyboardType = .numberPad
        channel.placeholder = "36"
        carPlayPort.text = String(draft.carPlayPort); carPlayPort.placeholder = "7000"
        carPlayPort.keyboardType = .numberPad; carPlayPort.textAlignment = .right
        carPlayPort.font = .preferredFont(forTextStyle: .body)
        carPlayPort.accessibilityLabel = "CarPlay 控制端口"
        carPlayPort.frame = CGRect(x: 0, y: 0, width: 110, height: 32)

        ssid.returnKeyType = .next; password.returnKeyType = .next
        ssid.addTarget(self, action: #selector(networkEditingEnded), for: .editingDidEnd)
        password.addTarget(self, action: #selector(passwordEdited), for: .editingChanged)
        background.isOn = draft.keepBackground
        liveActivity.isOn = draft.liveActivityKeepAlive; silentAudio.isOn = draft.silentAudioKeepAlive
        liveActivity.accessibilityLabel = "实时活动与 BLE 保活"
        silentAudio.accessibilityLabel = "静音音频保活"
        autoConnect.isOn = draft.autoConnectInstrument; autoStart.isOn = draft.autoStartCarPlay
        autoConnect.accessibilityLabel = "打开 App 自动连接仪表"
        autoStart.accessibilityLabel = "连接仪表后自动开启 CarPlay"
        squareCarPlay.isOn = draft.squareCarPlay; squareCarPlay.accessibilityLabel = "CarPlay 方角画面"
        drivingSide.selectedSegmentIndex = draft.rightHandDrive ? 1 : 0
        drivingSide.accessibilityLabel = "CarPlay 驾驶位置"
        tableView.keyboardDismissMode = .interactive
        tableView.rowHeight = UITableView.automaticDimension; tableView.estimatedRowHeight = 52
        routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.purpose == .settings else { return }
            self.tableView.reloadRows(at: [IndexPath(row: 1, section: 2)], with: .none)
        }
    }
    deinit {
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        let scope = learningScope, pending = learningID
        DispatchQueue.main.async {
            if let pending { InstrumentButtonLearning.shared.end(owner: pending) }
            InstrumentButtonLearning.shared.resumeActions(owner: scope)
        }
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if purpose == .settings { InstrumentButtonLearning.shared.suspendActions(owner: learningScope) }
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        finishLearning()
        InstrumentButtonLearning.shared.resumeActions(owner: learningScope)
    }
    // 设置页顺序：仪表连接、自动连接、CarPlay、后台保活、按键学习、天气、关于。
    override func numberOfSections(in tableView: UITableView) -> Int { purpose == .settings ? 7 : 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 { return 4 }
        guard purpose == .settings else { return 1 }
        switch section {
        case 1: return 2
        case 2: return 6
        case 3: return 3
        case 4: return InstrumentButtonAction.allCases.count
        case 5: return 2
        default: return 1
        }
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if section == 0 { return "仪表连接" }
        guard purpose == .settings else { return nil }
        return ["仪表连接", "自动连接", "CarPlay", "后台保活", "按键学习", "天气", "关于"][section]
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { nil }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let detail = purpose == .settings && ((indexPath.section == 2 && [0,1,3].contains(indexPath.row)) || indexPath.section == 4 || indexPath.section == 5 || indexPath.section == 6)
        let cell = UITableViewCell(style: detail ? .value1 : .default, reuseIdentifier: nil)
        cell.selectionStyle = .none
        if indexPath.section == 0 {
            let field = [ssid, password, host, channel][indexPath.row]
            let title = UILabel(); title.font = .preferredFont(forTextStyle: .body)
            title.text = ["Wi-Fi 名称", "密码", "仪表 IP 地址", "Wi-Fi 信道"][indexPath.row]
            title.setContentHuggingPriority(.required, for: .horizontal)
            title.setContentCompressionResistancePriority(.required, for: .horizontal)
            let row = UIStackView(arrangedSubviews: [title, field]); row.spacing = 16; row.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(row)
            NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
                row.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 13), row.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -13),
                row.heightAnchor.constraint(greaterThanOrEqualToConstant: 26)])
        } else if purpose == .connect {
            cell.textLabel?.text = "连接仪表"; cell.textLabel?.textColor = .systemBlue
            cell.textLabel?.textAlignment = .center; cell.selectionStyle = .default
        } else if indexPath.section == 1 {
            cell.textLabel?.text = ["打开 App 自动连接仪表", "连接仪表后自动开启 CarPlay"][indexPath.row]
            cell.textLabel?.numberOfLines = 0
            cell.accessoryView = [autoConnect, autoStart][indexPath.row]
        } else if indexPath.section == 2 {
            switch indexPath.row {
            case 0: cell.textLabel?.text = "声音输出"; cell.detailTextLabel?.text = "本机输出（iPhone）"
            case 1:
                cell.textLabel?.text = "当前实际输出"; cell.detailTextLabel?.text = currentAudioOutput()
                cell.detailTextLabel?.adjustsFontSizeToFitWidth = true
            case 2: cell.textLabel?.text = "左右舵"; cell.accessoryView = drivingSide
            case 3:
                cell.textLabel?.text = "CarPlay 分辨率"; cell.detailTextLabel?.text = draft.resolution.title
                cell.selectionStyle = .none
            case 4: cell.textLabel?.text = "方角画面"; cell.accessoryView = squareCarPlay
            default: cell.textLabel?.text = "CarPlay 控制端口"; cell.accessoryView = carPlayPort
            }
        } else if indexPath.section == 3 {
            cell.textLabel?.text = ["允许后台连接", "实时活动＋BLE 保活", "静音音频保活"][indexPath.row]
            cell.accessoryView = [background, liveActivity, silentAudio][indexPath.row]
        } else if indexPath.section == 4 {
            let action = InstrumentButtonAction.allCases[indexPath.row]
            cell.textLabel?.text = action.title
            cell.detailTextLabel?.text = draft.buttonBindings.event(for: action)?.title ?? "未学习"
            cell.detailTextLabel?.adjustsFontSizeToFitWidth = true
            cell.accessoryType = .disclosureIndicator; cell.selectionStyle = .default
        } else if indexPath.section == 5 {
            if indexPath.row == 0 {
                cell.textLabel?.text = "天气缓存时间"; cell.detailTextLabel?.text = "\(draft.weatherCacheMinutes) 分钟"
            } else {
                cell.textLabel?.text = "天气数据来源"; cell.detailTextLabel?.text = "Open-Meteo · CC BY 4.0"
                cell.detailTextLabel?.adjustsFontSizeToFitWidth = true
            }
            cell.accessoryType = .disclosureIndicator; cell.selectionStyle = .default
        } else {
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
            cell.textLabel?.text = "当前版本"; cell.detailTextLabel?.text = "\(version)（\(build)）"
        }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if purpose == .connect { if indexPath.section == 1 { save() }; return }
        if indexPath.section == 4 { beginLearning(InstrumentButtonAction.allCases[indexPath.row]) }
        if indexPath.section == 5 {
            if indexPath.row == 0 { chooseWeatherCache() }
            else if let url = URL(string: "https://open-meteo.com/") { UIApplication.shared.open(url) }
        }
    }
    private func chooseWeatherCache() {
        let alert = UIAlertController(title: "天气缓存时间", message: nil, preferredStyle: .actionSheet)
        for minutes in InstrumentSettings.weatherCacheOptions {
            alert.addAction(UIAlertAction(title: "\(minutes) 分钟", style: .default) { [weak self] _ in
                self?.draft.weatherCacheMinutes = minutes
                self?.tableView.reloadSections(IndexSet(integer: 5), with: .none)
            })
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let popover = alert.popoverPresentationController {
            popover.sourceView = tableView.cellForRow(at: IndexPath(row: 0, section: 5)) ?? view
            popover.sourceRect = popover.sourceView?.bounds ?? .zero
        }
        present(alert, animated: true)
    }
    private func beginLearning(_ action: InstrumentButtonAction) {
        finishLearning()
        let id = UUID(); learningID = id
        let route = AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
        RuntimeDiagnostics.shared.record("按键学习开始：\(action.title)，窗口=20秒，音频输出类型=[\(route)]；仅接受亿连标准短按/长按，系统物理按键将另行记录，仅诊断；系统蓝牙媒体键尚未接入学习，蓝牙音频路由不代表 HID 已连接。")
        let alert = UIAlertController(title: "等待“\(action.title)”按键", message: "请在 20 秒内短按或长按手把上的一个键。接听、挂断可与其它功能共用；普通功能之间不能共用同一输入。", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in self?.finishLearning() })
        if draft.buttonBindings.event(for: action) != nil {
            alert.addAction(UIAlertAction(title: "清除绑定", style: .destructive) { [weak self] _ in
                self?.draft.buttonBindings.clear(action); self?.finishLearning()
                self?.tableView.reloadSections(IndexSet(integer: 4), with: .none)
            })
        }
        learningAlert = alert
        InstrumentButtonLearning.shared.begin(owner: id) { [weak self] event in
            guard let self, self.learningID == id else { return }
            if let conflict = self.draft.buttonBindings.learn(event, as: action) {
                RuntimeDiagnostics.shared.record("按键学习冲突：code=\(event.code) type=\(event.type)，\(action.title) 与 \(conflict.title) 均为普通功能；原绑定保留。")
                self.finishLearning { [weak self] in
                    guard let self, self.view.window != nil else { return }
                    let warning = UIAlertController(title: "按键冲突", message: "“\(event.title)”已用于“\(conflict.title)”。普通功能不能共用同一输入，请学习其它按键，或先清除原绑定。", preferredStyle: .alert)
                    warning.addAction(UIAlertAction(title: "好", style: .default))
                    self.present(warning, animated: true)
                }
                return
            }
            RuntimeDiagnostics.shared.record("按键学习草稿：code=\(event.code) type=\(event.type) → \(action.title)；通话绑定可共用，等待用户保存。")
            self.finishLearning(); self.tableView.reloadSections(IndexSet(integer: 4), with: .none)
        }
        present(alert, animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, self.learningID == id else { return }
            self.finishLearning()
            RuntimeDiagnostics.shared.record("按键学习超时：\(action.title)；原绑定保留。")
        }
    }
    private func finishLearning(completion: (() -> Void)? = nil) {
        if let learningID {
            InstrumentButtonLearning.shared.end(owner: learningID)
            RuntimeDiagnostics.shared.record("按键学习窗口结束；随后系统物理按键日志的学习窗口应为 false。")
        }
        learningID = nil
        let alert = learningAlert; learningAlert = nil
        if let alert, alert.presentingViewController != nil {
            alert.dismiss(animated: true, completion: completion)
        } else { completion?() }
    }
    private func currentAudioOutput() -> String {
        let names = AVAudioSession.sharedInstance().currentRoute.outputs.map { port -> String in
            switch port.portType {
            case .builtInSpeaker: return "扬声器"
            case .builtInReceiver: return "听筒"
            case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: return "蓝牙"
            case .carAudio: return "CarPlay"
            case .headphones: return "有线耳机"
            case .airPlay: return "AirPlay"
            default: return "其他设备"
            }
        }
        return names.isEmpty ? "未激活" : names.joined(separator: "、")
    }
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === ssid { password.becomeFirstResponder() }
        else if textField === password { host.becomeFirstResponder() }
        else { textField.resignFirstResponder() }
        return true
    }
    @objc private func passwordEdited() { draft.password = password.text ?? "" }
    @objc private func networkEditingEnded() {
        let name = ssid.text ?? ""
        guard name != draft.ssid else { return }
        draft.ssid = name
        do { password.text = try WiFiCredentials.password(for: name) ?? "" }
        catch { password.text = ""; showMessage("无法读取已保存的密码，请重新输入。") }
    }
    private func current() throws -> InstrumentSettings {
        var value = draft
        value.ssid = ssid.text ?? ""; value.password = password.text ?? ""; value.host = host.text ?? ""
        guard let number = Int((channel.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)), (1...196).contains(number) else {
            throw ConfigurationError("Wi-Fi 信道必须是 1～196 的整数。")
        }
        value.wifiChannel = UInt8(number)
        guard let portNumber = UInt16((carPlayPort.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)), portNumber > 0 else {
            throw ConfigurationError("CarPlay 控制端口必须是 1～65535 的整数。")
        }
        value.carPlayPort = portNumber
        value.keepBackground = background.isOn; value.passwordIsKnown = true
        value.liveActivityKeepAlive = liveActivity.isOn; value.silentAudioKeepAlive = silentAudio.isOn
        value.autoConnectInstrument = autoConnect.isOn; value.autoStartCarPlay = autoStart.isOn
        value.squareCarPlay = squareCarPlay.isOn
        value.rightHandDrive = drivingSide.selectedSegmentIndex == 1
        return value
    }
    @objc private func save() {
        view.endEditing(true)
        do {
            let value = try current().save(requireInstrument: purpose == .connect)
            onSaved?(value)
            let callback = onConnect, shouldConnect = purpose == .connect
            dismiss(animated: true) { if shouldConnect { callback?(value) } }
        } catch { showMessage(error.localizedDescription) }
    }
    @objc private func cancel() { dismiss(animated: true) }
    private func showMessage(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default)); present(alert, animated: true)
    }
}
